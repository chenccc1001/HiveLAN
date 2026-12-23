# shellcheck shell=bash disable=SC2154
# 由 run.sh 和 pair.sh 加载：照首页第一次打开 Orca、装 Codex，再照说明书添加并连接工蜂，准备练习，让 main-蜂王 派活。
# 助手做的事用 Orca 自带的电脑操控，用户自己点的、截图和核对结果用 orca-ui.mjs。
# 设了 MANUAL=1 就不给操控权限，走“自己填”的那条路。
control() { orca computer "$@" --environment local --app Orca --no-screenshot --json; }
tree() { control get-app-state | field 'r["snapshot"]["treeText"]'; }
# 找到第一行同时含有两段文字的控件，点它或往里填。窗口还没画好就等一等再找。
act() {
    local what=$1 text=$2 kind=$3 number end=$((SECONDS + 45)); shift 3
    while [ "$SECONDS" -lt "$end" ]; do
        number=$(tree 2>/dev/null | grep -F -- "$text" | grep -F -- "$kind" | sed -nE '1s/^[^0-9]*([0-9]+).*/\1/p')
        if [ -n "$number" ] && control "$what" --element-index "$number" "$@" >/dev/null; then sleep 1; return; fi
        sleep 1
    done
    # 连控件都看不到时，留下 Orca 的原话和桌面的样子
    tree 2>/dev/null || control get-app-state | head -c 1500
    shot 助手点不到; fail "助手没能操作「${text}」"
}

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
    [ -z "${WINDIR:-}" ] || orca_chinese
    # 默认智能体选 Codex，其余几页点「继续」，不管有几页。
    for ((i=0; i<40; i++)); do
        sleep 2
        ! press '安装 Codex' || break
        ! press Codex || sleep 1
        press 继续
    done
    [ "$i" -lt 40 ] || { ui shot 0-欢迎页; cat "$out/ui.log"; fail "没见到「安装 Codex」"; }
    tries=0
    for ((i=0; i<90; i++)); do
        sleep 2
        text=$(ui eval 'document.body.innerText')
        ! grep '开始与 Codex 聊天' <<<"$text" || break
        if grep -A 1 '无法安装 Codex' <<<"$text"; then
            [ "$((tries++))" -lt 3 ] && press 重试 || break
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
orca_attach() {
    local bee=${1:-a} i ok box end state
    step "工蜂 $bee 的 Codex 接到假模型"
    on_bee 'cat >~/.codex/config.toml' <<<"$config" || fail "改工蜂的 Codex 设置"

    # 点到别处后，地址里 @ 前面的账号可能会拆到另一格。
    filled() {
        local want got
        want=$(printf '%s\n' "$label" "$address" "$key")
        got=$(ui eval '(() => { const [name, user, host, key] = ["label", "username", "host", "identity"]
            .map(id => document.getElementById(`ssh-target-${id}`).value);
            return [name, user ? `${user}@${host}` : host, key].join("\n"); })()')
        ui shot 2-填表
        [ "$got" = "$want" ] || fail "填的内容不对：$got"
    }
    press_menu() { press_soon 设置 button; press_soon 设置 '[role=menuitem]'; }
    # Windows 上按快捷键没反应，“设置”按钮要用“展开”才会出菜单
    act_menu() { act perform-secondary-action 'button 设置' Expand --action Expand; act click 设置 'menu item'; }
    # 菜单刚打开时还会变长，“设置”挪了位置就会点到旁边的“里程碑”，过一会儿弹出入门清单。关掉再点
    settings_open() {
        "$1"
        for ((i=0; i<30; i++)); do
            ! grep -q 返回应用 <<<"$(ui eval 'document.body.innerText')" || return 0
            ! press 隐藏清单 || { sleep 1; "$1"; }
            sleep 1
        done
        ui shot 设置没打开; fail "点了「设置」，没有打开设置"
    }
    if [ "${MANUAL:-}" = 1 ]; then
        step "不给权限，照小窗口一格一格自己填"
        "$hive" fill "$bee" >"$out/fill" &
        filling=$!
        # 小窗口弹出来会关掉已打开的菜单，等它出来再点。登录时打开的浏览器还盖着 Orca，它看不见就不画新内容，先点回来
        [ -z "${WINDIR:-}" ] || { sleep 8; front_orca; }
        settings_open press_menu
        press_soon 远程主机; press_soon 添加主机
        click 打开了 || fail "没有带着填的小窗口"
        for field in 标签 主机或别名 身份文件; do
            press_soon "$field" label
            # 用户点回 Orca 按 ⌘V 时，小窗口还要在它上面，不然就找不到了。
            front_orca
            command_key v || fail "按 ⌘V"
            sleep 1
            [ -z "${WINDIR:-}" ] || { click 贴好了 || fail "小窗口没了"; continue; }
            shot "手填-$field"
            [ "$(osascript -l JavaScript -e 'ObjC.import("CoreGraphics")
                // 从前往后数，菜单栏里的图标不算
                ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(17, 0)))
                    .filter(item => item.kCGWindowLayer < 20).map(item => item.kCGWindowOwnerName)
                    .find(name => ["Orca", "osascript"].includes(name))')" = osascript ] || fail "小窗口被 Orca 盖住了"
            click 贴好了 || fail "小窗口没了"
        done
        filled
        press_soon 添加主机; press_soon 连接
        click 已点连接 && wait "$filling" && cat "$out/fill" || fail "没有填完"
    else
        if [ -n "${WINDIR:-}" ]; then
            step "Windows 不用另外给权限，应当直接看得到控件"
            front_orca; tree >"$out/tree" 2>&1 || { control get-app-state | head -c 1500; fail "看不到控件"; }
        else
            step "第一次没有权限，照说明书只打开「辅助功能」，不用重开 Orca"
            grep permission_denied <<<"$(control get-app-state)" || fail "没给权限时应当报缺权限"
            orca computer permissions --id accessibility --json >/dev/null || fail "打开系统设置"
            osascript -e 'tell application "System Settings" to quit'; open "$app"
            # 用系统记录模拟开关。个别临时 Mac 不认这条记录，重读后再检查实际权限。
            for ((i=0; i<3; i++)); do
                if [ "$i" -gt 0 ]; then
                    echo "这台临时 Mac 没认测试写入的辅助功能权限，重试（$i/2）"
                    sudo pkill -9 -x tccd
                fi
                sudo sqlite3 -cmd '.timeout 5000' "/Library/Application Support/com.apple.TCC/TCC.db" "insert or replace into access
                    (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags)
                    values ('kTCCServiceAccessibility', 'com.stablyai.orca.computer-use', 0, 2, 4, 1, 'UNUSED', 0)" || fail "临时 Mac 无法写入辅助功能权限"
                state=$(control get-app-state)
                grep -q permission_denied <<<"$state" || break
            done
            if grep -q permission_denied <<<"$state"; then
                fail "测试环境：临时 Mac 不接受测试写入的辅助功能权限，已停止操作窗口"
            fi
            field 'r["snapshot"]["treeText"]' <<<"$state" >/dev/null || fail "Orca 无法读取窗口，返回：$state"
        fi

        step "照说明书替用户填表，保存，连接"
        box=settable
        if [ -n "${WINDIR:-}" ]; then
            box=' edit '
            settings_open act_menu
        fi
        if [ -z "${WINDIR:-}" ]; then
            end=$((SECONDS + 30))
            while [ "$SECONDS" -lt "$end" ]; do
                grep -q 远程主机 <<<"$(tree 2>/dev/null)" && break
                control hotkey --key 'CmdOrCtrl+,' >/dev/null 2>&1
                sleep 1
            done
        fi
        act click 远程主机 ''
        act click 添加主机 button
        act set-value 标签 "$box" --value "$label"
        act set-value 主机或别名 "$box" --value "$address"
        act set-value 身份文件 "$box" --value "$key"
        filled
        ui eval 'document.querySelector("form button[type=submit]").click()'
        sleep 2
        if [ -n "${WINDIR:-}" ]; then
            # 第二台接入时，第一台那行可能已经显示“断开连接”。
            act click 'button 连接' button
        else
            act click 连接 button
        fi
    fi
    step "等 Orca 在工蜂上准备好"
    for ((i=0; i<60; i++)); do
        H=$(orca host list --json | field '*[h["id"] for h in r["hosts"] if h["kind"] == "ssh"
            and h["name"] == "'"$label"'"]')
        [[ -n $H && $H != *" "* ]] || { sleep 2; continue; }
        E=$(orca environment list --json |
            field '*[e["id"] for e in r["environments"] if (e.get("orcadDeployment") or {}).get("sshTargetId") == "'"$H"'"]')
        [[ -n $E && $E != *" "* ]] && break
        sleep 2
    done
    [ -z "$E" ] || ready; ok=$?
    ui shot "3-连接-$bee"
    [[ -n $E && $E != *" "* && $ok = 0 ]] || fail "Orca 没在工蜂上准备好"

}
orca_practice() {
    local bee=${1:-a}
    step "准备工蜂 $bee 的练习资料"
    "$hive" practice "$bee" "$H" "$E" >"$out/practice" || fail "准备练习"
    { IFS= read -r Q; IFS= read -r W; } <"$out/practice"
    orca_register "$E" "$W" && orca_register local "$Q" || fail "登记文件夹"
}
# 下面几条照 SKILL.md 的“准备派活”。
orca_register() {
    local registered
    registered=$(orca repo list --environment "$1" --json | field '*[p["path"] for p in r["repos"]]') || return 1
    grep -Fxq -- "$2" <<<"$registered" || orca repo add --environment "$1" --path "$2" --kind folder --json >/dev/null
}
case ${1:-} in helpers) return ;; esac
orca_attach a
orca_practice a
step "打开 main-蜂王，它自己派活并等回报"
orca skills install --skill orchestration --agent codex >/dev/null 2>&1 || fail "装派单说明"
sid=$(orca agent launch --environment local --agent codex --worktree "path:$Q" --surface chat --focus --prompt "本人已要求一次只读练习。工蜂 a，练习目录「${W##*[\\/]}」，用 Codex。请按《入门指引.md》直接派一次，核对文件名后教我分工。" --json |
    field 'r["outcome"]["sessionId"]') || fail "打开 main-蜂王"
[ "$(orca chat rename --environment local --session "$sid" --name 'main-蜂王' --json | field 'r["applied"]')" = True ] || fail "改名"
heard '工蜂 a 找到了〈示例卡-[A-Za-z0-9]{6}〉，第一次派活成功' 4-派活

step "第二天：两边的程序都关掉再打开，工蜂自己连回来，接着派活"
quit_orca
restart_bee
open_orca
ready || fail "工蜂没有自己连回来"
orca agent send "orca_session_id:$sid" '请工蜂 a 再看一眼练习文件夹。' --environment local --json >/dev/null || fail "main-蜂王 收不到新的话"
heard '工蜂 a 又找到了〈示例卡-[A-Za-z0-9]{6}〉' 5-第二天
cut -c1-300 "$out/model.log"

step "不小心关掉 main-蜂王，点左边那一项，在新聊天里接着派活"
front_orca click
command_key w || fail "按 ⌘W"
sleep 2
shown() { grep -q "$1" <<<"$(ui eval 'document.body.innerText')"; }
if shown 又找到了; then ui shot 没关掉; [ -z "${WINDIR:-}" ] || { shot 没关掉-桌面; tail -20 "$out/ps.log"; }; fail "没关掉 main-蜂王"; fi
# 名字里的数字和点不算，和 orca-ui.mjs 一样只比文字
name=${Q##*[\\/]}
press_soon "${name//[0-9.]/}" '[data-worktree-title-inline-rename]'
for ((i=0; i<20; i++)); do ! shown '开始与 Codex 聊天' || break; sleep 1; done
ui eval 'document.querySelector("textarea, [contenteditable=true]").focus()'
printf %s '请工蜂 a 看一眼练习文件夹。' | clip; : >"$out/model.log"
command_key v && sleep 1 && return_key || fail "发不出去"
heard '工蜂 a 找到了〈示例卡-[A-Za-z0-9]{6}〉' 6-新聊天
grep -q "'main-蜂王'" <<<"$(orca agent list --environment local --json | field '[a["title"] for a in r["agents"]]')" || fail "新聊天没改名"
