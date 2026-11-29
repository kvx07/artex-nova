import Foundation

// MARK: - Tool contract (Norma: tool.CoreTool, fail-closed defaults)

public struct ToolContext: Sendable {
    public var taskID: Int64?
    public var intentNodeID: Int64?
    public var claimToken: String?
    public var engine: Engine?
    public var sessionID: String
    public var agent: String
    public var workspace: URL
    public var store: Store
    public var scope: ScopePolicy

    public init(
        taskID: Int64?, intentNodeID: Int64? = nil, claimToken: String? = nil,
        engine: Engine? = nil, sessionID: String, agent: String, workspace: URL, store: Store, scope: ScopePolicy
    ) {
        self.taskID = taskID; self.intentNodeID = intentNodeID; self.claimToken = claimToken
        self.engine = engine
        self.sessionID = sessionID
        self.agent = agent; self.workspace = workspace; self.store = store; self.scope = scope
    }
}

public struct ToolResult: Sendable {
    public var content: String
    public var isError: Bool
    public var exchangeID: Int64?

    public init(_ content: String, isError: Bool = false, exchangeID: Int64? = nil) {
        self.content = content; self.isError = isError; self.exchangeID = exchangeID
    }

    public static func error(_ message: String) -> ToolResult {
        ToolResult("ERROR: \(message)", isError: true)
    }
}

public protocol CoreTool: Sendable {
    var name: String { get }
    var spec: ToolSpec { get }
    /// Fail-closed: a tool is mutating (and therefore approval-gated) unless it opts out.
    var isMutating: Bool { get }
    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult
}

public extension CoreTool {
    var isMutating: Bool { true }
    var spec: ToolSpec { ToolSpec(name: name, description: "", schema: .object(["type": .string("object")])) }
}

// MARK: - Registry

public final class ToolRegistry: @unchecked Sendable {
    private var tools: [String: CoreTool] = [:]
    private let lock = NSLock()

    public init(_ tools: [CoreTool]) {
        for tool in tools { self.tools[tool.name] = tool }
    }

    public func tool(_ name: String) -> CoreTool? {
        lock.lock(); defer { lock.unlock() }
        return tools[name]
    }

    public func specs() -> [ToolSpec] {
        lock.lock(); defer { lock.unlock() }
        return tools.values.map(\.spec).sorted { $0.name < $1.name }
    }

    public func summaries() -> [(name: String, description: String, mutating: Bool)] {
        lock.lock(); defer { lock.unlock() }
        return tools.values
            .map { ($0.name, $0.spec.description, $0.isMutating) }
            .sorted { $0.0 < $1.0 }
    }

    public static let sharedWorker: ToolRegistry = worker()

    public func unregister(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        tools[name] = nil
    }

    public func register(_ tool: CoreTool) {
        lock.lock(); defer { lock.unlock() }
        tools[tool.name] = tool
    }

    public func names() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return tools.keys.sorted()
    }

    public static func planner() -> ToolRegistry {
        ToolRegistry([
            GraphOverviewTool(), AddIntentTool(), RecordFactTool(), SetGoalStateTool(), RecordAssetTool(),
            ProveGoalTool(), UntestedAssetsTool(), LeaseStatusTool(), KillWorkTool(),
        ])
    }

    public static func worker() -> ToolRegistry {
        ToolRegistry([
            BashTool(), HTTPRequestTool(), WebFetchTool(),
            GraphOverviewTool(), AddIntentTool(), RecordFactTool(), RecordFindingTool(),
            RecordAssetTool(), InsertAssetsTool(), IngestScanOutputTool(),
            RecordCoverageTool(), ListAssetsTool(), ListFindingsTool(),
            ReadFileTool(), RecordHintTool(), SearchTrafficTool(),
        ])
    }
}

// MARK: - JSON schema helpers

public enum JSONSchema {
    public static func object(
        _ properties: [String: JSONValue], required: [String] = []
    ) -> JSONValue {
        var dict: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties),
            "additionalProperties": .bool(false),
        ]
        if !required.isEmpty { dict["required"] = .array(required.map { .string($0) }) }
        return .object(dict)
    }

    public static func string(_ description: String, enum values: [String] = []) -> JSONValue {
        var dict: [String: JSONValue] = ["type": .string("string"), "description": .string(description)]
        if !values.isEmpty { dict["enum"] = .array(values.map { .string($0) }) }
        return .object(dict)
    }

    public static func integer(_ description: String) -> JSONValue {
        .object(["type": .string("integer"), "description": .string(description)])
    }

    public static func boolean(_ description: String) -> JSONValue {
        .object(["type": .string("boolean"), "description": .string(description)])
    }

    public static func array(_ description: String, of item: JSONValue) -> JSONValue {
        .object(["type": .string("array"), "description": .string(description), "items": item])
    }
}

// MARK: - Scope policy (which hosts a task may touch)

public struct ScopePolicy: Sendable, Equatable {
    public var allowedHosts: Set<String>
    public var allowLocalhost: Bool
    public var allowPrivateRanges: Bool
    public var allowAnyHost: Bool

    public init(allowedHosts: Set<String> = [], allowLocalhost: Bool = true, allowPrivateRanges: Bool = true, allowAnyHost: Bool = true) {
        self.allowedHosts = allowedHosts
        self.allowLocalhost = allowLocalhost
        self.allowPrivateRanges = allowPrivateRanges
        self.allowAnyHost = allowAnyHost
    }

    /// Extract hosts/IPs mentioned in the task goal — ARTEX's auto-scope hygiene,
    /// reduced to a fast local heuristic.
    public static func derive(from text: String) -> ScopePolicy {
        var hosts: Set<String> = []
        let pattern = #"(?i)\b((?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}|\d{1,3}(?:\.\d{1,3}){3})\b"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                if let range = Range(match.range, in: text) {
                    hosts.insert(text[range].lowercased())
                }
            }
        }
        // A goal that names a host defines the boundary; only a host-less goal stays open.
        return ScopePolicy(allowedHosts: hosts, allowAnyHost: hosts.isEmpty)
    }

    public func check(_ url: URL) -> (ok: Bool, reason: String) {
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return (false, "URL 缺少 host")
        }
        if allowAnyHost { return (true, "全局放行（未绑定 scope）") }
        if host == "localhost" || host == "127.0.0.1" || host == "::1" {
            return allowLocalhost ? (true, "本地回环") : (false, "禁止访问回环地址")
        }
        if allowedHosts.contains(host) || allowedHosts.contains(where: { host.hasSuffix("." + $0) }) {
            return (true, "命中任务 scope")
        }
        if isPrivate(host) {
            return allowPrivateRanges ? (true, "内网地址（策略允许）") : (false, "禁止访问内网地址")
        }
        return (false, "host \(host) 不在任务 scope 内")
    }

    private func isPrivate(_ host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        switch parts[0] {
        case 10: return true
        case 172: return (16...31).contains(parts[1])
        case 192: return parts[1] == 168
        default: return false
        }
    }
}
