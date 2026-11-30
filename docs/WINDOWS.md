# Windows 落地验证

目标：在 Windows 上跑通**引擎 + CLI + 本地 API**（`nova.exe`），UI 由 WinUI 3 / Tauri 另做，通过 HTTP 接同一套能力。

## 前置

| 组件 | 说明 |
|---|---|
| Swift for Windows | swift.org 官方安装包（Swift 6.x），自带 Foundation |
| Visual Studio Build Tools 2022 | 勾选「使用 C++ 的桌面开发」+ Windows 10/11 SDK |
| Git for Windows | 拉源码 |

官方安装包的 `+Asserts` 工具链不带 `usr\lib\swift\windows`。SwiftPM 编译清单时不会带上 `SDKROOT`，于是报 `unable to load standard library for target 'x86_64-unknown-windows-msvc'`。装完后运行一次：

```powershell
powershell -File packaging\windows\setup-swift.ps1
```

它把 Platform SDK 里的标准库接到工具链目录（目录联接，不需要管理员）。CI 用同一个脚本。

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
swift build -c release --product NovaSelfTest
.build\release\nova.exe status
.build\release\nova.exe run --goal "对 https://example.com 做被动指纹" --rounds 3
.build\release\nova.exe serve --port 8788
```

Swift 6.4 的 Windows 构建一次只接受最后一个 `--product`，所以 `nova` 和 `NovaSelfTest` 要分开编。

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

2. **Winsock 监听器 + 上游连接**：`WSAStartup` 进程内只调用一次；监听成功后用 `getsockname` 读回端口（自检把服务绑在端口 0）；`recv`/`send` 使用 WinSDK 要求的 `CChar` 缓冲区；上游 `connect` 在 `ProxyServer` 里 `import WinSDK`。这些分支只能在 Windows 上编译，由 `.github/workflows/ci.yml` 与 `release.yml` 的 `windows-latest` 作业验证。

   **模拟检查的结论**：尝试用 `-D NOVA_WIN_SIM` 在 macOS 上强制编译 Winsock 分支（配 `docs/winstub/WinSDK.swift` 的 type-only stub），失败于 Foundation 在 macOS 隐式 re-export Darwin —— `socket`、`sockaddr_in`、`sockaddr` 与 stub 同名符号歧义，无法等价隔离。
   因此 **Winsock 分支只能靠真实 Windows 编译验证**；`docs/winstub/WinSDK.swift` 保留为 API 形状对照表（不是构建产物）。

   模拟过程中已修掉两个真实问题：
   - `inet_addr("127.0.0.1")` / `getaddrinfo(host, port, …)` 直接传 Swift `String` 在真实 WinSDK 上编译不过，已改为 `withCString` 包裹。
   - Windows 分支的 `connect` 原本直接 `return nil`（代理透传在 Windows 上不可用），已补 `getaddrinfo` + `socket` + `connect` + `closesocket` 循环。

3. **控制台编码**：已在 `ShellService.arguments` 里、权限检查之后，给 PowerShell 加上 UTF-8 输出前缀。闸门看到的仍是原始命令。

4. **路径长度**：Windows 默认 260 字符；工作区路径较长时可能失败，建议启用长路径策略或在 `Paths` 里缩短目录名。

5. **WAL 残留**：打开数据库后执行 `PRAGMA wal_checkpoint(PASSIVE)`。不用 `TRUNCATE`，避免和同时打开同一文件的 CLI / 界面抢锁。

6. **MCP stdio**：Windows 没有 `poll` 和 `FileHandle.fileDescriptor`。客户端用管道的 readability 回调读 JSON-RPC，`command` 必须是可执行文件路径，不再经过 `/usr/bin/env`。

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

SwiftUI 不能搬到 Windows。这一轮的可用界面是 `nova serve` 附带的本机操作台：

- 只监听 `127.0.0.1`。
- `GET /` 与 `GET /console` 是不含数据的静态页面，用来粘贴 token。
- `/health`、`/api/*` 仍然每个请求都要 Bearer token。
- 页面可以看状态、任务、发现、覆盖、报告，并对待审批选择允许或拒绝。创建任务默认不立即运行。
- 没有请求重放编辑器，也不新增扫描规则。

WinUI 3 / WPF 仍可以按 [README](../README.md#本地-api给其他前端用) 的路由另做。不建议为了统一而把 macOS 的 SwiftUI 换成网页。

## 安装包

`packaging/windows/package.ps1` 在已配置的 VS 开发者命令行里编译 `nova.exe`，把 Swift 运行时 DLL 放在可执行文件旁边，再用 WiX 5 打出 `build/ARTEXNova-<version>-windows-x64.msi`。
安装位置是 `C:\Program Files\ARTEX Nova\`。目标机器不必另外安装 Swift。开始菜单有「ARTEX Nova Console」（`nova.exe serve`）。
macOS 对应物是 `scripts/package_dmg.sh` 产出的 ad-hoc 签名 `.app` 与 `.dmg`。
推送 `vX.Y.Z` 标签时，`.github/workflows/release.yml` 在 `macos-15` 与 `windows-latest` 上构建这两个安装包，并在两边都成功后上传到 GitHub Release。

## 与 macOS 的行为差异

| 场景 | macOS | Windows |
|---|---|---|
| 工具命令 | `bash -lc` | PowerShell |
| 剪贴板 | `NSPasteboard` | WinRT `Clipboard` |
| 保存文件 | `NSSavePanel` | `IFileSaveDialog` |
| 材质 | `NSVisualEffectView` | Mica / Acrylic |
| MITM | SSLContext + 临时 keychain | Schannel（待做） |
