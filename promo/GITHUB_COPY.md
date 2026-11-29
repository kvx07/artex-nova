# ARTEX Nova · GitHub 上线文案包

海报都在 `promo/posters/out/`：JPG 用于上传，`master/` 里是无损 PNG 母版。
文中 `OWNER` 换成你的 GitHub 用户名或组织名。

---

## 1. 仓库 About

**Description**（英文，GitHub 搜索主要看这段）

> Evidence-first offensive console for macOS. Dual-graph engine, replayable evidence, one-click retest. Native Swift + SQLite, single process, 4.6 MB.

**Description**（中文备选）

> 证据优先的原生 macOS 渗透测试控制台：双图引擎、可回放的证据、一键复测。Swift + SQLite，单进程，4.6 MB。

**Topics**

```
macos swift swiftui sqlite penetration-testing security-tools offensive-security
pentest-tool har mitm-proxy llm-agent evidence red-team
```

**Social preview**：Settings → General → Social preview → 上传 `promo/posters/out/social-preview.jpg`（1280×640，137 KB，满足 GitHub 1 MB 的上限）。

---

## 2. README 顶部（可直接替换现有 README 开头的标题和总览图）

```markdown
<p align="center">
  <img src="promo/posters/out/hero.jpg" alt="ARTEX Nova：证据优先的原生 macOS 渗透测试控制台" width="100%">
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

ARTEX Nova 把 [ARTEX](https://github.com/BaaRai/ARTEX) 的引擎重写成一个原生 macOS 应用：
不需要 Docker，不需要 PostgreSQL，也不用开浏览器。一个进程、一个 SQLite 文件，启动只要几毫秒。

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
```

在原 README 里保留「快速开始」及之后的章节即可，原来的 `![总览](screenshots/dashboard.png)` 可以删掉，头图已经替代它。

---

## 3. Release 说明（v1.0.0）

**标题**：ARTEX Nova 1.0：证据优先的原生 macOS 渗透测试控制台

```markdown
ARTEX Nova 是 ARTEX 的原生 macOS 重写版。引擎的规则保持不变，部署方式从 Go + Next.js + PostgreSQL + Docker
换成一个 4.6 MB 的 .app。

### 这一版能做什么
- **双图引擎**：探索图（goal / intent / fact / finding / hint / digest）和资产图（7 类资产）通过锚点相连，覆盖度实时计算。
- **可回放的证据**：请求和响应完整入库（FTS5 全文搜索）；发现逐字引用命中才升级为 verified（POE 1–3）。
- **一键复测**：重放绑定的请求，给出仍可复现 / 已修复 / 无法确认，新响应自动成为新证据。
- **录制代理与 TLS 终止**：本机 ECDSA 根证书签发域名证书，HTTPS 流量同样入库；支持 HAR 1.2 导入导出（mitmproxy、Charles、DevTools、Burp）。
- **安全闸门**：危险命令硬拒绝，argv 规则拒绝优先，审批 300 秒超时按拒绝处理。
- **模型可选**：支持 OpenAI 兼容、Anthropic、Ollama；没有配置模型时，用规则规划器照样真实发请求、写证据。
- **CLI 与本地 API**：`nova` 命令行和 App 共用同一个数据库；`nova serve` 提供只监听 127.0.0.1 的 HTTP API 与 SSE 事件流。

### 系统要求
macOS 15 或更新版本。

### 安装
下载 `ARTEX-Nova.app.zip`，解压后拖进「应用程序」。当前版本使用 ad-hoc 签名，首次打开时请右键 → 打开。

只能用于你拥有或已获书面授权的目标。
```

---

## 4. 发布动态（短文案）

**X / Twitter（英文）**

> ARTEX Nova is out: an evidence-first offensive console, native on macOS.
> Every finding links back to the exact request that proves it, and one click replays it to check whether it still reproduces.
> Swift + SQLite, one process, 4.6 MB. AGPL-3.0.
> github.com/OWNER/artex-nova

**即刻 / V2EX / 朋友圈（中文）**

> 把一套 Go + Next.js + PostgreSQL + Docker 的渗透测试平台，重写成了一个 4.6 MB 的原生 macOS 应用：ARTEX Nova。
> 它只认证据：每个发现都绑定原始请求和响应，逐字引用命中才算已验证；修没修好，点一下复测就知道。
> 单进程、单个 SQLite 文件，数据不出本机。开源，AGPL-3.0。
> github.com/OWNER/artex-nova

---

## 5. 上传前检查

- [x] **LICENSE**：已加入 AGPL-3.0 官方全文（gnu.org）。
- [x] **`.gitignore`**：已排除 `.build/`（894 MB）、`build/`、`.DS_Store`、`*.sqlite`、`promo/out/*.mp4`。
- [x] **README 头部**：已合进 README.md。
- [ ] **宣传片不要传公开仓库**：`promo/out/nova-promo.mp4` 用的是 Neverlose 宣传片的原配乐，有版权风险；`nova-promo-silent.mp4` 可以放心放进 Release 附件。
- [ ] `screenshots/` 有 40 MB，README 里没引用的截图可以挪走，克隆会快很多。
- [ ] 把文中的 `OWNER` 替换成真实的仓库地址。
