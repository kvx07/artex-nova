import Foundation

/// JSON routes over the same Store/Engine the app uses.
/// Anything a Windows front-end needs is here: status, tasks, findings, evidence,
/// reports, retests, approvals and a server-sent-events stream.
public actor NovaAPI {
    public let store: Store
    public let engine: Engine
    private let authority = CertificateAuthority()
    private var proxy: ProxyServer?

    public init(store: Store, engine: Engine) {
        self.store = store
        self.engine = engine
    }

    // MARK: Routing

    public func handle(_ request: HTTPRequest) async -> HTTPResponse {
        do {
            return try await route(request)
        } catch {
            return .error(error.localizedDescription, status: 500)
        }
    }

    private func route(_ request: HTTPRequest) async throws -> HTTPResponse {
        let parts = request.path.split(separator: "/").map(String.init)
        let method = request.method.uppercased()

        if parts == ["health"], method == "GET" {
            return .json([
                "status": "ok",
                "version": NovaVersion.current,
                "shell": ShellService.current.displayName,
                "database": store.db.path,
            ])
        }

        if parts == ["api", "status"], method == "GET" {
            let counts = try store.counts()
            return .json([
                "assets": counts.assets,
                "tasks": counts.tasks,
                "running_tasks": counts.runningTasks,
                "findings": counts.findings,
                "confirmed_findings": counts.confirmedFindings,
                "exchanges": counts.exchanges,
                "intents": counts.intents,
                "open_intents": counts.openIntents,
                "pending_approvals": counts.pendingApprovals,
            ])
        }

        if parts == ["api", "maintenance", "prune"], method == "POST" {
            let days = (request.jsonBody()["days"] as? NSNumber)?.intValue ?? 30
            do {
                let deleted = try store.traffic.prune(olderThanDays: days)
                return .json(["deleted": deleted, "days": days])
            } catch {
                return .error(error.localizedDescription, status: 500)
            }
        }

        if parts == ["api", "proxy", "start"], method == "POST" {
            let body = request.jsonBody()
            let port = UInt16((body["port"] as? NSNumber)?.uint16Value ?? 8888)
            let taskID = (body["task_id"] as? NSNumber)?.int64Value
            let intercept = body["intercept"] as? Bool ?? false
            let server = ProxyServer(store: store, taskID: taskID, intercept: intercept)
            do {
                let bound = try await server.start(port: port)
                self.proxy = server
                return .json(["running": true, "port": bound, "task_id": taskID ?? 0])
            } catch {
                return .error(error.localizedDescription, status: 500)
            }
        }

        if parts == ["api", "proxy", "stop"], method == "POST" {
            if let proxy { await proxy.stop() }
            self.proxy = nil
            return .json(["running": false])
        }

        if parts == ["api", "proxy", "status"], method == "GET" {
            guard let proxy else { return .json(["running": false]) }
            let status = await proxy.status()
            return .json([
                "running": status.running,
                "port": status.port,
                "recorded": status.recorded,
                "mitm": status.mitm,
                "streaming": status.streaming,
                "websocket": status.websocket,
                "task_id": status.taskID ?? 0,
            ])
        }

        if parts == ["api", "ca", "info"], method == "GET" {
            do {
                let identity = try await authority.ensureCA()
                return .json([
                    "common_name": identity.host,
                    "sha256": identity.fingerprintSHA256,
                    "not_after": ISO8601DateFormatter().string(from: identity.notAfter),
                    "directory": Paths.appSupport().appendingPathComponent("ca").path,
                ])
            } catch {
                return .error(error.localizedDescription, status: 500)
            }
        }

        if parts == ["api", "ca", "cert"], method == "GET" {
            do {
                return .text(try await authority.caPEM(), contentType: "application/x-pem-file; charset=utf-8")
            } catch {
                return .error(error.localizedDescription, status: 500)
            }
        }

        if parts == ["api", "ca", "leaf"], method == "POST" {
            let host = request.query["host"] ?? (request.jsonBody()["host"] as? String)
            guard let host, !host.isEmpty else { return .error("缺少 host", status: 400) }
            do {
                let identity = try await authority.leaf(for: host)
                return .json([
                    "host": identity.host,
                    "sha256": identity.fingerprintSHA256,
                    "not_after": ISO8601DateFormatter().string(from: identity.notAfter),
                    "pem": try await authority.leafPEM(for: host),
                ])
            } catch {
                return .error(error.localizedDescription, status: 500)
            }
        }

        if parts == ["api", "tasks"] {
            if method == "GET" {
                let tasks = try store.tasks.all(limit: 200)
                return .json(tasks.map(Self.taskJSON))
            }
            if method == "POST" {
                let body = request.jsonBody()
                guard let goal = body["goal"] as? String, !goal.isEmpty else {
                    return .error("缺少 goal", status: 400)
                }
                let name = (body["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(goal.prefix(28))
                let detail = body["detail"] as? String ?? ""
                let rounds = body["rounds"] as? Int ?? 6
                await engine.configure(maxRounds: max(1, rounds), intentsPerRound: 3)
                if body["autonomous"] as? Bool == true {
                    await engine.setPermissionMode(.autonomous)
                }
                let task = try await engine.createTask(name: name, goal: goal, detail: detail)
                let shouldRun = body["run"] as? Bool ?? true
                if shouldRun {
                    Task { await self.engine.start(task.id) }
                }
                return .json(Self.taskJSON(task), status: 201)
            }
        }

        if parts.count == 3, parts[0] == "api", parts[1] == "tasks", let id = Int64(parts[2]), method == "GET" {
            guard let task = try store.tasks.get(id) else { return .error("任务不存在", status: 404) }
            let nodes = try store.graph.nodes(explorationID: task.explorationID, limit: 4000)
            let findings = try store.findings.all(taskID: id, limit: 200)
            let exchanges = try store.traffic.all(taskID: id, limit: 200)
            let intents = nodes.filter { $0.kind == .intent }
            let facts = nodes.filter { $0.kind == .fact }
            let roundNo = (try store.graph.exploration(task.explorationID))?.roundNo ?? 0
            let counts: [String: Int] = [
                "intents": intents.count,
                "facts": facts.count,
                "findings": findings.count,
                "exchanges": exchanges.count,
            ]
            let payload: [String: Any] = [
                "task": Self.taskJSON(task),
                "round": roundNo,
                "counts": counts,
                "intents": intents.map(Self.nodeJSON),
                "findings": findings.map(Self.findingJSON),
            ]
            return .json(payload)
        }

        if parts == ["api", "findings"], method == "GET" {
            let taskID = request.query["task_id"].flatMap(Int64.init)
            let items = try store.findings.all(taskID: taskID, limit: 300)
            return .json(items.map(Self.findingJSON))
        }

        if parts.count == 3, parts[0] == "api", parts[1] == "findings", let id = Int64(parts[2]), method == "GET" {
            guard let finding = try store.findings.get(id) else { return .error("发现不存在", status: 404) }
            let bindings = try store.findings.bindings(findingID: id)
            let retests = try store.findings.retests(findingID: id)
            return .json([
                "finding": Self.findingJSON(finding),
                "bindings": bindings.map { ["exchange_id": $0.exchangeID, "quote": $0.quote] },
                "retests": retests.map(Self.retestJSON),
            ])
        }

        if parts.count == 4, parts[0] == "api", parts[1] == "findings", let id = Int64(parts[2]), parts[3] == "retest" {
            guard method == "POST" else { return .error("只支持 POST", status: 405) }
            let outcome = await engine.runRetest(findingID: id)
            return .json([
                "retest_id": outcome.retestID,
                "verdict": outcome.verdict.rawValue,
                "summary": outcome.summary,
                "exchange_ids": outcome.exchangeIDs,
            ])
        }

        if parts == ["api", "coverage"], method == "GET" {
            let rows = try store.graph.coverageByType()
            return .json([
                "by_type": rows.map { ["type": $0.0.rawValue, "total": $0.1, "covered": $0.2] },
            ])
        }

        if parts == ["api", "approvals"], method == "GET" {
            let pending = await engine.pendingApprovals()
            return .json(pending.map { item in
                [
                    "id": item.id,
                    "task_id": item.taskID ?? 0,
                    "tool": item.tool,
                    "command": item.command,
                    "risk": item.risk,
                    "state": item.state,
                ] as [String: Any]
            })
        }

        if parts == ["api", "assets"], method == "GET" {
            let type = request.query["type"].flatMap(AssetType.init(rawValue:))
            let search = request.query["q"] ?? ""
            let items = try store.graph.assets(type: type, search: search, limit: 300)
            return .json(items.map(Self.assetJSON))
        }

        if parts == ["api", "traffic", "import"], method == "POST" {
            let taskID = request.query["task_id"].flatMap(Int64.init)
            do {
                let result = try HARImporter.importData(request.body, taskID: taskID, store: store)
                return .json(["imported": result.imported, "skipped": result.skipped])
            } catch {
                return .error(error.localizedDescription, status: 400)
            }
        }

        if parts == ["api", "traffic", "export"], method == "GET" {
            let taskID = request.query["task_id"].flatMap(Int64.init)
            do {
                let data = try HARExporter.export(store: store, taskID: taskID)
                return HTTPResponse(status: 200, contentType: "application/json; charset=utf-8", body: data)
            } catch {
                return .error(error.localizedDescription, status: 500)
            }
        }

        if parts == ["api", "traffic"], method == "GET" {
            let taskID = request.query["task_id"].flatMap(Int64.init)
            let host = request.query["host"]
            let items = try store.traffic.all(taskID: taskID, host: host, limit: 200)
            return .json(items.map { Self.exchangeJSON($0, withBody: false) })
        }

        if parts.count == 3, parts[0] == "api", parts[1] == "traffic", let id = Int64(parts[2]), method == "GET" {
            guard let exchange = try store.traffic.get(id) else { return .error("流量不存在", status: 404) }
            return .json(Self.exchangeJSON(exchange, withBody: true))
        }

        if parts.count == 4, parts[0] == "api", parts[1] == "report", parts[2] == "task", let id = Int64(parts[3]) {
            guard let task = try store.tasks.get(id) else { return .error("任务不存在", status: 404) }
            return .text(try ReportGenerator.taskReport(store: store, task: task))
        }

        if parts.count == 4, parts[0] == "api", parts[1] == "report", parts[2] == "finding", let id = Int64(parts[3]) {
            guard let finding = try store.findings.get(id) else { return .error("发现不存在", status: 404) }
            return .text(try ReportGenerator.findingReport(store: store, finding: finding))
        }

        if parts.count == 4, parts[0] == "api", parts[1] == "tasks", let id = Int64(parts[2]), parts[3] == "budget", method == "POST" {
            guard try store.tasks.get(id) != nil else { return .error("任务不存在", status: 404) }
            let body = request.jsonBody()
            try store.tasks.setBudget(
                id,
                tokenBudget: Self.jsonInt(body["token_budget"]),
                turnBudget: Self.jsonInt(body["turn_budget"])
            )
            guard let task = try store.tasks.get(id) else { return .error("任务不存在", status: 404) }
            return .json(Self.taskJSON(task))
        }

        if parts.count == 3, parts[0] == "api", parts[1] == "approvals", let id = Int64(parts[2]) {
            guard method == "POST" else { return .error("只支持 POST", status: 405) }
            let approved = request.jsonBody()["approved"] as? Bool ?? false
            await engine.decide(approvalID: id, approved: approved)
            return .json(["approval_id": id, "approved": approved])
        }

        return .error("未知路由 \(request.method) \(request.path)", status: 404)
    }

    // MARK: Encoding

    public static func encode(_ event: EngineEvent) -> String {
        let payload: [String: Any]
        switch event {
        case .log(let message): payload = ["type": "log", "message": message]
        case .task(let id): payload = ["type": "task", "id": id]
        case .graph(let id): payload = ["type": "graph", "exploration_id": id]
        case .traffic(let id): payload = ["type": "traffic", "id": id]
        case .finding(let id): payload = ["type": "finding", "id": id]
        case .approval(let id): payload = ["type": "approval", "id": id]
        case .engine(let message): payload = ["type": "engine", "message": message]
        }
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    static func jsonInt(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let number = value as? NSNumber { return number.intValue }
        return nil
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        return formatter.string(from: date)
    }

    static func taskJSON(_ task: SecurityTask) -> [String: Any] {
        var dict: [String: Any] = [
            "id": task.id,
            "name": task.name,
            "goal": task.goal,
            "detail": task.detail,
            "status": task.status.rawValue,
            "paused": task.paused,
            "queued": task.queued,
            "exploration_id": task.explorationID,
            "token_budget": task.tokenBudget,
            "turn_budget": task.turnBudget,
            "tokens_used": task.tokensUsed,
            "turns_used": task.turnsUsed,
            "created_at": timestamp(task.createdAt),
            "display_title": task.displayTitle,
        ]
        if let started = task.startedAt { dict["started_at"] = timestamp(started) }
        if let finished = task.finishedAt { dict["finished_at"] = timestamp(finished) }
        return dict
    }

    static func nodeJSON(_ node: GraphNode) -> [String: Any] {
        [
            "id": node.id,
            "kind": node.kind.rawValue,
            "state": node.state.rawValue,
            "title": node.title,
            "body": node.body,
            "priority": node.priority,
            "owner": node.owner ?? "",
        ]
    }

    static func findingJSON(_ finding: Finding) -> [String: Any] {
        [
            "id": finding.id,
            "task_id": finding.taskID ?? 0,
            "name": finding.name,
            "vuln_class": finding.vulnClass,
            "severity": finding.severity.rawValue,
            "status": finding.status.rawValue,
            "summary": finding.summary,
            "evidence": finding.evidence,
            "verification": finding.verification.rawValue,
            "poe": finding.poeLevel,
            "worker": finding.worker,
            "created_at": timestamp(finding.createdAt),
        ]
    }

    static func retestJSON(_ retest: Retest) -> [String: Any] {
        [
            "id": retest.id,
            "finding_id": retest.findingID,
            "status": retest.status.rawValue,
            "verdict": retest.verdict?.rawValue ?? "",
            "summary": retest.summary,
            "exchange_ids": retest.exchangeIDs,
            "created_at": timestamp(retest.createdAt),
        ]
    }

    static func assetJSON(_ asset: Asset) -> [String: Any] {
        var dict: [String: Any] = [
            "id": asset.id,
            "type": asset.type.rawValue,
            "name": asset.displayName,
            "technologies": asset.technologies,
            "last_seen": timestamp(asset.lastSeen),
        ]
        if let code = asset.statusCode { dict["status_code"] = code }
        if let url = asset.url { dict["url"] = url }
        if let domain = asset.domain { dict["domain"] = domain }
        return dict
    }

    static func exchangeJSON(_ exchange: Exchange, withBody: Bool) -> [String: Any] {
        var dict: [String: Any] = [
            "id": exchange.id,
            "task_id": exchange.taskID ?? 0,
            "method": exchange.method,
            "url": exchange.url,
            "host": exchange.host,
            "path": exchange.path,
            "status": exchange.statusCode,
            "duration_ms": exchange.durationMS,
            "mime": exchange.mime,
            "created_at": timestamp(exchange.createdAt),
            "request_headers": exchange.requestHeaders,
            "response_headers": exchange.responseHeaders,
        ]
        if withBody {
            dict["request_preview"] = exchange.requestPreview
            dict["response_preview"] = exchange.responsePreview
        }
        return dict
    }
}
