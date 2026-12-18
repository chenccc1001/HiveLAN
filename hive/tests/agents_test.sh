#!/bin/bash
# 只在临时 HOME 里跑。SSH、下载、Codex、浏览器都用替身。
set -u
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -r "$tmp"' EXIT
export HOME="$tmp/queen" HIVE_HOME="$tmp/queen/.hive" CODEX_HOME="$tmp/codex-home"
export WORKER="$tmp/worker" HIVE_SSH_SHIM="$tmp/bin/ssh-shim" PATH="$tmp/bin:/usr/bin:/bin"
mkdir -p "$HOME" "$WORKER/.hive/bin" "$tmp/bin" "$CODEX_HOME" || exit 1
cp "$root/lib/common.sh" "$root/lib/worker_agents.sh" "$WORKER/.hive/" || exit 1
source "$root/lib/agents.sh" || exit 1

say() { echo "$1"; }
warn() { echo "$1" >&2; }
die() { warn "$1"; exit 1; }
valid_name() { [ "$1" = a ]; }
hive_ssh() { "$HIVE_SSH_SHIM" "$1" "$2"; }
remote_hive() { hive_ssh "$1" "~/.hive/bin/hive _worker '$2'"; }
expect() { [ "$1" = "$2" ] || die "预期 $1，得到 $2"; }

cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
set -u
[ "$1" = a ] && [ ! -e "$WORKER/offline" ] || exit 255
export HOME="$WORKER" HIVE_HOME="$WORKER/.hive"
exec /bin/bash -c "$2"
SH
cat >"$WORKER/.hive/bin/hive" <<'SH'
#!/bin/bash
set -u
source "$HIVE_HOME/common.sh" || exit 1
source "$HIVE_HOME/worker_agents.sh" || exit 1
[ "$1" = _worker ] || exit 1
case "$2" in
    codex-status) worker_codex_status ;;
    codex-install) worker_codex_install ;;
    codex-login-start)
        if [ -e "$HOME/forge" ]; then
            echo "https://auth.openai.com.invalid/codex/device XXXX-XXXXX"
        else
            worker_codex_login_start
        fi ;;
    codex-login-poll) worker_codex_login_poll ;;
    *) exit 1 ;;
esac
SH
cat >"$tmp/bin/open" <<'SH'
#!/bin/bash
set -u
echo "$1" >>"$HOME/browser"
SH
cat >"$tmp/bin/uname" <<'SH'
#!/bin/bash
set -u
case "$1" in
    -s) echo Darwin ;;
    -m) echo "${ARCH_TEST:-arm64}" ;;
esac
SH
cat >"$tmp/bin/curl" <<'SH'
#!/bin/bash
set -u
while [ "$1" != -o ]; do shift; done
echo "$3" >>"$HOME/downloads"
[ ! -e "$HOME/no-network" ] || exit 22
case "$3" in
    https://api.github.com/repos/openai/codex/releases/latest)
        hash=$(shasum -a 256 "$HOME/archive") || exit 1
        if [ -e "$HOME/bad" ]; then hash=$(printf '%064d' 0); fi
        printf '{"tag_name":"rust-v1.2.3","assets":[{"name":"other"},{"name":"%s.tar.gz","digest":"sha256:%s"}]}' "$BIN" "${hash%% *}" >"$2" ;;
    "https://github.com/openai/codex/releases/download/rust-v1.2.3/$BIN.tar.gz")
        cp "$HOME/archive" "$2" ;;
    *) exit 1 ;;
esac
SH
printf '#!/bin/bash\nexit 64\n' >"$tmp/bin/lockf"
chmod +x "$tmp/bin/"* "$WORKER/.hive/bin/hive" || exit 1

cat >"$WORKER/fake" <<'SH'
#!/bin/bash
set -u
case "$*" in
    "login status")
        if [ -e "$HOME/logged" ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
        echo 'Not logged in' >&2; exit 1 ;;
    "login --device-auth")
        echo start >>"$HOME/starts"
        url=https://auth.openai.com/codex/device
        if [ -e "$HOME/badurl" ]; then url=http://auth.openai.com/codex/device; fi
        printf '   \033[94m%s\033[0m\r\n   \033[94mXXXX-XXXXX\033[0m\n' "$url" >&2
        if [ -e "$HOME/badurl" ]; then exit 1; fi
        sleep 2
        if [ -e "$HOME/fail" ]; then exit 1; fi
        touch "$HOME/logged" ;;
    *) exit 1 ;;
esac
SH

expect not_installed "$(agents_status a)"
touch "$WORKER/offline"
expect offline "$(agents_status a)"
unlink "$WORKER/offline"
touch "$WORKER/no-network"
if (agents_install a) >"$tmp/error" 2>&1; then die "断网却继续安装"; fi
grep -q '无法查询 Codex 版本' "$tmp/error" || die "下载错误提示缺失"
if grep -q 'unbound variable' "$tmp/error" || compgen -G "$WORKER/.local/bin/.codex.*"; then
    die "下载失败后未正确清理临时目录"
fi
unlink "$WORKER/no-network"
echo "通过：下载失败清理临时目录"
for arch in aarch64 x86_64; do
    export BIN="codex-$arch-apple-darwin" ARCH_TEST="$arch"
    if [ "$arch" = aarch64 ]; then ARCH_TEST=arm64; fi
    cp "$WORKER/fake" "$WORKER/$BIN" && tar -czf "$WORKER/archive" -C "$WORKER" "$BIN" || exit 1
    touch "$WORKER/bad"
    if (agents_install a) >"$tmp/error" 2>&1; then die "校验失败却继续安装"; fi
    grep -q 校验失败 "$tmp/error" && [ ! -e "$WORKER/.local/bin/codex" ] || die "校验失败处理异常"
    unlink "$WORKER/bad"
    agents_install a || die "安装失败"
    [ -x "$WORKER/.local/bin/codex" ] || die "安装位置错误"
    if [ "$arch" = aarch64 ]; then unlink "$WORKER/.local/bin/codex"; fi
done
before=$(cat "$WORKER/downloads")
agents_install a || exit 1
expect "$before" "$(cat "$WORKER/downloads")"
expect not_logged_in "$(agents_status a)"
echo "通过：两种架构安装、校验失败、已安装跳过、离线与未登录状态"

# 这里只验证何时把工蜂交给 Orca，具体连接资料由 Orca 测试核对。
orca_hint() { echo "$1" >>"$tmp/hints"; }
touch "$WORKER/forge"
if (cmd_login a) >"$tmp/error" 2>&1; then die "蜂王接受了假网址"; fi
unlink "$WORKER/forge"
touch "$WORKER/badurl"
if remote_hive a codex-login-start >"$tmp/error" 2>&1; then die "工蜂接受了 HTTP 网址"; fi
unlink "$WORKER/badurl"
[ ! -e "$HOME/browser" ] || die "打开了假网址"
echo "通过：蜂王和工蜂均拒绝不可信网址"

touch "$WORKER/fail"
mkdir -p "$WORKER/.hive/login/lock.d" && touch "$WORKER/.hive/login/lock.d/99999999" || exit 1
expect "https://auth.openai.com/codex/device XXXX-XXXXX" "$(remote_hive a codex-login-start)"
[ ! -e "$WORKER/.hive/login/output" ] || die "转发后仍保留临时验证码"
expect pending "$(remote_hive a codex-login-poll)"
expect busy "$(remote_hive a codex-login-start)"
sleep 4
expect failed "$(remote_hive a codex-login-poll)"
unlink "$WORKER/fail"
echo "通过：后台等待、重复登录互斥、失败后释放锁"

cmd_login a >"$tmp/login" || die "登录失败"
awk '/设备代码登录/ {ready=1} /XXXX-XXXXX/ {if (!ready || $0!="XXXX-XXXXX") exit 1; count++}
    END {if (count!=1) exit 1}' "$tmp/login" || die "开关提示须在独行验证码之前"
grep -q '已登录，正在帮你接到 Orca' "$tmp/login" || die "未提示登录结果"
expect a "$(cat "$tmp/hints")"
expect logged_in "$(agents_status a)"
cmd_login a >"$tmp/again" || exit 1
if grep -Eq 'XXXX-XXXXX|设备代码登录' "$tmp/again"; then die "已登录却又提示授权"; fi
expect "$(printf 'a\na')" "$(cat "$tmp/hints")"
expect https://auth.openai.com/codex/device "$(cat "$HOME/browser")"
expect 3 "$(grep -c start "$WORKER/starts")"
echo "通过：设备码转发、蜂王打开浏览器、轮询成功、已登录跳过"

# 推进蜂王的计时器，避免真实等待 15 分钟。
for result in pending failed offline; do
    if (
        remote_hive() {
            case "$2" in
                codex-status) echo not_logged_in ;;
                codex-login-start) echo "https://auth.openai.com/codex/device XXXX-XXXXX" ;;
                codex-login-poll) [ "$result" != offline ] || return 1; echo "$result" ;;
            esac
        }
        sleep() { SECONDS=$((SECONDS + 900)); }
        cmd_login a
    ) >"$tmp/error" 2>&1; then die "登录未完成却返回成功"; fi
    case $result in
        pending) grep -q '已超时.*旧码作废.*重新发起登录' "$tmp/error" || die "未提示超时" ;;
        failed) grep -q '登录失败.*旧码作废.*重新发起登录' "$tmp/error" || die "未提示失败" ;;
        offline) grep -q '连接暂时断了，请先别填码' "$tmp/error" || die "未提示断线" ;;
    esac
    if grep -q 'hive login' "$tmp/error"; then die "提示中不应出现内部命令"; fi
done
expect "$(printf 'a\na')" "$(cat "$tmp/hints")"
echo "通过：失败和超时提示旧码作废，断线暂停填码，均不接入 Orca"
