#!/bin/bash
# Windows 落点检查：交叉编译尝试 + vendored SQLite 冒烟。
# 不修改系统；失败时只打印缺口与下一步。
set -u
cd "$(dirname "$0")/.."

echo "== 环境 =="
swift --version 2>&1 | head -2
echo

echo "== 1. vendored SQLite（FTS5）冒烟 =="
cat > /tmp/nova_sqlite_smoke.c <<'EOF'
#include "sqlite3.h"
#include <stdio.h>
int main(void) {
    sqlite3 *db = 0; char *err = 0;
    if (sqlite3_open(":memory:", &db) != SQLITE_OK) return 1;
    int rc = sqlite3_exec(db,
        "CREATE VIRTUAL TABLE t USING fts5(body);"
        "INSERT INTO t(body) VALUES('needle in vendored sqlite');", 0, 0, &err);
    if (rc != SQLITE_OK) { printf("exec failed: %s\n", err ? err : "?"); return 2; }
    sqlite3_stmt *st = 0;
    sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM t WHERE t MATCH 'needle'", -1, &st, 0);
    sqlite3_step(st);
    printf("sqlite=%s fts5_hits=%d\n", sqlite3_libversion(), sqlite3_column_int(st, 0));
    sqlite3_finalize(st); sqlite3_close(db);
    return 0;
}
EOF
if clang -O1 -DSQLITE_ENABLE_FTS5 -DSQLITE_THREADSAFE=1 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_DQS=0 \
    -I Sources/CSQLite/include Sources/CSQLite/sqlite3.c /tmp/nova_sqlite_smoke.c \
    -o /tmp/nova_sqlite_smoke 2>/tmp/nova_sqlite_build.log; then
    /tmp/nova_sqlite_smoke
else
    echo "FAIL: vendored SQLite 编译失败"
    tail -5 /tmp/nova_sqlite_build.log
fi
echo

echo "== 2. Windows 交叉编译（NovaCore + CLI）=="
if swift build --triple x86_64-unknown-windows-msvc --product nova > /tmp/nova_win_build.log 2>&1; then
    echo "OK: Windows 交叉编译成功"
else
    echo "FAIL: 缺少 Windows Swift toolchain / Windows SDK（预期）"
    echo "--- 日志前 12 行 ---"
    head -12 /tmp/nova_win_build.log
    cat <<'TIPS'

需要：
  1) Swift Windows toolchain（swift.org 的 Windows 安装包）
  2) Visual Studio Build Tools（Windows SDK + MSVC）
  3) 在 Windows 上执行：swift build --product nova
NovaCore 已不依赖 AppKit；SQLite 走 vendored amalgamation（Sources/CSQLite）。
参考 docs/PORTABILITY.md。
TIPS
fi
echo

echo "== 3. macOS-only API 依赖（应全部 GUARDED）=="
for f in $(grep -rl "import Security\|import CryptoKit\|import Network" Sources/NovaCore Sources/NovaCLI 2>/dev/null | sort -u); do
    if grep -q "#if canImport(Security)\|#if canImport(Network)" "$f"; then
        echo "  GUARDED   $f"
    else
        echo "  UNGUARDED $f"
    fi
done
echo

echo "== 4. 平台泄漏检查 =="
leaks=$(grep -rn "import AppKit" Sources/NovaCore Sources/NovaCLI Sources/NovaSelfTest | wc -l | tr -d ' ')
echo "NovaCore/CLI/SelfTest 中的 AppKit 引用：${leaks}（应为 0）"
