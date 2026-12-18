#!/bin/bash
# 只在临时假根目录运行。假 sudo 从不执行安装包里的代码。
set -u -o pipefail
export LC_ALL=C HIVE_JOIN_DRYRUN=1
script=$(cd "$(dirname "$0")/.." && pwd)/join.sh
fail() { echo "失败：$*" >&2; cat "$tmp/out" >&2; exit 1; }
tmp=$(mktemp -d) || exit 1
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
    if [[ $1 == -v || ${2:-} == -v ]]; then echo "sudo $*" >>"$r/calls"; exit 0; fi
    [[ $1 == -n ]] || exit 2
    shift
    [[ $1 != "$r/usr/local/bin/tailscaled" ]] || exit 2
    cmd=${1##*/}
    shift
fi
echo "$cmd $*" >>"$r/calls"
case $cmd in
    uname) if [[ $1 == -s ]]; then echo "${OS:-Darwin}"; else echo "${ARCH:-arm64}"; fi ;;
    id) echo "${LOGIN_NAME:-hive-a}" ;;
    true) if [[ -f $r/sudo_expired ]]; then rm -f "$r/sudo_expired"; exit 1; fi ;;
    sleep) : ;;
    xcode-select)
        if [[ $1 == -p ]]; then [[ -f $r/tools ]]; else touch "$r/tools"; fi ;;
    git) [[ -f $r/tools ]] ;;
    softwareupdate)
        if [[ $1 == -l ]]; then
            [[ -f $r/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress ]] || exit 2
            echo '  * Label: Command Line Tools for Xcode-16.0'
            echo '  * Label: unrelated'
        elif [[ $2 == 'Command Line Tools for Xcode-16.0' && ! -f $r/manual ]]; then
            touch "$r/tools"
        else exit 1; fi ;;
    curl)
        while [[ $1 != -o ]]; do shift; done
        [[ $2 == "$r/tmp/"* ]] || exit 2
        cp "$r/fixture/${3##*/}" "$2" ;;
    mkdir) [[ $2 == "$r/usr/local/bin" ]] && mkdir -p "$2" ;;
    install) [[ $4 == "$r/usr/local/bin/tailscale" ]] && touch "$4" && chmod 755 "$4" ;;
    tailscaled)
        [[ $1 == install-system-daemon ]] || exit 2
        mkdir -p "$r/Library/LaunchDaemons"
        touch "$r/loaded" "$r/running"
        touch "$r/Library/LaunchDaemons/com.tailscale.tailscaled.plist" "$r/usr/local/bin/tailscaled"
        chmod 755 "$r/usr/local/bin/tailscaled" ;;
    tailscale)
        if [[ $* == 'status --json --peers=false' ]]; then
            [[ -f $r/running ]] || exit 1
            [[ ! -f $r/delay ]] || { rm "$r/delay"; exit 1; }
            [[ -f $r/joined ]] || { echo '{"BackendState":"NeedsLogin"}'; exit 0; }
            host=$(cat "$r/joined")
            state=Running
            if [[ -f $r/starting ]]; then state=Starting; rm "$r/starting"; fi
            printf '{"BackendState":"%s","Self":{"HostName":"%s","DNSName":"%s-1.example.invalid."}}\n' \
                "${STATE:-$state}" "$host" "$host"
        elif [[ $1 == up && $2 == --auth-key=file:/dev/stdin ]]; then
            IFS= read -r value || exit 2
            prefix=tskey
            [[ $value == "$prefix-auth-XXXX" ]] || exit 2
            [[ ! -f $r/expired ]] || { echo "$value" >&2; exit 1; }
            echo "${3#--hostname=}" >"$r/joined"
            touch "$r/starting"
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
        esac
        case $1 in
            print) [[ $2 == system/com.openssh.sshd && -f $r/remote ]] ;;
            enable) [[ $2 == system/com.openssh.sshd ]] ;;
            bootstrap) [[ $3 == /System/Library/LaunchDaemons/ssh.plist && -f $r/bootstrap ]] && touch "$r/remote" ;;
            *) exit 2 ;;
        esac ;;
    open) [[ ! -f $r/blocked ]] && touch "$r/remote" ;;
    *) exit 2 ;;
esac
MOCK
chmod +x "$r/mock/command" || exit 1
for cmd in uname id sleep xcode-select softwareupdate git sudo curl open; do
    ln -s command "$r/mock/$cmd" || exit 1
done
touch "$r/fixture/tailscale" "$r/fixture/tailscaled"
archive=tailscaled-1.80.0-darwin-arm64.tar.gz
(
    cd "$r/fixture" || exit 1
    intel=tailscaled-1.80.0-darwin-amd64.tar.gz
    tar -czf "$archive" tailscale tailscaled && cp "$archive" "$intel" &&
        shasum -a 256 "$archive" "$intel" >SHA256SUMS
) || exit 1

reset_root() {
    rm -rf "${r:?}"/{home,usr,Library,Applications,tmp}
    rm -f "$r"/{remote,joined,manual,blocked,bootstrap,tools,delay,expired,loaded,running,broken,starting}
    mkdir -p "$r/home" "$r/tmp" || exit 1
    echo >"$r/confirm"
}
invoke() {
    local rc
    : >"$log"
    bash -s -- "$@" <"$script" >"$tmp/out" 2>&1
    rc=$?
    if grep -Fq "$secret" "$tmp/out" "$log"; then echo '失败：钥匙泄露' >&2; exit 1; fi
    [[ -z $(ls -A "$r/tmp") ]] || fail "临时文件未清理"
    return "$rc"
}
args=(--name a --queen-key "$key" --authkey "$secret" --ts-version 1.80.0 --release-base https://example.invalid/download)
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
invalid 3 "$key"$'\n'"$key" 公钥
invalid 3 "${key%queen}swarm" 公钥
invalid 3 "ssh-ed25519 $(printf '%068d' 0) hive-queen" 公钥
invalid 5 xxx 钥匙
invalid 7 ../1.0 版本
invalid 9 http://example.invalid 下载地址
reject 重复 "${args[@]}" --name b
reject 缺失 "${args[@]}" --unknown
OS=Linux reject Mac "${args[@]}"
ARCH=other reject 芯片 "${args[@]}"
LOGIN_NAME=abcdefghijklmnopqrstu reject '20 字节' "${args[@]}"
LOGIN_NAME=一二三四五六七 reject '20 字节' "${args[@]}"
mkdir -p "$r/home/.hive"
touch "$r/home/.hive/config"
reject 蜂王配置 "${args[@]}"
reset_root
mkdir -p "$r/Applications/Tailscale.app"
reject '官方 Tailscale App' "${args[@]}"
if grep -q '^sudo' "$log"; then fail '有 App 时应提前退出'; fi
echo '通过：参数、公钥、系统、架构、登录名长度、蜂王和官方 App 保护'

reset_root
cp "$r/fixture/SHA256SUMS" "$tmp/sums"
echo "0000  $archive" >"$r/fixture/SHA256SUMS"
reject 校验和 "${args[@]}"
if grep -Eq '^(install|tailscaled|systemsetup) ' "$log" || [[ -e $file ]]; then fail '校验失败后继续安装'; fi
mv "$tmp/sums" "$r/fixture/SHA256SUMS"
echo '通过：校验和错误时停止'

reset_root
touch "$r/expired" "$r/delay"
reject 入网失败 "${args[@]}"
[[ $(grep -c '^tailscale status' "$log") == 2 && ! -e $file && ! -e $r/remote ]] || fail '等待后台或入网失败中止'
echo '通过：等待后台、无效钥匙中止、不回显错误中的钥匙'

reset_root
mkdir "$r/home/.ssh"
printf '原有内容' >"$file"
invoke "${args[@]}" || fail '完整演练'
cat "$tmp/out"
[[ $(tail -1 "$tmp/out") == 'HIVE-JOIN-OK name=a' ]] || fail '成功标志'
[[ $(cat "$r/joined") == hive-a--686976652d61 ]] || fail '设备名'
[[ $(grep -cx 'tailscale status --json --peers=false' "$log") == 3 ]] || fail '应等到 Running'
grep -Fq 'hive add a' "$tmp/out" || fail '未提示由蜂王验证登录'
[[ $(grep -cx 'sudo -v' "$log") == 1 && -f $r/remote ]] || fail '密码或远程登录'
grep -q '^softwareupdate -i ' "$log" || fail '无界面安装'
grep -q '^tailscaled install-system-daemon' "$log" || fail '安装服务'
grep -q '^systemsetup -setremotelogin on' "$log" || fail '打开远程登录'
[[ $(stat -f %Lp "$file") == 600 && $(stat -f %Lp "$r/home/.ssh") == 700 ]] || fail 'SSH 权限'
printf '原有内容' | cmp - "$file".hive-bak-* || fail '备份'
printf '原有内容\n%s\n' "$key" | cmp - "$file" || fail '保留内容和换行'
invoke "${args[@]}" || fail '重复运行'
if grep -Eq '^(curl|softwareupdate|tailscaled|tailscale up|systemsetup -set|launchctl enable)' "$log"; then fail '重复执行'; fi
[[ $(grep -Fxc "$key" "$file") == 1 ]] || fail '添加重复公钥'
printf '原有内容' | cmp - "$file".hive-bak-* || fail '重复备份'
reset_root
touch "$r/sudo_expired"
invoke "${args[@]}" || fail '权限过期后重新输入密码'
grep -q '管理员权限已过期' "$tmp/out" || fail '未提示重新输入密码'
[[ $(grep -cx 'sudo -v' "$log") == 2 ]] || fail '应再要一次密码'
echo '通过：完整安装、设备名、权限、备份、去重、跳过已完成步骤、钥匙未写入日志'

STATE=Starting reject 没有准备好 "${args[@]}"
STATE=Stopped reject 没有准备好 "${args[@]}"
if grep -Eq '^(tailscale up|tailscaled|launchctl kickstart)' "$log"; then fail '后台响应时不应重装或重复入网'; fi
echo '通过：只接受 Running，按 Self.HostName 识别本机，忽略 DNS 名编号'

rm "$r/running"
invoke "${args[@]}" || fail '启动已加载的后台'
grep -Fxq 'launchctl kickstart system/com.tailscale.tailscaled' "$log" || fail '没有启动已加载服务'
if grep -Eq '^(curl|tailscaled|launchctl bootstrap|tailscale up)' "$log"; then fail '已加载时多余的安装或入网'; fi
rm "$r/running" "$r/loaded"
invoke "${args[@]}" || fail '恢复未加载的后台'
grep -Fxq "launchctl bootstrap system $r/Library/LaunchDaemons/com.tailscale.tailscaled.plist" "$log" || fail '没有重新加载'
if grep -Eq '^(curl|tailscaled|tailscale up)' "$log"; then fail '服务已恢复却重新安装或入网'; fi
rm "$r/running"
touch "$r/broken"
invoke "${args[@]}" || fail '重装后台'
grep -Fxq 'tailscaled install-system-daemon' "$log" || fail '服务无法启动时没有重装'
echo '通过：已加载服务重启、未加载服务恢复、等待启动与失败后重装'

echo hive-other >"$r/joined"
reject 其他设备名 "${args[@]}"
reset_root
ARCH=x86_64 LOGIN_NAME=abcdefghijklmnopqrst invoke --name abcdefghijklmnop "${args[@]:2}" || fail 'Intel 演练'
[[ $(cat "$r/joined") == hive-abcdefghijklmnop--6162636465666768696a6b6c6d6e6f7071727374 ]] || fail '最长设备名'
grep -q 'darwin-amd64.tar.gz' "$log" || fail 'Intel 下载地址'
echo '通过：Intel 安装包与 63 字符设备名'
reset_root
touch "$r/manual"
invoke "${args[@]}" || fail '手动回退'
grep -q '^xcode-select --install' "$log" || fail '缺少安装弹窗'
grep -q '^open ' "$log" || fail '缺少手动回退'
for hint in '完全磁盘访问权限' '共享 → 远程登录' '“允许访问”包含当前用户'; do
    grep -Fq "$hint" "$tmp/out" || fail "缺少提示 $hint"
done
rm "$r/remote" "$file"
touch "$r/blocked"
reject 还没打开 "${args[@]}"
[[ ! -e $file ]] || fail '未通过复查就写入公钥'
touch "$r/bootstrap"
invoke "${args[@]}" || fail 'launchctl 回退'
grep -q '^launchctl bootstrap' "$log" || fail '未尝试 bootstrap'
echo '通过：已有其他设备名、安装弹窗、launchctl、手动打开共享与复查'
