# shellcheck shell=bash disable=SC2154
# 由 pair.sh 加载。三台 Windows 分别运行各自的软件，网络和假模型沿用原测试。

trio_progress() {
    # 只留下接入阶段的用户提示。邀请、地址、文件路径和实际报错详情留在临时机。
    grep -E '^(正在等另一台电脑|已找到工蜂|远程登录已打开|文件已检查完|工蜂 [ab] |请照右上角|Orca |还在等你|暂时[没查]|我先暂停)' "$1" || :
}

if [ "$1" = invite ]; then
    step "发两条各自有效的 Windows 邀请"
    for bee in a b; do
        click 复制邀请 &
        TRIO_BEE="$bee" hive invite "$bee" --windows >"$out/invite-$bee" 2>&1 || fail "工蜂 $bee 没收到邀请"
        wait "$!" && grep -q 邀请已复制 "$out/invite-$bee" || fail "工蜂 $bee 的邀请没复制"
        tr -d '\r' <"$out/invite-$bee" | grep -F -- "-Name '$bee' -QueenKey" >"$out/line-$bee" || fail "工蜂 $bee 的邀请名称不对"
    done
    auth_a=$(sed -n "s/.*-AuthKey '\([^']*\)'.*/\1/p" "$out/line-a")
    auth_b=$(sed -n "s/.*-AuthKey '\([^']*\)'.*/\1/p" "$out/line-b")
    [[ -n $auth_a && -n $auth_b && $auth_a != "$auth_b" ]] || fail "两条邀请的入网钥匙应各自独立"
    for bee in a b; do
        [ "$(sed -n '2p' "$HOME/.hive/secrets/invite-$bee-windows" | tr -d '\r')" = "$(cat "$out/line-$bee")" ] ||
            fail "发完两条邀请后，工蜂 $bee 的邀请缓存不一致"
        mkdir -p "$out/public-$bee" || fail "准备邀请交接目录"
        await "trio-public-$bee" 120 "^trio → $bee$" "$out/public-$bee"
    done
    paste_at=$(($(date +%s) + 80))
    printf '%s\n' "$paste_at" >"$out/paste-at"
    for bee in a b; do
        cat "$out/paste-at" "$out/line-$bee" >"$out/payload-$bee"
        trio_seal seal "$out/public-$bee/public.pem" "$out/payload-$bee" "$out/invite-$bee.sealed" || fail "加密工蜂 $bee 的邀请"
    done
    echo "两条邀请各有自己的名字、缓存和入网钥匙"
    return
fi

step "两台工蜂同时粘贴，主力电脑的两个 connect 同时等待"
for bee in a b; do
    TRIO_BEE="$bee" hive connect "$bee" --windows >"$out/connect-$bee" 2>&1 &
    case $bee in a) connect_a=$! ;; b) connect_b=$! ;; esac
    click 复制邀请 || fail "connect $bee 没弹出邀请"
    for ((i=0; i<15; i++)); do
        grep -q "^正在等另一台电脑（工蜂 ${bee}）" "$out/connect-$bee" && break
        sleep 1
    done
    grep -q "^正在等另一台电脑（工蜂 ${bee}）" "$out/connect-$bee" || fail "connect $bee 没有开始等待"
done
[ "$(date +%s)" -lt "$(cat "$out/paste-at")" ] || fail "未能在粘贴前同时启动两个 connect"
source "$here/orca.sh" prepare

source "$HOME/.hive/lib/common.sh"
source "$HOME/.hive/lib/windows.sh"
on_bee() { hive_ssh_stdin "$bee" "$1"; }
hive_launcher
source "$here/orca.sh" helpers
# 等 connect 走到最后一步，弹出小窗口
last_step() {
    local i
    for ((i=0; i<300; i++)); do ! grep -q "‘$3’那一行" "$2" && kill -0 "$1" 2>/dev/null || break; sleep 2; done
    grep -q "‘$3’那一行" "$2" || { trio_progress "$2"; fail "没走到接 Orca 这一步"; }
}

step "两个 connect 都走到最后一步，各弹一个小窗口，在 Orca 里依次点两行"
last_step "$connect_a" "$out/connect-a" hive-a
last_step "$connect_b" "$out/connect-b" hive-b
click_row a hive-a
click_row b hive-b
bee=a; attached "$connect_a" "$out/connect-a" a hive-a >/dev/null
ha=$H ea=$E wa=$W ca=$card
bee=b; attached "$connect_b" "$out/connect-b" b hive-b >/dev/null
hb=$H eb=$E wb=$W cb=$card
for bee in a b; do
    trio_progress "$out/connect-$bee"
    grep -Fxf "$out/line-$bee" <(tr -d '\r' <"$out/connect-$bee") >/dev/null || fail "connect $bee 没复用该工蜂的邀请"
    contains "$out/connect-$bee" "已找到工蜂 $bee"
    contains "$out/connect-$bee" "工蜂 $bee 的 Codex 已登录"
done
[[ $ha != "$hb" && $ea != "$eb" && $wa != "$wb" && $ca != "$cb" ]] || fail "两台工蜂的记录共用了同一个编号、文件夹或卡片"
cp "$Q/.hive-orca-a.txt" "$out/record-a" || fail "备份 a 的资料"
check_orca_rows() {
    local hosts environments
    hosts=$(orca host list --json | field '*sorted(h["name"] for h in r["hosts"] if h["kind"] == "ssh")') || return 1
    environments=$(orca environment list --json |
        field 'len([e for e in r["environments"] if (e.get("orcadDeployment") or {}).get("sshTargetId")])') || return 1
    [ "$hosts" = "$1" ] && [ "$environments" = "$(wc -w <<<"$1" | tr -d ' ')" ]
}
check_orca_rows 'hive-a hive-b' || fail "Orca 两份列表没有分别显示 a 和 b"
for bee in a b; do on_bee 'cat >~/.codex/config.toml' <<<"$config" || fail "改工蜂 $bee 的 Codex 设置"; done
orca_practice a

step "main-蜂王 开着的时候，把 b 只在主力电脑移除，再接回来"
# 只清蜂王的记录。工蜂在原网络上，已有授权和登录，连回来不必再次粘贴。Orca 记得删过 hive-b，这次用第二个名字。
bee=b
hive remove b --force >"$out/local-remove-b" 2>&1 || fail "不能准备工蜂 b 的重接"
TRIO_BEE=b-retry hive connect b --windows >"$out/reconnect-b" 2>&1 &
reconnect=$!
click 复制邀请 || fail "重接工蜂 b 没弹出邀请"
last_step "$reconnect" "$out/reconnect-b" hive-b-2
click_row b hive-b-2
attached "$reconnect" "$out/reconnect-b" b hive-b-2 >/dev/null
trio_progress "$out/reconnect-b"
contains "$out/reconnect-b" "工蜂 b 准备好了"
hb=$H eb=$E wb=$W cb=$card
cmp -s "$out/record-a" "$Q/.hive-orca-a.txt" || fail "重接 b 覆盖了 a 的记录"
[ "$(main_ids)" = "$sid" ] || fail "重接 b 后没有继续用原 main-蜂王"
check_orca_rows 'hive-a hive-b-2' || fail "Orca 两份列表没有分别显示 a 和 b"
echo "Orca 两份列表各有一行 a、一行 b，练习记录和卡名也分别对上"
hive list | tr -d '\r' >"$out/list"
cat "$out/list"
for bee in a b; do
    grep -Eq "^$bee  在线  windows/[^ ]+  Codex 已登录$" "$out/list" || fail "工蜂 $bee 的状态不对"
    grep -Eqx "Host hive-$bee( hive-$bee-2)?" "$HOME/.hive/ssh_config" || fail "SSH 配置里没有工蜂 $bee"
done

trio_work() {
    local job name card got end=$((SECONDS + 180))
    orca agent send "orca_session_id:$sid" "HiveLAN trio: $*" --environment local --json >/dev/null || fail "main-蜂王 没收到请求"
    for job in "$@"; do
        name=${job%%-*}
        card=$(sed -n '4p' "$Q/.hive-orca-$name.txt")
        while [ "$SECONDS" -lt "$end" ]; do
            grep -Fqx "[蜂王] 说：回报 ${job}：$card" "$out/model.log" && break
            sleep 2
        done
        got=$(grep -Fxc "[蜂王] 说：回报 ${job}：$card" "$out/model.log")
        [ "$got" = 1 ] || { grep -E '^(\[蜂王\] 说：|\[蜂王\] 收到多机回报)' "$out/model.log" | tail -16; fail "回报 $job 缺失、重复或串台"; }
        sleep 2
        ui eval 'document.body.innerText' | grep -Fq "回报 ${job}：$card" || fail "main-蜂王 窗口里没有回报 $job"
        printf 'main-蜂王 收到回报 %s：%s\n' "$job" "$card"
    done
}

step "同一批次给两台工蜂各派两份活"
trio_work a-1 a-2 b-1 b-2
grep -Fqx '[蜂王] 同批派单 a-1 a-2 b-1 b-2' "$out/model.log" || fail "四个任务没有同时发起"
[ "$(grep -c '收到多机回报 [ab]-[12]：' "$out/model.log")" = 4 ] || fail "四份回报没有各送达一次"

step "让工蜂 a 的远程登录停两分钟，验证 b 仍能接活"
bee=a
# 由 a 本机的任务计划自动恢复 sshd，不依赖已经停止的远程登录服务。
outage_command=$(iconv -f UTF-8 -t UTF-16LE <<'PS' | base64 -w0
$ErrorActionPreference = 'Stop'
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -Command "Stop-Service sshd -Force; Start-Sleep 120; Start-Service sshd"'
Register-ScheduledTask -TaskName 'HiveLAN-Trio-SSH' -User 'SYSTEM' -Action $action -Force | Out-Null
Start-ScheduledTask -TaskName 'HiveLAN-Trio-SSH'
PS
)
on_bee "powershell.exe -NoProfile -EncodedCommand $outage_command" </dev/null || fail "没能安排 a 的远程登录停下来"
sleep 5
trio_outage() {
    hive list | tr -d '\r' >"$out/list"
    cat "$out/list"
    grep -Eq '^a  离线或无法连接  windows/' "$out/list" &&
        grep -Eq '^b  在线  windows/[^ ]+  Codex 已登录$' "$out/list" || fail "没区分远程登录失败的 a 和在线的 b"
}
trio_outage
trio_work b-3
trio_outage
# a 自动恢复后方可正常移除，保留另一台的记录。
end=$((SECONDS + 150))
until on_bee true </dev/null; do
    [ "$SECONDS" -lt "$end" ] || fail "工蜂 a 的远程登录没恢复"
    sleep 3
done
on_bee 'powershell.exe -NoProfile -Command "Unregister-ScheduledTask -TaskName HiveLAN-Trio-SSH -Confirm:$false"' </dev/null
H=$ha E=$ea
ready || fail "工蜂 a 的 Orca 没恢复"
remove_bee a
check_orca_rows hive-b-2 || fail "移除 a 后 Orca 应只剩 b"
[[ ! -e $HOME/.hive/workers/a.conf && -f $HOME/.hive/workers/b.conf ]] || fail "移除 a 动到了 b 或还留着 a"
trio_work b-4
H=$hb E=$eb
remove_bee b
check_orca_rows '' || fail "Orca 还留有已经移除的工蜂"
hive list | grep -q '还没有接入其他电脑' || fail "HiveLAN 还留有工蜂"
printf '三台 Windows 全部通过，蜂王第二阶段用时 %s 秒\n' "$SECONDS"
