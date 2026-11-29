import Foundation

extension ConfigStore {
    // MARK: - MCP servers

    public func mcpServers() throws -> [MCPServerConfig] {
        try db.query("SELECT id, name, command, args, enabled FROM mcp_servers ORDER BY name") { row in
            let raw = row.string(3)
            let args = (try? JSONDecoder().decode([String].self, from: Data(raw.utf8))) ?? []
            return MCPServerConfig(
                id: row.int(0), name: row.string(1), command: row.string(2),
                args: args, enabled: row.int(4) != 0
            )
        }
    }

    public func addMCPServer(name: String, command: String, args: [String], enabled: Bool = true) throws {
        let encoded = String(data: (try? JSONEncoder().encode(args)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        try db.run("""
        INSERT INTO mcp_servers(name, command, args, enabled, created_at) VALUES(?,?,?,?,?)
        ON CONFLICT(name) DO UPDATE SET command=excluded.command, args=excluded.args, enabled=excluded.enabled
        """, [
            .text(name), .text(command), .text(encoded), .int(enabled ? 1 : 0),
            .int(Int64(Date().timeIntervalSince1970 * 1000)),
        ])
    }

    public func updatePriority(id: Int64, priority: Int) throws {
        try db.run("UPDATE llm_profiles SET priority=? WHERE id=?", [.int(Int64(priority)), .int(id)])
    }

    public func setMCPServerEnabled(id: Int64, enabled: Bool) throws {
        try db.run("UPDATE mcp_servers SET enabled=? WHERE id=?", [.int(enabled ? 1 : 0), .int(id)])
    }

    public func removeMCPServer(id: Int64) throws {
        try db.run("DELETE FROM mcp_servers WHERE id=?", [.int(id)])
    }

    // MARK: - Skills

    public func skills() throws -> [SkillEntry] {
        try db.query("SELECT id, name, path, summary, enabled FROM skills ORDER BY name") { row in
            SkillEntry(
                id: row.int(0), name: row.string(1), path: row.string(2),
                summary: row.string(3), enabled: row.int(4) != 0
            )
        }
    }

    public func setSkillEnabled(id: Int64, enabled: Bool) throws {
        try db.run("UPDATE skills SET enabled=? WHERE id=?", [.int(enabled ? 1 : 0), .int(id)])
    }

    /// Reconciles the skills directory with the table.
    @discardableResult
    public func syncSkills() throws -> Int {
        let found = SkillStore.scan()
        for entry in found {
            try db.run("""
            INSERT INTO skills(name, path, summary, enabled, created_at) VALUES(?,?,?,1,?)
            ON CONFLICT(name) DO UPDATE SET path=excluded.path, summary=excluded.summary
            """, [
                .text(entry.name), .text(entry.path), .text(entry.summary),
                .int(Int64(Date().timeIntervalSince1970 * 1000)),
            ])
        }
        return found.count
    }
}
