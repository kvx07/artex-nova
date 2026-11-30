import Foundation
import NovaCore

setbuf(stdout, nil)

// Headless client for the same engine the macOS app drives.
// This is the portability proof: no AppKit, no SwiftUI, identical database.

struct Args {
    var command: String = "help"
    var flags: [String: String] = [:]
    var positionals: [String] = []

    init(_ raw: [String]) {
        var rest = raw
        if let first = rest.first, !first.hasPrefix("--") {
            command = first
            rest.removeFirst()
        }
        var index = 0
        while index < rest.count {
            let token = rest[index]
            if token.hasPrefix("--") {
                let key = String(token.dropFirst(2))
                if index + 1 < rest.count, !rest[index + 1].hasPrefix("--") {
                    flags[key] = rest[index + 1]
                    index += 2
                } else {
                    flags[key] = "true"
                    index += 1
                }
            } else {
                positionals.append(token)
                index += 1
            }
        }
    }

    func value(_ key: String) -> String? { flags[key] }
    func int(_ key: String) -> Int? { flags[key].flatMap(Int.init) }
    func int64(_ key: String) -> Int64? { flags[key].flatMap(Int64.init) }
    func has(_ key: String) -> Bool { flags[key] != nil }
}

func emit(_ object: Any) {
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    print(String(data: data, encoding: .utf8) ?? "{}")
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("nova: \(message)\n".utf8))
    exit(code)
}

let args = Args(Array(CommandLine.arguments.dropFirst()))
let dbPath = args.value("db") ?? Store.defaultPath()

if args.command == "help" || args.has("help") {
    print("""
    ARTEX Nova CLI — headless engine client

      nova status   [--db PATH]
      nova run      --goal TEXT [--name TEXT] [--rounds N] [--db PATH]
      nova findings [--task ID] [--db PATH]
      nova report   --task ID [--out FILE] [--db PATH]
      nova retest   --finding ID [--db PATH]
      nova ca init | show | leaf --host HOST
      nova proxy [--port 8888] [--task ID] [--intercept]
      nova prune [--days 30]
      nova recover                          # 崩溃后恢复：running → paused / intent 重新入队
      nova budget   --task ID [--tokens N] [--turns N]
      nova serve    [--port 8788]          # 127.0.0.1 API + operator console at /
      nova mcp add --name NAME --command CMD [--args "a b"]   # 添加 MCP 服务
      nova mcp list | reload
      nova skill sync | list                # 扫描技能目录
      nova tls                     # SecIdentity 构造探测
      nova import-har --file PATH [--task ID]
      nova export-har [--task ID] [--out PATH]

    引擎与 macOS 界面共用同一个 SQLite 与同一套工具/权限/证据逻辑。
    """)
    exit(0)
}

let store: Store
do {
    store = try Store(path: dbPath)
} catch {
    fail("无法打开数据库 \(dbPath): \(error.localizedDescription)")
}

let engine = Engine(store: store)

switch args.command {
case "status":
    do {
        let counts = try store.counts()
        var payload: [String: Any] = [
            "database": dbPath,
            "assets": counts.assets,
            "tasks": counts.tasks,
            "running_tasks": counts.runningTasks,
            "findings": counts.findings,
            "confirmed_findings": counts.confirmedFindings,
            "exchanges": counts.exchanges,
            "intents": counts.intents,
            "open_intents": counts.openIntents,
            "pending_approvals": counts.pendingApprovals,
            "shell": ShellService.current.displayName,
            "version": NovaVersion.current,
        ]
        let profiles = try store.config.llmProfiles()
        payload["llm_profiles"] = profiles.map { ["name": $0.name, "model": $0.model, "default": $0.isDefault] }
        emit(payload)
    } catch {
        fail(error.localizedDescription)
    }

case "run":
    guard let goal = args.value("goal"), !goal.isEmpty else { fail("缺少 --goal") }
    let name = args.value("name") ?? String(goal.prefix(28))
    let rounds = max(1, args.int("rounds") ?? 6)
    await engine.configure(maxRounds: rounds, intentsPerRound: 3)
    if !args.has("ask") {
        await engine.setPermissionMode(.autonomous)
    }
    do {
        let task = try await engine.createTask(name: name, goal: goal, detail: args.value("detail") ?? "")
        let started = Date()
        await engine.runSynchronously(task.id)
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        let final = try store.tasks.get(task.id)
        let nodes = try store.graph.nodes(explorationID: task.explorationID, limit: 4000)
        let findings = try store.findings.all(taskID: task.id, limit: 200)
        let exchanges = try store.traffic.all(taskID: task.id, limit: 500)
        emit([
            "task_id": task.id,
            "status": final?.status.rawValue ?? "unknown",
            "elapsed_ms": elapsed,
            "intents": nodes.filter { $0.kind == .intent }.count,
            "facts": nodes.filter { $0.kind == .fact }.count,
            "findings": findings.count,
            "exchanges": exchanges.count,
            "assets": try store.graph.assets(limit: 500).count,
        ])
    } catch {
        fail(error.localizedDescription)
    }

case "findings":
    do {
        let taskID = args.int64("task")
        let items = try store.findings.all(taskID: taskID, limit: 300)
        emit(items.map { finding -> [String: Any] in
            var dict: [String: Any] = [
                "id": finding.id,
                "name": finding.name,
                "severity": finding.severity.rawValue,
                "status": finding.status.rawValue,
                "verification": finding.verification.rawValue,
                "poe": finding.poeLevel,
                "task_id": finding.taskID ?? 0,
            ]
            let latest: Retest? = (try? store.findings.latestRetest(findingID: finding.id)) ?? nil
            if let verdict = latest?.verdict?.rawValue { dict["retest"] = verdict }
            return dict
        })
    } catch {
        fail(error.localizedDescription)
    }

case "report":
    guard let taskID = args.int64("task") else { fail("缺少 --task") }
    do {
        guard let task = try store.tasks.get(taskID) else { fail("任务 #\(taskID) 不存在") }
        let markdown = try ReportGenerator.taskReport(store: store, task: task)
        if args.flags["pdf"] != nil {
            guard let out = args.value("out") else { fail("--pdf 需要 --out PATH") }
            let html = HTMLReport.document(title: task.name, markdown: markdown)
            try PDFExporter.export(html: html, to: URL(fileURLWithPath: out))
            print("wrote \(out) (PDF, \(markdown.count) chars markdown)")
        } else if let out = args.value("out") {
            try markdown.write(toFile: out, atomically: true, encoding: .utf8)
            print("wrote \(out) (\(markdown.count) chars)")
        } else {
            print(markdown)
        }
    } catch {
        fail(error.localizedDescription)
    }

case "import-har":
    guard let file = args.value("file") else { fail("缺少 --file") }
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: file))
        let result = try HARImporter.importData(data, taskID: args.int64("task"), store: store)
        emit(["imported": result.imported, "skipped": result.skipped, "file": file])
    } catch {
        fail(error.localizedDescription)
    }

case "export-har":
    do {
        let data = try HARExporter.export(store: store, taskID: args.int64("task"))
        if let out = args.value("out") {
            try data.write(to: URL(fileURLWithPath: out))
            print("wrote \(out) (\(data.count) bytes)")
        } else {
            print(String(data: data, encoding: .utf8) ?? "{}")
        }
    } catch {
        fail(error.localizedDescription)
    }

case "ca":
    #if canImport(Security)
    let authority = CertificateAuthority()
    let sub = args.positionals.first ?? "init"
    do {
        switch sub {
        case "show":
            print(try await authority.caPEM(), terminator: "")
        case "leaf":
            guard let host = args.value("host") else { fail("缺少 --host") }
            let identity = try await authority.leaf(for: host)
            print(try await authority.leafPEM(for: host), terminator: "")
            FileHandle.standardError.write(Data("host=\(identity.host) not_after=\(identity.notAfter) sha256=\(identity.fingerprintSHA256)\n".utf8))
        default:
            let identity = try await authority.ensureCA()
            emit([
                "common_name": identity.host,
                "not_after": ISO8601DateFormatter().string(from: identity.notAfter),
                "sha256": identity.fingerprintSHA256,
                "directory": Paths.appSupport().appendingPathComponent("ca").path,
            ])
        }
    } catch {
        fail("CA 操作失败: \(error.localizedDescription)")
    }
    #else
    fail("当前平台没有 Security.framework，证书签发不可用")
    #endif

case "tls":
    #if canImport(Security)
    let authority = CertificateAuthority()
    let sub = args.positionals.first ?? "serve"
    do {
        if sub == "identity" {
            let material = try await authority.makeIdentity(for: "localhost")
            emit(["identity_ok": true, "keychain": material.keychainPath, "cert_bytes": material.certificateDER.count])
            break
        }
        if sub == "handshake" {
            let port = UInt16(args.int("port") ?? 9444)
            let material = try await authority.makeIdentity(for: "localhost")
            let server = try SSLProbeServer(port: port, identity: material.identity)
            server.start()
            try? await Task.sleep(nanoseconds: 250_000_000)
            print("SSLContext probe on https://localhost:\(server.port)")
            while true {
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
        }
        let port = UInt16(args.int("port") ?? 9443)
        let material = try await authority.makeIdentity(for: "localhost")
        let server = try TLSTerminationServer(identity: material.identity, port: port)
        server.start()
        try? await Task.sleep(nanoseconds: 300_000_000)
        print("ARTEX Nova TLS termination on https://localhost:\(server.port)")
        while true {
            try? await Task.sleep(nanoseconds: 3_600_000_000_000)
        }
    } catch {
        fail("TLS 终止启动失败: \(error.localizedDescription)")
    }
    #else
    fail("当前平台没有 Security/Network，TLS 终止不可用")
    #endif

case "proxy":
    let port = UInt16(args.int("port") ?? 8888)
    let server = ProxyServer(store: store, taskID: args.int64("task"), intercept: args.has("intercept"))
    do {
        let bound = try await server.start(port: port)
        print("ARTEX Nova proxy listening on http://127.0.0.1:\(bound)")
        print("  export http_proxy=http://127.0.0.1:\(bound)")
        print("  export https_proxy=http://127.0.0.1:\(bound)")
        while true {
            try? await Task.sleep(nanoseconds: 3_600_000_000_000)
        }
    } catch {
        fail("启动代理失败: \(error.localizedDescription)")
    }

case "llm":
    let sub = args.positionals.first ?? "test"
    if sub == "test" {
        guard let name = args.value("name") else { fail("用法：nova llm test --name NAME") }
        guard let profile = try? store.config.llmProfiles().first(where: { $0.name == name }) else {
            fail("找不到模型配置：\(name)"); break
        }
        do {
            let result = try await LLMProbe.ping(profile: profile)
            // A passing probe clears the circuit breaker so the next task can use it.
            try? store.config.recordSuccess(profile.id)
            emit(["ok": true, "model": result.model, "ms": result.milliseconds, "reply": result.reply])
        } catch {
            fail("测试失败：\(error.localizedDescription)")
        }
    } else if sub == "models" {
        guard let name = args.value("name") else { fail("用法：nova llm models --name NAME") }
        guard let profile = try? store.config.llmProfiles().first(where: { $0.name == name }) else {
            fail("找不到模型配置：\(name)"); break
        }
        do {
            let models = try await LLMProbe.listModels(profile: profile)
            emit(["count": models.count, "models": models])
        } catch {
            fail("拉取模型列表失败：\(error.localizedDescription)")
        }
    } else {
        emit(try store.config.llmProfiles().map { ["id": $0.id, "name": $0.name, "model": $0.model, "format": $0.format.rawValue, "priority": $0.priority] })
    }

case "mcp":
    let sub = args.positionals.first ?? "list"
    do {
        switch sub {
        case "add":
            guard let name = args.value("name"), let command = args.value("command") else {
                fail("用法：nova mcp add --name NAME --command CMD [--args \"a b\"]")
            }
            let raw = args.value("args") ?? ""
            let serverArgs = raw.isEmpty ? [] : raw.split(separator: " ").map(String.init)
            try store.config.addMCPServer(name: name, command: command, args: serverArgs)
            let loaded = await MCPHub.shared.reload(store: store)
            emit(["servers": loaded.servers, "tools": loaded.tools])
        case "list":
            emit(try store.config.mcpServers().map {
                ["id": $0.id, "name": $0.name, "command": $0.command,
                 "args": $0.args.joined(separator: " "), "enabled": $0.enabled]
            })
        case "call":
            guard let server = args.value("server"), let tool = args.value("tool") else {
                fail("用法：nova mcp call --server NAME --tool TOOL [--args JSON]")
            }
            let raw = args.value("args") ?? "{}"
            let payload = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) ?? [:]
            let loaded = await MCPHub.shared.reload(store: store)
            guard loaded.servers > 0 else { fail("没有可用的 MCP 服务") }
            if args.flags["kill-before"] != nil {
                await MCPHub.shared.killProcessesForTesting()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            do {
                let output = try await MCPHub.shared.call(
                    server: server, tool: tool, arguments: MCPClient.json(payload)
                )
                print(output)
            } catch {
                fail("调用失败：\(error.localizedDescription)")
            }
            await MCPHub.shared.stopAll()
        case "reload":
            let loaded = await MCPHub.shared.reload(store: store)
            emit(["servers": loaded.servers, "tools": loaded.tools])
        default:
            fail("未知子命令：\(sub)")
        }
    } catch {
        fail(error.localizedDescription)
    }

case "skill":
    let sub = args.positionals.first ?? "list"
    do {
        if sub == "sync" {
            let count = try store.config.syncSkills()
            emit(["synced": count])
        } else {
            emit(try store.config.skills().map {
                ["id": $0.id, "name": $0.name, "summary": $0.summary, "enabled": $0.enabled]
            })
        }
    } catch {
        fail(error.localizedDescription)
    }

case "budget":
    guard let taskID = args.int64("task") else { fail("缺少 --task") }
    let tokens = args.int("tokens")
    let turns = args.int("turns")
    guard tokens != nil || turns != nil else { fail("需要 --tokens 或 --turns") }
    do {
        guard try store.tasks.get(taskID) != nil else { fail("任务 #\(taskID) 不存在") }
        try store.tasks.setBudget(taskID, tokenBudget: tokens, turnBudget: turns)
        let task = try store.tasks.get(taskID)
        emit([
            "task_id": taskID,
            "token_budget": task?.tokenBudget ?? 0,
            "turn_budget": task?.turnBudget ?? 0,
            "tokens_used": task?.tokensUsed ?? 0,
            "turns_used": task?.turnsUsed ?? 0,
        ])
    } catch {
        fail(error.localizedDescription)
    }

case "recover":
    do {
        let result = try store.recoverOrphanedRuns()
        emit(["tasks_paused": result.taskIDs.count, "task_ids": result.taskIDs, "intents_requeued": result.intents])
    } catch {
        fail(error.localizedDescription)
    }

case "prune":
    let days = args.int("days") ?? 30
    do {
        let deleted = try store.traffic.prune(olderThanDays: days)
        emit(["deleted": deleted, "older_than_days": days])
    } catch {
        fail(error.localizedDescription)
    }

case "serve":
    let port = UInt16(args.int("port") ?? 8788)
    let token = args.value("token") ?? NovaServer.loadOrCreateToken()
    do {
        let server = try NovaServer(store: store, engine: engine, port: port, token: token)
        await server.start()
        let bound = await server.port
        print("ARTEX Nova \(NovaVersion.current) listening on http://127.0.0.1:\(bound)")
        print("console: http://127.0.0.1:\(bound)/")
        print("Authorization: Bearer \(token)")
        print("health: curl -s -H \"Authorization: Bearer \(token)\" http://127.0.0.1:\(bound)/health")
        // Serve until the process is killed.
        while true {
            try? await Task.sleep(nanoseconds: 3_600_000_000_000)
        }
    } catch {
        fail("启动 API 失败: \(error.localizedDescription)")
    }

case "retest":
    guard let findingID = args.int64("finding") else { fail("缺少 --finding") }
    let outcome = await engine.runRetest(findingID: findingID)
    emit([
        "finding_id": findingID,
        "retest_id": outcome.retestID,
        "verdict": outcome.verdict.rawValue,
        "summary": outcome.summary,
        "exchange_ids": outcome.exchangeIDs,
    ])

default:
    fail("未知命令 \(args.command)，运行 `nova help`")
}

await engine.shutdown()
