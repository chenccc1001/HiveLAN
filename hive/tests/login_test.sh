#!/bin/bash
# 登录工蜂的 Codex。只在临时 HOME 里跑，SSH、浏览器、小窗口和 Codex 都用替身。
set -u
source "$(dirname "$0")/helper.sh" || exit 1
export HIVE_LANG=zh
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -r "$tmp"' EXIT
export HOME="$tmp/queen" HIVE_HOME="$tmp/queen/.hive" CODEX_HOME="$tmp/codex-home"
export WORKER="$tmp/worker" HIVE_SSH_SHIM="$tmp/bin/ssh-shim" PATH="$tmp/bin:/usr/bin:/bin"
mkdir -p "$HIVE_HOME/workers" "$WORKER/.hive/bin" "$WORKER/.local/bin" "$tmp/bin" "$CODEX_HOME" || exit 1
cp "$root/bin/hive" "$WORKER/.hive/bin/" && cp -R "$root/lib" "$root/VERSION" "$WORKER/.hive/" || exit 1
echo worker >"$WORKER/.hive/role"
printf 'OS=darwin\nARCH=arm64\n' >"$HIVE_HOME/workers/a.conf"
HIVE_ROOT=$root
source "$root/lib/common.sh" && source "$root/lib/agents.sh" && source "$root/lib/enroll.sh" || exit 1
expect() { [ "$1" = "$2" ] || fail "预期 $1，得到 $2"; }
# 登录锁放开后，通道最多一秒就关
tunnel_closed() {
    local i
    for ((i=0; i<30; i++)); do [ -e "$WORKER/tunnel" ] || return 0; sleep 0.1; done
    fail "登录完没有关掉通道"
}

cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
set -u
[ "$1" = a ] || exit 255
export HOME="$WORKER" HIVE_HOME="$WORKER/.hive"
case "$2" in
    'cat >/dev/null')
        [ ! -e "$HOME/no-forward" ] || exit 255
        echo "${forward:?}" >>"$HOME/forwards"
        echo "$forward" >"$HOME/tunnel"
        # 网络断一下，通道跟着断
        if [ -e "$HOME/blip" ]; then rm "$HOME/blip"; sleep 1.5; else cat >/dev/null; fi
        rm "$HOME/tunnel"; exit ;;
    *codex-login-poll*)
        if [ -e "$HOME/drop-poll" ]; then mv "$HOME/drop-poll" "$HOME/drop-poll-again"; exit 255; fi
        if [ -e "$HOME/drop-poll-again" ]; then rm "$HOME/drop-poll-again"; exit 255; fi ;;
    *codex-login-start*)
        if [ -e "$HOME/drop-start" ]; then
            rm "$HOME/drop-start"
            /bin/bash -c "$2" >"$HOME/lost" || exit 1
            exit 255
        fi
        if [ -e "$HOME/forge" ]; then cat "$HOME/forge"; exit; fi ;;
esac
exec /bin/bash -c "$2"
SH
cat >"$tmp/bin/open" <<'SH'
#!/bin/bash
set -u
# 浏览器登录完会跳回本机的端口，要有通道才送得到工蜂
[ -e "$WORKER/tunnel" ] || exit 1
echo "$1" >>"$HOME/browser"
[ ! -e "$HOME/slow" ] || exit 0
echo back >"$WORKER/callback"
SH
cat >"$tmp/bin/osascript" <<'SH'
#!/bin/bash
echo "$*" >>"$HOME/dialogs"
[[ $* = *打开登录网页* || $* = *"Open sign-in page"* ]] && [ ! -e "$HOME/blocked" ] || exit 1
[ -e "$HOME/cancel" ] || { echo "${@: -3:1}"; exit; }
# 中文的 Mac 上点“取消”，真的 osascript 只报 -128
args=()
for arg; do [[ $arg != *'display dialog'* ]] || arg='error number -128'; args+=("$arg"); done
exec /usr/bin/osascript "${args[@]}"
SH
cat >"$tmp/bin/curl" <<'SH'
#!/bin/bash
set -u
if [ -e "$HOME/busy" ] || [ "${!#}" = "http://127.0.0.1:$(cat "$WORKER/tunnel" 2>/dev/null)/" ]; then printf 404; else printf 000; exit 7; fi
SH
export AUTH='https://auth.openai.com/oauth/authorize?response_type=code&client_id=app_X&redirect_uri=http%3A%2F%2F127.0.0.1%3A1455%2Fauth%2Fcallback&scope=openid%20profile&code_challenge=a-b_c&originator=hivelan&state='
cat >"$WORKER/.local/bin/codex" <<'SH'
#!/bin/bash
set -u
case "$*" in
    "login status")
        if [ -e "$HOME/unreadable" ]; then echo 'cannot read credentials' >&2; exit 1; fi
        if [ -e "$HOME/logged" ]; then echo 'Logged in using ChatGPT' >&2; exit 0; fi
        echo 'Not logged in' >&2; exit 1 ;;
    app-server)
        # 按真的 Codex 的次序：先握手，再给网址，浏览器回来以后报完成
        read -r line && [[ $line = *'"method":"initialize"'* ]] && echo '{"id":1,"result":{}}' || exit 1
        read -r line && [[ $line = *'"method":"initialized"'* ]] && read -r line && [[ $line = *'"type":"chatgpt"'* ]] || exit 1
        echo start >>"$HOME/starts"
        [ ! -e "$HOME/no-url" ] || { echo '{"id":2,"error":{"code":-32600,"message":"ChatGPT login is disabled."}}'; exit; }
        printf '{"id":2,"result":{"type":"chatgpt","loginId":"x","authUrl":"%s%s"}}\n' "$AUTH" "$(wc -l <"$HOME/starts" | tr -d ' ')"
        # 对面不再等了，输入就会关上
        { while read -r line; do :; done; kill $$; } <&0 2>/dev/null &
        until [ -e "$HOME/callback" ]; do sleep 0.2; done
        rm "$HOME/callback"
        [ -e "$HOME/fail" ] || touch "$HOME/logged"
        # 浏览器还要再来取一次“已登录”的网页
        sleep 1
        echo '{"method":"account/login/completed","params":{"loginId":"x"}}'
        sleep 30 ;;
    *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/"* "$WORKER/.local/bin/codex" || exit 1

touch "$WORKER/unreadable"
expect unknown "$(agents_status a)"
if (cmd_login a) >"$tmp/error" 2>&1; then fail "查不清却登录"; fi
contains "$tmp/error" "暂时查不到"
absent "$tmp/error" credentials
expect unknown "$(remote_hive a codex-login-start)"
expect unknown "$(remote_hive a codex-login-poll)"
rm "$WORKER/unreadable"
touch "$HOME/cancel"
if (cmd_login a) >"$tmp/error" 2>&1; then fail "没有确认却登录"; fi
contains "$tmp/error" "先不登录了"
(
    export HIVE_LANG=en
    rm "$HOME/dialogs"
    if cmd_login a >"$tmp/error" 2>&1; then fail "没有确认却登录"; fi
    contains "$tmp/error" "请点‘Open sign-in page’"
    contains "$HOME/dialogs" 'Sign in to Codex for the worker computer'
    contains "$HOME/dialogs" 'Open sign-in page'
    contains "$HOME/dialogs" Cancel
    no_han "$HOME/dialogs"
)
rm "$HOME/cancel"
[ ! -e "$WORKER/starts" ] && [ ! -e "$HOME/browser" ] || fail "查不清或取消后仍开始登录"
echo "通过：查不到状态和取消时，都不开始登录"

# 蜂王只认 OpenAI 的登录页，而且登录完只能回到本机的两个端口
expect 1455 "$(_login_port "${AUTH}1")"
expect 1457 "$(_login_port "${AUTH/1455/1457}1")"
for url in "${AUTH/https/http}1" "${AUTH/openai.com/openai.com.invalid}1" "${AUTH/auth.openai/auth-openai}1" "${AUTH/1455/8080}1" \
    "${AUTH/127.0.0.1/example.invalid}1" "${AUTH}1 -a Terminal" "${AUTH}1\"" "${AUTH}1"$'\n'"${AUTH}1" '' busy; do
    if _login_port "$url"; then fail "蜂王接受了假网址 $url"; fi
done
echo "${AUTH/openai.com/openai.com.invalid}1" >"$WORKER/forge"
if (cmd_login a) >"$tmp/error" 2>&1; then fail "蜂王打开了假网址"; fi
contains "$tmp/error" '输入 codex login 按回车'
rm "$WORKER/forge"
touch "$WORKER/no-url"
if remote_hive a codex-login-start >"$tmp/error" 2>&1; then fail "没有网址却说可以登录"; fi
contains "$tmp/error" '没给出登录网址'
rm "$WORKER/no-url"
# 本机端口被占，或对面不让转端口，都不打开网页
for reason in "$HOME/busy" "$WORKER/no-forward"; do
    touch "$reason"
    if (cmd_login a) >"$tmp/error" 2>&1; then fail "没有通道却打开网页"; fi
    contains "$tmp/error" '输入 codex login 按回车'
    rm "$reason"
done
[ ! -e "$HOME/browser" ] || fail "打开了假网址"
echo "通过：只打开 OpenAI 的登录页，通道不通就请本人到那台电脑上登录"

# 前面走到一半的登录还在工蜂上等着，先让它停下
rm "$WORKER/.hive/login/open"
for ((i=0; i<50; i++)); do [ -e "$WORKER/.hive/login/output" ] || break; sleep 0.1; done
touch "$WORKER/fail"
mkdir -p "$WORKER/.hive/login/lock.d" && rm -f "$WORKER/.hive/login/lock.d/"* && touch "$WORKER/.hive/login/lock.d/99999999" || exit 1
rm "$WORKER/starts"
expect "${AUTH}1" "$(remote_hive a codex-login-start)"
expect pending "$(remote_hive a codex-login-poll)"
# 再来一次就换一张新网页，上一次的先停下
expect "${AUTH}2" "$(remote_hive a codex-login-start)"
expect pending "$(remote_hive a codex-login-poll)"
echo back >"$WORKER/callback"
for ((i=0; i<30; i++)); do [ "$(remote_hive a codex-login-poll)" = pending ] || break; sleep 0.2; done
expect failed "$(remote_hive a codex-login-poll)"
[ -z "$(ls "$WORKER/.hive/login")" ] || fail "登录结束没有清理"
rm "$WORKER/fail"
echo "通过：后台等待、换新网页时停掉旧的、失败后释放锁"

rm "$WORKER/.hive/VERSION" "$WORKER/starts" && touch "$WORKER/drop-start" "$WORKER/drop-poll" || exit 1
rm -f "$HOME/dialogs" "$WORKER/forwards"
HIVE_LANG=en cmd_login a >"$tmp/login" || fail "英文登录失败"
cmp "$root/VERSION" "$WORKER/.hive/VERSION" || fail "登录前未同步工蜂程序"
[ ! -e "$WORKER/drop-start" ] && [ ! -e "$WORKER/drop-poll" ] || fail "丢了回复没有再问"
[ "$(tail -1 "$tmp/login")" = '工蜂 a 的 Codex 已登录。' ] || fail "未提示登录结果"
expect logged_in "$(agents_status a)"
expect "${AUTH}2" "$(cat "$HOME/browser")"
expect 1455 "$(cat "$WORKER/forwards")"
expect 1 "$(wc -l <"$HOME/dialogs" | tr -d ' ')"
contains "$HOME/dialogs" "Worker computer a will use this account."
no_han "$HOME/dialogs"
[ ! -e "$HIVE_HOME/login.lock" ] || fail "没有释放登录锁"
tunnel_closed
cmd_login a >"$tmp/again" || exit 1
expect '工蜂 a 的 Codex 已登录。' "$(cat "$tmp/again")"
expect 1 "$(wc -l <"$HOME/dialogs" | tr -d ' ')"
expect "${AUTH}2" "$(cat "$HOME/browser")"
# 说明书里写的按钮和网页上的字，要和程序里的一样
contains "$tmp/login" 'Open sign-in page'
contains "$root/../README_EN.md" 'Open sign-in page'
for file in "$root/SKILL.md" "$root/README.md" "$root/../README.md"; do
    contains "$file" 打开登录网页
done
for file in "$tmp/login" "$root/SKILL.md" "$root/README.md" "$root/../README.md" "$root/../README_EN.md"; do
    contains "$file" 'Signed in to Codex'
done
echo "通过：打开网页、把登录结果转给工蜂、已登录就跳过"

# 小窗口打不开就直接打开网页。途中通道断了会自己接上。
rm "$WORKER/logged" "$HOME/browser" && : >"$WORKER/forwards"
touch "$HOME/blocked" "$HOME/slow" "$WORKER/blip"
AUTH=${AUTH/1455/1457} cmd_login a >"$tmp/login" & login=$!
for ((i=0; i<100; i++)); do [ "$(wc -l <"$WORKER/forwards" | tr -d ' ')" != 2 ] || break; sleep 0.1; done
expect $'1457\n1457' "$(cat "$WORKER/forwards")"
echo back >"$WORKER/callback"
wait "$login" && contains "$tmp/login" '小窗口没能打开' && contains "$tmp/login" '已登录' || fail "通道断了没有接上"
# 断了又一直接不上，就别让本人干等十分钟
rm "$WORKER/logged" "$HOME/blocked" && : >"$WORKER/forwards" && touch "$WORKER/blip"
(sleep() { command sleep 0.3; }; cmd_login a) >"$tmp/error" 2>&1 & login=$!
until [ -s "$WORKER/forwards" ] || ! kill -0 "$login" 2>/dev/null; do sleep 0.1; done
touch "$WORKER/no-forward"
if wait "$login"; then fail "通道接不上还说登录好了"; fi
contains "$tmp/error" '登录网页已经打开'; contains "$tmp/error" '之间断了'
rm "$WORKER/no-forward" "$HOME/slow" && touch "$WORKER/logged"
echo "通过：小窗口打不开、通道断一下，都能登录完；一直接不上就说清楚"

# 同时登录两台时，另一台先等着
rm "$WORKER/logged" "$HOME/browser"
mkdir "$HIVE_HOME/login.lock" && sleep 3 & holder=$!
until [ -d "$HIVE_HOME/login.lock" ]; do sleep 0.05; done
touch "$HIVE_HOME/login.lock/$holder"
cmd_login a >"$tmp/login" || fail "另一台登录完以后没有接着登录"
contains "$tmp/login" '另一台工蜂正在登录'
contains "$tmp/login" '工蜂 a 的 Codex 已登录。'
echo "通过：一次只登录一台"

# 推进蜂王的计时器，避免真实等待 10 分钟。
for result in pending failed offline unknown; do
    tunnel_closed
    if (
        remote_hive() {
            case "$2" in
                codex-status) echo not_logged_in ;;
                codex-login-start) echo "${AUTH}1" ;;
                codex-login-poll)
                    [ "$result" != offline ] || return 1
                    if [ "$result" = pending ] && (( SECONDS >= 600 )); then echo failed; else echo "$result"; fi ;;
            esac
        }
        sleep() { SECONDS=$((SECONDS + 300)); }
        cmd_login a
    ) >"$tmp/error" 2>&1; then fail "登录未完成却返回成功"; fi
    case $result in
        pending) contains "$tmp/error" '还在等你登录'; contains "$tmp/error" '等了 10 分钟' ;;
        failed) contains "$tmp/error" '没能登录'; contains "$tmp/error" 'TUN 模式' ;;
        offline) contains "$tmp/error" '的连接断了' ;;
        unknown) contains "$tmp/error" '暂时无法确认' ;;
    esac
    if grep -q 'hive login' "$tmp/error"; then fail "提示中不应出现内部命令"; fi
done
echo "通过：没登录好、超时和断线都说清楚接下来怎么办"
