# shellcheck shell=bash
# 蜂王初始化、邀请、认领和维护。由 bin/hive 加载。

# Include 放在最前面，同名会盖过本人原来的 Host。只看写明的别名，Host * 仍作默认设置。
_enroll_taken() {
    local bom=$'\357\273\277'
    LC_ALL=C grep -Eiq "^($bom)?[[:space:]]*Host[[:space:]=]+([^#]*[[:space:]])?\"?$1\"?([[:space:]#]|$)" "$HOME/.ssh/config" 2>/dev/null
}

_enroll_name() {
    valid_name "${1:-}" || die "工蜂名用 1 到 16 个小写字母、数字或短横线，开头不能是短横线。"
    if _enroll_taken "hive-$1"; then
        die "原来的远程登录设置里已经有 hive-$1 了，请给工蜂换个名字。"
    fi
    if [[ $1 = *-[0-9]* ]] && [ "$(_orca_alias "${1%-*}")" = "hive-$1" ]; then
        die "这个名字已经被工蜂 ${1%-*} 用来连接 Orca，请换个名字。"
    fi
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
    [ "$#" -eq 0 ] || die "准备主力电脑时不需要其他信息。"
    umask 077
    local home tmp raw=${HIVE_RAW_BASE:-} release=${HIVE_RELEASE_BASE:-} version=${HIVE_TS_VERSION:-}
    home=$(hive_home)
    [ ! -f "$home/role" ] || die '这里已经是工蜂，请回主力电脑说“继续设置”。'
    mkdir -p "$home" && chmod 700 "$home" &&
        mkdir -p "$home/keys" "$home/secrets" "$home/workers" ||
        die "创建蜂王目录失败，请检查写入权限。"
    _enroll_key "$home/keys/queen_ed25519" hive-queen

    # 用环境变量更新部分发布参数时，其余参数沿用原值。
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
    _enroll_ssh_config "$home/ssh_config" || die "生成蜂王连接配置失败。"
    say "主力电脑已准备好。"
)

# curl 只从标准输入读凭据，禁用用户的 curlrc，避免调试日志泄露令牌。
# 有些 Windows 杀毒软件会换掉网站的证书，查不了吊销就连不上，所以不查。Mac 上这个选项不起作用。
_enroll_api() {
    local token=$1 endpoint=$2 reply
    local LC_ALL=C
    shift 2
    case $token in ''|*[!a-zA-Z0-9._-]*) die '粘贴的内容不对，请告诉我“重新授权”，再把完整的钥匙粘到弹窗里。' ;; esac
    reply=$(printf 'user = "%s:"\n' "$token" |
        curl -q -sS --ssl-no-revoke -w '\n%{http_code}' --connect-timeout 10 --max-time 30 --config - \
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
        41) die "主力电脑的钥匙无效或已过期，请重新授权。" ;;
        43) die "这个 Tailscale 账号没有权限做这一步。请换成主力电脑 Tailscale 登录的那个账号。" ;;
        *) die "暂时连不上 Tailscale 网站，请检查网络后重试。" ;;
    esac
}

# 钥匙是另一个账号的话，工蜂会加进别的网络，这边永远等不到它。
_enroll_same_account() {
    local self
    _enroll_api "$1" tailnet/-/devices >"$2" || _enroll_api_error "$?"
    json_get "$2" devices >/dev/null || die "授权没有通过，请检查网络后重试。原来的设置没有改动。"
    self=$(TAILSCALE_BE_CLI=1 "$(tailscale_cli 2>/dev/null)" status --json 2>/dev/null | json_get - Self.TailscaleIPs.0) || self=
    [ -z "$self" ] || grep -Fq "\"$self\"" "$2" ||
        die "这把钥匙看不到主力电脑，多半属于另一个 Tailscale 账号。请重新授权，在浏览器里换成主力电脑 Tailscale 登录的那个账号，再生成一把。原来的设置没有改动。"
}

cmd_token() (
    [ "$#" -le 1 ] || die "请只提供一串授权信息。"
    load_config
    local home token=${1:-} tmp
    home=$(hive_home)
    tmp=$(mktemp -d "$home/secrets/check.XXXXXXXX") || die "创建临时目录失败。"
    hive_on_exit rm -rf "$tmp"
    if [ "$token" = - ]; then
        token=''
        IFS= read -rs token || [ -n "$token" ] || die "没有读到授权信息。"
    elif [ "$#" -eq 0 ]; then
        if [ ! -t 0 ]; then IFS= read -rs -t 1 token || :; fi
        if [ -z "$token" ]; then
            token=$(hive_ask_secret "$(hive_text "请先点一下下面的框，再把刚生成的管理钥匙粘贴进去，不要发到聊天里。" \
                "Click the box below and paste the key you just created. Keep it out of the chat.")")
            case $? in
                0) ;;
                1) die "还没收到钥匙。想接着来，请说‘继续’。" ;;
                *) die "弹窗没能打开，请在主力电脑上批准这次操作后重试。" ;;
            esac
        fi
    fi
    token=${token#"${token%%[![:space:]]*}"}
    token=${token%"${token##*[![:space:]]}"}
    _enroll_same_account "$token" "$tmp/response"
    printf '%s\n' "$token" >"$tmp/token" && chmod 600 "$tmp/token" &&
        mv -f "$tmp/token" "$home/secrets/tailscale_api_token" ||
        die "没能保存授权信息，请检查主力电脑能否保存文件。"
    say "主力电脑准备好了。"
)

cmd_invite() (
    local arg fresh=no system=mac
    for arg in "${@:2}"; do
        case $arg in --new) fresh=yes ;; --windows) system=windows ;; *) die "请告诉我新电脑叫什么。" ;; esac
    done
    [ "$#" -ge 1 ] || die "请告诉我新电脑叫什么。"
    _enroll_name "$1"
    load_config
    local home cache expires now sha line='' text
    home=$(hive_home)
    # 刚找到、还没连上的电脑也有记录，那不算重名。本人可能还要再粘贴一次。
    if [ -e "$home/workers/$1.conf" ] && ! grep -Fqx ARCH=unknown "$home/workers/$1.conf"; then
        die "已经有工蜂 $1" '了，请换个名字。要是同一台电脑重装过系统，请先告诉我“只在主力电脑移除' "$1"'”，再重新接入。'
    fi
    orca_resources >/dev/null || exit 1
    cache="$home/secrets/invite-$1"
    [ "$system" = mac ] || cache="$cache-windows"
    now=$(date +%s) || die "读不到时间，请重试。"
    # 只把保存的邀请当作一行文字。再次复制不延长原来的一小时。
    # 加入失败后，一次性的钥匙可能已经用掉，--new 不看旧邀请，直接换一条。
    # 更新过 HiveLAN，旧邀请里还是老脚本，也换一条。
    [ "$system" = mac ] && sha=${HIVE_JOIN_SHA256:-} || sha=${HIVE_JOIN_PS1_SHA256:-}
    if [ "$fresh" = no ] && [ -s "$cache" ]; then
        {
            IFS= read -r expires && [[ $expires =~ ^[1-9][0-9]{9}$ ]] &&
                (( now < expires && expires <= now + 3600 )) && IFS= read -r line && [[ $line = *"$sha"* ]]
        } <"$cache" || line=''
    fi
    if [ -z "$line" ]; then
        line=$(_enroll_make_invite "$1" "$system") || exit 1
        _enroll_write_invite "$cache" "$((now + 3600))"$'\n'"$line"$'\n' || die "暂时存不下邀请，请重试。"
    fi
    say '邀请从首次生成起一小时内有效，只能用一次，别发给别人。'
    local title copy save file folder choice=save rc=0
    title=$(hive_text "工蜂 $1 的邀请" "Invitation for worker computer $1")
    copy=$(hive_text 复制邀请 'Copy invitation')
    save=$(hive_text 存成文件 'Save as a file')
    text=$(hive_text '点“存成文件”，会打开一个文件夹，里面的“'"$title"'”就是。用 U 盘，或者你平时传文件的办法，把它拿到另一台电脑，打开，全选、复制。' \
        'Click Save as a file and a folder opens. Take the file named “'"$title"'” to the other computer on a USB drive, or however you usually move files. Open it there, select everything, and copy it.')
    if [ "$system" = windows ]; then
        text="$text"$'\n\n'$(hive_text '再点“开始”，搜 PowerShell，打开“Windows PowerShell”，按 Ctrl+V 粘贴，按回车。' \
            'Then click Start, search for PowerShell, and open Windows PowerShell. Press Ctrl+V to paste, then press Enter.')
    else
        text="$text"$'\n\n'$(hive_text '再按 ⌘ 空格，搜“终端”并打开，按 ⌘V 粘贴，按回车。' \
            'Then press Command-Space, search for Terminal, and open it. Press Command-V to paste, then press Return.')
    fi
    # 只有两台 Mac 之间才可能互相粘贴
    if [ "$system" = windows ] || hive_on_windows; then
        say "邀请窗口只能选‘${save}’。"
        hive_dialog "$title" "$save" "$text" || rc=$?
    else
        say "邀请窗口可以选‘${save}’或‘${copy}’。"
        hive_dialog "$title" "$copy" "$(hive_text '两台 Mac 登录的是同一个 Apple 账户：先去另一台打开“终端”（按 ⌘ 空格搜），再回来点“复制邀请”，两分钟内过去按 ⌘V 粘贴，按回车。' \
            'Both Macs use the same Apple Account: open Terminal on the other Mac first (press Command-Space to search). Then come back, click Copy invitation, and within two minutes press Command-V over there, then Return.')"$'\n\n'"$(hive_text '不是同一个账户，或者粘贴不出来：' 'Different accounts, or nothing pastes: ')$text" "$save" || rc=$?
        [ "$rc" != 0 ] || choice=copy
    fi
    if [ "$rc" = 1 ]; then
        die '邀请窗口关掉了。还没把邀请带过去，就说“继续”，会再弹一次。已经带过去了，等那台显示“准备好了”再说“继续”。'
    elif [ "$rc" = 2 ]; then
        say '弹窗没能打开。请把下面一整行单独发给本人。'
    elif [ "$choice" = copy ]; then
        hive_copy "$line" || die "没能复制邀请。请说‘继续’，再选‘${save}’。"
        say "邀请已复制。"
    else
        file=$(_enroll_invite_file "$1") folder=${file%/*}
        (umask 077; mkdir -p "$folder") && _enroll_write_invite "$file" "$line" || die '暂时存不下邀请，请检查磁盘空间，再说“继续”。'
        if hive_open_folder "$folder"; then
            say "邀请存成了文件‘${file##*/}’，就在打开的文件夹里。"
        else
            say "邀请存成了文件‘${file##*/}’。文件夹没能打开，请到个人文件夹里的‘${folder##*/}’找它。"
        fi
    fi
    say "$line"
)

# 带去另一台电脑的邀请文件，单独放一个文件夹，打开就看得见。接好以后就删掉。
_enroll_invite_file() { printf '%s/%s.txt\n' "$HOME" "$(hive_text "工蜂的邀请/工蜂 $1 的邀请" "Worker invitations/Invitation for worker computer $1")"; }

# 磁盘满了，Bash 3.2 写到一半也可能报成功，改名前核对一遍。
_enroll_write_invite() (
    local tmp
    tmp=$(mktemp "${1%/*}/.invite.XXXXXXXX") || exit 1
    hive_on_exit rm -f "$tmp"
    printf %s "$2" >"$tmp" && printf %s "$2" | cmp -s - "$tmp" && mv -f "$tmp" "$1"
)

_enroll_make_invite() (
    local home token public response auth body raw repo cdn file=join.sh sha=${HIVE_JOIN_SHA256:-}
    [ "$2" = mac ] || { file=join.ps1; sha=${HIVE_JOIN_PS1_SHA256:-}; }
    raw=${HIVE_RAW_BASE%/}
    repo=${raw#https://raw.githubusercontent.com/}
    [[ $sha =~ ^[0-9a-f]{64}$ && $repo =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+/[0-9a-f]{40}$ ]] ||
        die "缺少邀请所需的信息，请重新安装 HiveLAN。"
    cdn="https://cdn.jsdelivr.net/gh/${repo%/*}@${repo##*/}/hive/$file"
    home=$(hive_home)
    token=$(cat "$home/secrets/tailscale_api_token" 2>/dev/null) ||
        die "请先在主力电脑上完成授权。"
    public=$(cat "$home/keys/queen_ed25519.pub") || die "读不到主力电脑的钥匙，请重新安装 HiveLAN。"
    response=$(mktemp "$home/secrets/invite.XXXXXXXX") || die "创建临时文件失败。"
    hive_on_exit rm -f "$response"
    # 授权以后主力电脑可能换过 Tailscale 账号
    _enroll_same_account "$token" "$response"
    body='{"capabilities":{"devices":{"create":{"reusable":false,"preauthorized":true,"ephemeral":false}}},"expirySeconds":3600}'
    _enroll_api "$token" tailnet/-/keys -X POST -H 'Content-Type: application/json' --data "$body" >"$response" ||
        _enroll_api_error "$?"
    auth=$(json_get "$response" key) && [ -n "$auth" ] || die "没能收到邀请，请检查主力电脑的授权。"
    # 这两句在另一台电脑上显示，粘贴时才读那台电脑的语言。
    # PowerShell 5.1 也会把弯引号当成代码里的引号。
    local preparing='正在准备连接，请别关窗口。' preparing_en='Getting ready. Keep this window open.'
    local failed='邀请没下载好。检查网络，再粘贴一次。' failed_en='Download failed. Check your connection and paste again.'
    if [ "$2" = windows ]; then
        # 在 PowerShell 5.1 和 7 里都能直接粘贴。下得完整不完整都只看摘要。
        # 实测按 Ctrl+V 时，后面偶尔会多出“6;47;22;0;8;1_”，接好了还报一片红字。末尾的 # 让它不起作用。
        printf "& { \$zh=!\$PSUICulture -or \$PSUICulture -like 'zh*'; if (\$zh) { '%s' } else { '%s' }; \$f=\"\$env:TEMP\\hive-join.ps1\"; foreach (\$u in '%s','%s','%s') { curl.exe -qfsL --ssl-no-revoke --connect-timeout 10 --max-time 20 -o \$f \$u; if ((Get-FileHash \$f -Algorithm SHA256 -ea 0).Hash -eq '%s') { powershell.exe -NoProfile -ExecutionPolicy Bypass -File \$f -Name '%s' -QueenKey '%s' -AuthKey '%s'; [IO.File]::Delete(\$f); return } }; if (\$zh) { '%s' } else { '%s' } } #\n" \
            "$preparing" "$preparing_en" "$cdn" "https://gh-proxy.com/$raw/hive/$file" "$raw/hive/$file" \
            "$sha" "$1" "$public" "$auth" "$failed" "$failed_en"
        return
    fi
    printf '( ui=$(defaults read -g AppleLanguages 2>/dev/null | sed -n "2p"); message() { case "$ui" in ""|*zh*) echo "$1";; *) echo "$2";; esac; }; message "%s" "%s"; f=$(mktemp) || exit 1; trap %s EXIT; for u in %s %s %s; do if curl -qfsSL --proto "=https" --connect-timeout 10 --max-time 20 -o "$f" "$u" 2>/dev/null && h=$(shasum -a 256 <"$f") && [ "${h%%%% *}" = %s ]; then /bin/bash "$f" --name %s --queen-key %s --authkey %s --ts-version %s --release-base %s; exit $?; fi; done; message "%s" "%s" >&2; exit 1 )\n' \
        "$preparing" "$preparing_en" "$(shell_quote 'rm -f "$f"')" "$(shell_quote "$cdn")" "$(shell_quote "https://gh-proxy.com/$raw/hive/join.sh")" \
        "$(shell_quote "$raw/hive/join.sh")" "$HIVE_JOIN_SHA256" "$1" "$(shell_quote "$public")" \
        "$(shell_quote "$auth")" "$(shell_quote "$HIVE_TS_VERSION")" "$(shell_quote "$HIVE_RELEASE_BASE")" "$failed" "$failed_en"
)

# 只查 Peer，不查 Self。设备名、地址来自网络，写入可执行配置前逐项校验。
_enroll_find_peer() {
    local file=$1 prefix="hive-$2--" peers peer device hex decoded address
    local LC_ALL=C pattern='^([0-9a-f]{2}){1,20}$'
    HOST='' SYSTEM=''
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
        SYSTEM=$(json_get "$file" "Peer.$peer.OS") || SYSTEM=''
        if [ "$SYSTEM" = windows ]; then
            # Windows 的账号名常有中文和空格，只拦系统本来就不许用的符号和会改变命令的字符。
            case $decoded in ''|-*|' '*|*' '|*[[:cntrl:]\"\'\`\$\\/:\;\|=,+*?\<\>@\[\]%#]*) die "工蜂登录名含有不支持的字符。" ;; esac
        else
            case $decoded in ''|-*|*[!A-Za-z0-9_.-]*) die "工蜂登录名含有不支持的字符。" ;; esac
        fi
        address=$(json_get "$file" "Peer.$peer.TailscaleIPs.0") || continue
        case $address in ''|-*|*[!A-Za-z0-9.:-]*) die "工蜂的网络地址无效。" ;; esac
        [ -z "$HOST" ] || die "有两台在线的电脑都叫工蜂 $2。请把不用的那台关机，或者在它的 Tailscale 里退出登录，再告诉我‘重试’。"
        PEER_DEVICE=$device
        HOST=$address
        USER=$decoded
    done <<< "$peers"
    [ -n "$HOST" ]
}

# 主力电脑自己的 Tailscale 断开时，status 照样成功，只是看不到别人。- 表示从标准输入读。
_enroll_tailnet_off() {
    [ "$(json_get "$1" BackendState)" != Running ]
}

# 连不上工蜂时，先看是不是主力电脑自己的事
_enroll_reach() {
    local peers
    # 应用退出后，这条命令直接失败，不会给出状态
    if ! peers=$(TAILSCALE_BE_CLI=1 hive_before "$((SECONDS + 10))" "$(tailscale_cli 2>/dev/null)" status --json 2>/dev/null) ||
        _enroll_tailnet_off - <<<"$peers"; then
        echo off
    elif [[ $peers != *"\"$1\""* ]]; then
        echo missing
    else
        echo asleep
    fi
}

_enroll_unreachable() {
    local HOST USER OS ARCH ADDED
    worker_conf "$1"
    case $(_enroll_reach "$HOST") in
        off) die '主力电脑的 Tailscale 没连上。请打开它，登录并连接，再告诉我“继续”。' ;;
        missing) die "主力电脑的 Tailscale 里没有工蜂 $1。请先看看登录的是不是原来的账号，好了告诉我‘继续’。${2:-}" ;;
    esac
    die "工蜂 $1 现在连不上。请看看那台电脑是不是睡着了、断网了，或者重启后停在登录画面。好了告诉我‘继续’。${2:-}"
}

_enroll_peer() {
    local cli
    cli=$(tailscale_cli) || exit 1
    TAILSCALE_BE_CLI=1 hive_before "$3" "$cli" status --json >"$2" 2>>"$(hive_home)/connection.log" || {
        (( SECONDS < $3 )) || exit 124
        die "读取设备失败，请检查 Tailscale 是否已登录。"
    }
    ! _enroll_tailnet_off "$2" || die '主力电脑的 Tailscale 没连上。请打开它，登录并连接，再告诉我“重试”。'
    _enroll_find_peer "$2" "$1"
}

_enroll_retry() {
    local left=$(($1 - SECONDS))
    (( left > 0 )) || exit 124
    (( left <= 3 )) || left=3
    sleep "$left" || exit 1
}

_enroll_wait() {
    # Windows 工蜂入网前可能还要安装 Git、Tailscale 和远程登录组件。
    local deadline=$((SECONDS + 1800))
    ! _enroll_peer "$1" "$2" "$deadline" || return 0
    say "正在等另一台电脑（工蜂 $1）粘贴邀请并上线，最多等 30 分钟。"
    while _enroll_retry "$deadline"; do
        ! _enroll_peer "$1" "$2" "$deadline" || return 0
    done
}

_enroll_probe() {
    local deadline=$((SECONDS + 900)) address=$HOST account=$USER
    say "已找到工蜂 $1，正在等它打开远程登录，最多等 15 分钟。"
    while (( SECONDS < deadline )); do
        if probe=$(hive_ssh "$1" 'uname -s && uname -m' "$deadline"); then return 0; fi
        # 工蜂可能刚上线，尚在等用户授权。重试前仍须是同一台。
        while :; do
            _enroll_retry "$deadline"
            _enroll_peer "$1" "$2" "$deadline" && break
        done
        [ "$HOST" = "$address" ] && [ "$USER" = "$account" ] ||
            die "同名工蜂的地址或登录名变了，请先核对原设备。"
    done
    exit 124
}

_enroll_write_conf() {
    printf 'HOST=%s\nUSER=%q\nOS=%s\nARCH=%s\nADDED=%s\n' "$HOST" "$USER" "$OS" "$ARCH" "$ADDED" >"$1"
}

_enroll_base() {
    local home
    home=$(hive_home)
    # shellcheck disable=SC2088 # ssh 和 Orca 会自己展开
    if [ "$home" = "$HOME/.hive" ]; then echo '~/.hive'; else printf '%s\n' "$home"; fi
}

# 工蜂在 Orca 里叫什么。那一行被删掉后，Orca 不会再收同一个名字，每删一次就往后排一个号。
_orca_alias() {
    local count
    count=$(grep -Fcx -- "$1" "$(hive_home)/retired" 2>/dev/null)
    if [ "${count:-0}" = 0 ]; then echo "hive-$1"; else echo "hive-$1-$((count + 1))"; fi
}

_orca_retire() {
    local home alias
    home=$(hive_home)
    # 本人可能已经有一台叫 a-2，重接 a 时就要跳过这个名字。
    while :; do
        printf '%s\n' "$1" >>"$home/retired" || return 1
        alias=$(_orca_alias "$1")
        [ -f "$home/workers/${alias#hive-}.conf" ] || _enroll_taken "$alias" || break
    done
}

_enroll_hosts() (
    local home base conf name user alias
    local HOST USER OS ARCH ADDED
    home=$(hive_home)
    base=$(_enroll_base)
    for conf in "$home"/workers/*.conf; do
        [ -f "$conf" ] || continue
        name=${conf##*/}
        name=${name%.conf}
        worker_conf "$name"
        user=$USER
        case $user in *' '*) user="\"$user\"" ;; esac
        # 后一个名字给 Orca 用
        alias=$(_orca_alias "$name")
        [ "$alias" = "hive-$name" ] || alias="hive-$name $alias"
        cat <<HOST_BLOCK || exit 1
Host $alias
  HostName $HOST
  User $user
  IdentityFile "$base/keys/queen_ed25519"
  IdentitiesOnly yes
  StrictHostKeyChecking accept-new
  UserKnownHostsFile "$base/known_hosts"
  ServerAliveInterval 30
  ConnectTimeout 10

HOST_BLOCK
    done
)

_enroll_ssh_config() (
    local tmp lock="$1.lock" deadline=$((SECONDS + 15))
    # 多台工蜂同时接入时，要一起锁住读取和写回，避免旧的列表覆盖新的。
    until hive_lock "$lock"; do
        (( SECONDS < deadline )) || return 1
        sleep 0.2
    done
    hive_on_exit hive_unlock "$lock"
    tmp=$(mktemp "$1.XXXXXXXX") || return 1
    _enroll_hosts >"$tmp" && mv -f "$tmp" "$1" || { rm -f "$tmp"; return 1; }
    # 第一次接入时，检查和写入 Include 也要在同一把锁里完成。
    [ "${2:-}" != include ] || _orca_include
)

_enroll_copy() (
    set -o pipefail
    local script lock expected reported
    expected=$(cat "$HIVE_ROOT/VERSION") || return 1
    lock="$(hive_home)/update-$1.lock"
    hive_lock "$lock" || return 1
    hive_on_exit hive_unlock "$lock"
    script="$(declare -f hive_on_exit hive_stage)"'
        cd "$HOME/.hive" && [ "$(cat role)" = worker ] || exit 1
        for marker in login/lock.d/[0-9]*; do
            if [ -f "$marker" ] && kill -0 "${marker##*/}" 2>/dev/null; then exit 1; fi
        done
        hive_stage "$HOME/.hive" "$1"'
    reported=$(COPYFILE_DISABLE=1 tar -C "$HIVE_ROOT" -cf - bin/hive lib VERSION |
        hive_ssh_stdin "$1" "/bin/bash -c $(shell_quote "$script") hive $(shell_quote "$expected")") &&
        [ "$reported" = "$expected" ]
)

# 远端内容只按三段十进制版本号比较，不作为 shell 表达式执行。
_enroll_version() {
    local name=$1 current remote i pattern='^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$'
    local -a queen worker
    current=$(cat "$HIVE_ROOT/VERSION") && [[ $current =~ $pattern ]] || return 1
    remote=$(hive_ssh "$name" '
        cd "$HOME/.hive" && [ "$(cat role)" = worker ] || exit 1
        if [ -s VERSION ]; then cat VERSION; fi
    ') || return 1
    if [ -z "$remote" ]; then echo older; return 0; fi
    [[ $remote =~ $pattern ]] || return 1
    IFS=. read -r -a queen <<< "$current"
    IFS=. read -r -a worker <<< "$remote"
    for i in 0 1 2; do
        if (( 10#${queen[i]} < 10#${worker[i]} )); then break; fi
        if (( 10#${queen[i]} > 10#${worker[i]} )); then echo older; return 0; fi
    done
    echo ready
}

# 仅在添加、登录和准备练习时调用。同步和回读没完成就停在这一步。
_enroll_auto_update() {
    local state log
    [ -f "$(hive_home)/workers/$1.conf" ] || die "找不到工蜂 $1，请先接入这台电脑。"
    log="$(hive_home)/connection.log"
    state=$(_enroll_version "$1" 2>>"$log") || die "暂时查不到工蜂 $1 的版本，请稍后重试。"
    [ "$state" = ready ] && return 0
    _enroll_copy "$1" 2>>"$log" || die "工蜂 $1 的程序没能同步，请稍后重试。"
}

# 这段函数只在工蜂的 bash 中执行。加入时已经写入蜂王公钥。
_enroll_remote_keys() {
    set -u
    umask 077
    local action=$1 home="$HOME/.hive" keys="$HOME/.ssh/authorized_keys" entry="$HOME/.local/bin/codex" backup tmp
    # shellcheck disable=SC2016
    local path_line='export PATH="$PATH:$HOME/.local/bin" # HiveLAN' profile
    [ -n "$HOME" ] && [ ! -L "$home" ] && [ ! -e "$home/config" ] &&
        [ ! -L "$keys" ] || return 1
    if [ "$action" = add ]; then
        mkdir -p "$home" && chmod 700 "$home" && printf 'worker\n' >"$home/role" || return 1
        # 传文件、登录和练习要好一会儿，人又在另一台电脑前。两小时内别让这台 Mac 自己睡着。
        nohup caffeinate -i -t 7200 </dev/null >/dev/null 2>&1 &
        # Orca 派活时开一个新终端直接敲 codex，全新的 Mac 找不到它。
        # 往本人的登录设置补一行，接在最后，不盖过自己装的那份。
        case ${SHELL:-} in
            */bash) for profile in .bash_profile .bash_login .profile .bash_profile; do
                        [ ! -e "$HOME/$profile" ] || break
                    done ;;
            *) profile=.zprofile ;;
        esac
        profile="$HOME/$profile"
        ! grep -Fxq "$path_line" "$profile" 2>/dev/null || return 0
        [ -z "$(tail -c 1 "$profile" 2>/dev/null)" ] || echo >>"$profile" || return 1
        printf '%s\n' "$path_line" >>"$profile"
        return
    fi
    [ "$action" = remove ] && [ "$(cat "$home/role")" = worker ] || return 1
    # 先收好其他东西，最后才撤钥匙。撤了钥匙就再也连不进来了。
    # 只清掉指向 HiveLAN 这份 Codex 的入口，用户自己装的保留。
    [ "$(readlink "$entry")" != "$home/opt/codex/current/bin/codex" ] || rm -f "$entry" || return 1
    # 登录设置里也只删那一行。写回原文件，不换掉链接和权限。
    for profile in "$HOME"/.zprofile "$HOME"/.bash_profile "$HOME"/.bash_login "$HOME"/.profile; do
        grep -Fxq "$path_line" "$profile" 2>/dev/null || continue
        tmp=$(LC_ALL=C grep -aFxv "$path_line" "$profile"; [ "$?" -le 1 ] && echo .) || return 1
        printf '%s' "${tmp%.}" >"$profile" || return 1
        [ -s "$profile" ] || rm -f "$profile"
    done
    if [ -f "$keys" ]; then
        backup=$(mktemp "$keys.hive-bak-$(date '+%Y%m%d-%H%M%S').XXXXXXXX") &&
            cp "$keys" "$backup" || return 1
    fi
    tmp=$(mktemp "$keys.XXXXXXXX") || return 1
    if [ -f "$keys" ]; then
        awk -v key="$2" '$0 != key' "$keys" >"$tmp" || { rm -f "$tmp"; return 1; }
    fi
    rm -rf "$home" || { rm -f "$tmp"; return 1; }
    chmod 600 "$tmp" && mv -f "$tmp" "$keys" || { rm -f "$tmp"; return 1; }
}

# Windows 工蜂上做同样的两件事。加入时已经写好蜂王公钥和登录规则。
_enroll_remote_windows() {
    set -u
    umask 077
    local home="$HOME/.hive" keys rest i
    ps() {
        MSYS2_ARG_CONV_EXCL='*' powershell.exe -NoProfile -EncodedCommand "$(printf '%s' "$1" | iconv -f UTF-8 -t UTF-16LE | base64 -w0)" 2>/dev/null
    }
    [ ! -e "$home/config" ] || return 1
    if [ "$1" = add ]; then
        mkdir -p "$home" && printf 'worker\n' >"$home/role" || return 1
        # 传文件、登录和练习要好一会儿，人又在另一台电脑前。两小时内别让它自己睡着。
        # SSH 断开会结束它名下的程序，要请系统另外启动。
        ps '$c = '\''Add-Type -Name P -Namespace H -MemberDefinition "[DllImport(`"kernel32.dll`")] public static extern uint SetThreadExecutionState(uint f);"; [H.P]::SetThreadExecutionState(2147483649); Start-Sleep 7200'\''
            $e = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($c))
            $s = ([wmiclass]"Win32_ProcessStartup").CreateInstance(); $s.ShowWindow = 0
            ([wmiclass]"Win32_Process").Create("powershell.exe -NoProfile -EncodedCommand $e", $env:USERPROFILE, $s).ReturnValue' >/dev/null
        return 0
    fi
    [ "$1" = remove ] && [ "$(cat "$home/role")" = worker ] || return 1
    # 同样先收好其他东西，最后才撤钥匙。
    ps '$k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment", $true)
        $old = [string]$k.GetValue("Path", "", "DoNotExpandEnvironmentNames")
        $k.SetValue("Path", (@($old -split ";" | Where-Object { $_ -and $_ -notlike "*\.hive\opt\codex\*" }) -join ";"), "ExpandString")
        Get-CimInstance Win32_Process -Filter "Name = '\''codex.exe'\''" | Where-Object { $_.ExecutablePath -like "$env:USERPROFILE\.hive\*" } | Invoke-CimMethod -MethodName Terminate' >/dev/null
    # 刚关掉的程序可能还占着文件，等一等再删。还是删不净就留着身份，下次能接着收
    for i in 1 2 3 4 5; do rm -rf "$home" && break; sleep 1; done
    [ ! -e "$home" ] || { mkdir -p "$home" && printf 'worker\n' >"$home/role"; return 1; }
    for keys in "$HOME/.ssh/authorized_keys" "$(cygpath "$ALLUSERSPROFILE")/ssh/administrators_authorized_keys"; do
        grep -Fq "$2" "$keys" 2>/dev/null || continue
        cp "$keys" "$keys.hive-bak-$(date '+%Y%m%d-%H%M%S')" || return 1
        # 写回原文件，权限不变
        rest=$(grep -Fv "$2" "$keys")
        printf '%s' "${rest:+$rest
}" >"$keys" || return 1
    done
}

_enroll_keys() {
    # 只撤这台主力电脑自己的钥匙，另一台主力电脑写的留着。
    local script key
    key=$(cat "$(hive_home)/keys/queen_ed25519.pub") && [ -n "$key" ] || return 1
    if worker_is_windows "$1"; then
        script="$(declare -f _enroll_remote_windows)
_enroll_remote_windows $2 $(shell_quote "$key")"
    else
        script="$(declare -f _enroll_remote_keys)
_enroll_remote_keys \"\$@\""
        script="bash -c $(shell_quote "$script") hive $2 $(shell_quote "$key")"
    fi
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
        # 重装过的电脑会留下同名的旧记录，地址不同。
        [ "$(json_get "$file" "devices.$i.addresses.0" || echo "$HOST")" = "$HOST" ] || continue
        [ -z "$id" ] || return 1
        id=$(json_get "$file" "devices.$i.nodeId") && [ -n "$id" ] ||
            id=$(json_get "$file" "devices.$i.id") || return 1
        [[ $id =~ ^[a-zA-Z0-9_-]+$ ]] || return 1
    done
    [ -n "$id" ] || return 1
    _enroll_api "$token" "device/$id/key" -X POST -H 'Content-Type: application/json' \
        --data '{"keyExpiryDisabled":true}' >/dev/null
)

# 输出每次变化。下载、传输或校验长时间没有新数字时，也让前台知道还在等。
_enroll_report() {
    local name=$1 interval=${2:-15} line last='' since=$SECONDS
    local next=$((SECONDS + interval)) remaining elapsed
    while :; do
        remaining=$((next - SECONDS))
        if (( remaining > 0 )); then
            if IFS= read -r -t "$remaining" line; then
                [ "$line" != "$last" ] || continue
                last=$line
                since=$SECONDS
                progress "$name" "$line"
                say "$line"
                next=$((since + interval))
                continue
            fi
            # Bash 3.2 的 read 在超时和读到末尾时都返回 1。
            (( SECONDS >= next )) || break
        fi
        elapsed=$((SECONDS - since))
        [ -z "$last" ] || say "${last%。}（已等 $elapsed 秒）"
        next=$((SECONDS + interval))
    done
}

# 那台电脑已经加入，主力电脑也进得去，就不用再发邀请。上次停在半路，或者只在这边移除过，都会这样。
# 没找到、进不去返回 3。
_enroll_joined() (
    local name=$1 home conf tmp rc HOST USER SYSTEM PEER_DEVICE ADDED='' OS=unknown ARCH=unknown
    home=$(hive_home)
    conf="$home/workers/$name.conf"
    tmp=$(mktemp -d "$home/joined.XXXXXXXX") || die "创建临时目录失败。"
    hive_on_exit rm -rf "$tmp"
    _enroll_peer "$name" "$tmp/status" "$((SECONDS + 15))" || exit 3
    [ "$SYSTEM" != windows ] || OS=windows
    _enroll_write_conf "$conf" && _enroll_ssh_config "$home/ssh_config" &&
        hive_ssh "$name" true "$((SECONDS + 15))" >/dev/null 2>&1
    rc=$?
    # 只是试一试，记录都收回
    _enroll_rollback "$conf" "$home/ssh_config" "$tmp"
    [ "$rc" = 0 ] || exit 3
)

# 发邀请、接入、登录、接到 Orca，一步没成就停。再运行一次会接着做，做过的不重复。
# Windows 自带的 PowerShell 不认 &&，合成一条命令才好用。
cmd_connect() (
    [[ $# = 1 || ( $# = 2 && $2 = --windows ) ]] || die "请告诉我新电脑叫什么。"
    _enroll_name "$1"
    local lock conf
    load_config
    lock="$(hive_home)/connect-$1.lock"
    hive_lock "$lock" || die "正在连接工蜂 $1，请等它接完。要接的是另一台，就换个名字。"
    hive_on_exit hive_unlock "$lock"
    conf="$(hive_home)/workers/$1.conf"
    if grep -Fqx ARCH=unknown "$conf" 2>/dev/null; then
        say "上次已经找到工蜂 $1，接着等它打开远程登录。"
    elif [ -f "$conf" ]; then
        say "工蜂 $1 以前接过，这次只检查一遍。要接的是另一台电脑，就换个名字。"
        # 睡着的刚叫醒时，要过一会儿才连得上
        hive_ssh "$1" true || hive_ssh "$1" true || _enroll_unreachable "$1" "重装过系统的话，就说‘工蜂 $1 重装过系统’。"
    else
        _enroll_joined "$1"
        case $? in
            0) say "工蜂 $1 已经加入过，不用再粘贴，接着往下做。" ;;
            3|124) cmd_invite "$@" || exit 1 ;;
            *) exit 1 ;;
        esac
    fi
    cmd_add "$1" && cmd_login "$1" && cmd_attach "$1"
)

cmd_add() (
    [ "$#" -eq 1 ] || die "请告诉我要连接哪台电脑。"
    _enroll_name "$1"
    local lock rc message
    lock="$(hive_home)/add-$1.lock"
    hive_lock "$lock" || die "正在连接工蜂 $1，请稍等。"
    hive_on_exit hive_unlock "$lock"
    _enroll_add "$1" | _enroll_report "$1"
    rc=${PIPESTATUS[0]}
    case $rc in
        0) return 0 ;;
        124) message="我先暂停等候。请看看另一台电脑（工蜂 $1），显示‘准备好了’就回来说‘继续’，显示别的就把那句话告诉我。"; say "$message" ;;
        *) message="暂时没能添加工蜂 $1，请重试。" ;;
    esac
    progress "$1" "$message"
    exit "$rc"
)

_enroll_rollback() {
    rm -f "$1"
    _enroll_ssh_config "$2"
    rm -rf "$3"
}

_enroll_add() (
    # shellcheck disable=SC2034
    local add_stream=yes
    exec 3>&1
    load_config
    local home name=$1 tmp conf probe invite SYSTEM HOST USER OS ARCH ADDED old_host old_user PEER_DEVICE
    home=$(hive_home)
    conf="$home/workers/$name.conf"
    tmp=$(mktemp -d "$home/add.XXXXXXXX") || die "创建临时目录失败。"
    hive_on_exit rm -rf "$tmp"
    # 上次等远程登录时被强行结束，来不及撤回的记录
    ! grep -Fqx ARCH=unknown "$conf" 2>/dev/null || rm -f "$conf"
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
            die '同名工蜂的地址或登录名变了，请先核对原设备。确实是同一台重装过，就请告诉我“只在主力电脑移除' "$name"'”，再重新接入。'
    else
        # 初次连接前先写别名。探测失败时撤回，避免把没连上的设备留在列表中。
        # Windows 的连接方式不同，连上之前就要知道。
        OS=unknown
        [ "$SYSTEM" != windows ] || OS=windows
        ARCH=unknown
        _enroll_write_conf "$tmp/conf" && mv "$tmp/conf" "$conf" || die "写入工蜂配置失败。"
        hive_on_exit _enroll_rollback "$conf" "$home/ssh_config" "$tmp"
    fi
    _enroll_ssh_config "$home/ssh_config" || die "生成蜂王连接配置失败。"
    _enroll_probe "$name" "$tmp/status"
    case $probe in *$'\n'*) ;; *) die "工蜂没有返回完整的系统信息。" ;; esac
    OS=$(printf '%s\n' "${probe%%$'\n'*}" | tr '[:upper:]' '[:lower:]')
    ARCH=${probe#*$'\n'}
    case $OS in
        mingw*|msys*) OS=windows ;;
        ''|*[!a-z0-9_-]*) die "无法识别工蜂系统。" ;;
    esac
    [ "$ARCH" != aarch64 ] || ARCH=arm64
    case $ARCH in ''|*[!A-Za-z0-9_-]*) die "无法识别工蜂处理器。" ;; esac
    _enroll_write_conf "$tmp/conf" && mv -f "$tmp/conf" "$conf" || die "保存工蜂资料失败。"
    invite=$(_enroll_invite_file "$name")
    rm -f "$home/secrets/invite-$name" "$home/secrets/invite-$name-windows" "$invite"
    rmdir "${invite%/*}" 2>/dev/null
    say "远程登录已打开，正在准备工蜂 ${name}。"
    _enroll_keys "$name" add || die "工蜂 $name" '还没准备好。请看看那台是不是睡着了，再检查两台的网络，然后告诉我“重试”。'
    hive_on_exit rm -rf "$tmp"
    _enroll_auto_update "$name"
    agents_install "$name" || {
        [ "$?" != 2 ] || exit 1
        die "工蜂 $name" '还没准备好，请检查两台电脑的网络，再告诉我“重试”。'
    }
    say "文件已检查完，正在完成连接。"
    _enroll_disable_expiry "$PEER_DEVICE" "$tmp/devices" ||
        warn "工蜂 $name 已连上，以后可能需要重新连接。"
    say "工蜂 $name 准备好了，正在检查 Codex 登录。"
)

_enroll_show() {
    local mode=$1 name=$2 HOST USER OS ARCH ADDED login
    worker_conf "$name"
    if ! hive_ssh "$name" true >/dev/null 2>&1; then
        case $(_enroll_reach "$HOST") in
            off) say "$name  查不到，主力电脑的 Tailscale 没连上，请先打开它并连接" ;;
            missing) say "$name  查不到，主力电脑的 Tailscale 里没有这台电脑，请先看看登录的是不是原来的账号" ;;
            *) say "$name  离线或无法连接  $OS/$ARCH" ;;
        esac
        return 0
    fi
    login=$(agents_status "$name") || login=
    case "$login" in
        logged_in) login=已登录 ;;
        not_logged_in) login=未登录 ;;
        not_installed) login=未安装 ;;
        bad_config) login=的设置读不了 ;;
        *) login=状态未知 ;;
    esac
    say "$name  在线  $OS/$ARCH  Codex $login"
    if [ "$mode" = status ]; then
        case $(_enroll_version "$name" 2>/dev/null) in
            older) say "工蜂 $name 的程序需同步。" ;;
            ready) : ;;
            *) say "暂时查不到工蜂 $name 的版本。" ;;
        esac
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
    if [ "$found" = 0 ]; then say '还没有接入其他电脑。'; fi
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
    local home q name force=no HOST USER OS ARCH ADDED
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
    if [ "$force" = yes ]; then
        _orca_drop "$name" forget || warn "Orca 里的‘$(_orca_alias "$name")’没能删掉，请在‘$(hive_text 设置 Settings) → $(hive_text 远程主机 "Remote hosts")’里点那一行右边的‘…’，选‘$(hive_text 移除… Remove…)’。"
        warn "只删主力电脑上的记录。工蜂 $name 可能仍允许主力电脑连接，请在 Tailscale 里删掉那台设备。"
    else
        # 顺序不能换。清理完就连不上那台电脑了，Orca 也就退不出来
        hive_ssh "$name" true && { _orca_drop "$name" || die "Orca 没能从工蜂 $name 退出。请看看主力电脑上的 Orca 开着没有，再告诉我‘重试’。"; } &&
            _enroll_keys "$name" remove ||
            die "工蜂 $name" '离线或清理失败。本机记录已保留，如需只删本机记录，请告诉我“只在主力电脑移除' "$name"'”。'
    fi
    if IFS= read -r q 2>/dev/null <"$home/practice-path" && hive_absolute "$q"; then
        rm -f "$q/.hive-orca-$name.txt" || die "没能删除工蜂 $name 的练习记录。"
    fi
    rm -f "$home/workers/$name.conf" || die "删除本机工蜂记录失败。"
    # 那台电脑重装过远程登录的话，旧指纹会让它再也接不上
    ssh-keygen -R "$HOST" -f "$home/known_hosts" >/dev/null 2>&1
    _enroll_ssh_config "$home/ssh_config" || die '更新蜂王连接配置失败，请告诉我“重新设置主力电脑”。'
    say "已移除工蜂 ${name}。那台电脑上的练习文件夹和项目文件都还在。"
}

# 工蜂的 Codex 跟着 HiveLAN 走，程序换好了接着换它。
_enroll_upgrade() (
    # shellcheck disable=SC2034
    local add_stream=yes
    exec 3>&1
    _enroll_copy "$1" && agents_install "$1" || exit
    say "已更新工蜂 ${1}。"
)

cmd_update() {
    [ "$#" -eq 0 ] || die "更新全部工蜂时不用指定名字。"
    load_config
    local name conf failed=0
    for conf in "$(hive_home)"/workers/*.conf; do
        [ -f "$conf" ] || continue
        name=${conf##*/}
        name=${name%.conf}
        _enroll_upgrade "$name" | _enroll_report "$name"
        case ${PIPESTATUS[0]} in
            0) ;;
            2) failed=1 ;; # 原因已经说过了
            *) warn "更新 $name 失败，请检查连接。"; failed=1 ;;
        esac
    done
    [ "$failed" = 0 ] || die '部分工蜂未更新，请在它们上线后告诉我“重新更新工蜂”。'
}
