import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - bash

struct BashTool: CoreTool {
    let name = "bash"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "在任务工作目录执行 shell 命令（Kali 风格工具链可用：curl/nmap/dig/httpx 等）。输出超过 48KB 会截断。命令会经过 argv 拦截规则与审批闸门。",
            schema: JSONSchema.object([
                "command": JSONSchema.string("要执行的完整 shell 命令"),
                "timeout": JSONSchema.integer("超时秒数，默认 120"),
            ], required: ["command"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let command = input["command"]?.stringValue, !command.isEmpty else {
            return .error("缺少 command")
        }
        let timeout = max(5, min(600, input["timeout"]?.doubleValue ?? 120))
        return await ShellRunner.run(command, cwd: context.workspace, timeout: timeout)
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
    var value: Data { lock.lock(); defer { lock.unlock() }; return data }
}

enum ShellRunner {
    /// Runs bash with concurrent stdout/stderr drains. A sequential drain would deadlock
    /// as soon as the child fills the 64 KB pipe buffer, and SIGTERM alone leaves
    /// grandchildren holding the write end open, so the timeout escalates to SIGKILL
    /// and force-closes both read handles to break the blocking read.
    static func run(_ command: String, cwd: URL, timeout: TimeInterval) async -> ToolResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let shell = ShellService.current
                let process = Process()
                process.executableURL = URL(fileURLWithPath: shell.executable)
                process.arguments = shell.arguments(for: command)
                process.currentDirectoryURL = cwd
                var env = ProcessInfo.processInfo.environment
                env["TERM"] = "dumb"
                env["NOVA_SESSION"] = "1"
                env["NOVA_SHELL"] = shell.displayName
                process.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: .error("进程启动失败: \(error.localizedDescription)"))
                    return
                }

                let outBox = DataBox()
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    outBox.set(outPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    errBox.set(errPipe.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                let killer = DispatchWorkItem {
                    if process.isRunning {
                        #if os(Windows)
                        process.terminate()
                        #else
                        kill(process.processIdentifier, SIGKILL)
                        #endif
                    }
                    try? outPipe.fileHandleForReading.close()
                    try? errPipe.fileHandleForReading.close()
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                group.notify(queue: .global(qos: .userInitiated)) {
                    process.waitUntilExit()
                    killer.cancel()
                    let stdout = String(data: outBox.value, encoding: .utf8) ?? ""
                    let stderr = String(data: errBox.value, encoding: .utf8) ?? ""
                    let code = process.terminationStatus
                    var body = ""
                    if !stdout.isEmpty { body += stdout }
                    if !stderr.isEmpty { body += (body.isEmpty ? "" : "\n") + "[stderr]\n" + stderr }
                    let timedOut = !killer.isCancelled && code == -9
                    if timedOut { body += "\n[超时 \(Int(timeout))s，已 SIGKILL]" }
                    body = truncateMiddle(body, limit: 48_000)
                    continuation.resume(returning: ToolResult("exit=\(code)\n\(body)", isError: code != 0))
                }
            }
        }
    }

    static func truncateMiddle(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let half = limit / 2
        return String(text.prefix(half)) + "\n…[截断 \(text.count - limit) 字符]…\n" + String(text.suffix(half))
    }
}

// MARK: - http_request

struct HTTPRequestTool: CoreTool {
    let name = "http_request"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "发送真实 HTTP 请求并把完整的 request/response 记录进流量库（可作为发现证据）。返回状态码、关键响应头与正文片段。",
            schema: JSONSchema.object([
                "url": JSONSchema.string("完整 URL"),
                "method": JSONSchema.string("HTTP 方法", enum: ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]),
                "headers": .object(["type": .string("object"), "description": .string("请求头键值对")]),
                "body": JSONSchema.string("请求体（字符串）"),
                "follow_redirects": JSONSchema.boolean("是否跟随重定向，默认 true"),
            ], required: ["url"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let raw = input["url"]?.stringValue, let url = URL(string: raw),
              let scheme = url.scheme, ["http", "https"].contains(scheme) else {
            return .error("url 无效")
        }
        let verdict = context.scope.check(url)
        guard verdict.ok else { return .error("scope 拒绝：\(verdict.reason)") }

        let method = (input["method"]?.stringValue ?? "GET").uppercased()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        var headers: [String: String] = [:]
        if let object = input["headers"]?.objectValue {
            for (key, value) in object { if let v = value.stringValue { headers[key] = v } }
        }
        if headers["User-Agent"] == nil {
            headers["User-Agent"] = "ARTEX-Nova/0.1 (macOS; security-assessment)"
        }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body = input["body"]?.stringValue, !body.isEmpty {
            request.httpBody = Data(body.utf8)
            if headers["Content-Type"] == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }

        let started = Date()
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            var responseHeaders: [String: String] = [:]
            if let all = http?.allHeaderFields {
                for (key, value) in all { responseHeaders["\(key)"] = "\(value)" }
            }
            let mime = responseHeaders["Content-Type"] ?? ""
            // Never let a 500 MB download land in the evidence store.
            let bodyLimit = 2 * 1024 * 1024
            let storedBody = data.count > bodyLimit ? data.prefix(bodyLimit) : data
            let exchange = Exchange(
                taskID: context.taskID, sessionID: context.sessionID, method: method,
                url: raw, host: url.host ?? "", path: url.path.isEmpty ? "/" : url.path,
                statusCode: status, requestHeaders: headers, requestBody: request.httpBody ?? Data(),
                responseHeaders: responseHeaders, responseBody: storedBody, mime: mime,
                durationMS: elapsed, source: "tool", createdAt: Date()
            )
            let exchangeID = try? context.store.traffic.record(exchange)

            var summary = "status=\(status) time=\(elapsed)ms bytes=\(data.count) mime=\(mime)\n"
            let interesting = ["server", "content-type", "content-length", "location", "set-cookie", "x-powered-by"]
            for key in interesting {
                if let value = responseHeaders.first(where: { $0.key.lowercased() == key })?.value {
                    summary += "\(key): \(value)\n"
                }
            }
            let body = String(data: data.prefix(12_000), encoding: .utf8) ?? "<binary \(data.count) bytes>"
            summary += "\n" + body
            if data.count > bodyLimit {
                summary += "\n[响应 \(data.count) 字节，入库已截断至 \(bodyLimit)]"
            }
            return ToolResult(summary, isError: status == 0, exchangeID: exchangeID)
        } catch {
            return .error("请求失败: \(error.localizedDescription)")
        }
    }
}

// MARK: - web_fetch

struct WebFetchTool: CoreTool {
    let name = "web_fetch"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "抓取网页并提取可读正文（去脚本/样式/标签），用于侦察与文档阅读。",
            schema: JSONSchema.object(["url": JSONSchema.string("完整 URL")], required: ["url"])
        )
    }

    var isMutating: Bool { false }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let raw = input["url"]?.stringValue, let url = URL(string: raw) else { return .error("url 无效") }
        let verdict = context.scope.check(url)
        guard verdict.ok else { return .error("scope 拒绝：\(verdict.reason)") }

        var request = URLRequest(url: url)
        request.timeoutInterval = 45
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) ARTEX-Nova/0.1", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let html = String(data: data.prefix(2_000_000), encoding: .utf8) ?? ""
            let title = firstMatch(html, #"<title[^>]*>([^<]{0,300})</title>"#) ?? ""
            let text = stripHTML(html)
            let clipped = String(text.prefix(6000))
            let fetchLimit = 2 * 1024 * 1024
            let storedBody = data.count > fetchLimit ? data.prefix(fetchLimit) : data
            if let exchangeID = try? context.store.traffic.record(Exchange(
                taskID: context.taskID, sessionID: context.sessionID, method: "GET", url: raw,
                host: url.host ?? "", path: url.path, statusCode: http?.statusCode ?? 0,
                requestHeaders: ["User-Agent": "ARTEX-Nova"], responseHeaders: [:],
                responseBody: storedBody, mime: "text/html", durationMS: 0, source: "fetch"
            )) {
                return ToolResult("title=\(title)\nstatus=\(http?.statusCode ?? 0)\n\n\(clipped)", exchangeID: exchangeID)
            }
            return ToolResult("title=\(title)\n\n\(clipped)")
        } catch {
            return .error("抓取失败: \(error.localizedDescription)")
        }
    }

    private func firstMatch(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func stripHTML(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: "(?is)<script.*?</script>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<style.*?</style>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<!--.*?-->", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?s)<[^>]+>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - graph tools

struct GraphOverviewTool: CoreTool {
    let name = "graph_overview"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "读取当前任务的探索图与资产概览：目标、轮次、各节点数量、待执行/进行中 intent、最近事实与发现。规划前必读。",
            schema: JSONSchema.object([:])
        )
    }

    var isMutating: Bool { false }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else {
            return .error("缺少任务上下文")
        }
        let store = context.store
        let counts = (try? store.graph.kindCounts(explorationID: task.explorationID)) ?? [:]
        let intents = (try? store.graph.intents(explorationID: task.explorationID, states: [.open, .running])) ?? []
        let facts = (try? store.graph.nodes(explorationID: task.explorationID, kind: .fact, limit: 12)) ?? []
        let findings = (try? store.findings.all(taskID: taskID, limit: 12)) ?? []
        let assets = (try? store.graph.assets(limit: 20)) ?? []

        let payload: [String: Any] = [
            "goal": task.goal,
            "status": task.status.rawValue,
            "round": (try? store.graph.exploration(task.explorationID))?.roundNo ?? 0,
            "counts": Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) }),
            "open_intents": intents.map { ["id": $0.id, "title": $0.title, "state": $0.state.rawValue, "priority": $0.priority] },
            "recent_facts": facts.map { ["id": $0.id, "title": $0.title, "detail": String($0.body.prefix(400))] },
            "findings": findings.map { ["name": $0.name, "severity": $0.severity.rawValue, "status": $0.status.rawValue] },
            "known_assets": assets.map { ["type": $0.type.rawValue, "name": $0.displayName, "status": $0.statusCode ?? 0] },
        ]
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return ToolResult(String(data: data, encoding: .utf8) ?? "{}")
    }
}

struct AddIntentTool: CoreTool {
    let name = "add_intent"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "向探索图派生一个新的可执行意图（intent）。每个 intent 必须是一步可验证的动作，不要重复已穷尽的方向。",
            schema: JSONSchema.object([
                "title": JSONSchema.string("一句话描述要验证什么"),
                "detail": JSONSchema.string("执行要点：目标资产、工具、期望产出"),
                "priority": JSONSchema.integer("优先级 0-10，默认 5"),
                "asset_ids": JSONSchema.array("绑定到哪些资产 id", of: .object(["type": .string("integer")])),
            ], required: ["title"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else {
            return .error("缺少任务上下文")
        }
        guard let title = input["title"]?.stringValue, !title.isEmpty else { return .error("缺少 title") }
        let detail = input["detail"]?.stringValue ?? ""
        let priority = input["priority"]?.intValue ?? 5
        let store = context.store
        do {
            let nodeID = try store.graph.addNode(
                explorationID: task.explorationID, kind: .intent, state: .open,
                title: title, body: detail, payload: ["source": context.agent], priority: priority,
                origin: context.sessionID, owner: nil
            )
            if let goals = try? store.graph.nodes(explorationID: task.explorationID, kind: .goal, limit: 1),
               let goalNode = goals.first {
                try store.graph.addEdge(explorationID: task.explorationID, src: goalNode.id, dst: nodeID, rel: .spawns)
            }
            if let ids = input["asset_ids"]?.arrayValue {
                for value in ids {
                    if let assetID = value.intValue {
                        try store.graph.anchor(nodeID: nodeID, assetID: Int64(assetID))
                    }
                }
            }
            return ToolResult("intent #\(nodeID) 已入队：\(title)")
        } catch {
            return .error("写图失败: \(error.localizedDescription)")
        }
    }
}

struct RecordFactTool: CoreTool {
    let name = "record_fact"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "把一条已被证据支撑的事实写回探索图。必须附上证据来源（命令输出或 exchange id）。",
            schema: JSONSchema.object([
                "title": JSONSchema.string("事实标题"),
                "detail": JSONSchema.string("事实内容与证据摘要"),
                "confidence": JSONSchema.string("high / medium / low", enum: ["high", "medium", "low"]),
            ], required: ["title", "detail"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else { return .error("缺少任务上下文") }
        guard let title = input["title"]?.stringValue, !title.isEmpty else { return .error("缺少 title") }
        let detail = input["detail"]?.stringValue ?? ""
        let store = context.store
        do {
            let nodeID = try store.graph.addNode(
                explorationID: task.explorationID, kind: .fact, state: .confirmed,
                title: title, body: detail,
                payload: ["confidence": input["confidence"]?.stringValue ?? "medium", "source": context.agent],
                origin: context.sessionID
            )
            if let intentID = context.intentNodeID {
                try store.graph.addEdge(explorationID: task.explorationID, src: intentID, dst: nodeID, rel: .yields)
            }
            return ToolResult("fact #\(nodeID) 已记录")
        } catch {
            return .error("写图失败: \(error.localizedDescription)")
        }
    }
}

struct RecordFindingTool: CoreTool {
    let name = "record_finding"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "记录一个漏洞发现。附上 exchange_id 即可绑定 request/response 证据并自动做证据校验（POE）。",
            schema: JSONSchema.object([
                "name": JSONSchema.string("漏洞名称"),
                "severity": JSONSchema.string("严重程度", enum: ["critical", "high", "medium", "low", "info"]),
                "vuln_class": JSONSchema.string("漏洞类别，如 sqli / xss / ssrf / auth"),
                "summary": JSONSchema.string("影响与触发条件"),
                "evidence": JSONSchema.string("证据引用：请求/响应关键片段"),
                "exchange_id": JSONSchema.integer("绑定的流量记录 id（可选）"),
            ], required: ["name", "severity", "summary"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else { return .error("缺少任务上下文") }
        guard let name = input["name"]?.stringValue, !name.isEmpty else { return .error("缺少 name") }
        let severity = Severity(rawValue: input["severity"]?.stringValue ?? "info") ?? .info
        let finding = Finding(
            taskID: taskID, nodeID: context.intentNodeID,
            vulnClass: input["vuln_class"]?.stringValue ?? "",
            name: name, severity: severity,
            summary: input["summary"]?.stringValue ?? "",
            evidence: input["evidence"]?.stringValue ?? "",
            worker: context.agent
        )
        let store = context.store
        do {
            var boundExchangeID: Int64?
            if let exchangeID = input["exchange_id"]?.intValue {
                guard let exchange = try store.traffic.get(Int64(exchangeID)),
                      exchange.taskID == taskID else {
                    return .error("证据不属于当前任务")
                }
                boundExchangeID = Int64(exchangeID)
            }
            if let existing = try store.findings.all(taskID: taskID, search: name, limit: 5)
                .first(where: { $0.name == name && $0.taskID == taskID }) {
                return ToolResult("finding #\(existing.id) 已存在（同名去重）")
            }
            let findingID = try store.findings.insert(finding)
            if let boundExchangeID {
                try store.findings.bind(findingID: findingID, exchangeID: boundExchangeID, quote: finding.evidence)
                _ = try store.findings.verify(findingID)
            }
            let nodeID = try store.graph.addNode(
                explorationID: task.explorationID, kind: .finding, state: .confirmed,
                title: name, body: finding.summary,
                payload: ["severity": severity.rawValue, "finding_id": "\(findingID)"],
                origin: context.sessionID
            )
            if let intentID = context.intentNodeID {
                try store.graph.addEdge(explorationID: task.explorationID, src: intentID, dst: nodeID, rel: .proves)
            }
            return ToolResult("finding #\(findingID) 已记录（\(severity.displayName)）")
        } catch {
            return .error("写库失败: \(error.localizedDescription)")
        }
    }
}

struct RecordAssetTool: CoreTool {
    let name = "record_asset"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "把侦察到的资产写入资产图并锚定到当前 intent。去重键由程序计算。",
            schema: JSONSchema.object([
                "type": JSONSchema.string("资产类型", enum: AssetType.allCases.map(\.rawValue)),
                "domain": JSONSchema.string("域名"),
                "url": JSONSchema.string("完整 URL"),
                "ip": JSONSchema.string("IP 地址"),
                "port": JSONSchema.integer("端口"),
                "method": JSONSchema.string("HTTP 方法"),
                "status_code": JSONSchema.integer("HTTP 状态码"),
                "title": JSONSchema.string("页面标题"),
            ], required: ["type"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let rawType = input["type"]?.stringValue, let type = AssetType(rawValue: rawType) else {
            return .error("type 无效")
        }
        var asset = Asset(
            type: type,
            domain: input["domain"]?.stringValue,
            rootDomain: input["domain"]?.stringValue,
            ip: input["ip"]?.stringValue,
            port: input["port"]?.intValue,
            url: input["url"]?.stringValue,
            method: input["method"]?.stringValue,
            statusCode: input["status_code"]?.intValue,
            pageTitle: input["title"]?.stringValue,
            taskIDs: context.taskID.map { [$0] } ?? []
        )
        if asset.serviceType == nil, type == .service { asset.serviceType = "http" }
        let store = context.store
        do {
            let assetID = try store.graph.upsertAsset(asset)
            if let intentID = context.intentNodeID {
                try store.graph.anchor(nodeID: intentID, assetID: assetID)
            }
            return ToolResult("asset #\(assetID) 已写入资产图：\(asset.displayName)")
        } catch {
            return .error("写资产失败: \(error.localizedDescription)")
        }
    }
}

struct SearchTrafficTool: CoreTool {
    let name = "search_traffic"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "在已抓取的流量库中全文检索（FTS5），用于复用前序 worker 的证据，避免重复请求。",
            schema: JSONSchema.object([
                "query": JSONSchema.string("检索词"),
                "limit": JSONSchema.integer("最多返回条数，默认 20"),
            ], required: ["query"])
        )
    }

    var isMutating: Bool { false }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let query = input["query"]?.stringValue, !query.isEmpty else { return .error("缺少 query") }
        let limit = input["limit"]?.intValue ?? 20
        guard let hits = try? context.store.traffic.search(query, limit: limit), !hits.isEmpty else {
            return ToolResult("未命中任何流量记录")
        }
        let lines = hits.map { "\($0.id) \($0.method) \($0.url) -> \($0.statusCode) (\($0.durationMS)ms)" }
        return ToolResult(lines.joined(separator: "\n"))
    }
}

struct SetGoalStateTool: CoreTool {
    let name = "set_goal_state"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "标记探索目标状态：met（已证明）会结束任务，abandoned（放弃）需要理由。",
            schema: JSONSchema.object([
                "state": JSONSchema.string("目标状态", enum: ["met", "abandoned"]),
                "reason": JSONSchema.string("结论理由"),
            ], required: ["state", "reason"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else { return .error("缺少任务上下文") }
        let state = input["state"]?.stringValue ?? "met"
        let reason = input["reason"]?.stringValue ?? ""
        let store = context.store
        do {
            let goals = try store.graph.nodes(explorationID: task.explorationID, kind: .goal, limit: 1)
            if let goal = goals.first {
                try store.graph.updateNode(goal.id, state: state == "met" ? .met : .abandoned, body: reason)
            }
            try store.graph.setExplorationStatus(task.explorationID, status: state == "met" ? "achieved" : "failed")
            try store.tasks.setStatus(taskID, state == "met" ? .done : .failed)
            return ToolResult("目标状态已置为 \(state)")
        } catch {
            return .error("更新目标失败: \(error.localizedDescription)")
        }
    }
}


// MARK: - Closed-loop tools

/// Marks the goal proven. Unlike `set_goal_state`, it refuses to conclude without
/// at least one finding or fact in the graph.
struct ProveGoalTool: CoreTool {
    let name = "prove_goal"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "在已有证据（至少一条发现或事实）的前提下证明目标达成，写入结论并结束任务。没有证据会被拒绝。",
            schema: JSONSchema.object([
                "conclusion": JSONSchema.string("一句话结论"),
                "evidence": JSONSchema.string("引用的证据（发现名/事实标题/exchange id）"),
            ], required: ["conclusion"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else {
            return .error("缺少任务上下文")
        }
        let findings = (try? context.store.findings.all(taskID: taskID, limit: 10)) ?? []
        let facts = (try? context.store.graph.nodes(explorationID: task.explorationID, kind: .fact, limit: 10)) ?? []
        guard !findings.isEmpty || !facts.isEmpty else {
            return .error("没有可支撑结论的证据：至少需要一条发现或事实")
        }
        let conclusion = input["conclusion"]?.stringValue ?? ""
        let evidence = input["evidence"]?.stringValue ?? ""
        if let goals = try? context.store.graph.nodes(explorationID: task.explorationID, kind: .goal, limit: 1),
           let goal = goals.first {
            try? context.store.graph.updateNode(goal.id, state: .met, body: conclusion)
        }
        try? context.store.graph.setExplorationStatus(task.explorationID, status: "achieved")
        try? context.store.tasks.setStatus(taskID, .done)
        try? context.store.activity.log(
            taskID: taskID, kind: .planner, title: "目标已证明", detail: "\(conclusion) \(evidence)"
        )
        return ToolResult("目标已证明：\(conclusion)（\(findings.count) 条发现 / \(facts.count) 条事实）")
    }
}

/// Read-only coverage gap listing.
struct UntestedAssetsTool: CoreTool {
    let name = "list_untested_assets"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "列出尚未被任何 intent 覆盖的资产（最多 20 条），用于补足覆盖度。",
            schema: JSONSchema.object([:])
        )
    }

    var isMutating: Bool { false }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        let assets = (try? context.store.graph.untestedAssets(limit: 20)) ?? []
        guard !assets.isEmpty else { return ToolResult("所有资产都已被覆盖") }
        let lines = assets.map { "\($0.type.rawValue) \($0.displayName)" }
        return ToolResult("未覆盖资产 \(assets.count) 个：\n" + lines.joined(separator: "\n"))
    }
}

/// Bulk asset insertion from scan output.
struct InsertAssetsTool: CoreTool {
    let name = "insert_assets"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "批量写入资产（来自扫描器输出）。每条至少提供 type 与 url/domain/ip 之一。",
            schema: JSONSchema.object([
                "assets": JSONSchema.array("资产数组", of: JSONSchema.object([
                    "type": JSONSchema.string("资产类型", enum: AssetType.allCases.map(\.rawValue)),
                    "url": JSONSchema.string("URL"),
                    "domain": JSONSchema.string("域名"),
                    "ip": JSONSchema.string("IP"),
                    "status_code": JSONSchema.integer("状态码"),
                ])),
            ], required: ["assets"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let items = input["assets"]?.arrayValue, !items.isEmpty else {
            return .error("缺少 assets 数组")
        }
        var inserted = 0
        for item in items.prefix(200) {
            guard let type = item["type"]?.stringValue.flatMap(AssetType.init(rawValue:)) else { continue }
            let url = item["url"]?.stringValue
            let domain = item["domain"]?.stringValue
            let ip = item["ip"]?.stringValue
            guard url != nil || domain != nil || ip != nil else { continue }
            let asset = Asset(
                type: type, domain: domain, rootDomain: domain, ip: ip, url: url,
                statusCode: item["status_code"]?.intValue,
                taskIDs: context.taskID.map { [$0] } ?? []
            )
            if let id = try? context.store.graph.upsertAsset(asset) {
                if let intentID = context.intentNodeID {
                    try? context.store.graph.anchor(nodeID: intentID, assetID: id)
                }
                inserted += 1
            }
        }
        return ToolResult("已写入 \(inserted) 条资产（提交 \(items.count) 条）")
    }
}

/// Read-only lease view: how many intents are queued/running/done and who holds them.
struct LeaseStatusTool: CoreTool {
    let name = "lease_status"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "查看当前任务的意图租约状态：待执行、执行中（含领取者）、完成、阻塞的数量。",
            schema: JSONSchema.object([:])
        )
    }

    var isMutating: Bool { false }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else {
            return .error("缺少任务上下文")
        }
        let nodes = (try? context.store.graph.nodes(explorationID: task.explorationID, kind: .intent, limit: 500)) ?? []
        let open = nodes.filter { $0.state == .open }.count
        let running = nodes.filter { $0.state == .running }.count
        let done = nodes.filter { $0.state == .done }.count
        let blocked = nodes.filter { $0.state == .blocked }.count
        let holders = nodes.filter { $0.state == .running }
            .compactMap { $0.owner }
            .sorted()
        return ToolResult("""
        intent 共 \(nodes.count)：待执行 \(open) / 执行中 \(running) / 完成 \(done) / 阻塞 \(blocked)
        领取者：\(holders.isEmpty ? "无" : holders.joined(separator: ", "))
        """)
    }
}

/// Marks assets as covered by anchoring them to the current intent.
struct RecordCoverageTool: CoreTool {
    let name = "record_coverage"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "把一批资产标记为已覆盖（锚定到当前 intent）。只接受属于当前任务的资产 id。",
            schema: JSONSchema.object([
                "asset_ids": JSONSchema.array("资产 id 列表", of: JSONSchema.integer("id")),
            ], required: ["asset_ids"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let intentID = context.intentNodeID else {
            return .error("缺少任务或 intent 上下文")
        }
        let ids = (input["asset_ids"]?.arrayValue ?? []).compactMap { $0.intValue }
        guard !ids.isEmpty else { return .error("缺少 asset_ids") }
        var anchored = 0
        for id in ids {
            guard let asset = try? context.store.graph.asset(Int64(id)),
                  asset.taskIDs.contains(taskID) else { continue }
            try? context.store.graph.anchor(nodeID: intentID, assetID: Int64(id))
            anchored += 1
        }
        return ToolResult("已标记 \(anchored)/\(ids.count) 条资产为已覆盖")
    }
}

/// Parses nmap plain-text output into assets.
struct IngestScanOutputTool: CoreTool {
    let name = "ingest_scan_output"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "解析 nmap 文本输出（Nmap scan report / PORT STATE SERVICE），批量写入资产。",
            schema: JSONSchema.object([
                "output": JSONSchema.string("nmap 原始输出"),
            ], required: ["output"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID else { return .error("缺少任务上下文") }
        guard let text = input["output"]?.stringValue, !text.isEmpty else {
            return .error("缺少 output")
        }
        let lines = text.components(separatedBy: "\n")
        var currentHost: String?
        var currentIP: String?
        var inserted = 0

        let hostPattern = #"Nmap scan report for ([^\s(]+)(?: \(([\d\.]+)\))?"#
        let portPattern = #"^(\d+)/(tcp|udp)\s+(\w+)\s+(\S+)"#

        for line in lines {
            if let regex = try? NSRegularExpression(pattern: hostPattern),
               let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                currentHost = Range(match.range(at: 1), in: line).map { String(line[$0]) }
                currentIP = Range(match.range(at: 2), in: line).map { String(line[$0]) }
                continue
            }
            guard let host = currentHost,
                  let regex = try? NSRegularExpression(pattern: portPattern),
                  let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let portRange = Range(match.range(at: 1), in: line),
                  let serviceRange = Range(match.range(at: 4), in: line) else { continue }

            let port = Int(line[portRange]) ?? 0
            let service = String(line[serviceRange])
            let asset = Asset(
                type: .service, domain: host, rootDomain: host, ip: currentIP,
                port: port, serviceName: service, taskIDs: [taskID]
            )
            if let id = try? context.store.graph.upsertAsset(asset) {
                if let intentID = context.intentNodeID {
                    try? context.store.graph.anchor(nodeID: intentID, assetID: id)
                }
                inserted += 1
            }
        }
        guard inserted > 0 else { return .error("没有解析到可写入的服务（需要 nmap 文本输出）") }
        return ToolResult("已从扫描输出写入 \(inserted) 条服务资产")
    }
}

/// Planner-side control over a running worker.
struct KillWorkTool: CoreTool {
    let name = "kill_work"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "终止一个正在执行的 intent：取消其 worker 并把意图置为阻塞。用于方向证伪或重复劳动。",
            schema: JSONSchema.object([
                "intent_id": JSONSchema.integer("intent 节点 id"),
                "reason": JSONSchema.string("终止理由"),
            ], required: ["intent_id"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let raw = input["intent_id"]?.intValue else { return .error("缺少 intent_id") }
        guard let engine = context.engine else { return .error("缺少引擎上下文") }
        let reason = input["reason"]?.stringValue ?? "规划者终止"
        await engine.killIntent(Int64(raw), reason: reason)
        return ToolResult("已终止 intent #\(raw)：\(reason)")
    }
}


/// Planner-side steering of a running worker.
struct SteerWorkTool: CoreTool {
    let name = "steer_work"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "向正在执行的 intent 注入一条指令（例如缩小范围或停止）。含“停止/放弃/stop”会让 worker 提前结束。",
            schema: JSONSchema.object([
                "intent_id": JSONSchema.integer("intent 节点 id"),
                "message": JSONSchema.string("指令内容"),
            ], required: ["intent_id", "message"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let raw = input["intent_id"]?.intValue,
              let message = input["message"]?.stringValue else {
            return .error("缺少 intent_id 或 message")
        }
        guard let engine = context.engine else { return .error("缺少引擎上下文") }
        await engine.steer(intentID: Int64(raw), message: message)
        return ToolResult("已向 intent #\(raw) 注入指令：\(message)")
    }
}

// MARK: - Read helpers

struct ListAssetsTool: CoreTool {
    let name = "list_assets"

    var spec: ToolSpec {
        ToolSpec(name: name, description: "列出当前任务的资产（最多 50 条）。", schema: JSONSchema.object([:]))
    }
    var isMutating: Bool { false }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else {
            return .error("缺少任务上下文")
        }
        let assets = (try? context.store.graph.assets(explorationID: task.explorationID, limit: 50)) ?? []
        guard !assets.isEmpty else { return ToolResult("暂无资产") }
        return ToolResult(assets.map { "\($0.type.rawValue) \($0.displayName)" }.joined(separator: "\n"))
    }
}

struct ListFindingsTool: CoreTool {
    let name = "list_findings"

    var spec: ToolSpec {
        ToolSpec(name: name, description: "列出当前任务的发现（名称/严重度/证据状态）。", schema: JSONSchema.object([:]))
    }
    var isMutating: Bool { false }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID else { return .error("缺少任务上下文") }
        let findings = (try? context.store.findings.all(taskID: taskID, limit: 50)) ?? []
        guard !findings.isEmpty else { return ToolResult("暂无发现") }
        return ToolResult(findings.map {
            "#\($0.id) \($0.name) · \($0.severity.displayName) · \($0.verification.displayName) POE \($0.poeLevel)"
        }.joined(separator: "\n"))
    }
}

struct ReadFileTool: CoreTool {
    let name = "read_file"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "读取任务工作区内的文本文件（最多 8KB）。只接受相对路径，不能跳出工作区。",
            schema: JSONSchema.object(["path": JSONSchema.string("相对路径")], required: ["path"])
        )
    }
    var isMutating: Bool { false }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let path = input["path"]?.stringValue, !path.isEmpty else { return .error("缺少 path") }
        let root = context.workspace.standardizedFileURL
        let file = root.appendingPathComponent(path).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/") else { return .error("路径越界") }
        guard let data = try? Data(contentsOf: file) else { return .error("文件不存在或不可读") }
        let text = String(data: data.prefix(8_192), encoding: .utf8) ?? "<binary>"
        return ToolResult(text)
    }
}

struct RecordHintTool: CoreTool {
    let name = "record_hint"

    var spec: ToolSpec {
        ToolSpec(
            name: name,
            description: "记录一条待验证线索（hint 节点），供后续 intent 参考。",
            schema: JSONSchema.object(["text": JSONSchema.string("线索内容")], required: ["text"])
        )
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let taskID = context.taskID, let task = try? context.store.tasks.get(taskID) else {
            return .error("缺少任务上下文")
        }
        guard let text = input["text"]?.stringValue, !text.isEmpty else { return .error("缺少 text") }
        let id = try? context.store.graph.addNode(
            explorationID: task.explorationID, kind: .hint, state: .open,
            title: String(text.prefix(80)), body: text,
            payload: ["source": context.agent], priority: 2, origin: context.agent
        )
        if let intentID = context.intentNodeID, let id {
            try? context.store.graph.addEdge(explorationID: task.explorationID, src: intentID, dst: id, rel: .spawns)
        }
        return ToolResult("已记录线索 #\(id ?? 0)")
    }
}
