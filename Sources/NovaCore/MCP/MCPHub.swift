import Foundation

/// Owns MCP server processes and exposes their tools to the worker registry.
public actor MCPHub {
    public static let shared = MCPHub()
    private var clients: [String: MCPClient] = [:]
    private var specs: [String: [MCPToolSpec]] = [:]

    public init() {}

    @discardableResult
    public func reload(store: Store) -> (servers: Int, tools: Int) {
        stopAll()
        var toolCount = 0
        for config in (try? store.config.mcpServers()) ?? [] where config.enabled {
            let client = MCPClient(name: config.name, command: config.command, args: config.args)
            do {
                try client.start()
                let list = try client.listTools()
                clients[config.name] = client
                specs[config.name] = list
                toolCount += list.count
                for spec in list {
                    ToolRegistry.sharedWorker.register(MCPToolProxy(server: config.name, remote: spec))
                }
            } catch {
                try? store.activity.log(
                    kind: .system, level: "warn",
                    title: "MCP 启动失败：\(config.name)", detail: error.localizedDescription
                )
            }
        }
        return (clients.count, toolCount)
    }

    public func call(server: String, tool: String, arguments: JSONValue) throws -> String {
        guard let client = clients[server] else { throw MCPError.notRunning }
        return try client.call(tool: tool, arguments: arguments)
    }

    /// Test hook: kill children after a successful handshake.
    public func killProcessesForTesting() {
        for client in clients.values { client.killForTesting() }
    }

    public func toolCount() -> Int { specs.values.reduce(0) { $0 + $1.count } }
    public func serverNames() -> [String] { clients.keys.sorted() }

    public func stopAll() {
        for name in clients.keys {
            for spec in specs[name] ?? [] {
                ToolRegistry.sharedWorker.unregister("mcp__\(name)__\(spec.name)")
            }
        }
        for client in clients.values { client.stop() }
        clients.removeAll()
        specs.removeAll()
    }
}

/// A remote MCP tool exposed as a local CoreTool.
struct MCPToolProxy: CoreTool {
    let server: String
    let remote: MCPToolSpec

    var name: String { "mcp__\(server)__\(remote.name)" }
    var isMutating: Bool { true }

    var spec: ToolSpec {
        ToolSpec(name: name, description: "[\(server)] \(remote.description)", schema: remote.schema)
    }

    func execute(_ input: JSONValue, context: ToolContext) async -> ToolResult {
        do {
            let output = try await MCPHub.shared.call(server: server, tool: remote.name, arguments: input)
            return ToolResult(output.isEmpty ? "（无输出）" : output)
        } catch {
            return .error(error.localizedDescription)
        }
    }
}
