#!/bin/bash
set -u
source "$(dirname "$0")/helper.sh" || exit 1
export HIVE_LANG=zh
umask 077

root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
export FIXTURE="$tmp" HOME="$tmp/main" HIVE_HOME="$tmp/main/hive home"
export HIVE_SSH_SHIM="$tmp/bin/shim" PATH="$tmp/bin:$PATH" ORCA_CLI_COMMAND="$tmp/bin/orca"
rev=$(printf "%040d" 1)
export HIVE_RAW_BASE="https://raw.githubusercontent.com/hive-a/example/$rev" HIVE_RELEASE_BASE='https://example.invalid/dl' HIVE_TS_VERSION='1.2.3'
mkdir -p "$tmp/bin" "$tmp/app/bin" "$tmp/app/lib" "$HOME" || exit 1
cp "$root/bin/hive" "$tmp/app/bin/" && cp "$root/VERSION" "$tmp/app/" &&
    cp "$root"/lib/*.sh "$tmp/app/lib/" || exit 1
ln -s ../app/bin/hive "$tmp/bin/hive" || exit 1
cat >"$tmp/app/lib/agents.sh" <<'SH'
agents_install() {
    [ ! -e "$FIXTURE/$1/full" ] || { echo 出错了：工蜂存不下文件。 >&2; return 2; }
    hive_ssh "$1" 'test -x "$HOME/.hive/bin/hive" && touch "$HOME/installed"'
}
agents_status() { hive_ssh "$1" 'test -f "$HOME/installed" && echo logged_in'; }
SH
cat >>"$tmp/app/lib/worker.sh" <<'SH'
worker_codex_status() { printf '%s\n' "$PATH"; }
SH
cat >"$tmp/bin/curl" <<'SH'
#!/bin/bash
set -u
case $* in *fake-api-*) exit 2 ;; esac
[ "$1" = -q ] || exit 3
case $* in *"--config -"*) ;; *) exit 4 ;; esac
[[ $* = *'%{http_code}'* ]] || exit 5
case $(cat) in
    'user = "fake-api-ok:"') ;;
    *) echo 401; exit ;;
esac
case ${API_RESULT:-} in
    offline) exit 7 ;;
    403) echo 403; exit ;;
esac
case ${!#} in
    */api/v2/tailnet/-/devices)
        echo '{"devices":[{"hostname":"hive-a--61","id":"1","addresses":["'"${ACCOUNT:-hive-self}"'"]},{"hostname":"hive-a--776f726b65722d61","nodeId":"node-a","id":"2"},{"hostname":"hive-b--776f726b65722d62","id":"3"}]}' ;;
    */api/v2/device/node-a/key|*/api/v2/device/3/key)
        [[ $* == *'-X POST'* && $* == *'--data {"keyExpiryDisabled":true}'* ]] || exit 8
        echo "${!#}" >>"$FIXTURE/expiry"
        [ "${!#}" != https://api.tailscale.com/api/v2/device/3/key ] || exit 22 ;;
    */api/v2/tailnet/-/keys)
        case $* in *'-X POST'*) ;; *) exit 6 ;; esac
        while [ "$#" -gt 1 ]; do
            if [ "$1" = --data ]; then printf '%s' "$2" >"$FIXTURE/body"; break; fi
            shift
        done
        echo '{"key":"fake-join-key"}' ;;
    *) exit 7 ;;
esac
echo 200
SH
printf '#!/bin/bash\necho '"'"'{"result":{"hosts":[]}}'"'"'\n' >"$tmp/bin/orca"
printf '%s\n' '#!/bin/bash' 'printf "%s\n" "$1" >"$FIXTURE/opened"; [ -z "${OPEN_FAIL:-}" ]' >"$tmp/bin/open"
cat >"$tmp/bin/osascript" <<'SH'
#!/bin/bash
if [[ $* = *存成文件* || $* = *"Save as a file"* ]]; then
    # 限制的是保存邀请的进程，替身不能先被同一个文件大小限制打断。
    if [ "${DIALOG:-}" = limited-save ]; then echo 存成文件; exit; fi
    # 让真的 osascript 算出有哪几个按钮，只是不弹出来
    args=("$@")
    for i in "${!args[@]}"; do [[ ${args[i]} != *'display dialog'* ]] || args[i]='return choices'; done
    buttons=$(/usr/bin/osascript "${args[@]}") || exit 1
    echo "[$buttons] $*" >"$FIXTURE/dialog"
    case ${DIALOG:-} in
        cancel) echo "${buttons%%, *}" ;;
        blocked) exit 1 ;;
        save) [[ $buttons = *存成文件* ]] && echo 存成文件 || echo 'Save as a file' ;;
        *) echo "${buttons##*, }" ;;
    esac
    exit
fi
[[ $* = *'with hidden answer'* ]] || exit 2
echo "$*" >"$FIXTURE/key-dialog"
case ${DIALOG:-} in
    cancel) echo 'User canceled. (-128)' >&2; exit 1 ;;
    blocked) echo 'Not allowed (-1743)' >&2; exit 1 ;;
    *) printf '%s\n' "${DIALOG:-fake-api-ok}" ;;
esac
SH
# 和真的一样：没指定编码时，遇到中文会存成空的，却报成功。
cat >"$tmp/bin/pbcopy" <<'SH'
#!/bin/bash
[ "${DIALOG:-}" != copy-fail ] || exit 1
[[ ${LC_ALL:-} = *.UTF-8 && ${DIALOG:-} != copy-empty ]] || { : >"$FIXTURE/clipboard"; exit 0; }
cat >"$FIXTURE/clipboard"
SH
cat >"$tmp/bin/pbpaste" <<'SH'
#!/bin/bash
[[ ${LC_ALL:-} = *.UTF-8 ]] && cat "$FIXTURE/clipboard"
SH
cat >"$tmp/bin/tailscale" <<'SH'
#!/bin/bash
set -u
[ "$*" = 'status --json' ] || exit 1
[ "${TAILSCALE_BE_CLI:-}" = 1 ] || exit 1
if [ -f "$FIXTURE/alone" ]; then
    mv "$FIXTURE/alone" "$FIXTURE/waited" || exit 1
    echo '{"BackendState":"Running","Peer":null}'
    exit 0
fi
if [ -e "$FIXTURE/duplicate" ]; then
    echo '{"BackendState":"Running","Peer":{"one":{"HostName":"hive-a--61","TailscaleIPs":["hive-a"],"Online":true},"two":{"HostName":"hive-a--62","TailscaleIPs":["hive-b"],"Online":true}}}'
    exit 0
fi
[ ! -f "$FIXTURE/stopped" ] || { echo '{"BackendState":"Stopped","Peer":null}'; exit 0; }
cat <<'JSON'
{
  "BackendState":"Running",
  "Self":{"HostName":"hive-a--61","Online":true,"TailscaleIPs":["hive-self"]},
  "Peer":{
    "nodekey:old":{"HostName":"hive-a--61","Online":false,"TailscaleIPs":["hive-old"]},
    "nodekey:a":{"HostName":"hive-a--776f726b65722d61","Online":true,"TailscaleIPs":["100.x.y.z"]},
    "nodekey:b":{"HostName":"hive-b--776f726b65722d62","Online":true,"TailscaleIPs":["hive-b"]}
  }
}
JSON
SH
cat >"$tmp/bin/caffeinate" <<'SH'
#!/bin/bash
echo "$*" >>"$HOME/awake"
SH
cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
set -u
[ "$#" = 2 ] || exit 1
case $1 in a) export SHELL=/bin/zsh ;; b) export SHELL=/bin/bash ;; *) exit 1 ;; esac
export HOME="$FIXTURE/$1"
unset HIVE_HOME HIVE_SSH_SHIM
[ ! -f "$HOME/offline" ] || exit 255
if [ -f "$HOME/late" ]; then mv "$HOME/late" "$HOME/tried"; exit 255; fi
cd "$HOME" || exit 1
exec /bin/zsh -f -c "$2"
SH
chmod +x "$tmp/bin/"* || exit 1

hive help >"$tmp/help" && contains "$tmp/help" 'hive <命令>' || fail "帮助"
mkdir -m 500 "$HIVE_HOME" || exit 1
hive init || fail "初始化"
[ -f "$HIVE_HOME/ssh_config" ] || fail "初始化没准备连接配置"
mode "$HIVE_HOME" 700
[ ! -e "$HIVE_HOME/tasks" ] || fail "创建了旧任务目录"
path="$HIVE_HOME/keys/queen_ed25519"
mode "$path" 600
contains "$path.pub" " hive-queen"
ssh-keygen -y -P '' -f "$path" >/dev/null || fail "无口令钥匙"
cp "$path" "$tmp/queen" || exit 1
unset HIVE_RAW_BASE HIVE_RELEASE_BASE HIVE_TS_VERSION
hive init || fail "重复初始化"
HIVE_TS_VERSION=1.2.4 hive init || fail "更新发布参数"
cmp "$tmp/queen" "$path" || fail "意外更换钥匙"
[ ! -e "$HIVE_HOME/keys/swarm_ed25519" ] && [ ! -e "$HIVE_HOME/keys/swarm_ed25519.pub" ] || fail "生成了蜂群钥匙"
[ ! -e "$HOME/.ssh" ] || fail "蜂王不应开放 SSH"
hive list >"$tmp/list" && contains "$tmp/list" '还没有接入其他电脑' || fail "空列表"
absent "$tmp/list" 'hive invite'
if hive token 'bad input' >"$tmp/log" 2>&1; then fail "错误格式通过"; fi
contains "$tmp/log" '重新授权'
absent "$tmp/log" 'hive token'
# 推进重试的计时，避免实际等待 30 分钟和 15 分钟。
echo 'sleep() { SECONDS=$((SECONDS + 600)); }' >"$tmp/fast"
BASH_ENV="$tmp/fast" hive add c >"$tmp/log" 2>&1
[ "$?" = 124 ] || fail "等待上线未按时暂停"
contains "$tmp/log" '30 分钟'
contains "$tmp/log" "我先暂停等候。请看看另一台电脑（工蜂 c），显示‘准备好了’就回来说‘继续’，显示别的就把那句话告诉我。"
absent "$tmp/log" '远程登录'
absent "$tmp/log" 'hive add'
printf '%s\n' fake-api-ok | hive token - >"$tmp/log" 2>&1 || fail "验证令牌"
printf '%s\n' fake-api-ok | DIALOG=blocked hive token >"$tmp/log" 2>&1 || fail "现成的标准输入不应再要求打开弹窗"
token="$HIVE_HOME/secrets/tailscale_api_token"
mode "$token" 600
for dialog in cancel blocked; do
    if DIALOG=$dialog hive token </dev/null >"$tmp/log" 2>&1; then fail "弹窗失败后仍继续"; fi
    case $dialog in
        cancel) contains "$tmp/log" '还没收到钥匙' ;;
        blocked) contains "$tmp/log" '弹窗没能打开' ;;
    esac
    absent "$tmp/log" '(-'
    [ "$(cat "$token")" = fake-api-ok ] || fail "弹窗失败改了授权"
done
DIALOG=$' \t fake-api-ok \r' hive token </dev/null >"$tmp/log" 2>&1 || fail "弹窗粘贴首尾空白"
[ "$(cat "$token")" = fake-api-ok ] || fail "未去除首尾空白"
if hive token fake-api-wrong >>"$tmp/log" 2>&1; then fail "接受错误令牌"; fi
[ "$(cat "$token")" = fake-api-ok ] || fail "旧令牌丢失"
absent "$tmp/log" fake-api-
join_sha=$(printf "%064d" 2)
printf "HIVE_JOIN_SHA256=%s\n" "$join_sha" >>"$HIVE_HOME/config"
sed -i '' 's|app=/Applications/Orca.app|app="$HOME/Applications/Orca.app"|' "$tmp/app/lib/orca.sh" || exit 1
if hive invite a >"$tmp/log" 2>&1 || [ -f "$tmp/body" ]; then fail "缺少应用仍发邀请"; fi
contains "$tmp/log" '应用程序'
mkdir -p "$HOME/Applications/Orca.app" || exit 1
for result in offline 403; do
    if API_RESULT=$result hive invite a >"$tmp/log" 2>&1; then fail "错误响应生成邀请"; fi
    case $result in
        offline) contains "$tmp/log" '检查网络' ;;
        403) contains "$tmp/log" '没有权限做这一步' ;;
    esac
    absent "$tmp/log" '重新授权'
done
echo fake-api-old >"$token"
if hive invite a >"$tmp/log" 2>&1; then fail "旧授权通过"; fi
contains "$tmp/log" '重新授权'
contains "$root/SKILL.md" '即使已保存也回第 2 步'
hive token </dev/null || fail "重新弹窗授权"
hive invite a >"$tmp/invite" 2>&1 || fail "一次性邀请"
absent "$tmp/invite" fake-api-
contains "$tmp/invite" "/$rev/hive/join.sh"
contains "$tmp/invite" '--connect-timeout 10 --max-time 20'
contains "$tmp/invite" "--name a --queen-key '$(cat "$HIVE_HOME/keys/queen_ed25519.pub")'"
contains "$tmp/invite" "--authkey 'fake-join-key' --ts-version '1.2.4' --release-base 'https://example.invalid/dl'"
cache="$HIVE_HOME/secrets/invite-a"
mode "$cache" 600
for path in "$HIVE_HOME"/secrets/*; do [ "$path" = "$token" ] || [ "$path" = "$cache" ] || fail "留下临时凭据"; done
contains "$tmp/dialog" '[取消, 存成文件, 复制邀请]'
contains "$tmp/dialog" '先去另一台打开“终端”'
contains "$tmp/dialog" '搜“终端”并打开'
contains "$tmp/dialog" '⌘V'
contains "$tmp/dialog" '按回车'
[ ! -e "$HOME/工蜂的邀请/工蜂 a 的邀请.txt" ] || fail "只点了复制，却多存了一个文件"
# 不能互相粘贴的两台 Mac，存成文件带过去
DIALOG=save API_RESULT=offline hive invite a >"$tmp/log" || fail "邀请没能存成文件"
contains "$tmp/log" "邀请存成了文件‘工蜂 a 的邀请.txt’"
contains "$tmp/dialog" '里面的“工蜂 a 的邀请”就是'
contains "$root/SKILL.md" '程序输出里写的完整文件名'
contains "$root/SKILL.md" '等本人说“继续”才重试'
contains "$root/SKILL.md" '只有输出“弹窗没能打开”'
contains "$root/SKILL.md" '个人文件夹里的文件夹名'
absent "$root/SKILL.md" '选中的就是邀请'
contains "$root/SKILL.md" 'Open sign-in page'
contains "$root/SKILL.md" '确认命令退出，再原样运行 connect'
[ "$(cat "$tmp/opened")" = "$HOME/工蜂的邀请" ] && mode "$HOME/工蜂的邀请/工蜂 a 的邀请.txt" 600 &&
    grep -F -- '--queen-key' "$tmp/invite" | tr -d '\n' | cmp - "$HOME/工蜂的邀请/工蜂 a 的邀请.txt" || fail "存下的邀请不对"
# Windows 的邀请是另一行，和 Mac 的分开存。
ps1_sha=$(printf "%064d" 3)
if hive invite a --windows >"$tmp/log" 2>&1; then fail "没有摘要仍发 Windows 邀请"; fi
printf "HIVE_JOIN_PS1_SHA256=%s\n" "$ps1_sha" >>"$HIVE_HOME/config"
hive invite a --windows >"$tmp/win" 2>&1 || fail "Windows 邀请"
contains "$tmp/win" "/$rev/hive/join.ps1"
contains "$tmp/win" 'curl.exe -qfsL --ssl-no-revoke --connect-timeout 10 --max-time 20 -o $f $u'
contains "$tmp/win" "-eq '$ps1_sha'"
contains "$tmp/win" "-File \$f -Name 'a' -QueenKey '$(cat "$HIVE_HOME/keys/queen_ed25519.pub")' -AuthKey 'fake-join-key'"
contains "$tmp/win" '$f="$env:TEMP\hive-join.ps1"'
[ "$(grep -c QueenKey "$tmp/win")" = 1 ] && [ "$(grep QueenKey "$tmp/win")" = "$(cat "$HOME/工蜂的邀请/工蜂 a 的邀请.txt")" ] || fail "Windows 邀请不是完整的一行"
[[ $(cat "$HOME/工蜂的邀请/工蜂 a 的邀请.txt") == *'} #' ]] || fail "Windows 邀请末尾少了 #，Ctrl+V 带进来的乱码会报错"
contains "$tmp/dialog" '[取消, 存成文件]'
contains "$tmp/dialog" 'Ctrl+V'
contains "$tmp/dialog" '打开“Windows PowerShell”'
hive invite a >"$tmp/log" 2>&1 && cmp "$tmp/log" "$tmp/invite" || fail "两种邀请串了"
cat >"$tmp/bin/defaults" <<'SH'
#!/bin/bash
[ "$*" = 'read -g AppleLanguages' ] || exit 2
printf '(\n    "%s",\n)\n' "${INVITEE_LANGUAGE:-zh-Hans}"
SH
chmod +x "$tmp/bin/defaults" || exit 1
for system in mac windows; do
    options=()
    [ "$system" = mac ] || options=(--windows)
    HIVE_LANG=en DIALOG=save API_RESULT=offline hive invite a ${options[@]+"${options[@]}"} >"$tmp/english" || fail "英文邀请"
    cp "$HOME/Worker invitations/Invitation for worker computer a.txt" "$tmp/english-invite" || fail "英文邀请没有存成文件"
    if [ "$system" = mac ]; then
        grep -F -- '--queen-key' "$tmp/invite" >"$tmp/zh-line"
    else
        grep -F -- '-QueenKey' "$tmp/win" >"$tmp/zh-line"
    fi
    [ "$(cat "$tmp/zh-line")" = "$(cat "$tmp/english-invite")" ] || fail "换主力电脑语言改了邀请"
    [ "$(wc -l <"$tmp/english-invite")" -eq 0 ] || fail "邀请里多了换行"
    for hint in 正在准备连接 'Getting ready' 邀请没下载好 'Download failed'; do
        [ "$(grep -Fo "$hint" "$tmp/english-invite" | wc -l)" -eq 1 ] || fail "邀请里的 $hint 没有恰好出现一次"
    done
    contains "$tmp/english-invite" 'fake-join-key'
    # 主力电脑的语言不用改。断网时的首尾由粘贴邀请的电脑决定。
    if [ "$system" = mac ]; then
        for language in zh-Hans en-US; do
            if INVITEE_LANGUAGE=$language /bin/bash "$tmp/english-invite" >"$tmp/offline" 2>&1; then fail "断网却成功"; fi
            if [ "$language" = zh-Hans ]; then
                contains "$tmp/offline" '正在准备连接，请别关窗口。'
                contains "$tmp/offline" '邀请没下载好。检查网络，再粘贴一次。'
                absent "$tmp/offline" 'Getting ready'
                absent "$tmp/offline" 'Download failed'
            else
                contains "$tmp/offline" 'Getting ready. Keep this window open.'
                contains "$tmp/offline" 'Download failed. Check your connection and paste again.'
                no_han "$tmp/offline"
            fi
        done
    elif command -v pwsh >/dev/null; then
        language=$(pwsh -NoProfile -Command '$PSUICulture') || fail "读不到 PowerShell 的语言"
        TEMP="$tmp" pwsh -NoProfile -Command 'function curl.exe { }; & ([scriptblock]::Create([IO.File]::ReadAllText($env:FIXTURE + "/english-invite")))' >"$tmp/offline" || fail "PowerShell 邀请不能运行"
        case "$language" in
            ''|zh*) contains "$tmp/offline" '正在准备连接，请别关窗口。'; contains "$tmp/offline" '邀请没下载好。'; absent "$tmp/offline" 'Getting ready' ;;
            *) contains "$tmp/offline" 'Getting ready.'; contains "$tmp/offline" 'Download failed.'; no_han "$tmp/offline" ;;
        esac
    fi
    [ "$system" = mac ] && buttons='[Cancel, Save as a file, Copy invitation]' || buttons='[Cancel, Save as a file]'
    contains "$tmp/dialog" "$buttons"
    no_han "$tmp/dialog"
done
HIVE_LANG=en hive token </dev/null || fail "英文授权"
contains "$tmp/key-dialog" 'Click the box below'
contains "$tmp/key-dialog" 'Cancel OK'
no_han "$tmp/key-dialog"
hive invite a >/dev/null || fail "恢复中文邀请"
rm "$cache-windows"
line=$(grep -F -- '--queen-key' "$tmp/invite")
[ "$line" = "$(cat "$tmp/clipboard")" ] || fail "复制的邀请不完整"
rm "$tmp/clipboard"
# 取消接入就停。只有弹窗打不开才请助手转交整行。
for system in mac windows; do
    options=()
    [ "$system" = mac ] || options=(--windows)
    if DIALOG=cancel BASH_ENV="$tmp/fast" hive connect c ${options[@]+"${options[@]}"} >"$tmp/reuse" 2>&1; then fail "取消没有停"; fi
    contains "$tmp/reuse" '还没把邀请带过去'
    contains "$tmp/reuse" '已经带过去了'
    contains "$tmp/reuse" '继续'
    absent "$tmp/reuse" '正在等另一台'
    absent "$tmp/reuse" 'fake-join-key'
    absent "$tmp/reuse" '整行'
done
DIALOG=save OPEN_FAIL=yes BASH_ENV="$tmp/fast" hive connect c >"$tmp/reuse" 2>&1
[ "$?" = 124 ] && contains "$tmp/reuse" '正在等另一台' || fail "打不开文件夹就不等上线了"
contains "$tmp/reuse" '工蜂 c 的邀请.txt'
DIALOG=blocked API_RESULT=offline hive invite a >"$tmp/reuse" || fail "弹窗打不开却不让接着做"
contains "$tmp/reuse" "$line"
contains "$tmp/reuse" '弹窗没能打开'
[ ! -e "$tmp/clipboard" ] || fail "取消或弹窗失败仍然复制"
for dialog in copy-fail copy-empty; do
    if DIALOG=$dialog API_RESULT=offline hive invite a >"$tmp/reuse" 2>&1; then fail "没有复制却报成功"; fi
    contains "$tmp/reuse" '没能复制'
    absent "$tmp/reuse" '整行'
done
LC_ALL=C API_RESULT=offline hive invite a >"$tmp/reuse" && cmp "$tmp/invite" "$tmp/reuse" &&
    [ "$line" = "$(cat "$tmp/clipboard")" ] || fail "再次复制改了邀请，或没指定编码"
# 加入失败后换一条新的。换不成时旧邀请原样保留。
cp "$cache" "$tmp/old-invite" && rm "$tmp/body" || exit 1
if API_RESULT=offline hive invite a --new >"$tmp/reuse" 2>&1; then fail "没有重新申请邀请"; fi
cmp "$tmp/old-invite" "$cache" || fail "申请失败却丢了旧邀请"
sed -i '' '2s/.*/旧邀请/' "$cache"
hive invite a --new >"$tmp/reuse" && [ -f "$tmp/body" ] && contains "$tmp/reuse" "$line" || fail "没有换新邀请"
absent "$tmp/reuse" 旧邀请
absent "$cache" 旧邀请
mode "$cache" 600
# 主力电脑换过 Tailscale 账号，原来的钥匙发的邀请会让工蜂加错网络。
rm "$tmp/body"
if ACCOUNT=other hive invite a --new >"$tmp/reuse" 2>&1; then fail "钥匙属于另一个账号仍发邀请"; fi
contains "$tmp/reuse" '多半属于另一个 Tailscale 账号。请重新授权'
[ ! -e "$tmp/body" ] || fail "向另一个账号要了邀请"
hive invite a --new >"$tmp/reuse" || fail "换回账号后没能发邀请"
# 更新 HiveLAN 后脚本变了，没过期的旧邀请也要换。
cp "$HIVE_HOME/config" "$tmp/config" && sed -i '' "s/^HIVE_JOIN_SHA256=.*/HIVE_JOIN_SHA256=$(printf '%064d' 4)/" "$HIVE_HOME/config" || exit 1
hive invite a >"$tmp/reuse" && contains "$tmp/reuse" "$(printf '%064d' 4)" || fail "更新后仍发旧脚本的邀请"
mv "$tmp/config" "$HIVE_HOME/config" && hive invite a >"$tmp/reuse" && contains "$tmp/reuse" "$line" || fail "没有换回"
for args in 'a --old' 'a --new b' ''; do
    if hive invite $args >"$tmp/reuse" 2>&1; then fail "接受错误参数 $args"; fi
done
# 刚找到、还没连上时也有记录，不能说成重名。本人还没粘贴就丢了邀请，能再要一次。
printf 'HOST=hive-a\nUSER=worker-a\nOS=unknown\nARCH=unknown\n' >"$HIVE_HOME/workers/a.conf"
API_RESULT=offline hive invite a >"$tmp/reuse" 2>&1 && contains "$tmp/reuse" "$line" || fail "没接完就不给再看邀请"
sed -i '' 's/unknown/known/' "$HIVE_HOME/workers/a.conf"
if hive invite a >"$tmp/reuse" 2>&1; then fail "重名仍发邀请"; fi
contains "$tmp/reuse" '换个名字'
rm "$HIVE_HOME/workers/a.conf"
sed -i '' '1s/.*/1000000000/' "$cache"
if API_RESULT=offline hive invite a >"$tmp/reuse" 2>&1; then fail "复用了过期邀请"; fi
absent "$tmp/reuse" "$line"
hive invite a >"$tmp/reuse" && [ "$(head -1 "$cache")" -gt "$(date +%s)" ] || fail "未重发邀请"
contains "$root/SKILL.md" '本人说“继续”“重试”，都原样再运行一次这条命令'
contains "$root/SKILL.md" '过期自动换新'
# 另一台的邀请放在同一个文件夹里，互不影响。文件夹打不开时说出它在哪里。
folder="$HOME/工蜂的邀请"
saved="$folder/工蜂 a 的邀请.txt"
DIALOG=save hive invite b >"$tmp/log" || fail "没能保存另一台的邀请"
contains "$tmp/log" '工蜂 b 的邀请.txt'
DIALOG=save OPEN_FAIL=yes hive invite a >"$tmp/log" 2>&1 || fail "存好但打不开文件夹就停下了"
contains "$tmp/log" "请到个人文件夹里的‘工蜂的邀请’找它"
contains "$tmp/log" '工蜂 a 的邀请.txt'
absent "$tmp/log" '整行'
[ "$(cat "$saved")" = "$line" ] || fail "存下的邀请不对"
# Bash 3.2 的 printf 写到一半也可能返回成功，必须核对文件是否完整。
cp "$cache" "$tmp/cache"
printf '%s\n%2048s%s\n' "$(head -1 "$cache")" '' "$line" >"$cache"
(ulimit -f 1; DIALOG=limited-save hive invite a) 2>&1 | cat >"$tmp/log"
[ "${PIPESTATUS[0]}" != 0 ] || fail "写不下却报成功"
contains "$tmp/log" '存不下邀请'
absent "$tmp/log" '邀请存成了文件'
[ "$(cat "$saved")" = "$line" ] || fail "写到一半就替换了原邀请"
mv "$tmp/cache" "$cache"
source "$root/lib/common.sh" || exit 1
(
    source "$root/lib/enroll.sh" && source "$root/lib/depot.sh" || exit 1
    { echo 正在传文件。; echo 正在传文件。; sleep 2; echo 传完了。; } | _enroll_report a 1 >"$tmp/stream"
    [ "$(grep -c '^正在传文件。$' "$tmp/stream")" = 1 ] || fail "同一进度反复输出"
    contains "$tmp/stream" '正在传文件（已等'
    [ "$(cmd_progress a)" = 传完了。 ] || fail "前台进度没有保留"
    (
        # 模拟进度停在同一句时到达默认报时点，不用真的等十五秒。
        read() {
            if IFS= builtin read -r "$4"; then return 0; fi
            (( $3 <= 15 )) || exit 1
            if [ -e "$tmp/timed" ]; then return 1; fi
            : >"$tmp/timed"
            SECONDS=$((SECONDS + $3))
            return 1
        }
        echo 正在等另一台。 | _enroll_report a >"$tmp/waiting"
    ) || fail "主力电脑超过十五秒没有更新"
    contains "$tmp/waiting" '正在等另一台（已等 15 秒）'
    hive_before "$SECONDS" touch "$tmp/too-late"
    [ "$?" = 124 ] && [ ! -e "$tmp/too-late" ] || fail "过了等待期限仍然发起探测"
    hive_before "$((SECONDS + 1))" /bin/sleep 10
    [ "$?" = 124 ] || fail "单次探测超出等待上限"
) || fail "等待和前台进度"
(
    source "$root/lib/enroll.sh" || exit 1
    cmd_invite() { printf '邀请 %s %s\n' "$1" "$2"; }
    _enroll_joined() { return "${JOINED_RC:-3}"; }
    cmd_add() { printf '接入 %s\n' "$1"; return "${ADD_RC:-0}"; }
    cmd_login() { printf '登录 %s\n' "$1"; }
    cmd_attach() { printf '接到 Orca %s\n' "$1"; }
    cmd_connect a --windows >"$tmp/steps" &&
        printf '邀请 a --windows\n接入 a\n登录 a\n接到 Orca a\n' | cmp - "$tmp/steps" || fail "四步没有接着做完"
    if ADD_RC=124 cmd_connect a --windows >"$tmp/steps"; then fail "接入暂停却报成功"; fi
    absent "$tmp/steps" '登录'
    # 再运行一次就接着做。那台电脑已经加入了，不再发邀请
    JOINED_RC=0 cmd_connect a >"$tmp/steps" && contains "$tmp/steps" '不用再粘贴' && absent "$tmp/steps" '邀请 a' &&
        contains "$tmp/steps" '接到 Orca a' || fail "加入过的还要再粘贴一次"
    if JOINED_RC=1 cmd_connect a >"$tmp/steps"; then fail "主力电脑断网了还往下做"; fi
    [ ! -s "$tmp/steps" ] || fail "主力电脑断网了还发邀请"
    printf 'HOST=100.x.y.z\nUSER=worker-a\nOS=darwin\nARCH=arm64\n' >"$HIVE_HOME/workers/a.conf"
    hive_ssh() { return "${SSH_RC:-0}"; }
    if SSH_RC=255 cmd_connect a >"$tmp/steps" 2>&1; then fail "那台睡着了还往下做"; fi
    contains "$tmp/steps" '工蜂 a 现在连不上' && absent "$tmp/steps" '接入 a' || fail "那台睡着了，没说清楚"
    cmd_connect a >"$tmp/steps" && contains "$tmp/steps" '以前接过' && absent "$tmp/steps" '邀请 a' && contains "$tmp/steps" '接入 a' || fail "接过的又发邀请"
    rm "$HIVE_HOME/workers/a.conf"
    # 前一台还没接完，又用同一个名字接第二台
    sleep 60 & mkdir "$HIVE_HOME/connect-a.lock" && : >"$HIVE_HOME/connect-a.lock/$!" || exit 1
    if cmd_connect a >"$tmp/steps" 2>&1; then fail "同一个名字接了两台"; fi
    contains "$tmp/steps" '就换个名字'
    absent "$tmp/steps" '邀请'
    kill "$!"; cmd_connect a --windows >"$tmp/steps" || fail "上次中断后不能再接"
) || exit 1
for field in reusable:false ephemeral:false preauthorized:true; do
    [ "$(json_get "$tmp/body" "capabilities.devices.create.${field%:*}")" = "${field#*:}" ] || fail "入网钥匙参数"
done
[ "$(json_get "$tmp/body" expirySeconds)" = 3600 ] || fail "有效期"
say "通过：初始化、重复运行、令牌验证、一次性邀请、换新邀请和复制核对"

for name in a b; do
    mkdir -p "$tmp/$name/.ssh" "$tmp/$name/hive/repos" || exit 1
    printf '%s\n' 'ssh-ed25519 placeholder keep-me' >"$tmp/$name/.ssh/authorized_keys"
    cat "$HIVE_HOME/keys/queen_ed25519.pub" >>"$tmp/$name/.ssh/authorized_keys" || exit 1
done
# a 的登录设置末尾没有换行，还有旧编码的字，b 是用 Bash 的老账号。
printf 'alias a=1 # \265\304' >"$tmp/a/.zprofile"
printf 'alias b=1\n' >"$tmp/b/.profile"
# 上次等远程登录时被中断，旧记录还在，那台电脑也暂时不在线。
printf 'HOST=old\nUSER=old\nOS=unknown\nARCH=unknown\n' >"$HIVE_HOME/workers/a.conf"
touch "$tmp/alone"
(
    source "$root/lib/enroll.sh"
    source "$tmp/app/lib/orca.sh"
    cmd_add() { echo 接着添加; }
    cmd_login() { :; }
    cmd_attach() { :; }
    cmd_connect a
) >"$tmp/log" 2>&1 && contains "$tmp/log" 接着添加 || { cat "$tmp/log"; fail "中断后始终要求用原名继续"; }
rm -f "$tmp/alone" "$tmp/waited" "$HIVE_HOME/workers/a.conf"
touch "$tmp/duplicate"
if BASH_ENV="$tmp/fast" hive add a >"$tmp/log" 2>&1; then fail "同名设备"; fi
contains "$tmp/log" '两台在线的电脑都叫工蜂 a'
mv "$tmp/duplicate" "$tmp/a/offline" || exit 1
BASH_ENV="$tmp/fast" hive add a >"$tmp/log" 2>&1
[ "$?" = 124 ] || fail "远程登录超时没有暂停"
contains "$tmp/log" '15 分钟'
contains "$tmp/log" '我先暂停等候'
[ -s "$cache" ] && [ -s "$saved" ] || fail "远程登录超时就删了邀请"
[ ! -e "$HIVE_HOME/workers/a.conf" ] && [ ! -s "$HIVE_HOME/ssh_config" ] || fail "首次连接失败没有撤回"
touch "$tmp/stopped"
BASH_ENV="$tmp/fast" hive add a >"$tmp/log" 2>&1
[ "$?" = 1 ] && contains "$tmp/log" '主力电脑的 Tailscale 没连上' || fail "主力电脑没联网却一直等另一台"
rm "$tmp/stopped"
mv "$tmp/a/offline" "$tmp/online" || exit 1
touch "$tmp/alone" "$tmp/a/late"
printf 'HOST=old\nUSER=old\nOS=unknown\nARCH=unknown\n' >"$HIVE_HOME/workers/a.conf"
echo 'sleep() { if [ -f "$FIXTURE/a/late" ]; then SECONDS=$((SECONDS + 550)); else SECONDS=$((SECONDS + 90)); fi; }' >"$tmp/fast"
BASH_ENV="$tmp/fast" hive add a && hive add a && hive add b >"$tmp/log" 2>&1 || fail "认领和重试"
[ ! -e "$cache" ] && [ ! -e "$saved" ] || fail "远程登录后没清理邀请"
[ -s "$folder/工蜂 c 的邀请.txt" ] || fail "接好一台，把另一台的邀请也删了"
[ -e "$tmp/a/tried" ] || fail "未重试远程登录"
[ -e "$tmp/waited" ] || fail "未等待第一台工蜂"
contains "$tmp/expiry" '/api/v2/device/node-a/key'
contains "$tmp/expiry" '/api/v2/device/3/key'
grep -Eq "未能关闭|可能需要重新连接" "$tmp/log" || fail "缺少过期警告"
say "通过：命令行模式、Peer 为空后继续等待、按设备名关闭密钥过期、失败仅警告"
contains "$HIVE_HOME/workers/a.conf" 'USER=worker-a'
contains "$HIVE_HOME/workers/a.conf" 'HOST=100.x.y.z'
contains "$HIVE_HOME/workers/a.conf" 'OS=darwin'
contains "$HIVE_HOME/ssh_config" 'ConnectTimeout 10'
contains "$HIVE_HOME/ssh_config" queen_ed25519
absent "$HIVE_HOME/ssh_config" swarm_ed25519
# -G 只解析独立配置，绝不发起连接。
/usr/bin/ssh -G -F "$HIVE_HOME/ssh_config" hive-a true >"$tmp/ssh-effective" || fail "解析蜂王 SSH 配置"
contains "$tmp/ssh-effective" 'user worker-a'
contains "$tmp/ssh-effective" "identityfile $HIVE_HOME/keys/queen_ed25519"
for name in a b; do
    remote="$tmp/$name/.hive"
    mode "$remote" 700
    [ ! -e "$remote/keys" ] && [ ! -e "$remote/secrets" ] && [ ! -e "$remote/ssh_config" ] || fail "工蜂多收了钥匙或连接配置"
    [ "$(cat "$remote/role")" = worker ] || fail "工蜂角色"
    keys="$tmp/$name/.ssh/authorized_keys"
    absent "$keys" hive-swarm
    contains "$keys" ' hive-queen'
    contains "$keys" 'keep-me'
    HOME="$tmp/$name" HIVE_HOME="$remote" "$remote/bin/hive" _worker codex-status >"$tmp/worker" || fail "工蜂入口"
    contains "$tmp/worker" "$tmp/$name/.local/bin:/opt/homebrew/bin:/usr/local/bin"
done
for name in a b; do
    for ((i=0; i<20; i++)); do [ ! -s "$tmp/$name/awake" ] || break; sleep 0.2; done
    grep -Fxq -- '-i -t 7200' "$tmp/$name/awake" || fail "接入时没让工蜂 $name 保持清醒"
done
path_line='export PATH="$PATH:$HOME/.local/bin" # HiveLAN'
printf 'alias a=1 # \265\304\n%s\n' "$path_line" | cmp - "$tmp/a/.zprofile" || fail "zsh 的登录设置"
printf 'alias b=1\n%s\n' "$path_line" | cmp - "$tmp/b/.profile" && [ ! -e "$tmp/b/.bash_profile" ] &&
    [ ! -e "$tmp/b/.zprofile" ] || fail "Bash 的登录设置"
hive list >"$tmp/list" && contains "$tmp/list" '已登录' || fail "登录状态"
hive status a >"$tmp/status" && contains "$tmp/status" 'a  在线' || fail "状态"
# 连不上时，先分清是主力电脑自己的事，还是那台电脑的事
touch "$tmp/b/offline"
if hive connect b >"$tmp/log" 2>&1; then fail "那台连不上也接着做"; fi
contains "$tmp/log" '工蜂 b 现在连不上'
contains "$tmp/log" '工蜂 b 重装过系统'
touch "$tmp/stopped"
if hive connect b >"$tmp/log" 2>&1; then fail "主力电脑没联网也接着做"; fi
contains "$tmp/log" '主力电脑的 Tailscale 没连上'
absent "$tmp/log" '睡着'
hive status b >"$tmp/log" && contains "$tmp/log" '主力电脑的 Tailscale 没连上' || fail "查状态时没说主力电脑没联网"
rm "$tmp/stopped" && sed -i.bak 's/^HOST=.*/HOST=hive-gone/' "$HIVE_HOME/workers/b.conf" || exit 1
if hive connect b >"$tmp/log" 2>&1; then fail "账号不对也接着做"; fi
contains "$tmp/log" '里没有工蜂 b'
contains "$tmp/log" '登录的是不是原来的账号'
contains "$tmp/log" '工蜂 b 重装过系统'
mv "$HIVE_HOME/workers/b.conf.bak" "$HIVE_HOME/workers/b.conf" && rm "$tmp/b/offline" || exit 1
say "通过：主力电脑没联网、换了账号、那台睡着了，各说各的"

# 上次停在半路的，再接时先看那台电脑是不是加入了、进不进得去。只是试一试，不留记录。
(
    source "$root/lib/common.sh"
    source "$root/lib/enroll.sh"
    mv "$HIVE_HOME/workers/a.conf" "$tmp/a.conf" || exit 1
    _enroll_joined a || fail "加入过的没认出来"
    touch "$tmp/a/offline"; _enroll_joined a
    [ "$?" = 3 ] && rm "$tmp/a/offline" || fail "进不去仍说加入过"
    touch "$tmp/stopped"; _enroll_joined a 2>"$tmp/log"
    [ "$?" = 1 ] && rm "$tmp/stopped" && contains "$tmp/log" '主力电脑的 Tailscale 没连上' || fail "主力电脑没联网却往下做"
    [ ! -e "$HIVE_HOME/workers/a.conf" ] && [ "$(grep ^Host "$HIVE_HOME/ssh_config")" = 'Host hive-b' ] &&
        [ -z "$(find "$HIVE_HOME" -name 'joined.*')" ] || fail "试完留下了记录"
    mv "$tmp/a.conf" "$HIVE_HOME/workers/" && _enroll_ssh_config "$HIVE_HOME/ssh_config"
) || exit 1

# 模拟 a 已读完旧列表但还没写回时，b 正在接入。
(
    source "$root/lib/common.sh"
    source "$root/lib/enroll.sh"
    original_home=$HIVE_HOME
    export HIVE_HOME="$tmp/parallel"
    mkdir -p "$HIVE_HOME/workers" || exit 1
    cp "$original_home/workers/a.conf" "$HIVE_HOME/workers/" || exit 1
    mv() {
        if [ "${PAUSE_WRITER:-0}" = 1 ]; then
            touch "$HIVE_HOME/a-before-write"
            sleep 2
        fi
        command mv "$@"
    }
    PAUSE_WRITER=1 _enroll_ssh_config "$HIVE_HOME/ssh_config" &
    writer=$!
    for ((i=0; i<30; i++)); do
        [ -f "$HIVE_HOME/a-before-write" ] && break
        sleep 0.1
    done
    [ -f "$HIVE_HOME/a-before-write" ] &&
        cp "$original_home/workers/b.conf" "$HIVE_HOME/workers/" &&
        _enroll_ssh_config "$HIVE_HOME/ssh_config" && wait "$writer" &&
        grep -Fxq 'Host hive-a' "$HIVE_HOME/ssh_config" &&
        grep -Fxq 'Host hive-b' "$HIVE_HOME/ssh_config"
) || fail "同时读写时丢了一台工蜂的 SSH 别名"
say "通过：同时写入 SSH 配置时保留两台工蜂的别名"

# a 重接的第二个别名不能指向本人起名为 a-2 的另一台。
(
    source "$root/lib/enroll.sh"
    export HIVE_HOME="$tmp/parallel"
    cp "$HIVE_HOME/workers/b.conf" "$HIVE_HOME/workers/a-2.conf" || exit 1
    for round in 1 2; do
        _orca_retire a && _enroll_ssh_config "$HIVE_HOME/ssh_config" || exit 1
        alias=$(_orca_alias a)
        /usr/bin/ssh -G -F "$HIVE_HOME/ssh_config" "$alias" true >"$tmp/ssh-effective" &&
            grep -Fxq 'hostname 100.x.y.z' "$tmp/ssh-effective" || fail "第 $round 次重接时 $alias 指向了另一台工蜂"
        [ "$alias" != "${previous:-}" ] || fail "又用了被删过的别名"
        previous=$alias
    done
    if (_enroll_name "${alias#hive-}") 2>"$tmp/log"; then fail "把已占用的别名给了新工蜂"; fi
    contains "$tmp/log" 换个名字
) || exit 1

# 逐段比较版本。状态查询只读，写入前台失败时不得继续安装。
remote="$tmp/a/.hive"
echo 0.10.0 >"$tmp/app/VERSION"
echo 0.9.99 >"$remote/VERSION"
hive add a >"$tmp/log" 2>&1 && cmp "$tmp/app/VERSION" "$remote/VERSION" || fail "重复添加未升级"
touch "$remote/lib/legacy.sh"
for version in 0.10.0 0.10.1 1.0.0 invalid; do
    echo "$version" >"$remote/VERSION"
    hive status a >"$tmp/log" 2>&1 && [ "$(cat "$remote/VERSION")" = "$version" ] &&
        [ -f "$remote/lib/legacy.sh" ] || fail "不应更新 $version"
done
echo 0.10.1 >"$tmp/app/VERSION"
echo 0.10.0 >"$remote/VERSION"
mkdir "$HIVE_HOME/update-a.lock" && touch "$HIVE_HOME/update-a.lock/$$" || exit 1
: >"$HIVE_HOME/connection.log"
hive status a >"$tmp/log" 2>&1 && contains "$tmp/log" '已登录' || fail "状态查询"
contains "$tmp/log" '需同步'
[ ! -s "$HIVE_HOME/connection.log" ] || fail "查询时尝试同步"
rm "$tmp/a/installed"
if hive add a >"$tmp/log" 2>&1; then fail "同步被锁住仍继续"; fi
contains "$tmp/log" '没能同步'
[ -e "$remote/lib/legacy.sh" ] && [ ! -e "$tmp/a/installed" ] || fail "同步失败仍安装"
unlink "$HIVE_HOME/update-a.lock/$$" && rmdir "$HIVE_HOME/update-a.lock" || exit 1
hive status a >"$tmp/log" 2>&1 && [ "$(cat "$remote/VERSION")" = 0.10.0 ] || fail "查状态改了版本"
mkdir -p "$remote/login/lock.d" && touch "$remote/login/lock.d/$$" || exit 1
if hive add a >"$tmp/log" 2>&1; then fail "登录中换了程序"; fi
contains "$tmp/log" '没能同步'
rm "$remote/login/lock.d/$$"
# 让暂存的入口正常，切换后回读 VERSION 却失败。
cat >"$tmp/bin/cat" <<'SH'
#!/bin/bash
if [ "${1:-}" = VERSION ] && [ -e lib/worker.sh ] && [ ! -e lib/legacy.sh ]; then echo invalid; exit; fi
exec /bin/cat "$@"
SH
chmod +x "$tmp/bin/cat"
if hive add a >"$tmp/log" 2>&1; then fail "回读版本错误仍继续"; fi
rm "$tmp/bin/cat"
contains "$tmp/log" '没能同步'
[ -e "$remote/lib/legacy.sh" ] && [ "$(cat "$remote/VERSION")" = 0.10.0 ] && [ ! -e "$tmp/a/installed" ] &&
    "$remote/bin/hive" help >/dev/null || fail "回读错误没恢复旧版"
hive add a >"$tmp/log" 2>&1 && cmp "$tmp/app/VERSION" "$remote/VERSION" || fail "前台重试更新"
echo 0.10.2 >"$tmp/app/VERSION"
# 一台离线时，另一台照常更新，结果不能报成全部成功。
rm "$tmp/a/installed" "$tmp/b/installed"
touch "$tmp/a/offline"
if hive update >"$tmp/log" 2>&1; then fail "有一台没更新却报成功"; fi
contains "$tmp/log" '已更新工蜂 b' && contains "$tmp/log" '更新 a 失败' && [ "$(cat "$remote/VERSION")" = 0.10.1 ] || fail "一台离线时的更新"
rm "$tmp/a/offline"
# 已经说清原因的，就别再让人去查网络。
touch "$tmp/a/full"
if hive update >"$tmp/log" 2>&1; then fail "工蜂存不下却报成功"; fi
contains "$tmp/log" '工蜂存不下文件' && contains "$tmp/log" '部分工蜂未更新' && absent "$tmp/log" '请检查连接' || fail "存不下时的更新"
rm "$tmp/a/full"
hive update || fail "更新"
[ -e "$tmp/a/installed" ] && [ -e "$tmp/b/installed" ] || fail "更新时没换工蜂的 Codex"
for name in a b; do cmp "$tmp/app/VERSION" "$tmp/$name/.hive/VERSION" || fail "版本"; done
say "通过：查找设备、连接失败撤回、重复认领、单向连接、状态和更新"

mkdir -p "$tmp/a/.local/bin" && ln -s /usr/bin/true "$tmp/a/.local/bin/codex" || exit 1
{ printf '100.x.y.z '; cat "$HIVE_HOME/keys/queen_ed25519.pub"; } >"$HIVE_HOME/known_hosts"
hive remove a || fail "移除"
absent "$HIVE_HOME/known_hosts" '100.x.y.z'
[ ! -d "$tmp/a/.hive" ] && [ -d "$tmp/a/hive/repos" ] && [ -L "$tmp/a/.local/bin/codex" ] || fail "移除范围"
[ ! -e "$tmp/b/.hive/ssh_config" ] || fail "改动了剩余工蜂"
printf 'alias a=1 # \265\304\n' | cmp - "$tmp/a/.zprofile" && contains "$tmp/b/.profile" "$path_line" || fail "移除时动了别的登录设置"
keys="$tmp/a/.ssh/authorized_keys"
absent "$keys" hive-
contains "$keys" keep-me
grep -q ' hive-queen$' "$keys".hive-bak-* || fail "移除前备份"
touch "$tmp/b/offline"
hive list >"$tmp/list" && contains "$tmp/list" '离线' || fail "离线状态"
touch "$tmp/stopped"
hive status b >"$tmp/list" && contains "$tmp/list" '请先打开它并连接' || fail "主力电脑没联网，却说工蜂离线"
rm "$tmp/stopped"
if hive remove b >"$tmp/log" 2>&1; then fail "离线误删"; fi
[ -f "$HIVE_HOME/workers/b.conf" ] || fail "离线没有保留记录"
hive remove b --force >"$tmp/log" 2>&1 || fail "强制移除"
contains "$tmp/log" '可能仍允许主力电脑连接'
contains "$tmp/log" '请在 Tailscale 里删掉那台设备'
[ ! -f "$HIVE_HOME/workers/b.conf" ] && [ ! -s "$HIVE_HOME/ssh_config" ] &&
    [ -f "$tmp/b/.hive/role" ] && [ ! -e "$HOME/.ssh" ] || fail "强制移除范围"
say "通过：备份、移除、保留项目、离线和强制本地移除"
