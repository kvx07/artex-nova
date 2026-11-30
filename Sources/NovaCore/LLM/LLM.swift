import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Vendor-neutral message model (Norma: llm.Message / ContentBlock / StreamEvent)

public enum LLMRole: String, Codable, Sendable {
    case user, assistant, system
}

public enum ContentBlock: Sendable, Equatable {
    case text(String)
    case thinking(String)
    case toolUse(id: String, name: String, input: JSONValue)
    case toolResult(id: String, content: String, isError: Bool)

    public var toolUseID: String? {
        if case .toolUse(let id, _, _) = self { return id }
        return nil
    }
}

public struct LLMMessage: Sendable, Equatable {
    public var role: LLMRole
    public var blocks: [ContentBlock]

    public init(role: LLMRole, blocks: [ContentBlock]) {
        self.role = role
        self.blocks = blocks
    }

    public init(user text: String) {
        self.init(role: .user, blocks: [.text(text)])
    }

    public var plainText: String {
        blocks.compactMap { block -> String? in
            if case .text(let text) = block { return text }
            return nil
        }.joined()
    }

    public static func toolResults(_ results: [(id: String, content: String, isError: Bool)]) -> LLMMessage {
        LLMMessage(role: .user, blocks: results.map { .toolResult(id: $0.id, content: $0.content, isError: $0.isError) })
    }
}

public enum StopReason: String, Sendable {
    case endTurn = "end_turn"
    case toolUse = "tool_use"
    case maxTokens = "max_tokens"
    case stopSequence = "stop_sequence"
    case error
}

public enum StreamEvent: Sendable {
    case textDelta(String)
    case thinkingDelta(String)
    case toolUseStart(id: String, name: String)
    case toolUseInputDelta(id: String, fragment: String)
    case usage(promptTokens: Int, completionTokens: Int)
    case finished(StopReason)
}

public struct ToolSpec: Sendable {
    public var name: String
    public var description: String
    public var schema: JSONValue
    public init(name: String, description: String, schema: JSONValue) {
        self.name = name; self.description = description; self.schema = schema
    }
}

public enum LLMError: Error, LocalizedError {
    case notConfigured
    case http(Int, String)
    case transport(String)
    case decoding(String)
    case streamEnded(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "未配置 LLM 配置档"
        case .http(let code, let body): return "LLM HTTP \(code): \(body.prefix(300))"
        case .transport(let message): return "LLM 连接失败: \(message)"
        case .decoding(let message): return "LLM 响应解析失败: \(message)"
        case .streamEnded(let message): return "LLM 流中断: \(message)"
        }
    }

    /// Errors that should trip the circuit breaker instead of retrying forever.
    public var isProviderFault: Bool {
        switch self {
        case .http(let code, _): return code == 401 || code == 402 || code == 403 || code == 429 || code >= 500
        case .notConfigured, .transport, .streamEnded: return true
        case .decoding: return false
        }
    }
}

public protocol LLMProvider: Sendable {
    var profileID: Int64 { get }
    var model: String { get }
    func stream(
        system: String,
        messages: [LLMMessage],
        tools: [ToolSpec],
        maxTokens: Int
    ) -> AsyncThrowingStream<StreamEvent, Error>
}

// MARK: - SSE

struct SSELineParser {
    private var buffer = Data()

    mutating func feed(_ data: Data) -> [String] {
        buffer.append(data)
        var events: [String] = []
        while let range = buffer.range(of: Data("\n\n".utf8)) {
            let chunk = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
            buffer.removeSubrange(buffer.startIndex..<range.upperBound)
            if let text = String(data: chunk, encoding: .utf8) {
                events.append(text)
            }
        }
        return events
    }

    static func payload(from event: String) -> String? {
        for line in event.split(separator: "\n") {
            if line.hasPrefix("data:") {
                return String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}

enum HTTPStream {
    /// Streams an HTTP request body line-by-line to a handler.
    static func run(
        request: URLRequest,
        onLine: @escaping @Sendable (String) async -> Void
    ) async throws {
        #if canImport(Darwin)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LLMError.transport("无 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 8192 { break }
            }
            throw LLMError.http(http.statusCode, String(data: body, encoding: .utf8) ?? "")
        }
        var parser = SSELineParser()
        var chunk = Data()
        for try await byte in bytes {
            chunk.append(byte)
            if chunk.count >= 4096 {
                for event in parser.feed(chunk) { await onLine(event) }
                chunk.removeAll(keepingCapacity: true)
            }
        }
        if !chunk.isEmpty {
            for event in parser.feed(chunk) { await onLine(event) }
        }
        #else
        // corelibs URLSession has no byte stream. The whole SSE body is delivered
        // at once; the parser is the same one macOS feeds incrementally.
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LLMError.transport("无 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw LLMError.http(http.statusCode, String(data: data.prefix(8192), encoding: .utf8) ?? "")
        }
        var parser = SSELineParser()
        for event in parser.feed(data) { await onLine(event) }
        #endif
    }
}

// MARK: - Provider factory

public enum ProviderFactory {
    public static func make(_ profile: LLMProfile) -> LLMProvider {
        switch profile.format {
        case .anthropic:
            return AnthropicProvider(profile: profile)
        case .responses:
            return OpenAIResponsesProvider(profile: profile)
        case .openai, .ollama:
            return OpenAIProvider(profile: profile)
        }
    }
}
