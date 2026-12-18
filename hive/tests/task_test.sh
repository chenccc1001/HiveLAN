#!/bin/bash
# 旧派活测试归档在 Git 历史中。这里只检查入口，绝不实际派活。
set -u
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" HIVE_HOME="$tmp/.hive"
mkdir -p "$tmp/bin" "$tmp/lib" || exit 1
cp "$root/bin/hive" "$tmp/bin/" && cp "$root/lib/"*.sh "$tmp/lib/" || exit 1
# 若旧分派还在，即使参数校验失败，返回也会与未知命令不同。
check_removed() {
    local cmd base rc
    "$tmp/bin/hive" "$@" unknown >"$tmp/base" 2>&1
    base=$?
    [ "$base" -ne 0 ] && [ -s "$tmp/base" ] || exit 1
    for cmd in $removed; do
        "$tmp/bin/hive" "$@" "$cmd" >"$tmp/out" 2>&1
        rc=$?
        [ "$rc" = "$base" ] && cmp -s "$tmp/base" "$tmp/out" ||
            { echo "失败：仍能进入旧命令 $* $cmd" >&2; exit 1; }
    done
}
"$tmp/bin/hive" help >"$tmp/help" || exit 1
if grep -Eq '^[[:space:]]*(send|tasks|show|more|fetch)([[:space:]]|$)' "$tmp/help"; then
    echo "失败：帮助仍列出旧派活命令" >&2
    exit 1
fi
removed='send tasks show more fetch'
check_removed
removed='prepare idle start run status resume codex-install'
check_removed _worker
"$tmp/bin/hive" _worker list running || exit 1
echo "通过：旧派活入口已冻结，仍可查询运行情况"
