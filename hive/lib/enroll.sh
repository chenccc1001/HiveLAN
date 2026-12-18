# 蜂王初始化、邀请、认领和维护。由 bin/hive 加载。

_enroll_name() {
    valid_name "${1:-}" || die "工蜂名用 1 到 16 个小写字母、数字或短横线，开头不能是短横线。"
}

_enroll_key() {
    local key=$1 comment=$2 public
    if [ ! -e "$key" ]; then
        [ ! -e "$key.pub" ] || die "只剩 $comment 公钥，请先找回原来的私钥。"
        ssh-keygen -q -t ed25519 -N '' -C "$comment" -f "$key" </dev/null ||
            die "生成 $comment 钥匙失败。"
    fi
    chmod 600 "$key" || die "设置 $comment 钥匙权限失败。"
    if [ ! -f "$key.pub" ]; then
        public=$(ssh-keygen -y -P '' -f "$key") || die "无法读取 $comment 私钥。"
        printf '%s %s\n' "${public% "$comment"}" "$comment" >"$key.pub" ||
            die "恢复 $comment 公钥失败。"
    fi
}

cmd_init() (
    [ "$#" -eq 0 ] || die "准备主力机时不需要其他信息。"
    umask 077
    local home tmp raw=${HIVE_RAW_BASE:-} release=${HIVE_RELEASE_BASE:-} version=${HIVE_TS_VERSION:-}
    home=$(hive_home)
    [ ! -f "$home/role" ] || die "这里已经是工蜂，请回主力机说“继续设置”。"
    mkdir -p "$home" && chmod 700 "$home" &&
        mkdir -p "$home/keys" "$home/secrets" "$home/workers" ||
        die "创建蜂王目录失败，请检查写入权限。"
    _enroll_key "$home/keys/queen_ed25519" hive-queen

    # install.sh 可以在首次安装或升级时传入发布参数，未指定的沿用原值。
    if [ ! -f "$home/config" ] || [ -n "$raw$release$version" ]; then
        if [ -f "$home/config" ]; then load_config; fi
        tmp=$(mktemp "$home/config.XXXXXXXX") || die "创建蜂王配置失败。"
        printf 'HIVE_ROLE=queen\nHIVE_RAW_BASE=%s\nHIVE_RELEASE_BASE=%s\nHIVE_TS_VERSION=%s\n' \
            "$(shell_quote "${raw:-${HIVE_RAW_BASE:-https://example.invalid/raw}}")" \
            "$(shell_quote "${release:-${HIVE_RELEASE_BASE:-https://example.invalid/releases}}")" \
            "$(shell_quote "${version:-${HIVE_TS_VERSION:-0.0.0}}")" >"$tmp" &&
            mv -f "$tmp" "$home/config" ||
            die "写入蜂王配置失败。"
    fi
    _enroll_ssh_config "$home/ssh_config" "" || die "生成蜂王连接配置失败。"
    say "主力机已准备好。"
)

# curl 只从标准输入读凭据，禁用用户的 curlrc，避免调试日志泄露令牌。
_enroll_api() {
    local token=$1 endpoint=$2 reply
    local LC_ALL=C
    shift 2
    case $token in ''|*[!a-zA-Z0-9._-]*) die "粘贴的内容不对，请告诉我“重新授权”，再把完整的钥匙粘到弹窗里。" ;; esac
    reply=$(printf 'user = "%s:"\n' "$token" |
        curl -q -sS -w '\n%{http_code}' --connect-timeout 10 --max-time 30 --config - \
            "$@" "https://api.tailscale.com/api/v2/$endpoint" 2>>"$(hive_home)/download.log") || return 1
    case ${reply##*$'\n'} in
        2[0-9][0-9]) printf '%s\n' "${reply%$'\n'*}" ;;
        401) return 41 ;;
        403) return 43 ;;
        *) return 1 ;;
    esac
}

_enroll_api_error() {
    case $1 in
        41) die "主力机的钥匙无效或已过期，请重新授权。" ;;
        43) die "当前账号没有足够权限，请联系组网管理员。" ;;
        *) die "暂时连不上组网服务，请检查网络后重试。" ;;
    esac
}

cmd_token() (
    [ "$#" -le 1 ] || die "请只提供一串授权信息。"
    load_config
    local home token=${1:-} tmp
    home=$(hive_home)
    tmp=$(mktemp -d "$home/secrets/check.XXXXXXXX") || die "创建临时目录失败。"
    # Bash 3.2 在异常退出时会先释放 local 变量，注册时就固定清理路径。
    trap "rm -rf $(shell_quote "$tmp")" EXIT
    if [ "$token" = - ]; then
        token=''
        IFS= read -rs token || [ -n "$token" ] || die "没有读到授权信息。"
    elif [ "$#" -eq 0 ]; then
        if [ ! -t 0 ]; then IFS= read -rs -t 1 token || :; fi
        if [ -z "$token" ]; then
            if ! token=$(osascript -e 'text returned of (display dialog "请把刚生成的那串字符粘贴到这里，不要发到聊天里。" default answer "" with hidden answer)' 2>"$tmp/dialog"); then
                grep -Eq '[(]-128[)]|^-128$' "$tmp/dialog" && die "已停止，原来的设置没有改动。"
                die "弹窗没能打开，请在主力机上批准这次操作后重试。"
            fi
        fi
    fi
    token=${token#"${token%%[![:space:]]*}"}
    token=${token%"${token##*[![:space:]]}"}
    _enroll_api "$token" tailnet/-/devices >"$tmp/response" || _enroll_api_error "$?"
    json_get "$tmp/response" devices >/dev/null ||
        die "授权没有通过，请检查网络和刚粘贴的内容。原来的设置没有改动。"
    printf '%s\n' "$token" >"$tmp/token" && chmod 600 "$tmp/token" &&
        mv -f "$tmp/token" "$home/secrets/tailscale_api_token" ||
        die "没能保存授权信息，请检查主力机能否保存文件。"
    say "主力机准备好了。"
)

cmd_invite() (
    [ "$#" -eq 1 ] || die "请告诉我新电脑叫什么。"
    _enroll_name "$1"
    load_config
    local home token public response auth body raw repo cdn
    raw=${HIVE_RAW_BASE%/}
    repo=${raw#https://raw.githubusercontent.com/}
    [[ ${HIVE_JOIN_SHA256:-} =~ ^[0-9a-f]{64}$ && $repo =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+/[0-9a-f]{40}$ ]] ||
        die "缺少邀请所需的信息，请重新安装 HiveLAN。"
    cdn="https://cdn.jsdelivr.net/gh/${repo%/*}@${repo##*/}/hive/join.sh"
    home=$(hive_home)
    [ ! -e "$home/workers/$1.conf" ] || die "已经有工蜂 $1 了，请换个名字。"
    token=$(cat "$home/secrets/tailscale_api_token" 2>/dev/null) ||
        die "请先在主力机上完成授权。"
    orca_app >/dev/null || exit 1
    public=$(cat "$home/keys/queen_ed25519.pub") || die "读不到主力机的钥匙，请重新安装 HiveLAN。"
    response=$(mktemp "$home/secrets/invite.XXXXXXXX") || die "创建临时文件失败。"
    trap "rm -f $(shell_quote "$response")" EXIT
    body='{"capabilities":{"devices":{"create":{"reusable":false,"preauthorized":true,"ephemeral":false}}},"expirySeconds":3600}'
    _enroll_api "$token" tailnet/-/keys -X POST -H 'Content-Type: application/json' --data "$body" >"$response" ||
        _enroll_api_error "$?"
    auth=$(json_get "$response" key) && [ -n "$auth" ] || die "没能收到邀请，请检查主力机的授权。"
    say "请把下面这一整行复制到新电脑的“终端”，按回车。一小时内有效，只能用一次，请勿转发。"
    printf '( f=$(mktemp) || exit 1; trap %s EXIT; for u in %s %s %s; do if curl -qfsSL --proto "=https" --connect-timeout 10 --max-time 45 -o "$f" "$u" 2>/dev/null && h=$(shasum -a 256 <"$f") && [ "${h%%%% *}" = %s ]; then /bin/bash "$f" --name %s --queen-key %s --authkey %s --ts-version %s --release-base %s; exit $?; fi; done; echo "邀请没下载好，请再粘贴一次。" >&2; exit 1 )\n' \
        "$(shell_quote 'rm -f "$f"')" "$(shell_quote "$cdn")" "$(shell_quote "https://gh-proxy.com/$raw/hive/join.sh")" \
        "$(shell_quote "$raw/hive/join.sh")" "$HIVE_JOIN_SHA256" "$1" "$(shell_quote "$public")" \
        "$(shell_quote "$auth")" "$(shell_quote "$HIVE_TS_VERSION")" "$(shell_quote "$HIVE_RELEASE_BASE")"
)

# 只查 Peer，不查 Self。设备名、地址来自网络，写入可执行配置前逐项校验。
_enroll_find_peer() {
    local file=$1 prefix="hive-$2--" peers peer device hex decoded address
    local LC_ALL=C pattern='^([0-9a-f]{2}){1,20}$'
    HOST=''
    # 只有蜂王时 Peer 为 null，plutil 无法按 raw 读取，继续等新电脑上线。
    peers=$(json_get "$file" Peer) || return 1
    while IFS= read -r peer; do
        case $peer in ''|*[!A-Za-z0-9:_-]*) continue ;; esac
        device=$(json_get "$file" "Peer.$peer.HostName") || continue
        case $device in "$prefix"*) ;; *) continue ;; esac
        [ "$(json_get "$file" "Peer.$peer.Online")" = true ] || continue
        hex=${device#"$prefix"}
        [[ $hex =~ $pattern ]] || continue
        decoded=$(printf '%s' "$hex" | xxd -r -p) || die "无法解出工蜂登录名。"
        [ "${#decoded}" -eq "$((${#hex} / 2))" ] || die "工蜂登录名里有无效字符。"
        case $decoded in ''|-*|*[!A-Za-z0-9_.-]*) die "工蜂登录名含有不支持的字符。" ;; esac
        address=$(json_get "$file" "Peer.$peer.TailscaleIPs.0") || continue
        case $address in ''|-*|*[!A-Za-z0-9.:-]*) die "工蜂的网络地址无效。" ;; esac
        [ -z "$HOST" ] || die "有多台在线电脑叫 $2，请先在 Tailscale 里核对设备名。"
        PEER_DEVICE=$device
        HOST=$address
        USER=$decoded
    done <<< "$peers"
    [ -n "$HOST" ]
}

_enroll_wait() {
    local cli deadline
    cli=$(tailscale_cli) || exit 1
    deadline=$((SECONDS + 180))
    say "正在等工蜂 $1 上线，最多等三分钟。请在新电脑上完成入网。"
    while :; do
        TAILSCALE_BE_CLI=1 "$cli" status --json >"$2" 2>>"$(hive_home)/connection.log" || die "读取设备失败，请检查 Tailscale 是否已登录。"
        _enroll_find_peer "$2" "$1" && return 0
        [ "$SECONDS" -lt "$deadline" ] || die "还没找到 $1，请确认新电脑显示“准备好了”，再告诉我“好了”。"
        sleep 3 || exit 1
    done
}

_enroll_write_conf() {
    printf 'HOST=%s\nUSER=%s\nOS=%s\nARCH=%s\nADDED=%s\n' "$HOST" "$USER" "$OS" "$ARCH" "$ADDED" >"$1"
}

# 在子进程中读各台工蜂的配置，避免覆盖调用方的 HOST 和 USER。
_enroll_hosts() (
    local home conf name base='~/.hive'
    local HOST USER OS ARCH ADDED
    home=$(hive_home)
    [ "$home" = "$HOME/.hive" ] || base=$home
    for conf in "$home"/workers/*.conf; do
        [ -f "$conf" ] || continue
        name=${conf##*/}
        name=${name%.conf}
        worker_conf "$name"
        cat <<HOST_BLOCK || exit 1
Host hive-$name
  HostName $HOST
  User $USER
  IdentityFile "$base/keys/queen_ed25519"
  IdentitiesOnly yes
  StrictHostKeyChecking accept-new
  UserKnownHostsFile "$base/known_hosts"
  ServerAliveInterval 30
  ConnectTimeout 10

HOST_BLOCK
    done
)

_enroll_ssh_config() {
    local tmp
    tmp=$(mktemp "$1.XXXXXXXX") || return 1
    _enroll_hosts >"$tmp" && mv -f "$tmp" "$1" && return 0
    rm -f "$tmp"
    return 1
}

_enroll_copy() (
    set -o pipefail
    local script lock
    lock="$(hive_home)/update-$1.lock"
    hive_lock "$lock" || return 1
    trap "hive_unlock $(shell_quote "$lock")" EXIT
    script="$(declare -f hive_stage)"'
        [ "$(cat "$HOME/.hive/role")" = worker ] && hive_stage "$HOME/.hive"'
    COPYFILE_DISABLE=1 tar -C "$HIVE_ROOT" -cf - bin/hive lib VERSION |
        hive_ssh_stdin "$1" "/bin/bash -c $(shell_quote "$script")"
)

# 远端内容只按三段十进制版本号比较，不作为 shell 表达式执行。
_enroll_sync() (
    local name=$1 current remote i pattern='^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$'
    local -a queen worker
    current=$(cat "$HIVE_ROOT/VERSION") && [[ $current =~ $pattern ]] || return 1
    remote=$(hive_ssh "$name" '
        cd "$HOME/.hive" && [ "$(cat role)" = worker ] || exit 1
        if [ -s VERSION ]; then cat VERSION; fi
    ') || return 1
    if [ -z "$remote" ]; then
        _enroll_copy "$name" || return 2
        return 0
    fi
    [[ $remote =~ $pattern ]] || return 1
    IFS=. read -r -a queen <<< "$current"
    IFS=. read -r -a worker <<< "$remote"
    for i in 0 1 2; do
        (( 10#${queen[i]} < 10#${worker[i]} )) && return 0
        if (( 10#${queen[i]} > 10#${worker[i]} )); then
            _enroll_copy "$name" || return 1
            return 0
        fi
    done
    return 0
)

# 在第一次调用工蜂协议前完成检查。失败保留现有程序，仍尝试原操作。
_enroll_auto_update() {
    local log rc
    [ -f "$(hive_home)/workers/$1.conf" ] || return 0
    log="$(hive_home)/connection.log"
    _enroll_sync "$1" >>"$log" 2>&1 && return 0
    rc=$?
    printf '%s 工蜂 %s 自动更新未完成。\n' "$(now_iso)" "$1" >>"$log"
    # 首次安装失败时还没有可用的工蜂程序。
    [ "$rc" != 2 ] || [ "${2:-}" != add ]
}

# 这段函数只在工蜂的 bash 中执行。加入时已经写入蜂王公钥。
_enroll_remote_keys() {
    set -u
    umask 077
    local action=$1 home="$HOME/.hive" keys="$HOME/.ssh/authorized_keys" backup tmp
    [ -n "$HOME" ] && [ ! -L "$home" ] && [ ! -e "$home/config" ] &&
        [ ! -L "$keys" ] || return 1
    if [ "$action" = add ]; then
        mkdir -p "$home" && chmod 700 "$home" && printf 'worker\n' >"$home/role"
        return
    fi
    [ "$action" = remove ] && [ "$(cat "$home/role")" = worker ] || return 1
    if [ -f "$keys" ]; then
        backup=$(mktemp "$keys.hive-bak-$(date '+%Y%m%d-%H%M%S').XXXXXXXX") &&
            cp "$keys" "$backup" || return 1
    fi
    tmp=$(mktemp "$keys.XXXXXXXX") || return 1
    if [ -f "$keys" ]; then
        awk '
            NF >= 3 && $1 !~ /^#/ && $(NF-2) == "ssh-ed25519" {
                if ($NF == "hive-queen") next
            }
            { print }
        ' "$keys" >"$tmp" || { rm -f "$tmp"; return 1; }
    fi
    chmod 600 "$tmp" && mv -f "$tmp" "$keys" || { rm -f "$tmp"; return 1; }
    rm -rf "$home"
}

_enroll_keys() {
    local script
    script="$(declare -f _enroll_remote_keys)
_enroll_remote_keys \"\$@\""
    script="bash -c $(shell_quote "$script") hive $2"
    hive_ssh "$1" "$script"
}

# 用刚认领的完整设备名查 API。重名时不猜，交给用户在管理后台核对。
_enroll_disable_expiry() (
    local device=$1 file=$2 token count i id=
    token=$(cat "$(hive_home)/secrets/tailscale_api_token" 2>/dev/null) || return 1
    _enroll_api "$token" tailnet/-/devices >"$file" || return 1
    count=$(json_get "$file" devices) && [[ $count =~ ^[0-9]+$ ]] || return 1
    for ((i=0; i<count; i++)); do
        [ "$(json_get "$file" "devices.$i.hostname")" = "$device" ] || continue
        [ -z "$id" ] || return 1
        id=$(json_get "$file" "devices.$i.nodeId") && [ -n "$id" ] ||
            id=$(json_get "$file" "devices.$i.id") || return 1
        [[ $id =~ ^[a-zA-Z0-9_-]+$ ]] || return 1
    done
    [ -n "$id" ] || return 1
    _enroll_api "$token" "device/$id/key" -X POST -H 'Content-Type: application/json' \
        --data '{"keyExpiryDisabled":true}' >/dev/null
)

cmd_add() (
    [ "$#" -eq 1 ] || die "请告诉我要连接哪台电脑。"
    _enroll_name "$1"
    local lock="$(hive_home)/add-$1.lock"
    hive_lock "$lock" || die "正在连接工蜂 $1，请稍等。"
    trap "hive_unlock $(shell_quote "$lock")" EXIT
    progress "$1" "正在连接工蜂 $1。"
    _enroll_add "$1" || { progress "$1" "暂时没能添加工蜂 $1，请重试。"; exit 1; }
    progress "$1" "工蜂 $1 准备好了，正在检查 Codex 登录。"
)

_enroll_add() (
    _enroll_name "$1"
    load_config
    local home name=$1 tmp conf probe HOST USER OS ARCH ADDED old_host old_user PEER_DEVICE
    home=$(hive_home)
    conf="$home/workers/$name.conf"
    tmp=$(mktemp -d "$home/add.XXXXXXXX") || die "创建临时目录失败。"
    trap "rm -rf $(shell_quote "$tmp")" EXIT
    if [ -f "$conf" ]; then
        worker_conf "$name"
        old_host=$HOST
        old_user=$USER
    else
        ADDED=$(now_iso) || die "读取时间失败。"
    fi
    _enroll_wait "$name" "$tmp/status"
    if [ -f "$conf" ]; then
        [ "$old_host" = "$HOST" ] && [ "$old_user" = "$USER" ] ||
            die "同名工蜂的地址或登录名变了，请先核对原设备。"
    else
        # 初次连接前先写别名。探测失败时撤回，避免把没连上的设备留在列表中。
        OS=unknown
        ARCH=unknown
        _enroll_write_conf "$tmp/conf" && mv "$tmp/conf" "$conf" || die "写入工蜂配置失败。"
        trap "rm -f $(shell_quote "$conf"); _enroll_ssh_config $(shell_quote "$home/ssh_config") ''; rm -rf $(shell_quote "$tmp")" EXIT
    fi
    _enroll_ssh_config "$home/ssh_config" "" || die "生成蜂王连接配置失败。"
    say "已找到 ${name}，正在检查远程登录。"
    probe=$(hive_ssh "$name" 'uname -s && uname -m') ||
        die "还没连上工蜂 ${name}。请确认它没睡眠，并已打开“远程登录”，然后说“重试”。"
    case $probe in *$'\n'*) ;; *) die "工蜂没有返回完整的系统信息。" ;; esac
    OS=$(printf '%s\n' "${probe%%$'\n'*}" | tr '[:upper:]' '[:lower:]')
    ARCH=${probe#*$'\n'}
    case $OS in ''|*[!a-z0-9_-]*) die "无法识别工蜂系统。" ;; esac
    case $ARCH in ''|*[!A-Za-z0-9_-]*) die "无法识别工蜂处理器。" ;; esac
    _enroll_write_conf "$tmp/conf" && mv -f "$tmp/conf" "$conf" || die "保存工蜂资料失败。"
    _enroll_keys "$name" add || die "工蜂 $name 还没准备好，请确认它没睡眠，然后说“重试”。"
    trap "rm -rf $(shell_quote "$tmp")" EXIT
    _enroll_auto_update "$name" add || die "工蜂 $name 还没准备好，请确认它没睡眠，然后说“重试”。"
    agents_install "$name" || {
        [ "$?" != 2 ] || exit 1
        die "工蜂 $name 还没准备好，请检查两台电脑的网络，再告诉我“重试”。"
    }
    _enroll_disable_expiry "$PEER_DEVICE" "$tmp/devices" ||
        warn "工蜂 $name 已连上，以后可能需要重新连接。"
    say "工蜂 $name 准备好了，正在检查 Codex 登录。"
)

_enroll_show() {
    local mode=$1 name=$2 HOST USER OS ARCH ADDED result login probe='true'
    worker_conf "$name"
    if [ "$mode" = status ]; then
        probe='uptime'
    fi
    if ! result=$(hive_ssh "$name" "$probe" 2>/dev/null); then
        say "$name  离线或无法连接  $OS/$ARCH"
        return 0
    fi
    if [ "$mode" = status ]; then _enroll_auto_update "$name"; fi
    login=$(agents_status "$name") || login=
    case "$login" in
        logged_in) login=已登录 ;;
        not_logged_in) login=未登录 ;;
        not_installed) login=未安装 ;;
        *) login=状态未知 ;;
    esac
    say "$name  在线  $OS/$ARCH  Codex $login"
    if [ "$mode" = status ]; then
        say "负载  $result"
    fi
}

_enroll_list() {
    local conf name found=0
    load_config
    for conf in "$(hive_home)"/workers/*.conf; do
        [ -f "$conf" ] || continue
        name=${conf##*/}
        _enroll_show "$1" "${name%.conf}"
        found=1
    done
    if [ "$found" = 0 ]; then say "还没有工蜂，请告诉我“再接入一台电脑”。"; fi
}

cmd_list() {
    [ "$#" -eq 0 ] || die "查看全部工蜂时不用指定名字。"
    _enroll_list list
}

cmd_status() {
    case $# in
        0) _enroll_list status ;;
        1) load_config; _enroll_show status "$1" ;;
        *) die "请一次只指定一台工蜂，或查看全部。" ;;
    esac
}

cmd_remove() {
    local home name force=no HOST USER OS ARCH ADDED
    if [ "${1:-}" = --force ]; then force=yes; shift; fi
    name=${1:-}
    if [ "$#" -eq 2 ] && [ "$2" = --force ]; then
        force=yes
    elif [ "$#" -ne 1 ]; then
        die "请告诉我要移除哪台工蜂。"
    fi
    load_config
    worker_conf "$name"
    home=$(hive_home)
    if ! _enroll_keys "$name" remove; then
        [ "$force" = yes ] ||
            die "工蜂 $name 离线或清理失败。本机记录已保留，如需只删本机记录，请告诉我“只在主力机移除 $name”。"
        warn "没能确认远程清理。$name 可能仍允许蜂王连接，请在这台电脑上清理连接设置，并从 Tailscale 中移除它。"
    fi
    rm -f "$home/workers/$name.conf" || die "删除本机工蜂记录失败。"
    _enroll_ssh_config "$home/ssh_config" "" || die "更新蜂王连接配置失败，请告诉我“重新设置主力机”。"
    say "已从蜂王移除 ${name}，保留工蜂的 ~/hive/ 项目目录。"
}

cmd_update() {
    [ "$#" -eq 0 ] || die "更新全部工蜂时不用指定名字。"
    load_config
    local name conf failed=0
    for conf in "$(hive_home)"/workers/*.conf; do
        [ -f "$conf" ] || continue
        name=${conf##*/}
        name=${name%.conf}
        if _enroll_copy "$name"; then
            say "已更新工蜂 ${name}。"
        else
            warn "更新 $name 失败，请检查连接。"
            failed=1
        fi
    done
    [ "$failed" = 0 ] || die "部分工蜂未更新，请在它们上线后告诉我“重新更新工蜂”。"
}
