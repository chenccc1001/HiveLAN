#!/bin/bash
# 全新 Mac 只下载这一个文件，不能依赖蜂王的 lib。
# 入网脚本是单独下载的，不能加载主力电脑的库。
join_language() {
    case ${HIVE_LANG:-} in zh|en) printf '%s\n' "$HIVE_LANG"; return ;; esac
    local languages first pattern='^[[:space:]]*"?([A-Za-z][[:alnum:]_-]*)"?[[:space:],]*$'
    languages=$(defaults read -g AppleLanguages 2>/dev/null) || return
    first=${languages#*$'\n'}
    first=${first%%$'\n'*}
    [[ $first =~ $pattern ]] && printf '%s\n' "${BASH_REMATCH[1]}"
}

join_text() {
    case ${join_language:-} in
        ''|zh*) printf '%s\n' "$1" ;;
        *) printf '%s\n' "${2-$1}" ;;
    esac
}
say() { join_text "$@"; }
die() { say "$@" >&"${terminal_err:-2}"; exit 1; }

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
    local prompt line
    prompt=$(join_text '请输入这台 Mac 的开机密码：' 'Enter the login password for this Mac:')
    if run sudo -v -p "$prompt"$'\n' 2>&1 | while IFS= read -r line || [ -n "$line" ]; do
        case $line in
            "$prompt") say "$prompt" >&4 ;;
            *'Sorry, try again.'*) say "密码不对，请再试一次。" "That password was incorrect. Try again." >&4 ;;
            *) printf '%s\n' "$line" >>"$work/admin-error" ;;
        esac
    done; then
        return 0
    fi
    if grep -Eqi 'incorrect password|authentication failure' "$work/admin-error" 2>/dev/null; then
        say "密码不对，请检查开机密码后重试。" "That password was incorrect. Check your login password and try again." >&4
    else
        say "没有取得管理员权限，请用管理员账号重试。" "This needs administrator access. Sign in with an administrator account and try again." >&4
    fi
    return 1
}

# 管理员权限可能在长时间等待后过期：先检查，过期就请用户再输一次密码。
admin() {
    if ! run sudo -n true 2>/dev/null; then
        say "请再输入一次这台 Mac 的开机密码并按回车。" "Enter the login password for this Mac again, then press Return." >&3  # 3 号是终端输出，调用处可能把 1、2 丢弃
        verify_admin <"$tty" || return 1
    fi
    run sudo -n "$@"
}

parse_args() {
    local name_re='^[a-z0-9][a-z0-9-]{0,15}$'
    local key_re='^ssh-ed25519 [A-Za-z0-9+/]{68} hive-queen$'
    local auth_re='^[a-z]+key-[A-Za-z0-9_-]+$'
    local url_re='^https://[a-zA-Z0-9][a-zA-Z0-9.-]*(:[0-9]+)?(/[a-zA-Z0-9._~%+/-]*)?$'
    local incomplete="邀请不完整，请重新复制整条，再粘贴一次。"
    local incomplete_en="The invitation is incomplete. Copy the whole invitation again, then paste it here."
    local seen=' '
    name='' queen_key='' authkey='' version='' base=''
    while (( $# )); do
        [[ $# -ge 2 && $seen != *" $1 "* ]] || die "$incomplete" "$incomplete_en"
        seen="$seen$1 "
        case $1 in
            --name) name=$2 ;;
            --queen-key) queen_key=$2 ;;
            --authkey) authkey=$2 ;;
            --ts-version) version=$2 ;;
            --release-base) base=${2%/} ;;
            *) die "$incomplete" "$incomplete_en" ;;
        esac
        shift 2
    done
    [[ $name =~ $name_re ]] || die "工蜂名请用 1 到 16 个小写字母、数字或短横线，不能以短横线开头。" "Use 1 to 16 lowercase letters, numbers, or hyphens for the worker name. Start with a letter or number."
    [[ $queen_key =~ $key_re ]] || die "$incomplete" "$incomplete_en"
    printf '%s\n' "$queen_key" | ssh-keygen -lf - >/dev/null 2>&1 || die "$incomplete" "$incomplete_en"
    [[ $authkey =~ $auth_re ]] || die "$incomplete" "$incomplete_en"
    [[ $version == 1.106.7 ]] || die "这条邀请已不适用，请回主力电脑，请 Codex 换一条邀请。" "This invitation is out of date. Go back to your main computer and ask Codex for a new one."
    [[ $base =~ $url_re ]] || die "$incomplete" "$incomplete_en"
}

preflight() {
    local login hex macos macos_re='^([0-9]+)(\.([0-9]+))?'
    [[ $(run uname -s) == Darwin ]] || die "请在 Mac 上粘贴邀请。" "Paste this invitation on a Mac."
    # 连接程序要 macOS 13.0，Orca 用的 Node 要 13.5。先看版本，免得输完密码、传完文件才失败。
    macos=$(run sw_vers -productVersion) && [[ $macos =~ $macos_re ]] || die "读不到这台 Mac 的系统版本，请重启后再试。" "The macOS version could not be read. Restart this Mac and try again."
    (( BASH_REMATCH[1] > 13 || ( BASH_REMATCH[1] == 13 && ${BASH_REMATCH[3]:-0} >= 5 ) )) ||
        die "这台 Mac 的系统是 ${macos}，太旧了。请先在软件更新里升级到 macOS 13.5 或更新版本，再粘贴一次邀请。升不上去的旧 Mac 暂时不能接入。" "This Mac has macOS ${macos}. Update to macOS 13.5 or later in Software Update, then paste the invitation again. If this Mac cannot be updated, it cannot join yet."
    arch=$(run uname -m) || die "无法识别这台 Mac 的芯片。" "The processor in this Mac could not be identified."
    case $arch in arm64) ;; x86_64) arch=amd64 ;; *) die "只支持 Apple 芯片或 64 位 Intel 的 Mac。" "Use a Mac with Apple silicon or a 64-bit Intel processor." ;; esac  # 发布包用 amd64 命名
    login=$(run id -un) || die "找不到当前登录名，请用自己的账号打开终端。" "Open Terminal from your own account and try again."
    [[ -n $login && $login != root ]] || die "请用自己的账号打开终端，直接粘贴邀请。" "Open Terminal from your own account and paste the invitation there."
    (( ${#login} <= 20 )) || die "这台电脑的账号名太长，请换用名字较短的账号。" "The account name on this computer is too long. Switch to an account with a shorter name."
    # 和蜂王识别设备名时使用同一套规则。
    case $login in
        -*|*[!A-Za-z0-9_.-]*) die "请换用这台电脑上的其他账号。账号名只能用英文字母、数字、下划线、点和短横线，不能以短横线开头。" "Switch to another account on this computer. Use a name with only English letters, numbers, underscores, periods, or hyphens. Start with a character other than a hyphen." ;;
    esac
    hex=$(printf %s "$login" | od -An -v -tx1 | tr -d '[:space:]') || die "读不到这台电脑的账号名，请重新登录后再试。" "The account name could not be read. Sign in again and retry."
    hostname="hive-$name--$hex"
    [[ ! -e $home/.hive/config && ! -e $home/.hive/keys/queen_ed25519 ]] ||
        die "这是主力电脑，请到另一台电脑上粘贴邀请。" "This is the main computer. Paste the invitation on the other computer."
    [[ ! -e $root/Applications/Tailscale.app && ! -e $home/Applications/Tailscale.app ]] ||
        die "这台电脑已装了 Tailscale，不能同时使用两种连接程序。请先回主力电脑，把这句话告诉 Codex。" "Tailscale is already installed on this computer. Send a photo of this message to Codex on your main computer."
    # Homebrew 装的 Tailscale，在 Intel 和 Apple 芯片上放在不同的地方。
    [[ ! -L $cli && ! -L ${cli}d && ! -e $root/opt/homebrew/bin/tailscale ]] ||
        die "这台电脑已有其他连接程序。为免覆盖，请先回主力电脑，把这句话告诉 Codex。" "This computer already has connection software. Send a photo of this message to Codex on your main computer."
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

phase_status() {
    say "还在$1，已等 $((SECONDS - $2)) 秒。" "Still $3 after $((SECONDS - $2)) seconds." >&3
}

download() {
    local file=$1 expected=$2 url="$base/tailscale-$version/$1" source actual http rc
    # 太慢或断开就换地址，接着已下载的部分。
    for source in "https://gh-proxy.com/$url" "$url" "https://gh-proxy.com/$url" "$url"; do
        http=$(run curl -q -fsSL --proto '=https' --proto-redir '=https' -C - --connect-timeout 20 \
            --speed-time 30 --speed-limit 8192 -w '%{http_code}' -o "$work/$file" "$source"); rc=$?
        (( rc != 23 )) || die "这台电脑存不下连接程序。请清理出一些磁盘空间，再粘贴一次邀请。" "Free up some space on this computer, then paste the invitation again."
        [[ -f $work/$file ]] || continue
        actual=$(shasum -a 256 "$work/$file") && [[ ${actual%% *} == "$expected" ]] && return 0
        # 只是断线就留着接着下。下完了却不对，或服务器不支持接着下，就从头来。
        [[ $rc != 0 && $rc != 33 && $rc != 36 && $http != 416 ]] || rm -f "$work/$file"
    done
    die "连接程序没能完整下载。请检查网络后，再粘贴一次邀请。" "The download did not finish. Check the internet connection and paste the invitation again."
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
    resume_tailscale && return 0
    case $arch in
        arm64) expected=c36ff64c620c0c25c59ffdc64ced813e6f66127020772e215f73932768bc92f8 ;;
        amd64) expected=a54f2f62358022851cfba8d0eaa6999842aa9dd90ff77d632bfd51f79e567659 ;;
    esac
    # 安装输出进诊断文件，只有进度直接发给终端。换源时继续累计时间。
    say "正在下载连接程序，可能要几分钟……" "Downloading the connection software. This may take a few minutes." >&3
    repeat_every 15 phase_status 下载连接程序 "$SECONDS" "downloading the connection software" & reporter=$!
    download "$archive" "$expected"
    stop_timer "$reporter"
    reporter=''
    tar -xzf "$work/$archive" -C "$work" && [[ -f $work/tailscale && -f $work/tailscaled ]] ||
        die "下载的连接程序打不开。请回主力电脑，把这句话告诉 Codex。" "The downloaded connection software could not open. Send a photo of this message to Codex on your main computer."
    if ! admin mkdir -p "$root/usr/local/bin" ||
        ! admin install -m 755 "$work/tailscale" "$cli" ||
        ! admin "$work/tailscaled" install-system-daemon; then
        die "没能安装连接程序，请用管理员账号再试一次。" "The connection software could not be installed. Sign in with an administrator account and try again."
    fi
}

same_name() {
    [[ $1 == "$hostname" ]] ||
        die "这台电脑已经用另一个名字（${1%--*}）加入了，请回主力电脑，把这句话告诉 Codex。" "This computer already joined as ${1%--*}. Send a photo of this message to Codex on your main computer."
}

# 只查本机，不把其他设备的名字认成本机，也不打印登录链接。
check_network() {
    local state current
    network=waiting
    state=$(backend_state) || return
    case $state in
        NeedsLogin) network=login; return ;;
        # 用户自己点过“断开”时，重新连上即可。先核对名字，不然贴错电脑会把它改名。
        # 实测：带了 --timeout，就得把名字也写上。断开后重启过的话，状态里没有名字，只能从设置里读。
        Stopped)
            current=$(admin "$cli" debug prefs | plutil -extract Hostname raw -o - -) || return
            same_name "$current"
            admin "$cli" up --hostname="$hostname" --timeout=20s >/dev/null; return ;;
        Running) ;;
        *) return ;;
    esac
    # 同名设备的 DNS 名可能带编号，只有 HostName 对应入网时设置的名字。
    current=$(plutil -extract Self.HostName raw -o - "$work/status" 2>/dev/null) || return
    [[ -n $current ]] || return
    same_name "$current"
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
    local network said i
    await_network
    if [[ $network == login ]]; then
        # 邀请命令本身仍含钥匙。子进程只收到文件路径，钥匙通过管道传递，不落盘。
        # 成不成都以状态为准。钥匙无效时仍是未登录，马上就停。
        if said=$(printf '%s\n' "$authkey" | admin "$cli" up --auth-key=file:/dev/stdin --hostname="$hostname" --timeout=90s 2>&1); then
            await_network
        elif [[ $said == *'timeout waiting'* ]]; then
            # 钥匙不对会马上报错。等满时间的是连不上 Tailscale，换邀请没有用。
            await_network 30
            [[ $network == joined ]] ||
                die "这台电脑连不上 Tailscale。请检查它的网络，靠代理软件上网的话，打开它的「TUN」模式（也叫虚拟网卡），再把刚才的邀请粘贴一次。" "This computer could not reach Tailscale. Check its internet connection. If you use a proxy app, turn on its TUN mode, then paste the invitation again."
        else
            # 刚贴过作废的邀请时，那次的报错会混进来，这次刚开始就被说成失败，后台其实还在接着加入。多看几秒。
            for ((i=0; i<10; i++)); do
                check_network
                [[ $network != joined ]] || break
                run sleep 1
            done
            await_network
        fi
    fi
    [[ $network != waiting ]] || die "等了很久还没连上网络。请检查这台电脑的网络，再粘贴一次邀请。" "The connection took too long. Check the internet connection on this computer and paste the invitation again."
    [[ $network == joined ]] || die "这台电脑还没加入。请回主力电脑，对 Codex 说‘加入失败’，它会换一条邀请给你。" "Couldn't join. Go back to your main computer and tell Codex you couldn't join. It will give you a new invitation."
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
    say '请在“系统设置 → 通用 → 共享”打开“远程登录”，点旁边的 ⓘ，确认允许当前账号登录。' "Open System Settings → General → Sharing and turn on Remote Login. Click the ⓘ next to it and check that your account is allowed."
    say '再回到这台电脑刚才粘贴邀请的“终端”窗口，按回车。' "Go back to the Terminal window where you pasted the invitation and press Return."
    IFS= read -r <"$tty" || die "没收到确认，请完成设置后再粘贴一次邀请。" "The settings were not confirmed. Finish changing them, then paste the invitation again."
    remote_on || die '远程登录还没打开。请在“系统设置 → 通用 → 共享”打开“远程登录”，再粘贴一次邀请。' "Remote Login is still off. Turn it on in System Settings → General → Sharing, then paste the invitation again."
}

authorize() {
    local save_error="没能保存远程登录设置。请回主力电脑，把这句话告诉 Codex。"
    local save_error_en="The remote login settings could not be saved. Send a photo of this message to Codex on your main computer."
    local dir="$home/.ssh" file="$home/.ssh/authorized_keys" backup
    umask 077
    [[ ! -L $dir && ! -L $file ]] || die "原有的登录设置有异常。为免改错，请先回主力电脑，把这句话告诉 Codex。" "There is a problem with the existing remote login settings. Send a photo of this message to Codex on your main computer."
    mkdir -p "$dir" && chmod 700 "$dir" || die "$save_error" "$save_error_en"
    if [[ -e $file ]]; then
        [[ -f $file && -O $file ]] || die "原有的登录设置有异常。为免改错，请先回主力电脑，把这句话告诉 Codex。" "There is a problem with the existing remote login settings. Send a photo of this message to Codex on your main computer."
        chmod 600 "$file" || die "$save_error" "$save_error_en"
        grep -Fxq "$queen_key" "$file" && return 0
        [ "$?" = 1 ] || die "$save_error" "$save_error_en"
        backup="$file.hive-bak-$(date +%Y%m%d-%H%M%S)"
        (set -C; cat "$file" >"$backup") || die "没能备份原有的登录设置，请检查剩余磁盘空间后再试。" "The existing remote login settings could not be backed up. Check the free space on this computer and try again."
        if [[ -s $file && -n $(tail -c 1 "$file") ]]; then
            printf '\n' >>"$file" || die "$save_error" "$save_error_en"
        fi
    fi
    printf '%s\n' "$queen_key" >>"$file" && chmod 600 "$file" || die "$save_error" "$save_error_en"
}

main() {
    exec 3>&1 4>&2
    terminal_err=4
    set -u -o pipefail
    export LC_ALL=C
    PATH=/usr/bin:/bin:/usr/sbin:/sbin
    local join_language
    join_language=$(join_language) || join_language=
    umask 022
    # 标准输入指向 /dev/null，重新验证密码和手动确认都从终端读。演练用临时文件代替。
    local tty=/dev/tty
    root='' home=${HOME:-} keeper='' reporter='' work=''
    case ${HIVE_JOIN_DRYRUN:-0} in
        1)
            root=${HIVE_JOIN_ROOT:-}
            [[ $root == /* && $root != / && -d $root/mock && -d $root/home ]] ||
                die "演练需要单独准备测试文件夹。" "Set up a separate test folder for practice mode."
            home=$root/home
            tty=$root/confirm
            say "演练模式，只使用临时目录和假命令。" "Practice mode uses a temporary folder and simulated commands."
            ;;
        0) [[ -z ${HIVE_JOIN_ROOT:-} && $home == /* ]] || die "请检查主目录和演练设置。" "Check the home folder and practice settings." ;;
        *) die "演练设置有误，请检查后重试。" "Check the practice settings and try again." ;;
    esac
    cli="$root/usr/local/bin/tailscale"
    # 只把中文提示和密码交互送到终端。失败时保留本次排查记录。
    diagnostic=$(mktemp "$home/.hive-join.XXXXXXXX" 2>/dev/null) || die "无法保存安装记录，请检查个人文件夹能否写入。" "The installation log could not be saved. Check that your home folder is writable."
    trap cleanup EXIT
    exec 2>>"$diagnostic"
    parse_args "$@"
    preflight
    trap 'exit 1' HUP INT TERM
    work=$(mktemp -d "$root/tmp/hive-join.XXXXXXXX") || die "无法建立临时目录，请检查磁盘空间。" "A temporary folder could not be created. Check the free space on this computer."
    say "如需密码，请输入这台 Mac 的开机密码并按回车。输入时屏幕不会显示字符。输错会出现一行英文，再输一次就行。" "If asked, enter the login password for this Mac and press Return. Nothing appears as you type. If the password is incorrect, try again."
    verify_admin || exit 1
    repeat_every 45 run sudo -n -v >&2 & keeper=$!
    install_tailscale >&2
    say "正在加入网络……" "Joining the network…"
    repeat_every 15 phase_status 加入网络 "$SECONDS" "joining the network" & reporter=$!
    join_network
    stop_timer "$reporter"
    reporter=''
    unset authkey
    say "正在打开远程登录……" "Turning on Remote Login…"
    enable_remote
    authorize
    # 工蜂多半没人看着，睡着了就派不了活。没设成也照样算加入。
    if admin pmset -c sleep 0 >/dev/null; then
        say "插着电（笔记本别合盖子），这台 Mac 就不会睡着，屏幕照样会关。" "Keep it plugged in with the lid open, and this Mac won't sleep. The screen still turns off."
    fi
    say "准备好了。回主力电脑看进度就行，这个窗口可以关了。" "Ready. Check the progress on your main computer. You can close this window."
    # 供自动验收读取，终端里只显示上面的中文提示。
    if [[ ! -t 1 ]]; then say "HIVE-JOIN-OK name=$name"; fi
}

if [[ ${BASH_SOURCE[0]:-} == "$0" || -z ${BASH_SOURCE[0]:-} ]]; then
    set +x
    main "$@" </dev/null
fi
