import Foundation

// MARK: - Permission pipeline (Norma: 4-stage Evaluate, deny-priority, fail-closed)

public enum PermissionMode: String, Codable, CaseIterable, Sendable {
    case strict        // every mutating tool needs a human click
    case balanced      // only risky / unknown commands ask (default)
    case autonomous    // no prompts, rules still apply

    public var displayName: String {
        switch self {
        case .strict: return "严格"
        case .balanced: return "平衡"
        case .autonomous: return "自主"
        }
    }
}

public struct PermissionDecision: Sendable {
    public var allowed: Bool
    public var requiresApproval: Bool
    public var reason: String

    public init(allowed: Bool, requiresApproval: Bool, reason: String) {
        self.allowed = allowed; self.requiresApproval = requiresApproval; self.reason = reason
    }

    public static func allow(_ reason: String) -> PermissionDecision {
        .init(allowed: true, requiresApproval: false, reason: reason)
    }
    public static func ask(_ reason: String) -> PermissionDecision {
        .init(allowed: true, requiresApproval: true, reason: reason)
    }
    public static func deny(_ reason: String) -> PermissionDecision {
        .init(allowed: false, requiresApproval: false, reason: reason)
    }
}

public final class PermissionPolicy: @unchecked Sendable {
    private let store: Store
    public var mode: PermissionMode

    /// Hard blocks that no allow-rule can override.
    private static let hardDeny: [(String, String)] = [
        ("rm -rf /", "递归删除根目录"),
        ("mkfs", "格式化文件系统"),
        ("dd if=", "裸设备写入"),
        (":(){", "fork bomb"),
        ("> /dev/sd", "直接写块设备"),
        ("shutdown", "关机"),
        ("reboot", "重启"),
        ("kill -9 1", "杀死 init"),
        ("chmod -R 777 /", "全盘权限放开"),
    ]

    /// Patterns that always need a human look, even in autonomous mode.
    private static let risky: [(String, String)] = [
        ("curl", "外联下载"),
        ("wget", "外联下载"),
        ("| sh", "管道执行远端脚本"),
        ("| bash", "管道执行远端脚本"),
        ("> /etc/", "写入系统配置"),
        ("sudo ", "提权执行"),
        ("ssh ", "远程登录"),
        ("nc ", "netcat 连接"),
        ("sqlmap", "主动注入扫描"),
        ("nmap", "端口扫描"),
        ("ffuf", "目录爆破"),
        ("hydra", "口令爆破"),
        ("msfconsole", "Metasploit"),
    ]

    /// argv-level rules: matched against parsed commands, not raw substrings.
    /// `deny` rules are checked before operator rules and cannot be overridden.
    private static let argvDeny: [(command: String, flag: String?, label: String)] = [
        ("sh", "-c", "sh -c 直接执行字符串"),
        ("bash", "-c", "bash -c 直接执行字符串"),
        ("zsh", "-c", "zsh -c 直接执行字符串"),
        ("nc", "-e", "netcat 反弹 shell"),
        ("ncat", "-e", "ncat 反弹 shell"),
    ]

    /// argv-level asks: precise enough to keep plain `curl https://host` allowed.
    private static let argvAsk: [(command: String, flag: String?, label: String)] = [
        ("curl", "-d", "curl 提交数据"),
        ("curl", "--data", "curl 提交数据"),
        ("curl", "-F", "curl 上传文件"),
        ("wget", "--post-data", "wget 提交数据"),
        ("rm", "-rf", "递归强制删除"),
        ("chmod", "777", "权限放开"),
        ("chown", "-R", "递归改属主"),
        ("dd", "of=", "dd 写入文件/设备"),
    ]

    public init(store: Store, mode: PermissionMode = .balanced) {
        self.store = store
        self.mode = mode
    }

    public func evaluate(tool: CoreTool, input: JSONValue, context: ToolContext) -> PermissionDecision {
        let command = input["command"]?.stringValue ?? ""
        let target = command.isEmpty ? (input["url"]?.stringValue ?? "") : command

        // Stage 1 — hard deny (never overridable).
        for (pattern, label) in Self.hardDeny where matches(target, pattern) {
            return .deny("危险操作已拦截：\(label)")
        }
        for decision in Self.argvDenyDecisions(in: target) {
            return decision
        }

        // Stage 2 — operator rules, deny wins over allow.
        let rules = (try? store.config.rules()) ?? []
        var allowRule: InterceptRule?
        // Host-scoped rules are consent records for the target gate, not general allow rules.
        for rule in rules where rule.scope != "host" && matches(target, rule.pattern) {
            switch rule.decision {
            case .deny:
                return .deny("命中拒绝规则：\(rule.pattern)")
            case .allow:
                allowRule = allowRule ?? rule
            case .ask:
                return .ask("命中审批规则：\(rule.pattern)")
            }
        }
        if let allowRule {
            return .allow("命中放行规则：\(allowRule.pattern)")
        }

        // Stage 3 — read-only tools are always allowed.
        if !tool.isMutating {
            return .allow("只读工具")
        }

        // Stage 4 — target gate: only for shell execution in non-autonomous modes.
        // Plain HTTP reads already carry their own URL, and autonomous runs must not
        // stall waiting for a human that will never answer.
        if tool.name == "bash", mode != .autonomous, let host = ShellParser.hosts(in: target).first {
            let hostRules = rules.filter { $0.scope == "host" && $0.pattern.lowercased() == host }
            if hostRules.contains(where: { $0.decision == .deny }) {
                return .deny("目标 \(host) 已被拒绝规则拦截")
            }
            if !hostRules.contains(where: { $0.decision == .allow }) {
                return .ask("首次操作目标 \(host)")
            }
        }

        // Stage 5 — mode-driven default + argv/风险 heuristic.
        if let argvDecision = Self.argvAskDecision(in: target) { return argvDecision }
        let riskyHit = Self.risky.first { matches(target, $0.0) }
        switch mode {
        case .autonomous:
            if let riskyHit { return .ask("高风险动作：\(riskyHit.1)") }
            return .allow("自主模式")
        case .balanced:
            if let riskyHit { return .ask("需要确认：\(riskyHit.1)") }
            if tool.name == "bash" { return .ask("bash 命令执行") }
            return .allow("常规工具")
        case .strict:
            return .ask("严格模式：所有写入类工具需确认")
        }
    }

    private static func argvDenyDecisions(in command: String) -> [PermissionDecision] {
        var decisions: [PermissionDecision] = []
        for parsed in ShellParser.commands(in: command) {
            let base = parsed.basename.lowercased()
            for rule in argvDeny where rule.command == base {
                let hit = rule.flag.map { flag in
                    parsed.args.contains { $0 == flag || $0.hasPrefix(flag + "=") }
                } ?? true
                if hit {
                    decisions.append(.deny("危险参数：\(rule.label)"))
                }
            }
        }
        return decisions
    }

    private static func argvAskDecision(in command: String) -> PermissionDecision? {
        for parsed in ShellParser.commands(in: command) {
            let base = parsed.basename.lowercased()
            for rule in argvAsk where rule.command == base {
                let hit = rule.flag.map { flag in
                    parsed.args.contains { $0 == flag || $0.hasPrefix(flag + "=") }
                } ?? true
                if hit { return .ask("需要确认：\(rule.label)") }
            }
        }
        return nil
    }

    private func matches(_ target: String, _ pattern: String) -> Bool {
        guard !pattern.isEmpty else { return false }
        return target.range(of: pattern, options: [.caseInsensitive]) != nil
    }
}

// MARK: - Approval gate (ARTEX: intercept_pending + operator take-over)

public extension Notification.Name {
    /// Posted whenever a new approval row becomes pending.
    static let novaApprovalPending = Notification.Name("NovaApprovalPending")
}

public actor ApprovalGate {
    private let store: Store
    private var waiters: [Int64: CheckedContinuation<Bool, Never>] = [:]
    private var timeouts: [Int64: Task<Void, Never>] = [:]
    public var defaultTimeout: TimeInterval = 300

    public init(store: Store) {
        self.store = store
    }

    /// Creates a pending row, then suspends until an operator answers or the timeout fires.
    /// Timeout is fail-closed: no answer means the tool does not run.
    public func ask(_ approval: PendingApproval) async -> Bool {
        // Already cancelled before we even created a row: nothing to wait for.
        guard !Task.isCancelled else { return false }
        guard let id = try? store.config.createApproval(approval) else { return false }
        // Tell the UI immediately; otherwise the prompt only shows up after the next
        // unrelated refresh (or never, if the operator is on another screen).
        NotificationCenter.default.post(name: .novaApprovalPending, object: nil)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters[id] = continuation
                timeouts[id] = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(defaultTimeout * 1_000_000_000))
                    await self?.expire(id)
                }
                // Cancellation that landed between createApproval and registration never
                // reached abort() (no waiter yet), so release the continuation here.
                if Task.isCancelled {
                    timeouts.removeValue(forKey: id)?.cancel()
                    waiters.removeValue(forKey: id)?.resume(returning: false)
                    try? store.config.decideApproval(id, state: "cancelled")
                }
            }
        } onCancel: {
            Task { await self.abort(id) }
        }
    }

    /// Caller cancelled (pause/stop): release the waiter and close the pending row so it
    /// does not linger for the full timeout.
    private func abort(_ id: Int64) {
        timeouts.removeValue(forKey: id)?.cancel()
        if let continuation = waiters.removeValue(forKey: id) {
            continuation.resume(returning: false)
        }
        try? store.config.decideApproval(id, state: "cancelled")
    }

    public func resolve(_ id: Int64, approved: Bool) {
        timeouts.removeValue(forKey: id)?.cancel()
        try? store.config.decideApproval(id, state: approved ? "approved" : "denied")
        if let continuation = waiters.removeValue(forKey: id) {
            continuation.resume(returning: approved)
        }
    }

    private func expire(_ id: Int64) {
        waiters.removeValue(forKey: id)?.resume(returning: false)
        timeouts.removeValue(forKey: id)
        try? store.config.decideApproval(id, state: "expired")
    }

    public func pendingCount() -> Int {
        (try? store.config.pendingApprovals().count) ?? 0
    }

    public func cancelAll() {
        for (id, continuation) in waiters {
            continuation.resume(returning: false)
            try? store.config.decideApproval(id, state: "cancelled")
        }
        waiters.removeAll()
        for (_, task) in timeouts { task.cancel() }
        timeouts.removeAll()
    }
}
