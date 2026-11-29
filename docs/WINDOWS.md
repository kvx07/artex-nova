# Windows 落地验证

目标：在 Windows 上跑通**引擎 + CLI + 本地 API**（`nova.exe`），UI 由 WinUI 3 / Tauri 另做，通过 HTTP 接同一套能力。

## 前置

| 组件 | 说明 |
|---|---|
| Swift for Windows | swift.org 官方安装包（Swift 6.x），自带 Foundation |
| Visual Studio Build Tools 2022 | 勾选「使用 C++ 的桌面开发」+ Windows 10/11 SDK |
| Git for Windows | 拉源码 |

安装后在 **x64 Native Tools Command Prompt** 里确认：

```bat
swift --version
cl
```

## 构建与运行

```bat
git clone <repo> nova
cd nova
swift build -c release --product nova
.build\release\nova.exe status
.build\release\nova.exe run --goal "对 https://example.com 做被动指纹" --rounds 3
.build\release\nova.exe serve --port 8788
```

服务模式给前端用：

```bat
curl -H "Authorization: Bearer %TOKEN%" http://127.0.0.1:8788/api/status
```

token 首次启动写入 `%APPDATA%\ARTEXNova\api-token`。

## 已就绪的部分

| 项 | 状态 |
|---|---|
| 引擎 / 数据 / 工具 / 权限 / 证据 / 复测 / 报告 | 纯 Foundation + SQLite，无 AppKit |
| SQLite | vendored amalgamation（`Sources/CSQLite`，3.50.4，FTS5 已开） |
| Shell | `ShellService` 在 Windows 上选 PowerShell 7 / Windows PowerShell |
| 路径 | `Paths` 用 `applicationSupportDirectory`，corelibs 映射到 `%APPDATA%` |
| 进程终止 | `kill(SIGKILL)` 已用 `#if os(Windows)` 换成 `terminate()` |
| 监听器 | `SocketListener` 有 Winsock 骨架（`#if os(Windows)`，**未编译验证**） |

## 已知缺口（按阻塞程度排序）

1. **Security / CryptoKit / Network 依赖**：**已处理**（`#if canImport(Security)` + stub 降级）。

   | 文件 | 状态 |
   |---|---|
   | `CA/CertificateAuthority.swift` | 已包裹；stub 抛「证书签发不可用」 |
   | `CA/ASN1.swift` | 纯 Data，跨平台可用 |
   | `Proxy/SSLContextTunnel.swift` | 已包裹；stub 抛「TLS 终止不可用」 |
   | `Proxy/SSLProbeServer.swift` | 已包裹；stub 抛错 |
   | `Proxy/TLSTermination.swift` | 条件改为 `Network && Security` |
   | `Proxy/ProxyServer.swift` | MITM/WS/SSE 分支条件编译；Windows 保留 HTTP 透传 + SNI |
   | `NovaCLI` 的 `ca` / `tls` | 条件编译，Windows 返回「当前平台不支持」 |
   | `NovaSelfTest` 的 CA/TLS 用例 | 条件编译跳过 |

   审计命令：`scripts/check_windows.sh` 第 3 步，期望 4 个 `GUARDED`。

2. **Winsock 监听器 + 上游连接**：监听器骨架与 `connect`（getaddrinfo + socket/connect/closesocket）已写，需要在 Windows 上实编。重点核对 `SOCKET`（UInt_PTR）↔ `Int` 的转换、`WSAStartup` 的调用时机、`closesocket` 的配对。

   **模拟检查的结论**：尝试用 `-D NOVA_WIN_SIM` 在 macOS 上强制编译 Winsock 分支（配 `docs/winstub/WinSDK.swift` 的 type-only stub），失败于 Foundation 在 macOS 隐式 re-export Darwin —— `socket`、`sockaddr_in`、`sockaddr` 与 stub 同名符号歧义，无法等价隔离。
   因此 **Winsock 分支只能靠真实 Windows 编译验证**；`docs/winstub/WinSDK.swift` 保留为 API 形状对照表（不是构建产物）。

   模拟过程中已修掉两个真实问题：
   - `inet_addr("127.0.0.1")` / `getaddrinfo(host, port, …)` 直接传 Swift `String` 在真实 WinSDK 上编译不过，已改为 `withCString` 包裹。
   - Windows 分支的 `connect` 原本直接 `return nil`（代理透传在 Windows 上不可用），已补 `getaddrinfo` + `socket` + `connect` + `closesocket` 循环。

3. **控制台编码**：PowerShell 输出默认可能是 GBK/UTF-16。建议在 `ShellService.arguments` 前插入 `[Console]::OutputEncoding = [Text.Encoding]::UTF8;`。

4. **路径长度**：Windows 默认 260 字符；工作区路径较长时可能失败，建议启用长路径策略或在 `Paths` 里缩短目录名。

5. **WAL 残留**：进程被强杀后可能留下 `-wal`，启动时可执行 `PRAGMA wal_checkpoint(TRUNCATE)`。

## 验证清单（在 Windows 上逐条跑）

```bat
:: 1) vendored SQLite + FTS5
clang -DSQLITE_ENABLE_FTS5 -DSQLITE_THREADSAFE=1 -DSQLITE_OMIT_LOAD_EXTENSION ^
      -I Sources\CSQLite\include Sources\CSQLite\sqlite3.c smoke.c
smoke.exe            :: 期望 sqlite=3.50.4 fts5_hits=1

:: 2) CLI 基础
nova.exe status      :: 期望 JSON，shell=PowerShell

:: 3) 一次真实任务
nova.exe run --goal "对 https://example.com 做被动指纹" --rounds 2

:: 4) 本地 API
nova.exe serve --port 8788
curl -H "Authorization: Bearer <token>" http://127.0.0.1:8788/health
```

## UI 方案

- **推荐**：WinUI 3 / WPF 前端 + HTTP 客户端 + SSE 订阅。路由见 [README](../README.md#本地-api给其他前端用)。
- 备选：Tauri（Web 前端，牺牲原生手感）。
- 不建议：把 SwiftUI 搬到 Windows（不存在）。

## 与 macOS 的行为差异

| 场景 | macOS | Windows |
|---|---|---|
| 工具命令 | `bash -lc` | PowerShell |
| 剪贴板 | `NSPasteboard` | WinRT `Clipboard` |
| 保存文件 | `NSSavePanel` | `IFileSaveDialog` |
| 材质 | `NSVisualEffectView` | Mica / Acrylic |
| MITM | SSLContext + 临时 keychain | Schannel（待做） |
