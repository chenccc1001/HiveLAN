# shellcheck shell=bash disable=SC2154
# 由 run.sh、pair.sh 和 trio.sh 加载：照首页第一次打开 Orca、装 Codex，再照小窗口连上工蜂，打开 main-蜂王 派活。
# 用户自己点的、截图和核对结果都用 orca-ui.mjs。
# 替用户点窗口里正好写着这几个字的按钮或选项。没有就不成功。
press() { ui click "$@" 2>"$out/ui.log"; }
# 同上，窗口还没画好就等一等。等得久就写出来，用户也会遇到。
press_soon() {
    local start=$SECONDS
    until press "$@"; do
        (( SECONDS - start < 90 )) || { ui shot 点不到; cat "$out/ui.log"; fail "窗口里没有「$1」可以点"; }
        sleep 1
    done
    (( SECONDS - start < 10 )) || echo "「$1」过了 $((SECONDS - start)) 秒才点得到"
    sleep 1
}

# 等 Orca 在工蜂上准备好，最多两分钟。
ready() {
    for ((i=0; i<60; i++)); do
        [ "$(orca status --environment "$E" --json 2>/dev/null | field 'r["runtime"]["reachable"]' 2>/dev/null)" != True ] || return 0
        sleep 2
    done
    return 1
}
# 等 main-蜂王 报告成功，窗口里也要看得到同一句话。
heard() {
    for ((i=0; i<60; i++)); do
        ! grep -Eq "^\\[蜂王\\] 说：$1" "$out/model.log" || break
        sleep 2
    done
    sleep 2; ui shot "$2"
    ui eval 'document.body.innerText' | grep -E "$1" || { cut -c1-400 "$out/model.log"; fail "没看到：$1"; }
}

config='model_provider = "fake"
[model_providers.fake]
name = "fake"
base_url = "http://127.0.0.1:9911/v1"
wire_api = "responses"'
start_local_model() {
    "$node" "$here/fake-model.mjs" 9911 "$out/model.log" >/dev/null 2>&1 &
    printf '%s\n' "$config" >"$HOME/.codex/config.toml" || fail "改主力电脑的 Codex 设置"
}

install_orca_codex() {
    local i tries text codex
    step "第一次打开真的 Orca，照首页走完欢迎页，点「安装 Codex」"
    open_orca
    [ -z "${WINDIR:-}" ] || [ "${REAL_LANG:-}" = en ] || orca_chinese
    # 默认智能体选 Codex，其余几页点「继续」，不管有几页。
    for ((i=0; i<40; i++)); do
        sleep 2
        ! press "$(zh_en '安装 Codex' 'Install Codex')" || break
        ! press Codex || sleep 1
        # 选智能体那一页要先看看电脑上装了哪些，几秒里只有灰框，「继续」却已经能点。选上 Codex 才点
        press "$(zh_en 继续 Continue)" 'body:not(:has([data-agent-grid-scroll])) button, body:has([title=Codex][aria-pressed=true]) button'
    done
    [ "$i" -lt 40 ] || { ui shot 0-欢迎页; cat "$out/ui.log"; fail "没见到「安装 Codex」"; }
    tries=0
    for ((i=0; i<90; i++)); do
        sleep 2
        text=$(ui eval 'document.body.innerText')
        ! grep "$(zh_en '开始与 Codex 聊天' 'Start a chat with Codex')" <<<"$text" || break
        if grep -A 1 "$(zh_en '无法安装 Codex' "Couldn't install Codex")" <<<"$text"; then
            [ "$((tries++))" -lt 3 ] && press "$(zh_en 重试 'Try again')" || break
        fi
    done
    ui shot 1-装好Codex
    codex=$(codex_file)
    if [ "$tries" -gt 3 ]; then
        # 很多临时 Mac 共用一个地址，GitHub 常不让再查版本号。照说明书换成官方装法，原样运行那一行。
        sh -c "$(grep -F chatgpt.com/codex/install.sh "$repo/hive/README.md")" || fail "官方装法"
        codex=$HOME/.local/bin/codex
        quit_orca; open_orca
    fi
    "$codex" --version && printf '%s-fake' "$short" | "$codex" login --with-api-key >/dev/null 2>&1 || fail "主力电脑没装好 Codex"
}

# 两台临时电脑可以一边接入工蜂，一边在主力电脑上走欢迎页。
case ${1:-} in
    prepare) start_local_model; install_orca_codex; return ;;
    prepared|helpers) ;;
    *) start_local_model; install_orca_codex ;;
esac
back=$(zh_en 返回应用 'Back to app') remote=$(zh_en 远程主机 'Remote hosts')
chat=$(zh_en main-蜂王 main-queen) card_name="$(zh_en 示例卡 card)-[A-Za-z0-9]{6}"
settings_open() {
    local i settings
    settings=$(zh_en 设置 Settings)
    # 用户上次停在设置页的话，先回去。重新打开时 Orca 才再读一次 ~/.ssh/config
    ! press "$back" || sleep 1
    press_soon "$settings" button; press_soon "$settings" '[role=menuitem]'
    for ((i=0; i<30; i++)); do
        ! grep -q "$back" <<<"$(ui eval 'document.body.innerText')" || return 0
        # 菜单刚打开时还会变长，“设置”挪了位置就会点到旁边的“里程碑”，过一会儿弹出入门清单。关掉再点
        ! press "$(zh_en 隐藏清单 'Hide checklist')" || { sleep 1; press_soon "$settings" button; press_soon "$settings" '[role=menuitem]'; }
        sleep 1
    done
    ui shot 设置没打开; fail "点了「设置」，没有打开设置"
}
# 等 Orca 从 ~/.ssh/config 里读出那一行
there() {
    local i
    for ((i=0; i<30; i++)); do
        [ "$(ui eval "!!document.querySelector(\"[data-ssh-target-label='$1']\")")" != true ] || return 0
        sleep 1
    done
    ui shot "没有那一行-$1"; fail "Orca 里没有「$1」那一行"
}
# 小窗口弹出来以后照它做：打开设置，找到那一行，点“连接”。用法：click_row 工蜂名 那一行的名称
click_row() {
    # 登录时打开的浏览器还盖着 Orca，它看不见就不画新内容，先点回来。小窗口这时也不能被盖住
    front_orca
    beside || { shot "没有小窗口-$1"; fail "没看到小窗口，或者它被 Orca 盖住了"; }
    settings_open
    press_soon "$remote"
    press_soon "$(zh_en 连接 Connect)" "[data-ssh-target-label='$2'] button"
    shot "2-小窗口-$1"
}
# 点完就等命令自己结束。用法：attached 进程号 记录 工蜂名 那一行的名称
attached() {
    local i trying=$1
    for ((i=0; i<150; i++)); do kill -0 "$1" 2>/dev/null || break; sleep 2; done
    ui shot "3-连接-$3"
    if kill -0 "$1" 2>/dev/null; then cat "$2"; shot "没接完-$3"; fail "点了「连接」，等了五分钟还没接好"; fi
    if ! wait "$1"; then
        cat "$2"
        # GitHub 的两台电脑之间偶尔断网几分钟。照 SKILL.md 做：等那台在线，再弹一次小窗口，再点一次「连接」
        grep -q 没能连上 "$2" && [ -z "${twice:-}" ] || fail "没能接到 Orca"
        for ((i=0; i<30; i++)); do ! "$hive" status "$3" >"$out/status" 2>&1 || ! grep 在线 "$out/status" || break; sleep 5; done
        [ "$i" -lt 30 ] || { cat "$out/status"; fail "两台电脑之间一直不通"; }
        "$hive" attach "$3" >"$2" 2>&1 &
        trying=$!
        click_row "$3" "$4"
        twice=1 attached "$trying" "$2" "$3" "$4"
        return
    fi
    cat "$2"
    grep -q "工蜂 $3 接好了" "$2" || fail "没说接好了"
    orca_record "$3" "$4"
}
# 练习资料：H 是 Orca 里那一行的编号，E 是工蜂上那份 Orca 的编号，Q、W 是两边的文件夹
orca_record() {
    local names
    Q=$(tr -d '\r' <"$HOME/.hive/practice-path") &&
        { IFS= read -r H && IFS= read -r E && IFS= read -r W && IFS= read -r card; } <"$Q/.hive-orca-$1.txt" || fail "工蜂 $1 没有练习资料"
    names=$(orca host list --json | field '*[h["name"] for h in r["hosts"] if h["kind"] == "ssh" and h["id"] == "'"$H"'"]')
    [ "$names" = "$2" ] || fail "接到的不是「$2」那一行：$names"
    [ "$(orca environment list --json | field '*[e["id"] for e in r["environments"]
        if (e.get("orcadDeployment") or {}).get("sshTargetId") == "'"$H"'"]')" = "$E" ] && ready || fail "Orca 没在工蜂 $1 上准备好"
    [[ ${Q##*[\\/]} = $(zh_en 蜂群练习 Hive-practice).* && ${W##*[\\/]} = $(zh_en 工蜂练习 Worker-practice).* && $card =~ ^$card_name$ ]] ||
        fail "练习文件夹或示例卡的名字不对：$Q $W $card"
    on_bee "test -f '$W/$card'" </dev/null || fail "工蜂 $1 上没有示例卡"
}
# 用法：orca_attach 工蜂名 那一行的名称
orca_attach() {
    local bee=$1 attaching i
    step "工蜂 $bee 的 Codex 接到假模型"
    on_bee 'cat >~/.codex/config.toml' <<<"$config" || fail "改工蜂的 Codex 设置"
    step "接到 Orca：先点「取消」，再来一次，照小窗口点「连接」"
    "$hive" attach "$bee" >"$out/cancel" 2>&1 &
    attaching=$!
    click "$(zh_en 取消 Cancel)" || { cat "$out/cancel"; fail "没有小窗口"; }
    if wait "$attaching"; then fail "取消了还说接好了"; fi
    grep 继续 "$out/cancel" || { cat "$out/cancel"; fail "取消后没说怎么接着做"; }
    "$hive" attach "$bee" >"$out/attach" 2>&1 &
    attaching=$!
    # 小窗口弹出来时本人可能正在打字，按到回车不能算点了按钮
    beside && return_key || { cat "$out/attach"; fail "小窗口没再出来"; }
    # 那一行明明在，却点了“还是没有”。小窗口要再弹一次，写的还是原来的名字，还多一句话。多点一次，那句话的语言也就核对了
    front_orca; settings_open; press_soon "$remote"; there "$2"
    for i in 1 2; do
        click "$(zh_en 还是没有 'Still missing') $2" || { cat "$out/attach"; fail "小窗口里没有「还是没有」"; }
        sleep 3
    done
    click_row "$bee" "$2"
    attached "$attaching" "$out/attach" "$bee" "$2"
}
main_ids() {
    orca agent list --environment local --json |
        field '*[a["orcaSessionId"] for a in r["agents"] if a["title"] == "'"$chat"'"]'
}
# 第一次打开 main-蜂王。再说一次不会多开一个
orca_practice() {
    step "打开 main-蜂王，它自己派活并等回报"
    "$hive" practice "$1" >"$out/practice" 2>&1 || { cat "$out/practice"; fail "没能打开 main-蜂王"; }
    cat "$out/practice"
    heard "工蜂 $1 找到了〈${card_name}〉，第一次派活成功" 4-派活
    ! grep -q "$back" <<<"$(ui eval 'document.body.innerText')" || fail "窗口还停在设置页"
    # 程序替用户说的第一句话，窗口里看得到，也要是用户的语言
    grep -q "$(zh_en 本人已要求一次只读练习 'I asked for a practice task')" <<<"$(ui eval 'document.body.innerText')" || fail "练习的第一句话语言不对"
    sid=$(main_ids)
    [[ -n $sid && $sid != *" "* ]] || fail "没有唯一的 $chat"
    "$hive" practice "$1" >"$out/practice" 2>&1 && grep "$chat 已经开着" "$out/practice" && [ "$(main_ids)" = "$sid" ] ||
        { cat "$out/practice"; fail "再说一次练习，多开了一个"; }
}
case ${1:-} in helpers) return ;; esac
row=hive-a
if [ "${UPGRADE:-}" = 1 ]; then
    # 0.4 版是手工填表加的，那一行叫“工蜂 a”。升级后要接着用它，不多出一行
    row='工蜂 a'
    # Orca 可能刚重新打开，窗口还没画好
    for ((i=0; i<30; i++)); do
        ! ui eval "window.api.ssh.addTarget({ target: { label: '$row', port: 22, username: 'bee', host: '$(sed -n 's/^HOST=//p' "$HOME/.hive/workers/a.conf")',
            identityFile: '$HOME/.hive/keys/queen_ed25519' } }).then(() => '有了旧版加的那一行')" 2>"$out/ui.log" || break
        sleep 1
    done
    [ "$i" -lt 30 ] || { cat "$out/ui.log"; fail "没能加上旧版的那一行"; }
fi
orca_attach a "$row"
orca_practice a

step "第二天：两边的程序都关掉再打开，工蜂自己连回来，接着派活"
quit_orca
restart_bee
open_orca
ready || fail "工蜂没有自己连回来"
orca agent send "orca_session_id:$sid" '请工蜂 a 再看一眼练习文件夹。' --environment local --json >/dev/null || fail "main-蜂王 收不到新的话"
heard "工蜂 a 又找到了〈${card_name}〉" 5-第二天
cut -c1-300 "$out/model.log"

step "不小心关掉 main-蜂王，点左边那一项，在新聊天里接着派活"
front_orca click
command_key w || fail "按 ⌘W"
sleep 2
shown() { grep -q "$1" <<<"$(ui eval 'document.body.innerText')"; }
if shown 又找到了; then ui shot 没关掉; [ -z "${WINDIR:-}" ] || { shot 没关掉-桌面; tail -20 "$out/ps.log"; }; fail "没关掉 main-蜂王"; fi
# 名字里的数字、点和短横线不算，和 orca-ui.mjs 一样只比文字
name=${Q##*[\\/]}
press_soon "${name//[0-9.-]/}" '[data-worktree-title-inline-rename]'
for ((i=0; i<20; i++)); do ! shown "$(zh_en '开始与 Codex 聊天' 'Start a chat with Codex')" || break; sleep 1; done
ui eval 'document.querySelector("textarea, [contenteditable=true]").focus()'
printf %s '请工蜂 a 看一眼练习文件夹。' | clip; : >"$out/model.log"
command_key v && sleep 1 && return_key || fail "发不出去"
heard "工蜂 a 找到了〈${card_name}〉" 6-新聊天
[ -n "$(main_ids)" ] || fail "新聊天没改名"
