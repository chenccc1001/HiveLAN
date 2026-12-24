#!/bin/bash
# 在 GitHub 的一次性 Mac 上，用真的软件把整个流程走一遍：安装主力电脑，发邀请，在“另一台电脑”
# 的终端里粘贴，加入网络，传 Codex，接到 Orca，打开 main-蜂王 派一次活，两边的程序都关掉再打开后再派一次，最后移除工蜂。
# “另一台电脑”是同一台 Mac 上的新账号。没有 Tailscale 账号，用自己开的控制服务器代替官方的；
# 没有 ChatGPT 账号，用 fake-model.mjs 代替模型。其余都是真的。
# 会新建账号、改系统设置，绝不能在自己的电脑上运行。
set -u -o pipefail
here=$(cd "$(dirname "$0")" && pwd) || exit 1
source "$here/../helper.sh" || exit 1
[ "${GITHUB_ACTIONS:-}" = true ] && [ "$(id -un)" = runner ] || fail "只能在 GitHub 的临时 Mac 上运行"
repo=$(cd "$here/../../.." && pwd) || exit 1
out=$RUNNER_TEMP/real
mkdir -p "$out/bin" "$out/ts" "$out/hs" "$out/pkg" "$out/old" "$out/mnt" || exit 1
export out LC_ALL=en_US.UTF-8 HIVE_LANG=zh
# 拆开写，免得测试用的假钥匙被当成真的。
prefix=tskey short=sk
# 测试自己要用的，先记下位置。
node=$(realpath "$(command -v node)") && python=$(realpath "$(command -v python3)") || exit 1
app=/Applications/Orca.app
step() { printf '\n===== %s（第 %s 秒）\n' "$*" "$SECONDS"; }
get() { curl -qfsSL --retry 3 --connect-timeout 20 "$@"; }
# 像重启过一样，结束另一个账号的所有程序。
restart_bee() { sudo pkill -KILL -u bee; }
on_bee() { ssh -F "$HOME/.hive/ssh_config" -o BatchMode=yes hive-a -- "$1"; }
# shellcheck source=tests/real/mac.sh
source "$here/mac.sh" || exit 1
defaults write -g AppleLanguages -array zh-Hans-CN

if [ "${FRESH:-}" = 1 ]; then
    step "把预装的开发工具和 Homebrew 藏起来，像全新的 Mac"
    sudo mkdir /Applications/off && sudo mv /Applications/Xcode*.app /Library/Developer/CommandLineTools /Applications/off &&
        sudo xcode-select --reset && sudo mv /usr/local/bin /usr/local/bin-off || fail "藏起开发工具"
    if xcode-select -p 2>/dev/null; then fail "还找得到开发工具"; fi
    mkdir "$out/off"
    for file in .zshenv .zprofile .zshrc .bash_profile .bashrc .profile; do
        [ ! -e "$HOME/$file" ] || mv "$HOME/$file" "$out/off/" || exit 1
    done
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    # 真的工蜂上没有 Orca。装进自己的“应用程序”，另一个账号进不来，就看不到。
    app=$HOME/Applications/Orca.app
    mkdir -p "$HOME/Applications" && chmod 700 "$HOME" || exit 1
fi

step "$(sw_vers -productVersion) $(uname -m)：新建账号当另一台电脑"
bee_pw=$(openssl rand -hex 10)
sudo sysadminctl -addUser bee -fullName Bee -password "$bee_pw" -admin 2>/dev/null
sudo createhomedir -c -u bee >/dev/null 2>&1
bee_home=~bee
[ -d "$bee_home" ] || fail "新建账号"
# 这里的管理员默认不用输密码，改回普通 Mac 的样子。
echo 'bee ALL=(ALL) PASSWD: ALL' | sudo tee /etc/sudoers.d/zz-bee >/dev/null
# 普通人的“终端”没有完全磁盘访问权限，systemsetup 会拒绝打开远程登录。这里不拦，照它的原话替它拒绝。
if [ "${FRESH:-}" = 1 ]; then
    mkdir -p /var/tmp/shim
    cat >/var/tmp/shim/systemsetup <<'SH'
#!/bin/bash
[ "$*" != '-setremotelogin on' ] || {
    echo 'setremotelogin: Turning Remote Login on or off requires Full Disk Access privileges.'; exit 1; }
exec /usr/sbin/systemsetup "$@"
SH
    chmod 755 /var/tmp/shim /var/tmp/shim/systemsetup
    echo 'Defaults:bee secure_path="/var/tmp/shim:/usr/bin:/bin:/usr/sbin:/sbin"' | sudo tee -a /etc/sudoers.d/zz-bee >/dev/null
fi
sudo launchctl bootout system/com.openssh.sshd 2>/dev/null
sudo launchctl disable system/com.openssh.sshd
sleep 2
if nc -z 127.0.0.1 22 2>/dev/null; then fail "没能先关掉远程登录"; fi

# 交给系统单独启动，不带自动检查的环境和权限。结果码放在 rc。
paste_invite() {
    local log="$out/$1.log" plist="$out/$1.plist" label="hive.$1"
    : >"$log"
    plutil -create xml1 "$plist" && plutil -insert Label -string "$label" "$plist" &&
        plutil -insert ProgramArguments -json "[\"/usr/bin/expect\", \"$here/paste.exp\", \"$2\"]" "$plist" &&
        plutil -insert EnvironmentVariables -json "{\"bee_pw\": \"$bee_pw\", \"LC_ALL\": \"en_US.UTF-8\"}" "$plist" &&
        plutil -insert RunAtLoad -bool true "$plist" && plutil -insert StandardOutPath -string "$log" "$plist" &&
        plutil -insert StandardErrorPath -string "$log" "$plist" || return
    sudo chown root "$plist"; sudo launchctl bootstrap system "$plist" || return
    while grep -q 'state = running' <<<"$(sudo launchctl print "system/$label" 2>/dev/null)"; do sleep 1; done
    rc=$(sudo launchctl print "system/$label" | sed -n 's/.*last exit code = \([0-9]*\).*/\1/p')
    sudo launchctl bootout "system/$label"
    sed -E "s/$prefix-auth-[a-z0-9]+/（钥匙）/g" "$log" | sed -n '/^正在准备连接/,/^结果/p'
}

step "准备主力电脑：替掉要 Tailscale 账号的一处，装最新版 Orca"
cat >"$out/bin/curl" <<SH
#!/bin/bash
case \${!#} in
    https://api.tailscale.com/*/devices) cat >/dev/null
        printf '{"devices":[{"addresses":["%s"]},{"hostname":"%s","nodeId":"node1"}]}\n200\n' "\$('$out/bin/tailscale' ip -4)" "\$(cat /var/tmp/hive-joined 2>/dev/null)" ;;
    https://api.tailscale.com/*/keys) cat >/dev/null; printf '{"key":"$prefix-auth-%s"}\n200\n' "\$(openssl rand -hex 12)" ;;
    https://api.tailscale.com/*) cat >/dev/null; printf '{}\n200\n' ;;
    *) exec /usr/bin/curl "\$@" ;;
esac
SH
# 主力电脑的 Tailscale 用同一套真程序，另开一个不建虚拟网卡的后台。
printf '#!/bin/bash\nexec "%s/ts/tailscale" --socket="%s/queen.sock" "$@"\n' "$out" "$out" >"$out/bin/tailscale"
chmod +x "$out/bin/"*
chip=arm64 go=arm64 hs_sha=7348ad39eabc943dad14b78d268bd43c2189aae34756ee60e5f09ce36b54c4d3
[ "$(uname -m)" = arm64 ] || { chip=x64 go=amd64 hs_sha=0f169588fa533d5780d0bc13aca3b47c2a949c260e489db899679217bf793a47; }
get -o "$out/orca.dmg" "https://github.com/stablyai/orca/releases/latest/download/orca-macos-$chip.dmg" &&
    hdiutil attach -nobrowse -readonly -quiet -mountpoint "$out/mnt" "$out/orca.dmg" &&
    ditto "$out/mnt/Orca.app" "$app" && hdiutil detach -quiet "$out/mnt" || fail "装 Orca"
export ORCA_CLI_COMMAND="$app/Contents/Resources/bin/orca"
echo "Orca $(defaults read "$app/Contents/Info" CFBundleShortVersionString)"

step "自己开一个 Tailscale 控制服务器，主力电脑先入网"
hs="$out/hs"
get -o "$hs/headscale" "https://github.com/juanfont/headscale/releases/download/v0.29.8/headscale_0.29.8_darwin_$go" &&
    [ "$(digest "$hs/headscale")" = "$hs_sha" ] && chmod +x "$hs/headscale" || fail "下载控制服务器"
net=100.64 # Tailscale 用的公共网段
cat >"$hs/config.yaml" <<YAML
server_url: http://127.0.0.1:8080
listen_addr: 127.0.0.1:8080
grpc_listen_addr: 127.0.0.1:50443
noise: { private_key_path: $hs/noise.key }
prefixes: { v4: $net.0.0/10, v6: fd7a:115c:a1e0::/48 }
derp: { urls: [https://controlplane.tailscale.com/derpmap/default] }
database: { type: sqlite, sqlite: { path: $hs/db.sqlite } }
dns: { magic_dns: false, override_local_dns: false }
unix_socket: $hs/hs.sock
disable_check_updates: true
YAML
"$hs/headscale" serve -c "$hs/config.yaml" >"$hs/serve.log" 2>&1 &
sleep 4
"$hs/headscale" -c "$hs/config.yaml" users create hive
for who in queen bee; do
    "$hs/headscale" -c "$hs/config.yaml" preauthkeys create --user 1 --expiration 1h >"$hs/$who-key" || fail "发入网钥匙"
done
ts=$(cat "$repo/hive/TS_VERSION") || exit 1
get "https://github.com/$GITHUB_REPOSITORY/releases/download/tailscale-$ts/tailscaled-$ts-darwin-$go.tar.gz" | tar -xzf - -C "$out/ts" ||
    fail "下载 Tailscale"
"$out/ts/tailscaled" --tun=userspace-networking --socket="$out/queen.sock" --state="$out/queen.state" --port=0 >"$out/queen.log" 2>&1 &
sleep 3
"$out/bin/tailscale" up --login-server=http://127.0.0.1:8080 --auth-key="file:$hs/queen-key" --hostname=queen --timeout=60s ||
    fail "主力电脑没能入网"

step "和发布时一样打包，安装主力电脑"
(cd "$repo" && printf '%s\n' "$GITHUB_REPOSITORY" "$GITHUB_SHA" >hive/SOURCE &&
    tar -czf "$out/pkg.tgz" -T hive/build/runtime-files.txt hive/SOURCE) && tar -xzf "$out/pkg.tgz" -C "$out/pkg" || fail "打包"
# 装的时候要看到 Tailscale 应用，装完就拿走，后面只用命令。
sudo mkdir -p /Applications/Tailscale.app/Contents/MacOS &&
    sudo cp "$out/bin/tailscale" /Applications/Tailscale.app/Contents/MacOS/Tailscale || exit 1
if [ "${UPGRADE:-}" = 1 ]; then
    # 先装说明书里写的已发布版本，再升级。
    url=$(grep -Eo 'https://github.com/[^ ]+/hive-[0-9.]+\.tar\.gz' "$repo/hive/README.md" | head -1)
    get "$url" | tar -xzf - -C "$out/old" && /bin/bash "$out/old/hive/install.sh" || fail "装旧版 $url"
    echo "先装了 $(cat "$HOME/.hive/VERSION")"
fi
/bin/bash "$out/pkg/hive/install.sh" && cmp "$repo/hive/VERSION" "$HOME/.hive/VERSION" || fail "安装"
sudo rm -rf /Applications/Tailscale.app
export PATH="$out/bin:$PATH"
hive="$HOME/.local/bin/hive"
click 好 fake-token &
"$hive" token </dev/null && [ "$(cat "$HOME/.hive/secrets/tailscale_api_token")" = fake-token ] || fail "授权"

step "发邀请，点「复制邀请」，剪贴板里就是那一行"
click 复制邀请 &
"$hive" invite a >"$out/invite" && grep -F -- '--queen-key' "$out/invite" >"$out/line" || fail "没有邀请"
[ "$(pbpaste)" = "$(cat "$out/line")" ] || fail "剪贴板内容不同"

step "另一台电脑粘贴。这把钥匙是假的，应当加入失败"
paste_invite join1 "$out/line"
[ "$rc" = 10 ] || fail "结果应当是加入失败，实际 $rc"

step "说「加入失败」，换一条新邀请，这次存成文件。先输错一次密码，再加入"
click 存成文件 &
"$hive" invite a --new >"$out/invite2" && grep -F -- '--queen-key' "$out/invite2" >"$out/line2" || fail "没有新邀请"
if cmp -s "$out/line" "$out/line2"; then fail "还是旧邀请"; fi
[ "$(cat "$HOME/工蜂的邀请/工蜂 a 的邀请.txt")" = "$(cat "$out/line2")" ] || fail "没存成文件"
sleep 3; mkdir -p "$out/shots"; shot 存成文件
# 邀请不改。只在入网时把地址换成临时服务器，把假钥匙换成它发的真钥匙。
sudo mv /usr/local/bin/tailscale /usr/local/bin/tailscale.real || fail "没装上 Tailscale"
cat >"$out/tailscale-worker" <<SH
#!/bin/bash
[ "\$1" = up ] || exec /usr/local/bin/tailscale.real "\$@"
IFS= read -r key && [ -n "\$key" ] || exit 2
for a in "\$@"; do case \$a in --hostname=*) echo "\${a#*=}" >/var/tmp/hive-joined ;; esac; done
exec /usr/local/bin/tailscale.real up --login-server=http://127.0.0.1:8080 "\${@:2}" <"$hs/bee-key"
SH
sudo install -m 755 "$out/tailscale-worker" /usr/local/bin/tailscale || exit 1
# 临时 Mac 从不睡着，先改成和家里的 Mac 一样
sudo pmset -c sleep 10
paste_invite join2 "$out/line2"
[ "$rc" = 0 ] && nc -z 127.0.0.1 22 || fail "没能加入，实际 $rc"

step "主力电脑接入"
"$hive" add a || fail "接入"
"$hive" list | tee "$out/list" && contains "$out/list" '在线'
pgrep -u bee -lf 'caffeinate -i -t 7200' || fail "没让工蜂保持清醒"
contains "$out/join2.log" '插着电时，这台 Mac 不会自己睡着'
pmset -g custom | sed -n '/^AC Power/,/^[A-Z]/p' | grep -E '^ sleep +0$' || { pmset -g custom; fail "插着电还会自己睡着"; }

step "登录：这台临时 Mac 一机两用，登录要用的端口撞在一起，正好走一遍‘到那台电脑上登录’"
"$hive" login a >"$out/hint" 2>&1 &
login=$!
click 取消
! wait "$login" && contains "$out/hint" '先不登录了' || { cat "$out/hint"; fail "点了取消，还是去登录了"; }
"$hive" login a >"$out/hint" 2>&1 &
login=$!
click 打开登录网页
! wait "$login" || fail "端口撞在一起却说登录好了"
cat "$out/hint"; contains "$out/hint" '输入 codex login 按回车'
# 和本人在终端里输入一样，直接写 codex。网页上的登录用假钥匙代替
on_bee "zsh -lic 'printf %s-fake $short | codex login --with-api-key'" >/dev/null 2>&1 || fail "工蜂的 Codex 不能用"
"$hive" login a | tee "$out/hint" && contains "$out/hint" 'Codex 已登录' || fail "登录"

# shellcheck source=tests/real/orca.sh
source "$here/orca.sh"

step "只在主力电脑移除，再接回来"
"$hive" remove a --force || fail "只在主力电脑移除"
"$hive" connect a >"$out/again" 2>&1 &
again=$!
# Orca 记得删过 hive-a，不会再列出来，这次用第二个名字。旧版手工加的那一行删了不影响
if [ "$row" = 'hive-a' ]; then row='hive-a-2'; else row='hive-a'; fi
for ((i=0; i<90; i++)); do ! grep -q "‘${row}’那一行" "$out/again" && kill -0 "$again" 2>/dev/null || break; sleep 2; done
click_row a "$row"
attached "$again" "$out/again" a "$row"
contains "$out/again" '不用再粘贴'

step "移除工蜂，Orca 里的那一行、那边 HiveLAN 的文件和主力电脑的钥匙都删掉"
"$hive" remove a || fail "移除"
! grep -Fq "\"$H\"" <<<"$(orca host list --json)" || fail "Orca 里还留着那一行"
if sudo ls -d "$bee_home/.hive" "$bee_home/.local/bin/codex" "$bee_home/.zprofile" 2>/dev/null; then fail "还留着 HiveLAN 的东西"; fi
if sudo grep -q hive-queen "$bee_home/.ssh/authorized_keys"; then fail "登录名单里还有主力电脑"; fi
printf '\n全部通过，共 %s 秒\n' "$SECONDS"
