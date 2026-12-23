#!/bin/bash
# 全新 Mac 只下载这一个文件，不能依赖蜂王的 lib。
say() { printf '%s\n' "$*"; }
die() { printf '%s\n' "$*" >&"${terminal_err:-2}"; exit 1; }

# 演练只调用假根目录下明确提供的替身，缺少替身时禁止退回系统命令。
run() {
    if [[ -n $root ]]; then
        "${root}/mock/$1" "${@:2}"
    else
        command "$@"
    fi
}
# 密码仍由 sudo 从终端读取。提示另起一行，兼容提示写到标准错误的版本。
# 实测 macOS 15 和 26 的 sudo 把 “Sorry, try again.” 直接写到终端，下面换不成中文，所以输密码前先说明。
verify_admin() {
    local prompt='请输入这台 Mac 的开机密码：' line
    if run sudo -v -p "$prompt"$'\n' 2>&1 | while IFS= read -r line || [ -n "$line" ]; do
        case $line in
            "$prompt") say "$prompt" >&4 ;;
            *'Sorry, try again.'*) say "密码不对，请再试一次。" >&4 ;;
            *) printf '%s\n' "$line" >>"$work/admin-error" ;;
        esac
    done; then
        return 0
    fi
    if grep -Eqi 'incorrect password|authentication failure' "$work/admin-error" 2>/dev/null; then
        say "密码不对，请检查开机密码后重试。" >&4
    else
        say "没有取得管理员权限，请用管理员账号重试。" >&4
    fi
    return 1
}

# 管理员权限可能在长时间等待后过期：先检查，过期就请用户再输一次密码。
admin() {
    if ! run sudo -n true 2>/dev/null; then
        say "请再输入一次这台 Mac 的开机密码并按回车。" >&3  # 3 号是终端输出，调用处可能把 1、2 丢弃
        local tty=/dev/tty
        [[ -z $root ]] || tty=$root/confirm
        verify_admin <"$tty" || return 1
    fi
    run sudo -n "$@"
}

parse_args() {
    local name_re='^[a-z0-9][a-z0-9-]{0,15}$'
    local key_re='^ssh-ed25519 [A-Za-z0-9+/]{68} hive-queen$'
    local auth_re='^[a-z]+key-[A-Za-z0-9_-]+$'
    local url_re='^https://[a-zA-Z0-9][a-zA-Z0-9.-]*(:[0-9]+)?(/[a-zA-Z0-9._~%+/-]*)?$'
    local seen=' '
    name='' queen_key='' authkey='' version='' base=''
    while (( $# )); do
        [[ $# -ge 2 && $seen != *" $1 "* ]] || die "邀请不完整，请回主力电脑重新复制整条邀请。"
        seen="$seen$1 "
        case $1 in
            --name) name=$2 ;;
            --queen-key) queen_key=$2 ;;
            --authkey) authkey=$2 ;;
            --ts-version) version=$2 ;;
            --release-base) base=${2%/} ;;
            *) die "邀请不完整，请回主力电脑重新复制整条邀请。" ;;
        esac
        shift 2
    done
    [[ $name =~ $name_re ]] || die "工蜂名请用 1 到 16 个小写字母、数字或短横线，不能以短横线开头。"
    if [[ ! $queen_key =~ $key_re ]] || ! printf '%s\n' "$queen_key" | ssh-keygen -lf - >/dev/null 2>&1; then
        die "邀请不完整，请回主力电脑重新复制整条邀请。"
    fi
    [[ $authkey =~ $auth_re ]] || die "邀请不完整，请回主力电脑重新复制整条邀请。"
    [[ $version == 1.106.7 ]] || die "这条邀请已不适用，请回主力电脑，请 Codex 换一条邀请。"
    [[ $base =~ $url_re ]] || die "邀请不完整，请回主力电脑重新复制整条邀请。"
}

preflight() {
    local login hex macos macos_re='^([0-9]+)(\.([0-9]+))?'
    [[ $(run uname -s) == Darwin ]] || die "请在 Mac 上粘贴邀请。"
    # 连接程序要 macOS 13.0，Orca 用的 Node 要 13.5。先看版本，免得输完密码、传完文件才失败。
    macos=$(run sw_vers -productVersion) && [[ $macos =~ $macos_re ]] || die "读不到这台 Mac 的系统版本，请重启后再试。"
    (( BASH_REMATCH[1] > 13 || ( BASH_REMATCH[1] == 13 && ${BASH_REMATCH[3]:-0} >= 5 ) )) ||
        die "这台 Mac 的系统是 ${macos}，太旧了。请先在软件更新里升级到 macOS 13.5 或更新版本，再粘贴一次邀请。升不上去的旧 Mac 暂时不能接入。"
    arch=$(run uname -m) || die "无法识别这台 Mac 的芯片。"
    case $arch in arm64) ;; x86_64) arch=amd64 ;; *) die "只支持 Apple 芯片或 64 位 Intel 的 Mac。" ;; esac  # 发布包用 amd64 命名
    login=$(run id -un) || die "找不到当前登录名，请用自己的账号打开终端。"
    [[ -n $login && $login != root ]] || die "请用自己的账号打开终端，直接粘贴邀请。"
    (( ${#login} <= 20 )) || die "这台电脑的账号名太长，请换用名字较短的账号。"
    # 和蜂王识别设备名时使用同一套规则。
    case $login in
        -*|*[!A-Za-z0-9_.-]*) die "请换用这台电脑上的其他账号。账号名只能用英文字母、数字、下划线、点和短横线，不能以短横线开头。" ;;
    esac
    hex=$(printf %s "$login" | od -An -v -tx1 | tr -d '[:space:]') || die "读不到这台电脑的账号名，请重新登录后再试。"
    hostname="hive-$name--$hex"
    [[ ! -e $home/.hive/config && ! -e $home/.hive/keys/queen_ed25519 ]] ||
        die "这是主力电脑，请到另一台电脑上粘贴邀请。"
    [[ ! -e $root/Applications/Tailscale.app && ! -e $home/Applications/Tailscale.app ]] ||
        die "这台电脑已装了 Tailscale，不能同时使用两种连接程序。请先回主力电脑，把这句话告诉 Codex。"
}

stop_timer() {
    [[ -n $1 ]] || return 0
    kill "$1" 2>/dev/null
    wait "$1" 2>/dev/null
}

cleanup() {
    local result=$?
    stop_timer "$reporter"
    stop_timer "$keeper"
    if [[ -n $work ]]; then rm -rf "$work"; fi
    if (( result == 0 )) || [[ ! -s $diagnostic ]]; then rm -f "$diagnostic"; fi
}

repeat_every() {
    local interval=$1 timer=''
    shift
    trap 'kill "$timer" 2>/dev/null; exit 0' TERM
    while kill -0 "$$" 2>/dev/null; do
        sleep "$interval" & timer=$!
        wait "$timer" || return
        "$@" || return
    done
}

download_status() {
    say "还在下载连接程序，已等 $((SECONDS - $1)) 秒。" >&3
}

confirm() {
    # 标准输入是 curl 送来的脚本，交互只能读终端。
    local tty=/dev/tty
    [[ -z $root ]] || tty=$root/confirm
    IFS= read -r <"$tty" || die "没收到确认，请完成设置后再粘贴一次邀请。"
}

download() {
    local file=$1 expected=$2 url="$base/tailscale-$version/$1" source actual
    for source in "https://gh-proxy.com/$url" "$url"; do
        run curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 20 \
            --max-time 300 -o "$work/$file" "$source" || continue
        actual=$(shasum -a 256 "$work/$file") || continue
        [[ ${actual%% *} == "$expected" ]] && return 0
    done
    die "连接程序没能完整下载。请检查网络后，再粘贴一次邀请。"
}

backend_state() {
    admin "$cli" status --json --peers=false >"$work/status" 2>/dev/null &&
        plutil -extract BackendState raw -o - "$work/status" 2>/dev/null
}

resume_tailscale() {
    local plist="$root/Library/LaunchDaemons/com.tailscale.tailscaled.plist"
    local service=system/com.tailscale.tailscaled i
    [[ -x $cli && -x ${cli}d && -f $plist ]] || return 1
    # 能读到状态就说明后台在响应。是否已入网由 join_network 另外判断。
    backend_state >/dev/null && return 0
    admin launchctl enable "$service" >/dev/null || :
    admin launchctl print "$service" >/dev/null ||
        admin launchctl bootstrap system "$plist" >/dev/null || :
    admin launchctl kickstart "$service" >/dev/null || :
    for ((i=0; i<5; i++)); do
        run sleep 1
        backend_state >/dev/null && return 0
    done
    # install-system-daemon 会先移除旧程序，必须从单独解压的安装包运行。
    return 1
}

install_tailscale() {
    local archive="tailscaled-$version-darwin-$arch.tar.gz" expected
    [[ ! -L $cli && ! -L ${cli}d ]] ||
        die "这台电脑已有其他连接程序。为免覆盖，请先回主力电脑，把这句话告诉 Codex。"
    resume_tailscale && return 0
    case $arch in
        arm64) expected=c36ff64c620c0c25c59ffdc64ced813e6f66127020772e215f73932768bc92f8 ;;
        amd64) expected=a54f2f62358022851cfba8d0eaa6999842aa9dd90ff77d632bfd51f79e567659 ;;
    esac
    # 安装输出进诊断文件，只有进度直接发给终端。换源时继续累计时间。
    say "正在下载连接程序……" >&3
    repeat_every 15 download_status "$SECONDS" & reporter=$!
    download "$archive" "$expected"
    stop_timer "$reporter"
    reporter=''
    tar -xzf "$work/$archive" -C "$work" || die "连接程序打不开。请回主力电脑，对 Codex 说‘加入失败’。"
    [[ -f $work/tailscale && -f $work/tailscaled && ! -L $work/tailscale && ! -L $work/tailscaled ]] ||
        die "连接程序打不开。请回主力电脑，对 Codex 说‘加入失败’。"
    if ! admin mkdir -p "$root/usr/local/bin" ||
        ! admin install -m 755 "$work/tailscale" "$cli" ||
        ! admin "$work/tailscaled" install-system-daemon; then
        die "没能安装连接程序，请用管理员账号再试一次。"
    fi
}

# 只查本机，不把其他设备的名字认成本机，也不打印登录链接。
check_network() {
    local state current
    network=waiting
    state=$(backend_state) || return
    case $state in
        NeedsLogin) network=login; return ;;
        Running) ;;
        *) return ;;
    esac
    # 同名设备的 DNS 名可能带编号，只有 HostName 对应入网时设置的名字。
    current=$(plutil -extract Self.HostName raw -o - "$work/status" 2>/dev/null) || return
    [[ -n $current ]] || return
    [[ $current == "$hostname" ]] ||
        die "这台电脑已经用另一个名字（${current%--*}）加入了，请回主力电脑，把这句话告诉 Codex。"
    network=joined
}

# 等到能判断有没有入网。一直停在连接中，就重开一次后台再等。
# 实测：在 Tailscale 里删过这台设备，再用新邀请加入就会停住，重开后两秒就通。
await_network() {
    local i
    for ((i=${1:-0}; i<60; i++)); do
        check_network
        [[ $network == waiting ]] || return 0
        (( i != 30 )) || admin launchctl kickstart -k system/com.tailscale.tailscaled >/dev/null || :
        run sleep 1
    done
}

join_network() {
    local network
    await_network
    [[ $network != joined ]] || return 0
    if [[ $network == login ]]; then
        # 邀请命令本身仍含钥匙。子进程只收到文件路径，钥匙通过管道传递，不落盘。
        # 成不成都以状态为准。钥匙无效时仍是未登录，马上就停。
        if printf '%s\n' "$authkey" | admin "$cli" up --auth-key=file:/dev/stdin --hostname="$hostname" --timeout=90s >/dev/null 2>&1; then
            await_network
        else
            await_network 30
        fi
        [[ $network != joined ]] || return 0
    fi
    die "这台电脑还没加入。请回主力电脑，对 Codex 说‘加入失败’，它会换一条邀请给你。"
}

remote_on() {
    local state
    state=$(admin systemsetup -getremotelogin 2>/dev/null) || state=''
    case $state in *[Rr]emote\ [Ll]ogin:\ [Oo]n*) return 0 ;; esac
    admin launchctl print system/com.openssh.sshd >/dev/null
}

enable_remote() {
    if remote_on; then return; fi
    admin systemsetup -setremotelogin on >/dev/null || :
    remote_on && return
    admin launchctl enable system/com.openssh.sshd >/dev/null &&
        admin launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist >/dev/null
    remote_on && return
    run open 'x-apple.systempreferences:com.apple.Sharing-Settings.extension' >/dev/null || :
    say '请在“系统设置 → 通用 → 共享”打开“远程登录”，点旁边的 ⓘ，确认允许当前账号登录。'
    say '再回到这台电脑刚才粘贴邀请的“终端”窗口，按回车。'
    confirm
    remote_on || die '远程登录还没打开。请在“系统设置 → 通用 → 共享”打开“远程登录”，再粘贴一次邀请。'
}

authorize() {
    local dir="$home/.ssh" file="$home/.ssh/authorized_keys" backup rc
    umask 077
    [[ ! -L $dir && ! -L $file ]] || die "原有的登录设置有异常。为免改错，请先回主力电脑，把这句话告诉 Codex。"
    if ! mkdir -p "$dir" || ! chmod 700 "$dir"; then
        die "没能保存登录设置。请回主力电脑，对 Codex 说‘加入失败’。"
    fi
    if [[ -e $file ]]; then
        [[ -f $file && -O $file ]] || die "原有的登录设置有异常。为免改错，请先回主力电脑，把这句话告诉 Codex。"
        chmod 600 "$file" || die "没能保存登录设置。请回主力电脑，对 Codex 说‘加入失败’。"
        grep -Fxq "$queen_key" "$file"
        rc=$?
        if (( rc == 0 )); then return; fi
        (( rc == 1 )) || die "没能保存登录设置。请回主力电脑，对 Codex 说‘加入失败’。"
        backup="$file.hive-bak-$(date +%Y%m%d-%H%M%S)"
        (set -C; cat "$file" >"$backup") || die "没能备份原有的登录设置，请检查剩余磁盘空间后再试。"
        if [[ -s $file && -n $(tail -c 1 "$file") ]]; then
            printf '\n' >>"$file" || die "没能保存登录设置。请回主力电脑，对 Codex 说‘加入失败’。"
        fi
    fi
    if ! printf '%s\n' "$queen_key" >>"$file" || ! chmod 600 "$file"; then
        die "没能保存登录设置。请回主力电脑，对 Codex 说‘加入失败’。"
    fi
}

main() {
    exec 3>&1 4>&2
    terminal_err=4
    set -u -o pipefail
    export LC_ALL=C
    PATH=/usr/bin:/bin:/usr/sbin:/sbin
    umask 022
    root='' home=${HOME:-} keeper='' reporter='' work=''
    case ${HIVE_JOIN_DRYRUN:-0} in
        1)
            root=${HIVE_JOIN_ROOT:-}
            [[ $root == /* && $root != / && -d $root/mock && -d $root/home ]] ||
                die "演练需要单独准备测试文件夹。"
            home=$root/home
            say "演练模式，只使用临时目录和假命令。"
            ;;
        0) [[ -z ${HIVE_JOIN_ROOT:-} && $home == /* ]] || die "请检查主目录和演练设置。" ;;
        *) die "演练设置有误，请检查后重试。" ;;
    esac
    cli="$root/usr/local/bin/tailscale"
    # 只把中文提示和密码交互送到终端。失败时保留本次排查记录。
    diagnostic=$(mktemp "$home/.hive-join.XXXXXXXX" 2>/dev/null) || die "无法保存安装记录，请检查个人文件夹能否写入。"
    trap cleanup EXIT
    exec 2>>"$diagnostic"
    parse_args "$@"
    preflight
    trap 'exit 1' HUP INT TERM
    work=$(mktemp -d "$root/tmp/hive-join.XXXXXXXX") || die "无法建立临时目录，请检查磁盘空间。"
    say "如需密码，请输入这台 Mac 的开机密码并按回车。输入时屏幕不会显示字符。输错会出现一行英文，再输一次就行。"
    verify_admin || exit 1
    repeat_every 45 run sudo -n -v >&2 & keeper=$!
    install_tailscale >&2
    say "正在加入网络……"
    join_network
    unset authkey
    say "正在打开远程登录……"
    enable_remote
    authorize
    say "准备好了。回主力电脑看进度就行，这个窗口可以关了。"
    # 供自动验收读取，终端里只显示上面的中文提示。
    if [[ ! -t 1 ]]; then say "HIVE-JOIN-OK name=$name"; fi
}

if [[ ${BASH_SOURCE[0]:-} == "$0" || -z ${BASH_SOURCE[0]:-} ]]; then
    set +x
    main "$@" </dev/null
fi
