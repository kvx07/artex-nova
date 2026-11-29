import Foundation

// MARK: - Row mapping

enum RowMap {
    static func node(_ row: Row) -> GraphNode {
        GraphNode(
            id: row.int(0),
            explorationID: row.int(1),
            kind: NodeKind(rawValue: row.string(2)) ?? .intent,
            state: NodeState(rawValue: row.string(3)) ?? .open,
            title: row.string(4),
            body: row.string(5),
            payload: row.json(6),
            priority: row.int(7, default: 0),
            origin: row.optString(8),
            owner: row.optString(9),
            blockedReason: row.optString(10),
            createdAt: row.date(11),
            updatedAt: row.date(12),
            completedAt: row.optDate(13),
            heartbeatAt: row.optDate(14),
            claimToken: row.optString(15)
        )
    }

    static let nodeColumns = """
    id, exploration_id, kind, state, title, body, payload, priority, origin, owner,
    blocked_reason, created_at, updated_at, completed_at, heartbeat_at, claim_token
    """

    static func asset(_ row: Row) -> Asset {
        Asset(
            id: row.int(0),
            type: AssetType(rawValue: row.string(1)) ?? .service,
            domain: row.optString(2),
            rootDomain: row.optString(3),
            ip: row.optString(4),
            port: row.optInt(5),
            url: row.optString(6),
            method: row.optString(7),
            serviceName: row.optString(8),
            serviceType: row.optString(9),
            statusCode: row.optInt(10),
            pageTitle: row.optString(11),
            technologies: row.jsonStringArray(12),
            companyID: row.optInt(13).map(Int64.init),
            taskIDs: row.jsonIntArray(14),
            createdAt: row.date(15),
            lastSeen: row.date(16),
            extra: row.json(17)
        )
    }

    static let assetColumns = """
    id, type, domain, root_domain, ip, port, url, method, service_name, service_type,
    status_code, page_title, technologies, company_id, task_ids, created_at, last_seen, extra
    """

    static func binding(_ row: Row) -> FindingBinding {
        FindingBinding(
            id: row.int(0), findingID: row.int(1), exchangeID: row.int(2),
            quote: row.string(3),
            role: BindingRole(rawValue: row.string(4)) ?? .proof,
            position: row.int(5, default: 0),
            note: row.string(6),
            requestDigest: row.string(7),
            responseDigest: row.string(8),
            capturedAt: row.optDate(9)
        )
    }

    static let bindingColumns = "id, finding_id, exchange_id, quote, role, position, note, req_sha256, resp_sha256, captured_at"

    static func finding(_ row: Row) -> Finding {
        Finding(
            id: row.int(0),
            taskID: row.optInt(1).map(Int64.init),
            nodeID: row.optInt(2).map(Int64.init),
            vulnClass: row.string(3),
            name: row.string(4),
            severity: Severity(rawValue: row.string(5)) ?? .info,
            summary: row.string(6),
            evidence: row.string(7),
            report: row.string(8),
            worker: row.string(9),
            assetIDs: row.jsonIntArray(10),
            status: FindingStatus(rawValue: row.string(11)) ?? .pending,
            poeLevel: row.int(12, default: 0),
            verification: VerificationStatus(rawValue: row.string(13)) ?? .unverified,
            verificationNote: row.string(14),
            evidenceVersion: row.int(15, default: 0),
            reportEvidenceVersion: row.int(16, default: 0),
            createdAt: row.date(17)
        )
    }

    static let findingColumns = """
    id, task_id, node_id, vuln_class, name, severity, summary, evidence, report, worker,
    asset_ids, status, poe_level, verification_status, verification_note,
    evidence_version, report_evidence_version, created_at
    """

    static func task(_ row: Row) -> SecurityTask {
        SecurityTask(
            id: row.int(0),
            name: row.string(1),
            goal: row.string(2),
            detail: row.string(3),
            status: TaskStatus(rawValue: row.string(4)) ?? .created,
            paused: row.int(5) != 0,
            queued: row.int(6) != 0,
            explorationID: row.int(7),
            llmProfileID: row.optInt(8).map(Int64.init),
            companyID: row.optInt(9).map(Int64.init),
            tokenBudget: row.int(10, default: 0),
            turnBudget: row.int(11, default: 0),
            tokensUsed: row.int(12, default: 0),
            turnsUsed: row.int(13, default: 0),
            createdAt: row.date(14),
            startedAt: row.optDate(15),
            finishedAt: row.optDate(16)
        )
    }

    static let taskColumns = """
    id, name, goal, description, status, paused, queued, exploration_id, llm_profile_id,
    company_id, token_budget, turn_budget, tokens_used, turns_used, created_at, started_at, finished_at
    """

    static func exchange(_ row: Row) -> Exchange {
        Exchange(
            id: row.int(0),
            taskID: row.optInt(1).map(Int64.init),
            sessionID: row.string(2),
            method: row.string(3),
            url: row.string(4),
            host: row.string(5),
            path: row.string(6),
            statusCode: row.int(7, default: 0),
            requestHeaders: row.json(8),
            requestBody: row.data(9),
            responseHeaders: row.json(10),
            responseBody: row.data(11),
            mime: row.string(12),
            durationMS: row.int(13, default: 0),
            source: row.string(14),
            createdAt: row.date(15)
        )
    }

    static let exchangeColumns = """
    id, task_id, session_id, method, url, host, path, status_code, req_headers, req_body,
    resp_headers, resp_body, mime, duration_ms, source, created_at
    """

    static func llmProfile(_ row: Row) -> LLMProfile {
        LLMProfile(
            id: row.int(0),
            name: row.string(1),
            format: LLMFormat(rawValue: row.string(2)) ?? .openai,
            baseURL: row.string(3),
            model: row.string(4),
            apiKey: row.string(5),
            priority: row.int(6, default: 0),
            isDefault: row.int(7) != 0,
            streaming: row.int(8) != 0,
            maxTokens: row.int(9, default: 0),
            temperature: row.double(10),
            contextWindowK: row.int(11, default: 0),
            reasoningEffort: row.string(12),
            createdAt: row.date(13)
        )
    }

    static let llmProfileColumns = """
    id, name, format, base_url, model, api_key, priority, is_default, streaming,
    max_tokens, temperature, context_window_k, reasoning_effort, created_at
    """

    static func agent(_ row: Row) -> AgentProfile {
        AgentProfile(
            id: row.int(0),
            key: row.string(1),
            name: row.string(2),
            role: AgentRole(rawValue: row.string(3)) ?? .worker,
            systemPrompt: row.string(4),
            model: row.string(5),
            maxTurns: row.int(6, default: 40),
            enabled: row.int(7) != 0,
            tools: row.jsonStringArray(8)
        )
    }

    static func retest(_ row: Row) -> Retest {
        Retest(
            id: row.int(0),
            findingID: row.int(1),
            status: RetestStatus(rawValue: row.string(2)) ?? .pending,
            verdict: RetestVerdict(rawValue: row.string(3)),
            summary: row.string(4),
            evidence: row.string(5),
            exchangeIDs: row.jsonIntArray(6),
            notes: row.string(7),
            createdAt: row.date(8),
            finishedAt: row.optDate(9)
        )
    }

    static let retestColumns = "id, finding_id, status, verdict, summary, evidence, exchange_ids, notes, created_at, finished_at"

    static func activity(_ row: Row) -> ActivityEvent {
        ActivityEvent(
            id: row.int(0),
            taskID: row.optInt(1).map(Int64.init),
            kind: ActivityKind(rawValue: row.string(2)) ?? .system,
            level: row.string(3),
            title: row.string(4),
            detail: row.string(5),
            createdAt: row.date(6)
        )
    }
}

// MARK: - Exploration graph

public final class GraphStore: @unchecked Sendable {
    private let db: Database
    init(db: Database) { self.db = db }

    private func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    public func createExploration(goal: String, description: String = "") throws -> Exploration {
        let ts = now()
        let id = try db.run(
            "INSERT INTO explorations(goal, description, status, round_no, created_at, updated_at) VALUES(?,?, 'open', 0, ?, ?)",
            [.text(goal), .text(description), .int(ts), .int(ts)]
        )
        _ = try addNode(explorationID: id, kind: .begin, state: .open, title: "起点", body: goal)
        _ = try addNode(explorationID: id, kind: .goal, state: .open, title: "目标", body: goal)
        return Exploration(id: id, goal: goal, status: "open", roundNo: 0, createdAt: Date(timeIntervalSince1970: Double(ts) / 1000))
    }

    public func exploration(_ id: Int64) throws -> Exploration? {
        try db.queryOne("SELECT id, goal, status, round_no, created_at FROM explorations WHERE id=?", [.int(id)]) { row in
            Exploration(id: row.int(0), goal: row.string(1), status: row.string(2), roundNo: row.int(3, default: 0), createdAt: row.date(4))
        }
    }

    @discardableResult
    public func bumpRound(_ explorationID: Int64) throws -> Int {
        try db.run("UPDATE explorations SET round_no = round_no + 1, updated_at=? WHERE id=?", [.int(now()), .int(explorationID)])
        return try db.scalarInt("SELECT round_no FROM explorations WHERE id=?", [.int(explorationID)])
    }

    public func setExplorationStatus(_ id: Int64, status: String) throws {
        try db.run("UPDATE explorations SET status=?, updated_at=? WHERE id=?", [.text(status), .int(now()), .int(id)])
    }

    @discardableResult
    public func addNode(
        explorationID: Int64, kind: NodeKind, state: NodeState, title: String,
        body: String = "", payload: [String: String] = [:], priority: Int = 0,
        origin: String? = nil, owner: String? = nil
    ) throws -> Int64 {
        let ts = now()
        return try db.run("""
        INSERT INTO exploration_nodes(exploration_id, kind, state, title, body, payload, priority, origin, owner, created_at, updated_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?)
        """, [
            .int(explorationID), .text(kind.rawValue), .text(state.rawValue), .text(title),
            .text(body), .text(JSONBox.string(payload)), .int(Int64(priority)),
            .opt(origin), .opt(owner), .int(ts), .int(ts),
        ])
    }

    public func updateNode(
        _ id: Int64, state: NodeState? = nil, title: String? = nil, body: String? = nil,
        blockedReason: String? = nil, owner: String? = nil
    ) throws {
        var sets: [String] = ["updated_at = ?"]
        var binds: [SQLValue] = [.int(now())]
        if let state {
            sets.append("state = ?"); binds.append(.text(state.rawValue))
            if state.isTerminal { sets.append("completed_at = ?"); binds.append(.int(now())) }
        }
        if let title { sets.append("title = ?"); binds.append(.text(title)) }
        if let body { sets.append("body = ?"); binds.append(.text(body)) }
        if let blockedReason { sets.append("blocked_reason = ?"); binds.append(.text(blockedReason)) }
        if let owner { sets.append("owner = ?"); binds.append(.text(owner)) }
        binds.append(.int(id))
        try db.run("UPDATE exploration_nodes SET \(sets.joined(separator: ", ")) WHERE id = ?", binds)
    }

    public func node(_ id: Int64) throws -> GraphNode? {
        try db.queryOne("SELECT \(RowMap.nodeColumns) FROM exploration_nodes WHERE id=?", [.int(id)]) { RowMap.node($0) }
    }

    public func nodes(explorationID: Int64, kind: NodeKind? = nil, limit: Int = 2000) throws -> [GraphNode] {
        var binds: [SQLValue] = [.int(explorationID)]
        var sql = "SELECT \(RowMap.nodeColumns) FROM exploration_nodes WHERE exploration_id=?"
        if let kind { sql += " AND kind=?"; binds.append(.text(kind.rawValue)) }
        sql += " ORDER BY priority DESC, id ASC LIMIT ?"
        binds.append(.int(Int64(limit)))
        return try db.query(sql, binds) { RowMap.node($0) }
    }

    public func intents(explorationID: Int64, states: [NodeState] = [.open, .running]) throws -> [GraphNode] {
        guard !states.isEmpty else { return [] }
        let placeholders = states.map { _ in "?" }.joined(separator: ",")
        var binds: [SQLValue] = [.int(explorationID)]
        binds += states.map { .text($0.rawValue) }
        return try db.query("""
        SELECT \(RowMap.nodeColumns) FROM exploration_nodes
        WHERE exploration_id=? AND kind='intent' AND state IN (\(placeholders))
        ORDER BY priority DESC, id ASC
        """, binds) { RowMap.node($0) }
    }

    /// Atomic claim: one worker takes one open intent, with a fencing token + heartbeat.
    public func claimNextIntent(explorationID: Int64, owner: String) throws -> GraphNode? {
        let token = UUID().uuidString
        let ts = now()
        return try db.queryOne("""
        UPDATE exploration_nodes
           SET state='running', owner=?, claim_token=?, heartbeat_at=?, updated_at=?
         WHERE id = (
            SELECT id FROM exploration_nodes
             WHERE exploration_id=? AND kind='intent' AND state='open'
             ORDER BY priority DESC, id ASC LIMIT 1)
        RETURNING \(RowMap.nodeColumns)
        """, [.text(owner), .text(token), .int(ts), .int(ts), .int(explorationID)]) { RowMap.node($0) }
    }

    public func heartbeat(nodeID: Int64, token: String? = nil) throws {
        if let token, !token.isEmpty {
            try db.run("""
            UPDATE exploration_nodes SET heartbeat_at=?, updated_at=?
             WHERE id=? AND claim_token=? AND state='running'
            """, [.int(now()), .int(now()), .int(nodeID), .text(token)])
        } else {
            try db.run("UPDATE exploration_nodes SET heartbeat_at=?, updated_at=? WHERE id=?", [.int(now()), .int(now()), .int(nodeID)])
        }
    }

    /// Only the worker holding the current fence token may settle an intent.
    @discardableResult
    public func completeIntent(_ id: Int64, token: String, state: NodeState) throws -> Bool {
        let rows = try db.query("""
        UPDATE exploration_nodes
           SET state=?, completed_at=?, updated_at=?, claim_token=NULL
         WHERE id=? AND claim_token=? AND state='running'
        RETURNING id
        """, [.text(state.rawValue), .int(now()), .int(now()), .int(id), .text(token)]) { $0.int(0) }
        return !rows.isEmpty
    }

    /// Re-queue intents whose owner died mid-run (ARTEX: IntentClaimTTL takeover).
    @discardableResult
    public func reclaimStale(explorationID: Int64, ttl: TimeInterval = 180) throws -> Int {
        let cutoff = Int64((Date().timeIntervalSince1970 - ttl) * 1000)
        let rows = try db.query("""
        UPDATE exploration_nodes SET state='open', owner=NULL, claim_token=NULL, heartbeat_at=NULL, updated_at=?
         WHERE exploration_id=? AND kind='intent' AND state='running'
           AND (heartbeat_at IS NULL OR heartbeat_at <= ?)
        RETURNING id
        """, [.int(now()), .int(explorationID), .int(cutoff)]) { $0.int(0) }
        return rows.count
    }

    public func addEdge(explorationID: Int64, src: Int64, dst: Int64, rel: EdgeRel) throws {
        try db.run("""
        INSERT OR IGNORE INTO exploration_edges(exploration_id, src_id, dst_id, rel, created_at)
        VALUES(?,?,?,?,?)
        """, [.int(explorationID), .int(src), .int(dst), .text(rel.rawValue), .int(now())])
    }

    public func edges(explorationID: Int64) throws -> [GraphEdge] {
        try db.query("SELECT exploration_id, src_id, dst_id, rel FROM exploration_edges WHERE exploration_id=?", [.int(explorationID)]) { row in
            GraphEdge(explorationID: row.int(0), src: row.int(1), dst: row.int(2), rel: EdgeRel(rawValue: row.string(3)) ?? .yields)
        }
    }

    public func anchor(nodeID: Int64, assetID: Int64) throws {
        try db.run("INSERT OR IGNORE INTO exploration_anchors(node_id, asset_id) VALUES(?,?)", [.int(nodeID), .int(assetID)])
    }

    public func assets(forNode nodeID: Int64) throws -> [Asset] {
        try db.query("""
        SELECT \(RowMap.assetColumns) FROM assets a
        JOIN exploration_anchors an ON an.asset_id = a.id WHERE an.node_id=?
        """, [.int(nodeID)]) { RowMap.asset($0) }
    }

    public func nodeIDs(forAsset assetID: Int64) throws -> [Int64] {
        try db.query("SELECT node_id FROM exploration_anchors WHERE asset_id=?", [.int(assetID)]) { $0.int(0) }
    }

    public func kindCounts(explorationID: Int64) throws -> [NodeKind: Int] {
        var out: [NodeKind: Int] = [:]
        let rows = try db.query("SELECT kind, COUNT(*) FROM exploration_nodes WHERE exploration_id=? GROUP BY kind", [.int(explorationID)]) { row in
            (row.string(0), Int(row.int(1)))
        }
        for (key, value) in rows { if let kind = NodeKind(rawValue: key) { out[kind] = value } }
        return out
    }

    public func coverage() throws -> [CoverageEntry] {
        try db.query("""
        SELECT asset_id, COUNT(node_id), MAX(a.last_seen)
          FROM exploration_anchors an JOIN assets a ON a.id = an.asset_id
         GROUP BY asset_id ORDER BY 2 DESC
        """) { row in
            CoverageEntry(assetID: row.int(0), intentCount: Int(row.int(1)), lastTested: row.optDate(2))
        }
    }

    /// Asset graph rollup: how much of each type has at least one anchor.
    public func coverageByType() throws -> [(AssetType, Int, Int)] {
        let rows = try db.query("""
        SELECT a.type,
               COUNT(DISTINCT a.id),
               COUNT(DISTINCT CASE WHEN an.asset_id IS NOT NULL THEN a.id END)
          FROM assets a LEFT JOIN exploration_anchors an ON an.asset_id = a.id
         GROUP BY a.type
        """) { row in
            (row.string(0), Int(row.int(1)), Int(row.int(2)))
        }
        return rows.compactMap { key, total, covered in
            guard let type = AssetType(rawValue: key) else { return nil }
            return (type, total, covered)
        }
    }

    // MARK: Assets

    @discardableResult
    public func upsertAsset(_ asset: Asset) throws -> Int64 {
        let ts = now()
        if let existing = try db.queryOne("SELECT id FROM assets WHERE dedup_key=?", [.text(asset.dedupKey)], { $0.int(0) }) {
            try db.run("""
            UPDATE assets SET last_seen=?, status_code=COALESCE(?, status_code), page_title=COALESCE(?, page_title),
                   technologies=?, extra=? WHERE id=?
            """, [
                .int(ts), .opt(asset.statusCode.map(Int64.init)), .opt(asset.pageTitle),
                .text(JSONBox.string(asset.technologies)), .text(JSONBox.string(asset.extra)), .int(existing),
            ])
            return existing
        }
        return try db.run("""
        INSERT INTO assets(type, domain, root_domain, ip, port, url, method, service_name, service_type,
                           status_code, page_title, technologies, company_id, task_ids, extra, dedup_key, created_at, last_seen)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, [
            .text(asset.type.rawValue), .opt(asset.domain), .opt(asset.rootDomain), .opt(asset.ip),
            .opt(asset.port.map(Int64.init)), .opt(asset.url), .opt(asset.method),
            .opt(asset.serviceName), .opt(asset.serviceType), .opt(asset.statusCode.map(Int64.init)),
            .opt(asset.pageTitle), .text(JSONBox.string(asset.technologies)), .opt(asset.companyID),
            .text(JSONBox.string(asset.taskIDs)), .text(JSONBox.string(asset.extra)),
            .text(asset.dedupKey), .int(ts), .int(ts),
        ])
    }

    public func assets(type: AssetType? = nil, search: String = "", limit: Int = 500) throws -> [Asset] {
        var binds: [SQLValue] = []
        var sql = "SELECT \(RowMap.assetColumns) FROM assets WHERE 1=1"
        if let type { sql += " AND type=?"; binds.append(.text(type.rawValue)) }
        if !search.isEmpty {
            sql += " AND (COALESCE(domain,'') LIKE ? OR COALESCE(url,'') LIKE ? OR COALESCE(ip,'') LIKE ? OR COALESCE(page_title,'') LIKE ?)"
            let like = "%\(search)%"
            binds += [.text(like), .text(like), .text(like), .text(like)]
        }
        sql += " ORDER BY last_seen DESC LIMIT ?"
        binds.append(.int(Int64(limit)))
        return try db.query(sql, binds) { RowMap.asset($0) }
    }

    /// Assets actually anchored by this exploration — prevents cross-task leakage in reports.
    public func assets(explorationID: Int64, limit: Int = 300) throws -> [Asset] {
        try db.query("""
        SELECT \(RowMap.assetColumns) FROM assets
         WHERE id IN (
            SELECT an.asset_id FROM exploration_anchors an
            JOIN exploration_nodes n ON n.id = an.node_id
            WHERE n.exploration_id = ?
         )
         ORDER BY last_seen DESC LIMIT ?
        """, [.int(explorationID), .int(Int64(limit))]) { RowMap.asset($0) }
    }

    /// Assets never covered by any intent anchor — drives planner coverage work.
    public func untestedAssets(limit: Int = 20) throws -> [Asset] {
        try db.query("""
        SELECT \(RowMap.assetColumns) FROM assets a
         WHERE NOT EXISTS (SELECT 1 FROM exploration_anchors an WHERE an.asset_id = a.id)
         ORDER BY a.last_seen DESC LIMIT ?
        """, [.int(Int64(limit))]) { RowMap.asset($0) }
    }

    public func asset(_ id: Int64) throws -> Asset? {
        try db.queryOne("SELECT \(RowMap.assetColumns) FROM assets WHERE id=?", [.int(id)]) { RowMap.asset($0) }
    }
}
