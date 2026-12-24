#!/bin/bash
# shellcheck disable=SC2034
# 用 GitHub 的两台一次性电脑，把 Mac 和 Windows 的四种搭配各接一遍。每台电脑各跑一份：
#   pair.sh net            开一个临时的 Tailscale 控制服务器，借 Cloudflare 的临时通道让其他几台连得上
#   pair.sh queen-1 / 2    主力电脑：安装、发邀请 / 接入、登录、接到 Orca、派活、移除
#   pair.sh worker         另一台电脑：等邀请，粘贴，等主力电脑用完，核对移除干净
# 没有 Tailscale 和 ChatGPT 账号，这两样和 run.sh 一样用替身。其余都是真的。绝不能在自己的电脑上运行。
set -u -o pipefail
here=$(cd "$(dirname "$0")" && pwd) || exit 1
[ -z "${WINDIR:-}" ] || { here=$(cygpath -m "$here"); shasum() { sha256sum "${@:3}"; }; }
source "$here/../helper.sh" || exit 1
[ "${GITHUB_ACTIONS:-}" = true ] || fail "只能在 GitHub 的临时电脑上运行"
repo=${here%/hive/tests/real}
out=$RUNNER_TEMP/real
[ -z "${WINDIR:-}" ] || out=$(cygpath -m "$out")
mkdir -p "$out/shots" "$out/hs" "$out/pkg" "$out/ts" "$out/bin" "$out/got" || exit 1
export out short=sk
# GitHub 的电脑都是英文系统。中文搭配强制显示中文，英文搭配什么都不设，看程序自己认不认得出来
[ "${REAL_LANG:-}" = en ] || export HIVE_LANG=zh
trio_seal() { "$node" "$here/trio-seal.mjs" "$@"; }
node=$(command -v node) python=$(command -v python3 || command -v python)
step() { printf '\n===== %s（第 %s 秒）\n' "$*" "$SECONDS"; }
get() { curl -qfsSL --retry 3 --connect-timeout 20 --max-time 180 --retry-max-time 240 "$@"; }
# 最多运行几秒，两种电脑都能用。gh 和 tailscale 自己不理会到点的信号，由外面这层来停
bounded() {
    perl -e 'my $t = shift; my $p = fork // die; exec @ARGV unless $p; $SIG{ALRM} = sub { kill 9, $p };
        alarm $t; waitpid $p, 0; exit($? & 127 ? 142 : $? >> 8)' "$@"
}
# 等另一台电脑交出的文件，最多等几秒。
await() {
    local end=$((SECONDS + $2))
    until bounded 20 gh run download "$GITHUB_RUN_ID" -R "$GITHUB_REPOSITORY" -n "$1-${GITHUB_RUN_ATTEMPT:-1}" -D "${4:-$out/got}" 2>/dev/null; do
        [ "$SECONDS" -lt "$end" ] || fail "没等到 $1"
        [ -z "${3:-}" ] || busy "$3" || fail "那台电脑已经停了，没等到 $1"
        sleep 5
    done
}
# GitHub 查不到状态时继续等，免得把 API 短暂掉线当成那台电脑已经停了。
job_status() {
    bounded 20 gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/${GITHUB_RUN_ATTEMPT:-1}/jobs?per_page=50" \
        -q ".jobs[]|select(.name|test(\"$1\"))|.status" 2>/dev/null
}
busy() {
    local status
    status=$(job_status "$1") || return 0
    [ -z "$status" ] || grep -qvx completed <<<"$status"
}

# 断网时记下当时的情况，好分清是 GitHub 的电脑掉线还是产品的错。只问公开网站，不印临时网址。
network_report() {
    local site pids=()
    echo "--- 当时的网络"
    for site in https://github.com https://cdn.jsdelivr.net https://1.1.1.1 https://pkgs.tailscale.com; do
        curl -qsS -o /dev/null -m 8 -w "$site %{http_code}，查到地址 %{time_namelookup} 秒，连上 %{time_connect} 秒，共 %{time_total} 秒\n" "$site" 2>&1 & pids+=($!)
    done
    wait "${pids[@]}"
    [ -n "${WINDIR:-}" ] || { scutil --dns | sed -n '1,/^DNS configuration (for/p' | grep -E 'resolver|nameserver|domain|reach' | head -24; netstat -rn -f inet | head -14; ls /etc/resolver 2>/dev/null; }
}

if [ "$1" = trio-key ]; then
    trio_seal key "$out/private.pem" "$out/public.pem" || fail "生成临时接收公钥"
    exit
fi

# 临时通道。控制服务器那头开，其他几台各在本机开一个入口，都当它是 127.0.0.1:8080。
url=http://127.0.0.1:8080
arch=arm64; [ "$(uname -m)" = arm64 ] || arch=amd64
get_tunnel() {
    local v=https://github.com/cloudflare/cloudflared/releases/download/2026.12.2 sha
    tunnel_bin="$out/bin/cloudflared"
    case $(uname -s) in
        Linux) sha=758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2 && get -o "$tunnel_bin" "$v/cloudflared-linux-amd64" ;;
        Darwin) sha=9a01239dc2fbdb1af4b7ea7230db612069ae2e6a2ca4466ee70e18b04b7156e3
            [ "$arch" = arm64 ] || sha=f64432dc7b116f78f70853900cc2bb2fd8bc2d9b38acd704b23dcdce2cacfa97
            get -o "$tunnel_bin.tgz" "$v/cloudflared-darwin-$arch.tgz" ;;
        *) sha=6957105acaf646bd45a85f651057bde93738a7124dc41d6324f8abfe530a7264 && tunnel_bin="$tunnel_bin.exe" && get -o "$tunnel_bin" "$v/cloudflared-windows-amd64.exe" ;;
    esac && [ "$(cat "$tunnel_bin.tgz" "$tunnel_bin" 2>/dev/null | shasum -a 256 | cut -d' ' -f1)" = "$sha" ] || tunnel_failure "无法下载或校验临时通道工具"
    [ ! -f "$tunnel_bin.tgz" ] || tar -xzf "$tunnel_bin.tgz" -C "$out/bin" || tunnel_failure "无法解包临时通道工具"
    chmod +x "$tunnel_bin" || tunnel_failure "临时通道工具不能运行"
}
tunnel_failure() {
    echo "::error::测试环境：Cloudflare 临时通道故障。$*" >&2
    tail -n 8 "$out"/tunnel*.log "$out"/probe*.log 2>/dev/null |
        sed -E 's/[a-z0-9.-]+\.trycloudflare\.com/<临时通道>/g; s/([0-9]{1,3}\.){3}[0-9]{1,3}/<地址>/g'
    exit 1
}
# 临时网址刚开出来，常常好几分钟都查不到。它和临时通道的总入口在同一处，直接把总入口的地址记进这台电脑的 hosts。
remember() {
    local ip
    ip=$(curl -qfsS --retry 2 --retry-max-time 12 -m 5 -H 'accept: application/dns-json' 'https://1.1.1.1/dns-query?name=api.trycloudflare.com&type=A' | grep -Eo '"data":"[0-9.]+"' | head -1 | tr -dc 0-9.)
    [ -n "$ip" ] || tunnel_failure "查不到临时通道的地址"
    if [ -n "${WINDIR:-}" ]; then printf '\r\n%s %s\r\n' "$ip" "$1" >>"$(cygpath "$WINDIR")/System32/drivers/etc/hosts"
    else echo "$ip $1" | sudo tee -a /etc/hosts >/dev/null; fi || tunnel_failure "记不下临时网址"
}
# 给健康检查一个总时限，单次请求超时也计入。
healthy() { [[ $(curl -qfsS -m 4 "$1/health" 2>/dev/null) = *'"status":"pass"'* ]]; }
reach() {
    local end=$((SECONDS + $2))
    while [ "$SECONDS" -lt "$end" ]; do
        healthy "$1" && return 0
        sleep 2
    done
    return 1
}

if [ "$1" = net ]; then
    get -o "$out/hs/headscale" https://github.com/juanfont/headscale/releases/download/v0.29.8/headscale_0.29.8_linux_amd64 &&
        sha256sum -c <<<"4f55dc066924bdc234a4b300c7330df4fbd89d42ba180176b6335d4a3c19759b  $out/hs/headscale" || fail "下载"
    chmod +x "$out/hs/headscale"
    cd "$out/hs" || exit 1
    # shellcheck source=hive/tests/real/pair-network.sh
    source "$here/pair-network.sh"
    groups=()
    case ${REAL_SUITE:-all} in
        trio) groups=(trio) ;;
        pair) groups=(ww mw wm mm) ;;
        *) groups=(ww mw wm mm trio) ;;
    esac
    headscale_config "$url" "${groups[@]}" || fail "写控制服务器配置"
    nohup ./headscale serve -c config.yaml >serve.log 2>&1 &
    reach "$url" 15 || { tail -20 serve.log; fail "测试用的 Headscale 没启动"; }
    get_tunnel
    step "从外面验证临时通道"
    # 临时网址的路由见过等十六分钟才生效。换网址时让前一条继续等，哪个先通就用哪个。
    end=$((SECONDS + 1020))
    selected=
    origins=() probes=() hosts=()
    for ((attempt=1; attempt<=3; attempt++)); do
        tunnel_log="$out/tunnel-$attempt.log"
        options=(tunnel --no-autoupdate --url tcp://127.0.0.1:8080)
        [ "$attempt" -ne 2 ] || options+=(--protocol http2)
        nohup "$tunnel_bin" "${options[@]}" >"$tunnel_log" 2>&1 </dev/null &
        origins[$attempt]=$!
        for ((i=0; i<20; i++)); do
            host=$(grep -Eo '([a-z0-9]+-){3}[a-z0-9]+\.trycloudflare\.com' "$tunnel_log" | head -1)
            [ -z "$host" ] || break
            kill -0 "${origins[$attempt]}" 2>/dev/null || break
            sleep 1
        done
        [ -n "$host" ] || continue
        hosts[$attempt]=$host
        remember "$host"
        nohup "$tunnel_bin" access tcp --hostname "$host" --url "127.0.0.1:$((8080 + attempt))" >"$out/probe-$attempt.log" 2>&1 </dev/null &
        probes[$attempt]=$!
        if reach "http://127.0.0.1:$((8080 + attempt))" 15; then
            selected=$attempt
            break
        fi
        [ "$attempt" -eq 3 ] || echo "第 $attempt 条临时通道还没通，另开一条一起等"
    done
    while [ -z "$selected" ] && [ "$SECONDS" -lt "$end" ]; do
        live=0
        for i in "${!probes[@]}"; do
            kill -0 "${origins[$i]}" "${probes[$i]}" 2>/dev/null || continue
            live=1
            if healthy "http://127.0.0.1:$((8080 + i))"; then selected=$i; break; fi
        done
        [ "$live" = 1 ] || break
        [ -n "$selected" ] || sleep 2
    done
    for i in "${!origins[@]}"; do
        [ -z "${probes[$i]:-}" ] || kill "${probes[$i]}" 2>/dev/null
        [ "$i" = "$selected" ] || kill "${origins[$i]}" 2>/dev/null
    done
    [ -n "$selected" ] || tunnel_failure "各条通道都没能从外面连上控制服务器"
    echo "${hosts[$selected]}" >"$out/got/host"
    step "临时通道已通过检查"
    for u in "${groups[@]}"; do
        ./headscale -c config.yaml users create "$u" >/dev/null || fail "创建临时网络账号"
        id=$(./headscale -c config.yaml users list -o json | jq ".[]|select(.name==\"$u\").id")
        roles=(queen worker) keydir="$out/got"
        [ "$u" != trio ] || { roles=(queen a b a-retry b-retry); keydir="$out"; }
        for who in "${roles[@]}"; do
            ./headscale -c config.yaml preauthkeys create --user "$id" --expiration 1h | tail -1 >"$keydir/$u-$who" || fail "发入网钥匙"
        done
        if [ "$u" = trio ]; then
            await trio-public-queen 180 '^trio → queen$' "$out"
            tar -cf "$out/trio-keys" -C "$out" trio-queen trio-a trio-b trio-a-retry trio-b-retry &&
                trio_seal seal "$out/public.pem" "$out/trio-keys" "$out/got/trio-keys.sealed" || fail "加密临时入网钥匙"
        fi
    done
    exit
fi
if [ "$1" = net-wait ]; then
    while busy '→'; do sleep 10; done
    [ "${REAL_SUITE:-all}" = trio ] || cut -c1-220 "$out/hs/serve.log" | tail -60
    exit 0
fi

# PAIR 是 ww、mw、wm、mm，前一个字母是主力电脑，后一个是另一台。
queen=${PAIR%?} worker=${PAIR#?}
[ "$PAIR" != trio ] || { queen=w; worker=w; }
if [ "$1" != queen-2 ]; then
    get_tunnel
    step "等临时控制服务器验证通道"
    await net 1200 临时控制服务器
    remember "$(cat "$out/got/host")"
    nohup "$tunnel_bin" access tcp --hostname "$(cat "$out/got/host")" --url 127.0.0.1:8080 >"$out/tunnel.log" 2>&1 </dev/null &
    step "从这台电脑检查临时通道"
    reach "$url" 240 || tunnel_failure "这台电脑连不上已验证的控制服务器"
fi
ts=$(cat "$repo/hive/TS_VERSION")
tailscale_exe="${PROGRAMFILES:-}/Tailscale/tailscale.exe"
if [ -n "${WINDIR:-}" ]; then source "$here/win.sh"; else source "$here/mac.sh"; fi

if [ "$1" = worker ]; then source "$here/pair-worker.sh"; exit; fi

# 向 Tailscale 后台要邀请、关登录过期，这两样没有账号，由替身回答。其余照常下载。
cat >"$out/shim.sh" <<SH
source '$here/pair-network.sh'
curl() {
    case \${!#} in
        https://api.tailscale.com/*/devices) cat >/dev/null
            if [ '$PAIR' = trio ]; then
                tailscale status --json | '$node' '$here/trio-devices.mjs'
                return
            fi
            printf '{"devices":[{"addresses":["%s"]},{"hostname":"%s","nodeId":"node1"}]}\n200\n' "\$(tailscale ip -4)" "\$(tailscale status --json | sed -n 's/.*"HostName": "\(hive-a-[^"]*\)".*/\1/p' | head -1)" ;;
        https://api.tailscale.com/*/keys) cat >/dev/null; headscale_invite_reply '$out/got/$PAIR-'"\${TRIO_BEE:-worker}" ;;
        https://api.tailscale.com/*) cat >/dev/null; printf '{}\n200\n' ;;
        *) command curl "\$@" ;;
    esac
}
$([ -z "${WINDIR:-}" ] || echo 'tailscale() { "$PROGRAMFILES/Tailscale/tailscale.exe" "$@"; }')
SH
export BASH_ENV="$out/shim.sh"
hive() { if [ -n "${WINDIR:-}" ]; then powershell.exe -NoProfile -Command "& \"\$env:USERPROFILE\\.local\\bin\\hive.cmd\" $*; exit \$LASTEXITCODE"; else "$HOME/.local/bin/hive" "$@"; fi; }

invite_file="$HOME/$(zh_en '工蜂的邀请/工蜂 a 的邀请' 'Worker invitations/Invitation for worker computer a').txt"
hive_launcher() {
    hive="$HOME/.local/bin/hive"
    [ -z "${WINDIR:-}" ] || { printf '#!/bin/bash\nMSYS2_ARG_CONV_EXCL="*" exec cmd.exe /d /c "%s" "$@"\n' "$(cygpath -w "$HOME/.local/bin/hive.cmd")" >"$out/bin/hive"; chmod +x "$out/bin/hive"; hive="$out/bin/hive"; }
}

remove_bee() {
    step "移除工蜂 $1"
    "$hive" remove "$1" || fail "移除"
    ! grep -Fq "\"$H\"" <<<"$(orca host list --json)" || fail "Orca 里还留着那一行"
}

if [ "$1" = queen-1 ]; then
    if [ "$PAIR" = trio ]; then
        trio_seal open "$out/private.pem" "$out/got/trio-keys.sealed" "$out/trio-keys" &&
            tar -xf - -C "$out/got" <"$out/trio-keys" || fail "解开临时入网资料"
    fi
    step "主力电脑入网，装 Orca"
    if [ -n "${WINDIR:-}" ]; then
        ts=$(sed -n "s/^ *\$version = '\(1\..*\)'$/\1/p" "$repo/hive/join.ps1")
        get -o "$out/ts.msi" "https://pkgs.tailscale.com/stable/tailscale-setup-$ts-amd64.msi" && get -o "$out/orca.exe" https://github.com/stablyai/orca/releases/latest/download/orca-windows-setup.exe || fail "下载"
        raw msiexec.exe /i "$(cygpath -w "$out/ts.msi")" /quiet /norestart TS_NOLAUNCH=1; raw "$(cygpath "$out/orca.exe")" /S
        sleep 3; login=("$tailscale_exe")
    else
        get -o "$out/orca.dmg" https://github.com/stablyai/orca/releases/latest/download/orca-macos-${arch/amd64/x64}.dmg && mkdir "$out/mnt" &&
            hdiutil attach -nobrowse -readonly -quiet -mountpoint "$out/mnt" "$out/orca.dmg" && ditto "$out/mnt/Orca.app" /Applications/Orca.app || fail "装 Orca"
        get "https://github.com/$GITHUB_REPOSITORY/releases/download/tailscale-$ts/tailscaled-$ts-darwin-$arch.tar.gz" | tar -xzf - -C "$out/ts" || fail "下载 Tailscale"
        # shellcheck disable=SC2024
        sudo "$out/ts/tailscaled" --state="$out/ts/state" >"$out/ts/log" 2>&1 &
        sleep 3; sudo cp "$out/ts/tailscale" /usr/local/bin/tailscale; login=(sudo /usr/local/bin/tailscale)
        [ "${REAL_LANG:-}" = en ] || defaults write -g AppleLanguages -array zh-Hans-CN
    fi
    bounded 120 "${login[@]}" up --login-server="$url" --auth-key="$(cat "$out/got/$PAIR-queen")" --hostname="queen-$PAIR" --timeout=90s ${WINDIR:+--unattended} || {
        if [ "$PAIR" != trio ]; then "${login[@]}" status; bounded 10 "${login[@]}" debug daemon-logs; fi
        fail "主力电脑没能入网"; }

    step "和发布时一样打包，安装主力电脑"
    (cd "$repo" && printf '%s\n' "$GITHUB_REPOSITORY" "$GITHUB_SHA" >hive/SOURCE &&
        tar -czf - -T hive/build/runtime-files.txt hive/SOURCE) >"$RUNNER_TEMP/pkg.tgz" || fail "打包"
    (cd "$out/pkg" && tar -xzf - <"$RUNNER_TEMP/pkg.tgz") || fail "解包"
    if [ -z "${WINDIR:-}" ]; then
        sudo mkdir -p /Applications/Tailscale.app/Contents/MacOS && sudo cp "$out/ts/tailscale" /Applications/Tailscale.app/Contents/MacOS/Tailscale
    fi
    bash "$out/pkg/hive/install.sh" || fail "安装"
    [ -n "${WINDIR:-}" ] || sudo rm -rf /Applications/Tailscale.app
    step "授权，发邀请"
    export HIVE_WIN_LOG="$out/win.log"
    if [ -n "${WINDIR:-}" ]; then click "$(zh_en 确定 OK)" fake-token & else click "$(zh_en 好 OK)" fake-token & fi
    hive token && grep -qx fake-token "$HOME/.hive/secrets/tailscale_api_token" || { cat "$out/win.log" 2>/dev/null; fail "授权"; }
    if [ "$PAIR" = trio ]; then
        source "$here/trio.sh" invite
        exit
    fi
    # 只有两台都是 Mac 才点「复制邀请」，别的存成文件带过去
    button=$(zh_en 存成文件 'Save as a file')
    [ "$PAIR" != mm ] || button=$(zh_en 复制邀请 'Copy invitation')
    click "$button" &
    if [ "$worker" = w ]; then hive invite a --windows; else hive invite a; fi | tr -d '\r' >"$out/invite" || fail "邀请"
    grep -Ei -- '-?-queen-?key' "$out/invite" >"$out/line" || { cat "$out/invite"; fail "没有邀请"; }
    if [ "$PAIR" = mm ]; then
        grep 邀请已复制 "$out/invite" || fail "没复制"
    else
        grep 邀请存成了文件 "$out/invite" && [ "$(cat "$invite_file")" = "$(cat "$out/line")" ] || fail "没存成文件"
        sleep 4; shot 存成文件
    fi
    exit
fi

# 主力电脑第二段
[ -n "${WINDIR:-}" ] || app=/Applications/Orca.app
export ORCA_CLI_COMMAND="${ORCA_CLI_COMMAND:-/Applications/Orca.app/Contents/Resources/bin/orca}" LC_ALL="${LC_ALL:-en_US.UTF-8}"
if [ "$PAIR" = trio ]; then
    source "$here/trio.sh" run
    exit
fi
# GitHub 的 Mac 还在排队时先走主力电脑自己的欢迎页，不让接入提前超时。
(
    for ((i=0; i<120; i++)); do
        case $(job_status "^$PAIR → worker$") in
            in_progress) break ;;
            completed) fail "接入前另一台 GitHub 电脑已停止，请查看它的日志" ;;
        esac
        sleep 10
    done
    [ "$i" -lt 120 ] || fail "测试环境：GitHub 没有及时分到另一台电脑"
    step "接入"
    hive add a || { network_report; sort "$HOME/.hive/connection.log" | uniq -c | tail -20; fail "接入"; }
) &
adding=$!
source "$here/orca.sh" prepare
wait "$adding" || exit 1
hive list
[ ! -e "$invite_file" ] || fail "接好了还留着邀请文件"
# 让测试也能用蜂王连工蜂的那几个函数
source "$HOME/.hive/lib/common.sh"; [ -z "${WINDIR:-}" ] || source "$HOME/.hive/lib/windows.sh"
on_bee() { hive_ssh_stdin a "$1"; }
restart_bee() {
    if [ "$worker" = w ]; then on_bee 'powershell.exe -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name = '"'node.exe'"' or Name = '"'codex.exe'"'\" | Where-Object CommandLine -like \"*orca-remote*\" | Invoke-CimMethod -MethodName Terminate | Out-Null"' </dev/null
    else on_bee "pkill -f orca-remote" </dev/null; fi
    return 0
}
step "登录：网页真的打开，登录结果真的转给工蜂。没有真的 ChatGPT 账号，最后一步用假钥匙代替"
# 这台 Windows 从没开过浏览器，先关掉 Edge 的欢迎页，截图才看得到登录页
[ -z "${WINDIR:-}" ] || raw reg.exe add 'HKLM\SOFTWARE\Policies\Microsoft\Edge' /v HideFirstRunExperience /t REG_DWORD /d 1 /f >/dev/null
hive login a >"$out/hint" 2>&1 &
logging=$!
click "$(zh_en 打开登录网页 'Open sign-in page')"
for ((i=0; i<60; i++)); do ! grep -q 登录网页已经打开 "$out/hint" && kill -0 "$logging" 2>/dev/null || break; sleep 1; done
cat "$out/hint"; sleep 20; shot 登录网页
# 本人登录完，浏览器会带着结果跳回本机的这个端口。编一个假的，工蜂上的 Codex 收到后应当说对不上
[ "$(curl -qs --noproxy '*' --max-time 20 'http://127.0.0.1:1455/auth/callback?code=x&state=x')" = 'State mismatch' ] || fail "登录结果没转到工蜂"
if [ "$worker" = w ]; then
    on_bee 'd=$(ls -d ~/.hive/opt/codex/*/bin | tail -1); cat >/tmp/k; "$d/codex.exe" login --with-api-key </tmp/k' <<<"$short-fake"
else
    on_bee "\$HOME/.local/bin/codex login --with-api-key" <<<"$short-fake"
fi || fail "工蜂的 Codex 不能用"
wait "$logging" || { tail -5 "$out/hint"; fail "登录"; }
# 网页没走完时，工蜂上等着的 Codex 也要停得下来
on_bee 'rm -f ~/.hive/login/open; for i in 1 2 3 4 5 6 7 8 9 10; do [ -e ~/.hive/login/output ] || exit 0; sleep 1; done; exit 1' </dev/null || fail "工蜂上的登录停不下来"
hive_launcher
source "$here/orca.sh" prepared

step "照入门指引把一个文件夹送过去，再取回来"
mkdir -p "$out/送 过去/里面" && echo 甲乙丙 >"$out/送 过去/里面/一 份.txt" || fail "准备要送的文件"
copy() {
    if [ -n "${WINDIR:-}" ]; then
        [ "$(ps "scp -F \"\$env:USERPROFILE\.hive\ssh_config\" -rp '$1' '$2'; if (!\$LASTEXITCODE) { 'ok' }" | tail -1)" = ok ]
    else scp -F ~/.hive/ssh_config -rp "$1" "$2"; fi || { tail -c 1500 "$out/ps.log"; fail "没有送到或取回"; }
}
copy "$out/送 过去" "hive-a:${W##*[\\/]}/第 1 次"
copy "hive-a:${W##*[\\/]}/第 1 次" "$out/取 回来"
cmp "$out/送 过去/里面/一 份.txt" "$out/取 回来/里面/一 份.txt" || fail "取回的文件不一样"
echo "送过去又取回来，内容一样"

remove_bee a
printf '\n主力电脑全部通过，共 %s 秒\n' "$SECONDS"
