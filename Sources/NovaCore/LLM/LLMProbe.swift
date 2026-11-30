import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Minimal connectivity check for a model profile: one tiny completion.
public enum LLMProbe {
    public struct Result: Sendable {
        public var milliseconds: Int
        public var reply: String
        public var model: String
    }

    public static func ping(profile: LLMProfile, timeout: TimeInterval = 15) async throws -> Result {
        guard !profile.baseURL.isEmpty else { throw ProbeError.missing("Base URL") }
        guard !profile.model.isEmpty else { throw ProbeError.missing("Model") }
        let base = profile.baseURL.hasSuffix("/") ? String(profile.baseURL.dropLast()) : profile.baseURL
        guard let url = URL(string: base + "/chat/completions") else { throw ProbeError.badURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !profile.apiKey.isEmpty {
            request.setValue("Bearer \(profile.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": profile.model,
            "messages": [["role": "user", "content": "Reply with the single word: pong"]],
            "max_tokens": 64,
            "temperature": 0,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let started = Date()
        let (data, response) = try await URLSession.shared.data(for: request)
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        guard let http = response as? HTTPURLResponse else { throw ProbeError.noResponse }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw ProbeError.status(http.statusCode, text)
        }
        var reply = ""
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let choices = object["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any] {
            // Reasoning models may return an empty `content` and put text in reasoning_content.
            let content = message["content"] as? String ?? ""
            let reasoning = message["reasoning_content"] as? String ?? ""
            reply = content.isEmpty ? reasoning : content
        }
        return Result(milliseconds: elapsed, reply: reply.trimmingCharacters(in: .whitespacesAndNewlines), model: profile.model)
    }
}

extension LLMProbe {
    /// GET {base}/models — OpenAI-compatible model listing (what cc-switch does).
    public static func listModels(profile: LLMProfile, timeout: TimeInterval = 15) async throws -> [String] {
        guard !profile.baseURL.isEmpty else { throw ProbeError.missing("Base URL") }
        let base = profile.baseURL.hasSuffix("/") ? String(profile.baseURL.dropLast()) : profile.baseURL
        guard let url = URL(string: base + "/models") else { throw ProbeError.badURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        if !profile.apiKey.isEmpty {
            request.setValue("Bearer \(profile.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProbeError.noResponse }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw ProbeError.status(http.statusCode, text)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let items = object["data"] as? [[String: Any]] ?? []
        return items.compactMap { $0["id"] as? String }.sorted()
    }
}

public enum ProbeError: Error, LocalizedError {
    case missing(String)
    case badURL
    case noResponse
    case status(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missing(let field): return "缺少 \(field)"
        case .badURL: return "Base URL 不合法"
        case .noResponse: return "没有收到 HTTP 响应"
        case .status(let code, let body): return "HTTP \(code)：\(body)"
        }
    }
}
