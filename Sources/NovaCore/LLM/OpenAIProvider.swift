import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// OpenAI-compatible chat completions adapter (also drives Ollama and most gateways).
struct OpenAIProvider: LLMProvider {
    let profile: LLMProfile
    var profileID: Int64 { profile.id }
    var model: String { profile.model }

    private var endpoint: URL? {
        var base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return nil }
        if base.hasSuffix("/chat/completions") { return URL(string: base) }
        if base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1") || base.contains("/v1/") { return URL(string: base + "/chat/completions") }
        return URL(string: base + "/v1/chat/completions")
    }

    func stream(system: String, messages: [LLMMessage], tools: [ToolSpec], maxTokens: Int) -> AsyncThrowingStream<StreamEvent, Error> {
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
                    request.httpBody = try JSONSerialization.data(withJSONObject: body(system: system, messages: messages, tools: tools, maxTokens: maxTokens))

                    var toolNames: [Int: String] = [:]
                    try await HTTPStream.run(request: request) { event in
                        guard let payload = SSELineParser.payload(from: event) else { return }
                        if payload == "[DONE]" {
                            continuation.yield(.finished(.endTurn))
                            return
                        }
                        guard let data = payload.data(using: .utf8),
                              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

                        if let usage = object["usage"] as? [String: Any] {
                            continuation.yield(.usage(
                                promptTokens: usage["prompt_tokens"] as? Int ?? 0,
                                completionTokens: usage["completion_tokens"] as? Int ?? 0
                            ))
                        }
                        guard let choice = (object["choices"] as? [[String: Any]])?.first else { return }
                        if let delta = choice["delta"] as? [String: Any] {
                            if let text = delta["content"] as? String, !text.isEmpty {
                                continuation.yield(.textDelta(text))
                            }
                            if let reasoning = delta["reasoning_content"] as? String, !reasoning.isEmpty {
                                continuation.yield(.thinkingDelta(reasoning))
                            }
                            if let calls = delta["tool_calls"] as? [[String: Any]] {
                                for call in calls {
                                    let index = call["index"] as? Int ?? 0
                                    let function = call["function"] as? [String: Any] ?? [:]
                                    if let name = function["name"] as? String, !name.isEmpty,
                                       let id = call["id"] as? String {
                                        toolNames[index] = id
                                        continuation.yield(.toolUseStart(id: id, name: name))
                                    } else if let id = call["id"] as? String, !id.isEmpty {
                                        toolNames[index] = id
                                    }
                                    if let fragment = function["arguments"] as? String,
                                       let id = toolNames[index] {
                                        continuation.yield(.toolUseInputDelta(id: id, fragment: fragment))
                                    }
                                }
                            }
                        }
                        if let reason = choice["finish_reason"] as? String {
                            continuation.yield(.finished(StopReason(rawValue: reason) ?? .endTurn))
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

    private func body(system: String, messages: [LLMMessage], tools: [ToolSpec], maxTokens: Int) throws -> [String: Any] {
        var wire: [[String: Any]] = []
        if !system.isEmpty { wire.append(["role": "system", "content": system]) }

        for message in messages {
            switch message.role {
            case .system:
                wire.append(["role": "system", "content": message.plainText])
            case .assistant:
                var text = ""
                var calls: [[String: Any]] = []
                for block in message.blocks {
                    switch block {
                    case .text(let value): text += value
                    case .toolUse(let id, let name, let input):
                        calls.append([
                            "id": id, "type": "function",
                            "function": ["name": name, "arguments": input.jsonText],
                        ])
                    case .thinking, .toolResult: break
                    }
                }
                var entry: [String: Any] = ["role": "assistant"]
                if !text.isEmpty { entry["content"] = text }
                if !calls.isEmpty { entry["tool_calls"] = calls }
                if entry["content"] == nil && entry["tool_calls"] == nil { entry["content"] = "" }
                wire.append(entry)
            case .user:
                let results = message.blocks.compactMap { block -> ContentBlock? in
                    if case .toolResult = block { return block }
                    return nil
                }
                if results.isEmpty {
                    wire.append(["role": "user", "content": message.plainText])
                } else if wire.last?["tool_calls"] != nil {
                    // Only legal directly after an assistant message that issued the calls.
                    for block in results {
                        if case .toolResult(let id, let content, _) = block {
                            wire.append(["role": "tool", "tool_call_id": id, "content": content])
                        }
                    }
                } else {
                    // No preceding tool_calls (a bare toolResult history): OpenAI-compatible
                    // APIs reject role=tool here, so fold the results into a user turn.
                    let text = results.compactMap { block -> String? in
                        if case .toolResult(let id, let content, let isError) = block {
                            return "[\(isError ? "error" : "tool") \(id)]\n\(content)"
                        }
                        return nil
                    }.joined(separator: "\n\n")
                    wire.append(["role": "user", "content": text])
                }
            }
        }

        var payload: [String: Any] = [
            "model": profile.model,
            "messages": wire,
            "stream": true,
        ]
        if maxTokens > 0 {
            payload["max_tokens"] = maxTokens
        } else if profile.maxTokens > 0 {
            payload["max_tokens"] = profile.maxTokens
        }
        if profile.temperature > 0 { payload["temperature"] = profile.temperature }
        if !profile.reasoningEffort.isEmpty { payload["reasoning_effort"] = profile.reasoningEffort }
        if !tools.isEmpty {
            payload["tools"] = tools.map { spec in
                [
                    "type": "function",
                    "function": [
                        "name": spec.name,
                        "description": spec.description,
                        "parameters": spec.schema.foundationObject,
                    ],
                ]
            }
            payload["tool_choice"] = "auto"
        }
        return payload
    }
}
