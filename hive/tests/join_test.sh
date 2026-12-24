#!/bin/bash
# 只在临时假根目录运行。假 sudo 从不执行安装包里的代码。
set -u -o pipefail
source "$(dirname "$0")/helper.sh" || exit 1
export HIVE_LANG=zh
export LC_ALL=C HIVE_JOIN_DRYRUN=1
here=$(cd "$(dirname "$0")/.." && pwd) || exit 1
script=$here/join.sh
tmp=$(mktemp -d) || exit 1
test_log=$tmp/out
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/unused" HIVE_JOIN_ROOT="$tmp/root"
r=$HIVE_JOIN_ROOT
log=$r/calls
file=$r/home/.ssh/authorized_keys
mkdir -p "$r/mock" "$r/fixture" "$HOME" || exit 1
ssh-keygen -q -t ed25519 -N '' -C hive-queen -f "$tmp/fake" || exit 1
key=$(cat "$tmp/fake.pub")
secret=tskey
secret=$secret-auth-XXXX

# 同一个替身按调用名分发。只允许白名单内的命令。
cat >"$r/mock/command" <<'MOCK'
#!/bin/bash
set -u
r=$HIVE_JOIN_ROOT
cmd=${0##*/}
if [[ $cmd == sudo ]]; then
    if [[ $1 == -v ]]; then
        local_prompt='请输入这台 Mac 的开机密码：'
        if [ "$HIVE_LANG" = en ]; then local_prompt='Enter the login password for this Mac:'; fi
        [[ $2 == -p && $3 == "$local_prompt"$'\n' ]] || exit 2
        echo 'sudo -v' >>"$r/calls"
        printf '%s' "$3" >&2
        case ${PASSWORD_RESULT:-} in
            wrong) echo 'Sorry, try again.' >&2; echo 'sudo: 3 incorrect password attempts' >&2; exit 1 ;;
            denied) echo 'not in the sudoers file' >&2; exit 1 ;;
        esac
        exit 0
    fi
    if [[ $* == '-n -v' ]]; then echo 'sudo -n -v' >>"$r/calls"; exit 0; fi
    [[ $1 == -n ]] || exit 2
    shift
    [[ $1 != "$r/usr/local/bin/tailscaled" ]] || exit 2
    cmd=${1##*/}
    shift
fi
echo "$cmd $*" >>"$r/calls"
case $cmd in
    uname) if [[ $1 == -s ]]; then echo "${OS:-Darwin}"; else echo "${ARCH:-arm64}"; fi ;;
    sw_vers) [[ $* == -productVersion ]] && echo "${MACOS-13.5}" ;;
    id) echo "${LOGIN_NAME:-hive-a}" ;;
    true) if [[ -f $r/sudo_expired ]]; then rm -f "$r/sudo_expired"; exit 1; fi ;;
    sleep) : ;;
    xcode-select|git|softwareupdate) exit 2 ;;
    curl)
        while [[ $1 != -o ]]; do shift; done
        [[ $2 == "$r/tmp/"* ]] || exit 2
        case "$3" in
            https://gh-proxy.com/*) mode=${MIRROR:-ok} ;;
            https://github.com/*) mode=${ORIGIN:-ok} ;;
            *) exit 2 ;;
        esac
        case "$mode" in
            full) exit 23 ;;
            half) [[ ! -e $r/half ]] || exit 22; : >"$r/half"; head -c 8 "$r/fixture/${3##*/}" >"$2"; exit 18 ;;
            complete) cp "$r/fixture/${3##*/}" "$2"; exit 18 ;;
            no_range|invalid_range|mixed)
                if [[ ! -s $2 ]]; then cp "$r/fixture/${3##*/}" "$2"
                elif [[ $mode == no_range ]]; then exit 33
                elif [[ $mode == invalid_range ]]; then echo 416; exit 22
                else echo wrong >>"$2"; fi ;;
            bad) echo broken >"$2" ;;
            slow) sleep 3; cp "$r/fixture/${3##*/}" "$2" ;;
            error) echo 'curl: error' >&2; exit 22 ;;
            ok) cp "$r/fixture/${3##*/}" "$2" ;;
        esac ;;
    mkdir) [[ $2 == "$r/usr/local/bin" ]] && mkdir -p "$2" ;;
    install) [[ $4 == "$r/usr/local/bin/tailscale" ]] && touch "$4" && chmod 755 "$4" ;;
    tailscaled)
        [[ $1 == install-system-daemon ]] || exit 2
        if [[ -e $r/service_error ]]; then
            echo 'launchctl: failed' >&2
            echo 'install failed'
            exit 1
        fi
        mkdir -p "$r/Library/LaunchDaemons"
        touch "$r/loaded" "$r/running"
        touch "$r/Library/LaunchDaemons/com.tailscale.tailscaled.plist" "$r/usr/local/bin/tailscaled"
        chmod 755 "$r/usr/local/bin/tailscaled" ;;
    tailscale)
        if [[ $* == 'status --json --peers=false' ]]; then
            [[ -f $r/running ]] || exit 1
            [[ ! -f $r/delay ]] || { rm "$r/delay"; exit 1; }
            # 上一次的报错让 up 提前退出了，后台过一会儿才加入
            [[ ! -s $r/stale || ! -f $r/deaf ]] || { rm "$r/deaf"; exit 1; }
            [[ ! -s $r/stale ]] || { mv "$r/stale" "$r/stale-2"; echo '{"BackendState":"NeedsLogin"}'; exit 0; }
            [[ ! -f $r/stale-2 ]] || { mv "$r/stale-2" "$r/joined"; touch "$r/starting"; echo '{"BackendState":"NeedsLogin"}'; exit 0; }
            [[ -f $r/joined ]] || { echo '{"BackendState":"NeedsLogin"}'; exit 0; }
            host=$(cat "$r/joined")
            state=Running
            if [[ -f $r/starting ]]; then state=Starting; rm "$r/starting"; fi
            [[ ! -f $r/stuck ]] || state=Starting
            printf '{"BackendState":"%s","Self":{"HostName":"%s","DNSName":"%s-1.example.invalid."}}\n' \
                "${STATE:-$state}" "$host" "$host"
        elif [[ $* == 'debug prefs' ]]; then printf '{"Hostname":"%s","AdvertiseTags":null}\n' "$(cat "$r/joined")"
        elif [[ $1 == up && $2 == --auth-key=file:/dev/stdin ]]; then
            IFS= read -r value || exit 2
            prefix=tskey
            [[ $value == "$prefix-auth-XXXX" ]] || exit 2
            [[ ! -f $r/expired ]] || { echo "$value" >&2; exit 1; }
            [[ ! -f $r/timeout ]] || { echo 'timeout waiting' >&2; exit 1; }
            [[ ! -f $r/stale ]] || { echo "${3#--hostname=}" >"$r/stale"; echo 'backend error: invalid key' >&2; exit 1; }
            if [[ -f $r/slow_network ]]; then sleep 3; fi
            echo "${3#--hostname=}" >"$r/joined"
            touch "$r/starting"
            [[ ! -f $r/stuck ]] || { echo 'timeout waiting' >&2; exit 1; }
        else exit 2; fi ;;
    systemsetup)
        if [[ $1 == -getremotelogin ]]; then
            if [[ -f $r/remote ]]; then echo 'Remote Login: On'; else echo 'Remote Login: Off'; fi
        elif [[ ! -f $r/manual && ! -f $r/bootstrap ]]; then touch "$r/remote"
        else exit 1; fi ;;
    launchctl)
        case "$*" in
            'print system/com.tailscale.tailscaled') test -f "$r/loaded"; exit $? ;;
            'enable system/com.tailscale.tailscaled') exit 0 ;;
            "bootstrap system $r/Library/LaunchDaemons/com.tailscale.tailscaled.plist")
                touch "$r/loaded"; exit $? ;;
            'kickstart system/com.tailscale.tailscaled')
                [[ -f $r/loaded && ! -f $r/broken ]] || exit 1
                touch "$r/running" "$r/delay"; exit $? ;;
            'kickstart -k system/com.tailscale.tailscaled') rm -f "$r/stuck"; exit 0 ;;
        esac
        case $1 in
            print) [[ $2 == system/com.openssh.sshd && -f $r/remote ]] ;;
            enable) [[ $2 == system/com.openssh.sshd ]] ;;
            bootstrap) [[ $3 == /System/Library/LaunchDaemons/ssh.plist && -f $r/bootstrap ]] && touch "$r/remote" ;;
            *) exit 2 ;;
        esac ;;
    open) [[ ! -f $r/blocked ]] && touch "$r/remote" ;;
    pmset) [[ $* == '-c sleep 0' && ! -f $r/blocked ]] ;;
    *) exit 2 ;;
esac
MOCK
chmod +x "$r/mock/command" || exit 1
for cmd in uname sw_vers id sleep xcode-select softwareupdate git sudo curl open; do
    ln -s command "$r/mock/$cmd" || exit 1
done
touch "$r/fixture/tailscale" "$r/fixture/tailscaled"
version=$(cat "${script%/*}/TS_VERSION") || exit 1
archive=tailscaled-$version-darwin-arm64.tar.gz
intel=tailscaled-$version-darwin-amd64.tar.gz
# 两种假包内容不同，仅在临时副本里换摘要。
(
    cd "$r/fixture" || exit 1
    tar -czf "$archive" tailscale tailscaled && echo intel >tailscale &&
        tar -czf "$intel" tailscale tailscaled
) || exit 1
arm_sha=$(shasum -a 256 "$r/fixture/$archive") || exit 1
intel_sha=$(shasum -a 256 "$r/fixture/$intel") || exit 1
sed -E -e "s/(arm64\\) expected=)[0-9a-f]{64}/\\1${arm_sha%% *}/" \
       -e "s/(amd64\\) expected=)[0-9a-f]{64}/\\1${intel_sha%% *}/" "$script" >"$tmp/join.sh" || exit 1
script=$tmp/join.sh

reset_root() {
    rm -rf "${r:?}"/{home,usr,opt,Library,Applications,tmp,half}
    rm -f "$r"/{remote,joined,manual,blocked,bootstrap,delay,expired,loaded,running,broken,starting,stale,stale-2}
    mkdir -p "$r/home" "$r/tmp" || exit 1
    echo >"$r/confirm"
}
invoke() {
    local rc
    : >"$log"
    /bin/bash -s -- "$@" <"$script" >"$tmp/out" 2>&1
    rc=$?
    if grep -Eq '^(xcode-select|git|softwareupdate) |SHA256SUMS' "$log"; then fail '调用开发工具或下载校验清单'; fi
    if grep -Eq 'curl:|hive add|公钥|后台程序|完全磁盘访问' "$tmp/out"; then fail '用户看到了内部细节'; fi
    if grep -Fq "$secret" "$tmp/out" "$log"; then echo '失败：钥匙泄露' >&2; exit 1; fi
    if grep -Fq "$secret" "$r/home"/.hive-join.* 2>/dev/null; then fail '排查记录含钥匙'; fi
    [[ -z $(ls -A "$r/tmp") ]] || fail "临时文件未清理"
    return "$rc"
}
base=https://github.com/hive-a/example/releases/download
url=$base/tailscale-$version/$archive
args=(--name a --queen-key "$key" --authkey "$secret" --ts-version "$version" --release-base "$base")
reject() {
    local reason=$1
    shift
    invoke "$@" && fail "应拒绝：$reason"
    grep -Fq "$reason" "$tmp/out" || fail "缺少提示：$reason"
    if grep -q 'HIVE-JOIN-OK' "$tmp/out"; then fail '误报成功'; fi
}
invalid() {
    local altered=("${args[@]}")
    altered[$1]=$2
    reject "$3" "${altered[@]}"
    if grep -q '^sudo' "$log"; then fail '无效输入不应请求管理员权限'; fi
}
reset_root
invalid 1 -a 工蜂名
invalid 1 abcdefghijklmnopq 工蜂名
invalid 1 A 工蜂名
invalid 3 "$key"$'\n'"$key" 邀请不完整
invalid 3 "${key%queen}swarm" 邀请不完整
invalid 3 "ssh-ed25519 $(printf '%068d' 0) hive-queen" 邀请不完整
invalid 5 xxx 邀请不完整
invalid 7 ../1.0 已不适用
invalid 7 1.80.0 已不适用
invalid 9 http://example.invalid 邀请不完整
reject 邀请不完整 "${args[@]}" --name b
reject 邀请不完整 "${args[@]}" --unknown
OS=Linux reject Mac "${args[@]}"
ARCH=other reject 芯片 "${args[@]}"
for old in 10.15.7 12.7.6 13 13.4.1; do
    MACOS=$old reject "系统是 ${old}，太旧了" "${args[@]}"
    if grep -Eq '^(sudo|curl)' "$log"; then fail '系统太旧时不应要密码或下载'; fi
done
MACOS='' reject '读不到这台 Mac 的系统版本' "${args[@]}"
LOGIN_NAME=abcdefghijklmnopqrstu reject 账号名太长 "${args[@]}"
LOGIN_NAME=一二三四五六七 reject 账号名太长 "${args[@]}"
for bad_login in 示例 -abc 'a b' 'a@b'; do
    LOGIN_NAME=$bad_login reject '请换用这台电脑上的其他账号' "${args[@]}"
    if grep -q '^sudo' "$log" || grep -q '密码' "$tmp/out"; then fail '先检查账号再要密码'; fi
done
PASSWORD_RESULT=wrong reject '检查开机密码' "${args[@]}"
grep -q '请输入这台 Mac 的开机密码' "$tmp/out" && grep -q '再输一次就行' "$tmp/out" || fail '漏掉密码交互'
if grep -E 'Sorry|incorrect password|Password' "$tmp/out"; then fail '密码错误未翻译'; fi
PASSWORD_RESULT=denied reject '没有取得管理员权限' "${args[@]}"
if grep -q sudoers "$tmp/out"; then fail '管理员错误未翻译'; fi
LOGIN_NAME=Ab_1.x-y invoke "${args[@]}" || fail '兼容的账号被拒绝'
for new in 13.10 14 27.3; do
    reset_root
    MACOS=$new invoke "${args[@]}" || fail "macOS $new 被拒绝"
done
reset_root
mkdir -p "$r/home/.hive"
touch "$r/home/.hive/config"
reject 这是主力电脑 "${args[@]}"
reset_root
mkdir -p "$r/Applications/Tailscale.app"
reject '已装了 Tailscale' "${args[@]}"
if grep -q '^sudo' "$log"; then fail '有 App 时应提前退出'; fi
for other in usr/local/bin/tailscale usr/local/bin/tailscaled opt/homebrew/bin/tailscale; do
    reset_root
    mkdir -p "$r/${other%/*}"
    ln -s "$r/fixture/tailscale" "$r/$other" || fail '准备其他连接程序'
    reject '为免覆盖' "${args[@]}"
    if grep -Eq '^(sudo|curl)' "$log"; then fail '已有其他连接程序时还要密码或下载'; fi
done
echo '通过：参数、公钥、系统版本、架构、登录名长度、主力电脑、官方 App 和 Homebrew 保护'

reset_root
MIRROR=bad invoke "${args[@]}" || fail '镜像内容有误后未换源'
[[ $(awk '/^curl / {print $NF}' "$log") == "https://gh-proxy.com/$url"$'\n'"$url" ]] || fail '下载顺序'
reset_root
MIRROR=error invoke "${args[@]}" || fail '镜像不可用后未换源'
[[ $(grep -c '^curl ' "$log") == 2 ]] || fail '没有重试原站'
grep -Eq '^curl .* -C - .*--speed-time 30 --speed-limit 8192 ' "$log" || fail '极慢时没有换源，或没有接着下载'
reset_root
MIRROR=full reject '磁盘空间' "${args[@]}"
[[ $(grep -c '^curl ' "$log") == 1 ]] || fail '写不下时仍在换源'
for mode in no_range invalid_range mixed; do
    reset_root
    MIRROR=half ORIGIN=$mode invoke "${args[@]}" || fail "断点不能用时没有从头下载：$mode"
done
reset_root
MIRROR=complete ORIGIN=error invoke "${args[@]}" || fail '完整包因连接报错被丢弃'
[[ $(grep -c '^curl ' "$log") == 1 ]] || fail '已校验通过又去下载'
for mode in bad error; do
    reset_root
    MIRROR=$mode ORIGIN=$mode reject '连接程序没能完整下载' "${args[@]}"
    [[ $(grep -c '^curl ' "$log") == 4 ]] || fail '两个来源没有各试两次'
    if grep -Eq '^(install|tailscaled|systemsetup) ' "$log" || [[ -e $file ]]; then fail '下载失败后继续安装'; fi
    absent "$tmp/out" '正在加入网络'
done
echo '通过：坏包或断网自动换源，两源都失败时不安装，不调用开发工具'

reset_root
# 只在临时副本缩短报时周期。慢下载也要在终端显示进度，且不能阻塞后续阶段。
original=$script
sed 's/repeat_every 15 /repeat_every 1 /g; s/repeat_every 45 /repeat_every 1 /' "$original" >"$tmp/slow.sh" || exit 1
script=$tmp/slow.sh
touch "$r/slow_network"
MIRROR=error ORIGIN=slow invoke "${args[@]}" || fail '长下载'
script=$original
awk '/^还在下载连接程序，已等 [0-9]+ 秒。$/ {
    if (joined || $2 <= last) exit 1
    last=$2; count++
}
/^正在加入网络/ {joined=1}
END {if (count < 2 || !joined) exit 1}' "$tmp/out" || fail '换源后未持续报时或入网后仍在报时'
echo '通过：长下载定时报时'
rm "$r/slow_network"
contains "$log" 'sudo -n -v'
awk '/^正在加入网络/ { joining=1 }
/^还在加入网络，已等 [0-9]+ 秒。$/ {
    if (!joining || remote || $2 <= last) exit 1
    last=$2; count++
}
/^正在打开远程登录/ { remote=1 }
END { if (count < 2 || !remote) exit 1 }' "$tmp/out" || fail '入网没有持续报时，或下一阶段仍在报时'
echo '通过：慢速入网定时报时，打开远程登录时停止报时'

reset_root
touch "$r/service_error"
reject 没能安装连接程序 "${args[@]}"
if grep -q 'failed' "$tmp/out"; then fail '安装错误泄露到终端'; fi
grep -q 'launchctl: failed' "$r/home"/.hive-join.* && grep -q 'install failed' "$r/home"/.hive-join.* || fail '未保留安装诊断'
rm "$r/service_error"
reset_root
touch "$r/expired" "$r/delay"
reject 加入失败 "${args[@]}"
[[ $(grep -c '^tailscale status' "$log") -le 15 && ! -e $file && ! -e $r/remote ]] || fail '等待后台或入网失败中止'
if grep -q 'kickstart -k' "$log"; then fail '钥匙无效应几秒内就停，不用重开后台'; fi
reset_root
touch "$r/timeout"
reject '打开它的「TUN」模式（也叫虚拟网卡），再把刚才的邀请粘贴一次' "${args[@]}"
rm "$r/timeout"
# 刚贴过作废的邀请，马上再贴新的。上一次的报错让加入命令提前退出，后台其实还在接着加入。
reset_root
touch "$r/stale" "$r/deaf"
invoke "${args[@]}" || { cat "$tmp/out"; fail '后台还在加入就说没加入'; }
[[ ! -e $r/deaf ]] || fail '没有走到后台不回话的那一步'
[[ $(grep -c '^tailscale up' "$log") == 1 ]] || fail '后台还在加入，不该再用一次钥匙'
if grep -q 'kickstart -k' "$log"; then fail '后台还在加入，不该重开它'; fi
echo '通过：等待后台、无效钥匙中止、不回显错误中的钥匙、不被上一次的报错骗到'

reset_root
mkdir "$r/home/.ssh" || exit 1
ln -s "$r/home/old" "$file" || exit 1
reject '原有的登录设置有异常。为免改错' "${args[@]}"
[[ -L $file && ! -e $r/home/old ]] || fail '改动了原有的登录设置'
contains "$here/SKILL.md" '为免改错'

reset_root
mkdir "$r/home/.ssh"
printf '原有内容' >"$file"
invoke "${args[@]}" || fail '完整演练'
cat "$tmp/out"
[[ $(tail -1 "$tmp/out") == 'HIVE-JOIN-OK name=a' ]] || fail '成功标志'
[[ $(cat "$r/joined") == hive-a--686976652d61 ]] || fail '设备名'
[[ $(grep -cx 'tailscale status --json --peers=false' "$log") == 3 ]] || fail '应等到 Running'
grep -Eq '^tailscale up .* --timeout=90s$' "$log" || fail '首次入网等待时间不对'
[[ $(awk '/^curl / {print $NF}' "$log") == "https://gh-proxy.com/$url" ]] || fail '首源成功时多余下载'
awake='插着电（笔记本别合盖子），这台 Mac 就不会睡着，屏幕照样会关。'
finish='准备好了。回主力电脑看进度就行，这个窗口可以关了。'
printf '%s\n' '正在下载连接程序，可能要几分钟……' '正在加入网络……' '正在打开远程登录……' "$awake" "$finish" >"$tmp/stages"
grep -E '^(正在|插着电|准备好了)' "$tmp/out" | cmp "$tmp/stages" - || fail '进度顺序或收尾'
absent "$tmp/out" '系统设置'
contains "$tmp/out" '输入时屏幕不会显示字符'
[[ $(grep -cx 'sudo -v' "$log") == 1 && -f $r/remote ]] || fail '密码或远程登录'
grep -q '^tailscaled install-system-daemon' "$log" || fail '安装服务'
grep -q '^systemsetup -setremotelogin on' "$log" || fail '打开远程登录'
[[ $(stat -f %Lp "$file") == 600 && $(stat -f %Lp "$r/home/.ssh") == 700 ]] || fail 'SSH 权限'
printf '原有内容' | cmp - "$file".hive-bak-* || fail '备份'
printf '原有内容\n%s\n' "$key" | cmp - "$file" || fail '保留内容和换行'
invoke "${args[@]}" || fail '重复运行'
absent "$tmp/out" '正在下载连接程序'
if grep -Eq '^(curl|tailscaled|tailscale up|systemsetup -set|launchctl enable)' "$log"; then fail '重复执行'; fi
[[ $(grep -Fxc "$key" "$file") == 1 ]] || fail '添加重复公钥'
printf '原有内容' | cmp - "$file".hive-bak-* || fail '重复备份'
/usr/bin/script -q /dev/null /bin/bash "$script" "${args[@]}" </dev/null >"$tmp/tty" 2>&1 || fail '终端演练'
grep -Fq "$finish" "$tmp/tty" || fail '终端中文收尾'
if grep -Fq 'HIVE-JOIN-OK' "$tmp/tty"; then fail '终端泄露机器标记'; fi
reset_root
touch "$r/sudo_expired"
invoke "${args[@]}" || fail '权限过期后重新输入密码'
grep -q '请再输入一次' "$tmp/out" || fail '未提示重新输入密码'
[[ $(grep -cx 'sudo -v' "$log") == 2 ]] || fail '应再要一次密码'
echo '通过：完整安装、设备名、权限、备份、去重、跳过已完成步骤、钥匙未写入日志'

if grep -q 'kickstart -k' "$log"; then fail '顺利时不该重开后台'; fi
# 真的程序在 Tailscale 里删掉设备再加入时，登记上了却停在 Starting，直到超时。
rm "$r/joined"
touch "$r/stuck"
invoke "${args[@]}" || fail '停在连接中时没能救回来'
[[ $(grep -c 'kickstart -k' "$log") == 1 && $(grep -c '^tailscale up' "$log") == 1 ]] || fail '应当只重开一次后台'
awk '/^tailscale up / {joining=1} joining && /^tailscale status / {n++}
    /kickstart -k/ {exit n != 1}' "$log" || fail '入网命令已超时，应立即重开卡住的后台'
# 上次停住后窗口关了，再粘贴一次也要能接上。
touch "$r/stuck"
invoke "${args[@]}" || fail '停住后再粘贴没能接上'
if grep -q '^tailscale up' "$log"; then fail '已经登记过，不该再用一次钥匙'; fi
echo '通过：停在连接中就重开一次后台，再粘贴也能接上'

STATE=Starting reject '再粘贴一次邀请' "${args[@]}"
if grep -Eq '^tailscale up' "$log"; then fail '还在连接时不应重新入网'; fi
STATE=Stopped reject 还没连上网络 "${args[@]}"
grep -Eq '^tailscale up --hostname=hive-[^ ]+ --timeout=20s$' "$log" || fail '断开过的没有重新连上'
if grep -Eq '^(tailscale up --auth|tailscaled)' "$log"; then fail '后台响应时不应重装或重复入网'; fi
echo '通过：只接受 Running，按 Self.HostName 识别本机，忽略 DNS 名编号'

rm "$r/running"
invoke "${args[@]}" || fail '启动已加载的后台'
grep -Fxq 'launchctl kickstart system/com.tailscale.tailscaled' "$log" || fail '没有启动已加载服务'
if grep -Eq '^(curl|tailscaled|launchctl bootstrap|tailscale up)' "$log"; then fail '已加载时多余的安装或入网'; fi
rm "$r/running" "$r/loaded"
invoke "${args[@]}" || fail '恢复未加载的后台'
contains "$log" 'launchctl enable system/com.tailscale.tailscaled'
grep -Fxq "launchctl bootstrap system $r/Library/LaunchDaemons/com.tailscale.tailscaled.plist" "$log" || fail '没有重新加载'
if grep -Eq '^(curl|tailscaled|tailscale up)' "$log"; then fail '服务已恢复却重新安装或入网'; fi
rm "$r/running"
touch "$r/broken"
invoke "${args[@]}" || fail '重装后台'
grep -Fxq 'tailscaled install-system-daemon' "$log" || fail '服务无法启动时没有重装'
echo '通过：已加载服务重启、未加载服务恢复、等待启动与失败后重装'

echo hive-b--686976652d61 >"$r/joined"
reject '另一个名字（hive-b）' "${args[@]}"
STATE=Stopped reject '另一个名字（hive-b）' "${args[@]}"
if grep -q '^tailscale up' "$log"; then fail '贴错电脑时把它改了名'; fi
reset_root
ARCH=x86_64 LOGIN_NAME=abcdefghijklmnopqrst invoke --name abcdefghijklmnop "${args[@]:2}" || fail 'Intel 演练'
[[ $(cat "$r/joined") == hive-abcdefghijklmnop--6162636465666768696a6b6c6d6e6f7071727374 ]] || fail '最长设备名'
grep -q 'darwin-amd64.tar.gz' "$log" || fail 'Intel 下载地址'
echo '通过：Intel 安装包与 63 字符设备名'
reset_root
touch "$r/manual"
invoke "${args[@]}" || fail '手动回退'
grep -q '^open ' "$log" || fail '缺少手动回退'
for hint in '系统设置 → 通用 → 共享' '打开“远程登录”' '允许当前账号登录' '刚才粘贴邀请的“终端”窗口，按回车'; do
    grep -Fq "$hint" "$tmp/out" || fail "缺少提示 $hint"
done
contains "$here/SKILL.md" '“确认允许当前账号登录”，设置好还要回那台 Mac 的终端按回车'
rm "$r/remote" "$file"
touch "$r/blocked"
: >"$r/confirm"
reject '没收到确认' "${args[@]}"
echo >"$r/confirm"
reject '再粘贴一次邀请' "${args[@]}"
[[ ! -e $file ]] || fail '未通过复查就写入公钥'
touch "$r/bootstrap"
invoke "${args[@]}" || fail 'launchctl 回退'
grep -q '^launchctl bootstrap' "$log" || fail '未尝试 bootstrap'
contains "$tmp/out" "$finish"; absent "$tmp/out" "$awake"
echo '通过：已有其他设备名、launchctl、手动打开共享与复查，防睡眠没设成也能加入'

# PowerShell 把中文弯引号也当引号。单弯引号一律不用，双弯引号只能放在单引号里面。
export LC_ALL=en_US.UTF-8
PATH=/usr/bin:/bin
for file in join.ps1 install.ps1; do
    [ "$(head -c 3 "$here/$file")" = $'\xef\xbb\xbf' ] || fail "$file 开头要有 UTF-8 标记，不然中文 Windows 会读成乱码"
    # shellcheck disable=SC1112
    if grep -n '[‘’]' "$here/$file"; then fail "$file 里有单弯引号"; fi
    if sed -E "s/#.*//; s/'[^']*'//g" "$here/$file" | grep -n '[“”]'; then fail "$file 的双弯引号没放在单引号里"; fi
done
# 工蜂上用安装程序，主力电脑上用免安装的包，版本要一起更新
[ "$(grep -h '\$tag = ' "$here/join.ps1" "$here/install.ps1" | tr -d ' ' | sort -u | wc -l)" -eq 1 ] || fail '两处 Git 的版本不同'
for file in join.ps1 install.ps1; do
    grep -Eq 'curl\.exe.* -C - .*--speed-time 30 --speed-limit 8192 ' "$here/$file" || fail "$file 太慢时没有换源，或没有接着下载"
    if grep -Eq 'curl\.exe.*2>\$null' "$here/$file"; then fail "$file 下载出错时会被旧版 PowerShell 当成异常"; fi
done
echo "通过：Windows 脚本的编码、引号和 Git 版本"

reset_root
HIVE_LANG=en invoke "${args[@]}" || fail '英文完整演练'
contains "$tmp/out" 'Enter the login password for this Mac:'
contains "$tmp/out" 'Ready. Check the progress on your main computer.'
contains "$tmp/out" 'HIVE-JOIN-OK name=a'
no_han "$tmp/out"
reset_root
touch "$r/expired"
HIVE_LANG=en reject "Couldn't join." "${args[@]}"
no_han "$tmp/out"
echo '通过：英文加入成功、失败和原有完成标记'
