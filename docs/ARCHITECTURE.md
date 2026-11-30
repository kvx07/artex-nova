# ARTEX Nova · 架构说明

> 依据 `artx/src`（BaaRai/ARTEX，1,679 commits，834 个 Go 文件 / 216k 行 + 196 个 TS 文件）与底层框架 **Norma**（`github.com/Autumn-27/norma`）重写的原生 macOS 渗透测试控制台。
> 目标不是"把 Web 界面装进壳里"，而是把 ARTEX 的**引擎不变量**搬到 Swift 单进程里，并让界面达到 Apple 原生应用的响应与手感。

## 1. 从哪里来：ARTEX 的真实结构

| 层 | ARTEX 实现 | 关键文件 |
|---|---|---|
| Agent 循环 / 工具协议 / 权限 | Norma SDK（Go） | `agentcore`、`harness`、`tool`、`permission`、`compaction`、`mcp`、`subagent` |
| 规划与执行 | Planner / Worker / Retester / MainAgent | `agent/planner.go`、`agent/worker.go`、`agent/mainagent.go`、`agent/retester.go` |
| 双图 | `explorations` / `exploration_nodes` / `exploration_edges` / `exploration_anchors` + `assets` | `db/schema.sql:41-289` |
| 证据 | MITM 录制代理 + 浏览器扩展 + finding 绑定 | `traffic/`、`evidence/store.go`、`finding_traffic_bindings` |
| 闸门 | argv 规则、target gate、预算、审批、egress guard | `guard/guard.go`、`intercept/`、`agent/budget.go`、`egress-guard/` |
| 模型 | 多 profile、优先级轮换、健康熔断 | `llm_profiles`、`llm_profile_health`、`llmpool/` |
| 前端 | Next.js App Router（196 个文件） | `web/src/app/(main)/**` |
| 部署 | Go 单二进制 + PostgreSQL + Docker | `docker-compose*.yml` |

### 值得保留的不变量（重构的依据）

1. **两张图，一条证据链**：探索图回答"试过什么、为什么"，资产图回答"存在什么"，锚点把两者连起来并顺带算出覆盖度。
2. **intent 是唯一的执行单位**：`open → running（带 fencing token + heartbeat）→ done/blocked/exhausted`，`claimNextIntent` 是原子领取，过期租约可被回收（`db.go` 的 `IntentClaimTTL`）。
3. **planner 只在有未覆盖方向时派发**：大多数唤醒派发 0 个 intent，这就是"收敛"的定义。
4. **证据不是日志**：finding 只有绑定到具体 request/response 且引用逐字命中，才能升到 `verified`（POE 等级）。
5. **fail-closed**：没有答案的审批等于拒绝；没配模型时不能假装在推理。
6. **预算与熔断**：token/turn 预算、模型连续失败进冷却、argv 拒绝优先于放行。

## 2. 为什么是原生 Swift，而不是 Electron/Tauri/WebView

| 维度 | ARTEX（Go + Next.js + PostgreSQL + Docker） | Nova（Swift + SwiftUI + SQLite） |
|---|---|---|
| 进程 | Go 服务 + Postgres + 反向代理 + 浏览器 | **1 个进程** |
| 冷启动 | 秒级（容器 + 迁移 + 前端 hydration） | **2–6 ms**（实测，见 `screenshots/` 底部状态条） |
| 持久化 | PostgreSQL（需运维、需端口） | **单文件 SQLite（WAL + FTS5 + mmap 128MB）** |
| 图谱渲染 | 浏览器 SVG/Canvas + JS | **SwiftUI Canvas，O(n) 分层布局，无 JS GC** |
| 状态更新 | HTTP 轮询 / WebSocket JSON | `@Published` + 事件总线，主线程只做赋值 |
| 打包体积 | 镜像 + 前端产物 | **4.6 MB .app** |

原生不是审美选择，是**把三类延迟从链路里删掉**：网络往返、JSON 序列化、Web 渲染管线。

## 3. Nova 的分层

```
Sources/
  NovaCore/                 引擎与数据（无 UI 依赖）
    DB/SQLite.swift         轻量 SQLite 封装：WAL、预编译语句、事务、FTS5
    DB/Schema.swift         ARTEX schema 的 SQLite 移植 + 种子数据
    Model/Models.swift      资产/图/任务/发现/流量/模型/Agent 结构体
    Store/                  GraphStore / TaskStore / FindingStore / TrafficStore / ConfigStore / ActivityStore
    LLM/                    JSONValue、Provider 协议、OpenAI & Anthropic 适配、SSE 解析
    Tool/                   CoreTool 协议 + Registry + 9 个内置工具 + ScopePolicy
    Permission/             四阶段权限 + 硬拒绝 + ApprovalGate（超时拒绝）
    Engine/                 Planner / Worker / Engine（闭环 + 事件总线）、Harness（工具循环）
    Platform/               PlatformServices / ShellService / Paths（唯一的平台缝隙）
    Server/                 本地 HTTP/JSON API（127.0.0.1 + Bearer + SSE），跨平台契约
  NovaUI/                   设计系统 + 12 个页面（SwiftUI）
    Design/                 主题、材质、字体、动效、组件、UIBox
    Views/                  Shell / Dashboard / Tasks / Findings / Assets / Graph / Traffic / Chat / System
  NovaCLI/                  无 UI 客户端（status/run/findings/report/retest）
  NovaApp/                  @main + NSApplicationDelegate
Sources/NovaSelfTest/       无 XCTest 依赖的自检程序（22 项）
```

### 3.1 数据模型（SQLite 移植要点）

保留 ARTEX 的语义，换掉 PostgreSQL 特有类型：

| ARTEX (Postgres) | Nova (SQLite) |
|---|---|
| `BIGSERIAL` | `INTEGER PRIMARY KEY AUTOINCREMENT` |
| `TIMESTAMPTZ` | `INTEGER`（毫秒时间戳） |
| `JSONB` / `TEXT[]` | `TEXT`（JSON）+ 读取时解析 |
| `GIN` / `GIST` 索引 | 部分索引 + `LIKE` + **FTS5 虚表** `exchange_fts` |
| `CHECK` 约束 | 保留关键 CHECK（node kind / state / edge rel） |
| 唯一部分索引（去重键） | 程序计算 `dedup_key` 列 + `UNIQUE(dedup_key)` |

关键表：`assets`、`explorations`、`exploration_nodes`、`exploration_edges`、`exploration_anchors`、`tasks`、`findings`、`exchanges`、`finding_bindings`、`llm_profiles`、`llm_health`、`intercept_rules`、`intercept_pending`、`activity`、`chat_messages`、`settings`。

### 3.2 引擎闭环

```
Engine.runLoop(task)
  └─ round++
     ├─ Planner.round()
     │    ├─ 有可用 profile → Harness（graph_overview → add_intent / set_goal_state）
     │    └─ 否则 → 规则规划器（3 个初始 intent，goal -spawns→ intent）
     ├─ while claimNextIntent():
     │    └─ Worker.execute(intent)
     │         ├─ 有 profile → Harness（bash / http_request / record_* ）
     │         └─ 否则 → 规则执行器（指纹 / 路径枚举 / TLS + OPTIONS）
     └─ 写回图 → broadcast(.graph) → UI 刷新
```

- **原子领取**：`UPDATE … RETURNING` 取一条 `open` intent，带 `claim_token` 与 `heartbeat_at`；`reclaimStale` 回收心跳过期的 running intent。
- **写回**：工具直接写 `fact` / `finding` / `asset` 节点与边（`yields` / `proves` / `spawns` / `derived_from` / `covers`），并写锚点。
- **收敛**：一轮没有派发、也没有可执行 intent 即退出；另有 `maxRounds` 兜底。
- **事件总线**：`Engine.events()` 返回 `AsyncStream<EngineEvent>`；UI 侧 140 ms 合并刷新（debounce），避免高频重绘。

### 3.3 工具与边界

| 工具 | 读写 | 说明 |
|---|---|---|
| `bash` | 写 | `/bin/bash -lc`，任务工作目录，超时 + 48KB 截断 |
| `http_request` | 写 | 真实请求，完整 request/response 入库并建 FTS 索引，返回可引用的 `exchange_id` |
| `web_fetch` | 读 | 抓取 + 去标签提取正文，同样入库 |
| `graph_overview` | 读 | 目标/轮次/计数/待执行 intent/最近事实与发现 |
| `add_intent` / `record_fact` / `record_finding` / `record_asset` | 写 | 直接写双图，自动建边与锚点；finding 同名去重 |
| `search_traffic` | 读 | FTS5 全文检索，复用前序证据 |
| `set_goal_state` | 写 | 标记目标 met / abandoned，结束任务 |

**权限四阶段**（`PermissionPolicy.evaluate`）：
1. 硬拒绝（`rm -rf /`、`mkfs`、`dd if=`、fork bomb、`shutdown`…）——不可被规则覆盖；
2. 规则匹配（`intercept_rules`，**拒绝优先于放行**）；
3. 只读工具直接放行；
4. 模式与风险启发（`strict` / `balanced` / `autonomous`），需要确认时进入 `ApprovalGate`。

`ApprovalGate` 是 actor：写入 `intercept_pending` 后挂起，UI 决定或 300 s 超时；**超时即拒绝**（fail-closed）。

### 3.4 模型层

- 三种线格式：OpenAI 兼容（含 Responses/Ollama 走同一 `/chat/completions` 形状）、Anthropic Messages。
- SSE 逐行解析：`text/thinking/tool_use start/input_json_delta/usage/stop_reason`，归一成 `StreamEvent`。
- 健康熔断：连续失败 3 次进入冷却（`llm_health.open_until`），按 `is_default` → `priority` 选择，失败自动换下一个。

### 3.5 流量来源（证据的入口）

| 来源 | 实现 | 说明 |
|---|---|---|
| 工具级录制 | `http_request` / `web_fetch` 直接入库 | 默认路径，零配置，worker 的每个请求都是证据 |
| HAR 导入 | `HARImporter`（HAR 1.2） | mitmproxy / Charles / DevTools / Burp 导出后导入，含 base64 body、headers、时序 |
| HAR 导出 | `HARExporter` | 给外部工具复核，保留 `_nova.exchange_id` 反查 |
| 内置录制代理 | `ProxyServer`：HTTP 明文全量录制 + CONNECT 隧道 + SNI 解析 + chunked 解码；流量自动锚定资产图 | 阶段一；CONNECT 动态 TLS 升级待接 |
| 内置 MITM（解密 HTTPS） | **已打通并支持 keep-alive**：CONNECT → SSLContext 握手 → 明文 HTTP → URLSession 转发 → 记录 → 加密回包；同一隧道多请求复用；`Upgrade: websocket` 走上游 TLS + 双向 pump（真实 101 + 帧回显已验证） | 上游连接复用、SSE 长连接待完善 |

导入的流量与工具录制完全同构：可 FTS 检索、可绑定 finding、可被复测重放。

代理流量还会写回资产图：host → `service`、path → `endpoint`，统一锚定到该 exploration 的「代理流量采集」intent，
并交给 `ProxyAnalyzer` 做确定性规则匹配（敏感路径 2xx → finding + 证据绑定 + 派生验证 intent），
因此覆盖度、资产列表与报告都会随代理使用自动增长（`ProxyServer.ensureProxyIntent` 幂等创建容器节点）。

### 3.6 复测（Retester）

`Engine.runRetest(findingID:)` 是一个独立会话，不修改原证据：

1. 读取 finding 的第一条绑定流量，按其 `method / url / headers / body` **原样重放**（走同一套 scope 与权限闸门）；
2. 新响应与原始引用做大小写不敏感的逐字比对（含响应头）；
3. 写入 `finding_retests`（`pending → running → completed`，verdict 与 finding 的 status 分开保存）；
4. 判定：`reproduced` → finding 置 `confirmed`、POE 3；`fixed` → 置 `fixed`、POE 2；无法重放 → `inconclusive`，只记录不判死刑；
5. 新流量自动 `bind` 到 finding，旧的 evidence 与报告保持不变。

UI 在发现详情页给出三态结果、时间、新证据跳转与最近 3 次历史。

### 3.7 报告

`ReportGenerator` 输出自包含 Markdown：

- **任务级**：目标、摘要统计、发现表（含严重度/证据/复测列）、逐条发现、资产表、覆盖度、关键事实、证据索引；
- **发现级**：影响、证据引用、**按绑定请求生成的复现步骤**、按 `vuln_class` 给出的修复建议、复测记录、参考流量。

UI 里以 sheet 预览（可复制 / 保存到 `~/Library/Application Support/ARTEXNova/reports/`）。

### 3.9 本地 CA（内置 MITM 的前置）

`CertificateAuthority`（`Sources/NovaCore/CA/`）用 Security.framework 生成 **ECDSA P-256** 根证书并签发叶证书：

- 手写 DER/X.509 v3 编码：`BasicConstraints`、`KeyUsage`、`SubjectAltName`、`ExtendedKeyUsage(serverAuth)`；
- 签名用 `SecKeyCreateSignature(.ecdsaSignatureMessageX962SHA256)`；
- 叶证书签发后立刻用 `SecTrustEvaluateWithError` 校验（CA 作为 anchor、SSL policy、host 匹配），失败即拒绝；
- 私钥只在本地落盘（`ca/ca-key.der`，0600），叶证书缓存 `ca/leaves/<host>.der|key`。

验证：`openssl verify -CAfile ca.pem leaf.pem` 返回 OK；自检断言 `SecTrust` 通过。

**TLS 终止已打通**（`TLSTerminationServer`）：
1. 在临时 keychain 里**生成**私钥（内存 key 无法 `SecItemAdd` 持久化，这是关键卡点）；
2. 用该公钥签发叶证书，证书写入同一 keychain；
3. `SecIdentityCreateWithCertificate` → `sec_identity_create` → `NWProtocolTLS`；
4. `curl --cacert ca.pem https://localhost:9443/` 返回 `verify=0` 与加密 HTTP 响应；不带 CA 则握手失败。

剩余一步：把 CONNECT 隧道从"透传"改为"TLS 服务端升级 + 明文重放进 exchanges"（需要 `SSLContext` 在已连通的 fd 上握手）。

### 3.8 证据判定（POE）

`FindingStore.verify`：finding 必须绑定至少一条 `exchange`，且 `quote`（或 evidence 全文）在响应/请求文本中逐字命中；命中数决定 POE 等级（最高 3），否则保持 `unverified` 并写明原因。这直接对应 ARTEX 的 "verified findings + POE level"。

## 4. 性能数据（本机 macOS 27 / Apple Silicon / release 构建）

| 指标 | 实测 |
|---|---|
| 冷启动到首帧 | **2–6 ms**（`DashboardCounts` + 首屏快照） |
| 2000 节点事务写入 | **14.7–21.3 ms** |
| 2000 节点按 kind 读取 | **3.3–5.1 ms** |
| 端到端演示任务（3 intent / 4 fact / 12 请求） | **~6.0 s** |
| 安装包 | **4.6 MB**（单二进制 + Info.plist） |

来源：`Sources/NovaSelfTest` 输出（见根 README「自检」）。UI 侧所有列表用 `LazyVStack`，图谱用 Canvas 一次绘制，刷新在后台线程读库、主线程赋值。

## 5. 可迁移性

引擎层（NovaCore）不 import AppKit；平台差异收敛到 `PlatformServices`（剪贴板/保存/揭示/目录）与 `ShellService`（bash ↔ PowerShell）。
`nova` CLI 与 `nova serve`（HTTP/JSON + SSE，以及 `GET /` 操作台）证明引擎可以脱离 UI 运行。
SQLite 已随仓库带上 FTS5 amalgamation。Winsock 分支由 Windows CI 编译，详见 [PORTABILITY.md](PORTABILITY.md) 与 [WINDOWS.md](WINDOWS.md)。

## 5.1 这一轮补上的不变量

相对 ARTEX，下面几件事以前只写在表里或设置里，引擎并不执行。现在按 Nova 的单进程模型补上，没有把 Docker / Postgres 搬进来：

| 不变量 | 实现 |
|---|---|
| 任务预算 | `TaskBudget`：`token_budget` / `turn_budget` 用尽则任务 `timeout`（fail-closed）；进入最后一成 token 或最后一轮时不再派发 worker。0 表示不限制。`nova budget` 与 `POST /api/tasks/{id}/budget` 可改额度。 |
| 同时运行名额 | 读设置 `max_concurrent_tasks`（默认 2）。超额的 `start` 把 `tasks.queued` 置 1，有名额再启动。 |
| 不可信工具输出 | `UntrustedBoundary` 给每次 Harness 一个 nonce，工具结果包在围栏里再交给模型；载荷里的围栏标记会被改写。 |
| 压缩证据 | `BodyCodec` 在 POE、FTS、预览和复测比对时解 gzip / deflate。落库字节和摘要仍是原始捕获，解不开或展开超过 4 MB 就退回原文。 |
| 启动 checkpoint | 打开数据库后 `PRAGMA wal_checkpoint(PASSIVE)`，清理崩溃留下的 WAL，不独占文件，CLI 和 App 仍可共用。 |
| 模型失败计数 | worker 每次调用只记一次成功或失败，熔断不再被重复计数提前打开。 |

## 6. 与 ARTEX 的取舍（诚实清单）

| ARTEX 能力 | Nova 现状 | 原因 |
|---|---|---|
| MITM 录制代理 | **完整**：HTTP 全量录制、CONNECT/SNI、`--intercept` 下的 TLS 终止与 HTTPS 内容录制 | keep-alive 多请求与上游连接复用待做 |
| 浏览器扩展采集登录态流量 | 未实现 | 同上；后续可用 WKWebView + 注入 |
| 共享浏览器 / 人工接管验证码 | 未实现 | 需要 Playwright 进程 |
| MCP 工具 | **stdio 已实现**（`mcp__server__tool`），见 6.5 | 没有搬 ARTEX 的远程 HTTP/SSE MCP |
| PostgreSQL 多用户 / 权限 | 单用户，SQLite | macOS 单机控制台定位 |
| 任务并发队列（FIFO + 名额） | **已实现**：`max_concurrent_tasks` 限制同时跑的任务，超额写入 `queued`，空出名额再启动。同一任务内的 intent 仍按 `concurrency` 并行 | 不是 ARTEX 的多租户队列 |
| Retester | **已实现**：重放 + 三态结论 + 新证据绑定（规则判定；LLM 复核提示词待接） | — |
| 报告 Agent | **已实现**：任务级 / 发现级 Markdown，含复现步骤与修复建议 | — |
| 冷节点摘要 / digest | 表结构与边关系保留，未启用自动摘要 | 需要长会话才体现价值 |
| 覆盖账本（coverage ledger） | 用锚点实时聚合覆盖度 | 简化但语义一致 |

## 6.5 扩展层

- **MCP**：`MCPClient` 用 stdio 跑一个 JSON-RPC 2.0 会话（initialize → tools/list → tools/call）。`MCPHub` 负责启动/停止与把每个远端工具包装成 `MCPToolProxy` 注入共享的 worker registry，名字统一为 `mcp__<server>__<tool>`。
- **技能**：`~/Library/Application Support/ARTEXNova/skills/<name>/SKILL.md`；`syncSkills` 把目录同步进 `skills` 表，启用项的摘要拼进规划者/执行者的 system prompt。
- **通知与桥接**：任务结束调用 `Notifier`——设置里开启时发 macOS 通知，配置了 `webhook_url` 时 POST `task.finished` 事件。

## 7. 运维与保留

- **崩溃恢复**：`Store.recoverOrphanedRuns()` 在 App 启动（或 `nova recover`）时把 `running` 任务置为 `paused`、`state='running'` 的 intent 重回 `open`，并写一条 activity。多进程共享同一个库时，CLI 任务结束的 `setStatus(done)` 会覆盖暂停标记。
- **Schema 迁移**：`Schema.migrate` 先跑幂等 DDL，再按 `meta.schema_version` 逐版本执行；v2 加复合索引，v3 加证据版本列与绑定快照列（`role/position/note/req_sha256/resp_sha256/captured_at`）。降级打开会直接报错而不是运行时崩。
- **证据快照**：绑定时对 request/response 各算一个 FNV-1a 摘要；`verify` 发现摘要变化就不计入 POE，避免交换被替换后仍算命中。
- `nova prune --days N`：删除超过 N 天、且**没有被 finding 绑定**的 exchanges；绑定的证据永久保留。
- 代理统计（`GET /api/proxy/status`）：`recorded / mitm / streaming / websocket` 四个计数，按 `source` 精确区分。
- FTS 是 contentless 表，删除主表行后索引残留不影响检索结果（查询以主表为准），只是占用少量空间。

## 8. 仍未做（故意不做，或留给下一轮）

1. 浏览器扩展、共享浏览器、验证码人工接管。这些绑在 Playwright / 扩展上，不适合塞进单进程。
2. Windows 原生 WinUI。当前 Windows 落点是 `nova.exe` + `http://127.0.0.1:8788/` 操作台，见 [WINDOWS.md](WINDOWS.md)。
3. Windows 上的 TLS 拦截与本地 CA（没有 Security.framework）。HTTP 录制、HAR、证据、复测、报告可用。
4. 图谱增量布局（当前 O(n) 静态分层，1k 节点内足够）。
5. 不增加新的利用载荷或攻击剧本。敏感路径规则保持现有集合。
