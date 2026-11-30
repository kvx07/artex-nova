import Foundation

public enum StoreError: Error, LocalizedError {
    case reportConflict

    public var errorDescription: String? {
        switch self {
        case .reportConflict: return "证据已变化，报告基于旧版本，请重新生成"
        }
    }
}

public final class TaskStore: @unchecked Sendable {
    let db: Database
    private let graph: GraphStore
    init(db: Database) {
        self.db = db
        self.graph = GraphStore(db: db)
    }

    private func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    @discardableResult
    public func create(
        name: String, goal: String, detail: String = "", profileID: Int64? = nil,
        companyID: Int64? = nil, tokenBudget: Int = 400_000, turnBudget: Int = 120
    ) throws -> SecurityTask {
        let exploration = try graph.createExploration(goal: goal, description: detail)
        let ts = now()
        let id = try db.run("""
        INSERT INTO tasks(name, description, goal, status, paused, queued, exploration_id, llm_profile_id,
                          company_id, token_budget, turn_budget, tokens_used, turns_used, created_at)
        VALUES(?,?,?, 'created', 0, 0, ?, ?, ?, ?, ?, 0, 0, ?)
        """, [
            .text(name), .text(detail), .text(goal), .int(exploration.id), .opt(profileID),
            .opt(companyID), .int(Int64(tokenBudget)), .int(Int64(turnBudget)), .int(ts),
        ])
        return SecurityTask(
            id: id, name: name, goal: goal, detail: detail, status: .created,
            explorationID: exploration.id, llmProfileID: profileID, companyID: companyID,
            tokenBudget: tokenBudget, turnBudget: turnBudget,
            createdAt: Date(timeIntervalSince1970: Double(ts) / 1000)
        )
    }

    public func all(limit: Int = 200) throws -> [SecurityTask] {
        try db.query("SELECT \(RowMap.taskColumns) FROM tasks ORDER BY created_at DESC LIMIT ?", [.int(Int64(limit))]) { RowMap.task($0) }
    }

    public func get(_ id: Int64) throws -> SecurityTask? {
        try db.queryOne("SELECT \(RowMap.taskColumns) FROM tasks WHERE id=?", [.int(id)]) { RowMap.task($0) }
    }

    public func active() throws -> [SecurityTask] {
        try db.query("SELECT \(RowMap.taskColumns) FROM tasks WHERE status IN ('running','paused') ORDER BY created_at DESC") { RowMap.task($0) }
    }

    public func setStatus(_ id: Int64, _ status: TaskStatus) throws {
        var sets = ["status = ?"]
        var binds: [SQLValue] = [.text(status.rawValue)]
        switch status {
        case .running:
            sets.append("started_at = COALESCE(started_at, ?)"); binds.append(.int(now()))
        case .done, .failed, .timeout:
            sets.append("finished_at = ?"); binds.append(.int(now()))
        default:
            break
        }
        binds.append(.int(id))
        try db.run("UPDATE tasks SET \(sets.joined(separator: ", ")) WHERE id = ?", binds)
    }

    public func setPaused(_ id: Int64, paused: Bool) throws {
        try db.run("UPDATE tasks SET paused = ?, status = ? WHERE id = ?", [
            .int(paused ? 1 : 0), .text(paused ? TaskStatus.paused.rawValue : TaskStatus.running.rawValue), .int(id),
        ])
    }

    public func setQueued(_ id: Int64, _ queued: Bool) throws {
        try db.run("UPDATE tasks SET queued=? WHERE id=?", [.int(queued ? 1 : 0), .int(id)])
    }

    /// A nil argument leaves that budget unchanged. 0 clears the limit.
    public func setBudget(_ id: Int64, tokenBudget: Int?, turnBudget: Int?) throws {
        if let tokenBudget {
            try db.run("UPDATE tasks SET token_budget=? WHERE id=?", [.int(Int64(max(0, tokenBudget))), .int(id)])
        }
        if let turnBudget {
            try db.run("UPDATE tasks SET turn_budget=? WHERE id=?", [.int(Int64(max(0, turnBudget))), .int(id)])
        }
    }

    public func addUsage(_ id: Int64, tokens: Int, turns: Int = 0) throws {
        try db.run("UPDATE tasks SET tokens_used = tokens_used + ?, turns_used = turns_used + ? WHERE id = ?", [
            .int(Int64(tokens)), .int(Int64(turns)), .int(id),
        ])
    }

    public func bindProfile(_ id: Int64, profileID: Int64?) throws {
        try db.run("UPDATE tasks SET llm_profile_id=? WHERE id=?", [.opt(profileID), .int(id)])
    }

    public func delete(_ id: Int64) throws {
        guard let task = try get(id) else { return }
        // Findings/exchanges have no cascading FK; clear children first so nothing
        // becomes an orphan that still shows up in reports.
        try db.transaction {
            try db.run("DELETE FROM exchanges WHERE task_id=?", [.int(id)])
            try db.run("DELETE FROM findings WHERE task_id=?", [.int(id)])
            try db.run("DELETE FROM tasks WHERE id=?", [.int(id)])
            try db.run("DELETE FROM explorations WHERE id=?", [.int(task.explorationID)])
        }
    }

    public func stats() throws -> [TaskStatus: Int] {
        var out: [TaskStatus: Int] = [:]
        let rows = try db.query("SELECT status, COUNT(*) FROM tasks GROUP BY status") { row in
            (row.string(0), Int(row.int(1)))
        }
        for (key, value) in rows { if let status = TaskStatus(rawValue: key) { out[status] = value } }
        return out
    }
}

public final class FindingStore: @unchecked Sendable {
    let db: Database
    init(db: Database) { self.db = db }

    @discardableResult
    public func insert(_ finding: Finding) throws -> Int64 {
        let id = try db.run("""
        INSERT INTO findings(task_id, node_id, vuln_class, name, severity, summary, evidence, report,
                             worker, asset_ids, status, poe_level, verification_status, verification_note,
                             evidence_version, report_evidence_version, created_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, [
            .opt(finding.taskID), .opt(finding.nodeID), .text(finding.vulnClass), .text(finding.name),
            .text(finding.severity.rawValue), .text(finding.summary), .text(finding.evidence),
            .text(finding.report), .text(finding.worker), .text(JSONBox.string(finding.assetIDs)),
            .text(finding.status.rawValue), .int(Int64(finding.poeLevel)),
            .text(finding.verification.rawValue), .text(finding.verificationNote),
            .int(Int64(finding.evidenceVersion)), .int(Int64(finding.reportEvidenceVersion)),
            .int(Int64(finding.createdAt.timeIntervalSince1970 * 1000)),
        ])
        return id
    }

    public func all(
        taskID: Int64? = nil, severity: Severity? = nil, status: FindingStatus? = nil,
        search: String = "", limit: Int = 500
    ) throws -> [Finding] {
        var binds: [SQLValue] = []
        var sql = "SELECT \(RowMap.findingColumns) FROM findings WHERE 1=1"
        if let taskID { sql += " AND task_id=?"; binds.append(.int(taskID)) }
        if let severity { sql += " AND severity=?"; binds.append(.text(severity.rawValue)) }
        if let status { sql += " AND status=?"; binds.append(.text(status.rawValue)) }
        if !search.isEmpty {
            sql += " AND (name LIKE ? OR summary LIKE ? OR vuln_class LIKE ?)"
            let like = "%\(search)%"
            binds += [.text(like), .text(like), .text(like)]
        }
        sql += " ORDER BY created_at DESC LIMIT ?"
        binds.append(.int(Int64(limit)))
        return try db.query(sql, binds) { RowMap.finding($0) }
    }

    public func get(_ id: Int64) throws -> Finding? {
        try db.queryOne("SELECT \(RowMap.findingColumns) FROM findings WHERE id=?", [.int(id)]) { RowMap.finding($0) }
    }

    public func setStatus(_ id: Int64, _ status: FindingStatus) throws {
        try db.run("UPDATE findings SET status=? WHERE id=?", [.text(status.rawValue), .int(id)])
    }

    public func setVerification(_ id: Int64, _ verification: VerificationStatus, poe: Int, note: String) throws {
        try db.run("UPDATE findings SET verification_status=?, poe_level=?, verification_note=? WHERE id=?", [
            .text(verification.rawValue), .int(Int64(poe)), .text(note), .int(id),
        ])
    }

    /// `basedOn` locks the write to the evidence version the caller read;
    /// a mismatch means the evidence changed underneath and the report is stale.
    public func setReport(_ id: Int64, _ report: String, basedOn: Int? = nil) throws {
        if let basedOn {
            let rows = try db.query("""
            UPDATE findings SET report=?, report_evidence_version=?
             WHERE id=? AND evidence_version=?
            RETURNING id
            """, [.text(report), .int(Int64(basedOn)), .int(id), .int(Int64(basedOn))]) { $0.int(0) }
            guard !rows.isEmpty else { throw StoreError.reportConflict }
        } else {
            try db.run("UPDATE findings SET report=?, report_evidence_version=evidence_version WHERE id=?", [
                .text(report), .int(id),
            ])
        }
    }

    public func delete(_ id: Int64) throws {
        try db.run("DELETE FROM findings WHERE id=?", [.int(id)])
    }

    /// Stable, non-cryptographic digest (FNV-1a 64) used to detect evidence drift.
    static func digest(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    public func bind(
        findingID: Int64, exchangeID: Int64, quote: String = "",
        role: BindingRole = .proof, position: Int = 0, note: String = ""
    ) throws {
        var requestDigest = ""
        var responseDigest = ""
        if let exchange = try db.queryOne("SELECT \(RowMap.exchangeColumns) FROM exchanges WHERE id=?", [.int(exchangeID)], { RowMap.exchange($0) }) {
            requestDigest = Self.digest(exchange.requestBody)
            responseDigest = Self.digest(exchange.responseBody)
        }
        // A later bind may fill in a quote the first one left empty; never overwrite a real quote.
        try db.transaction {
        let existed = (try db.scalarInt(
            "SELECT COUNT(*) FROM finding_bindings WHERE finding_id=? AND exchange_id=?",
            [.int(findingID), .int(exchangeID)]
        )) > 0
        try db.run("""
        INSERT INTO finding_bindings(finding_id, exchange_id, quote, role, position, note, req_sha256, resp_sha256, captured_at)
        VALUES(?,?,?,?,?,?,?,?,?)
        ON CONFLICT(finding_id, exchange_id)
        DO UPDATE SET
            quote = CASE WHEN finding_bindings.quote = '' THEN excluded.quote ELSE finding_bindings.quote END,
            role = excluded.role, position = excluded.position, note = excluded.note,
            req_sha256 = excluded.req_sha256, resp_sha256 = excluded.resp_sha256,
            captured_at = excluded.captured_at
        """, [
            .int(findingID), .int(exchangeID), .text(quote), .text(role.rawValue),
            .int(Int64(position)), .text(note), .text(requestDigest), .text(responseDigest),
            .int(Int64(Date().timeIntervalSince1970 * 1000)),
        ])
        if !existed {
            try db.run("UPDATE findings SET evidence_version = evidence_version + 1 WHERE id=?", [.int(findingID)])
        }
        }
    }

    public func bindings(findingID: Int64) throws -> [FindingBinding] {
        try db.query("""
        SELECT \(RowMap.bindingColumns) FROM finding_bindings
         WHERE finding_id=? ORDER BY position, id
        """, [.int(findingID)]) { RowMap.binding($0) }
    }

    // MARK: Retests (ARTEX: finding_retests, verdict kept separate from disposition)

    @discardableResult
    public func createRetest(findingID: Int64) throws -> Int64 {
        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        return try db.run("""
        INSERT INTO finding_retests(finding_id, status, verdict, summary, evidence, exchange_ids, notes, created_at)
        VALUES(?, 'pending', '', '', '', '[]', '', ?)
        """, [.int(findingID), .int(ts)])
    }

    public func markRetest(_ id: Int64, status: RetestStatus) throws {
        try db.run("UPDATE finding_retests SET status=? WHERE id=?", [.text(status.rawValue), .int(id)])
    }

    public func completeRetest(_ id: Int64, verdict: RetestVerdict, summary: String, evidence: String, exchangeIDs: [Int64], notes: String = "") throws {
        try db.run("""
        UPDATE finding_retests SET status='completed', verdict=?, summary=?, evidence=?, exchange_ids=?, notes=?, finished_at=?
         WHERE id=?
        """, [
            .text(verdict.rawValue), .text(summary), .text(evidence),
            .text(JSONBox.string(exchangeIDs)), .text(notes),
            .int(Int64(Date().timeIntervalSince1970 * 1000)), .int(id),
        ])
    }

    public func failRetest(_ id: Int64, error: String) throws {
        try db.run("UPDATE finding_retests SET status='failed', notes=?, finished_at=? WHERE id=?", [
            .text(error), .int(Int64(Date().timeIntervalSince1970 * 1000)), .int(id),
        ])
    }

    public func retests(findingID: Int64) throws -> [Retest] {
        try db.query("SELECT \(RowMap.retestColumns) FROM finding_retests WHERE finding_id=? ORDER BY id DESC", [.int(findingID)]) { RowMap.retest($0) }
    }

    public func latestRetest(findingID: Int64) throws -> Retest? {
        try db.queryOne("SELECT \(RowMap.retestColumns) FROM finding_retests WHERE finding_id=? ORDER BY id DESC LIMIT 1", [.int(findingID)]) { RowMap.retest($0) }
    }

    /// One query for every finding's newest retest (list views need the verdict badge).
    public func latestRetests() throws -> [Int64: Retest] {
        let rows = try db.query("""
        SELECT r.id, r.finding_id, r.status, r.verdict, r.summary, r.evidence, r.exchange_ids, r.notes, r.created_at, r.finished_at
          FROM finding_retests r
          JOIN (SELECT finding_id, MAX(id) AS mid FROM finding_retests GROUP BY finding_id) m ON m.mid = r.id
        """) { RowMap.retest($0) }
        var out: [Int64: Retest] = [:]
        for retest in rows { out[retest.findingID] = retest }
        return out
    }

    public func severityCounts() throws -> [Severity: Int] {
        var out: [Severity: Int] = [:]
        let rows = try db.query("SELECT severity, COUNT(*) FROM findings GROUP BY severity") { row in
            (row.string(0), Int(row.int(1)))
        }
        for (key, value) in rows { if let severity = Severity(rawValue: key) { out[severity] = value } }
        return out
    }

    /// POE: a finding is "verified" only when it is bound to at least one captured
    /// exchange and carries a verbatim quote in that exchange's request/response.
    public func verify(_ id: Int64) throws -> (VerificationStatus, Int, String) {
        guard let finding = try get(id) else { return (.notAssessed, 0, "发现不存在") }
        let bindings = try bindings(findingID: id)
        guard !bindings.isEmpty else {
            return (.unverified, 0, "未绑定任何 request/response 证据")
        }
        var quoted = 0
        var drifted = 0
        for binding in bindings {
            guard let exchange = try db.queryOne("SELECT \(RowMap.exchangeColumns) FROM exchanges WHERE id=?", [.int(binding.exchangeID)], { RowMap.exchange($0) }) else { continue }
            let headerText = exchange.requestHeaders.merging(exchange.responseHeaders) { request, _ in request }
                .map { "\($0.key): \($0.value)" }
                .joined(separator: "\n")
            // Evidence must be the same bytes it was bound with.
            if !binding.responseDigest.isEmpty, binding.responseDigest != Self.digest(exchange.responseBody) {
                drifted += 1
                continue
            }
            // Lossless decode: a truncation landing mid-codepoint must not wipe the haystack.
            // Gzip / deflate bodies are inflated here only; the stored bytes and digest stay raw.
            let bodyText = BodyCodec.text(body: exchange.responseBody, headers: exchange.responseHeaders)
                + "\n" + BodyCodec.text(body: exchange.requestBody, headers: exchange.requestHeaders)
            let haystack = headerText + "\n" + bodyText
            if binding.role != .context, binding.quote.count >= 8,
               haystack.range(of: binding.quote, options: .caseInsensitive) != nil { quoted += 1 }
        }
        let poe: Int
        let status: VerificationStatus
        var note: String
        if quoted > 0 {
            poe = min(3, 1 + quoted)
            status = .verified
            note = "已绑定 \(bindings.count) 条流量证据，\(quoted) 条含逐字引用（引用需 ≥8 字符）"
            if drifted > 0 { note += "；\(drifted) 条证据内容已变化，未计入" }
        } else {
            poe = 1
            status = .unverified
            note = "已绑定流量，但没有逐字命中的引用（空引用不算证据）"
        }
        try setVerification(id, status, poe: poe, note: note)
        _ = finding
        return (status, poe, note)
    }
}

public final class TrafficStore: @unchecked Sendable {
    let db: Database
    init(db: Database) { self.db = db }

    @discardableResult
    public func record(_ exchange: Exchange) throws -> Int64 {
        let id = try db.run("""
        INSERT INTO exchanges(task_id, session_id, method, url, host, path, status_code, req_headers, req_body,
                              resp_headers, resp_body, mime, duration_ms, source, created_at)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, [
            .opt(exchange.taskID), .text(exchange.sessionID), .text(exchange.method), .text(exchange.url),
            .text(exchange.host), .text(exchange.path), .int(Int64(exchange.statusCode)),
            .text(JSONBox.string(exchange.requestHeaders)), .blob(exchange.requestBody),
            .text(JSONBox.string(exchange.responseHeaders)), .blob(exchange.responseBody),
            .text(exchange.mime), .int(Int64(exchange.durationMS)), .text(exchange.source),
            .int(Int64(exchange.createdAt.timeIntervalSince1970 * 1000)),
        ])
        // Index up to 64 KB of the real body (not the 4 KB UI preview): evidence
        // searches must find needles deep inside a long HTML/JSON response.
        var text = BodyCodec.text(body: exchange.responseBody, headers: exchange.responseHeaders)
            + "\n" + BodyCodec.text(body: exchange.requestBody, headers: exchange.requestHeaders)
        text = Self.collapseLongRuns(text)
        if text.count > 65_536 { text = String(text.prefix(65_536)) }
        if !text.isEmpty {
            try? db.run("INSERT INTO exchange_fts(rowid, body) VALUES(?,?)", [.int(id), .text(text)])
        }
        return id
    }

    public func all(taskID: Int64? = nil, host: String? = nil, method: String? = nil, limit: Int = 400) throws -> [Exchange] {
        var binds: [SQLValue] = []
        var sql = "SELECT \(RowMap.exchangeColumns) FROM exchanges WHERE 1=1"
        if let taskID { sql += " AND task_id=?"; binds.append(.int(taskID)) }
        if let host, !host.isEmpty { sql += " AND host=?"; binds.append(.text(host)) }
        if let method, !method.isEmpty { sql += " AND method=?"; binds.append(.text(method)) }
        sql += " ORDER BY id DESC LIMIT ?"
        binds.append(.int(Int64(limit)))
        return try db.query(sql, binds) { RowMap.exchange($0) }
    }

    public func get(_ id: Int64) throws -> Exchange? {
        try db.queryOne("SELECT \(RowMap.exchangeColumns) FROM exchanges WHERE id=?", [.int(id)]) { RowMap.exchange($0) }
    }

    /// FTS5 tokenizers create one gigantic token from unbroken runs (base64 blobs,
    /// minified JS). Break runs longer than 512 characters so the rest stays searchable.
    static func collapseLongRuns(_ text: String, maxRun: Int = 512) -> String {
        var out = String()
        out.reserveCapacity(min(text.count, 70_000))
        var run = 0
        for character in text {
            if character.isWhitespace {
                run = 0
                out.append(character)
                continue
            }
            run += 1
            if run > maxRun {
                out.append(" ")
                run = 1
            }
            out.append(character)
        }
        return out
    }

    public func search(_ query: String, limit: Int = 100) throws -> [Exchange] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let escaped = trimmed.replacingOccurrences(of: "\"", with: "\"\"")
        return try db.query("""
        SELECT \(RowMap.exchangeColumns) FROM exchanges
         WHERE id IN (SELECT rowid FROM exchange_fts WHERE body MATCH ?) OR url LIKE ?
         ORDER BY id DESC LIMIT ?
        """, [.text("\"\(escaped)\""), .text("%\(trimmed)%"), .int(Int64(limit))]) { RowMap.exchange($0) }
    }

    public func hosts() throws -> [(String, Int)] {
        try db.query("SELECT host, COUNT(*) FROM exchanges GROUP BY host ORDER BY 2 DESC LIMIT 100") { row in
            (row.string(0), Int(row.int(1)))
        }
    }

    public func count() throws -> Int {
        try db.scalarInt("SELECT COUNT(*) FROM exchanges")
    }

    /// Deletes old exchanges that no finding depends on. Bound as evidence is kept.
    @discardableResult
    public func prune(olderThanDays days: Int = 30) throws -> Int {
        let cutoff = Int64(Date().addingTimeInterval(-Double(max(days, 1)) * 86_400).timeIntervalSince1970 * 1000)
        let rows = try db.query("""
        DELETE FROM exchanges
         WHERE created_at < ?
           AND id NOT IN (SELECT exchange_id FROM finding_bindings)
        RETURNING id
        """, [.int(cutoff)]) { $0.int(0) }
        return rows.count
    }

    public func totalBytes() throws -> Int {
        try db.scalarInt("SELECT COALESCE(SUM(LENGTH(resp_body)),0) FROM exchanges")
    }
}

public final class ConfigStore: @unchecked Sendable {
    let db: Database
    init(db: Database) { self.db = db }

    private func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    // MARK: LLM profiles

    public func llmProfiles() throws -> [LLMProfile] {
        try db.query("""
        SELECT \(RowMap.llmProfileColumns) FROM llm_profiles
         ORDER BY is_default DESC, priority DESC, id ASC
        """) { RowMap.llmProfile($0) }
    }

    public func defaultProfile() throws -> LLMProfile? {
        try db.queryOne("SELECT \(RowMap.llmProfileColumns) FROM llm_profiles WHERE is_default=1 LIMIT 1") { RowMap.llmProfile($0) }
    }

    @discardableResult
    public func saveProfile(_ profile: LLMProfile) throws -> Int64 {
        if profile.id == 0 {
            return try db.run("""
            INSERT INTO llm_profiles(name, format, base_url, model, api_key, priority, is_default, streaming,
                                     max_tokens, temperature, context_window_k, reasoning_effort, created_at)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [
                .text(profile.name), .text(profile.format.rawValue), .text(profile.baseURL),
                .text(profile.model), .text(profile.apiKey), .int(Int64(profile.priority)),
                .int(profile.isDefault ? 1 : 0), .int(profile.streaming ? 1 : 0),
                .int(Int64(profile.maxTokens)), .double(profile.temperature),
                .int(Int64(profile.contextWindowK)), .text(profile.reasoningEffort), .int(now()),
            ])
        }
        try db.run("""
        UPDATE llm_profiles SET name=?, format=?, base_url=?, model=?, api_key=?, priority=?,
               is_default=?, streaming=?, max_tokens=?, temperature=?, context_window_k=?, reasoning_effort=?
         WHERE id=?
        """, [
            .text(profile.name), .text(profile.format.rawValue), .text(profile.baseURL),
            .text(profile.model), .text(profile.apiKey), .int(Int64(profile.priority)),
            .int(profile.isDefault ? 1 : 0), .int(profile.streaming ? 1 : 0),
            .int(Int64(profile.maxTokens)), .double(profile.temperature),
            .int(Int64(profile.contextWindowK)), .text(profile.reasoningEffort), .int(profile.id),
        ])
        if profile.isDefault {
            try db.run("UPDATE llm_profiles SET is_default = CASE WHEN id=? THEN 1 ELSE 0 END", [.int(profile.id)])
        }
        return profile.id
    }

    public func deleteProfile(_ id: Int64) throws {
        try db.run("DELETE FROM llm_profiles WHERE id=?", [.int(id)])
    }

    public func setDefaultProfile(_ id: Int64) throws {
        try db.run("UPDATE llm_profiles SET is_default = CASE WHEN id=? THEN 1 ELSE 0 END", [.int(id)])
    }

    // MARK: Health (circuit breaker state)

    public func health(_ profileID: Int64) throws -> LLMHealth {
        try db.queryOne("SELECT profile_id, fails, trips, open_until, last_error FROM llm_health WHERE profile_id=?", [.int(profileID)]) { row in
            LLMHealth(profileID: row.int(0), fails: Int(row.int(1)), trips: Int(row.int(2)),
                      openUntil: row.optDate(3), lastError: row.string(4))
        } ?? LLMHealth(profileID: profileID)
    }

    public func allHealth() throws -> [Int64: LLMHealth] {
        var out: [Int64: LLMHealth] = [:]
        let rows = try db.query("SELECT profile_id, fails, trips, open_until, last_error FROM llm_health") { row in
            LLMHealth(profileID: row.int(0), fails: Int(row.int(1)), trips: Int(row.int(2)),
                      openUntil: row.optDate(3), lastError: row.string(4))
        }
        for health in rows { out[health.profileID] = health }
        return out
    }

    public func recordSuccess(_ profileID: Int64) throws {
        try db.run("""
        INSERT INTO llm_health(profile_id, fails, trips, open_until, last_error, updated_at) VALUES(?,0,0,NULL,'',?)
        ON CONFLICT(profile_id) DO UPDATE SET fails=0, open_until=NULL, last_error='', updated_at=excluded.updated_at
        """, [.int(profileID), .int(now())])
    }

    public func recordFailure(_ profileID: Int64, error: String, cooldown: TimeInterval = 60) throws {
        let health = try health(profileID)
        let fails = health.fails + 1
        let trips = health.trips + (fails >= 3 ? 1 : 0)
        let openUntil = fails >= 3 ? Int64((Date().timeIntervalSince1970 + cooldown) * 1000) : nil
        try db.run("""
        INSERT INTO llm_health(profile_id, fails, trips, open_until, last_error, updated_at) VALUES(?,?,?,?,?,?)
        ON CONFLICT(profile_id) DO UPDATE SET fails=excluded.fails, trips=excluded.trips,
            open_until=excluded.open_until, last_error=excluded.last_error, updated_at=excluded.updated_at
        """, [.int(profileID), .int(Int64(fails)), .int(Int64(trips)), .opt(openUntil), .text(error), .int(now())])
    }

    public func recordUsage(profileID: Int64?, taskID: Int64?, role: String, prompt: Int, completion: Int) throws {
        try db.run("INSERT INTO llm_usage(profile_id, task_id, role, prompt_tokens, completion_tokens, created_at) VALUES(?,?,?,?,?,?)", [
            .opt(profileID), .opt(taskID), .text(role), .int(Int64(prompt)), .int(Int64(completion)), .int(now()),
        ])
    }

    // MARK: Agents

    public func agents() throws -> [AgentProfile] {
        try db.query("SELECT id, key, name, role, system_prompt, model, max_turns, enabled, tools FROM agents ORDER BY id") { RowMap.agent($0) }
    }

    public func agent(key: String) throws -> AgentProfile? {
        try db.queryOne("SELECT id, key, name, role, system_prompt, model, max_turns, enabled, tools FROM agents WHERE key=?", [.text(key)]) { RowMap.agent($0) }
    }

    public func saveAgent(_ agent: AgentProfile) throws {
        try db.run("""
        INSERT INTO agents(key, name, role, system_prompt, model, max_turns, enabled, tools) VALUES(?,?,?,?,?,?,?,?)
        ON CONFLICT(key) DO UPDATE SET name=excluded.name, role=excluded.role, system_prompt=excluded.system_prompt,
            model=excluded.model, max_turns=excluded.max_turns, enabled=excluded.enabled, tools=excluded.tools
        """, [
            .text(agent.key), .text(agent.name), .text(agent.role.rawValue), .text(agent.systemPrompt),
            .text(agent.model), .int(Int64(agent.maxTurns)), .int(agent.enabled ? 1 : 0),
            .text(JSONBox.string(agent.tools)),
        ])
    }

    // MARK: Intercept

    public func rules() throws -> [InterceptRule] {
        try db.query("SELECT id, scope, pattern, decision, created_at FROM intercept_rules ORDER BY id") { row in
            InterceptRule(id: row.int(0), scope: row.string(1), pattern: row.string(2),
                          decision: InterceptDecision(rawValue: row.string(3)) ?? .ask, createdAt: row.date(4))
        }
    }

    public func addRule(scope: String, pattern: String, decision: InterceptDecision) throws {
        try db.run("INSERT INTO intercept_rules(scope, pattern, decision, created_at) VALUES(?,?,?,?)", [
            .text(scope), .text(pattern), .text(decision.rawValue), .int(now()),
        ])
    }

    public func deleteRule(_ id: Int64) throws {
        try db.run("DELETE FROM intercept_rules WHERE id=?", [.int(id)])
    }

    public func pendingApprovals(state: String = "pending") throws -> [PendingApproval] {
        try db.query("""
        SELECT id, task_id, session_id, agent, tool, command, risk, state, created_at
          FROM intercept_pending WHERE state=? ORDER BY id DESC LIMIT 200
        """, [.text(state)]) { row in
            PendingApproval(id: row.int(0), taskID: row.optInt(1).map(Int64.init),
                            sessionID: row.string(2), agent: row.string(3), tool: row.string(4),
                            command: row.string(5), risk: row.string(6), state: row.string(7),
                            createdAt: row.date(8))
        }
    }

    @discardableResult
    public func createApproval(_ approval: PendingApproval) throws -> Int64 {
        try db.run("""
        INSERT INTO intercept_pending(task_id, session_id, agent, tool, command, risk, state, created_at)
        VALUES(?,?,?,?,?,?, 'pending', ?)
        """, [
            .opt(approval.taskID), .text(approval.sessionID), .text(approval.agent),
            .text(approval.tool), .text(approval.command), .text(approval.risk), .int(now()),
        ])
    }

    public func decideApproval(_ id: Int64, state: String) throws {
        try db.run("UPDATE intercept_pending SET state=?, decided_at=? WHERE id=?", [.text(state), .int(now()), .int(id)])
    }

    // MARK: Settings

    public func setting(_ key: String, default fallback: String = "") throws -> String {
        try db.queryOne("SELECT value FROM settings WHERE key=?", [.text(key)]) { $0.string(0) } ?? fallback
    }

    public func setSetting(_ key: String, _ value: String) throws {
        try db.run("INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [
            .text(key), .text(value),
        ])
    }

    public func allSettings() throws -> [String: String] {
        var out: [String: String] = [:]
        let rows = try db.query("SELECT key, value FROM settings") { ($0.string(0), $0.string(1)) }
        for (k, v) in rows { out[k] = v }
        return out
    }
}

public final class ActivityStore: @unchecked Sendable {
    let db: Database
    init(db: Database) { self.db = db }

    private func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    @discardableResult
    public func log(taskID: Int64? = nil, kind: ActivityKind, level: String = "info", title: String, detail: String = "") throws -> Int64 {
        try db.run("INSERT INTO activity(task_id, kind, level, title, detail, created_at) VALUES(?,?,?,?,?,?)", [
            .opt(taskID), .text(kind.rawValue), .text(level), .text(title), .text(detail), .int(now()),
        ])
    }

    public func recent(limit: Int = 200, taskID: Int64? = nil) throws -> [ActivityEvent] {
        if let taskID {
            return try db.query("""
            SELECT id, task_id, kind, level, title, detail, created_at FROM activity
             WHERE task_id=? ORDER BY id DESC LIMIT ?
            """, [.int(taskID), .int(Int64(limit))]) { RowMap.activity($0) }
        }
        return try db.query("""
        SELECT id, task_id, kind, level, title, detail, created_at FROM activity
         ORDER BY id DESC LIMIT ?
        """, [.int(Int64(limit))]) { RowMap.activity($0) }
    }

    public func appendChat(sessionID: String, role: String, content: String) throws {
        try db.run("INSERT INTO chat_messages(session_id, role, content, created_at) VALUES(?,?,?,?)", [
            .text(sessionID), .text(role), .text(content), .int(now()),
        ])
    }

    public func chat(sessionID: String, limit: Int = 200) throws -> [ChatMessage] {
        try db.query("""
        SELECT id, session_id, role, content, created_at FROM chat_messages
         WHERE session_id=? ORDER BY id ASC LIMIT ?
        """, [.text(sessionID), .int(Int64(limit))]) { row in
            ChatMessage(id: row.int(0), sessionID: row.string(1), role: row.string(2),
                        content: row.string(3), createdAt: row.date(4))
        }
    }
}
