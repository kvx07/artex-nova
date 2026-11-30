# 可迁移性说明（macOS → Windows）

> 目标：**引擎与界面解耦**，让 Windows 版复用同一套数据、工具、权限、证据与复测逻辑，只重写前端与 4 个系统能力。

## 结论

- **NovaCore 不依赖 AppKit**：数据库、双图、规划/执行、权限、证据、复测、报告全是 Foundation + SQLite。
- 平台差异收敛到 **两个 seam**：
  - `PlatformServices`（剪贴板 / 保存文件 / 在文件管理器揭示 / 应用目录）
  - `ShellService`（`bash -lc` ↔ PowerShell）
- 已有 **`nova` CLI**：不起 UI 就能跑任务、查状态、出报告、做复测。这是 Windows 端的落点（也可以在其上加本地 HTTP）。

## 平台相关代码清单

| 位置 | 用到什么 | Windows 替代 |
|---|---|---|
| `Sources/NovaCore/Platform/Platform.swift` | 协议 + `ShellService` + `Paths` | 已是条件编译（`#if os(Windows)` 用 PowerShell） |
| `Sources/NovaUI/Platform/MacPlatform.swift` | `NSPasteboard` / `NSSavePanel` / `NSWorkspace` | WinRT 剪贴板 / `IFileSaveDialog` / `explorer /select` |
| `Sources/NovaUI/Design/NovaTheme.swift` | `NSVisualEffectView`（vibrancy 侧栏） | Mica / Acrylic（`DwmSetWindowAttribute`） |
| `Sources/NovaUI/Design/*` | `.material`、`Canvas`、`spring` | WinUI 3 的 `AcrylicBrush` / Composition API；或保留 Web 前端 |
| `Sources/NovaApp/ARTEXNovaApp.swift` | `NSApplicationDelegateAdaptor`、`NSApp` | WinUI `App` / Tauri 窗口 |
| `Sources/NovaCore/DB/SQLite.swift` | vendored `import CSQLite` | 三端同一份 amalgamation，不再走系统 `SQLite3` 模块 |
| `Sources/NovaCore/Tool/CoreTools.swift` | `Process` + `kill(SIGKILL)` | `#if os(Windows)` 已改为 `process.terminate()` |
| `Sources/NovaCore/Platform/Platform.swift` | `applicationSupportDirectory` | corelibs Foundation 映射到 `%APPDATA%` |

验证命令（应只命中 UI 层）：

```bash
grep -rn "import AppKit" Sources/NovaCore Sources/NovaCLI Sources/NovaSelfTest   # 空
grep -rn "NSPasteboard\|NSSavePanel\|NSWorkspace\|NSVisualEffectView" Sources
```

## Windows 迁移路线（按依赖顺序）

1. **vendored SQLite**（已完成）
   `CSQLite` 把 `sqlite3.c` 编进来（`SQLITE_ENABLE_FTS5`、`SQLITE_THREADSAFE=1`、`SQLITE_OMIT_LOAD_EXTENSION`、`SQLITE_DQS=0`）。
   `SQLite.swift` 一律 `import CSQLite`。macOS 上若先 `import SQLite3`，系统模块会命中这份 `sqlite3.h`，和 SDK 里的定义冲突。
   FTS5 必须在编译期打开，否则全文检索与证据搜索直接失效。

2. **交叉编译 NovaCore**
   `swift build --triple x86_64-unknown-windows-msvc --product nova`（需要 Windows SDK + Swift Windows toolchain）。
   先只保证 `NovaCore` + `NovaCLI` 能过，UI 最后做。

3. **前端直接接本地 API（已实现）**
   `nova serve --port 8788` 启动只绑 `127.0.0.1` 的 HTTP/JSON 服务（Bearer token，写入 `api-token`）。
   端到端流程（创建任务 → 轮询/SSE → 复测 → 报告）已用 curl 与自检验证：
   ```bash
   TOKEN=$(cat "$HOME/Library/Application Support/ARTEXNova/api-token")
   curl -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8788/api/status
   ```
   Windows 前端（WinUI 3 / WPF / Tauri）只需一个 HTTP 客户端与 SSE 订阅，不再依赖 SwiftUI。
   路由清单见 [README](../README.md#本地-api给其他前端用)。
   macOS 版继续保留 SwiftUI，不用为了统一而拖慢它。

4. **平台实现**
   | 能力 | Windows |
   |---|---|
   | 剪贴板 | `Windows.ApplicationModel.DataTransfer.Clipboard` |
   | 保存文件 | `IFileSaveDialog` / `FileSavePicker` |
   | 揭示文件 | `explorer.exe /select,"C:\path"` |
   | 材质 | Mica（`DWMWA_SYSTEMBACKDROP_TYPE`）+ 自绘卡片 |
   | 字体 | Segoe UI Variable（对应 SF Pro 的字阶角色） |
   | Shell | PowerShell 7（`pwsh.exe`），回退 `powershell.exe` |

5. **行为差异清单**
   - `Process` 没有 POSIX 信号：已用 `terminate()` 分支。
   - 控制台编码：PowerShell 输出默认可能是 GBK/UTF-16，工具层需要 `[Console]::OutputEncoding = [Text.Encoding]::UTF8` 或 `chcp 65001`。
   - `URLSession` / `URLRequest` 在 corelibs 里属于 `FoundationNetworking`，相关文件用 `canImport` 引入。Linux 与 Windows 没有 `URLSession.bytes(for:)`，模型 SSE 在这两端整包读完再解析；macOS 仍按字节流解析。
- `SOCK_STREAM` 在 Glibc 上是枚举，套接字调用要取 `rawValue`。`F_SETNOSIGPIPE` 只有 Darwin，Linux 改为忽略 `SIGPIPE`。
   - 路径：统一用 `URL`，不要手拼 `\`；注意 260 字符限制。
   - SQLite WAL：进程被强杀后可能留 `-wal`。打开后做 `PRAGMA wal_checkpoint(PASSIVE)`，不独占文件，CLI 和界面可以同时打开。
   - 防火墙首次运行会弹窗（本地回环/出站），属于预期。

## 迁移风险表

| 风险 | 影响 | 缓解 |
|---|---|---|
| SwiftUI 在 Windows 不存在 | UI 全部重写 | 引擎已解耦；CLI 先行，UI 后置 |
| 无 `SQLite3` 模块 | NovaCore 编不过 | vendored `CSQLite` |
| FTS5 未编译 | 证据搜索失效 | amalgamation 打开 `SQLITE_ENABLE_FTS5` |
| 输出编码 | 中文日志乱码 | 强制 UTF-8 |
| 材质/动效差异 | 观感退化 | Mica + 复刻弹簧参数（response 0.34 / damping 0.88） |
| socket 层 | Windows 需 Winsock | `WSAStartup` 只调用一次；`getsockname` 读回真实端口（含端口 0）；`recv`/`send` 按 WinSDK 的 `CChar` 指针调用 |
| SSE 连接 | 前端需长连接 | 用 `text/event-stream`，客户端按行解析 |
| 流量采集 | Windows 无 Network.framework | HAR 导入/导出是跨平台契约；内置 MITM 按平台各自实现 |
| CA 签发 | Security.framework（`SecKeyCreateSignature`） | Windows 用 CNG（`BCryptSignHash`）或 vendored OpenSSL；X.509 DER 编码可直接复用 |
| TLS 终止 | SSLContext（CONNECT 升级）+ 临时 keychain 的 `SecIdentity` | Windows 用 Schannel（`AcquireCredentialsHandle` + `SCHANNEL_CRED`）或 OpenSSL |
| SQLite 模块 | 已 vendored（`Sources/CSQLite`，3.50.4，FTS5） | Windows 直接编译同一份 amalgamation |
| socket 句柄 | `Int` 统一，POSIX 分支已验证 | Winsock 分支在 `windows-latest` 上随 Release / CI 编译；本仓库的 Linux/macOS 代理无法等价编译该分支 |
| 录制代理 | `ProxyServer` 只依赖 socket 与 Foundation | Windows 复用同一实现（socket 抽象已就位） |
| WAL 锁残留 | 启动失败 | 启动 checkpoint + 单实例锁 |

## 落地步骤

Windows 上从零到跑通 CLI/API 的步骤、已就绪项与缺口清单见 [WINDOWS.md](WINDOWS.md)；
`scripts/check_windows.sh` 会打印 vendored SQLite 冒烟结果、交叉编译缺口与 macOS-only API 清单。

## 本轮已经落地的迁移准备

- `PlatformRegistry` / `PlatformServices`：4 个方法，UI 不再直接摸 `NSPasteboard`。
- `ShellService.current`：macOS/Linux 用 `bash -lc`，Windows 用 PowerShell；`NOVA_SHELL` 环境变量传给子进程。
- `Paths`：数据库 / 工作区 / 报告目录统一入口。
- `NovaCLI`：`status / run / findings / report / retest`，无 AppKit 依赖。
- 自检覆盖 seams（`Shell 服务解析出可执行文件`、`Headless 平台提供应用目录`），并把报告隔离、FTS 截断纳入回归。
