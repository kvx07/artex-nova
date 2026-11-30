import Foundation

/// Loopback operator page served by `nova serve`.
/// It holds no data of its own: every read and every decision goes through the
/// authenticated API. This is the Windows stand-in for the macOS SwiftUI shell.
public enum OperatorConsole {
    public static let html = """
    <!DOCTYPE html>
    <html lang="zh-CN">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'">
    <title>ARTEX Nova</title>
    <style>
      :root { color-scheme: dark; --bg:#10141c; --card:#1a2130; --line:#2c3648; --text:#e7edf7; --muted:#93a0b8; --accent:#7aa2ff; --bad:#ff8b7a; --ok:#8dcea0; }
      * { box-sizing: border-box; }
      body { margin:0; font:15px/1.45 "Segoe UI", sans-serif; background:var(--bg); color:var(--text); }
      header, main { width:min(1080px, calc(100% - 32px)); margin:0 auto; }
      header { display:flex; justify-content:space-between; gap:16px; align-items:end; padding:28px 0 12px; }
      h1 { font-size:22px; margin:0; font-weight:650; }
      h2 { font-size:16px; margin:0 0 12px; }
      p { color:var(--muted); margin:4px 0 0; }
      .row { display:flex; gap:8px; flex-wrap:wrap; align-items:center; }
      input, button, textarea { font:inherit; color:var(--text); background:#121826; border:1px solid var(--line); border-radius:8px; padding:8px 10px; }
      button { cursor:pointer; background:#243049; }
      button.primary { background:#2d4a86; }
      button.danger { background:#6a3030; }
      .grid { display:grid; grid-template-columns:repeat(4, 1fr); gap:10px; margin:12px 0 18px; }
      .card { background:var(--card); border:1px solid var(--line); border-radius:12px; padding:14px; }
      .stat { font-size:22px; font-weight:650; }
      .label { color:var(--muted); font-size:12px; }
      table { width:100%; border-collapse:collapse; }
      th, td { text-align:left; padding:8px 6px; border-bottom:1px solid var(--line); vertical-align:top; }
      th { color:var(--muted); font-weight:550; font-size:12px; }
      pre { white-space:pre-wrap; background:#0d121b; border-radius:8px; padding:12px; max-height:360px; overflow:auto; }
      .err { color:var(--bad); }
      .ok { color:var(--ok); }
      @media (max-width:800px) { .grid { grid-template-columns:1fr 1fr; } header { flex-direction:column; align-items:start; } }
    </style>
    </head>
    <body>
    <header>
      <div>
        <h1>ARTEX Nova</h1>
        <p>本机控制台。只连接 127.0.0.1，所有数据接口都要 Bearer token。只用于已授权的测试。</p>
      </div>
      <div class="row">
        <input id="token" type="password" placeholder="API token" autocomplete="off" style="width:240px">
        <button id="save" class="primary">连接</button>
        <span id="conn" class="label"></span>
      </div>
    </header>
    <main>
      <section class="grid" id="stats"></section>
      <section class="card" style="margin-bottom:12px">
        <h2>新建任务</h2>
        <div class="row">
          <input id="name" placeholder="名称" style="width:180px">
          <input id="goal" placeholder="目标（只填写你有权测试的范围）" style="flex:1; min-width:220px">
          <label class="label"><input id="run" type="checkbox"> 立即运行</label>
          <button id="create" class="primary">创建</button>
        </div>
        <p id="createMsg"></p>
      </section>
      <section class="card" style="margin-bottom:12px">
        <h2>任务</h2>
        <table><thead><tr><th>ID</th><th>状态</th><th>名称</th><th>预算</th><th></th></tr></thead><tbody id="tasks"></tbody></table>
      </section>
      <section class="card" style="margin-bottom:12px">
        <h2>发现</h2>
        <table><thead><tr><th>ID</th><th>严重度</th><th>状态</th><th>证据</th><th>名称</th></tr></thead><tbody id="findings"></tbody></table>
      </section>
      <section class="card" style="margin-bottom:12px">
        <h2>待审批</h2>
        <p>超时未决视为拒绝。这里的决定与 macOS 界面走同一道闸门。</p>
        <table><thead><tr><th>ID</th><th>工具</th><th>命令</th><th>原因</th><th></th></tr></thead><tbody id="approvals"></tbody></table>
      </section>
      <section class="card" style="margin-bottom:12px">
        <h2>覆盖</h2>
        <table><thead><tr><th>类型</th><th>总数</th><th>已覆盖</th></tr></thead><tbody id="coverage"></tbody></table>
      </section>
      <section class="card" style="margin-bottom:28px">
        <h2>任务报告</h2>
        <div class="row">
          <input id="reportId" placeholder="任务 ID" style="width:120px">
          <button id="reportBtn">读取 Markdown</button>
        </div>
        <pre id="report"></pre>
      </section>
    </main>
    <script>
    const tokenInput = document.getElementById("token");
    tokenInput.value = sessionStorage.getItem("nova-token") || "";
    document.getElementById("save").onclick = () => { sessionStorage.setItem("nova-token", tokenInput.value.trim()); refresh(); };
    document.getElementById("create").onclick = createTask;
    document.getElementById("reportBtn").onclick = loadReport;

    function token() { return (sessionStorage.getItem("nova-token") || "").trim(); }
    async function api(path, options) {
      const headers = Object.assign({ "Authorization": "Bearer " + token() }, (options && options.headers) || {});
      const response = await fetch(path, Object.assign({}, options, { headers }));
      const text = await response.text();
      let body = null;
      try { body = text ? JSON.parse(text) : null; } catch (e) { body = text; }
      if (!response.ok) throw new Error((body && body.error) || (response.status + " " + path));
      return body;
    }
    function cell(text) { const td = document.createElement("td"); td.textContent = text == null ? "" : String(text); return td; }
    function clear(id) { document.getElementById(id).replaceChildren(); }

    async function refresh() {
      const conn = document.getElementById("conn");
      if (!token()) { conn.textContent = "未连接"; conn.className = "label"; return; }
      try {
        const health = await api("/health");
        const status = await api("/api/status");
        conn.textContent = "已连接 · " + health.version + " · " + health.shell;
        conn.className = "ok";
        const stats = document.getElementById("stats");
        stats.replaceChildren();
        for (const pair of [["任务", status.tasks], ["发现", status.findings], ["流量", status.exchanges], ["待审批", status.pending_approvals]]) {
          const card = document.createElement("div");
          card.className = "card";
          const n = document.createElement("div"); n.className = "stat"; n.textContent = String(pair[1]);
          const l = document.createElement("div"); l.className = "label"; l.textContent = pair[0];
          card.append(n, l); stats.append(card);
        }
        const tasks = await api("/api/tasks");
        clear("tasks");
        for (const task of tasks) {
          const tr = document.createElement("tr");
          tr.append(cell(task.id), cell(task.queued ? "queued" : task.status), cell(task.name), cell(task.tokens_used + "/" + task.token_budget));
          const action = document.createElement("td");
          const button = document.createElement("button");
          button.textContent = "报告";
          button.onclick = () => { document.getElementById("reportId").value = task.id; loadReport(); };
          action.append(button); tr.append(action);
          document.getElementById("tasks").append(tr);
        }
        const findings = await api("/api/findings");
        clear("findings");
        for (const finding of findings.slice(0, 40)) {
          const tr = document.createElement("tr");
          tr.append(cell(finding.id), cell(finding.severity), cell(finding.status), cell("POE " + finding.poe), cell(finding.name));
          document.getElementById("findings").append(tr);
        }
        const approvals = await api("/api/approvals");
        clear("approvals");
        for (const item of approvals) {
          const tr = document.createElement("tr");
          tr.append(cell(item.id), cell(item.tool), cell(item.command), cell(item.risk));
          const action = document.createElement("td");
          const allow = document.createElement("button"); allow.textContent = "允许"; allow.className = "primary";
          const deny = document.createElement("button"); deny.textContent = "拒绝"; deny.className = "danger";
          allow.onclick = () => decide(item.id, true);
          deny.onclick = () => decide(item.id, false);
          action.append(allow, document.createTextNode(" "), deny);
          tr.append(action);
          document.getElementById("approvals").append(tr);
        }
        const coverage = await api("/api/coverage");
        clear("coverage");
        for (const row of coverage.by_type || []) {
          const tr = document.createElement("tr");
          tr.append(cell(row.type), cell(row.total), cell(row.covered));
          document.getElementById("coverage").append(tr);
        }
      } catch (error) {
        conn.textContent = error.message;
        conn.className = "err";
      }
    }
    async function createTask() {
      const msg = document.getElementById("createMsg");
      try {
        const task = await api("/api/tasks", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            name: document.getElementById("name").value,
            goal: document.getElementById("goal").value,
            run: document.getElementById("run").checked
          })
        });
        msg.textContent = "已创建任务 #" + task.id;
        msg.className = "ok";
        refresh();
      } catch (error) { msg.textContent = error.message; msg.className = "err"; }
    }
    async function decide(id, approved) {
      await api("/api/approvals/" + id, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ approved: approved })
      });
      refresh();
    }
    async function loadReport() {
      const id = document.getElementById("reportId").value.trim();
      const box = document.getElementById("report");
      if (!id) { box.textContent = ""; return; }
      try {
        const response = await fetch("/api/report/task/" + id, { headers: { "Authorization": "Bearer " + token() } });
        box.textContent = await response.text();
      } catch (error) { box.textContent = error.message; }
    }
    if (token()) refresh();
    </script>
    </body>
    </html>
    """
}
