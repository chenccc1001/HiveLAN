#!/bin/bash
# 全新 Mac 只下载这一个文件，不能依赖蜂王的 lib。系统安装流程尚未真机实测。
say() { printf '%s\n' "$*"; }
die() { printf '没装好：%s\n' "$*" >&2; exit 1; }

# 演练只调用假根目录下明确提供的替身，缺少替身时禁止退回系统命令。
run() {
    if [[ -n $root ]]; then
        "${root}/mock/$1" "${@:2}"
    else
        command "$@"
    fi
}
# 管理员权限可能在长时间等待（如装开发者工具）后过期：先检查，过期就请用户再输一次密码。
admin() {
    if ! run sudo -n true 2>/dev/null; then
        say "管理员权限已过期，请再输入一次这台 Mac 的开机密码。" >&3  # 3 号是终端输出，调用处可能把 1、2 丢弃
        local tty=/dev/tty
        [[ -z $root ]] || tty=$root/confirm
        run sudo -v <"$tty" || return 1
    fi
    run sudo -n "$@"
}

parse_args() {
    local name_re='^[a-z0-9][a-z0-9-]{0,15}$'
    local key_re='^ssh-ed25519 [A-Za-z0-9+/]{68} hive-queen$'
    local auth_re='^tskey[-][A-Za-z0-9_-]+$'
    local ver_re='^v?[0-9]+\.[0-9]+\.[0-9]+$'
    local url_re='^https://[a-zA-Z0-9][a-zA-Z0-9.-]*(:[0-9]+)?(/[a-zA-Z0-9._~%+/-]*)?$'
    local seen=' '
    name='' queen_key='' authkey='' version='' base=''
    while (( $# )); do
        [[ $# -ge 2 && $seen != *" $1 "* ]] || die "参数缺失或重复，请重新复制完整命令。"
        seen="$seen$1 "
        case $1 in
            --name) name=$2 ;;
            --queen-key) queen_key=$2 ;;
            --authkey) authkey=$2 ;;
            --ts-version) version=$2 ;;
            --release-base) base=${2%/} ;;
            *) die "有不认识的参数，请重新复制完整命令。" ;;
        esac
        shift 2
    done
    [[ $name =~ $name_re ]] || die "工蜂名请用 1 到 16 个小写字母、数字或短横线，不能以短横线开头。"
    if [[ ! $queen_key =~ $key_re ]] || ! printf '%s\n' "$queen_key" | ssh-keygen -lf - >/dev/null 2>&1; then
        die "蜂王公钥应是一行以 hive-queen 结尾的 ssh-ed25519 公钥，请重新获取邀请。"
    fi
    [[ $authkey =~ $auth_re ]] || die "入网钥匙格式不对，请重新获取邀请。"
    [[ $version =~ $ver_re ]] || die "Tailscale 版本号不对，请检查蜂王上的版本设置。"
    [[ $base =~ $url_re ]] || die "下载地址必须是 HTTPS 网址，请检查蜂王上的发布地址。"
}

preflight() {
    local login hex
    [[ $(run uname -s) == Darwin ]] || die "这行命令只能在 Mac 上运行。"
    arch=$(run uname -m) || die "无法识别这台 Mac 的芯片。"
    case $arch in arm64) ;; x86_64) arch=amd64 ;; *) die "只支持 Apple 芯片或 64 位 Intel 的 Mac。" ;; esac  # 发布包用 amd64 命名
    login=$(run id -un) || die "找不到当前登录名，请用自己的账号打开终端。"
    [[ -n $login && $login != root ]] || die "请用自己的账号运行，命令前面不要加 sudo。"
    (( ${#login} <= 20 )) || die "登录名超过 20 字节，设备名会太长，请换用短登录名的账号。"
    hex=$(printf %s "$login" | od -An -v -tx1 | tr -d '[:space:]') || die "无法编码登录名。"
    hostname="hive-$name--$hex"
    [[ ! -e $home/.hive/config && ! -e $home/.hive/keys/queen_ed25519 ]] ||
        die "发现蜂王配置，请在新工蜂上运行，蜂王不开远程登录。"
    [[ ! -e $root/Applications/Tailscale.app && ! -e $home/Applications/Tailscale.app ]] ||
        die "已装官方 Tailscale App，两种程序不能同时用。请先确认这是工蜂，再卸载官方 App 后重试。"
}

cleanup() {
    if [[ -n $keeper ]]; then
        kill "$keeper" 2>/dev/null
        wait "$keeper" 2>/dev/null
    fi
    if [[ -n $marker ]]; then rm -f "$marker"; fi
    if [[ -n $work ]]; then rm -rf "$work"; fi
}

keep_sudo() {
    trap 'kill "$timer" 2>/dev/null; exit 0' TERM
    while kill -0 "$$" 2>/dev/null; do
        sleep 45 & timer=$!
        wait "$timer" || return
        run sudo -n -v || return
    done
}

confirm() {
    # 标准输入是 curl 送来的脚本，交互只能读终端。
    local tty=/dev/tty
    [[ -z $root ]] || tty=$root/confirm
    IFS= read -r <"$tty" || die "无法读取确认，请完成操作后回到终端重跑这行命令。"
}

tools_ready() { run xcode-select -p >/dev/null 2>&1 && run git --version >/dev/null 2>&1; }

install_tools() {
    local flag="$root/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress" label
    if tools_ready; then say "Git 已就绪。"; return; fi
    say "正在安装苹果命令行开发者工具，下载可能需要几分钟。"
    if [[ ! -e $flag ]] && (set -C; : >"$flag") 2>/dev/null; then marker=$flag; fi
    label=$(run softwareupdate -l 2>/dev/null |
        sed -n 's/^[[:space:]]*\*[[:space:]]*\(Label: *\)\{0,1\}\(Command Line Tools.*\)$/\2/p' | tail -1)
    if [[ -n $marker ]]; then rm -f "$marker" && marker=''; fi
    if [[ -n $label ]]; then admin softwareupdate -i "$label" >/dev/null 2>&1 || :; fi
    if ! tools_ready; then
        say '马上会弹出苹果的“命令行开发者工具”安装窗口：点“安装”，再点“同意”，等它装完（约 1 GB，可能要十几分钟），然后回到这个终端按回车。'
        say '如果还弹出“正在下载字体”之类的小窗口，和这次安装无关，直接点“取消”跳过即可。'
        run xcode-select --install >/dev/null 2>&1 || :
        confirm
        tools_ready || die 'Git 还没装好，请在系统设置的“软件更新”里安装命令行开发者工具后重试。'
    fi
}

download() {
    run curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 20 \
        --max-time 300 -o "$work/$1" "$base/tailscale-$version/$1" || die "下载 $1 失败，请检查网络和蜂王上的发布地址。"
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
    say "Tailscale 后台没有响应，正在尝试启动。"
    admin launchctl enable "$service" >/dev/null 2>&1 || :
    admin launchctl print "$service" >/dev/null 2>&1 ||
        admin launchctl bootstrap system "$plist" >/dev/null 2>&1 || :
    admin launchctl kickstart "$service" >/dev/null 2>&1 || :
    for ((i=0; i<5; i++)); do
        run sleep 1
        backend_state >/dev/null && return 0
    done
    # install-system-daemon 会先移除旧程序，必须从单独解压的安装包运行。
    say "后台仍未响应，正在重新安装。"
    return 1
}

install_tailscale() {
    local archive="tailscaled-$version-darwin-$arch.tar.gz" expected actual
    [[ ! -L $cli && ! -L ${cli}d ]] ||
        die "发现其他方式安装的 Tailscale 链接，请先检查安装来源，以免覆盖已有程序。"
    if resume_tailscale; then
        say "Tailscale 后台程序已启动。"
        return
    fi
    say "正在下载并核对 Tailscale 后台程序。"
    download "$archive"
    download SHA256SUMS
    expected=$(awk -v file="$archive" '$2==file || $2=="*"file {print tolower($1)}' "$work/SHA256SUMS") ||
        die "无法读取校验清单，请重新下载。"
    actual=$(shasum -a 256 "$work/$archive") || die "无法检查下载的文件，请重试。"
    [[ -n $expected && $expected == "${actual%% *}" ]] ||
        die "下载文件的校验和不对，已经停止。请让蜂王检查发布文件再试。"
    tar -xzf "$work/$archive" -C "$work" || die "无法解压，请让蜂王检查安装包。"
    [[ -f $work/tailscale && -f $work/tailscaled && ! -L $work/tailscale && ! -L $work/tailscaled ]] ||
        die "安装包里缺少 Tailscale 程序，请让蜂王检查安装包。"
    if ! admin mkdir -p "$root/usr/local/bin" ||
        ! admin install -m 755 "$work/tailscale" "$cli" ||
        ! admin "$work/tailscaled" install-system-daemon; then
        die "安装 Tailscale 后台程序失败，请确认账号有管理员权限后重试。"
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
        die "Tailscale 已在使用其他设备名，请先让蜂王核对这台电脑的入网状态。"
    network=joined
}

join_network() {
    local network=waiting i
    say "正在等待 Tailscale 后台程序就绪。"
    for ((i=0; i<30; i++)); do
        check_network
        [[ $network == waiting ]] || break
        run sleep 1
    done
    case $network in
        joined) say "这台工蜂已入网。"; return ;;
        waiting) die "Tailscale 没有准备好，请检查后台程序是否已启动、设备是否已获准入网，再重试。" ;;
    esac
    say "正在用一次性钥匙入网。"
    # 邀请命令本身仍含钥匙。子进程只收到文件路径，钥匙通过管道传递，不落盘。
    printf '%s\n' "$authkey" | admin "$cli" up --auth-key=file:/dev/stdin --hostname="$hostname" --timeout=90s >/dev/null 2>&1 ||
        die "入网失败，请检查网络，确认版本支持从文件读取钥匙，再向蜂王要一条新命令。"
    for ((i=0; i<15; i++)); do
        check_network
        [[ $network != joined ]] || return 0
        run sleep 1
    done
    die "没查到这台工蜂的设备名，请让蜂王核对入网状态后重试。"
}

remote_on() {
    admin systemsetup -getremotelogin 2>/dev/null | grep -qi 'Remote Login: On' ||
        admin launchctl print system/com.openssh.sshd >/dev/null 2>&1
}

enable_remote() {
    if remote_on; then say "远程登录已打开。"; return; fi
    say "正在打开远程登录。"
    admin systemsetup -setremotelogin on >/dev/null 2>&1 || :
    remote_on && return
    admin launchctl enable system/com.openssh.sshd >/dev/null 2>&1 &&
        admin launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist >/dev/null 2>&1
    remote_on && return
    run open 'x-apple.systempreferences:com.apple.Sharing-Settings.extension' >/dev/null 2>&1 || :
    say '自动开启失败，可能是终端没有“完全磁盘访问权限”。'
    say '请打开“系统设置 → 通用 → 共享 → 远程登录”，打开开关，并确认“允许访问”包含当前用户。'
    say '设置好后回到终端按回车。'
    confirm
    remote_on || die "远程登录还没打开，请在系统设置的“共享 → 远程登录”中打开开关，确认“允许访问”包含当前用户后重试。"
}

authorize() {
    local dir="$home/.ssh" file="$home/.ssh/authorized_keys" backup rc
    umask 077
    [[ ! -L $dir && ! -L $file ]] || die "SSH 目录或钥匙文件是链接，请先检查它的位置。"
    if ! mkdir -p "$dir" || ! chmod 700 "$dir"; then
        die "无法准备 SSH 目录，请检查主目录权限。"
    fi
    if [[ -e $file ]]; then
        [[ -f $file && -O $file ]] || die "请检查 SSH 钥匙文件的类型和归属。"
        chmod 600 "$file" || die "无法设置 SSH 钥匙文件权限。"
        grep -Fxq "$queen_key" "$file"
        rc=$?
        if (( rc == 0 )); then say "蜂王公钥已放好。"; return; fi
        (( rc == 1 )) || die "无法读取 SSH 钥匙文件，请检查权限。"
        backup="$file.hive-bak-$(date +%Y%m%d-%H%M%S)"
        (set -C; cat "$file" >"$backup") || die "无法备份 SSH 钥匙文件，请检查磁盘空间后重试。"
        if [[ -s $file && -n $(tail -c 1 "$file") ]]; then
            printf '\n' >>"$file" || die "无法写入 SSH 钥匙文件。"
        fi
    fi
    if ! printf '%s\n' "$queen_key" >>"$file" || ! chmod 600 "$file"; then
        die "无法放入蜂王公钥，请检查 SSH 目录权限。"
    fi
    say "蜂王公钥已放好。"
}

main() {
    exec 3>&1
    set -u -o pipefail
    export LC_ALL=C
    PATH=/usr/bin:/bin:/usr/sbin:/sbin
    umask 022
    root='' home=${HOME:-} keeper='' marker='' work=''
    case ${HIVE_JOIN_DRYRUN:-0} in
        1)
            root=${HIVE_JOIN_ROOT:-}
            [[ $root == /* && $root != / && -d $root/mock && -d $root/home ]] ||
                die "演练需要独立的假根目录、mock 和 home。"
            home=$root/home
            say "演练模式，只使用临时目录和假命令。"
            ;;
        0) [[ -z ${HIVE_JOIN_ROOT:-} && $home == /* ]] || die "请检查主目录和演练设置。" ;;
        *) die "演练请设置 HIVE_JOIN_DRYRUN=1。" ;;
    esac
    cli="$root/usr/local/bin/tailscale"
    parse_args "$@"
    preflight
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM
    work=$(mktemp -d "$root/tmp/hive-join.XXXXXXXX") || die "无法建立临时目录，请检查磁盘空间。"
    say "请按提示输入这台 Mac 的开机密码，输入时屏幕不会显示字符。"
    run sudo -v || die "没有取得管理员权限，请用管理员账号重试。"
    keep_sudo & keeper=$!
    install_tools
    install_tailscale
    join_network
    unset authkey
    enable_remote
    authorize
    say "请确认“共享 → 远程登录”的“允许访问”包含当前用户。"
    say "回到蜂王那台，说“好了”，由蜂王运行 hive add $name 验证能否登录。"
    say "HIVE-JOIN-OK name=$name"
}

if [[ ${BASH_SOURCE[0]:-} == "$0" || -z ${BASH_SOURCE[0]:-} ]]; then
    set +x
    main "$@" </dev/null
fi
