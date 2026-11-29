import Foundation

/// SQLite port of ARTEX's PostgreSQL schema (db/schema.sql), reduced to the
/// columns the macOS client actually reads and writes. Same graph semantics,
/// same dedup keys, same node kinds / edge relations / finding verification.
public enum Schema {
    public static let version = 5

    public static let ddl = """
    CREATE TABLE IF NOT EXISTS meta (
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS companies (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        name       TEXT NOT NULL UNIQUE,
        created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS assets (
        id           INTEGER PRIMARY KEY AUTOINCREMENT,
        type         TEXT NOT NULL,
        domain       TEXT,
        root_domain  TEXT,
        ip           TEXT,
        port         INTEGER,
        url          TEXT,
        method       TEXT,
        service_name TEXT,
        service_type TEXT,
        status_code  INTEGER,
        page_title   TEXT,
        technologies TEXT NOT NULL DEFAULT '[]',
        company_id   INTEGER,
        task_ids     TEXT NOT NULL DEFAULT '[]',
        extra        TEXT NOT NULL DEFAULT '{}',
        dedup_key    TEXT NOT NULL,
        created_at   INTEGER NOT NULL,
        last_seen    INTEGER NOT NULL,
        UNIQUE(dedup_key)
    );
    CREATE INDEX IF NOT EXISTS idx_assets_type    ON assets(type, last_seen DESC);
    CREATE INDEX IF NOT EXISTS idx_assets_domain  ON assets(domain);
    CREATE INDEX IF NOT EXISTS idx_assets_root    ON assets(root_domain);
    CREATE INDEX IF NOT EXISTS idx_assets_url     ON assets(url);
    CREATE INDEX IF NOT EXISTS idx_assets_seen    ON assets(last_seen DESC);

    CREATE TABLE IF NOT EXISTS explorations (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        goal        TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        status      TEXT NOT NULL DEFAULT 'open',
        round_no    INTEGER NOT NULL DEFAULT 0,
        created_at  INTEGER NOT NULL,
        updated_at  INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS exploration_nodes (
        id              INTEGER PRIMARY KEY AUTOINCREMENT,
        exploration_id  INTEGER NOT NULL REFERENCES explorations(id) ON DELETE CASCADE,
        kind            TEXT NOT NULL,
        state           TEXT NOT NULL DEFAULT 'open',
        title           TEXT NOT NULL DEFAULT '',
        body            TEXT NOT NULL DEFAULT '',
        payload         TEXT NOT NULL DEFAULT '{}',
        priority        INTEGER NOT NULL DEFAULT 0,
        origin          TEXT,
        owner           TEXT,
        blocked_reason  TEXT,
        claim_token     TEXT,
        heartbeat_at    INTEGER,
        created_at      INTEGER NOT NULL,
        updated_at      INTEGER NOT NULL,
        completed_at    INTEGER
    );
    CREATE INDEX IF NOT EXISTS idx_nodes_exp_kind ON exploration_nodes(exploration_id, kind);
    CREATE INDEX IF NOT EXISTS idx_nodes_frontier
        ON exploration_nodes(exploration_id, priority DESC, id)
        WHERE kind='intent' AND state='open';
    CREATE INDEX IF NOT EXISTS idx_nodes_state ON exploration_nodes(state);

    CREATE TABLE IF NOT EXISTS exploration_edges (
        exploration_id INTEGER NOT NULL REFERENCES explorations(id) ON DELETE CASCADE,
        src_id         INTEGER NOT NULL REFERENCES exploration_nodes(id) ON DELETE CASCADE,
        dst_id         INTEGER NOT NULL REFERENCES exploration_nodes(id) ON DELETE CASCADE,
        rel            TEXT NOT NULL,
        created_at     INTEGER NOT NULL,
        PRIMARY KEY (exploration_id, src_id, rel, dst_id)
    );
    CREATE INDEX IF NOT EXISTS idx_edges_src ON exploration_edges(src_id, rel);
    CREATE INDEX IF NOT EXISTS idx_edges_dst ON exploration_edges(dst_id, rel);

    CREATE TABLE IF NOT EXISTS exploration_anchors (
        node_id  INTEGER NOT NULL REFERENCES exploration_nodes(id) ON DELETE CASCADE,
        asset_id INTEGER NOT NULL REFERENCES assets(id) ON DELETE CASCADE,
        PRIMARY KEY (node_id, asset_id)
    );
    CREATE INDEX IF NOT EXISTS idx_anchor_asset ON exploration_anchors(asset_id);

    CREATE TABLE IF NOT EXISTS tasks (
        id              INTEGER PRIMARY KEY AUTOINCREMENT,
        name            TEXT NOT NULL DEFAULT '',
        description     TEXT NOT NULL DEFAULT '',
        goal            TEXT NOT NULL,
        status          TEXT NOT NULL DEFAULT 'created',
        paused          INTEGER NOT NULL DEFAULT 0,
        queued          INTEGER NOT NULL DEFAULT 0,
        exploration_id  INTEGER NOT NULL,
        llm_profile_id  INTEGER,
        company_id      INTEGER,
        token_budget    INTEGER NOT NULL DEFAULT 0,
        turn_budget     INTEGER NOT NULL DEFAULT 0,
        tokens_used     INTEGER NOT NULL DEFAULT 0,
        turns_used      INTEGER NOT NULL DEFAULT 0,
        created_at      INTEGER NOT NULL,
        started_at      INTEGER,
        finished_at     INTEGER
    );
    CREATE INDEX IF NOT EXISTS idx_tasks_created ON tasks(created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_tasks_status  ON tasks(status);

    CREATE TABLE IF NOT EXISTS findings (
        id                  INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id             INTEGER REFERENCES tasks(id) ON DELETE SET NULL,
        node_id             INTEGER REFERENCES exploration_nodes(id) ON DELETE SET NULL,
        vuln_class          TEXT NOT NULL DEFAULT '',
        name                TEXT NOT NULL DEFAULT '',
        severity            TEXT NOT NULL DEFAULT 'info',
        summary             TEXT NOT NULL DEFAULT '',
        evidence            TEXT NOT NULL DEFAULT '',
        report              TEXT NOT NULL DEFAULT '',
        worker              TEXT NOT NULL DEFAULT '',
        asset_ids           TEXT NOT NULL DEFAULT '[]',
        status              TEXT NOT NULL DEFAULT 'pending',
        poe_level           INTEGER NOT NULL DEFAULT 0,
        verification_status TEXT NOT NULL DEFAULT 'unverified',
        verification_note   TEXT NOT NULL DEFAULT '',
        evidence_version        INTEGER NOT NULL DEFAULT 0,
        report_evidence_version INTEGER NOT NULL DEFAULT 0,
        created_at          INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_findings_task ON findings(task_id, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_findings_time ON findings(created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_findings_sev  ON findings(severity);

    CREATE TABLE IF NOT EXISTS exchanges (
        id               INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id          INTEGER,
        session_id       TEXT NOT NULL DEFAULT '',
        method           TEXT NOT NULL,
        url              TEXT NOT NULL,
        host             TEXT NOT NULL DEFAULT '',
        path             TEXT NOT NULL DEFAULT '/',
        status_code      INTEGER NOT NULL DEFAULT 0,
        req_headers      TEXT NOT NULL DEFAULT '{}',
        req_body         BLOB NOT NULL DEFAULT x'',
        resp_headers     TEXT NOT NULL DEFAULT '{}',
        resp_body        BLOB NOT NULL DEFAULT x'',
        mime             TEXT NOT NULL DEFAULT '',
        duration_ms      INTEGER NOT NULL DEFAULT 0,
        source           TEXT NOT NULL DEFAULT 'http',
        created_at       INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_ex_task ON exchanges(task_id, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_ex_time ON exchanges(created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_ex_host ON exchanges(host);

    CREATE TABLE IF NOT EXISTS finding_retests (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        finding_id  INTEGER NOT NULL REFERENCES findings(id) ON DELETE CASCADE,
        status      TEXT NOT NULL DEFAULT 'pending',
        verdict     TEXT NOT NULL DEFAULT '',
        summary     TEXT NOT NULL DEFAULT '',
        evidence    TEXT NOT NULL DEFAULT '',
        exchange_ids TEXT NOT NULL DEFAULT '[]',
        notes       TEXT NOT NULL DEFAULT '',
        created_at  INTEGER NOT NULL,
        finished_at INTEGER
    );
    CREATE INDEX IF NOT EXISTS idx_retests_finding ON finding_retests(finding_id, id DESC);

    CREATE TABLE IF NOT EXISTS finding_bindings (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        finding_id  INTEGER NOT NULL REFERENCES findings(id) ON DELETE CASCADE,
        exchange_id INTEGER NOT NULL REFERENCES exchanges(id) ON DELETE CASCADE,
        quote       TEXT NOT NULL DEFAULT '',
        role        TEXT NOT NULL DEFAULT 'proof',
        position    INTEGER NOT NULL DEFAULT 0,
        note        TEXT NOT NULL DEFAULT '',
        req_sha256  TEXT NOT NULL DEFAULT '',
        resp_sha256 TEXT NOT NULL DEFAULT '',
        captured_at INTEGER,
        UNIQUE(finding_id, exchange_id)
    );

    CREATE TABLE IF NOT EXISTS llm_profiles (
        id               INTEGER PRIMARY KEY AUTOINCREMENT,
        name             TEXT NOT NULL UNIQUE,
        format           TEXT NOT NULL DEFAULT 'openai',
        base_url         TEXT NOT NULL DEFAULT '',
        model            TEXT NOT NULL DEFAULT '',
        api_key          TEXT NOT NULL DEFAULT '',
        priority         INTEGER NOT NULL DEFAULT 0,
        is_default       INTEGER NOT NULL DEFAULT 0,
        streaming        INTEGER NOT NULL DEFAULT 1,
        max_tokens       INTEGER NOT NULL DEFAULT 0,
        temperature      REAL NOT NULL DEFAULT 0.7,
        context_window_k INTEGER NOT NULL DEFAULT 0,
        reasoning_effort TEXT NOT NULL DEFAULT '',
        created_at       INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS llm_health (
        profile_id INTEGER PRIMARY KEY REFERENCES llm_profiles(id) ON DELETE CASCADE,
        fails      INTEGER NOT NULL DEFAULT 0,
        trips      INTEGER NOT NULL DEFAULT 0,
        open_until INTEGER,
        last_error TEXT NOT NULL DEFAULT '',
        updated_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS llm_usage (
        id                INTEGER PRIMARY KEY AUTOINCREMENT,
        profile_id        INTEGER,
        task_id           INTEGER,
        role              TEXT NOT NULL DEFAULT '',
        prompt_tokens     INTEGER NOT NULL DEFAULT 0,
        completion_tokens INTEGER NOT NULL DEFAULT 0,
        created_at        INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_usage_time ON llm_usage(created_at DESC);

    CREATE TABLE IF NOT EXISTS agents (
        id            INTEGER PRIMARY KEY AUTOINCREMENT,
        key           TEXT NOT NULL UNIQUE,
        name          TEXT NOT NULL,
        role          TEXT NOT NULL,
        system_prompt TEXT NOT NULL DEFAULT '',
        model         TEXT NOT NULL DEFAULT '',
        max_turns     INTEGER NOT NULL DEFAULT 40,
        enabled       INTEGER NOT NULL DEFAULT 1,
        tools         TEXT NOT NULL DEFAULT '[]'
    );

    CREATE TABLE IF NOT EXISTS intercept_rules (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        scope      TEXT NOT NULL DEFAULT 'argv',
        pattern    TEXT NOT NULL,
        decision   TEXT NOT NULL DEFAULT 'ask',
        created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS intercept_pending (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id    INTEGER,
        session_id TEXT NOT NULL DEFAULT '',
        agent      TEXT NOT NULL DEFAULT '',
        tool       TEXT NOT NULL DEFAULT '',
        command    TEXT NOT NULL DEFAULT '',
        risk       TEXT NOT NULL DEFAULT 'medium',
        state      TEXT NOT NULL DEFAULT 'pending',
        created_at INTEGER NOT NULL,
        decided_at INTEGER
    );
    CREATE INDEX IF NOT EXISTS idx_pending_state ON intercept_pending(state, created_at DESC);

    CREATE TABLE IF NOT EXISTS activity (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id    INTEGER,
        kind       TEXT NOT NULL,
        level      TEXT NOT NULL DEFAULT 'info',
        title      TEXT NOT NULL,
        detail     TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_activity_task ON activity(task_id, id DESC);
    CREATE INDEX IF NOT EXISTS idx_activity_time ON activity(id DESC);

    CREATE TABLE IF NOT EXISTS chat_messages (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id TEXT NOT NULL,
        role       TEXT NOT NULL,
        content    TEXT NOT NULL,
        created_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_chat_session ON chat_messages(session_id, id);

    CREATE TABLE IF NOT EXISTS agent_runs (
        id                INTEGER PRIMARY KEY AUTOINCREMENT,
        task_id           INTEGER,
        intent_id         INTEGER,
        agent             TEXT NOT NULL,
        model             TEXT NOT NULL DEFAULT '',
        status            TEXT NOT NULL DEFAULT 'running',
        prompt            TEXT NOT NULL DEFAULT '',
        output            TEXT NOT NULL DEFAULT '',
        reasoning         TEXT NOT NULL DEFAULT '',
        prompt_tokens     INTEGER NOT NULL DEFAULT 0,
        completion_tokens INTEGER NOT NULL DEFAULT 0,
        started_at        INTEGER NOT NULL,
        finished_at       INTEGER,
        error             TEXT NOT NULL DEFAULT ''
    );

    CREATE TABLE IF NOT EXISTS mcp_servers (
        id         INTEGER PRIMARY KEY AUTOINCREMENT,
        name       TEXT NOT NULL UNIQUE,
        command    TEXT NOT NULL,
        args       TEXT NOT NULL DEFAULT '[]',
        enabled    INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS skills (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        name        TEXT NOT NULL UNIQUE,
        path        TEXT NOT NULL,
        summary     TEXT NOT NULL DEFAULT '',
        enabled     INTEGER NOT NULL DEFAULT 1,
        created_at  INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS settings (
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );

    -- Full-text search over captured traffic bodies (ARTEX: ex_fts_pending + evidence search)
    CREATE VIRTUAL TABLE IF NOT EXISTS exchange_fts USING fts5(
        body, content='', tokenize='unicode61'
    );
    """

    public static func migrate(_ db: Database) throws {
        // The base DDL is idempotent (CREATE IF NOT EXISTS), so it always runs.
        try db.exec(ddl)
        var current = try db.scalarInt("SELECT CAST(value AS INTEGER) FROM meta WHERE key='schema_version'")
        guard current <= version else {
            throw DBError.open("数据库 schema_version=\(current) 高于当前应用支持的 \(version)，请升级应用")
        }

        // Versioned steps for changes that CREATE IF NOT EXISTS cannot express.
        let steps: [(Int, String)] = [
            (2, """
             CREATE INDEX IF NOT EXISTS idx_findings_task_status ON findings(task_id, status);
             CREATE INDEX IF NOT EXISTS idx_exchanges_source ON exchanges(source, created_at DESC);
             """),
        ]
        for (target, sql) in steps where target > current {
            try db.exec(sql)
            current = target
            try db.run("INSERT OR REPLACE INTO meta(key, value) VALUES('schema_version', ?)", [.text("\(target)")])
        }
        if current < 3 {
            try ensureColumn(db, table: "findings", column: "evidence_version",
                             definition: "INTEGER NOT NULL DEFAULT 0")
            try ensureColumn(db, table: "findings", column: "report_evidence_version",
                             definition: "INTEGER NOT NULL DEFAULT 0")
            try ensureColumn(db, table: "finding_bindings", column: "role",
                             definition: "TEXT NOT NULL DEFAULT 'proof'")
            try ensureColumn(db, table: "finding_bindings", column: "position",
                             definition: "INTEGER NOT NULL DEFAULT 0")
            try ensureColumn(db, table: "finding_bindings", column: "note",
                             definition: "TEXT NOT NULL DEFAULT ''")
            try ensureColumn(db, table: "finding_bindings", column: "req_sha256",
                             definition: "TEXT NOT NULL DEFAULT ''")
            try ensureColumn(db, table: "finding_bindings", column: "resp_sha256",
                             definition: "TEXT NOT NULL DEFAULT ''")
            try ensureColumn(db, table: "finding_bindings", column: "captured_at",
                             definition: "INTEGER")
            current = 3
            try db.run("INSERT OR REPLACE INTO meta(key, value) VALUES('schema_version', ?)", [.text("3")])
        }
        if current < version {
            try db.run("INSERT OR REPLACE INTO meta(key, value) VALUES('schema_version', ?)", [.text("\(version)")])
        }
    }

    /// SQLite lacks ADD COLUMN IF NOT EXISTS; probe information first.
    static func ensureColumn(_ db: Database, table: String, column: String, definition: String) throws {
        let existing = try db.query("PRAGMA table_info(\(table))") { $0.string(1) }
        if !existing.contains(column) {
            try db.exec("ALTER TABLE \(table) ADD COLUMN \(column) \(definition);")
        }
    }

    /// Seed rows so a first launch is a working console, not an empty shell.
    public static func seedIfEmpty(_ db: Database) throws {
        let agents = try db.scalarInt("SELECT COUNT(*) FROM agents")
        if agents == 0 {
            let now = Date().timeIntervalSince1970 * 1000
            let seed: [(String, String, String, String, Int, String)] = [
                ("planner", "Planner", "planner",
                 "你是 ARTEX Nova 的规划者。读取探索图与资产图，判断目标是否已证明；只在存在未覆盖方向时分派 intent。每个 intent 必须绑定明确资产与可验证的产出。禁止重复已穷尽的方向。",
                 24, "[\"graph_overview\",\"add_intent\",\"set_goal\",\"record_fact\"]"),
                ("worker", "Worker", "worker",
                 "你是 ARTEX Nova 的执行者。只执行被分配的那个 intent：调用真实工具，收集原始证据，把事实/资产/发现写回图。每条结论必须有 request/response 或命令输出支撑；没有证据就记为未验证。",
                 40, "[\"bash\",\"http_request\",\"web_fetch\",\"record_fact\",\"record_finding\",\"record_asset\",\"add_intent\"]"),
                ("retester", "Retester", "retester",
                 "你是复核者。用最小可复现步骤重跑一个发现，给出 Still reproducible / Fixed / Cannot confirm 三态结论，并附上新证据。",
                 20, "[\"http_request\",\"bash\",\"record_fact\"]"),
                ("reporter", "Reporter", "reporter",
                 "你是报告者。把已确认的发现整理成可交付报告：影响、复现步骤、证据引用、修复建议。",
                 12, "[\"graph_overview\"]"),
            ]
            for (key, name, role, prompt, turns, tools) in seed {
                try db.run(
                    "INSERT INTO agents(key,name,role,system_prompt,model,max_turns,enabled,tools) VALUES(?,?,?,?,?,?,1,?)",
                    [.text(key), .text(name), .text(role), .text(prompt), .text(""), .int(Int64(turns)), .text(tools)]
                )
            }
            _ = now
        }

        let rules = try db.scalarInt("SELECT COUNT(*) FROM intercept_rules")
        if rules == 0 {
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let seeds: [(String, InterceptDecision)] = [
                ("curl ", .allow), ("nmap ", .allow), ("dig ", .allow), ("httpx ", .allow),
                ("rm -rf /", .deny), ("mkfs", .deny), ("dd if=", .ask), (":(){", .deny),
            ]
            for (pattern, decision) in seeds {
                try db.run(
                    "INSERT INTO intercept_rules(scope,pattern,decision,created_at) VALUES('argv',?,?,?)",
                    [.text(pattern), .text(decision.rawValue), .int(now)]
                )
            }
        }

        let profiles = try db.scalarInt("SELECT COUNT(*) FROM llm_profiles")
        if profiles == 0 {
            try db.run("""
            INSERT INTO llm_profiles(name, format, base_url, model, api_key, priority, is_default, streaming,
                                     max_tokens, temperature, context_window_k, reasoning_effort, created_at)
            VALUES('本地 Ollama', 'ollama', 'http://localhost:11434/v1', 'qwen2.5:7b', '', 0, 0, 1, 0, 0.3, 32, '', ?)
            """, [.int(Int64(Date().timeIntervalSince1970 * 1000))])
        }

        try db.run("INSERT OR IGNORE INTO settings(key,value) VALUES('workspace','')")
        try db.run("INSERT OR IGNORE INTO settings(key,value) VALUES('max_concurrent_tasks','2')")
        try db.run("INSERT OR IGNORE INTO settings(key,value) VALUES('default_token_budget','400000')")
        try db.run("INSERT OR IGNORE INTO settings(key,value) VALUES('default_turn_budget','120')")
        try db.run("INSERT OR IGNORE INTO settings(key,value) VALUES('approval_mode','ask_mutating')")
    }
}
