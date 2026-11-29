import Foundation

public struct AgentRun: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var taskID: Int64?
    public var intentID: Int64?
    public var agent: String
    public var model: String
    public var status: String
    public var prompt: String
    public var output: String
    public var reasoning: String
    public var promptTokens: Int
    public var completionTokens: Int
    public var startedAt: Date
    public var finishedAt: Date?
    public var error: String

    public var duration: TimeInterval? {
        finishedAt.map { $0.timeIntervalSince(startedAt) }
    }

    /// Wall-clock end used for time-window attribution: a run still in flight
    /// covers "up to now".
    public func end(_ now: Date = Date()) -> Date {
        finishedAt ?? now
    }

    public var tokensUsed: Int { promptTokens + completionTokens }
}

/// Per-call record of what each agent did: prompt, output, and the model's reasoning.
public final class AgentRunStore: @unchecked Sendable {
    let db: Database
    init(db: Database) { self.db = db }

    private static let columns = """
    id, task_id, intent_id, agent, model, status, prompt, output, reasoning,
    prompt_tokens, completion_tokens, started_at, finished_at, error
    """

    private static func run(_ row: Row) -> AgentRun {
        AgentRun(
            id: row.int(0),
            taskID: row.optInt(1).map(Int64.init),
            intentID: row.optInt(2).map(Int64.init),
            agent: row.string(3), model: row.string(4), status: row.string(5),
            prompt: row.string(6), output: row.string(7), reasoning: row.string(8),
            promptTokens: Int(row.int(9)), completionTokens: Int(row.int(10)),
            startedAt: row.date(11), finishedAt: row.optDate(12), error: row.string(13)
        )
    }

    @discardableResult
    public func begin(taskID: Int64?, intentID: Int64?, agent: String, model: String, prompt: String) throws -> Int64 {
        try db.run("""
        INSERT INTO agent_runs(task_id, intent_id, agent, model, status, prompt, started_at)
        VALUES(?,?,?,?, 'running', ?, ?)
        """, [
            taskID.map { .int($0) } ?? .null,
            intentID.map { .int($0) } ?? .null,
            .text(agent), .text(model), .text(String(prompt.prefix(8_000))),
            .int(Int64(Date().timeIntervalSince1970 * 1000)),
        ])
        return Int64(try db.scalarInt("SELECT last_insert_rowid()"))
    }

    public func finish(
        _ id: Int64, status: String, output: String, reasoning: String,
        promptTokens: Int, completionTokens: Int, error: String = ""
    ) throws {
        try db.run("""
        UPDATE agent_runs
           SET status=?, output=?, reasoning=?, prompt_tokens=?, completion_tokens=?,
               finished_at=?, error=?
         WHERE id=?
        """, [
            .text(status), .text(String(output.prefix(8_000))), .text(String(reasoning.prefix(16_000))),
            .int(Int64(promptTokens)), .int(Int64(completionTokens)),
            .int(Int64(Date().timeIntervalSince1970 * 1000)), .text(String(error.prefix(2_000))),
            .int(id),
        ])
    }

    public func recent(limit: Int = 100) throws -> [AgentRun] {
        try db.query("""
        SELECT \(Self.columns) FROM agent_runs ORDER BY id DESC LIMIT ?
        """, [.int(Int64(limit))], Self.run)
    }

    /// Every recorded call for one task, oldest first — the execution flow needs
    /// the whole history of a task, not just the newest page of the log.
    public func runs(forTask taskID: Int64, limit: Int = 200) throws -> [AgentRun] {
        try db.query("""
        SELECT \(Self.columns) FROM agent_runs
         WHERE task_id=? ORDER BY id ASC LIMIT ?
        """, [.int(taskID), .int(Int64(limit))], Self.run)
    }

    /// Calls belonging to one intent (the planner's runs carry intent_id NULL).
    public func runs(forIntent intentID: Int64) throws -> [AgentRun] {
        try db.query("""
        SELECT \(Self.columns) FROM agent_runs
         WHERE intent_id=? ORDER BY id ASC
        """, [.int(intentID)], Self.run)
    }
}
