import Foundation

// MARK: - Shared heuristics (deterministic planner / executor used when no LLM is configured)

public enum Heuristic {
    /// First host-like token in a task goal. Falls back to a public sample host so a
    /// demo task still produces real traffic instead of fake rows.
    public static func primaryHost(_ text: String) -> String {
        // 1) An explicit URL always wins.
        let urlPattern = #"(?i)https?://([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9-]{1,63})+)"#
        if let regex = try? NSRegularExpression(pattern: urlPattern),
           let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           let range = Range(match.range(at: 1), in: text) {
            return String(text[range]).lowercased()
        }

        // 2) Otherwise take a domain-like token, but skip file names such as robots.txt.
        let fileExtensions: Set<String> = [
            "txt", "json", "xml", "html", "htm", "css", "js", "php", "jpg", "jpeg", "png",
            "gif", "svg", "zip", "tar", "gz", "env", "config", "yml", "yaml", "md", "pdf",
            "exe", "sh", "py", "rb", "go", "java", "log", "bak", "sql", "ini", "conf",
        ]
        let pattern = #"(?i)\b((?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}|\d{1,3}(?:\.\d{1,3}){3})\b"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let range = Range(match.range, in: text) else { continue }
                let token = String(text[range]).lowercased()
                let ext = token.split(separator: ".").last.map(String.init) ?? ""
                if fileExtensions.contains(ext) { continue }
                return token
            }
        }
        return "example.com"
    }

    public static func baseURL(for host: String) -> String {
        host.hasPrefix("http://") || host.hasPrefix("https://") ? host : "https://\(host)"
    }

    public static let probePaths: [String] = [
        "/", "/robots.txt", "/.well-known/security.txt", "/sitemap.xml",
        "/.git/config", "/.env", "/admin", "/api", "/swagger.json", "/actuator/health",
    ]
}

// MARK: - Planner

public struct PlannerRound: Sendable {
    public var dispatched: Int
    public var goalMet: Bool
    public var note: String
    public var usedLLM: Bool
    public var failed: Bool = false
}

public actor Planner {
    private let store: Store
    private let permission: PermissionPolicy
    private let gate: ApprovalGate
    private let emit: @Sendable (EngineEvent) -> Void

    public init(store: Store, permission: PermissionPolicy, gate: ApprovalGate, emit: @escaping @Sendable (EngineEvent) -> Void) {
        self.store = store; self.permission = permission; self.gate = gate; self.emit = emit
    }

    public func round(task: SecurityTask) async -> PlannerRound {
        let roundNo = (try? store.graph.bumpRound(task.explorationID)) ?? 0
        let chain = LLMRouter.chain(store: store, preferred: task.llmProfileID)
            .filter { !$0.baseURL.isEmpty && !$0.model.isEmpty }

        let existing = (try? store.graph.nodes(explorationID: task.explorationID, kind: .intent, limit: 500)) ?? []
        let facts = (try? store.graph.nodes(explorationID: task.explorationID, kind: .fact, limit: 500)) ?? []

        // Deterministic path: no usable LLM profile → rule-based dispatch.
        // Try at most two profiles before falling back to the rule planner.
        for profile in chain.prefix(2) {
            let llm = await runLLMPlanner(task: task, profile: profile, roundNo: roundNo)
            if !llm.failed { return llm }
        }

        if roundNo <= 1 || existing.isEmpty {
            let host = Heuristic.primaryHost(task.goal + " " + task.detail)
            let seeds: [(String, String, Int)] = [
                ("\(host) 服务指纹与响应头", "GET \(Heuristic.baseURL(for: host))/，记录状态码、Server、Content-Type、页面标题，写入 service 资产。", 8),
                ("\(host) 常见敏感路径枚举", "依次请求 robots.txt、security.txt、.git/config、.env、admin、swagger.json，把 200/403 记录为 endpoint 资产。", 7),
                ("\(host) TLS 证书与支持的 HTTP 方法", "openssl s_client 读取证书 subject/issuer/有效期；OPTIONS / 检查 Allow 头。", 5),
            ]
            var count = 0
            let goalNode = (try? store.graph.nodes(explorationID: task.explorationID, kind: .goal, limit: 1))?.first
            for (title, detail, priority) in seeds {
                if let id = try? store.graph.addNode(
                    explorationID: task.explorationID, kind: .intent, state: .open,
                    title: title, body: detail, payload: ["planner": "heuristic"], priority: priority,
                    origin: "planner"
                ) {
                    if let goalNode {
                        try? store.graph.addEdge(explorationID: task.explorationID, src: goalNode.id, dst: id, rel: .spawns)
                    }
                    count += 1
                }
            }
            emit(.graph(task.explorationID))
            try? store.activity.log(taskID: task.id, kind: .planner, title: "规则规划：派发 \(count) 个初始 intent", detail: seeds.map(\.0).joined(separator: " / "))
            return PlannerRound(dispatched: count, goalMet: false, note: "规则规划：派发 \(count) 个初始 intent", usedLLM: false)
        }

        if facts.count < 2 {
            let host = Heuristic.primaryHost(task.goal + " " + task.detail)
            let id = try? store.graph.addNode(
                explorationID: task.explorationID, kind: .intent, state: .open,
                title: "\(host) 补充验证：首页与重定向链", body: "跟随重定向，记录最终 URL、状态码与 Set-Cookie，补齐证据。",
                payload: ["planner": "heuristic"], priority: 6, origin: "planner"
            )
            if let id, let goalNode = (try? store.graph.nodes(explorationID: task.explorationID, kind: .goal, limit: 1))?.first {
                try? store.graph.addEdge(explorationID: task.explorationID, src: goalNode.id, dst: id, rel: .spawns)
            }
            emit(.graph(task.explorationID))
            return PlannerRound(dispatched: id == nil ? 0 : 1, goalMet: false, note: "事实不足，补充 1 个 intent", usedLLM: false)
        }

        // Hard floor (ARTEX semantics): never leave a task with no next step.
        let frontier = (try? store.graph.intents(explorationID: task.explorationID, states: [.open, .running])) ?? []
        if frontier.isEmpty {
            let host = Heuristic.primaryHost(task.goal + " " + task.detail)
            _ = try? store.graph.addNode(
                explorationID: task.explorationID, kind: .intent, state: .open,
                title: "\(host) 复核并收敛现有结论",
                body: "复核已记录的事实与发现，确认是否还有未覆盖的资产方向；没有则把目标标记为 met。",
                payload: ["planner": "heuristic", "floor": "1"], priority: 4, origin: "planner"
            )
            emit(.graph(task.explorationID))
            return PlannerRound(dispatched: 1, goalMet: false, note: "frontier 为空，补 1 条复核 intent", usedLLM: false)
        }
        return PlannerRound(dispatched: 0, goalMet: false, note: "无未覆盖方向（规则规划）", usedLLM: false)
    }

    private func runLLMPlanner(task: SecurityTask, profile: LLMProfile, roundNo: Int) async -> PlannerRound {
        let beforeCount = (try? store.graph.nodes(explorationID: task.explorationID, kind: .intent, limit: 500))?.count ?? 0
        let agent = (try? store.config.agent(key: "planner"))
        let scope = ScopePolicy.derive(from: task.goal + " " + task.detail)
        let workspace = Workspace.taskDirectory(taskID: task.id)
        let context = ToolContext(
            taskID: task.id, intentNodeID: nil, sessionID: "planner-\(task.id)",
            agent: "planner", workspace: workspace, store: store, scope: scope
        )
        let system = SkillStore.promptFragment(store: store) + [
            agent?.systemPrompt ?? "你是渗透测试规划者。",
            "\n任务目标：\(task.goal)",
            task.detail.isEmpty ? "" : "补充说明：\(task.detail)",
            "\n规则：每个 intent 必须能由工具验证；已存在方向不要重复；没有新方向时只调用 set_goal_state 或直接回复 DONE。",
        ].joined(separator: "\n")

        let harness = Harness(
            provider: ProviderFactory.make(profile),
            registry: .planner(),
            permission: permission,
            gate: gate,
            context: context,
            onEvent: { [emit] event in
                switch event {
                case .toolStart(let name, _):
                    emit(.log("planner → \(name)"))
                case .failed(let message):
                    emit(.log("planner 失败：\(message)"))
                default:
                    break
                }
            }
        )
        let prompt = """
        第 \(roundNo) 轮规划。先用 graph_overview 读取当前图，再决定：
        - 若目标已被证据证明：调用 set_goal_state(state="met", reason=...)。
        - 若仍存在未覆盖方向：调用 add_intent 派生 1-3 个 intent（附 detail 与 priority）。
        - 若所有方向都已穷尽：不要派生，直接回复 DONE。
        """
        try? store.activity.log(
            taskID: task.id, kind: .planner,
            title: "第 \(roundNo) 轮：调用 \(profile.name) / \(profile.model)",
            detail: "读取探索图，判断是否需要派生新 intent"
        )
        let runID = try? store.agentRuns.begin(
            taskID: task.id, intentID: nil, agent: "planner",
            model: profile.model, prompt: prompt
        )
        let result = await harness.run([LLMMessage(user: prompt)], config: HarnessConfig(
            system: system, maxTurns: 6, maxTokens: 3000,
            compactionWindow: max(6, profile.contextWindowK)
        ))
        if let runID {
            try? store.agentRuns.finish(
                runID,
                status: result.failure == nil ? "done" : "failed",
                output: result.text, reasoning: result.reasoning,
                promptTokens: result.promptTokens, completionTokens: result.completionTokens,
                error: result.failure ?? ""
            )
        }
        try? store.config.recordUsage(
            profileID: profile.id, taskID: task.id, role: "planner",
            prompt: result.promptTokens, completion: result.completionTokens
        )
        if let failure = result.failure {
            try? store.config.recordFailure(profile.id, error: failure)
        } else {
            try? store.config.recordSuccess(profile.id)
        }
        try? store.tasks.addUsage(task.id, tokens: result.promptTokens + result.completionTokens, turns: 0)

        let after = (try? store.graph.nodes(explorationID: task.explorationID, kind: .intent, limit: 500)) ?? []
        let goalNode = (try? store.graph.nodes(explorationID: task.explorationID, kind: .goal, limit: 1))?.first
        let goalMet = goalNode?.state == .met
        let dispatched = max(0, after.count - beforeCount)
        emit(.graph(task.explorationID))
        if let failure = result.failure {
            return PlannerRound(dispatched: 0, goalMet: false, note: "LLM 失败：\(failure)", usedLLM: false, failed: true)
        }
        return PlannerRound(dispatched: goalMet ? 0 : min(3, dispatched), goalMet: goalMet, note: "LLM 规划完成", usedLLM: true)
    }
}

// MARK: - Worker

public actor Worker {
    private let store: Store
    private let permission: PermissionPolicy
    private let gate: ApprovalGate
    private let emit: @Sendable (EngineEvent) -> Void

    public init(store: Store, permission: PermissionPolicy, gate: ApprovalGate, emit: @escaping @Sendable (EngineEvent) -> Void) {
        self.store = store; self.permission = permission; self.gate = gate; self.emit = emit
    }

    public func execute(task: SecurityTask, intent: GraphNode, engine: Engine? = nil) async {
        let chain = LLMRouter.chain(store: store, preferred: task.llmProfileID)
            .filter { !$0.baseURL.isEmpty && !$0.model.isEmpty }
        let scope = ScopePolicy.derive(from: task.goal + " " + task.detail)
        let workspace = Workspace.taskDirectory(taskID: task.id)
        let context = ToolContext(
            taskID: task.id, intentNodeID: intent.id, claimToken: intent.claimToken,
            engine: engine, sessionID: "worker-\(intent.id)", agent: "worker",
            workspace: workspace, store: store, scope: scope
        )
        emit(.log("worker 领取 intent #\(intent.id)：\(intent.title)"))
        try? store.activity.log(taskID: task.id, kind: .worker, title: "领取 intent #\(intent.id)", detail: intent.title)

        // Drain any operator/planner steering before the first step.
        if let engine {
            let steers = await engine.takeSteer(intent.id)
            if !steers.isEmpty {
                try? store.activity.log(
                    taskID: task.id, kind: .tool, title: "worker 收到指令",
                    detail: steers.joined(separator: " · ")
                )
                if steers.contains(where: {
                    let lower = $0.lowercased()
                    return lower.contains("stop") || $0.contains("停止") || $0.contains("放弃")
                }) {
                    if let token = intent.claimToken, !token.isEmpty {
                        _ = try? store.graph.completeIntent(intent.id, token: token, state: .blocked)
                    } else {
                        try? store.graph.updateNode(intent.id, state: .blocked, blockedReason: "收到停止指令")
                    }
                    return
                }
            }
        }

        var succeeded = false
        for profile in chain.prefix(2) {
            if await runLLMWorker(task: task, intent: intent, profile: profile, context: context) {
                succeeded = true
                break
            }
        }
        if !succeeded {
            await runHeuristicWorker(task: task, intent: intent, context: context)
        }

        // A killed worker must not flip a blocked intent back to done.
        if Task.isCancelled { return }
        if let node = try? store.graph.node(intent.id), node.state == .running {
            if let token = intent.claimToken, !token.isEmpty {
                _ = try? store.graph.completeIntent(intent.id, token: token, state: .done)
            } else {
                try? store.graph.updateNode(intent.id, state: .done)
            }
        }
        emit(.graph(task.explorationID))
    }

    private func runHeuristicWorker(task: SecurityTask, intent: GraphNode, context: ToolContext) async {
        let host = Heuristic.primaryHost(intent.title + " " + intent.body + " " + task.goal)
        let base = Heuristic.baseURL(for: host)
        let lower = (intent.title + " " + intent.body).lowercased()

        if lower.contains("路径") || lower.contains("path") {
            var hits = 0
            for path in Heuristic.probePaths {
                guard let url = URL(string: base + path) else { continue }
                let result = await runTool("http_request", input: .object([
                    "url": .string(url.absoluteString), "method": .string("GET"),
                ]), context: context)
                if result.isError { continue }
                let status = parseStatus(result.content)
                if status > 0, status != 404 {
                    hits += 1
                    _ = await runTool("record_asset", input: .object([
                        "type": .string("endpoint"), "url": .string(url.absoluteString),
                        "method": .string("GET"), "status_code": .number(Double(status)),
                        "domain": .string(host),
                    ]), context: context)
                    _ = await runTool("record_fact", input: .object([
                        "title": .string("\(path) 返回 \(status)"),
                        "detail": .string(result.content.prefix(600).description),
                        "confidence": .string("high"),
                    ]), context: context)
                }
            }
            if hits == 0 {
                _ = await runTool("record_fact", input: .object([
                    "title": .string("\(host) 常见路径全部 404/无响应"),
                    "detail": .string("探测 \(Heuristic.probePaths.count) 条路径，未发现可访问入口。"),
                    "confidence": .string("medium"),
                ]), context: context)
            }
            return
        }

        if lower.contains("tls") || lower.contains("证书") || lower.contains("方法") {
            let tls = await runTool("bash", input: .object([
                "command": .string("echo | openssl s_client -connect \(host):443 -servername \(host) 2>/dev/null | openssl x509 -noout -subject -issuer -dates 2>/dev/null || echo 'TLS 探测失败'"),
            ]), context: context)
            _ = await runTool("record_fact", input: .object([
                "title": .string("\(host) TLS 证书信息"),
                "detail": .string(String(tls.content.prefix(800))),
                "confidence": .string(tls.isError ? "low" : "high"),
            ]), context: context)
            let options = await runTool("http_request", input: .object([
                "url": .string(base + "/"), "method": .string("OPTIONS"),
            ]), context: context)
            _ = await runTool("record_fact", input: .object([
                "title": .string("\(host) OPTIONS 探测"),
                "detail": .string(String(options.content.prefix(600))),
                "confidence": .string("medium"),
            ]), context: context)
            return
        }

        // Default: fingerprint the root URL.
        let response = await runTool("http_request", input: .object([
            "url": .string(base + "/"), "method": .string("GET"),
        ]), context: context)
        let status = parseStatus(response.content)
        _ = await runTool("record_asset", input: .object([
            "type": .string("service"), "url": .string(base + "/"),
            "domain": .string(host), "status_code": .number(Double(status)),
        ]), context: context)
        _ = await runTool("record_fact", input: .object([
            "title": .string("\(host) 首页指纹：HTTP \(status)"),
            "detail": .string(String(response.content.prefix(1200))),
            "confidence": .string(status > 0 ? "high" : "low"),
        ]), context: context)

        let serverLine = response.content
            .split(separator: "\n")
            .first(where: { $0.lowercased().hasPrefix("server:") })
            .map(String.init)
        if let serverLine {
            let lower = serverLine.lowercased()
            if lower.contains("nginx") || lower.contains("cloudflare") {
                var findingInput: [String: JSONValue] = [
                    "name": .string("\(host) 暴露服务端版本指纹"),
                    "severity": .string("low"),
                    "vuln_class": .string("info-disclosure"),
                    "summary": .string("响应头暴露 Server 指纹，可辅助版本级漏洞定位。"),
                    "evidence": .string(serverLine),
                ]
                if let exchangeID = response.exchangeID {
                    findingInput["exchange_id"] = .number(Double(exchangeID))
                }
                _ = await runTool("record_finding", input: .object(findingInput), context: context)
            }
        }
    }

    @discardableResult
    private func runLLMWorker(task: SecurityTask, intent: GraphNode, profile: LLMProfile, context: ToolContext) async -> Bool {
        let agent = try? store.config.agent(key: "worker")
        let system = SkillStore.promptFragment(store: store) + [
            agent?.systemPrompt ?? "你是渗透测试执行者。",
            "\n任务目标：\(task.goal)",
            "\n你只执行这一个 intent：\(intent.title)\n\(intent.body)",
            "\n要求：每条结论必须附证据（exchange id 或命令输出）；发现漏洞用 record_finding 并附 exchange_id。",
        ].joined(separator: "\n")
        let harness = Harness(
            provider: ProviderFactory.make(profile),
            registry: .sharedWorker,
            permission: permission,
            gate: gate,
            context: context,
            onEvent: { [emit, store] event in
                switch event {
                case .toolStart(let name, _):
                    try? store.graph.heartbeat(nodeID: intent.id, token: intent.claimToken)
                    emit(.log("worker → \(name)"))
                case .toolEnd:
                    try? store.graph.heartbeat(nodeID: intent.id, token: intent.claimToken)
                case .failed(let message): emit(.log("worker 失败：\(message)"))
                case .denied(let tool, let reason): emit(.log("worker 被拦截：\(tool) — \(reason)"))
                default: break
                }
            }
        )
        let runID = try? store.agentRuns.begin(
            taskID: task.id, intentID: intent.id, agent: "worker",
            model: profile.model, prompt: "执行 intent #\(intent.id)"
        )
        let result = await harness.run(
            [LLMMessage(user: "执行 intent #\(intent.id)。先看需要什么，再调用工具，最后用 record_fact 写回事实。")],
            config: HarnessConfig(system: system, maxTurns: 14, maxTokens: 4000,
                                  compactionWindow: max(8, profile.contextWindowK))
        )
        try? store.config.recordUsage(
            profileID: profile.id, taskID: task.id, role: "worker",
            prompt: result.promptTokens, completion: result.completionTokens
        )
        if let failure = result.failure {
            try? store.config.recordFailure(profile.id, error: failure)
        } else {
            try? store.config.recordSuccess(profile.id)
        }
        try? store.tasks.addUsage(task.id, tokens: result.promptTokens + result.completionTokens, turns: 0)
        if let runID {
            try? store.agentRuns.finish(
                runID,
                status: result.failure == nil ? "done" : "failed",
                output: result.text, reasoning: result.reasoning,
                promptTokens: result.promptTokens, completionTokens: result.completionTokens,
                error: result.failure ?? ""
            )
        }
        if let failure = result.failure {
            try? store.config.recordFailure(profile.id, error: failure)
            return false
        }
        try? store.config.recordSuccess(profile.id)
        return true
    }

    /// Every heuristic action still goes through the same permission gate as an LLM tool call.
    private func runTool(_ name: String, input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let registry = Optional(ToolRegistry.sharedWorker), let tool = registry.tool(name) else {
            return .error("工具不存在 \(name)")
        }
        let decision = permission.evaluate(tool: tool, input: input, context: context)
        if !decision.allowed { return .error("权限拒绝：\(decision.reason)") }
        if decision.requiresApproval {
            let target = input["url"]?.stringValue ?? input["command"]?.stringValue ?? name
            // Layer 5: model review can clear routine approvals; a deny always wins.
            var needsHuman = true
            if permission.mode == .balanced,
               let verdict = await LLMJudge.judge(tool: name, command: target, store: store) {
                if verdict == .deny {
                    try? store.activity.log(
                        taskID: context.taskID, kind: .tool, level: "warn",
                        title: "LLM 复核拒绝", detail: target
                    )
                    return .error("LLM 复核拒绝：\(target)")
                }
                needsHuman = false
                try? store.activity.log(
                    taskID: context.taskID, kind: .tool,
                    title: "LLM 复核放行", detail: target
                )
            }
            if needsHuman {
            let approved = await gate.ask(PendingApproval(
                taskID: context.taskID, sessionID: context.sessionID, agent: context.agent,
                tool: name, command: input["url"]?.stringValue ?? input["command"]?.stringValue ?? name,
                risk: decision.reason
            ))
            if !approved { return .error("操作者拒绝：\(decision.reason)") }
            // Remember the consent at host granularity so the target gate does not
            // re-ask for every request to the same host.
            let target = input["url"]?.stringValue ?? input["command"]?.stringValue ?? ""
            for host in ShellParser.hosts(in: target) {
                try? store.config.addRule(scope: "host", pattern: host, decision: .allow)
            }
            }
        }
        if let nodeID = context.intentNodeID {
            try? store.graph.heartbeat(nodeID: nodeID, token: context.claimToken)
        }
        let started = Date()
        let result = await tool.execute(input, context: context)
        if let nodeID = context.intentNodeID {
            try? store.graph.heartbeat(nodeID: nodeID, token: context.claimToken)
        }
        if let exchangeID = result.exchangeID { emit(.traffic(exchangeID)) }
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        let summary = result.content.split(separator: "\n").prefix(3).joined(separator: " · ")
        try? store.activity.log(
            taskID: context.taskID, kind: .tool, level: result.isError ? "warn" : "info",
            title: "\(name) · \(elapsed)ms" + (result.isError ? " · 失败" : ""),
            detail: String(summary.prefix(260))
        )
        return result
    }

    private func parseStatus(_ text: String) -> Int {
        guard let range = text.range(of: "status=") else { return 0 }
        let rest = text[range.upperBound...]
        let digits = rest.prefix { $0.isNumber }
        return Int(digits) ?? 0
    }
}

// MARK: - Workspace

public enum Workspace {
    public static func root() -> URL { Paths.workspaces() }

    public static func taskDirectory(taskID: Int64) -> URL {
        let dir = root().appendingPathComponent("task-\(taskID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
