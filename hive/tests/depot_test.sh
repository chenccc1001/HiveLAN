#!/bin/bash
# 模拟两个来源多次中断，确认各自的断点不会串用。
set -u
source "$(dirname "$0")/helper.sh" || exit 1
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" HIVE_HOME="$tmp/.hive"
source "$root/lib/common.sh" && source "$root/lib/depot.sh" || exit 1
asset() {
    sha=$(printf 123456 | shasum -a 256)
    sha=${sha%% *}
    part="$HIVE_HOME/cache/$sha.part"
    urls='first second' n=6 label=练习
}
sleep() { /bin/sleep 0.05; }
curl() {
    local bytes=0 flags="$*"
    while [ "$1" != -o ]; do shift; done
    if [ -f "$2" ]; then bytes=$(stat -f %z "$2"); fi
    echo "$3 $bytes" >>"$tmp/log"
    case $mode:$3 in
        trickle:first)
            printf 12 >"$2"
            case $flags in
                *'--speed-time 20 --speed-limit 8192 '*) return 28 ;;
                *) return 18 ;;
            esac ;;
        trickle:second|error_page:second|unreachable:second|http_error:second) printf 123456 >"$2"; return ;;
        error_page:first) printf '<html>错误</html>' >"$2"; return ;;
        unreachable:first) return 7 ;;
        http_error:first) return 22 ;;
        start:first) echo "curl: timeout" >&2; return 28 ;;
        resume:second) printf 3456 >>"$2"; return ;;
        reset:first) if [ "$bytes" = 2 ]; then return 33; fi; printf 123456 >"$2"; return ;;
    esac
    if [ "$bytes" = 0 ]; then printf 1 >>"$2"; else printf 2 >>"$2"; fi
    return 18
}
asset test
mode=start
if depot_get a 2>"$tmp/error"; then fail "中断误报成功"; fi
if grep -q 'curl:' "$tmp/error"; then fail "显示下载诊断"; fi
grep -q 'curl: timeout' "$HIVE_HOME/download.log" || fail "未保留下载诊断"
mode=resume
depot_get a >/dev/null || fail "未优先续传"
[ "$(tail -1 "$tmp/log")" = 'second 2' ] || fail "未从第二个来源的断点继续"
rm -rf "$HIVE_HOME/cache"
mode=both
if depot_get a 2>/dev/null; then fail "中断误报成功"; fi
[ "$(tail -1 "$tmp/log")" = 'second 1' ] || fail "断点串用"
mode=reset
depot_get a >/dev/null || fail "不支持续传时未重试"
[ "$(tail -2 "$tmp/log")" = "$(printf 'first 2\nfirst 0')" ] || fail "断点清理失败"
echo "通过：同源优先续传、不同来源隔离和不支持续传时重试"

# Orca 在询问断点后更新了。已开始的一次传输仍要用原来的清单。
(
    asset() {
        [ ! -e "$tmp/updated" ] || return 1
        version=1.2.3 sha=$SHA node_sha=$SHA part="$HIVE_HOME/cache/$SHA.part" n=6 label=练习
    }
    remote_hive() {
        case $2 in
            offset) touch "$tmp/updated"; echo 0 ;;
            receive) [ "$(cat)" = 123456 ] && echo OK ;;
        esac
    }
    SHA=$sha
    push_asset a node-arm64
) || fail "问完断点又读了一次 Orca，更新后传不了原来那份"
echo "通过：Orca 更新不影响已经开始的传输"

for mode in trickle error_page unreachable http_error; do
    rm -rf "$HIVE_HOME/cache"
    : >"$tmp/log"
    depot_get a test >/dev/null || fail "$mode 时未换源"
    [ "$(cat "$tmp/log")" = "$(printf 'first 0\nsecond 0')" ] || fail "$mode 时没有立即换源"
done
echo "通过：极慢、返回错误页或连不上时立即换源"

# 按 Ctrl-C 只停得掉前台，后台的下载也要跟着停，不然重试时两个下载会写坏同一个文件。
rm -rf "$HIVE_HOME/cache"
cat >"$tmp/slow.sh" <<'SH'
source "$1/lib/common.sh" && source "$1/lib/depot.sh" || exit 1
asset() { sha=$SHA part="$HIVE_HOME/cache/$SHA.part" urls=only n=6 label=练习; }
curl() {
    local i
    while [ "$1" != -o ]; do shift; done
    for ((i=$(stat -f %z "$2" 2>/dev/null || echo 0) + 1; i<=6; i++)); do printf "$i" >>"$2"; /bin/sleep 0.7; done
}
asset test
depot_get a
SH
SHA=$(printf 123456 | shasum -a 256) && SHA=${SHA%% *} || exit 1
export SHA
set -m
/bin/bash "$tmp/slow.sh" "$root" >/dev/null 2>&1 &
pid=$!
for ((i=0; i<200; i++)); do [ ! -s "$(echo "$HIVE_HOME"/cache/*.part)" ] || break; /bin/sleep 0.1; done
kill -INT -- "-$pid"
wait "$pid" 2>/dev/null
set +m
[ ! -e "$HIVE_HOME/cache/$SHA" ] && [ ! -e "$HIVE_HOME/cache/$SHA.lock" ] || fail "没在下载中途停下，或没放开锁"
rm -f "$HIVE_HOME/progress/a"
/bin/bash "$tmp/slow.sh" "$root" >"$tmp/out" 2>&1 || { cat "$tmp/out"; fail "停下后重试写坏了文件"; }
[ "$(cat "$HIVE_HOME/cache/$SHA")" = 123456 ] || fail "重试的内容"
contains "$HIVE_HOME/progress/a" '%。'
echo "通过：Ctrl-C 后下载跟着停，重试接着下"
