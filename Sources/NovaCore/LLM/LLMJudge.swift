import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sixth permission layer: ask the model whether a risky command is acceptable.
/// Returns nil whenever a verdict cannot be obtained (no profile, wrong format,
/// timeout, unparsable answer) so the caller always falls back to human approval.
public enum LLMJudge {
    public enum Verdict: String, Sendable {
        case allow
        case deny
    }

    public static func judge(
        tool: String, command: String, store: Store, timeout: TimeInterval = 6
    ) async -> Verdict? {
        guard let profile = LLMRouter.select(store: store),
              !profile.baseURL.isEmpty, !profile.model.isEmpty,
              profile.format == .openai || profile.format == .ollama else {
            return nil
        }
        let base = profile.baseURL.hasSuffix("/") ? String(profile.baseURL.dropLast()) : profile.baseURL
        guard let url = URL(string: base + "/chat/completions") else { return nil }

        let prompt = """
        你是安全审批复核器。判断下面的工具调用是否应放行：
        工具：\(tool)
        命令：\(command)
        只输出一个词：ALLOW 或 DENY。
        """
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !profile.apiKey.isEmpty {
            request.setValue("Bearer \(profile.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": profile.model,
            "messages": [["role": "user", "content": prompt]],
            "temperature": 0,
            "max_tokens": 8,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = data

        guard let (responseData, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let rawContent = (message["content"] as? String) ?? (message["reasoning_content"] as? String) else {
            return nil
        }
        let upper = rawContent.uppercased()
        if upper.contains("DENY") { return .deny }
        if upper.contains("ALLOW") { return .allow }
        return nil
    }
}
