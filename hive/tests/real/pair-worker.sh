# shellcheck shell=bash disable=SC2154
# 由 pair.sh 加载：另一台电脑。
step "这台电脑先开假模型，再等邀请"
"$node" "$here/fake-model.mjs" 9911 "$out/model.log" >/dev/null 2>&1 &
if [ -n "${WINDIR:-}" ]; then
    # 官方控制服务器换成临时的那一个。邀请和脚本都不改。
    raw reg.exe add 'HKLM\SOFTWARE\Policies\Tailscale' /v LoginURL /d "$url" /f >/dev/null
    # 弹窗没人能点，改成自动同意。其余和普通电脑一样，先拿不到管理员权限。
    raw reg.exe add 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' /v ConsentPromptBehaviorAdmin /t REG_DWORD /d 0 /f >/dev/null
    # 换账号打开的窗口、点「是」以后的安装窗口，都不带这边的环境变量。写进系统里，才都显示中文
    [ -z "${HIVE_LANG:-}" ] || raw setx.exe /M HIVE_LANG "$HIVE_LANG" >/dev/null
    pw="Hv1!$(openssl rand -hex 8)"
    account=张三
    [[ $queen = w && ${TRIO_BEE:-} != b ]] || account='John Smith'
    ps "New-LocalUser '$account' -Password (ConvertTo-SecureString '$pw' -AsPlainText -Force) | Out-Null; Add-LocalGroupMember -SID S-1-5-32-545 -Member '$account'"
fi
if [ "$PAIR" = trio ]; then
    await invite-trio 1200 '^trio → queen$'
    trio_seal open "$out/private.pem" "$out/got/invite-$TRIO_BEE.sealed" "$out/invite" || fail "解开邀请"
    { IFS= read -r paste_at; IFS= read -r line; } <"$out/invite" || fail "读取邀请"
    # 让 GitHub 把钥匙换成星号，后面就能照常打印那台电脑上的话
    key=${line#*-AuthKey \'}
    echo "::add-mask::${key%%\'*}"
else
    await "invite-$PAIR" 2700 "$PAIR.*queen"
    line=$(cat "$out/got/line")
fi
step "粘贴邀请"
if [ -n "${WINDIR:-}" ]; then
    # 用那个账号打开 PowerShell。系统限制了命令长度，先存成文件。
    run_as() {
        printf '\357\273\277[Console]::OutputEncoding = [Text.Encoding]::UTF8\r\n%s\r\n' "$2" >"$out/$1.ps1"
        ps "\$c = New-Object PSCredential('$account', (ConvertTo-SecureString '$pw' -AsPlainText -Force))
            \$p = Start-Process powershell.exe -Credential \$c -LoadUserProfile -WorkingDirectory C:\\ -PassThru -Wait -RedirectStandardOutput '$out/$1.log' -RedirectStandardError '$out/$1.err' -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', '$out/$1.ps1'
            \"退出 \$(\$p.ExitCode)\""
        tr -d '\r' <"$out/$1.log"; head -c 1500 "$out/$1.err"
    }
    raw icacls.exe "$(cygpath -w "$out")" /grant '*S-1-5-32-545:(OI)(CI)M' >/dev/null
    run_as who 'whoami; $env:USERPROFILE; $PSVersionTable.PSVersion.ToString()'
    bee_home=$(sed -n 2p "$out/who.log" | tr -d '\r')
    # 先当普通账号，应当马上说清楚，什么都不装
    if [ "$PAIR" != trio ]; then
        run_as refused "$line"; grep -q "$(zh_en 不是管理员 'Sign in with an administrator account')" "$out/refused.log" || fail "没拦下普通账号"
    fi
    ps "Add-LocalGroupMember -SID S-1-5-32-544 -Member '$account'"
    if [ "$PAIR" = trio ]; then
        run_as auth "$(cat <<'PS'
New-Item -ItemType Directory -Force "$env:USERPROFILE\.codex" | Out-Null
[IO.File]::WriteAllText("$env:USERPROFILE\.codex\auth.json", '{"auth_mode":"apikey","OPENAI_API_KEY":"sk-fake"}')
PS
)"
        [ -s "$(cygpath "$bee_home")/.codex/auth.json" ] || fail "没有准备替身登录"
        while [ "$(date +%s)" -lt "$paste_at" ]; do sleep 1; done
        delay=$(($(date +%s) - paste_at))
        [ "$delay" -le 10 ] || fail "没有在约定时刻粘贴邀请（晚了 $delay 秒）"
        echo "工蜂 $TRIO_BEE 在约定时刻后 $delay 秒粘贴邀请"
    fi
    run_as join "$line"
    if [ "$PAIR" = trio ]; then
        grep -q '准备好了' "$out/join.log" && [ -f "$(cygpath "$bee_home")/.hive/role" ] ||
            { reach "$url" 5 || tunnel_failure "工蜂 $TRIO_BEE 加入时通道断开"; fail "工蜂 $TRIO_BEE 没显示准备好了"; }
    fi
    [ -f "$(cygpath "$bee_home")/.hive/role" ] || { reach "$url" 5 || tunnel_failure "Windows 加入时临时通道已断开"; tail -c 1500 "$out/ps.log"; "$tailscale_exe" status --json --peers=false | head -30; bounded 10 "$tailscale_exe" debug daemon-logs 2>&1 | tail -5; ps 'Get-ChildItem "$env:ProgramData\Tailscale\Logs" -Filter *.txt | Sort-Object LastWriteTime | Select-Object -Last 1 | Get-Content -Tail 70'; ps 'Get-Service sshd, Tailscale | Format-Table Name, Status'; fail "没能加入"; }
    ps 'Get-NetFirewallRule -Name HiveLAN-SSH, OpenSSH-Server-In-TCP -ErrorAction SilentlyContinue | Format-Table Name, Enabled'
else
    # 邀请自己说的那两句，只看这台电脑是什么语言
    [ "${REAL_LANG:-}" = en ] || defaults write -g AppleLanguages -array zh-Hans-CN
    if [ "$PAIR" = mm ]; then
        step "这台 Mac 早就照首页那一行装过官方的 Codex"
        sh -c "$(grep -F chatgpt.com/codex/install.sh "$repo/hive/README.md")" && own=$(readlink "$HOME/.local/bin/codex") || fail "官方装法"
        echo "$own"
    fi
    # 第一次钥匙是假的，装好以后加入失败。再把入网地址换成临时服务器，照原样粘贴一次。
    bash -c "$(sed "s/$(cat "$out/got/$PAIR-worker" 2>/dev/null)/bad""key-x/" <<<"$line")" </dev/null; echo "第一次 $?"
    sudo mv /usr/local/bin/tailscale /usr/local/bin/tailscale.real || fail "没装上 Tailscale"
    printf '#!/bin/bash\n[ "$1" = up ] || exec /usr/local/bin/tailscale.real "$@"\nexec /usr/local/bin/tailscale.real up --login-server=%s "${@:2}"\n' "$url" | sudo tee /usr/local/bin/tailscale >/dev/null
    sudo chmod 755 /usr/local/bin/tailscale
    paste() { bash -c "$line" </dev/null 2>&1 | tee "$out/join.log"; }
    # GitHub 的 Mac 偶尔断网一两分钟。邀请没下载下来时照提示做：等网络好了，再粘贴一次
    paste || { grep -q "$(zh_en 邀请没下载好 'Download failed')" "$out/join.log" && network_report &&
        for ((i=0; i<30; i++)); do ! curl -qfsS -o /dev/null -m 8 https://github.com || break; sleep 5; done && paste; } ||
        { network_report; tail -n 30 "$HOME"/.hive-join.*; /usr/local/bin/tailscale.real status; fail "没能加入"; }
    bee_home=$HOME
fi
grep -q "^$(zh_en 准备好了 Ready)" "$out/join.log" || fail "没说准备好了"
# 英文搭配里，粘贴以后一个中文字都不该有
[ "${REAL_LANG:-}" != en ] || no_han "$out/join.log"
role="$bee_home/.hive/role"
# 本人装过的那一份够新，HiveLAN 就直接用它，不改入口，也不另装。顺便记下正在运行的 Codex 是哪个文件
own_codex() {
    [ "$PAIR" = mm ] || return 0
    [ "$(readlink "$HOME/.local/bin/codex")" = "$own" ] && [ ! -e "$HOME/.hive/opt/codex" ] || fail "没有用本人自己装的 Codex"
    lsof -a -c codex -d txt -Fn 2>/dev/null | sed -n 's|^n\(.*/codex\)$|\1|p' >>"$out/ran"
}
step "加入了，等主力电脑用完"
sleep 30
while [ -f "$role" ] && busy "$PAIR.*queen"; do own_codex; sleep 10; done
if [ "$PAIR" != trio ] && [ -s "$out/model.log" ]; then cut -c1-300 "$out/model.log"; fi
if [ "$PAIR" != trio ] && [ -n "${WINDIR:-}" ] && [ -e "$role" ]; then
    ps 'Get-WinEvent -LogName OpenSSH/Operational -MaxEvents 25 | ForEach-Object Message'
fi
step "核对移除干净：HiveLAN 的文件和主力电脑的钥匙都没了"
[ ! -e "$role" ] || fail "主力电脑没有走到移除"
sleep 5
[ ! -e "$bee_home/.hive" ] || { ls -laR "$bee_home/.hive" | head -20; fail "还留着 HiveLAN 的东西"; }
if [ -n "${WINDIR:-}" ]; then
    if grep -q hive-queen "$bee_home/.ssh/authorized_keys" "$(cygpath "$ALLUSERSPROFILE")/ssh/administrators_authorized_keys" 2>/dev/null; then fail "登录名单里还有主力电脑"; fi
elif grep -q hive-queen "$bee_home/.ssh/authorized_keys"; then fail "登录名单里还有主力电脑"; fi
if [ "$PAIR" = mm ]; then
    own_codex
    sort "$out/ran" | uniq -c
    [ -s "$out/ran" ] && ! grep -vF "${own%/current/*}/" "$out/ran" || fail "派活用的不是本人自己装的 Codex"
    "$HOME/.local/bin/codex" --version || fail "移除以后，本人自己装的 Codex 打不开了"
fi
echo "另一台电脑全部通过"
