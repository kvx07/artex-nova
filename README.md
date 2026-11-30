<p align="right"><a href="README.zh-CN.md">中文</a> · <b>English</b></p>

<p align="center">
  <img src="promo/posters/out/hero.gif" alt="ARTEX Nova: an evidence-first offensive console, native on macOS" width="100%">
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
  <b>Every conclusion replays to the exact request that produced it.</b><br>
  Evidence-first offensive console, native on macOS.
</p>

<p align="center">
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-0e1730?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-4c8dff?logo=swift&logoColor=white">
  <img alt="License AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-0e1730">
  <img alt="App size 4.6 MB" src="https://img.shields.io/badge/app-4.6%20MB-0e1730">
</p>

ARTEX Nova rebuilds the engine invariants of [ARTEX](https://github.com/BaaRai/ARTEX) — Go, Next.js, PostgreSQL, Docker — as a native macOS app in Swift 6, SwiftUI and SQLite.
No Docker. No PostgreSQL. No browser tab.
One process, one SQLite file, zero external dependencies, milliseconds to launch.

![Exploration graph and asset graph](promo/posters/out/graph.jpg)

**What you tried and what exists, on one screen.**
The exploration graph records the intent behind every step and the fact it returned. The asset graph records the services and endpoints you found.
Anchors join the two graphs and compute coverage. The planner dispatches work only while uncovered directions remain, and stops when none are left.

![Evidence first](promo/posters/out/evidence.jpg)

**No raw request, no conclusion.**
Every request and response is stored whole and stays full-text searchable. A finding only reaches `verified` after it quotes the response it is bound to, verbatim.
One-click retest replays the original request and returns one of three verdicts — `仍可复现 / 已修复 / 无法确认` (still reproduces / fixed / inconclusive). The new response becomes evidence on its own; the original evidence never moves.

![Runs locally, denies by default](promo/posters/out/local.jpg)

**One process, one file, deny by default.**
Data goes into a single local SQLite file. The local API binds 127.0.0.1, and every request carries a Bearer token.
Dangerous commands are refused outright, deny rules outrank allow rules, and an expired approval counts as a denial.

> [!IMPORTANT]
> Use ARTEX Nova only against targets you own or have written authorization to test. The default sample task runs read-only passive fingerprinting against the public `example.com`.

## Installers

Tagged releases (`vX.Y.Z`) build both packages in GitHub Actions and attach them only after both jobs succeed:

| Platform | Artifact | What you get |
|---|---|---|
| macOS 15+ | `ARTEXNova-<version>-macos.dmg` | Ad-hoc signed `ARTEX Nova.app` |
| Windows x64 | `ARTEXNova-<version>-windows-x64.msi` | `nova.exe` plus the Swift runtime under `C:\Program Files\ARTEX Nova\` |

`SHA256SUMS` is attached next to them. macOS keeps the SwiftUI app. Windows runs the same engine through `nova.exe` and the loopback operator page (`nova serve`, then open `http://127.0.0.1:8788/` and paste the token from `%APPDATA%\ARTEXNova\api-token`). TLS interception and the local CA stay macOS-only. See [docs/WINDOWS.md](docs/WINDOWS.md).

Local packaging, when you are already on that OS:

```bash
./scripts/package_dmg.sh 0.2.0          # macOS: build/ARTEXNova-0.2.0-macos.dmg
```

```bat
packaging\windows\package.ps1 -Version 0.2.0
```

## Quick start

```bash
cd artx/nova
./scripts/build_app.sh release     # produces build/ARTEX Nova.app (ad-hoc signed, 4.6 MB)
open "build/ARTEX Nova.app"
```

First launch creates a sample task that **actually runs**: read-only passive fingerprinting against `example.com`.
Or launch straight into a demo with flags:

```bash
open "build/ARTEX Nova.app" --args --demo              # rebuild and run the sample task
open "build/ARTEX Nova.app" --args --route graph       # open straight into the graph
open "build/ARTEX Nova.app" --args --route task        # open straight into task detail
```

Data lives in `~/Library/Application Support/ARTEXNova/nova.sqlite` (WAL).
Task workspaces live in `~/Library/Application Support/ARTEXNova/workspaces/task-<id>/`.

## Command line (no UI)

```bash
swift build -c release --product nova
.build/release/nova status
.build/release/nova run --goal "对 https://example.com 做被动指纹" --rounds 3
.build/release/nova findings --task 1
.build/release/nova report --task 1 --out /tmp/report.md
.build/release/nova retest --finding 1
.build/release/nova import-har --file capture.har --task 1
.build/release/nova export-har --task 1 --out capture.har
.build/release/nova ca init                        # create the local ECDSA root CA
.build/release/nova ca leaf --host example.com     # issue a leaf cert (SAN + serverAuth)
.build/release/nova proxy --port 8888              # recording proxy: cleartext HTTP + HTTPS SNI
.build/release/nova proxy --port 8888 --intercept  # TLS termination: HTTPS bodies stored too (trust the local CA)
.build/release/nova tls serve --port 9443          # verify TLS termination with a local-CA leaf
.build/release/nova prune --days 30                # prune traffic older than 30 days that no finding cites
.build/release/nova recover                        # after a crash: pause running tasks, requeue intents
.build/release/nova mcp add --name NAME --command CMD [--args "a b"]
.build/release/nova mcp list | reload
.build/release/nova skill sync | list
```

The CLI shares one SQLite database and one tool, permission and evidence layer with the app, which makes it the landing zone for the Windows port.
Platform differences — clipboard, save panels, shell — stay behind two seams, `PlatformServices` and `ShellService`; see [docs/PORTABILITY.md](docs/PORTABILITY.md).

## Local API (for other frontends)

```bash
nova serve --port 8788            # token is written to ~/Library/Application Support/ARTEXNova/api-token
TOKEN=$(cat "$HOME/Library/Application Support/ARTEXNova/api-token")
curl -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8788/api/status
# operator page (no data until you paste the token): http://127.0.0.1:8788/
```

| Endpoint | Description |
|---|---|
| `GET /` · `GET /console` | Static operator page (no token; it holds no data) |
| `GET /health` | Version, shell, database path |
| `GET /api/status` | Asset, task, finding and traffic counts |
| `GET /api/tasks` · `POST /api/tasks` | List / create (`run: true` starts it immediately) |
| `GET /api/tasks/{id}` | Task detail + intents + findings |
| `GET /api/findings[?task_id=]` · `GET /api/findings/{id}` | Findings and their bound evidence |
| `POST /api/findings/{id}/retest` | Retest; returns the three-state verdict |
| `GET /api/assets` · `GET /api/traffic` · `GET /api/traffic/{id}` | Assets and traffic (detail carries request/response previews) |
| `POST /api/traffic/import` · `GET /api/traffic/export` | HAR import / export (mitmproxy, Charles, DevTools, Burp) |
| `GET /api/report/task/{id}` · `GET /api/report/finding/{id}` | Markdown report |
| `GET /api/approvals` · `POST /api/approvals/{id}` | Pending approvals, then `{approved: bool}` (timeout still denies) |
| `GET /api/coverage` | Asset coverage by type |
| `POST /api/tasks/{id}/budget` | Set `token_budget` / `turn_budget` (0 clears the limit) |
| `GET /api/ca/info` · `GET /api/ca/cert` | CA fingerprint / PEM |
| `POST /api/proxy/start` · `POST /api/proxy/stop` · `GET /api/proxy/status` | Recording proxy control |
| `GET /api/ca/cert` · `POST /api/ca/leaf?host=` | CA certificate / leaf certificate issuance |
| `POST /api/ca/leaf?host=` | Issue a leaf certificate (returns certificate PEM) |
| `GET /api/events` | SSE event stream (tasks, graphs, traffic, findings) |

Binds `127.0.0.1` only, and every request needs a Bearer token. This is the integration point for a Windows frontend.

## Interaction

| Shortcut | Action |
|---|---|
| ⌘K | Global search / jump |
| ⌘N | New task |
| ⌘R | Refresh snapshot |
| ⌘1…⌘6 | Overview / Tasks / Findings / Assets / Graph / Traffic |

## Capabilities

- **Two graphs**: exploration graph (goal / intent / fact / finding / hint / digest, five edge types) plus asset graph (seven asset classes, dedupe keys computed in code), joined by anchors that compute coverage.
- **Closed-loop engine**: planner dispatches → intent claimed atomically (fencing token + heartbeat) → worker executes → write-back → wake. Converges once no new direction appears.
- **Evidence**: every request stored whole and searchable through FTS5; a finding binds an exchange and reaches `verified` only when it quotes a verbatim hit (POE 1–3).
- **Retest**: replay the bound request in one click and get `仍可复现 / 已修复 / 无法确认`. The new response becomes evidence; the original evidence stays put.
- **External recorders**: HAR 1.2 import and export (mitmproxy, Charles, Chrome DevTools, Burp). Imported traffic is searchable and bindable as finding evidence, like anything the proxy captured.
- **Local CA + TLS termination**: an ECDSA P-256 root plus per-host leaf certificates (SAN / serverAuth / KeyUsage) that pass `SecTrust` and `openssl verify`. `nova tls serve` completes a real handshake with the `SecIdentity` in a temporary keychain, and `curl --cacert ca.pem` returns `verify=0`.
- **Recording proxy**: `nova proxy` stores HTTP requests and responses whole, chunked bodies decoded. With `--intercept` it terminates TLS on CONNECT using local-CA certificates, so HTTPS bodies land in the database too.
- **The proxy as an asset source**: every host and path it sees upserts into service and endpoint assets, anchored to the task's 代理流量采集 (proxy capture) node, and coverage updates live.
- **Proxy auto-discovery**: sensitive paths that answer 2xx — `.env`, `.git/config`, backup files, Actuator endpoints — generate a finding bound to that traffic as evidence, proof-of-evidence checked automatically, no LLM in the path.
- **Capture-driven verification**: a rule hit derives a verification intent for that host's sensitive-file exposure, attaches suggested probe paths, and queues it for the task's next round.
- **WebSocket passthrough**: `Upgrade: websocket` gets its own upstream TLS channel and a pump in both directions; verified against a real 101 upgrade and frame echo (`scripts/ws_smoke.py`), recorded as `proxy-ws`.
- **Reports**: task-level and finding-level Markdown with evidence citations, reproduction steps and remediation advice by category. Preview it, copy it, write it to disk.
- **Crash recovery**: on launch, `running` tasks flip to `paused` and claimed intents go back on the queue, with a recovery record written. `nova recover` does the same by hand.
- **Gates**: hard-dangerous commands cannot be overridden, argv deny rules win, the approval UI times out into a denial after 300s (fail-closed), and scope narrows to the target domains and networks.
- **Models**: three wire formats — OpenAI-compatible, Anthropic, Ollama — with SSE streaming, health circuit breaking and priority rotation. With no model configured, a rule-based planner still sends real requests and writes real evidence.
- **Interface**: native vibrancy sidebar, material cards, spring motion, a Canvas graph, and a three-column layout that adapts to the window.

## Interface

| Task detail | Exploration graph |
|---|---|
| ![Task detail](screenshots/task.png) | ![Exploration graph](screenshots/graph.png) |

| Traffic | Findings |
|---|---|
| ![Traffic](screenshots/traffic.png) | ![Findings](screenshots/findings.png) |

| Intercept | Models |
|---|---|
| ![Intercept](screenshots/intercept.png) | ![Models](screenshots/llm.png) |

| Retest (three states + new evidence) | Task report |
|---|---|
| ![Retest](screenshots/retest.png) | ![Report](screenshots/report.png) |

## Self-check

The toolchain ships no XCTest, so end-to-end verification runs as a standalone executable:

```bash
swift run -c release NovaSelfTest
```

It covers CRUD on both graphs, intent leases, scope and permissions (hard denials included), proof-of-evidence checks with hits and misses, FTS, performance thresholds, and one real closed-loop engine run: plan → execute → write back.

## Project layout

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

Architecture details, the item-by-item comparison with ARTEX and performance numbers live in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md);
the cross-platform port plan and its risks live in [docs/PORTABILITY.md](docs/PORTABILITY.md);
Windows steps and the remaining gap list live in [docs/WINDOWS.md](docs/WINDOWS.md).

## Notes

ARTEX ships under AGPL-3.0. This project is a derivative implementation rebuilt from its architecture and data model, and ships under AGPL-3.0 as well.
The default sample task touches only the public `example.com`, with no writes and no destructive actions.
