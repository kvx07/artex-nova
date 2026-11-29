#!/usr/bin/env python3
"""Seed a demo task with a complete execution record (intents, runs, tools, facts,
findings) into a COPY of the app database, so the execution-flow UI can be
inspected and screenshotted without touching the operator's real data.

Usage (never point this at the live database):

    APP="$HOME/Library/Application Support/ARTEXNova"
    sqlite3 "$APP/nova.sqlite" ".backup '/tmp/demo.sqlite'"
    python3 scripts/seed_flow_demo.py /tmp/demo.sqlite
    # swap /tmp/demo.sqlite in as nova.sqlite to inspect, then restore the original

The task it creates is named "样例 · …（执行流演示）" and is safe to delete."""
import json
import sqlite3
import sys
import time

DB = sys.argv[1]
now_ms = int(time.time() * 1000)
T0 = now_ms - 6 * 60 * 1000  # six minutes ago


def at(seconds):
    return T0 + seconds * 1000


db = sqlite3.connect(DB)
db.execute("PRAGMA foreign_keys=ON")

cur = db.execute(
    "INSERT INTO explorations(goal, description, status, round_no, created_at, updated_at) VALUES(?,?,?,?,?,?)",
    ("对 https://example.com 做被动指纹：响应头、TLS 证书、常见路径暴露面，产出可验证的资产与事实。",
     "执行流演示数据", "open", 2, T0, T0 + 400_000),
)
EXP = cur.lastrowid

cur = db.execute(
    """INSERT INTO tasks(name, description, goal, status, paused, queued, exploration_id, llm_profile_id,
                         token_budget, turn_budget, tokens_used, turns_used, created_at, started_at, finished_at)
       VALUES(?,?,?,?,0,0,?,2,200000,40,18420,2,?,?,?)""",
    ("样例 · example.com 被动指纹（执行流演示）",
     "内置演示数据：只做只读侦察。可随时删除，不影响其它任务。",
     "对 https://example.com 做被动指纹：响应头、TLS 证书、常见路径暴露面，产出可验证的资产与事实。",
     "done", EXP, at(0), at(0), at(372)),
)
TASK = cur.lastrowid


def node(kind, state, title, body="", payload=None, priority=0, origin=None, owner=None,
         blocked=None, created=0, completed=None):
    cur = db.execute(
        """INSERT INTO exploration_nodes(exploration_id, kind, state, title, body, payload, priority,
                                          origin, owner, blocked_reason, created_at, updated_at, completed_at)
           VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)""",
        (EXP, kind, state, title, body, json.dumps(payload or {}, ensure_ascii=False), priority,
         origin, owner, blocked, at(created), at(completed or created),
         at(completed) if completed is not None else None),
    )
    return cur.lastrowid


def edge(src, dst, rel, created=0):
    db.execute(
        "INSERT OR IGNORE INTO exploration_edges(exploration_id, src_id, dst_id, rel, created_at) VALUES(?,?,?,?,?)",
        (EXP, src, dst, rel, at(created)),
    )


def activity(kind, title, detail, created, level="info"):
    db.execute(
        "INSERT INTO activity(task_id, kind, level, title, detail, created_at) VALUES(?,?,?,?,?,?)",
        (TASK, kind, level, title, detail, at(created)),
    )


def run(agent, intent, model, status, reasoning, output, prompt_tokens, completion_tokens,
        started, finished, prompt, error=""):
    cur = db.execute(
        """INSERT INTO agent_runs(task_id, intent_id, agent, model, status, prompt, output, reasoning,
                                  prompt_tokens, completion_tokens, started_at, finished_at, error)
           VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)""",
        (TASK, intent, agent, model, status, prompt, output, reasoning,
         prompt_tokens, completion_tokens, at(started), at(finished), error),
    )
    return cur.lastrowid


begin = node("begin", "open", "起点", created=0)
goal = node("goal", "open", "对 example.com 做被动指纹", created=0)

# 1. Response headers
i1 = node("intent", "done", "采集 https://example.com/ 的响应头与状态码（GET / HEAD）",
          "只发只读请求，记录状态行、Server、Content-Type 与跳转链。", {"source": "planner"},
          priority=9, origin="planner", owner="worker-1", created=6, completed=52)
# 2. TLS
i2 = node("intent", "done", "读取 example.com 的 TLS 证书链并提取证书信息",
          "握手取叶子证书：颁发者、有效期、SAN。", {"source": "planner"},
          priority=8, origin="planner", owner="worker-2", created=6, completed=68)
# 3. Paths
i3 = node("intent", "done", "枚举常见敏感路径（robots.txt / .git / .env）",
          "只读 GET，不做目录爆破，命中即停。", {"source": "planner"},
          priority=7, origin="planner", owner="worker-2", created=6, completed=95)
# 4. Blocked
i4 = node("intent", "blocked", "探测 example.com 对非 GET 方法的处理（OPTIONS / PUT）",
          "确认是否允许写方法。", {"source": "planner"},
          priority=6, origin="planner", owner="worker-1", blocked="权限策略拒绝：PUT 为写操作，需人工放行",
          created=6, completed=120)
# 5. Queued
i5 = node("intent", "open", "核对证书透明度记录，确认是否存在同类子域",
          "走 crt.sh 公开日志，只读查询。", {"source": "planner"},
          priority=5, origin="planner", created=130)
for n in (i1, i2, i3, i4, i5):
    edge(goal, n, "spawns", created=6)

# Facts + findings
f1 = node("fact", "confirmed", "GET / 返回 200，Server: ECS (dcb/7F84)",
          "200 OK · content-type: text/html · server: ECS (dcb/7F84) · x-cache: HIT",
          {"confidence": "high", "source": "worker"}, created=20)
f2 = node("fact", "confirmed", "首页 1256 字节，无任何跳转",
          "Content-Length: 1256；响应无 Location 头。", {"confidence": "high", "source": "worker"}, created=24)
f3 = node("fact", "confirmed", "叶子证书由 DigiCert 签发，有效期至 2026-01-28",
          "CN=www.example.org · SAN: example.com, example.net · notAfter 2026-01-28",
          {"confidence": "high", "source": "worker"}, created=44)
f4 = node("fact", "confirmed", "robots.txt 返回 404，未声明任何抓取规则",
          "404 Not Found；.git/config 与 .env 均为 404。", {"confidence": "high", "source": "worker"}, created=78)
for f in (f1, f2, f3, f4):
    edge(goal, f, "yields", created=30)

fn1 = node("finding", "confirmed", "根路径缺少安全响应头（HSTS / CSP / X-Frame-Options）",
           "响应头里没有 HSTS、CSP、X-Frame-Options、X-Content-Type-Options，存在点击劫持与降级风险。",
           {"severity": "medium", "finding_id": "1"}, created=88)
edge(goal, fn1, "proves", created=88)
cur = db.execute(
    """INSERT INTO findings(task_id, node_id, vuln_class, name, severity, summary, evidence, report,
                            worker, asset_ids, status, poe_level, verification_status, verification_note,
                            created_at, evidence_version, report_evidence_version)
       VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0,0)""",
    (TASK, fn1, "misconfig", "根路径缺少安全响应头（HSTS / CSP / X-Frame-Options）", "medium",
     "首页响应未下发任何安全响应头，可被 iframe 嵌入并缺少传输层降级防护。",
     "HTTP/1.1 200 OK\ncontent-type: text/html\nserver: ECS (dcb/7F84)\n(no strict-transport-security)",
     "", "worker", "[]", "confirmed", 2, "verified", "请求/响应已绑定为证据", at(88)),
)
FINDING = cur.lastrowid

edge(i1, f1, "yields", created=20)
edge(i1, f2, "yields", created=24)
edge(i2, f3, "yields", created=44)
edge(i3, f4, "yields", created=78)
edge(i3, fn1, "proves", created=88)

# Activity: claim → tools → write-back, per intent
activity("task", "引擎启动", f"exploration #{EXP}", 0)
activity("planner", "第 1 轮：调用 deepseekv4 / deepseek-flash", "读取探索图，判断是否需要派生新 intent", 3)
activity("planner", "规则规划：派发 5 个初始 intent", "响应头 / TLS / 敏感路径 / 方法探测 / CT 记录", 5)
activity("worker", f"领取 intent #{i1}", "采集 https://example.com/ 的响应头与状态码（GET / HEAD）", 7)
activity("worker", f"领取 intent #{i2}", "读取 example.com 的 TLS 证书链并提取证书信息", 7)

activity("tool", "http_request · 812ms", "GET https://example.com/ → 200 · 1256 bytes", 12)
activity("tool", "http_request · 96ms", "HEAD https://example.com/ → 200", 19)
activity("tool", "record_fact · 4ms", "fact #1 已记录", 21)
activity("tool", "record_fact · 3ms", "fact #2 已记录", 25)

activity("tool", "tls_scan · 1430ms", "TLS 1.3 · 叶子证书 CN=www.example.org · DigiCert", 34)
activity("tool", "record_fact · 4ms", "fact #3 已记录", 45)

activity("tool", "http_request · 118ms", "GET https://example.com/robots.txt → 404", 60)
activity("tool", "http_request · 104ms", "GET https://example.com/.git/config → 404", 66)
activity("tool", "http_request · 98ms", "GET https://example.com/.env → 404", 71)
activity("tool", "record_fact · 3ms", "fact #4 已记录", 79)
activity("tool", "record_finding · 9ms", "finding #1 已记录（中危）", 89)

activity("worker", f"领取 intent #{i4}", "探测 example.com 对非 GET 方法的处理（OPTIONS / PUT）", 96)
activity("tool", "权限拒绝", "PUT https://example.com/ 为写操作，需要放行", 101, level="warn")
activity("planner", "第 2 轮：调用 deepseekv4 / deepseek-flash", "读取探索图，判断是否需要派生新 intent", 300)
activity("task", "任务收尾", "共 2 轮", 372)

# Agent runs
run("planner", None, "deepseek-flash", "done",
    "\n".join([
        "Round 2. The graph has 5 intents: 3 done with facts, 1 blocked on a write-method probe,",
        "1 still open (crt.sh lookups).",
        "",
        "Goal check: the goal asks for passive fingerprinting — headers, TLS, exposed paths.",
        "All three are now covered by facts #1-#4, and the missing security headers are recorded",
        "as finding #1 with a verified request/response binding.",
        "",
        "Should I dispatch more intents?",
        "- Subdomain enumeration would be active, not passive, and needs an out-of-scope agent.",
        "- crt.sh is public logs, so the open intent #5 is still fair game and only read-only.",
        "- The blocked intent #4 is a policy decision, not an information gap; re-running it after",
        "  an approval would not change the fingerprint.",
        "",
        "So no new intents this round. The one remaining open intent can finish on its own,",
        "and the goal node already has enough evidence to be marked met.",
    ]),
    "第 2 轮结束：不再派生新 intent。\n"
    "已覆盖：响应头、TLS 证书、敏感路径。\n"
    "未覆盖：crt.sh 子域枚举（intent #5 仍在队列）。\n"
    "结论：目标已可由现有证据证明，建议标记 met。",
    4820, 612, 300, 352, "第 2 轮规划。先用 graph_overview 读取当前图，再决定下一步。")

run("worker", i1, "deepseek-flash", "done",
    "\n".join([
        "先确认根路径的可观测面：状态码、Server 头、Content-Length、跳转链。",
        "计划：GET / 拿完整响应头 → HEAD 复核无 body 差异 → 各写回一条 fact。",
        "",
        "1) GET https://example.com/ → 200 OK",
        "   server: ECS (dcb/7F84)",
        "   content-type: text/html",
        "   content-length: 1256",
        "   x-cache: HIT，无 Location 头，说明没有跳转。",
        "",
        "2) HEAD https://example.com/ → 200，Content-Length 仍是 1256。",
        "   两条路径一致，说明服务端没有按方法分流。",
        "",
        "3) 响应里没有任何安全响应头：没有 HSTS、CSP、X-Frame-Options、",
        "   X-Content-Type-Options。这一点是配置结论而不是单个事实，",
        "   单独交给 record_finding，避免和事实混在一起。",
        "",
        "写回：fact（200 + 头信息）、fact（长度与无跳转）。",
    ]),
    "GET https://example.com/ → 200 OK\n"
    "  server: ECS (dcb/7F84)\n  content-type: text/html\n  content-length: 1256\n"
    "HEAD https://example.com/ → 200 OK（无 body）\n"
    "写回 fact #1、#2。",
    3104, 486, 8, 26, "执行 intent #1。先看需要什么，再调用工具，最后用 record_fact 写回事实。")

run("worker", i2, "deepseek-flash", "done",
    "TLS 握手拿叶子证书。关注颁发者、有效期和 SAN，这三项决定它覆盖哪些主机名。\n"
    "握手成功，TLS 1.3。叶子证书 CN=www.example.org，SAN 含 example.com 与 example.net。\n"
    "有效期到 2026-01-28，还早。写回一条 fact 即可。",
    "TLS 1.3 · 叶子证书 CN=www.example.org\nDigiCert · notAfter 2026-01-28\nSAN: example.com, example.net\n"
    "写回 fact #3。",
    2260, 318, 30, 46, "执行 intent #2。先看需要什么，再调用工具，最后用 record_fact 写回事实。")

run("worker", i3, "deepseek-flash", "done",
    "先试 robots.txt：200 就说明有抓取规则，404 就什么也说明不了。\n"
    "robots.txt 404。.git/config 404，.env 404。\n"
    "结论：没有路径泄露，但同一个响应里仍然缺安全头，这值得一条 finding。\n"
    "写回 fact #4，并用 record_finding 记录缺失安全头（中危），证据用刚才的响应头。",
    "GET /robots.txt → 404\nGET /.git/config → 404\nGET /.env → 404\n"
    "写回 fact #4；记录 finding #1（中危：缺少 HSTS / CSP / X-Frame-Options）。",
    3520, 520, 55, 92, "执行 intent #3。先看需要什么，再调用工具，最后用 record_fact 写回事实。")

db.commit()
print(f"task={TASK} exploration={EXP} intents={i1},{i2},{i3},{i4},{i5} finding={FINDING}")
db.close()
