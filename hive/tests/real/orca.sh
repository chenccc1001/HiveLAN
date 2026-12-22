# shellcheck shell=bash disable=SC2154
# 由 run.sh 加载：照首页第一次打开 Orca、装 Codex，再照说明书添加并连接工蜂，准备练习，让 main-蜂王 派活。
# 助手做的事用 Orca 自带的电脑操控，用户自己点的、截图和核对结果用 orca-ui.mjs。
ui() { "$node" "$here/orca-ui.mjs" "$@"; }
orca() { "$ORCA_CLI_COMMAND" "$@"; }
field() { "$python" -I -c "import json,sys; r=json.load(sys.stdin)['result']; print($1)"; }
control() { orca computer "$@" --environment local --app Orca --no-screenshot --json; }
tree() { control get-app-state | field 'r["snapshot"]["treeText"]'; }
# 找到第一行同时含有两段文字的控件，点它或往里填。窗口还没画好就等一等再找。
act() {
    local what=$1 text=$2 kind=$3 number i; shift 3
    for ((i=0; i<20; i++)); do
        number=$(tree 2>/dev/null | grep -F -- "$text" | grep -F -- "$kind" | sed -nE '1s/^[^0-9]*([0-9]+).*/\1/p')
        if [ -n "$number" ] && control "$what" --element-index "$number" "$@" >/dev/null; then sleep 1; return; fi
        sleep 1
    done
    tree; fail "助手没能操作「${text}」"
}

# 替用户点窗口里正好写着这几个字的按钮或选项。没有就不成功。
press() {
    [ "$(ui eval "(() => { const found = [...document.querySelectorAll('button, [role=button], [role=radio], [role=option], label')]
        .find(item => item.getClientRects().length && item.innerText.replace(/[^ A-Za-z\\u4e00-\\u9fff]/g, '').trim() === '$1');
        found?.click(); return found ? '点了' : ''; })()" 2>"$out/ui.log")" = 点了 ]
}

open_orca() {
    "$app/Contents/MacOS/Orca" --remote-debugging-port=9222 '--remote-allow-origins=*' >>"$out/orca.log" 2>&1 &
    orca_pid=$!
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

step "两边的 Codex 都接到假模型"
"$node" "$here/fake-model.mjs" 9911 "$out/model.log" >/dev/null 2>&1 &
config='model_provider = "fake"
[model_providers.fake]
name = "fake"
base_url = "http://127.0.0.1:9911/v1"
wire_api = "responses"'
printf '%s\n' "$config" >"$HOME/.codex/config.toml" && on_bee 'cat >~/.codex/config.toml' <<<"$config" || fail "改 Codex 设置"

step "第一次打开真的 Orca，照首页走完欢迎页，点「安装 Codex」"
defaults write -g AppleLanguages -array zh-Hans-CN
# 用户会在系统设置里给 Orca Computer Use 打开这两项。
for service in Accessibility ScreenCapture; do
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "insert or replace into access
        (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier, flags)
        values ('kTCCService$service', 'com.stablyai.orca.computer-use', 0, 2, 4, 1, 'UNUSED', 0)" || fail "打开权限"
done
open_orca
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
if [ "$tries" -gt 3 ]; then
    # 很多临时 Mac 共用一个地址，GitHub 有时不让再查版本号。这不是要检查的，改用主力机存着的同一个包。
    echo "这次用主力机存着的 Codex"
    mkdir "$out/codex"
    for file in "$HOME/.hive/cache/"*; do
        case $(tar -tzf "$file" 2>/dev/null) in *bin/codex*) tar -xzf "$file" -C "$out/codex" ;; esac
    done
    codex=$(find "$out/codex" -name codex -type f -perm -u+x | head -1)
    ln -s "$codex" "$HOME/.local/bin/codex"
    kill "$orca_pid"; wait "$orca_pid" 2>/dev/null
    open_orca
else
    codex=$(find "$HOME/Library/Application Support/orca/agent-runtimes" -path '*/bin/codex' -type f | head -1)
fi
"$codex" --version && printf '%s-fake' "$short" | "$codex" login --with-api-key >/dev/null 2>&1 || fail "主力机没装好 Codex"

step "照说明书填表，保存，连接"
for ((i=0; i<20; i++)); do
    sleep 2
    control hotkey --key 'CmdOrCtrl+,' >/dev/null 2>&1; sleep 1
    ! grep -q 远程主机 <<<"$(tree 2>/dev/null)" || break
done
act click 远程主机 ''
act click 添加主机 button
act set-value 标签 settable --value "$label"
act set-value 主机或别名 settable --value "$address"
act set-value 身份文件 settable --value "$key"
ui shot 2-填表
want=$(printf '%s\n' "$label" "$address" "$key")
# 点到别处后，地址里 @ 前面的账号可能会拆到另一格。
got=$(ui eval '(() => { const [name, user, host, key] = ["label", "username", "host", "identity"]
    .map(id => document.getElementById(`ssh-target-${id}`).value);
    return [name, user ? `${user}@${host}` : host, key].join("\n"); })()')
[ "$got" = "$want" ] || fail "填的内容不对：$got"
ui eval 'document.querySelector("form button[type=submit]").click()'
sleep 2
act click 连接 button
for ((i=0; i<60; i++)); do
    H=$(orca host list --json | field '*[h["id"] for h in r["hosts"] if h["kind"] == "ssh"]')
    E=$(orca environment list --json |
        field '*[e["id"] for e in r["environments"] if (e.get("orcadDeployment") or {}).get("sshTargetId") == "'"$H"'"]')
    [ -z "$E" ] || break
    sleep 2
done
[ -z "$E" ] || ready; ok=$?
ui shot 3-连接
[ -n "$E" ] && [ "$ok" = 0 ] || fail "Orca 没在工蜂上准备好"

step "准备练习，打开 main-蜂王，它自己派活并等回报"
"$hive" practice a "$H" "$E" >"$out/practice" || fail "准备练习"
{ IFS= read -r Q; IFS= read -r W; } <"$out/practice"
orca skills install --skill orchestration --agent codex >/dev/null 2>&1 || fail "装派单说明"
# 下面几条照 SKILL.md 的“打开练习”。
orca repo add --environment "$E" --path "$W" --kind folder --json >/dev/null &&
    orca repo add --environment local --path "$Q" --kind folder --json >/dev/null || fail "登记文件夹"
sid=$(orca agent launch --environment local --agent codex --worktree "path:$Q" --surface chat --focus --prompt "本人已要求一次只读练习。工蜂 a，练习目录「${W##*/}」。请按《入门指引.md》直接派一次，核对文件名后教我分工。" --json |
    field 'r["outcome"]["sessionId"]') || fail "打开 main-蜂王"
[ "$(orca chat rename --environment local --session "$sid" --name 'main-蜂王' --json | field 'r["applied"]')" = True ] || fail "改名"
heard '工蜂 a 找到了〈示例卡-[A-Za-z0-9]{6}〉，第一次派活成功' 4-派活

step "第二天：两台都重启过，工蜂自己连回来，接着派活"
kill "$orca_pid"; wait "$orca_pid" 2>/dev/null
sudo pkill -KILL -u bee
open_orca
ready || fail "工蜂没有自己连回来"
orca agent send "orca_session_id:$sid" '请工蜂 a 再看一眼练习文件夹。' --environment local --json >/dev/null || fail "main-蜂王 收不到新的话"
heard '工蜂 a 又找到了〈示例卡-[A-Za-z0-9]{6}〉' 5-第二天
cut -c1-300 "$out/model.log"
