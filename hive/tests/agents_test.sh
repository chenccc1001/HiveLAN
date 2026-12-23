#!/bin/bash
# 只在临时 HOME 里跑。SSH、下载、Codex、浏览器都用替身。
set -u
source "$(dirname "$0")/helper.sh" || exit 1
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -r "$tmp"' EXIT
export HOME="$tmp/queen" HIVE_HOME="$tmp/queen/.hive" CODEX_HOME="$tmp/codex-home"
export WORKER="$tmp/worker" HIVE_SSH_SHIM="$tmp/bin/ssh-shim" PATH="$tmp/bin:/usr/bin:/bin"
mkdir -p "$HOME" "$WORKER/.hive/bin" "$tmp/bin" "$CODEX_HOME" || exit 1
export QUEEN="$HOME"
mkdir -p "$HIVE_HOME/workers" "$WORKER/.hive/lib"
cp "$root/bin/hive" "$WORKER/.hive/bin/" && cp "$root"/lib/*.sh "$WORKER/.hive/lib/" || exit 1
source "$root/lib/common.sh" && source "$root/lib/agents.sh" || exit 1
HIVE_ROOT=$root
source "$root/lib/enroll.sh" || exit 1
echo worker >"$WORKER/.hive/role"
cp "$root/VERSION" "$WORKER/.hive/" || exit 1
# 用测试小包替换固定的字节数与校验值，保留实际分派、解包和传输流程。
sed -E 's/n=[0-9]+ sha=[0-9a-f]{64}/n=$TEST_N sha=$TEST_SHA/' "$root/lib/depot.sh" >"$WORKER/.hive/lib/depot.sh"
source "$WORKER/.hive/lib/depot.sh"
cat >"$WORKER/.hive/lib/orca.sh" <<'SHIM'
orca_resources() { [ ! -e "$HOME/no-orca" ]; }
orca_node_asset() {
    [ ! -e "$HOME/unsupported" ] || return 1
    version=1.2.3 sha=$NODE_ARCHIVE node_sha=$NODE_BIN
    urls="https://example.invalid/node"
}
worker_orca_node_ready() { [ -f "$HOME/node-$node_sha" ]; }
worker_orca_node_install() { [ "$version" = 1.2.3 ] && cp "$2" "$HOME/node-$node_sha"; }
SHIM
source "$WORKER/.hive/lib/orca.sh"
expect() { [ "$1" = "$2" ] || fail "预期 $1，得到 $2"; }

cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
set -u
[ "$1" = a ] && [ ! -e "$WORKER/offline" ] || exit 255
export HOME="$WORKER" HIVE_HOME="$WORKER/.hive"
case "$2" in
    *codex-login-poll*)
        if [ -e "$HOME/drop-poll" ]; then mv "$HOME/drop-poll" "$HOME/drop-poll-again"; exit 255; fi
        if [ -e "$HOME/drop-poll-again" ]; then rm "$HOME/drop-poll-again"; exit 255; fi ;;
    *codex-login-start*)
        if [ -e "$HOME/drop-start" ]; then
            rm "$HOME/drop-start"
            /bin/bash -c "$2" >"$HOME/lost" || exit 1
            exit 255
        fi
        if [ -e "$HOME/forge" ]; then echo "https://auth.openai.com.invalid/codex/device XXXX-XXXXX"; exit; fi ;;
    *receive*) if [ -e "$HOME/full" ]; then export PATH="$HOME/full:$PATH"; fi
        if [ -e "$HOME/no-ack" ]; then cat >/dev/null; echo INVALID; exit; fi ;;
esac
exec /bin/bash -c "$2"
SH
cat >"$tmp/bin/open" <<'SH'
#!/bin/bash
set -u
[ "$(cat "$HOME/clipboard")" = XXXX-XXXXX ] || exit 1
echo "$1" >>"$HOME/browser"
SH
cat >"$tmp/bin/osascript" <<'SH'
#!/bin/bash
echo "$*" >>"$HOME/dialogs"
case $* in
    *获取验证码*) [ ! -e "$HOME/blocked" ] || exit 1
        if [ -e "$HOME/cancel" ]; then echo 取消; else echo 获取验证码; fi ;;
    *复制并打开授权页*XXXX-XXXXX*)
        if [ -e "$HOME/cancel-copy" ]; then echo 取消; else echo 复制并打开授权页; fi ;;
    *) exit 1 ;;
esac
SH
cat >"$tmp/bin/pbcopy" <<'SH'
#!/bin/bash
[ ! -e "$HOME/copy-fail" ] || exit 1
cat >"$HOME/clipboard"
SH
cat >"$tmp/bin/pbpaste" <<'SH'
#!/bin/bash
cat "$HOME/clipboard"
SH
cat >"$tmp/bin/curl" <<'SH'
#!/bin/bash
set -u
while [ "$1" != -o ]; do shift; done
echo "$3" >>"$HOME/downloads"
[ "$HOME" = "$QUEEN" ] || exit 1
case "$3" in
    *npmmirror*) echo bad >"$2" ;;
    *npmjs.org*)
        [ ! -e "$HOME/full" ] || exit 23
        [ ! -e "$HOME/bad" ] || exit 22
        if [ ! -f "$2" ]; then head -c 9 "$HOME/archive" >"$2"; exit 18; fi
        [ "$(stat -f %z "$2")" = 9 ] || exit 1
        tail -c +10 "$HOME/archive" >>"$2" ;;
    *invalid/node) cp "$HOME/node" "$2" ;;
    *) exit 1 ;;
esac
SH
printf '#!/bin/bash\nexit 64\n' >"$tmp/bin/lockf"
chmod +x "$tmp/bin/"* "$WORKER/.hive/bin/hive" || exit 1

cat >"$WORKER/fake" <<'SH'
#!/bin/bash
set -u
case "$*" in
    --version) echo "codex-cli 0.179.0" ;;
    "login status")
        if [ -e "$HOME/unreadable" ]; then echo 'cannot read credentials' >&2; exit 1; fi
        if [ -e "$HOME/logged" ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
        echo 'Not logged in' >&2; exit 1 ;;
    "login --device-auth")
        echo start >>"$HOME/starts"
        url=https://auth.openai.com/codex/device
        if [ -e "$HOME/badurl" ]; then url=http://auth.openai.com/codex/device; fi
        printf '   \033[94m%s\033[0m\r\n   \033[94mXXXX-XXXXX\033[0m\n' "$url" >&2
        if [ -e "$HOME/badurl" ]; then exit 1; fi
        sleep 4
        if [ -e "$HOME/fail" ]; then exit 1; fi
        touch "$HOME/logged" ;;
    *) exit 1 ;;
esac
SH

expect not_installed "$(agents_status a)"
touch "$WORKER/offline"
expect offline "$(agents_status a)"
unlink "$WORKER/offline"
entry="$WORKER/.local/bin/codex"
dir="$WORKER/.hive/opt/codex/current"
mkdir -p "${entry%/*}"
echo keep >"$entry"
# 下载只读本地小文件，缩短等待替身退出的轮询间隔。
sleep() { /bin/sleep 0.05; }
for arch in arm64 x86_64; do
    echo "ARCH=$arch" >"$HIVE_HOME/workers/a.conf"
    echo OS=darwin >>"$HIVE_HOME/workers/a.conf"
    target="${arch/arm64/aarch64}-apple-darwin"
    src="$tmp/pkg-$arch/package/vendor/$target"
    mkdir -p "$src/bin" "$src/codex-path" || exit 1
    printf '{"version":"0.179.0","target":"%s"}\n' "$target" >"$src/codex-package.json"
    for item in bin/codex bin/codex-code-mode-host codex-path/rg; do
        cp "$WORKER/fake" "$src/$item" && chmod +x "$src/$item" || exit 1
    done
    tar -czf "$HOME/archive" -C "$tmp/pkg-$arch" package || exit 1
    echo "$arch" >"$HOME/node"
    TEST_N=$(stat -f %z "$HOME/archive") && TEST_SHA=$(digest "$HOME/archive") &&
        NODE_ARCHIVE=$(digest "$HOME/node") && NODE_BIN=$(digest "$WORKER/fake") || exit 1
    export TEST_N TEST_SHA NODE_ARCHIVE NODE_BIN
    if [ "$arch" = arm64 ]; then
        touch "$HOME/no-orca" "$WORKER/offline"
        (agents_install a)
        [ "$?" = 2 ] && [ ! -e "$HOME/downloads" ] || fail "没装 Orca 仍下载"
        rm "$HOME/no-orca" "$WORKER/offline"
        (agents_install a) 2>"$tmp/error"
        [ "$?" = 2 ] && [ ! -e "$HOME/downloads" ] || fail "工蜂上有别的 Codex，应当先说明，不下载也不传"
        contains "$tmp/error" 'mv -n ~/.local/bin/codex ~/.local/bin/codex-old'
        expect keep "$(cat "$entry")"
        echo earlier >"$entry-old"
        (agents_install a) 2>"$tmp/error"
        [ "$?" = 2 ] || fail "已有备份时仍安装"
        move=$(sed -n 's/.*运行 \(mv .*\) ，再告诉.*/\1/p' "$tmp/error")
        [ -n "$move" ] && HOME="$WORKER" /bin/bash -c "$move" || fail "不能按提示改名"
        expect earlier "$(cat "$entry-old")"
        [ ! -e "$entry" ] && grep -qx keep "$entry-old-"* || fail "原来的 Codex 没有另存"
        touch "$HOME/bad"
        if (agents_install a) 2>"$tmp/error"; then fail "坏包通过"; fi
        unlink "$HOME/bad"
        touch "$HOME/full"
        (agents_install a) 2>"$tmp/error"
        [ "$?" = 2 ] && contains "$tmp/error" '主力电脑存不下文件' || fail "主力电脑磁盘满时没说清楚"
        unlink "$HOME/full"
        # 工蜂存到一半，或解开时磁盘满了。
        for step in cat tar; do
            mkdir "$WORKER/full" && printf '#!/bin/bash\necho "No space left on device" >&2\nexit 1\n' >"$WORKER/full/$step" &&
                chmod +x "$WORKER/full/$step" || exit 1
            (agents_install a) 2>"$tmp/error"
            [ "$?" = 2 ] && contains "$tmp/error" '工蜂存不下文件' && [ ! -e "$entry" ] || fail "工蜂磁盘满时没说清楚 $step"
            rm -r "$WORKER/full"
        done
        touch "$WORKER/no-ack"
        if (agents_install a); then fail "错误回执通过"; fi
        unlink "$WORKER/no-ack"
        part="$WORKER/.hive/cache/$TEST_SHA.part"
        rm -f "$part"
        if head -c "$TEST_N" /dev/zero | remote_hive a receive codex-arm64 0.179.0 "$TEST_SHA" - 0 "$TEST_N" 2>"$tmp/error" >"$tmp/log"; then
            fail "损坏的整包通过"
        fi
        [ ! -e "$part" ] || fail "损坏的整包未清除"
        { head -c 20 "$HOME/archive"; /bin/sleep 1.6; } |
            remote_hive a receive codex-arm64 0.179.0 "$TEST_SHA" - 0 "$TEST_N" >"$tmp/log" && fail "短包通过"
        [ "$(grep -cx 20 "$tmp/log")" -ge 2 ] || fail "慢速传输中途没有报字节数"
        expect 20 "$(remote_hive a offset codex-arm64 0.179.0 "$TEST_SHA" -)"
        expect 20 "$(remote_hive a offset codex-arm64 0.179.0 "$TEST_SHA" - "$TEST_N")"
        head -c "$((TEST_N+1))" /dev/zero >"$WORKER/.hive/cache/$NODE_ARCHIVE.part"
    else
        head -c "$((TEST_N+1))" /dev/zero >"$WORKER/.hive/cache/$TEST_SHA.part"
    fi
    agents_install a || fail "安装失败"
    [ -L "$entry" ] && [ -L "$dir" ] && [ -x "$entry" ] || fail "链接错误"
    cmp "$HOME/node" "$WORKER/node-$NODE_BIN" || fail "未安装 Orca 所需文件"
    rm "$WORKER/node-$NODE_BIN"
done
touch "$HOME/unsupported"
agents_install a 2>"$tmp/error" && [ -x "$entry" ] && [ ! -e "$WORKER/node-$NODE_BIN" ] || fail "读不懂 Orca 的清单时卡住了接入"
contains "$tmp/error" '不影响接入'
unlink "$HOME/unsupported"
before=$(cat "$HOME/downloads")
for item in bin/codex-code-mode-host codex-path/rg; do
    unlink "$dir/$item" && agents_install a && [ -x "$dir/$item" ] || fail "缺件未补装"
done
agents_install a || exit 1
expect "$before" "$(cat "$HOME/downloads")"
[ ! -e "$WORKER/downloads" ] || fail "工蜂发起下载"
case $(cmd_progress a) in *文件已传完*) ;; *) fail "没有传输进度" ;; esac
mv "$dir" "$dir.saved" && mkdir "$dir" || exit 1
if agents_install a >/dev/null 2>&1; then fail "新入口打不开却报安装成功"; fi
rm -r "$dir" && mv "$dir.saved" "$dir" || exit 1
expect not_logged_in "$(agents_status a)"
unset -f sleep
echo "通过：缺应用就停、清单读不懂只提醒、双架构、坏包换源、保护旧文件、回执、断点续传、补装和缓存"

# 这里只验证何时把工蜂交给 Orca，具体连接资料由 Orca 测试核对。
orca_hint() { echo "$1" >>"$tmp/hints"; }
touch "$WORKER/unreadable"
expect unknown "$(agents_status a)"
if (cmd_login a) >"$tmp/error" 2>&1; then fail "查不清却登录"; fi
contains "$tmp/error" "暂时查不到"
absent "$tmp/error" credentials
expect unknown "$(remote_hive a codex-login-start)"
expect unknown "$(remote_hive a codex-login-poll)"
[ ! -e "$HOME/dialogs" ] && [ ! -e "$WORKER/starts" ] || fail "查不清却弹窗或发码"
rm "$WORKER/unreadable"
for action in blocked cancel; do
    touch "$HOME/$action"
    if (cmd_login a) >"$tmp/error" 2>&1; then fail "没有确认却登录"; fi
    contains "$tmp/error" "https://chatgpt.com/settings/security"
    [ "$action" != blocked ] || contains "$tmp/error" "请在聊天里告诉我，‘设备代码登录’打开了没有"
    [ ! -e "$WORKER/starts" ] || fail "用户没确认就发码"
    rm "$HOME/$action"
done
echo "通过：查不到状态、弹窗失败和取消均不发码"
touch "$WORKER/forge"
if (cmd_login a) >"$tmp/error" 2>&1; then fail "蜂王接受了假网址"; fi
unlink "$WORKER/forge"
touch "$WORKER/badurl"
if remote_hive a codex-login-start >"$tmp/error" 2>&1; then fail "工蜂接受了 HTTP 网址"; fi
unlink "$WORKER/badurl"
[ ! -e "$HOME/browser" ] || fail "打开了假网址"
echo "通过：蜂王和工蜂均拒绝不可信网址"

touch "$WORKER/fail"
mkdir -p "$WORKER/.hive/login/lock.d" && touch "$WORKER/.hive/login/lock.d/99999999" || exit 1
expect "https://auth.openai.com/codex/device XXXX-XXXXX" "$(remote_hive a codex-login-start)"
[ ! -e "$WORKER/.hive/login/output" ] || fail "转发后仍保留临时验证码"
expect pending "$(remote_hive a codex-login-poll)"
expect "https://auth.openai.com/codex/device XXXX-XXXXX" "$(remote_hive a codex-login-start)"
for ((i=0; i<60; i++)); do
    [ -e "$WORKER/.hive/login/code" ] || break
    /bin/sleep 0.1
done
expect failed "$(remote_hive a codex-login-poll)"
[ ! -e "$WORKER/.hive/login/code" ] || fail "登录结束未清理验证码"
unlink "$WORKER/fail"
echo "通过：后台等待、重复登录互斥、失败后释放锁"

rm "$WORKER/.hive/VERSION" && touch "$WORKER/drop-start" "$WORKER/drop-poll" || exit 1
cmd_login a >"$tmp/login" || fail "登录失败"
cmp "$root/VERSION" "$WORKER/.hive/VERSION" || fail "登录前未同步工蜂程序"
expect "https://auth.openai.com/codex/device XXXX-XXXXX" "$(cat "$WORKER/lost")"
[ ! -e "$WORKER/drop-poll" ] && [ ! -e "$WORKER/.hive/login/code" ] || fail "未恢复轮询或未清理验证码"
awk '/设备代码登录/ {ready=1} /XXXX-XXXXX/ {if (!ready || $0!="XXXX-XXXXX") exit 1; count++}
    END {if (count!=1) exit 1}' "$tmp/login" || fail "开关提示须在独行验证码之前"
grep -q '已登录，正在帮你接到 Orca' "$tmp/login" || fail "未提示登录结果"
expect a "$(cat "$tmp/hints")"
expect logged_in "$(agents_status a)"
expect XXXX-XXXXX "$(cat "$HOME/clipboard")"
contains "$HOME/dialogs" "复制并打开授权页"
contains "$HOME/dialogs" "按 ⌘V 粘贴"
before=$(cat "$HOME/dialogs")
cmd_login a >"$tmp/again" || exit 1
expect "$before" "$(cat "$HOME/dialogs")"
if grep -Eq 'XXXX-XXXXX|设备代码登录' "$tmp/again"; then fail "已登录却又提示授权"; fi
expect "$(printf 'a\na')" "$(cat "$tmp/hints")"
expect https://auth.openai.com/codex/device "$(cat "$HOME/browser")"
expect 3 "$(grep -c start "$WORKER/starts")"
# 助手一次续读可能同时拿到验证码和等待提示，此时复制弹窗已经关闭。
contains "$tmp/login" '正在等待授权'
contains "$root/SKILL.md" '“正在等待授权”时弹窗已关闭'
absent "$root/SKILL.md" '一见验证码就单列'
echo "通过：设备码转发、蜂王打开浏览器、轮询成功、已登录跳过"

# 推进蜂王的计时器，避免真实等待 15 分钟。
for result in cancel pending failed offline copy-fail; do
    [ "$result" != cancel ] || touch "$HOME/cancel-copy"
    [ "$result" != copy-fail ] || touch "$HOME/copy-fail"
    if (
        remote_hive() {
            case "$2" in
                codex-status) echo not_logged_in ;;
                codex-login-start) echo "https://auth.openai.com/codex/device XXXX-XXXXX" ;;
                codex-login-poll)
                    [ "$result" != offline ] || return 1
                    if [ "$result" = pending ] && (( SECONDS >= 1800 )); then echo failed; else echo "$result"; fi ;;
            esac
        }
        sleep() { [ "$result" != pending ] || [ "$1" = 3 ] || fail "等待授权时轮询过快"; SECONDS=$((SECONDS + 900)); }
        cmd_login a
    ) >"$tmp/error" 2>&1; then fail "登录未完成却返回成功"; fi
    case $result in
        cancel)
            contains "$tmp/error" "已暂停登录"
            absent "$tmp/error" "请手动复制"
            absent "$tmp/error" "正在等待授权"
            rm "$HOME/cancel-copy" ;;
        pending) grep -q '已超时.*旧码作废.*重新发起登录' "$tmp/error" || fail "未提示超时" ;;
        failed) grep -q '登录失败.*旧码作废.*重新发起登录' "$tmp/error" || fail "未提示失败" ;;
        offline) grep -q '连接暂时断了，请先别填码' "$tmp/error" || fail "未提示断线" ;;
        copy-fail) contains "$tmp/error" '请手动复制上面的验证码，打开授权页粘贴'; rm "$HOME/copy-fail" ;;
    esac
    if grep -q 'hive login' "$tmp/error"; then fail "提示中不应出现内部命令"; fi
done
before=$(cat "$HOME/browser")
touch "$HOME/copy-fail"
if _login_copy a XXXX-XXXXX; then fail "复制失败未走后备"; fi
expect "$before" "$(cat "$HOME/browser")"
rm "$HOME/copy-fail"
expect "$(printf 'a\na')" "$(cat "$tmp/hints")"
echo "通过：失败和超时提示旧码作废，断线暂停填码，均不接入 Orca"


# 用真正的工蜂登录锁模拟两端计时差。蜂王先超时，但工蜂仍在运行。
rm "$WORKER/logged" || exit 1
touch "$WORKER/fail"
if (
    sleep() { SECONDS=$((SECONDS + 900)); /bin/sleep 1; }
    cmd_login a
) >"$tmp/timeout" 2>&1; then fail "等待失败却返回成功"; fi
grep -q '已超时.*旧码作废' "$tmp/timeout" && [ ! -e "$WORKER/.hive/login/code" ] ||
    fail "工蜂尚未结束就宣布旧码作废"
rm "$WORKER/fail" || exit 1
cmd_login a --ready >"$tmp/retry" || fail "超时后立即重试失败"
absent "$tmp/retry" "设备代码登录"
expect 5 "$(grep -c start "$WORKER/starts")"
echo "通过：蜂王计时提前时等工蜂结束，立即重试会重新发码"
