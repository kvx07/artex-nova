import Foundation

/// Rules that turn proxy traffic into findings without an LLM.
/// Deterministic, cheap, and auditable: a sensitive path returning 2xx is a finding
/// with the captured exchange bound as evidence.
public enum ProxyAnalyzer {
    public struct Rule: Sendable {
        public var pathFragment: String
        public var name: String
        public var severity: Severity
        public var vulnClass: String
        public var advice: String
    }

    public static let rules: [Rule] = [
        Rule(pathFragment: ".git/config", name: "Git 配置暴露",
             severity: .high, vulnClass: "info-disclosure",
             advice: "禁止 Web 目录访问 .git，或在网关层直接拒绝。"),
        Rule(pathFragment: ".env", name: "环境变量文件暴露",
             severity: .critical, vulnClass: "info-disclosure",
             advice: "立即轮换文件中出现的密钥，并把 .env 移出 Web 根目录。"),
        Rule(pathFragment: "backup.zip", name: "备份文件可下载",
             severity: .high, vulnClass: "info-disclosure",
             advice: "删除公开目录下的备份，改用带鉴权的离线存储。"),
        Rule(pathFragment: "swagger.json", name: "API 文档公开",
             severity: .medium, vulnClass: "info-disclosure",
             advice: "对文档接口加鉴权，或仅在内部网络暴露。"),
        Rule(pathFragment: "actuator/env", name: "Actuator 环境端点暴露",
             severity: .high, vulnClass: "info-disclosure",
             advice: "关闭或鉴权 actuator 端点，升级 Spring Boot 管理端口隔离。"),
        Rule(pathFragment: ".svn/entries", name: "SVN 元数据暴露",
             severity: .medium, vulnClass: "info-disclosure",
             advice: "禁止访问 .svn 目录，清理部署残留。"),
        Rule(pathFragment: "phpinfo.php", name: "phpinfo 暴露",
             severity: .medium, vulnClass: "info-disclosure",
             advice: "删除 phpinfo 页面，关闭 display_errors。"),
        Rule(pathFragment: "/server-status", name: "Apache 状态页暴露",
             severity: .low, vulnClass: "info-disclosure",
             advice: "限制 server-status 仅本机可访问。"),
    ]

    static func suggestedProbes(for rule: Rule) -> [String] {
        switch rule.pathFragment {
        case ".env": return ["/.env.local", "/.env.bak", "/config.php", "/web.config"]
        case ".git/config": return ["/.git/HEAD", "/.git/index", "/.git/logs/HEAD"]
        case "backup.zip": return ["/backup.tar.gz", "/www.zip", "/site.zip"]
        case "swagger.json": return ["/openapi.json", "/v2/api-docs"]
        case "actuator/env": return ["/actuator/health", "/actuator/mappings"]
        default: return []
        }
    }

    private static func spawnVerificationIntent(rule: Rule, exchange: Exchange, store: Store) {
        guard let taskID = exchange.taskID, let task = try? store.tasks.get(taskID) else { return }
        let probes = suggestedProbes(for: rule)
        guard !probes.isEmpty else { return }
        let title = "验证 \(exchange.host) 敏感文件暴露面"
        let existing = (try? store.graph.nodes(explorationID: task.explorationID, kind: .intent, limit: 500))?
            .contains { $0.title == title } ?? false
        guard !existing else { return }
        guard let intentID = try? store.graph.addNode(
            explorationID: task.explorationID, kind: .intent, state: .open,
            title: title,
            body: "代理命中 \(rule.name)（\(exchange.url)）。建议探测：\(probes.joined(separator: ", "))",
            payload: ["source": "proxy-analyzer", "seed_url": exchange.url],
            priority: 8, origin: "proxy"
        ) else { return }
        if let goal = (try? store.graph.nodes(explorationID: task.explorationID, kind: .goal, limit: 1))?.first {
            try? store.graph.addEdge(explorationID: task.explorationID, src: goal.id, dst: intentID, rel: .spawns)
        }
        try? store.activity.log(
            taskID: taskID, kind: .planner, title: "代理派生验证 intent",
            detail: "\(title) · \(probes.count) 条建议路径"
        )
    }

    /// Returns a finding id when the exchange matches a rule (deduplicated by name).
    @discardableResult
    public static func inspect(exchange: Exchange, store: Store) throws -> Int64? {
        guard (200..<300).contains(exchange.statusCode) else { return nil }
        let path = exchange.path.lowercased()
        guard let rule = rules.first(where: { path.contains($0.pathFragment) }) else { return nil }

        let taskID = exchange.taskID
        if let existing = try store.findings.all(taskID: taskID, search: rule.name, limit: 20)
            .first(where: { $0.name == rule.name && $0.summary.contains(exchange.host) }) {
            return existing.id
        }

        let evidence = String(exchange.responsePreview.prefix(300))
        let finding = Finding(
            taskID: taskID, vulnClass: rule.vulnClass, name: rule.name, severity: rule.severity,
            summary: "代理在 \(exchange.url) 捕获到 \(rule.name)（HTTP \(exchange.statusCode)）。\(rule.advice)",
            evidence: evidence, worker: "proxy"
        )
        let findingID = try store.findings.insert(finding)
        if exchange.id > 0 {
            try store.findings.bind(findingID: findingID, exchangeID: exchange.id, quote: evidence)
            _ = try store.findings.verify(findingID)
        }
        try store.activity.log(
            taskID: taskID, kind: .finding, level: "warn",
            title: "代理自动发现：\(rule.name)", detail: exchange.url
        )

        // Close the loop: let the engine verify the neighbourhood of the hit.
        spawnVerificationIntent(rule: rule, exchange: exchange, store: store)
        return findingID
    }
}
