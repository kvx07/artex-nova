import Foundation

// MARK: - Asset graph (ARTEX: assets, 7 kinds, program-computed dedup keys)

public enum AssetType: String, Codable, CaseIterable, Sendable {
    case rootDomain = "root_domain"
    case subdomain
    case ip
    case service
    case endpoint
    case app

    public var displayName: String {
        switch self {
        case .rootDomain: return "根域"
        case .subdomain: return "子域"
        case .ip: return "IP"
        case .service: return "服务"
        case .endpoint: return "接口"
        case .app: return "应用"
        }
    }

    /// ARTEX orders asset discovery root → leaf.
    public var depth: Int {
        switch self {
        case .rootDomain: return 0
        case .subdomain: return 1
        case .ip: return 2
        case .service: return 3
        case .app: return 3
        case .endpoint: return 4
        }
    }
}

public struct Asset: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var type: AssetType
    public var domain: String?
    public var rootDomain: String?
    public var ip: String?
    public var port: Int?
    public var url: String?
    public var method: String?
    public var serviceName: String?
    public var serviceType: String?
    public var statusCode: Int?
    public var pageTitle: String?
    public var technologies: [String]
    public var companyID: Int64?
    public var taskIDs: [Int64]
    public var createdAt: Date
    public var lastSeen: Date
    public var extra: [String: String]

    public init(
        id: Int64 = 0, type: AssetType, domain: String? = nil, rootDomain: String? = nil,
        ip: String? = nil, port: Int? = nil, url: String? = nil, method: String? = nil,
        serviceName: String? = nil, serviceType: String? = nil, statusCode: Int? = nil,
        pageTitle: String? = nil, technologies: [String] = [], companyID: Int64? = nil,
        taskIDs: [Int64] = [], createdAt: Date = Date(), lastSeen: Date = Date(),
        extra: [String: String] = [:]
    ) {
        self.id = id; self.type = type; self.domain = domain; self.rootDomain = rootDomain
        self.ip = ip; self.port = port; self.url = url; self.method = method
        self.serviceName = serviceName; self.serviceType = serviceType
        self.statusCode = statusCode; self.pageTitle = pageTitle
        self.technologies = technologies; self.companyID = companyID; self.taskIDs = taskIDs
        self.createdAt = createdAt; self.lastSeen = lastSeen; self.extra = extra
    }

    public var displayName: String {
        if let url, !url.isEmpty { return url }
        if let domain, !domain.isEmpty { return port.map { "\(domain):\($0)" } ?? domain }
        if let ip, !ip.isEmpty { return port.map { "\(ip):\($0)" } ?? ip }
        return "asset#\(id)"
    }

    /// Dedup key mirroring ARTEX's partial unique indexes.
    public var dedupKey: String {
        switch type {
        case .rootDomain: return "root:\(domain ?? "")"
        case .subdomain: return "sub:\(domain ?? "")"
        case .ip: return "ip:\(ip ?? "")"
        case .service:
            if serviceType == "http" {
                let target = url ?? "\(domain ?? ip ?? "")|\(port ?? 0)"
                return "svc:http:\(target)"
            }
            return "svc:other:\(domain ?? "")|\(ip ?? "")|\(port ?? 0)|\(serviceName ?? "")"
        case .endpoint:
            let target = url ?? "\(domain ?? "")|\(ip ?? "")|\(port ?? 0)"
            return "ep:\(target)|\(method ?? "GET")"
        case .app: return "app:\(extra["bundle_id"] ?? domain ?? "")"
        }
    }
}

public struct Company: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var name: String
    public var createdAt: Date
    public init(id: Int64 = 0, name: String, createdAt: Date = Date()) {
        self.id = id; self.name = name; self.createdAt = createdAt
    }
}

// MARK: - Exploration graph (ARTEX: explorations / exploration_nodes / edges / anchors)

public enum NodeKind: String, Codable, CaseIterable, Sendable {
    case begin, goal, intent, fact, finding, hint, digest

    public var displayName: String {
        switch self {
        case .begin: return "起点"
        case .goal: return "目标"
        case .intent: return "意图"
        case .fact: return "事实"
        case .finding: return "发现"
        case .hint: return "线索"
        case .digest: return "摘要"
        }
    }
}

public enum NodeState: String, Codable, Sendable {
    // begin
    case open
    // intent
    case running, paused, done, blocked, exhausted, stopped, deleted
    // goal
    case met, abandoned
    // fact / finding
    case confirmed, dismissed, origin
    // hint
    case active, consumed
    // digest
    case superseded

    public var displayName: String {
        switch self {
        case .open: return "待处理"
        case .running: return "执行中"
        case .paused: return "已暂停"
        case .done: return "完成"
        case .blocked: return "受阻"
        case .exhausted: return "已穷尽"
        case .stopped: return "已停止"
        case .deleted: return "已删除"
        case .met: return "已达成"
        case .abandoned: return "已放弃"
        case .confirmed: return "已确认"
        case .dismissed: return "已驳回"
        case .origin: return "来源"
        case .active: return "有效"
        case .consumed: return "已消化"
        case .superseded: return "已取代"
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .done, .exhausted, .stopped, .deleted, .met, .abandoned, .consumed, .superseded:
            return true
        default:
            return false
        }
    }
}

public struct GraphNode: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var explorationID: Int64
    public var kind: NodeKind
    public var state: NodeState
    public var title: String
    public var body: String
    public var payload: [String: String]
    public var priority: Int
    public var origin: String?
    public var owner: String?
    public var blockedReason: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var completedAt: Date?
    public var heartbeatAt: Date?
    public var claimToken: String?
    public var assetIDs: [Int64]

    public init(
        id: Int64 = 0, explorationID: Int64, kind: NodeKind, state: NodeState,
        title: String = "", body: String = "", payload: [String: String] = [:],
        priority: Int = 0, origin: String? = nil, owner: String? = nil,
        blockedReason: String? = nil, createdAt: Date = Date(), updatedAt: Date = Date(),
        completedAt: Date? = nil, heartbeatAt: Date? = nil, claimToken: String? = nil,
        assetIDs: [Int64] = []
    ) {
        self.id = id; self.explorationID = explorationID; self.kind = kind; self.state = state
        self.title = title; self.body = body; self.payload = payload; self.priority = priority
        self.origin = origin; self.owner = owner; self.blockedReason = blockedReason
        self.createdAt = createdAt; self.updatedAt = updatedAt; self.completedAt = completedAt
        self.heartbeatAt = heartbeatAt; self.claimToken = claimToken; self.assetIDs = assetIDs
    }
}

public enum EdgeRel: String, Codable, Sendable {
    case spawns
    case derivedFrom = "derived_from"
    case yields
    case proves
    case covers

    public var displayName: String {
        switch self {
        case .spawns: return "派生"
        case .derivedFrom: return "源自"
        case .yields: return "产出"
        case .proves: return "证明"
        case .covers: return "覆盖"
        }
    }
}

public struct GraphEdge: Hashable, Sendable {
    public var explorationID: Int64
    public var src: Int64
    public var dst: Int64
    public var rel: EdgeRel
    public init(explorationID: Int64, src: Int64, dst: Int64, rel: EdgeRel) {
        self.explorationID = explorationID; self.src = src; self.dst = dst; self.rel = rel
    }
}

public struct Exploration: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var goal: String
    public var status: String
    public var roundNo: Int
    public var createdAt: Date
    public init(id: Int64 = 0, goal: String, status: String = "open", roundNo: Int = 0, createdAt: Date = Date()) {
        self.id = id; self.goal = goal; self.status = status; self.roundNo = roundNo; self.createdAt = createdAt
    }
}

// MARK: - Task (ARTEX: tasks)

public enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case created, running, paused, done, failed, timeout

    public var displayName: String {
        switch self {
        case .created: return "待启动"
        case .running: return "运行中"
        case .paused: return "已暂停"
        case .done: return "已完成"
        case .failed: return "失败"
        case .timeout: return "超时"
        }
    }
}

public struct SecurityTask: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var name: String
    public var goal: String
    public var detail: String
    public var status: TaskStatus
    public var paused: Bool
    public var queued: Bool
    public var explorationID: Int64
    public var llmProfileID: Int64?
    public var companyID: Int64?
    public var tokenBudget: Int
    public var turnBudget: Int
    public var tokensUsed: Int
    public var turnsUsed: Int
    public var createdAt: Date
    public var startedAt: Date?
    public var finishedAt: Date?

    public init(
        id: Int64 = 0, name: String = "", goal: String, detail: String = "",
        status: TaskStatus = .created, paused: Bool = false, queued: Bool = false,
        explorationID: Int64 = 0, llmProfileID: Int64? = nil, companyID: Int64? = nil,
        tokenBudget: Int = 0, turnBudget: Int = 0, tokensUsed: Int = 0, turnsUsed: Int = 0,
        createdAt: Date = Date(), startedAt: Date? = nil, finishedAt: Date? = nil
    ) {
        self.id = id; self.name = name; self.goal = goal; self.detail = detail
        self.status = status; self.paused = paused; self.queued = queued
        self.explorationID = explorationID; self.llmProfileID = llmProfileID
        self.companyID = companyID; self.tokenBudget = tokenBudget; self.turnBudget = turnBudget
        self.tokensUsed = tokensUsed; self.turnsUsed = turnsUsed
        self.createdAt = createdAt; self.startedAt = startedAt; self.finishedAt = finishedAt
    }

    public var displayTitle: String { name.isEmpty ? goal : name }
}

// MARK: - Findings (ARTEX: findings + POE / verification)

public enum Severity: String, Codable, CaseIterable, Sendable {
    case critical, high, medium, low, info

    public var displayName: String {
        switch self {
        case .critical: return "严重"
        case .high: return "高危"
        case .medium: return "中危"
        case .low: return "低危"
        case .info: return "信息"
        }
    }

    public var weight: Int {
        switch self {
        case .critical: return 5
        case .high: return 4
        case .medium: return 3
        case .low: return 2
        case .info: return 1
        }
    }
}

public enum FindingStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case inProgress = "in_progress"
    case confirmed
    case resolved
    case fixed
    case falsePositive = "false_positive"
    case ignored
    case duplicate
    case riskAccepted = "risk_accepted"

    public var displayName: String {
        switch self {
        case .pending: return "待判定"
        case .inProgress: return "核查中"
        case .confirmed: return "已确认"
        case .resolved: return "已处置"
        case .fixed: return "已修复"
        case .falsePositive: return "误报"
        case .ignored: return "已忽略"
        case .duplicate: return "重复"
        case .riskAccepted: return "接受风险"
        }
    }
}

public enum VerificationStatus: String, Codable, Sendable {
    case verified, unverified, blocked
    case notAssessed = "not_assessed"
    case falsePositive = "false_positive"

    public var displayName: String {
        switch self {
        case .verified: return "已验证"
        case .unverified: return "未验证"
        case .blocked: return "受阻塞"
        case .notAssessed: return "未评估"
        case .falsePositive: return "误报"
        }
    }
}

public struct Finding: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var taskID: Int64?
    public var nodeID: Int64?
    public var vulnClass: String
    public var name: String
    public var severity: Severity
    public var summary: String
    public var evidence: String
    public var report: String
    public var worker: String
    public var assetIDs: [Int64]
    public var status: FindingStatus
    public var poeLevel: Int
    public var verification: VerificationStatus
    public var verificationNote: String
    public var evidenceVersion: Int
    public var reportEvidenceVersion: Int
    public var createdAt: Date

    public init(
        id: Int64 = 0, taskID: Int64? = nil, nodeID: Int64? = nil, vulnClass: String = "",
        name: String = "", severity: Severity = .info, summary: String = "",
        evidence: String = "", report: String = "", worker: String = "",
        assetIDs: [Int64] = [], status: FindingStatus = .pending, poeLevel: Int = 0,
        verification: VerificationStatus = .unverified, verificationNote: String = "",
        evidenceVersion: Int = 0, reportEvidenceVersion: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id; self.taskID = taskID; self.nodeID = nodeID; self.vulnClass = vulnClass
        self.name = name; self.severity = severity; self.summary = summary
        self.evidence = evidence; self.report = report; self.worker = worker
        self.assetIDs = assetIDs; self.status = status; self.poeLevel = poeLevel
        self.verification = verification; self.verificationNote = verificationNote
        self.evidenceVersion = evidenceVersion; self.reportEvidenceVersion = reportEvidenceVersion
        self.createdAt = createdAt
    }
}

// MARK: - Traffic (ARTEX: exchanges + evidence bindings)

public struct Exchange: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var taskID: Int64?
    public var sessionID: String
    public var method: String
    public var url: String
    public var host: String
    public var path: String
    public var statusCode: Int
    public var requestHeaders: [String: String]
    public var requestBody: Data
    public var responseHeaders: [String: String]
    public var responseBody: Data
    public var mime: String
    public var durationMS: Int
    public var source: String
    public var createdAt: Date

    public init(
        id: Int64 = 0, taskID: Int64? = nil, sessionID: String = "", method: String = "GET",
        url: String = "", host: String = "", path: String = "/", statusCode: Int = 0,
        requestHeaders: [String: String] = [:], requestBody: Data = Data(),
        responseHeaders: [String: String] = [:], responseBody: Data = Data(),
        mime: String = "", durationMS: Int = 0, source: String = "http",
        createdAt: Date = Date()
    ) {
        self.id = id; self.taskID = taskID; self.sessionID = sessionID; self.method = method
        self.url = url; self.host = host; self.path = path; self.statusCode = statusCode
        self.requestHeaders = requestHeaders; self.requestBody = requestBody
        self.responseHeaders = responseHeaders; self.responseBody = responseBody
        self.mime = mime; self.durationMS = durationMS; self.source = source
        self.createdAt = createdAt
    }

    public var requestPreview: String {
        String(BodyCodec.text(body: requestBody, headers: requestHeaders).prefix(2048))
    }
    public var responsePreview: String {
        String(BodyCodec.text(body: responseBody, headers: responseHeaders).prefix(4096))
    }
    public var sizeLabel: String {
        ByteCountFormatter.string(fromByteCount: Int64(responseBody.count), countStyle: .file)
    }
}

public enum RetestVerdict: String, Codable, CaseIterable, Sendable {
    case reproduced
    case fixed
    case inconclusive

    public var displayName: String {
        switch self {
        case .reproduced: return "仍可复现"
        case .fixed: return "已修复"
        case .inconclusive: return "无法确认"
        }
    }

    public var symbol: String {
        switch self {
        case .reproduced: return "exclamationmark.octagon.fill"
        case .fixed: return "checkmark.seal.fill"
        case .inconclusive: return "questionmark.circle.fill"
        }
    }
}

public enum RetestStatus: String, Codable, Sendable {
    case pending, running, completed, failed

    public var displayName: String {
        switch self {
        case .pending: return "排队中"
        case .running: return "复现中"
        case .completed: return "已完成"
        case .failed: return "失败"
        }
    }
}

public struct Retest: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var findingID: Int64
    public var status: RetestStatus
    public var verdict: RetestVerdict?
    public var summary: String
    public var evidence: String
    public var exchangeIDs: [Int64]
    public var notes: String
    public var createdAt: Date
    public var finishedAt: Date?

    public init(
        id: Int64 = 0, findingID: Int64, status: RetestStatus = .pending,
        verdict: RetestVerdict? = nil, summary: String = "", evidence: String = "",
        exchangeIDs: [Int64] = [], notes: String = "", createdAt: Date = Date(),
        finishedAt: Date? = nil
    ) {
        self.id = id; self.findingID = findingID; self.status = status
        self.verdict = verdict; self.summary = summary; self.evidence = evidence
        self.exchangeIDs = exchangeIDs; self.notes = notes
        self.createdAt = createdAt; self.finishedAt = finishedAt
    }
}

public enum BindingRole: String, Codable, Sendable {
    case proof
    case verification
    case context
}

public struct FindingBinding: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var findingID: Int64
    public var exchangeID: Int64
    public var quote: String
    public var role: BindingRole
    public var position: Int
    public var note: String
    public var requestDigest: String
    public var responseDigest: String
    public var capturedAt: Date?

    public init(
        id: Int64 = 0, findingID: Int64, exchangeID: Int64, quote: String = "",
        role: BindingRole = .proof, position: Int = 0, note: String = "",
        requestDigest: String = "", responseDigest: String = "", capturedAt: Date? = nil
    ) {
        self.id = id; self.findingID = findingID; self.exchangeID = exchangeID
        self.quote = quote; self.role = role; self.position = position; self.note = note
        self.requestDigest = requestDigest; self.responseDigest = responseDigest
        self.capturedAt = capturedAt
    }
}

// MARK: - LLM (ARTEX: llm_profiles + health)

public enum LLMFormat: String, Codable, CaseIterable, Sendable {
    case openai
    case anthropic
    case ollama
    case responses = "openai-responses"

    public var displayName: String {
        switch self {
        case .openai: return "OpenAI 兼容"
        case .anthropic: return "Anthropic"
        case .ollama: return "Ollama 本地"
        case .responses: return "OpenAI Responses"
        }
    }
}

public struct LLMProfile: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var name: String
    public var format: LLMFormat
    public var baseURL: String
    public var model: String
    public var apiKey: String
    public var priority: Int
    public var isDefault: Bool
    public var streaming: Bool
    public var maxTokens: Int
    public var temperature: Double
    public var contextWindowK: Int
    public var reasoningEffort: String
    public var createdAt: Date

    public init(
        id: Int64 = 0, name: String, format: LLMFormat = .openai, baseURL: String = "",
        model: String = "", apiKey: String = "", priority: Int = 0, isDefault: Bool = false,
        streaming: Bool = true, maxTokens: Int = 0, temperature: Double = 0.7,
        contextWindowK: Int = 0, reasoningEffort: String = "", createdAt: Date = Date()
    ) {
        self.id = id; self.name = name; self.format = format; self.baseURL = baseURL
        self.model = model; self.apiKey = apiKey; self.priority = priority
        self.isDefault = isDefault; self.streaming = streaming; self.maxTokens = maxTokens
        self.temperature = temperature; self.contextWindowK = contextWindowK
        self.reasoningEffort = reasoningEffort; self.createdAt = createdAt
    }

    public var maskedKey: String {
        guard !apiKey.isEmpty else { return "未设置" }
        if apiKey.count <= 8 { return "••••" }
        return String(apiKey.prefix(4)) + "••••" + String(apiKey.suffix(4))
    }
}

public struct LLMHealth: Hashable, Sendable {
    public var profileID: Int64
    public var fails: Int
    public var trips: Int
    public var openUntil: Date?
    public var lastError: String

    public init(profileID: Int64, fails: Int = 0, trips: Int = 0, openUntil: Date? = nil, lastError: String = "") {
        self.profileID = profileID; self.fails = fails; self.trips = trips
        self.openUntil = openUntil; self.lastError = lastError
    }

    public var isTripped: Bool {
        guard let openUntil else { return false }
        return openUntil > Date()
    }
}

// MARK: - Agents

public enum AgentRole: String, Codable, CaseIterable, Sendable {
    case planner, worker, retester, reporter

    public var displayName: String {
        switch self {
        case .planner: return "规划者"
        case .worker: return "执行者"
        case .retester: return "复核者"
        case .reporter: return "报告者"
        }
    }
}

public struct AgentProfile: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var key: String
    public var name: String
    public var role: AgentRole
    public var systemPrompt: String
    public var model: String
    public var maxTurns: Int
    public var enabled: Bool
    public var tools: [String]

    public init(
        id: Int64 = 0, key: String, name: String, role: AgentRole, systemPrompt: String = "",
        model: String = "", maxTurns: Int = 40, enabled: Bool = true, tools: [String] = []
    ) {
        self.id = id; self.key = key; self.name = name; self.role = role
        self.systemPrompt = systemPrompt; self.model = model; self.maxTurns = maxTurns
        self.enabled = enabled; self.tools = tools
    }
}

// MARK: - Intercept / approvals (ARTEX: intercept_rules + intercept_pending)

public enum InterceptDecision: String, Codable, Sendable {
    case allow, deny, ask
}

public struct InterceptRule: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var scope: String
    public var pattern: String
    public var decision: InterceptDecision
    public var createdAt: Date
    public init(id: Int64 = 0, scope: String = "argv", pattern: String, decision: InterceptDecision, createdAt: Date = Date()) {
        self.id = id; self.scope = scope; self.pattern = pattern
        self.decision = decision; self.createdAt = createdAt
    }
}

public struct PendingApproval: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var taskID: Int64?
    public var sessionID: String
    public var agent: String
    public var tool: String
    public var command: String
    public var risk: String
    public var state: String
    public var createdAt: Date
    public init(
        id: Int64 = 0, taskID: Int64? = nil, sessionID: String = "", agent: String = "",
        tool: String = "", command: String = "", risk: String = "medium",
        state: String = "pending", createdAt: Date = Date()
    ) {
        self.id = id; self.taskID = taskID; self.sessionID = sessionID; self.agent = agent
        self.tool = tool; self.command = command; self.risk = risk
        self.state = state; self.createdAt = createdAt
    }
}

// MARK: - Activity stream

public enum ActivityKind: String, Codable, Sendable {
    case task, planner, worker, tool, finding, traffic, approval, system, error
}

public struct ActivityEvent: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var taskID: Int64?
    public var kind: ActivityKind
    public var level: String
    public var title: String
    public var detail: String
    public var createdAt: Date
    public init(
        id: Int64 = 0, taskID: Int64? = nil, kind: ActivityKind, level: String = "info",
        title: String, detail: String = "", createdAt: Date = Date()
    ) {
        self.id = id; self.taskID = taskID; self.kind = kind; self.level = level
        self.title = title; self.detail = detail; self.createdAt = createdAt
    }
}

// MARK: - Coverage (ARTEX: coverage ledger)

public struct CoverageEntry: Hashable, Sendable {
    public var assetID: Int64
    public var intentCount: Int
    public var lastTested: Date?
    public init(assetID: Int64, intentCount: Int = 0, lastTested: Date? = nil) {
        self.assetID = assetID; self.intentCount = intentCount; self.lastTested = lastTested
    }
}

// MARK: - Chat

public struct ChatMessage: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var sessionID: String
    public var role: String
    public var content: String
    public var createdAt: Date
    public init(id: Int64 = 0, sessionID: String, role: String, content: String, createdAt: Date = Date()) {
        self.id = id; self.sessionID = sessionID; self.role = role
        self.content = content; self.createdAt = createdAt
    }
}

// MARK: - Small helpers

public extension Date {
    var relativeLabel: String {
        #if canImport(Darwin)
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.unitsStyle = .short
        return f.localizedString(for: self, relativeTo: Date())
        #else
        let seconds = Int(Date().timeIntervalSince(self))
        if seconds < 45 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return shortTime
        #endif
    }

    var shortTime: String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f.string(from: self)
    }

    var clockTime: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: self)
    }
}
