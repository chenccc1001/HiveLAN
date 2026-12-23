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
node=$(command -v node) python=$(command -v python3 || command -v python)
step() { printf '\n===== %s（第 %s 秒）\n' "$*" "$SECONDS"; }
get() { curl -qfsSL --retry 3 --connect-timeout 20 "$@"; }
# 最多运行几秒，两种电脑都能用
bounded() { perl -e 'alarm shift; exec @ARGV' "$@"; }
# 等另一台电脑交出的文件，最多等几秒。
await() {
    local end=$((SECONDS + $2))
    until gh run download "$GITHUB_RUN_ID" -R "$GITHUB_REPOSITORY" -n "$1" -D "$out/got" 2>/dev/null; do
        [ "$SECONDS" -lt "$end" ] || fail "没等到 $1"
        [ -z "${3:-}" ] || busy "$3" || fail "那台电脑已经停了，没等到 $1"
        sleep 5
    done
}
# 名字里带某几个字的几台里，还有没跑完的
busy() {
    [ -n "$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/jobs?per_page=50" \
        -q ".jobs[]|select((.name|test(\"$1\")) and .status != \"completed\")|.name" 2>/dev/null)" ]
}

# 临时通道。控制服务器那头开，其他几台各在本机开一个入口，都当它是 127.0.0.1:8080。
url=http://127.0.0.1:8080
arch=arm64; [ "$(uname -m)" = arm64 ] || arch=amd64
tunnel() {
    local v=https://github.com/cloudflare/cloudflared/releases/download/2026.12.2 file="$out/bin/cloudflared" sha
    case $(uname -s) in
        Linux) sha=758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2 && get -o "$file" "$v/cloudflared-linux-amd64" ;;
        Darwin) sha=9a01239dc2fbdb1af4b7ea7230db612069ae2e6a2ca4466ee70e18b04b7156e3
            [ "$arch" = arm64 ] || sha=f64432dc7b116f78f70853900cc2bb2fd8bc2d9b38acd704b23dcdce2cacfa97
            get -o "$file.tgz" "$v/cloudflared-darwin-$arch.tgz" ;;
        *) sha=6957105acaf646bd45a85f651057bde93738a7124dc41d6324f8abfe530a7264 && file="$file.exe" && get -o "$file" "$v/cloudflared-windows-amd64.exe" ;;
    esac && [ "$(cat "$file.tgz" "$file" 2>/dev/null | shasum -a 256 | cut -d' ' -f1)" = "$sha" ] || fail "下载临时通道"
    [ ! -f "$file.tgz" ] || tar -xzf "$file.tgz" -C "$out/bin"
    chmod +x "$file"
    nohup "$file" "$@" >"$out/tunnel.log" 2>&1 </dev/null &
}
# 临时网址刚开出来，常常好几分钟都查不到。它和临时通道的总入口在同一处，直接把总入口的地址记进这台电脑的 hosts。
remember() {
    local ip
    ip=$(curl -qfsS --retry 5 -m 10 -H 'accept: application/dns-json' 'https://1.1.1.1/dns-query?name=api.trycloudflare.com&type=A' | grep -Eo '"data":"[0-9.]+"' | head -1 | tr -dc 0-9.)
    [ -n "$ip" ] || fail "查不到临时通道的地址"
    if [ -n "${WINDIR:-}" ]; then printf '\r\n%s %s\r\n' "$ip" "$1" >>"$(cygpath "$WINDIR")/System32/drivers/etc/hosts"
    else echo "$ip $1" | sudo tee -a /etc/hosts >/dev/null; fi || fail "记不下临时网址"
}
# 等 $1 秒内能连上控制服务器
reach() {
    local i
    for ((i=0; i<$1; i++)); do
        ! curl -qfsS -m 5 "$url/health" 2>/dev/null || { echo; return; }
        sleep 1
    done
    tail -20 "$out/tunnel.log"; fail "连不上控制服务器"
}

if [ "$1" = net ]; then
    get -o "$out/hs/headscale" https://github.com/juanfont/headscale/releases/download/v0.29.8/headscale_0.29.8_linux_amd64 &&
        sha256sum -c <<<"4f55dc066924bdc234a4b300c7330df4fbd89d42ba180176b6335d4a3c19759b  $out/hs/headscale" || fail "下载"
    chmod +x "$out/hs/headscale"
    tunnel tunnel --no-autoupdate --url tcp://127.0.0.1:8080
    cd "$out/hs" || exit 1
    for ((i=0; i<40; i++)); do
        # 分到的名字是四个词连起来的。日志里别的网址不能当成它。
        host=$(grep -Eo '([a-z0-9]+-){3}[a-z0-9]+\.trycloudflare\.com' "$out/tunnel.log" | head -1)
        [ -z "$host" ] || break
        sleep 1
    done
    cat "$out/tunnel.log"
    [ -n "$host" ] || fail "没开成临时通道"
    net=100.64 # Tailscale 用的公共网段
    cat >config.yaml <<YAML
server_url: $url
listen_addr: 127.0.0.1:8080
grpc_listen_addr: 127.0.0.1:50443
noise: { private_key_path: noise.key }
prefixes: { v4: $net.0.0/10, v6: fd7a:115c:a1e0::/48 }
derp: { urls: [https://controlplane.tailscale.com/derpmap/default] }
database: { type: sqlite, sqlite: { path: db.sqlite } }
dns: { magic_dns: false, override_local_dns: false }
policy: { mode: file, path: policy.json }
unix_socket: hs.sock
disable_check_updates: true
YAML
    # 四组互相看不见，工蜂都能叫 a
    printf '{"acls":[%s]}' "$(for u in ww mw wm mm; do printf '{"action":"accept","src":["%s@"],"dst":["%s@:*"]},' $u $u; done | sed 's/,$//')" >policy.json
    nohup ./headscale serve -c config.yaml >serve.log 2>&1 &
    sleep 4
    echo "$host" >"$out/got/host"
    reach 10
    for u in ww mw wm mm; do
        ./headscale -c config.yaml users create $u >/dev/null || { cat serve.log; fail "建用户"; }
        id=$(./headscale -c config.yaml users list -o json | jq ".[]|select(.name==\"$u\").id")
        for who in queen worker; do
            ./headscale -c config.yaml preauthkeys create --user "$id" --expiration 1h | tail -1 >"$out/got/$u-$who" || fail "发入网钥匙"
        done
    done
    exit
fi
if [ "$1" = net-wait ]; then
    sleep 60
    while busy '→'; do sleep 15; done
    cut -c1-220 "$out/hs/serve.log" | tail -60
    exit 0
fi

# PAIR 是 ww、mw、wm、mm，前一个字母是主力电脑，后一个是另一台。
queen=${PAIR%?} worker=${PAIR#?}
if [ "$1" != queen-2 ]; then
    await net 240 临时控制服务器
    remember "$(cat "$out/got/host")"
    tunnel access tcp --hostname "$(cat "$out/got/host")" --url 127.0.0.1:8080
    # 临时通道有时开得慢，见过要等十六分钟的
    reach 1500
fi
ts=$(cat "$repo/hive/TS_VERSION")
tailscale_exe="${PROGRAMFILES:-}/Tailscale/tailscale.exe"
if [ -n "${WINDIR:-}" ]; then source "$here/win.sh"; else source "$here/mac.sh"; fi

if [ "$1" = worker ]; then source "$here/pair-worker.sh"; exit; fi

# 向 Tailscale 后台要邀请、关登录过期，这两样没有账号，由替身回答。其余照常下载。
cat >"$out/shim.sh" <<SH
curl() {
    case \${!#} in
        https://api.tailscale.com/*/devices) cat >/dev/null
            printf '{"devices":[{"hostname":"%s","nodeId":"node1"}]}\n200\n' "\$(tailscale status --json | sed -n 's/.*"HostName": "\(hive-a-[^"]*\)".*/\1/p' | head -1)" ;;
        https://api.tailscale.com/*/keys) cat >/dev/null; printf '{"key":"%s"}\n200\n' "\$(cat '$out/got/$PAIR-worker')" ;;
        https://api.tailscale.com/*) cat >/dev/null; printf '{}\n200\n' ;;
        *) command curl "\$@" ;;
    esac
}
$([ -z "${WINDIR:-}" ] || echo 'tailscale() { "$PROGRAMFILES/Tailscale/tailscale.exe" "$@"; }')
SH
export BASH_ENV="$out/shim.sh"
hive() { if [ -n "${WINDIR:-}" ]; then powershell.exe -NoProfile -Command "& \"\$env:USERPROFILE\\.local\\bin\\hive.cmd\" $*; exit \$LASTEXITCODE"; else "$HOME/.local/bin/hive" "$@"; fi; }

if [ "$1" = queen-1 ]; then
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
        defaults write -g AppleLanguages -array zh-Hans-CN
    fi
    bounded 120 "${login[@]}" up --login-server="$url" --auth-key="$(cat "$out/got/$PAIR-queen")" --hostname="queen-$PAIR" --timeout=90s ${WINDIR:+--unattended} || {
        "${login[@]}" status; bounded 10 "${login[@]}" debug daemon-logs; fail "主力电脑没能入网"; }

    step "和发布时一样打包，安装主力电脑"
    (cd "$repo" && printf '%s\n' "$GITHUB_REPOSITORY" "$GITHUB_SHA" >hive/SOURCE &&
        tar -czf - -T hive/build/runtime-files.txt hive/SOURCE) >"$RUNNER_TEMP/pkg.tgz" || fail "打包"
    (cd "$out/pkg" && tar -xzf - <"$RUNNER_TEMP/pkg.tgz") || fail "解包"
    if [ -z "${WINDIR:-}" ]; then
        sudo mkdir -p /Applications/Tailscale.app/Contents/MacOS && sudo cp "$out/ts/tailscale" /Applications/Tailscale.app/Contents/MacOS/Tailscale
    fi
    bash "$out/pkg/hive/install.sh" || fail "安装"
    [ -n "${WINDIR:-}" ] || sudo rm -rf /Applications/Tailscale.app
    if [ -n "${WINDIR:-}" ]; then
        grep -n 'hive.cmd' "$HOME/.agents/skills/hive/SKILL.md" | head -3; cat "$HOME/.local/bin/hive.cmd"; head -5 "$HOME/.codex/rules/hive.rules"
    fi
    step "授权，发邀请"
    export HIVE_WIN_LOG="$out/win.log"
    if [ -n "${WINDIR:-}" ]; then click 确定 fake-token & else click 好 fake-token & fi
    hive token && grep -qx fake-token "$HOME/.hive/secrets/tailscale_api_token" || { cat "$out/win.log" 2>/dev/null; fail "授权"; }
    [ -z "${WINDIR:-}" ] || { (sleep 6; shot 复制邀请) & }
    click 复制邀请 &
    if [ "$worker" = w ]; then hive invite a --windows; else hive invite a; fi | tr -d '\r' >"$out/invite" || fail "邀请"
    grep -Ei -- '-?-queen-?key' "$out/invite" >"$out/line" || { cat "$out/invite"; fail "没有邀请"; }
    grep 邀请已复制 "$out/invite" || fail "没复制"
    exit
fi

# 主力电脑第二段
# GitHub 的 Mac 常要排队。那台还没开机，就不开始等它粘贴邀请。
for ((i=0; i<200; i++)); do
    grep -qE 'in_progress|completed' <<<"$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/jobs?per_page=50" \
        -q ".jobs[]|select(.name == \"$PAIR → worker\")|.status" 2>/dev/null)" && break
    sleep 15
done
step "接入"
[ -n "${WINDIR:-}" ] || app=/Applications/Orca.app
export ORCA_CLI_COMMAND="${ORCA_CLI_COMMAND:-/Applications/Orca.app/Contents/Resources/bin/orca}" LC_ALL="${LC_ALL:-en_US.UTF-8}"
hive add a || { sort "$HOME/.hive/connection.log" | uniq -c | tail -20; cat "$HOME"/.hive/workers/*.conf "$HOME/.hive/ssh_config" "$HOME/.hive/keys/queen_ed25519.pub"; grep -o "hive-queen" "$out/line";  fail "接入"; }
hive list
# 让测试也能用蜂王连工蜂的那几个函数
source "$HOME/.hive/lib/common.sh"; [ -z "${WINDIR:-}" ] || source "$HOME/.hive/lib/windows.sh"
on_bee() { hive_ssh_stdin a "$1"; }
restart_bee() {
    if [ "$worker" = w ]; then on_bee 'powershell.exe -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name = '"'node.exe'"' or Name = '"'codex.exe'"'\" | Where-Object CommandLine -like \"*orca-remote*\" | Invoke-CimMethod -MethodName Terminate | Out-Null"' </dev/null
    else on_bee "pkill -f orca-remote" </dev/null; fi
    return 0
}
step "登录：真的向 OpenAI 要一个验证码，网页上的授权用假钥匙代替"
hive login a >"$out/hint" 2>&1 &
logging=$!
click 获取验证码 && click 复制并打开授权页
for ((i=0; i<60; i++)); do ! grep -q 正在等待授权 "$out/hint" || break; sleep 1; done
sed -E 's/^[A-Z0-9]+-[A-Z0-9]+$/（验证码）/' "$out/hint"
if [ "$worker" = w ]; then
    on_bee 'd=$(ls -d ~/.hive/opt/codex/*/bin | tail -1); cat >/tmp/k; "$d/codex.exe" login --with-api-key </tmp/k; powershell.exe -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object CommandLine -like \"*login --device-auth*\" | Where-Object Name -eq codex.exe | Invoke-CimMethod -MethodName Terminate | Out-Null"' <<<"$short-fake"
else
    on_bee "\$HOME/.local/bin/codex login --with-api-key && pkill -f 'login --device-auth'" <<<"$short-fake"
fi || fail "工蜂的 Codex 不能用"
wait "$logging" || { tail -5 "$out/hint"; fail "登录"; }
label=$(sed -n 's/^名称：//p' "$out/hint" | tr -d '\r')
address=$(sed -n 's/^电脑地址：//p' "$out/hint" | tr -d '\r')
key=$(sed -n 's/^钥匙文件位置：//p' "$out/hint" | tr -d '\r')
echo "${label}｜${#address}｜$key"
[ -n "$label" ] && [ -n "$address" ] && [ -f "$key" ] || fail "没拿到三项连接资料"
hive="$HOME/.local/bin/hive"
[ -z "${WINDIR:-}" ] || { printf '#!/bin/bash\nMSYS2_ARG_CONV_EXCL="*" exec cmd.exe /d /c "%s" "$@"\n' "$(cygpath -w "$HOME/.local/bin/hive.cmd")" >"$out/bin/hive"; chmod +x "$out/bin/hive"; hive="$out/bin/hive"; }
MANUAL=${MANUAL:-}
# Windows 指挥 Mac 时不用电脑操控，跟着小窗口自己填
[ "$PAIR" != wm ] || MANUAL=1
source "$here/orca.sh"

step "移除工蜂"
for handle in $(orca terminal list --environment "$E" --json | field '*[t["handle"] for t in r["terminals"]]'); do
    orca terminal close --environment "$E" --terminal "$handle" --json >/dev/null || fail "关不掉工蜂上的终端"
done
orca environment stop --environment "$E" --yes --json >"$out/stop" && orca host rm --host "ssh:$H" --json >>"$out/stop" ||
    { cat "$out/stop"; fail "Orca 没有退出那台电脑"; }
"$hive" remove a || fail "移除"
printf '\n主力电脑全部通过，共 %s 秒\n' "$SECONDS"
