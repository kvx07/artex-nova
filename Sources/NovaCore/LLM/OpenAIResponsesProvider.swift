import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// OpenAI Responses API (`POST /responses`): the newer shape used by o-series / GPT-5
/// SDKs. Streaming events are typed (`response.output_text.delta`), not chat deltas.
struct OpenAIResponsesProvider: LLMProvider {
    let profile: LLMProfile
    var profileID: Int64 { profile.id }
    var model: String { profile.model }

    private var endpoint: URL? {
        var base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return nil }
        if base.hasSuffix("/responses") { return URL(string: base) }
        if base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1") || base.contains("/v1/") { return URL(string: base + "/responses") }
        return URL(string: base + "/v1/responses")
    }

    func stream(
        system: String, messages: [LLMMessage], tools: [ToolSpec], maxTokens: Int
    ) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let endpoint else { throw LLMError.notConfigured }
                    var request = URLRequest(url: endpoint)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 180
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    if !profile.apiKey.isEmpty {
                        request.setValue("Bearer \(profile.apiKey)", forHTTPHeaderField: "Authorization")
                    }
                    request.httpBody = try JSONSerialization.data(
                        withJSONObject: body(system: system, messages: messages, tools: tools, maxTokens: maxTokens)
                    )

                    var sawTool = false
                    try await HTTPStream.run(request: request) { event in
                        guard let payload = SSELineParser.payload(from: event),
                              payload != "[DONE]",
                              let data = payload.data(using: .utf8),
                              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let type = object["type"] as? String else { return }

                        switch type {
                        case "response.output_text.delta":
                            if let delta = object["delta"] as? String, !delta.isEmpty {
                                continuation.yield(.textDelta(delta))
                            }
                        case "response.reasoning_summary_text.delta":
                            if let delta = object["delta"] as? String, !delta.isEmpty {
                                continuation.yield(.thinkingDelta(delta))
                            }
                        case "response.output_item.added":
                            if let item = object["item"] as? [String: Any],
                               item["type"] as? String == "function_call",
                               let name = item["name"] as? String,
                               let callID = item["call_id"] as? String {
                                sawTool = true
                                continuation.yield(.toolUseStart(id: callID, name: name))
                            }
                        case "response.function_call_arguments.delta":
                            if let delta = object["delta"] as? String,
                               let itemID = object["item_id"] as? String {
                                continuation.yield(.toolUseInputDelta(id: itemID, fragment: delta))
                            }
                        case "response.completed":
                            if let response = object["response"] as? [String: Any],
                               let usage = response["usage"] as? [String: Any] {
                                continuation.yield(.usage(
                                    promptTokens: usage["input_tokens"] as? Int ?? 0,
                                    completionTokens: usage["output_tokens"] as? Int ?? 0
                                ))
                            }
                            continuation.yield(.finished(sawTool ? .toolUse : .endTurn))
                        case "response.failed", "error":
                            let message = (object["error"] as? [String: Any])?["message"] as? String
                                ?? (object["message"] as? String)
                                ?? "responses API error"
                            continuation.finish(throwing: LLMError.transport(message))
                        default:
                            break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func body(system: String, messages: [LLMMessage], tools: [ToolSpec], maxTokens: Int) -> [String: Any] {
        var input: [[String: Any]] = []
        for message in messages {
            switch message.role {
            case .user:
                let text = message.blocks.compactMap { block -> String? in
                    switch block {
                    case .text(let value): return value
                    case .toolResult(let id, let content, let isError):
                        let tag = isError ? "error" : "tool"
                        return "[" + tag + " " + id + "]\n" + content
                    default: return nil
                    }
                }.joined(separator: "\\n\\n")
                if !text.isEmpty {
                    input.append(["role": "user", "content": [["type": "input_text", "text": text]]])
                }
            case .assistant:
                var texts: [[String: Any]] = []
                for block in message.blocks {
                    switch block {
                    case .text(let value):
                        texts.append(["type": "output_text", "text": value])
                    case .toolUse(let id, let name, let arguments):
                        input.append([
                            "type": "function_call", "call_id": id, "name": name,
                            "arguments": arguments.jsonText,
                        ])
                    default:
                        break
                    }
                }
                if !texts.isEmpty {
                    input.append(["role": "assistant", "content": texts])
                }
            case .system:
                break
            }
        }

        var payload: [String: Any] = ["model": profile.model, "input": input, "stream": true]
        if !system.isEmpty { payload["instructions"] = system }
        if maxTokens > 0 { payload["max_output_tokens"] = maxTokens }
        else if profile.maxTokens > 0 { payload["max_output_tokens"] = profile.maxTokens }

        if !tools.isEmpty {
            payload["tools"] = tools.map { tool in
                var entry: [String: Any] = [
                    "type": "function", "name": tool.name, "description": tool.description,
                ]
                if let data = try? JSONEncoder().encode(tool.schema),
                   let any = try? JSONSerialization.jsonObject(with: data) {
                    entry["parameters"] = any
                }
                return entry
            }
        }
        return payload
    }
}
