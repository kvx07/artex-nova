import Foundation

public enum EngineEvent: Sendable {
    case log(String)
    case task(Int64)
    case graph(Int64)
    case traffic(Int64)
    case finding(Int64)
    case approval(Int64)
    case engine(String)
}

/// ARTEX's engine loop, native: debounce-free closed loop, planner → intent queue →
/// workers → graph write-back → planner, all in-process with SQLite on the other side.
/// Breaks the init-time retain cycle: planner/worker hold a box, the engine fills it in.
final class EventBox: @unchecked Sendable {
    var handler: (@Sendable (EngineEvent) -> Void)?
    func send(_ event: EngineEvent) { handler?(event) }
}

public actor Engine {
    public let store: Store
    public let permission: PermissionPolicy
    public let gate: ApprovalGate
    private let planner: Planner
    private let worker: Worker

    private struct RunningLoop {
        let generation: UUID
        let task: Task<Void, Never>
    }
    private var running: [Int64: RunningLoop] = [:]
    private var pausedTasks: Set<Int64> = []
    private var continuations: [UUID: AsyncStream<EngineEvent>.Continuation] = [:]
    private var lastEvents: [EngineEvent] = []
    private let eventBox = EventBox()

    public var maxRounds: Int = 6
    public var intentsPerRound: Int = 3
    /// How many intents run at the same time on one task.
    public var concurrency: Int = 2
    /// How many tasks may run their loops at the same time. Extra starts wait in `tasks.queued`.
    public var maxConcurrentTasks: Int = 2
    private var admission: [Int64] = []
    private var workerTasks: [Int64: Task<Void, Never>] = [:]
    private var workerOwner: [Int64: Int64] = [:]
    private var steerQueue: [Int64: [String]] = [:]
    public var roundPause: UInt64 = 250_000_000

    public init(store: Store, mode: PermissionMode = .balanced) {
        let permission = PermissionPolicy(store: store, mode: mode)
        let gate = ApprovalGate(store: store)
        let box = EventBox()
        self.store = store
        self.permission = permission
        self.gate = gate
        if let raw = try? store.config.setting("max_concurrent_tasks", default: "2"),
           let value = Int(raw), value > 0 {
            self.maxConcurrentTasks = min(8, value)
        }
        self.planner = Planner(store: store, permission: permission, gate: gate, emit: { box.send($0) })
        self.worker = Worker(store: store, permission: permission, gate: gate, emit: { box.send($0) })
        box.handler = { [weak self] event in
            Task { await self?.broadcast(event) }
        }
    }

    // MARK: Event bus

    public func events() -> AsyncStream<EngineEvent> {
        AsyncStream { continuation in
            let id = UUID()
            continuations[id] = continuation
            for event in lastEvents.suffix(20) { continuation.yield(event) }
            continuation.onTermination = { [weak self] _ in
                Task { await self?.remove(id) }
            }
        }
    }

    private func remove(_ id: UUID) {
        continuations.removeValue(forKey: id)
    }

    private func broadcast(_ event: EngineEvent) {
        lastEvents.append(event)
        if lastEvents.count > 200 { lastEvents.removeFirst(lastEvents.count - 200) }
        for continuation in continuations.values { continuation.yield(event) }
    }

    // MARK: Task lifecycle

    @discardableResult
    public func createTask(
        name: String, goal: String, detail: String = "",
        profileID: Int64? = nil, tokenBudget: Int = 400_000, turnBudget: Int = 120
    ) async throws -> SecurityTask {
        let task = try store.tasks.create(
            name: name, goal: goal, detail: detail, profileID: profileID,
            tokenBudget: tokenBudget, turnBudget: turnBudget
        )
        try? store.activity.log(taskID: task.id, kind: .task, title: "任务已创建", detail: goal)
        broadcast(.task(task.id))
        return task
    }

    public func start(_ taskID: Int64) {
        guard running[taskID] == nil else { return }
        if running.count >= max(1, maxConcurrentTasks) {
            if !admission.contains(taskID) { admission.append(taskID) }
            try? store.tasks.setQueued(taskID, true)
            broadcast(.task(taskID))
            broadcast(.log("任务 #\(taskID) 排队（同时运行上限 \(maxConcurrentTasks)）"))
            return
        }
        admission.removeAll { $0 == taskID }
        try? store.tasks.setQueued(taskID, false)
        pausedTasks.remove(taskID)
        // Re-running a finished task starts from a clean state instead of flipping it back.
        if let task = try? store.tasks.get(taskID),
           [.done, .failed, .timeout].contains(task.status) {
            try? store.tasks.setStatus(taskID, .created)
        }
        let generation = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.runLoop(taskID, generation: generation)
        }
        running[taskID] = RunningLoop(generation: generation, task: task)
        broadcast(.task(taskID))
    }

    public func setMaxConcurrentTasks(_ value: Int) {
        maxConcurrentTasks = max(1, min(8, value))
        pumpAdmission()
    }

    private func pumpAdmission() {
        while running.count < max(1, maxConcurrentTasks), !admission.isEmpty {
            let next = admission.removeFirst()
            start(next)
        }
    }

    /// Cancels every worker still running for this task.
    private func cancelWorkers(of taskID: Int64) {
        for (intentID, owner) in workerOwner where owner == taskID {
            workerTasks[intentID]?.cancel()
            workerTasks[intentID] = nil
            workerOwner[intentID] = nil
        }
    }

    public func pause(_ taskID: Int64) {
        admission.removeAll { $0 == taskID }
        try? store.tasks.setQueued(taskID, false)
        cancelWorkers(of: taskID)
        pausedTasks.insert(taskID)
        running.removeValue(forKey: taskID)?.task.cancel()
        try? store.tasks.setPaused(taskID, paused: true)
        broadcast(.task(taskID))
        broadcast(.log("任务 #\(taskID) 已暂停"))
        pumpAdmission()
    }

    public func resume(_ taskID: Int64) {
        pausedTasks.remove(taskID)
        try? store.tasks.setPaused(taskID, paused: false)
        start(taskID)
    }

    public func stop(_ taskID: Int64) {
        admission.removeAll { $0 == taskID }
        try? store.tasks.setQueued(taskID, false)
        cancelWorkers(of: taskID)
        pausedTasks.insert(taskID)
        running.removeValue(forKey: taskID)?.task.cancel()
        if let task = try? store.tasks.get(taskID), task.status == .running || task.status == .created || task.status == .paused {
            try? store.tasks.setStatus(taskID, .failed)
        }
        broadcast(.task(taskID))
        broadcast(.log("任务 #\(taskID) 已停止"))
        pumpAdmission()
    }

    public func isRunning(_ taskID: Int64) -> Bool {
        running[taskID] != nil
    }

    /// Runs the loop to completion and returns — used by tests and the CLI demo.
    public func runSynchronously(_ taskID: Int64) async {
        let generation = UUID()
        running[taskID] = RunningLoop(generation: generation, task: Task {})
        await runLoop(taskID, generation: generation)
    }

    public func decide(approvalID: Int64, approved: Bool) async {
        await gate.resolve(approvalID, approved: approved)
        broadcast(.approval(approvalID))
    }

    /// Cancels a running worker and marks the intent blocked; the worker must not
    /// overwrite the blocked state afterwards.
    /// Queues an instruction for a running worker; it is drained before the next step.
    public func steer(intentID: Int64, message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        steerQueue[intentID, default: []].append(trimmed)
        try? store.activity.log(
            taskID: nil, kind: .task, level: "info",
            title: "注入指令 #\(intentID)", detail: trimmed
        )
    }

    public func takeSteer(_ intentID: Int64) -> [String] {
        defer { steerQueue[intentID] = nil }
        return steerQueue[intentID] ?? []
    }

    public func killIntent(_ id: Int64, reason: String) {
        workerTasks.removeValue(forKey: id)?.cancel()
        // Single statement: mark blocked and drop the claim so a late settle cannot win.
        try? store.db.run("""
        UPDATE exploration_nodes SET state='blocked', blocked_reason=?, claim_token=NULL, updated_at=?
         WHERE id=?
        """, [.text(reason), .int(Int64(Date().timeIntervalSince1970 * 1000)), .int(id)])
        try? store.activity.log(
            taskID: nil, kind: .task, level: "warn",
            title: "终止 intent #\(id)", detail: reason
        )
    }

    public func configure(maxRounds: Int, intentsPerRound: Int, concurrency: Int? = nil) {
        if let concurrency { self.concurrency = max(1, min(5, concurrency)) }
        self.maxRounds = max(1, maxRounds)
        self.intentsPerRound = max(1, intentsPerRound)
    }

    public func setPermissionMode(_ mode: PermissionMode) {
        permission.mode = mode
    }

    public func currentPermissionMode() -> PermissionMode {
        permission.mode
    }

    // MARK: Retest (ARTEX: retester agent → Still reproducible / Fixed / Cannot confirm)

    public struct RetestOutcome: Sendable {
        public var retestID: Int64
        public var verdict: RetestVerdict
        public var summary: String
        public var evidence: String
        public var exchangeIDs: [Int64]
    }

    /// Replays the finding's bound request, compares the new response with the original
    /// quote, and records a three-state verdict. New traffic becomes fresh evidence.
    public func runRetest(findingID: Int64) async -> RetestOutcome {
        guard let finding = try? store.findings.get(findingID) else {
            return RetestOutcome(retestID: 0, verdict: .inconclusive, summary: "发现不存在", evidence: "", exchangeIDs: [])
        }
        let retestID = (try? store.findings.createRetest(findingID: findingID)) ?? 0
        try? store.findings.markRetest(retestID, status: .running)
        try? store.activity.log(taskID: finding.taskID, kind: .finding, title: "复测 finding #\(findingID)", detail: finding.name)
        broadcast(.log("retester 开始复核：\(finding.name)"))

        func finish(_ verdict: RetestVerdict, _ summary: String, _ evidence: String, _ exchangeIDs: [Int64]) -> RetestOutcome {
            if retestID > 0 {
                if verdict == .inconclusive, exchangeIDs.isEmpty {
                    try? store.findings.failRetest(retestID, error: summary)
                } else {
                    try? store.findings.completeRetest(retestID, verdict: verdict, summary: summary, evidence: evidence, exchangeIDs: exchangeIDs)
                }
            }
            try? store.activity.log(taskID: finding.taskID, kind: .finding, level: verdict == .reproduced ? "warn" : "info",
                                   title: "复测结论：\(verdict.displayName)", detail: summary)
            broadcast(.finding(findingID))
            return RetestOutcome(retestID: retestID, verdict: verdict, summary: summary, evidence: evidence, exchangeIDs: exchangeIDs)
        }

        let bindings = (try? store.findings.bindings(findingID: findingID)) ?? []
        guard let first = bindings.first,
              let original = try? store.traffic.get(first.exchangeID) else {
            return finish(.inconclusive, "没有可重放的流量证据，无法复测", "", [])
        }

        let task = finding.taskID.flatMap { try? store.tasks.get($0) } ?? nil
        let scope = ScopePolicy.derive(from: (task?.goal ?? "") + " " + original.url)
        let context = ToolContext(
            taskID: finding.taskID, intentNodeID: finding.nodeID,
            sessionID: "retester-\(findingID)", agent: "retester",
            workspace: Workspace.taskDirectory(taskID: finding.taskID ?? 0),
            store: store, scope: scope
        )

        var input: [String: JSONValue] = [
            "url": .string(original.url),
            "method": .string(original.method),
        ]
        if !original.requestHeaders.isEmpty {
            input["headers"] = .object(original.requestHeaders.mapValues { .string($0) })
        }
        if !original.requestBody.isEmpty, let body = String(data: original.requestBody, encoding: .utf8) {
            input["body"] = .string(body)
        }

        let replay = await executeTool("http_request", input: .object(input), context: context)
        guard let newExchangeID = replay.exchangeID, let fresh = try? store.traffic.get(newExchangeID) else {
            return finish(.inconclusive, "重放请求失败：\(replay.content.prefix(180))", "", [])
        }
        broadcast(.traffic(newExchangeID))

        let quote = first.quote.isEmpty ? finding.evidence : first.quote
        guard quote.count >= 8 else {
            return finish(.inconclusive, "原发现的引用过短，无法作为复测判据", "", [newExchangeID])
        }
        // Compare against full bodies (64 KB window), not the 4 KB UI preview.
        let freshHeaderText = fresh.requestHeaders.merging(fresh.responseHeaders) { request, _ in request }
            .map { "\($0.key): \($0.value)" }
            .joined(separator: "\n")
        let freshBody = BodyCodec.text(body: fresh.responseBody, headers: fresh.responseHeaders)
            + "\n" + BodyCodec.text(body: fresh.requestBody, headers: fresh.requestHeaders)
        let freshHaystack = freshHeaderText + "\n" + freshBody
        let stillThere = freshHaystack.range(of: quote, options: .caseInsensitive) != nil

        let originalHeaders = original.requestHeaders.merging(original.responseHeaders) { request, _ in request }
            .map { "\($0.key): \($0.value)" }
            .joined(separator: "\n")
        let originalBody = BodyCodec.text(body: original.responseBody, headers: original.responseHeaders)
            + "\n" + BodyCodec.text(body: original.requestBody, headers: original.requestHeaders)
        let verifiable = (originalHeaders + "\n" + originalBody).range(of: quote, options: .caseInsensitive) != nil

        // Never claim "fixed" when the original evidence could not be verified in the first place.
        guard stillThere || verifiable else {
            return finish(.inconclusive, "原证据在完整响应中未能命中，复测无法判定", "", [newExchangeID])
        }
        let verdict: RetestVerdict = stillThere ? .reproduced : .fixed
        let summary = stillThere
            ? "重放请求（HTTP \(fresh.statusCode)）仍返回特征引用，结论保持有效"
            : "重放请求（HTTP \(fresh.statusCode)）未再出现特征引用，判定已修复"
        let evidence = String(fresh.responsePreview.prefix(1200))

        try? store.findings.bind(findingID: findingID, exchangeID: newExchangeID, quote: quote)
        if verdict == .reproduced {
            try? store.findings.setStatus(findingID, .confirmed)
            try? store.findings.setVerification(findingID, .verified, poe: 3, note: "复测仍可复现，已绑定新证据 #\(newExchangeID)")
        } else {
            try? store.findings.setStatus(findingID, .fixed)
            try? store.findings.setVerification(findingID, .verified, poe: 2, note: "复测特征消失，已绑定新证据 #\(newExchangeID)")
        }
        return finish(verdict, summary, evidence, [newExchangeID])
    }

    /// One gated tool call, mirroring the worker path (never bypasses the permission gate).
    private func executeTool(_ name: String, input: JSONValue, context: ToolContext) async -> ToolResult {
        guard let tool = ToolRegistry.sharedWorker.tool(name) else { return .error("工具不存在 \(name)") }
        let decision = permission.evaluate(tool: tool, input: input, context: context)
        guard decision.allowed else { return .error("权限拒绝：\(decision.reason)") }
        if decision.requiresApproval {
            let approved = await gate.ask(PendingApproval(
                taskID: context.taskID, sessionID: context.sessionID, agent: context.agent,
                tool: name, command: input["url"]?.stringValue ?? name, risk: decision.reason
            ))
            guard approved else { return .error("操作者拒绝：\(decision.reason)") }
        }
        return await tool.execute(input, context: context)
    }

    public func pendingApprovals() async -> [PendingApproval] {
        (try? store.config.pendingApprovals()) ?? []
    }

    // MARK: The loop

    private func runLoop(_ taskID: Int64, generation: UUID) async {
        guard !pausedTasks.contains(taskID) else {
            finish(taskID: taskID, generation: generation, rounds: 0)
            return
        }
        guard let initial = try? store.tasks.get(taskID) else {
            finish(taskID: taskID, generation: generation, rounds: 0)
            return
        }
        // Requeue intents whose owner died (crash, stop, approval hold longer than any lease).
        try? store.graph.reclaimStale(explorationID: initial.explorationID, ttl: 3600)
        try? store.tasks.setStatus(taskID, .running)
        try? store.activity.log(taskID: taskID, kind: .task, title: "引擎启动", detail: "exploration #\(initial.explorationID)")
        broadcast(.task(taskID))

        var rounds = 0
        var idleRounds = 0

        while !Task.isCancelled {
            guard let task = try? store.tasks.get(taskID) else { break }
            if pausedTasks.contains(taskID) { break }
            if [.done, .failed, .timeout].contains(task.status) { break }
            if rounds >= maxRounds { break }

            rounds += 1
            // Reap claims whose owner stopped heart-beating, every round (not just at start).
            try? store.graph.reclaimStale(explorationID: task.explorationID, ttl: 180)
            let latest = (try? store.tasks.get(taskID)) ?? task
            let budget = TaskBudget.decide(
                tokensUsed: latest.tokensUsed, tokenBudget: latest.tokenBudget,
                turnsUsed: latest.turnsUsed, turnBudget: latest.turnBudget
            )
            if case .exhausted(let reason) = budget {
                try? store.tasks.setStatus(taskID, .timeout)
                try? store.activity.log(taskID: taskID, kind: .task, level: "warn", title: "预算耗尽", detail: reason)
                broadcast(.log(reason))
                break
            }
            let outcome = await planner.round(task: task)
            broadcast(.graph(task.explorationID))
            broadcast(.log("第 \(rounds) 轮规划：\(outcome.note)"))

            if outcome.goalMet {
                try? store.tasks.setStatus(taskID, .done)
                try? store.activity.log(taskID: taskID, kind: .planner, title: "目标已证明")
                break
            }
            if case .wrapUp(let reason) = budget {
                try? store.tasks.setStatus(taskID, .timeout)
                try? store.activity.log(taskID: taskID, kind: .task, level: "warn", title: "预算收尾", detail: reason)
                broadcast(.log(reason))
                break
            }

            // Claim serially (cheap, atomic), then execute in parallel up to `concurrency`.
            var claimed: [GraphNode] = []
            let limit = min(intentsPerRound, max(1, concurrency))
            for slot in 0..<limit {
                if Task.isCancelled { break }
                let next = (try? store.graph.claimNextIntent(
                    explorationID: task.explorationID, owner: "worker-\(slot + 1)"
                )) ?? nil
                guard let intent = next else { break }
                claimed.append(intent)
            }

            var executed = 0
            if !claimed.isEmpty {
                var jobs: [(Int64, Task<Void, Never>)] = []
                for intent in claimed {
                    let job = Task { [weak self] in
                        guard let self else { return }
                        await self.worker.execute(task: task, intent: intent, engine: self)
                    }
                    workerTasks[intent.id] = job
                    workerOwner[intent.id] = taskID
                    jobs.append((intent.id, job))
                }
                for (id, job) in jobs {
                    await job.value
                    workerTasks.removeValue(forKey: id)
                    workerOwner.removeValue(forKey: id)
                    broadcast(.graph(task.explorationID))
                    if let latest = (try? store.findings.all(taskID: taskID, limit: 1))?.first {
                        broadcast(.finding(latest.id))
                    }
                }
                executed = jobs.count
            }

            if executed == 0 && outcome.dispatched == 0 {
                idleRounds += 1
                if idleRounds >= 1 { break }
            } else {
                idleRounds = 0
            }
            try? await Task.sleep(nanoseconds: roundPause)
        }

        finish(taskID: taskID, generation: generation, rounds: rounds)
    }

    /// Only the loop that still owns the slot may write terminal state.
    private func finish(taskID: Int64, generation: UUID, rounds: Int) {
        guard let entry = running[taskID], entry.generation == generation else { return }
        running.removeValue(forKey: taskID)
        if let task = try? store.tasks.get(taskID), [.running, .created, .paused].contains(task.status) {
            try? store.tasks.setStatus(taskID, pausedTasks.contains(taskID) ? .paused : .done)
        }
        try? store.activity.log(taskID: taskID, kind: .task, title: "任务收尾", detail: "共 \(rounds) 轮")
        broadcast(.task(taskID))
        pumpAdmission()
    }

    // MARK: Demo seed

    /// First launch gets one real, opt-in demo task (no fake rows: it drives the
    /// same engine against a public sample host when started).
    public func seedDemoIfNeeded() async {
        let existing = (try? store.db.scalarInt("SELECT COUNT(*) FROM tasks")) ?? 0
        guard existing == 0 else { return }
        _ = try? await createTask(
            name: "示例侦察 · example.com",
            goal: "对 https://example.com 做被动指纹：响应头、TLS 证书、常见路径暴露面，产出可验证的资产与事实。",
            detail: "演示任务：只做只读侦察，不包含任何破坏性动作。可随时删除。",
            tokenBudget: 200_000, turnBudget: 40
        )
    }

    public func shutdown() async {
        for (_, job) in workerTasks { job.cancel() }
        workerTasks.removeAll()
        workerOwner.removeAll()
        for (_, entry) in running { entry.task.cancel() }
        running.removeAll()
        await gate.cancelAll()
        for continuation in continuations.values { continuation.finish() }
        continuations.removeAll()
    }
}
