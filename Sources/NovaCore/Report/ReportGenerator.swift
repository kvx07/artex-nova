import Foundation

/// Markdown report generation: task-level and finding-level.
/// Mirrors ARTEX's report module (findings bound to evidence, retests kept separate),
/// but writes a self-contained document a human can hand over.
public enum ReportGenerator {

    // MARK: Task report

    public static func taskReport(store: Store, task: SecurityTask) throws -> String {
        let exploration = try store.graph.exploration(task.explorationID)
        let nodes = try store.graph.nodes(explorationID: task.explorationID, limit: 4000)
        let findings = try store.findings.all(taskID: task.id, limit: 500)
        let assets = try store.graph.assets(explorationID: task.explorationID)
        let exchanges = try store.traffic.all(taskID: task.id, limit: 200)
        let coverage = try store.graph.coverageByType()

        var out = ""
        out += "# ARTEX Nova 任务报告 · \(task.displayTitle)\n\n"
        out += "- 生成时间：\(now())\n"
        out += "- 任务状态：\(task.status.displayName)\n"
        out += "- 规划轮次：\(exploration?.roundNo ?? 0)\n"
        out += "- 探索图：\(task.explorationID)\n"
        let usage = task.tokensUsed == 0 && task.turnsUsed == 0
            ? "—（规则引擎，未调用 LLM）"
            : "\(task.tokensUsed) tokens / \(task.turnsUsed) 轮"
        out += "- 用量：\(usage)\n\n"

        out += "## 目标\n\n\(task.goal)\n\n"
        if !task.detail.isEmpty { out += "> \(task.detail)\n\n" }

        out += "## 摘要\n\n"
        out += "| 指标 | 数量 |\n|---|---|\n"
        out += "| 意图 | \(nodes.filter { $0.kind == .intent }.count) |\n"
        out += "| 事实 | \(nodes.filter { $0.kind == .fact }.count) |\n"
        out += "| 发现 | \(findings.count) |\n"
        out += "| 证据流量 | \(exchanges.count) |\n"
        out += "| 资产 | \(assets.count) |\n\n"

        out += "## 发现\n\n"
        if findings.isEmpty {
            out += "本次任务没有产出发现。\n\n"
        } else {
            out += "| 严重度 | 名称 | 类别 | 状态 | 证据 | 复测 |\n|---|---|---|---|---|---|\n"
            for finding in findings.sorted(by: { $0.severity.weight > $1.severity.weight }) {
                let retest = (try? store.findings.latestRetest(findingID: finding.id))?.verdict?.displayName ?? "—"
                out += "| \(finding.severity.displayName) | \(escape(finding.name)) | \(finding.vulnClass.isEmpty ? "—" : finding.vulnClass) | \(finding.status.displayName) | \(finding.verification.displayName) / POE \(finding.poeLevel) | \(retest) |\n"
            }
            out += "\n"
            for finding in findings.sorted(by: { $0.severity.weight > $1.severity.weight }) {
                out += findingSection(store: store, finding: finding)
            }
        }

        out += "## 资产\n\n"
        if assets.isEmpty {
            out += "没有写入资产。\n\n"
        } else {
            out += "| 类型 | 资产 | 状态 | 最近 |\n|---|---|---|---|\n"
            for asset in assets.prefix(50) {
                out += "| \(asset.type.displayName) | \(escape(asset.displayName)) | \(asset.statusCode.map(String.init) ?? "—") | \(asset.lastSeen.shortTime) |\n"
            }
            out += "\n"
        }

        out += "## 覆盖度\n\n"
        if coverage.isEmpty {
            out += "没有锚定数据。\n\n"
        } else {
            for (type, total, covered) in coverage {
                let ratio = total > 0 ? Int(Double(covered) / Double(total) * 100) : 0
                out += "- \(type.displayName)：\(covered)/\(total)（\(ratio)%）\n"
            }
            out += "\n"
        }

        out += "## 关键事实\n\n"
        let facts = nodes.filter { $0.kind == .fact }.suffix(12)
        if facts.isEmpty {
            out += "没有记录事实。\n\n"
        } else {
            for fact in facts {
                out += "- **\(fact.title)** — \(oneLine(fact.body, limit: 160))\n"
            }
            out += "\n"
        }

        out += "## 证据索引\n\n"
        if exchanges.isEmpty {
            out += "没有捕获流量。\n\n"
        } else {
            out += "| # | 方法 | URL | 状态 | 耗时 |\n|---|---|---|---|---|\n"
            for exchange in exchanges.prefix(30) {
                out += "| \(exchange.id) | \(exchange.method) | \(escape(exchange.url)) | \(exchange.statusCode) | \(exchange.durationMS)ms |\n"
            }
            out += "\n"
        }

        out += "---\n\n由 ARTEX Nova 生成。发现只有在绑定逐字命中证据时才会标记为已验证。\n"
        return out
    }

    // MARK: Finding report

    public static func findingReport(store: Store, finding: Finding) throws -> String {
        var out = "# \(finding.name)\n\n"
        out += "| 字段 | 值 |\n|---|---|\n"
        out += "| 严重度 | \(finding.severity.displayName) |\n"
        out += "| 类别 | \(finding.vulnClass.isEmpty ? "—" : finding.vulnClass) |\n"
        out += "| 状态 | \(finding.status.displayName) |\n"
        out += "| 验证 | \(finding.verification.displayName) / POE \(finding.poeLevel) |\n"
        out += "| 证据版本 | \(finding.evidenceVersion)（报告基于 \(finding.reportEvidenceVersion)） |\n"
        out += "| 任务 | \(finding.taskID.map { "#\($0)" } ?? "—") |\n"
        out += "| 发现时间 | \(finding.createdAt.shortTime) |\n\n"

        if finding.reportEvidenceVersion > 0, finding.reportEvidenceVersion < finding.evidenceVersion {
            out += "> 证据已更新（当前 v\(finding.evidenceVersion)，报告基于 v\(finding.reportEvidenceVersion)），结论可能已过期。\n\n"
        }
        out += "## 摘要\n\n\(finding.summary.isEmpty ? "（未填写）" : finding.summary)\n\n"
        out += "## 证据\n\n```\n\(finding.evidence.isEmpty ? "（未附证据）" : finding.evidence)\n```\n\n"

        let bindings = (try? store.findings.bindings(findingID: finding.id)) ?? []
        var exchanges: [Exchange] = []
        var seenExchangeIDs = Set<Int64>()
        for binding in bindings where seenExchangeIDs.insert(binding.exchangeID).inserted {
            if let exchange = try? store.traffic.get(binding.exchangeID) { exchanges.append(exchange) }
        }

        out += "## 复现步骤\n\n"
        if let first = exchanges.first {
            out += "1. 发送请求：`\(first.method) \(first.url)`\n"
            if !first.requestHeaders.isEmpty {
                out += "2. 请求头：\n\n```http\n"
                for (key, value) in first.requestHeaders.sorted(by: { $0.key < $1.key }) {
                    out += "\(key): \(value)\n"
                }
                out += "```\n\n"
            }
            if !first.requestBody.isEmpty {
                out += "3. 请求体：\n\n```\n\(String(data: first.requestBody.prefix(4000), encoding: .utf8) ?? "<binary>")\n```\n\n"
            }
            out += "4. 观察响应中出现：\n\n```\n\(String(first.responsePreview.prefix(2000)))\n```\n\n"
        } else {
            out += "该发现没有绑定可重放的请求。\n\n"
        }

        out += "## 修复建议\n\n"
        for line in remediation(for: finding.vulnClass) {
            out += "- \(line)\n"
        }
        out += "\n"

        let maybeRetest: Retest? = try? store.findings.latestRetest(findingID: finding.id)
        if let retest = maybeRetest {
            out += "## 复测记录\n\n"
            out += "- 结论：\(retest.verdict?.displayName ?? retest.status.displayName)\n"
            out += "- 时间：\(retest.createdAt.shortTime)\n"
            out += "- 说明：\(retest.summary.isEmpty ? retest.notes : retest.summary)\n\n"
        }

        if !exchanges.isEmpty {
            out += "## 参考流量\n\n"
            for exchange in exchanges.prefix(5) {
                out += "- `#\(exchange.id)` \(exchange.method) \(exchange.url) → \(exchange.statusCode)（\(exchange.durationMS)ms）\n"
            }
            out += "\n"
        }

        out += "---\n\n由 ARTEX Nova 生成。\n"
        return out
    }

    // MARK: Write

    public static func write(_ markdown: String, name: String) throws -> URL {
        let dir = Paths.reports()
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: " ", with: "-")
        let url = dir.appendingPathComponent("\(safe)-\(stamp).md")
        try markdown.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: Helpers

    private static func findingSection(store: Store, finding: Finding) -> String {
        var out = "### \(finding.name)\n\n"
        out += "- 严重度：\(finding.severity.displayName) · 状态：\(finding.status.displayName) · 证据：\(finding.verification.displayName) / POE \(finding.poeLevel) · 证据版本 v\(finding.evidenceVersion)\n"
        if !finding.summary.isEmpty { out += "- 摘要：\(oneLine(finding.summary, limit: 300))\n" }
        if !finding.evidence.isEmpty { out += "- 证据引用：`\(oneLine(finding.evidence, limit: 200))`\n" }
        let retest: Retest? = try? store.findings.latestRetest(findingID: finding.id)
        if let retest {
            out += "- 复测：\(retest.verdict?.displayName ?? retest.status.displayName) — \(oneLine(retest.summary, limit: 160))\n"
        }
        out += "\n"
        return out
    }

    private static func remediation(for vulnClass: String) -> [String] {
        let key = vulnClass.lowercased()
        if key.contains("info") || key.contains("disclos") {
            return ["移除或模糊化版本类响应头（Server / X-Powered-By）。",
                    "统一错误页，避免堆栈与内部路径外泄。"]
        }
        if key.contains("sqli") || key.contains("inject") {
            return ["使用参数化查询，禁止拼接 SQL。",
                    "对输入做类型与长度校验，最小权限数据库账号。",
                    "对报错与延时行为做统一处理，减少盲注信号。"]
        }
        if key.contains("xss") {
            return ["输出按上下文编码，启用 CSP。",
                    "对富文本使用白名单过滤。"]
        }
        if key.contains("ssrf") {
            return ["对出站请求做目标白名单与内网地址拦截。",
                    "关闭不必要的 URL 抓取能力，或走固定出口代理。"]
        }
        if key.contains("auth") || key.contains("idor") {
            return ["服务端逐请求校验对象归属，不依赖前端隐藏。",
                    "统一 401/403 行为，避免枚举差异。"]
        }
        if key.contains("upload") {
            return ["校验扩展名、MIME 与文件头，重命名存储。",
                    "上传目录禁止脚本执行。"]
        }
        return ["按同类漏洞的通用基线修复：输入校验、最小权限、统一错误处理。"]
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|")
    }

    private static func oneLine(_ text: String, limit: Int) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }

    private static func now() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date())
    }
}
