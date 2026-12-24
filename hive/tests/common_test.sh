#!/bin/bash
set -u
source "$(dirname "$0")/helper.sh" || exit 1
umask 077
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
source "$root/lib/common.sh" || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
# 中文环境下，系统自带的 Bash 会把紧跟变量名的全角字符也当成名字，必须写成 ${name}。
if LC_ALL=C grep -nE '\$[A-Za-z_][A-Za-z_0-9]*[^[:print:][:space:]]' "$root"/bin/hive "$root"/*.sh \
    "$root"/{lib,build,tests,tests/real}/*.sh "$root"/../scripts/*.sh; then
    fail "变量名后面直接跟了中文或全角符号"
fi
(
    unset HIVE_LANG
    defaults() { printf '(\n    "%s",\n    "%s"\n)\n' "$mock_first" "$mock_second"; }
    mock_first=zh-Hans-CN mock_second=en-US
    [ "$(hive_text 中文 English)" = 中文 ] || fail "AppleLanguages 首项是中文"
    mock_first=fr-FR mock_second=zh-Hans-CN
    [ "$(hive_text 中文 English)" = English ] || fail "AppleLanguages 首项决定语言"
    [ "$(HIVE_LANG=zh hive_text 中文 English)" = 中文 ] || fail "强制中文"
    [ "$(hive_text 中文)" = 中文 ] || fail "没有英文时显示中文"
    defaults() { return 1; }
    [ "$(hive_text 中文 English)" = 中文 ] || fail "读不到语言时显示中文"
    [ "$(HIVE_LANG=en hive_text 中文 English)" = English ] || fail "强制英文"
) || exit 1
export HOME="$tmp/queen home"
unset HIVE_HOME HIVE_SSH_SHIM
[ "$(hive_home)" = "$HOME/.hive" ] || fail "默认目录"
export HIVE_HOME="$tmp/hive's home"
mkdir -p "$HIVE_HOME/workers" "$tmp/bin" "$HOME/.hive/bin" || exit 1
if hive_stage "$HIVE_HOME" </dev/null 2>"$tmp/error"; then fail "接受了空包"; fi
[ -z "$(find "$HIVE_HOME" -name '.upgrade.*')" ] || fail "无效安装包留下暂存目录"
cleanup_file="$HIVE_HOME/待清理 ' *"
touch "$cleanup_file" || exit 1
( hive_on_exit unlink "$cleanup_file"; exit 1 )
[ ! -e "$cleanup_file" ] || fail "退出时未清理特殊路径"
[ "$(hive_home)" = "$HIVE_HOME" ] || fail "自定义目录"
lock="$HIVE_HOME/test.lock.d"
mkdir "$lock" && touch "$lock/99999999" || exit 1
# 多个进程同时尝试回收同一把旧锁，持有者统一指定为仍在运行的测试主进程。
for ((i=0; i<8; i++)); do
    ( hive_lock "$lock" && echo acquired >>"$tmp/acquired" ) &
done
wait
[ "$(cat "$tmp/acquired")" = acquired ] || fail "回收旧锁后未能互斥"
if (hive_lock "$lock"); then fail "活跃进程持锁却能再次取得锁"; fi
hive_unlock "$lock" && [ ! -d "$lock" ] || fail "释放锁"
mkdir "$lock" && perl -e 'exit !utime(time - 30, time - 30, $ARGV[0])' "$lock" || exit 1
if (hive_lock "$lock"); then fail "刚建的空锁可能还没登记持有者"; fi
rmdir "$lock" || exit 1
say "通过：并发回收旧锁、互斥和释放"
if (load_config) 2>"$tmp/error"; then fail "没有配置也通过了"; fi
grep -q '设置主力电脑' "$tmp/error" || fail "缺少初始化提示"
printf 'HIVE_ROLE=queen\n' >"$HIVE_HOME/config" || exit 1
load_config
[ "$HIVE_ROLE" = queen ] || fail "读配置"
printf 'HOST=hive-a\nUSER=worker-a\nOS=darwin\nARCH=arm64\n' >"$HIVE_HOME/workers/a.conf" || exit 1
worker_conf a
[ "$HOST $USER $OS $ARCH" = 'hive-a worker-a darwin arm64' ] || fail "工蜂配置"
if (worker_conf ../a) 2>/dev/null; then fail "接受了目录穿越"; fi
for name in a a- 1234 1234567890abcdef; do valid_name "$name" || fail "$name"; done
for name in '' -a 'a/b' 'a b' A a_ 1234567890abcdefg '工蜂'; do
    if valid_name "$name"; then fail "接受了无效名字 $name"; fi
done
case $(now_iso) in ????-??-??T??:??:??Z) ;; *) fail "时间格式" ;; esac
printf '%s\n' '{"Peer":{"nodekey:abc":{"Online":true,"TailscaleIPs":["100.x.y.z"]}}}' >"$tmp/status"
[ "$(json_get "$tmp/status" Peer)" = nodekey:abc ] &&
    [ "$(json_get "$tmp/status" Peer.nodekey:abc.TailscaleIPs.0)" = 100.x.y.z ] &&
    [ "$(json_get "$tmp/status" Peer.nodekey:abc.Online)" = true ] || fail "设备 JSON"
if json_get "$tmp/status" missing >"$tmp/out"; then fail "不存在的键"; fi
[ ! -s "$tmp/out" ] || fail "错误混入 JSON 返回值"

cat >"$tmp/bin/ssh" <<'SH'
#!/bin/bash
set -u
printf '<%s>\n' "$@"
SH
cp "$tmp/bin/ssh" "$tmp/bin/tailscale" || exit 1
chmod +x "$tmp/bin/"* || exit 1
export PATH="$tmp/bin:$PATH"
[ "$(tailscale_cli)" = "$tmp/bin/tailscale" ] || fail "查找命令"
[ "$(hive_ssh a 'echo test')" = "$(printf '<%s>\n' -E "$HIVE_HOME/connection.log" -T -F "$HIVE_HOME/ssh_config" -o BatchMode=yes hive-a -- 'echo test')" ] || fail "SSH 参数"

export HIVE_SSH_SHIM="$tmp/shim"
cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
set -u
[ "$#" = 2 ] && [ "$1" = a ] || exit 1
exec bash -c "$2"
SH
cat >"$HOME/.hive/bin/hive" <<'SH'
#!/bin/bash
set -u
printf '<%s>\n' "$@"
cat
SH
chmod +x "$HIVE_SSH_SHIM" "$HOME/.hive/bin/hive" || exit 1
[ "$(printf 'hello' | hive_ssh_stdin a cat)" = hello ] || fail "标准输入"
arg="a'b \"c\"; "'$(exit 1) *'$'\n尾行\n'
actual=$(printf 'stdin' | remote_hive a receive "$arg" '') || fail "远程执行"
expected=$(printf '<%s>\n' _worker receive "$arg" ''; printf 'stdin')
[ "$actual" = "$expected" ] || fail "特殊字符转义"
say "通过：公共函数、参数校验、JSON、SSH 参数和标准输入"

ln -s "$root/bin/hive" "$tmp/bin/absolute" && ln -s absolute "$tmp/bin/relative" || exit 1
for entry in absolute relative; do
    "$tmp/bin/$entry" help >"$tmp/out" && contains "$tmp/out" 'hive <命令>' || fail "链接入口不可用"
done
if "$root/bin/hive" status a b >"$tmp/out" 2>&1; then fail "入口丢掉了命令参数"; fi
contains "$tmp/out" '请一次只指定一台'

# 只测试 Windows Bash 对路径和窗口结果的处理。PowerShell 用替身。
(
    source "$root/lib/windows.sh" || exit 1
    export PROGRAMFILES="$tmp/Program Files" LOCALAPPDATA="$tmp/local"
    cygpath() { printf '%s\n' "${@: -1}"; }
    mkdir -p "$PROGRAMFILES/Tailscale" "$PROGRAMFILES/Orca" || exit 1
    cp "$tmp/bin/tailscale" "$PROGRAMFILES/Tailscale/tailscale.exe" && touch "$PROGRAMFILES/Orca/Orca.exe" || exit 1
    [ "$(tailscale_cli)" = "$PROGRAMFILES/Tailscale/tailscale.exe" ] || fail "找不到 Windows 连接程序"
    [ "$(orca_resources)" = "$PROGRAMFILES/Orca/resources" ] || fail "找不到按默认位置安装的 Orca"
    asset() { [ "$1" = codex-win-x86_64 ] && version=1.2.3; }
    [ "$(worker_codex_path)" = "$HIVE_HOME/opt/codex/1.2.3/bin" ] || fail "工蜂找不到已装的 Codex"
    _win_ps() {
        case $1 in
            *'Start-Process -ErrorAction Stop explorer.exe'*) return 0 ;;
            *'Get-Clipboard -Raw'*) printf 'ok\r\n' ;;
            *'$f.CancelButton = $no'*) printf 'no\r\n' ;;
            *) return 1 ;;
        esac
    }
    hive_copy $'甲\r\n乙' || fail "应读回完整的 Windows 剪贴板内容"
    hive_open_folder "$HOME" || fail "Windows 打开文件夹时没有检查错误"
    hive_dialog 窗口 确认 提示
    [ "$?" = 1 ] || fail "Windows 取消时应返回取消"
) || exit 1
