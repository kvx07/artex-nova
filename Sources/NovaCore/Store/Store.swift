import Foundation

/// Single-process persistence facade. ARTEX runs Go + PostgreSQL + Docker;
/// Nova runs one SQLite file in WAL mode inside the app container.
public final class Store: @unchecked Sendable {
    public let db: Database
    public let graph: GraphStore
    public let tasks: TaskStore
    public let findings: FindingStore
    public let traffic: TrafficStore
    public let config: ConfigStore
    public let activity: ActivityStore
    public let agentRuns: AgentRunStore

    public init(path: String) throws {
        let db = try Database(path: path)
        try Schema.migrate(db)
        try Schema.seedIfEmpty(db)
        self.db = db
        self.graph = GraphStore(db: db)
        self.tasks = TaskStore(db: db)
        self.findings = FindingStore(db: db)
        self.traffic = TrafficStore(db: db)
        self.config = ConfigStore(db: db)
        self.activity = ActivityStore(db: db)
        self.agentRuns = AgentRunStore(db: db)
    }

    /// Default location: ~/Library/Application Support/ARTEXNova/nova.sqlite
    public static func defaultPath() -> String {
        Paths.database()
    }

    public static func openDefault() throws -> Store {
        try Store(path: defaultPath())
    }

    /// Brings the database back to a consistent state after a crash or force-quit:
    /// tasks stuck in `running` become `paused`, claimed intents go back to `open`.
    @discardableResult
    public func recoverOrphanedRuns() throws -> (taskIDs: [Int64], intents: Int) {
        let tasks = try db.query("""
        UPDATE tasks SET status='paused', paused=1
         WHERE status='running'
        RETURNING id
        """) { $0.int(0) }
        let intents = try db.query("""
        UPDATE exploration_nodes
           SET state='open', owner=NULL, claim_token=NULL, heartbeat_at=NULL
         WHERE kind='intent' AND state='running'
        RETURNING id
        """) { $0.int(0) }
        let approvals = try db.query("""
        UPDATE intercept_pending SET state='expired'
         WHERE state='pending'
        RETURNING id
        """) { $0.int(0) }
        if !tasks.isEmpty || !intents.isEmpty || !approvals.isEmpty {
            try activity.log(
                kind: .system, level: "warn",
                title: "恢复中断的运行",
                detail: "任务 \(tasks.count) 个置为暂停，意图 \(intents.count) 个重新入队，过期审批 \(approvals.count) 条"
            )
        }
        return (tasks, intents.count)
    }

    /// One round trip instead of nine: the dashboard refreshes on every engine event.
    public func counts() throws -> DashboardCounts {
        try db.queryOne("""
        SELECT
          (SELECT COUNT(*) FROM assets),
          (SELECT COUNT(*) FROM tasks),
          (SELECT COUNT(*) FROM tasks WHERE status='running'),
          (SELECT COUNT(*) FROM findings),
          (SELECT COUNT(*) FROM findings WHERE status='confirmed'),
          (SELECT COUNT(*) FROM exchanges),
          (SELECT COUNT(*) FROM exploration_nodes WHERE kind='intent'),
          (SELECT COUNT(*) FROM exploration_nodes WHERE kind='intent' AND state IN ('open','running')),
          (SELECT COUNT(*) FROM intercept_pending WHERE state='pending')
        """) { row in
            DashboardCounts(
                assets: Int(row.int(0)), tasks: Int(row.int(1)), runningTasks: Int(row.int(2)),
                findings: Int(row.int(3)), confirmedFindings: Int(row.int(4)), exchanges: Int(row.int(5)),
                intents: Int(row.int(6)), openIntents: Int(row.int(7)), pendingApprovals: Int(row.int(8))
            )
        } ?? DashboardCounts()
    }

    /// Global ⌘K search across assets, findings, intents and traffic hosts.
    public func search(_ query: String, limit: Int = 30) throws -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let like = "%\(trimmed)%"
        var hits: [SearchHit] = []
        hits += try db.query(
            "SELECT id, type, COALESCE(url, domain, ip, '') AS name FROM assets WHERE name LIKE ? OR COALESCE(page_title,'') LIKE ? LIMIT ?",
            [.text(like), .text(like), .int(Int64(limit))]
        ) { row in
            SearchHit(id: row.int(0), kind: "asset", title: row.string(2), subtitle: row.string(1))
        }
        hits += try db.query(
            "SELECT id, name, severity FROM findings WHERE name LIKE ? OR summary LIKE ? LIMIT ?",
            [.text(like), .text(like), .int(Int64(limit))]
        ) { row in
            SearchHit(id: row.int(0), kind: "finding", title: row.string(1), subtitle: row.string(2))
        }
        hits += try db.query(
            "SELECT id, title, state FROM exploration_nodes WHERE kind='intent' AND (title LIKE ? OR body LIKE ?) LIMIT ?",
            [.text(like), .text(like), .int(Int64(limit))]
        ) { row in
            SearchHit(id: row.int(0), kind: "intent", title: row.string(1), subtitle: row.string(2))
        }
        hits += try db.query(
            "SELECT id, method || ' ' || url, host FROM exchanges WHERE url LIKE ? LIMIT ?",
            [.text(like), .int(Int64(limit))]
        ) { row in
            SearchHit(id: row.int(0), kind: "traffic", title: row.string(1), subtitle: row.string(2))
        }
        return Array(hits.prefix(limit))
    }
}

public struct DashboardCounts: Sendable, Hashable {
    public init(
        assets: Int = 0, tasks: Int = 0, runningTasks: Int = 0, findings: Int = 0,
        confirmedFindings: Int = 0, exchanges: Int = 0, intents: Int = 0,
        openIntents: Int = 0, pendingApprovals: Int = 0
    ) {
        self.assets = assets; self.tasks = tasks; self.runningTasks = runningTasks
        self.findings = findings; self.confirmedFindings = confirmedFindings
        self.exchanges = exchanges; self.intents = intents
        self.openIntents = openIntents; self.pendingApprovals = pendingApprovals
    }

    public var assets: Int
    public var tasks: Int
    public var runningTasks: Int
    public var findings: Int
    public var confirmedFindings: Int
    public var exchanges: Int
    public var intents: Int
    public var openIntents: Int
    public var pendingApprovals: Int
}

public struct SearchHit: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var kind: String
    public var title: String
    public var subtitle: String

    public var key: String { "\(kind)#\(id)" }
}
