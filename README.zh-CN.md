<p align="right"><b>中文</b> · <a href="README.md">English</a></p>
<p align="center">
  <img src="promo/posters/out/hero.gif" alt="ARTEX Nova：证据优先的原生 macOS 渗透测试控制台" width="100%">
</p>

<p align="center">
  <video src="https://github.com/kvx07/artex-nova/releases/download/v0.1.0/nova-promo.mp4" controls width="88%"></video>
</p>

<p align="center">
  ▶ <a href="https://github.com/kvx07/artex-nova/releases/download/v0.1.0/nova-promo.mp4">Showcase video</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/kvx07/artex-nova/releases/tag/v0.1.0">Release v0.1.0</a>
</p>

<p align="center">
  <b>每个结论，都能回放到原始请求。</b><br>
  Evidence-first offensive console, native on macOS.
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-0e1730?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-4c8dff?logo=swift&logoColor=white">
  <img alt="License AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-0e1730">
  <img alt="App size 4.6 MB" src="https://img.shields.io/badge/app-4.6%20MB-0e1730">
</p>

ARTEX Nova 把 [ARTEX](https://github.com/BaaRai/ARTEX)（Go + Next.js + PostgreSQL + Docker）的引擎不变量
用 Swift 6 / SwiftUI / SQLite 重写成一个原生 macOS 应用：不需要 Docker，不需要 PostgreSQL，也不用开浏览器。
一个进程、一个 SQLite 文件、零外部依赖，启动只要几毫秒。

![双图引擎](promo/posters/out/graph.jpg)

**试过什么，存在什么，一张图看清。**
探索图记录每一步的意图和得到的事实，资产图记录发现的服务与端点，锚点把两张图连起来并算出覆盖度。
规划器只在还有未覆盖的方向时派发任务，没有新方向就停下。

![证据优先](promo/posters/out/evidence.jpg)

**没有原始请求，就没有结论。**
每个请求和响应都完整入库，可以全文搜索。发现必须逐字引用它绑定的响应，才会升级为已验证。
一键复测会重放原请求，给出「仍可复现 / 已修复 / 无法确认」三种结论，新响应自动成为证据，原证据不动。

![本机运行，默认拒绝](promo/posters/out/local.jpg)

**一个进程，一个文件，默认拒绝。**
数据只写进本机的一个 SQLite 文件；本地 API 只监听 127.0.0.1，并且每个请求都要带 Bearer token。
危险命令硬性拒绝，拒绝规则优先于放行，审批超时按拒绝处理。

> [!IMPORTANT]
> ARTEX Nova 只能用于你拥有或已获书面授权的目标。默认示例任务只对公开的 `example.com` 做只读的被动指纹。

## 安装包

打上 `vX.Y.Z` 标签后，GitHub Actions 会在 macOS 和 Windows 上分别构建安装包，两边都成功才上传到 Release：

| 平台 | 文件 | 内容 |
|---|---|---|
| macOS 15+ | `ARTEXNova-<version>-macos.dmg` | ad-hoc 签名的 `ARTEX Nova.app` |
| Windows x64 | `ARTEXNova-<version>-windows-x64.msi` | `nova.exe` 和 Swift 运行时，装到 `C:\Program Files\ARTEX Nova\` |

旁边有 `SHA256SUMS`。macOS 继续用 SwiftUI。Windows 跑同一套引擎：`nova serve` 之后打开 `http://127.0.0.1:8788/`，把 `%APPDATA%\ARTEXNova\api-token` 里的 token 贴进去。TLS 拦截和本地 CA 仍只有 macOS。详见 [docs/WINDOWS.md](docs/WINDOWS.md)。

在对应系统上本地打包：

```bash
./scripts/package_dmg.sh 0.2.0          # macOS：build/ARTEXNova-0.2.0-macos.dmg
```

```bat
packaging\windows\package.ps1 -Version 0.2.0
```

## 快速开始

```bash
cd artx/nova
./scripts/build_app.sh release     # 产出 build/ARTEX Nova.app（ad-hoc 签名，4.6 MB）
open "build/ARTEX Nova.app"
```

首次启动会创建一个**真实执行**的示例任务（对 `example.com` 做被动指纹，只读）。
也可以直接带参数启动看演示：

```bash
open "build/ARTEX Nova.app" --args --demo              # 自动重建并运行示例任务
open "build/ARTEX Nova.app" --args --route graph       # 直接进入图谱
open "build/ARTEX Nova.app" --args --route task        # 直接进入任务详情
```

数据落在 `~/Library/Application Support/ARTEXNova/nova.sqlite`（WAL），
任务工作目录在 `~/Library/Application Support/ARTEXNova/workspaces/task-<id>/`。

## 命令行（无 UI）

```bash
swift build -c release --product nova
.build/release/nova status
.build/release/nova run --goal "对 https://example.com 做被动指纹" --rounds 3
.build/release/nova findings --task 1
.build/release/nova report --task 1 --out /tmp/report.md
.build/release/nova retest --finding 1
.build/release/nova import-har --file capture.har --task 1
.build/release/nova export-har --task 1 --out capture.har
.build/release/nova ca init                        # 生成本地 ECDSA 根证书
.build/release/nova ca leaf --host example.com     # 签发叶证书（SAN + serverAuth）
.build/release/nova proxy --port 8888              # 录制代理：HTTP 明文 + HTTPS 的 SNI
.build/release/nova proxy --port 8888 --intercept  # TLS 终止：HTTPS 内容也入库（需信任本机 CA）
.build/release/nova tls serve --port 9443          # TLS 终止验证（用本机 CA 签发的证书）
.build/release/nova prune --days 30                # 清理 30 天前、且未被发现引用的流量
.build/release/nova recover                        # 崩溃后恢复：running 任务置暂停、intent 重新入队
.build/release/nova mcp add --name NAME --command CMD [--args "a b"]
.build/release/nova mcp list | reload
.build/release/nova skill sync | list
```

CLI 与 App 共用同一个 SQLite、同一套工具/权限/证据逻辑，是 Windows 迁移的落点。
平台差异（剪贴板、保存面板、Shell）收敛在 `PlatformServices` 与 `ShellService` 两个 seam，见 [docs/PORTABILITY.md](docs/PORTABILITY.md)。

## 本地 API（给其他前端用）

```bash
nova serve --port 8788            # token 自动生成到 ~/Library/Application Support/ARTEXNova/api-token
TOKEN=$(cat "$HOME/Library/Application Support/ARTEXNova/api-token")
curl -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8788/api/status
# 操作台（页面本身没有数据，贴上 token 之后才读接口）：http://127.0.0.1:8788/
```

| 端点 | 说明 |
|---|---|
| `GET /` · `GET /console` | 静态操作台（不需要 token，页面里没有数据） |
| `GET /health` | 版本、Shell、数据库路径 |
| `GET /api/status` | 资产/任务/发现/流量计数 |
| `GET /api/tasks` · `POST /api/tasks` | 列表 / 创建（`run: true` 直接开跑） |
| `GET /api/tasks/{id}` | 任务详情 + 意图 + 发现 |
| `GET /api/findings[?task_id=]` · `GET /api/findings/{id}` | 发现与绑定证据 |
| `POST /api/findings/{id}/retest` | 复测，返回三态结论 |
| `GET /api/assets` · `GET /api/traffic` · `GET /api/traffic/{id}` | 资产与流量（详情含请求/响应预览） |
| `POST /api/traffic/import` · `GET /api/traffic/export` | HAR 导入 / 导出（mitmproxy、Charles、DevTools、Burp） |
| `GET /api/report/task/{id}` · `GET /api/report/finding/{id}` | Markdown 报告 |
| `GET /api/approvals` · `POST /api/approvals/{id}` | 待审批列表，以及 `{approved: bool}`（超时仍视为拒绝） |
| `GET /api/coverage` | 按类型汇总的资产覆盖 |
| `POST /api/tasks/{id}/budget` | 调整 `token_budget` / `turn_budget`（0 表示取消限制） |
| `GET /api/ca/info` · `GET /api/ca/cert` | CA 指纹 / PEM |
| `POST /api/proxy/start` · `POST /api/proxy/stop` · `GET /api/proxy/status` | 录制代理控制 |
| `GET /api/ca/cert` · `POST /api/ca/leaf?host=` | CA 证书 / 叶证书签发 |
| `POST /api/ca/leaf?host=` | 签发叶证书（返回证书 PEM） |
| `GET /api/events` | SSE 事件流（任务/图/流量/发现） |

只绑 `127.0.0.1`，每个请求都要 Bearer token。这是 Windows 前端的接入点。

## 交互

| 快捷键 | 动作 |
|---|---|
| ⌘K | 全局搜索 / 跳转 |
| ⌘N | 新建任务 |
| ⌘R | 刷新快照 |
| ⌘1…⌘6 | 总览 / 任务 / 发现 / 资产 / 图谱 / 流量 |

## 能力

- **双图**：探索图（goal / intent / fact / finding / hint / digest，5 种边）+ 资产图（7 类资产，程序计算去重键）+ 锚点与覆盖度。
- **闭环引擎**：planner 派发 → intent 原子领取（fencing token + heartbeat）→ worker 执行 → 写回 → 唤醒；没有新方向就收敛。
- **证据**：每个请求完整入库（FTS5 可搜）；finding 绑定 exchange，逐字引用命中才升 `verified`（POE 1–3）。
- **复测**：一键重放绑定请求，给出 `仍可复现 / 已修复 / 无法确认` 三态，新响应自动成为证据，原证据不动。
- **外部录制器**：HAR 1.2 导入/导出（mitmproxy、Charles、Chrome DevTools、Burp），导入后同样可搜索、可绑定为发现证据。
- **本地 CA + TLS 终止**：ECDSA P-256 根证书 + 按域叶证书（SAN / serverAuth / KeyUsage），通过 `SecTrust`、`openssl verify`；`nova tls serve` 用临时 keychain 里的 `SecIdentity` 完成真实 TLS 握手，`curl --cacert ca.pem` 返回 `verify=0`。
- **录制代理**：`nova proxy` 把 HTTP 请求/响应完整入库（chunked 自动解码）；`--intercept` 时对 CONNECT 做 **TLS 终止**（本机 CA 签发证书），HTTPS 请求/响应同样完整入库。
- **代理即资产源**：代理抓到的 host/path 自动 upsert 成 service / endpoint 资产，并锚定到任务的「代理流量采集」节点，覆盖度实时更新。
- **代理自动发现**：`.env`、`.git/config`、备份文件、Actuator 等敏感路径返回 2xx 时，自动生成 finding 并绑定该条流量作为证据（POE 自动校验），无需 LLM。
- **采集驱动验证**：命中规则后自动派生「验证 <host> 敏感文件暴露面」intent（附建议探测路径），任务下一轮会执行。
- **WebSocket 透传**：`Upgrade: websocket` 走独立的上游 TLS 通道与双向 pump；已用真实 101 升级 + 帧回显验证（`scripts/ws_smoke.py`），记录为 `proxy-ws`。
- **报告**：任务级与发现级 Markdown，含证据引用、复现步骤、按类别的修复建议；可预览、复制、落盘。
- **崩溃恢复**：启动时把 `running` 任务置为 `paused`、已领取的 intent 重新入队，并写一条恢复记录；也可 `nova recover` 手动执行。
- **闸门**：硬危险命令不可覆盖；argv 规则拒绝优先；审批 UI + 300s 超时拒绝（fail-closed）；scope 按目标域名/网段收敛。
- **模型**：OpenAI 兼容 / Anthropic / Ollama 三种线格式，SSE 流式、健康熔断、优先级轮换；没有模型时用规则规划器，真实发请求、真实写证据。
- **界面**：原生 vibrancy 侧栏、材质卡片、弹簧动效、Canvas 图谱、按窗口尺寸自适应的三栏布局。

## 界面

| 任务详情 | 探索图谱 |
|---|---|
| ![任务](screenshots/task.png) | ![图谱](screenshots/graph.png) |

| 流量 | 发现 |
|---|---|
| ![流量](screenshots/traffic.png) | ![发现](screenshots/findings.png) |

| 拦截 | 模型 |
|---|---|
| ![拦截](screenshots/intercept.png) | ![模型](screenshots/llm.png) |

| 复测（三态 + 新证据） | 任务报告 |
|---|---|
| ![复测](screenshots/retest.png) | ![报告](screenshots/report.png) |

## 自检

工具链没有 XCTest，因此用独立可执行程序做端到端验证：

```bash
swift run -c release NovaSelfTest
```

覆盖双图 CRUD、intent 租约、scope 与权限（含硬拒绝）、证据 POE（命中/不命中）、FTS、性能阈值，
以及一次真实引擎闭环（规划 → 执行 → 写回）。

## 目录

```
Package.swift
Sources/NovaCore   引擎、数据、LLM、工具、权限
Sources/NovaUI     SwiftUI 设计系统与页面
Sources/NovaApp    @main
Sources/NovaSelfTest
Resources/Info.plist
scripts/build_app.sh
docs/ARCHITECTURE.md
screenshots/
```

架构细节、与 ARTEX 的逐项对照、性能数据见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)；
跨平台迁移方案与风险见 [docs/PORTABILITY.md](docs/PORTABILITY.md)；
Windows 落地步骤与缺口清单见 [docs/WINDOWS.md](docs/WINDOWS.md)。

## 说明

ARTEX 以 AGPL-3.0 发布；本项目是从其架构与数据模型重构的衍生实现，同样按 AGPL-3.0 提供。
默认的示例任务只访问公开的 `example.com`，不做任何写入或破坏性动作。
