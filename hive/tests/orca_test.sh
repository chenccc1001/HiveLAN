#!/bin/bash
set -u
source "$(dirname "$0")/helper.sh" || exit 1
export HIVE_LANG=zh
umask 077
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" HIVE_HOME="$tmp/hive home"
source "$root/lib/common.sh" || exit 1
# 即使本机装有 Orca，也只访问临时目录。
sed 's|app=/Applications/Orca.app|app="$HOME/Applications/Orca.app"|' "$root/lib/orca.sh" >"$tmp/orca.sh" || exit 1
# shellcheck source=lib/orca.sh
source "$tmp/orca.sh" || exit 1
template="$HOME/Applications/Orca.app/Contents/Resources/orcad-template"
cd "$tmp" || exit 1
reject() {
    if (orca_node_asset "$1") >out 2>err; then fail "接受错误清单 $2"; fi
    [ ! -s out ] || fail "失败时仍有输出"
}
reject arm64 没有桌面应用
grep -q '拖到.*应用程序' err || fail "未提示安装桌面应用"
mkdir -p "$template" || exit 1
reject arm64 空目录
[ ! -s err ] || fail "清单读不懂时由调用方提示"
reject unknown 未知芯片
# 照真的 Orca 摆放：各系统的记录写在同一个 orcad.js 的一行里，摘要文件按芯片分目录。
records='"linux-x64-glibc":{source:"official",archive:"node-v1.2.3-linux-x64.tar.gz",archiveSha256:"'$(printf %064d 1)'",executableSha256:"'$(printf %064d 2)'",executableSize:1}'
for cpu in arm64 x64; do
    case $cpu in arm64) v=22.3.4 ;; *) v=25.6.7 ;; esac
    pkg="node-v$v-darwin-$cpu"
    mkdir -p "$template/targets/darwin-$cpu" "$pkg/bin" || exit 1
    printf '#!/bin/bash\necho v%s\n' "$v" >"$pkg/bin/node"
    tar -czf "$cpu.part" "$pkg/bin/node" || exit 1
    records="$records,\"darwin-$cpu\":{source:\"official\",archive:\"$pkg.tar.gz\",archiveSha256:\"$(digest "$cpu.part")\",executableSha256:\"$(digest "$pkg/bin/node")\",executableSize:122586e3}"
done
printf '"use strict";\nvar t={%s},n=1;\n' "$records" >"$template/orcad.js"
cp "$template/orcad.js" good
for arch in arm64 x86_64; do
    case $arch in arm64) cpu=arm64; v=22.3.4 ;; *) cpu=x64; v=25.6.7 ;; esac
    marker="$template/targets/darwin-$cpu/.runtime-node"
    pkg="node-v$v-darwin-$cpu"
    key=node-$arch
    bin=$(digest "$pkg/bin/node"); pack=$(digest "$cpu.part")
    reject "$arch" 缺少摘要文件
    echo "$pack" >"$marker"
    reject "$arch" 摘要对不上
    printf '%s\n\n' "$bin" >"$marker"
    orca_node_asset "$arch" >out && [ ! -s out ] && [ "$version" = "$v" ] &&
        [ "$node_sha" = "$bin" ] && [ "$sha" = "$pack" ] && [ "$archive" = "$pkg.tar.gz" ] &&
        [ "$urls" = "https://npmmirror.com/mirrors/node/v$v/$archive https://nodejs.org/dist/v$v/$archive" ] || fail "读取 $arch"
    cat good good >"$template/orcad.js"
    reject "$arch" 同一芯片有两条记录
    mv "$template/orcad.js" "$template/targets/darwin-$cpu/"
    reject "$arch" 清单换了位置
    rm "$template/targets/darwin-$cpu/orcad.js"
    cp good "$template/orcad.js"
    cache="$HOME/.orca-remote/runtimes/node-$bin"
    for round in 1 2; do
        worker_orca_node_install "$key" "$cpu.part" >out && worker_orca_node_ready "$key" >>out &&
            [ ! -s out ] && [ -f "$cache/.verified" ] && [ ! -s "$cache/.verified" ] &&
            [ "$(readlink "$HIVE_HOME/opt/node/current")" = "$v" ] &&
            cmp "$pkg/bin/node" "$HIVE_HOME/opt/node/current/bin/node" && [ -s "$cpu.part" ] || fail "安装 $arch 第 $round 次"
        rm "$cache/.verified" || exit 1
        if worker_orca_node_ready "$key"; then fail "缺少标记"; fi
    done
    touch "$cache/.verified"
    chmod -x "$cache/bin/node"
    if worker_orca_node_ready "$key"; then fail "缺少执行权限"; fi
    chmod +x "$cache/bin/node"
    echo broken >>"$cache/bin/node"
    if worker_orca_node_ready "$key"; then fail "缓存损坏"; fi
    printf '#!/bin/bash\ntouch ran\necho v%s\n' "$v" >"$pkg/bin/node"
    tar -czf bad.part "$pkg/bin/node" || exit 1
    if worker_orca_node_install "$key" bad.part || [ -e ran ]; then fail "执行了错误文件"; fi
done
echo "通过：两种架构、清单校验、重复安装和损坏缓存"

# 接到 Orca。替身 orca 从文件里读列表并记下每条命令，替身 osascript 就是看着小窗口操作的用户。
mkdir -p bin state "$HIVE_HOME/workers" "$HOME/.ssh" || exit 1
cp "$root/MAIN.md" "$HIVE_HOME/" || exit 1
printf 'HOST=100.x.y.z\nUSER=worker-a\nOS=darwin\n' >"$HIVE_HOME/workers/a.conf"
cat >bin/orca <<'SH'
#!/bin/bash
cd "$STATE" || exit 1
printf '%s｜' "$@" >>calls; echo >>calls
[ ! -e dead ] || exit 1
case "$1 $2" in
    'host list') echo "{\"result\":{\"hosts\":[{\"kind\":\"local\",\"name\":\"this machine\",\"id\":\"local\"}$(cat rows 2>/dev/null)]}}" ;;
    'environment list') echo "{\"result\":{\"environments\":[{\"id\":\"paired\"}$(cat envs 2>/dev/null)]}}" ;;
    'status --environment') echo "{\"result\":{\"runtime\":{\"reachable\":$(cat "reach-$3" 2>/dev/null || echo false)}}}" ;;
    'agent list') echo "{\"result\":{\"agents\":[$(cat agents 2>/dev/null)]}}" ;;
    'agent launch') echo '{"result":{"outcome":{"kind":"structured","sessionId":"chat-1"}}}' ;;
    'chat rename') echo "{\"result\":{\"applied\":${APPLIED:-true}}}" ;;
    'terminal list') echo '{"result":{"terminals":[{"handle":"t1"},{"handle":"t2"}]}}' ;;
    'host rm') sed "s/,{[^}]*\"id\":\"${4#ssh:}\"[^}]*}//" rows >rows.new && mv rows.new rows; echo '{"result":{}}' ;;
    *) echo '{"result":{}}' ;;
esac
SH
cat >bin/osascript <<'SH'
#!/bin/bash
cd "$STATE" || exit 1
title=${@: -5:1} ok=${@: -4:1} text=${@: -3:1} until=${@: -2:1} cancel=${@: -1}
printf '%s\n' "$title" "$ok" "$text" "$cancel" >>window
row=',{"kind":"ssh","name":"hive-a","id":"h1","connectionStatus":"%s"}'
case ${USER_DOES:-connect} in
    quit) touch dead ;;
    restart) touch dead; /bin/sleep 0.3; rm dead; "$CONNECT" ;;
    again) if [ ! -e again ]; then touch again; echo "$ok"; exit; fi; "$CONNECT" ;;
    cancel) echo; exit ;;
    blocked) ( /bin/sleep 0.3; "$CONNECT" ) >/dev/null 2>&1 & exit 1 ;;
    gone) printf "$row" connected >rows
        for ((i=0; i<200; i++)); do ! ls "$HIVE_HOME"/attach.*/done >/dev/null 2>&1 || break; /bin/sleep 0.05; done
        printf "$row" connecting >rows ;;
    offline) printf "$row" error >rows ;;
    timeout) printf "$row" connecting >rows
        n=$(grep -c '^host｜list' calls)
        for ((i=0; i<200; i++)); do (( $(grep -c '^host｜list' calls) < n + 2 )) || break; /bin/sleep 0.05; done
        printf ',{"kind":"ssh","name":"hive-a","id":"h1","connected":false}' >rows ;;
    *) "$CONNECT" ;;
esac
for ((i=0; i<200; i++)); do [ ! -e "$until" ] || { echo closed >>window; echo; exit; }; /bin/sleep 0.05; done
echo stuck >>window
SH
# 点了“连接”以后，Orca 先连上，等这边看见了，才在那边准备好
cat >bin/connected <<'SH'
#!/bin/bash
cd "$STATE" || exit 1
printf ',{"kind":"ssh","name":"%s","id":"h1","connected":true,"connectionStatus":"connected"},{"kind":"environment","name":"hive-a","id":"e1"}' "${ROW:-hive-a}" >rows
for ((i=0; i<200; i++)); do ! ls "$HIVE_HOME"/attach.*/done >/dev/null 2>&1 || break; /bin/sleep 0.05; done
printf ',{"id":"e1","orcadDeployment":{"sshTargetId":"h1"}},{"id":"e9","orcadDeployment":{"sshTargetId":"other"}}' >envs
echo true >reach-e1
SH
printf '#!/bin/bash\nexec /bin/sleep 0.05\n' >bin/sleep
printf '#!/bin/bash\necho "{\\"BackendState\\":\\"${NET:-Running}\\",\\"Peer\\":{\\"one\\":{\\"TailscaleIPs\\":[\\"100.x.y.z\\"]}}}"\n' >bin/tailscale
export STATE="$tmp/state" CONNECT="$tmp/bin/connected" ORCA_CLI_COMMAND="$tmp/bin/orca" HIVE_SSH_SHIM="$tmp/shim"
cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
if [[ $2 == *工蜂练习* && -n ${BAD:-} ]]; then printf '%s\n' "$BAD"; exit; fi
if [[ -n ${DROP:-} ]]; then exit 255; fi
HOME="$HOME/$1" /bin/zsh -fc "$2"
SH
chmod +x bin/* "$HIVE_SSH_SHIM" || exit 1
for A in a b; do
    mkdir -p "$HOME/$A/.hive" "$HOME/$A/.ssh" && echo worker >"$HOME/$A/.hive/role" || exit 1
done
hive() { PATH="$tmp/bin:$PATH" "$root/bin/hive" "$@"; }
reset() { rm -rf state && mkdir state; }

# 原来同名的 SSH 别名不能被新接的工蜂顶掉。
(
    source "$root/lib/enroll.sh"
    export HOME="$tmp/conflict"
    mkdir -p "$HOME/.ssh"
    printf 'Host other hive-a\n  HostName my-server\nHost *\n  User me' >"$HOME/.ssh/config"
    touch state/dead
    cmd_attach a >out 2>err
    rm state/dead
    /usr/bin/ssh -G -F "$HOME/.ssh/config" hive-a true >effective || exit 1
    contains effective 'hostname my-server'
    contains err '换个名字'
    printf '\357\273\277Host "HIVE-A"\r\n' >"$HOME/.ssh/config"
    _enroll_taken hive-a || fail "带标记的同名设置没认出来"
) || fail "工蜂顶掉了本人原来的同名电脑"
# 配置是链接时保留链接和权限。不能写就停，不给本人改权限。
(
    source "$root/lib/enroll.sh"
    export HOME="$tmp/linked"
    mkdir -p "$HOME/.ssh"
    cfg=$HOME/.ssh/config
    printf '\357\273\277Host *\r\n  User me' >original
    cp original settings && ln -s "$tmp/settings" "$cfg" || exit 1
    chmod 400 settings
    if _orca_include 2>/dev/null; then fail "写入了只读配置"; fi
    cmp original settings || exit 1
    chmod 644 settings
    _orca_include && [ -L "$cfg" ] && mode settings 644 || fail "更改了本人链接的权限"
    printf 'Host *\r\n  User me' | cmp - <(tail -n +3 "$cfg") || fail "没有保留原文或留下了 BOM"
    printf 'Include "%s/ssh_config"\r\n\r\nHost *\r\n  User me' "$HIVE_HOME" >crlf
    cp crlf settings && _orca_include && cmp crlf settings || fail "Windows 换行时重复加入配置"
) || exit 1
# 两台第一次同时接入。第一台查完还没写，第二台也来查。
(
    source "$root/lib/enroll.sh"
    touch state/dead
    export HOME="$tmp/parallel"
    mkdir -p "$HOME/.ssh"
    printf 'Host *\n  User me' >original
    cp original "$HOME/.ssh/config"
    grep() {
        local rc
        command grep "$@"; rc=$?
        if [ "$1" = -Fxq ] && [ "${!#}" = "$HOME/.ssh/config" ] && [ ! -e checked ]; then
            touch checked
            /bin/sleep 0.5
        fi
        return "$rc"
    }
    cp "$HIVE_HOME/workers/"{a,b}.conf
    cmd_attach a >/dev/null 2>&1 &
    first=$!
    for ((i=0; i<100; i++)); do [ ! -e checked ] || break; /bin/sleep 0.02; done
    cmd_attach b >/dev/null 2>&1
    wait "$first"
    rm state/dead "$HIVE_HOME/workers/b.conf"
    [ "$(grep -c '^Include ' "$HOME/.ssh/config")" = 1 ] &&
        tail -n +3 "$HOME/.ssh/config" | cmp - original && cmp original "$HOME"/.ssh/config.hive-bak-*
) || fail "同时接入重复写了 Include 或覆盖原始备份"
printf 'Host my-server\n  User me\n' >"$HOME/.ssh/config" && cp "$HOME/.ssh/config" mine || exit 1
hive attach a >out 2>err || { cat out err; fail "没接到 Orca"; }
[ "$(head -1 "$HOME/.ssh/config")" = "Include \"$HIVE_HOME/ssh_config\"" ] && tail -n +3 "$HOME/.ssh/config" | cmp - mine || fail "动了本人原来的连接设置"
cmp mine "$HOME"/.ssh/config.hive-bak-* && mode "$HOME/.ssh/config" 600 || fail "没有备份"
contains "$HIVE_HOME/ssh_config" 'Host hive-a'
contains state/window '找到“hive-a”那一行，把鼠标移上去，点右边的“连接”'
contains state/window closed
absent state/window 'Remote hosts'
absent state/window 'Connect'
cp state/window chinese-window
(
    export HIVE_LANG=en
    rm state/window
    (cd "$tmp" && PATH="$tmp/bin:$PATH" USER_DOES=cancel _orca_ask hive-a "$tmp")
    contains state/window 'Click Connect in Orca'
    contains state/window 'Settings'
    contains state/window 'Remote hosts'
    contains state/window 'Sync ~/.ssh/config'
    contains state/window 'Back to app'
    contains state/window 'Still missing hive-a'
    contains state/window Cancel
    no_han state/window
) || fail "英文窗口按钮名"
mv chinese-window state/window
contains out "‘设置 → 远程主机’"
contains out "点左上角的‘返回应用’"
[ "$(tail -1 out)" = '工蜂 a 接好了。' ] && [ ! -s err ] || fail "接好以后说得不对"
Q=$(cat "$HIVE_HOME/practice-path")
{ IFS= read -r H; IFS= read -r E; IFS= read -r W; IFS= read -r card; } <"$Q/.hive-orca-a.txt"
[ "$H $E" = 'h1 e1' ] && [[ $card =~ ^示例卡-[a-zA-Z0-9]{6}$ && $W = "$HOME/a/"* && -f $W/$card && ! -s $W/$card ]] || fail "记录不符"
[ "$(ls -A "$W")" = "$card" ] && cmp "$root/MAIN.md" "$Q/入门指引.md" && cmp "$root/VERSION" "$HOME/a/.hive/VERSION" || fail "目录不符"
absent out "$card"; absent "$Q/入门指引.md" "$card"
contains "$Q/AGENTS.md" '先读这里的《入门指引.md》'
contains "$Q/AGENTS.md" '就是 main-蜂王，替本人'
mode "$Q/.hive-orca-a.txt" 600
contains state/calls "repo｜add｜--environment｜e1｜--path｜${W}｜--kind｜folder｜--json｜"
contains state/calls "repo｜add｜--environment｜local｜--path｜${Q}｜--kind｜folder｜--json｜"
find "$HIVE_HOME" -name 'attach.*' | grep . && fail "留下了临时文件夹"

rm state/window; cp "$Q/.hive-orca-a.txt" record; cp "$HOME/.ssh/config" config
hive attach a >out 2>err && [ ! -e state/window ] && cmp record "$Q/.hive-orca-a.txt" && cmp config "$HOME/.ssh/config" &&
    [ "$(cat out)" = '工蜂 a 接好了。' ] && [ "$(ls -A "$W")" = "$card" ] || fail "已经接好的又来一遍"

reset
if USER_DOES=cancel hive attach a >out 2>err; then fail "取消了还算接好"; fi
contains err '请告诉我“继续”'
reset
if DROP=1 hive attach a >out 2>err; then fail "那台睡着了也算接好"; fi
contains err '工蜂 a 现在连不上'; [ ! -e state/window ] || fail "那台睡着了还请本人去点"
if DROP=1 NET=Stopped hive attach a >out 2>err; then fail "主力电脑没联网也算接好"; fi
contains err '主力电脑的 Tailscale 没连上'; absent err 睡着
printf ',{"kind":"ssh","name":"hive-a","id":"h1","connected":false,"connectionStatus":"reconnecting"}' >state/rows
( /bin/sleep 0.5; "$CONNECT" ) &
hive attach a >out 2>err && [ ! -e state/window ] || fail "Orca 正在自己连，还弹了小窗口"
wait
reset; touch state/dead
if hive attach a >out 2>err; then fail "Orca 没开也算接好"; fi
contains err '请在主力电脑上打开 Orca'
reset
# 等待中途 Orca 退出了。让测试里的时间快走，避免真的等半小时。
echo 'sleep() { /bin/sleep 0.1; SECONDS=$((SECONDS + 600)); }' >fast
if USER_DOES=quit BASH_ENV="$tmp/fast" hive attach a >out 2>err; then fail "Orca 退出仍说接好了"; fi
contains state/window closed
contains err 'Orca 没有回应'
contains err '更新 Orca'
absent err '还没等到你点'
reset
# Orca 更新时会重开一下，等它回来就接着走
mv "$HIVE_HOME/practice-path" state/path
HIVE_LANG=en USER_DOES=restart hive attach a >out 2>err && contains out '工蜂 a 接好了' || { cat out err; fail "Orca 重开一下就不等了"; }
contains out "点左上角的‘Back to app’"
no_han state/window
english=$(cat "$HIVE_HOME/practice-path")
[[ ${english##*/} = Hive-practice.* && $(sed -n 4p "$english/.hive-orca-a.txt") = card-?????? ]] || fail "英文系统上，练习文件夹还是中文名"
contains "$english/AGENTS.md" '就是 main-queen，替本人'
mv state/path "$HIVE_HOME/practice-path"
reset
if USER_DOES=offline hive attach a >out 2>err; then fail "没连上也算接好"; fi
contains err 'Orca 没能连上工蜂 a'; contains state/window closed
reset
# 头一次就没连上，Orca 只在那一行写红字，清单里没有状态。不能一直说还在等本人点
echo 'sleep() { /bin/sleep 0.1; SECONDS=$((SECONDS + 15)); }' >fast
if USER_DOES=timeout BASH_ENV="$tmp/fast" hive attach a >out 2>err; then fail "连接超时也算接好"; fi
contains err 'Orca 没能连上工蜂 a'; absent err '还没等到你点'; contains state/window closed
reset
# 连上以后那台睡着了：Orca 一直在重连，一分半就说清楚，不等满十五分钟
echo 'sleep() { /bin/sleep 0.1; SECONDS=$((SECONDS + 40)); }' >fast
if USER_DOES=gone BASH_ENV="$tmp/fast" hive attach a >out 2>err; then fail "中途断开了也算接好"; fi
contains out 'Orca 连上工蜂 a 了'; contains err 'Orca 和工蜂 a 断开了'; contains state/window closed
reset
USER_DOES=blocked hive attach a >out 2>err || fail "小窗口打不开就停了"
contains out '小窗口没能打开，照上面这句做就行'
reset
printf ',{"kind":"ssh","name":"工蜂 a","id":"h1","connected":false}' >state/rows
ROW='工蜂 a' hive attach a >out 2>err || fail "旧版手工加的那一行没接着用"
contains state/window '找到“工蜂 a”那一行'

# 那一行明明在，只是没看见。Orca 不会给同一台电脑再加一行，换了名字就再也等不到
reset
printf ',{"kind":"ssh","name":"hive-a","id":"h1","connected":false}' >state/rows
USER_DOES=again hive attach a >out 2>err || { cat out err; fail "点错一次就接不上了"; }
contains state/window '“hive-a”已经在“远程主机”那一页里了'
[ ! -e "$HIVE_HOME/retired" ] || fail "那一行还在就换了名字"
# 那一行在 Orca 里被删掉过，同名的不会再出现，说一声就换个名字
reset
USER_DOES=again ROW=hive-a-2 hive attach a >out 2>err || { cat out err; fail "换了名字还是接不上"; }
contains "$HIVE_HOME/ssh_config" 'Host hive-a hive-a-2'
contains state/window '找到“hive-a-2”那一行'
contains state/window '以前自己把这台电脑加进过 Orca'
echo "通过：接到 Orca 只加一行设置，窗口自己关，换名、取消、没开、连不上都说得清"

# 练习只开一个 main-蜂王。
mkdir -p "$HOME/.agents/skills/orchestration" && rm -f state/calls || exit 1
export ROW=hive-a-2
hive practice a 中文 >out 2>err || { cat out err; fail "没打开 main-蜂王"; }
contains state/calls 'skills｜install｜--skill｜orchestration｜--agent｜codex｜'
contains state/calls "agent｜launch｜--environment｜local｜--agent｜codex｜--worktree｜path:${Q}｜--surface｜chat｜--focus｜--prompt｜本人已要求一次只读练习。工蜂 a，练习目录「${W##*/}」"
contains state/calls 'chat｜rename｜--environment｜local｜--session｜chat-1｜--name｜main-蜂王｜'
contains state/calls '用中文回复'
contains out '等工蜂 a 报回文件名'
contains out 'main-蜂王 打开了'
absent out '第一次派活成功'
absent out "$card"
rm state/calls
HIVE_LANG=en hive practice a English >out 2>err || fail "没有打开英文练习"
contains state/calls 'Reply in English.'
contains state/calls 'chat｜rename｜--environment｜local｜--session｜chat-1｜--name｜main-queen｜'
contains out 'main-queen 打开了'
absent out 'main-蜂王'
contains out '等工蜂 a 报回文件名'
absent out '第一次派活成功'
sed -n 's/^.*｜--prompt｜\(.*\)｜$/\1/p' state/calls | sed "s@${W##*/}@worker-practice@g" >english-prompt
no_han english-prompt
echo 说明 >"$HOME/.agents/skills/orchestration/SKILL.md"
printf '{"title":"main-蜂王","orcaSessionId":"chat-1"}' >state/agents; rm state/calls
hive practice a >out 2>err && contains out '已经开着了' && absent state/calls launch && absent state/calls rename && absent state/calls skills || fail "又开了一个"
# 升级上来的英文系统，聊天还是老名字。照旧认得，也照它实际的名字说
HIVE_LANG=en hive practice a English >out 2>err && contains out 'main-蜂王 已经开着了' && absent state/calls launch && absent state/calls rename || fail "不认得旧名字的聊天"
printf '{"title":"新聊天","orcaSessionId":"chat-7"}' >state/agents
hive practice a >out 2>err && absent state/calls launch && contains state/calls 'chat｜rename｜--environment｜local｜--session｜chat-7｜--name｜main-蜂王｜' || fail "没补上改名"
rm state/calls
printf '{"title":"本人的聊天","orcaSessionId":"other"},{"title":"main-蜂王","orcaSessionId":"chat-1"}' >state/agents
hive practice a >out 2>err && absent state/calls rename && absent state/calls launch || fail "已有蜂王却改了另一个聊天的名字"
printf '{"title":"新聊天","orcaSessionId":"chat-7"}' >state/agents
if APPLIED=false hive practice a >out 2>err; then fail "改名失败却请本人去找 main-蜂王"; fi
contains err '没能改名'
absent state/calls launch
if hive practice 2>/dev/null || hive practice 没有 2>/dev/null; then fail "接受错误的工蜂名"; fi
echo "通过：练习只开一个 main-蜂王，来不及改名就补上"
unset ROW

# 练习文件夹。两台工蜂共用一个蜂王文件夹，旧资料用不上就另备一份，不停下，也不动工蜂上原来的文件夹。
cp "$HIVE_HOME/workers/"{a,b}.conf || exit 1
source "$root/lib/enroll.sh"
folders() ( export PATH="$tmp/bin:$PATH" HIVE_ROOT="$root"; _orca_folders "$@" )
folders b ssh-b env-b >out && [ ! -s out ] && cmp record "$Q/.hive-orca-a.txt" || fail "第二台"
old=$(sed -n 3p "$Q/.hive-orca-b.txt") && kept=$(ls -A "$old") && W=$old || exit 1
if DROP=1 folders b ssh-b env-b 2>/dev/null; then fail "连不上也当成准备好了"; fi
for bad in relative/示例卡-abcdef /folder /folder/other $'/folder\n/示例卡-abcdef'; do
    if BAD=$bad folders b ssh-b3 env-b 2>/dev/null; then fail "接受错误卡片路径"; fi
done
rm "$Q/入门指引.md"
folders b ssh-b env-b && cmp "$root/MAIN.md" "$Q/入门指引.md" && [ "$(sed -n 3p "$Q/.hive-orca-b.txt")" = "$W" ] || fail "只删了教程，却丢了原来的练习目录"
echo 用户改过的教程 >"$Q/入门指引.md"; echo 用户改过的 >"$Q/AGENTS.md"
renew() {
    folders b "$1" "$2" || fail "$3，没能重新准备"
    new=$(sed -n 3p "$Q/.hive-orca-b.txt")
    [[ $new = "$HOME/b/"* && $new != "$W" ]] || fail "$3，还在用旧文件夹"
    card=$(ls -A "$new")
    [[ $card =~ ^示例卡-[a-zA-Z0-9]{6}$ ]] && printf '%s\n' "$1" "$2" "$new" "$card" | cmp - "$Q/.hive-orca-b.txt" || fail "$3，记录不符"
    W=$new
}
renew ssh-b2 env-b '在 Orca 里删掉重加过'
renew ssh-b2 env-b2 '工蜂那边重装过'
[ "$(ls -A "$old")" = "$kept" ] || fail "动了旧文件夹"
rm -r "$W"
renew ssh-b2 env-b2 '工蜂上的文件夹删了'
rm "$W/$card" && mkdir "$W/$card" || exit 1
renew ssh-b2 env-b2 '卡片变成同名文件夹'
printf '%s\n' ssh-b2 env-b2 "$W" 其他文件 >"$Q/.hive-orca-b.txt"
renew ssh-b2 env-b2 '记录坏了'
printf '%s\n' ssh-b2 env-b2 "$W" >"$Q/.hive-orca-b.txt"
renew ssh-b2 env-b2 '旧版只有三行'
cmp record "$Q/.hive-orca-a.txt" && [ "$(cat "$Q/入门指引.md" "$Q/AGENTS.md")" = $'用户改过的教程\n用户改过的' ] || fail "动了别的资料"
rm -r "$Q" "$HIVE_HOME/practice-path"
folders a h1 e1 & folders b ssh-b env-b; wait "$!" && Q=$(cat "$HIVE_HOME/practice-path") &&
    [ -f "$Q/.hive-orca-a.txt" ] && [ -f "$Q/.hive-orca-b.txt" ] && [ "$(find "$HOME" -maxdepth 1 -name '蜂群练习.*' | wc -l)" -eq 1 ] || fail "同时准备两台，各建了一个蜂王文件夹"
echo "通过：两台工蜂各有一张空卡，名字只记在蜂王，旧资料用不上就另备一份"

# 移除时先让 Orca 从那台电脑退出，再删那一行，最后才清工蜂。
printf 'HIVE_ROLE=queen\n' >"$HIVE_HOME/config"; rm -f state/calls "$HIVE_HOME/retired"
mkdir -p "$HIVE_HOME/keys" && echo 'ssh-ed25519 AAAA hive-queen' >"$HIVE_HOME/keys/queen_ed25519.pub" || exit 1
printf ',{"kind":"ssh","name":"hive-a","id":"h1","connected":true,"connectionStatus":"connected"}' >state/rows
if DROP=1 hive remove a >out 2>err; then fail "离线也移除了"; fi
[ ! -e state/calls ] && [ -f "$HIVE_HOME/workers/a.conf" ] || fail "离线时动了 Orca"
hive remove a >out 2>err || { cat out err; fail "移除"; }
grep -E '^(terminal|environment.stop|host.rm)' state/calls | cut -d｜ -f1-6 >steps
printf '%s\n' 'terminal｜list｜--environment｜e1｜--json｜' 'terminal｜close｜--environment｜e1｜--terminal｜t1' 'terminal｜close｜--environment｜e1｜--terminal｜t2' \
    'environment｜stop｜--environment｜e1｜--yes｜--json' 'host｜rm｜--host｜ssh:h1｜--json｜' | cmp - steps || { cat steps; fail "移除的顺序"; }
[ "$(cat "$HIVE_HOME/retired")" = a ] && [ ! -e "$Q/.hive-orca-a.txt" ] && [ -e "$Q/.hive-orca-b.txt" ] && [ ! -e "$HOME/a/.hive" ] || fail "移除后的记录"
# “还是没有”点早了，Orca 里新旧两行都在，两行都删，名字只往后排一次
cp record "$Q/.hive-orca-a.txt"
printf 'HOST=100.x.y.z\nUSER=worker-a\nOS=darwin\n' >"$HIVE_HOME/workers/a.conf"
mkdir -p "$HOME/a/.hive" && echo worker >"$HOME/a/.hive/role" || exit 1
printf ',{"kind":"ssh","name":"hive-a","id":"h1"},{"kind":"ssh","name":"my-server","id":"h7"},{"kind":"ssh","name":"hive-a-2","id":"h2"}' >state/rows; rm state/calls
hive remove a >out 2>err || { cat out err; fail "有两行时移除"; }
[ "$(cat state/rows)" = ',{"kind":"ssh","name":"my-server","id":"h7"}' ] || { cat state/rows; fail "旧的那一行还留在 Orca 里"; }
[ "$(grep -c 'environment｜stop' state/calls)" = 1 ] && [ "$(cat "$HIVE_HOME/retired")" = $'a\na' ] || fail "删两行时多做了事"
printf ',{"kind":"ssh","name":"hive-b","id":"h1"}' >state/rows; rm state/calls
DROP=1 hive remove b --force >out 2>err && contains state/calls 'environment｜forget｜--environment｜e1｜--yes｜' && absent state/calls terminal && contains state/calls 'host｜rm｜' || fail "那台电脑不在了，没能只在这边忘掉"
# Orca 没开时强制移除也必须收回派活记录，否则蜂王仍能从旧记录找到它。
cp record "$Q/.hive-orca-a.txt"
printf 'HOST=hive-a\nUSER=worker-a\nOS=darwin\n' >"$HIVE_HOME/workers/a.conf"
touch state/dead
hive remove a --force >out 2>err && contains err '没能删掉' && [ ! -f "$Q/.hive-orca-a.txt" ] ||
    fail "强制移除后留下派活记录"
echo "通过：移除时先退出 Orca，离线就停，那台不在了只在这边忘掉"

grep -Fq '.hive-orca-a.txt' "$root/MAIN.md" && grep -Fq 'orcadDeployment.sshTargetId' "$root/MAIN.md" || fail "教程未核对记录"
contains "$root/SKILL.md" '把鼠标移到 `hive-a` 那一行，点“连接”'
contains "$root/SKILL.md" '都原样再运行一次这条命令'
contains "$root/SKILL.md" 'hive invite a --new'
for guide in SKILL.md MAIN.md; do contains "$root/$guide" "每个单引号写成 \`'\\''\`"; done
contains "$root/SKILL.md" '另一个名字（hive-b）'
contains "$root/SKILL.md" '工蜂上已有另一份 Codex'
# Codex 默认只把名字和位置给 AI 看，说明文字不给，名字要一看就懂
contains "$root/SKILL.md" 'name: hivelan-connect-worker-computers'
contains "$root/SKILL.md" '只要求接入就到此为止，不派活'
contains "$root/SKILL.md" '.local/bin/hive practice a'
for state in starting ready start_unknown stopping stop_unknown; do
    grep -Fq '`'"$state"'`' <<<"$(grep -F 'orca orchestration worker-list --environment local --include-remote --json' "$root/SKILL.md")" || fail "移除工蜂时漏了状态 $state"
done
contains "$root/SKILL.md" 'hive practice a 中文'
contains "$root/SKILL.md" 'hive practice a English'
contains "$root/MAIN.md" '用本人的语言说'
contains "$root/MAIN.md" '只有文件名原样保留'
absent "$root/MAIN.md" '才原样说'
for readme in "$root/../README.md" "$root/../README_EN.md"; do
    grep -Eq 'Hive-practice.*蜂群练习|蜂群练习.*Hive-practice' "$readme" || fail "$readme 没有并列两种练习文件夹名"
done
contains "$root/MAIN.md" '不把卡片名'
contains "$root/MAIN.md" '逐字相同'
contains "$root/MAIN.md" 'task-list --environment local'
contains "$root/MAIN.md" '查原任务，不重派'
contains "$root/MAIN.md" '工蜂 a 找到了〈名字〉，第一次派活成功'
for guide in SKILL.md MAIN.md; do
    absent "$root/$guide" '下一步'
    grep -q 'ORCA_CLI_COMMAND.*未设置才用.*command -v orca' "$root/$guide" || fail "$guide 缺少命令定位"
    grep -q "普通文件夹，不用 Git 项目.*开发工具" "$root/$guide" || fail "$guide 漏了练习目录提醒"
done
echo "通过：点一下连接、一次只读练习、回执丢失与核对话术"
