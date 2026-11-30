import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Tracks the tool_use block id so input_json_delta fragments map to the right call.
private final class ToolIDBox: @unchecked Sendable {
    var id: String?
}

/// Anthropic Messages API adapter.
struct AnthropicProvider: LLMProvider {
    let profile: LLMProfile
    var profileID: Int64 { profile.id }
    var model: String { profile.model }

    private var endpoint: URL? {
        var base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return nil }
        if base.hasSuffix("/messages") { return URL(string: base) }
        if base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1") { return URL(string: base + "/messages") }
        return URL(string: base + "/v1/messages")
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
                    request.setValue(profile.apiKey, forHTTPHeaderField: "x-api-key")
                    request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                    request.httpBody = try JSONSerialization.data(withJSONObject: body(system: system, messages: messages, tools: tools, maxTokens: maxTokens))

                    let box = ToolIDBox()
                    try await HTTPStream.run(request: request) { event in
                        guard let payload = SSELineParser.payload(from: event),
                              let data = payload.data(using: .utf8),
                              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let type = object["type"] as? String else { return }

                        switch type {
                        case "content_block_start":
                            if let block = object["content_block"] as? [String: Any],
                               (block["type"] as? String) == "tool_use",
                               let id = block["id"] as? String, let name = block["name"] as? String {
                                box.id = id
                                continuation.yield(.toolUseStart(id: id, name: name))
                            }
                        case "content_block_delta":
                            guard let delta = object["delta"] as? [String: Any] else { return }
                            switch delta["type"] as? String {
                            case "text_delta":
                                if let text = delta["text"] as? String { continuation.yield(.textDelta(text)) }
                            case "input_json_delta":
                                if let id = box.id, let fragment = delta["partial_json"] as? String {
                                    continuation.yield(.toolUseInputDelta(id: id, fragment: fragment))
                                }
                            case "thinking_delta":
                                if let text = delta["thinking"] as? String { continuation.yield(.thinkingDelta(text)) }
                            default: break
                            }
                        case "message_delta":
                            if let delta = object["delta"] as? [String: Any], let reason = delta["stop_reason"] as? String {
                                continuation.yield(.finished(StopReason(rawValue: reason) ?? .endTurn))
                            }
                            if let usage = object["usage"] as? [String: Any],
                               let output = usage["output_tokens"] as? Int {
                                continuation.yield(.usage(promptTokens: 0, completionTokens: output))
                            }
                        case "message_stop":
                            continuation.yield(.finished(.endTurn))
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

    private func body(system: String, messages: [LLMMessage], tools: [ToolSpec], maxTokens: Int) throws -> [String: Any] {
        var wire: [[String: Any]] = []
        for message in messages {
            switch message.role {
            case .system:
                continue
            case .assistant:
                var blocks: [[String: Any]] = []
                for block in message.blocks {
                    switch block {
                    case .text(let value):
                        if !value.isEmpty { blocks.append(["type": "text", "text": value]) }
                    case .toolUse(let id, let name, let input):
                        blocks.append(["type": "tool_use", "id": id, "name": name, "input": input.foundationObject])
                    case .thinking(let value):
                        if !value.isEmpty { blocks.append(["type": "text", "text": value]) }
                    case .toolResult:
                        break
                    }
                }
                if !blocks.isEmpty { wire.append(["role": "assistant", "content": blocks]) }
            case .user:
                var blocks: [[String: Any]] = []
                for block in message.blocks {
                    switch block {
                    case .text(let value):
                        blocks.append(["type": "text", "text": value])
                    case .toolResult(let id, let content, let isError):
                        blocks.append(["type": "tool_result", "tool_use_id": id, "content": content, "is_error": isError])
                    default:
                        break
                    }
                }
                if !blocks.isEmpty { wire.append(["role": "user", "content": blocks]) }
            }
        }

        var payload: [String: Any] = [
            "model": profile.model,
            "messages": wire,
            "max_tokens": maxTokens > 0 ? maxTokens : (profile.maxTokens > 0 ? profile.maxTokens : 4096),
            "stream": true,
        ]
        if !system.isEmpty { payload["system"] = system }
        if profile.temperature > 0 { payload["temperature"] = min(profile.temperature, 1.0) }
        if !tools.isEmpty {
            payload["tools"] = tools.map { spec in
                [
                    "name": spec.name,
                    "description": spec.description,
                    "input_schema": spec.schema.foundationObject,
                ]
            }
        }
        return payload
    }
}
