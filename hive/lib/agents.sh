# shellcheck shell=bash
# 蜂王端。登录凭据只保存在工蜂上，主力电脑只负责打开登录网页。
agents_install() {
    # worker_conf 会给这些字段赋值，全部保留在本函数内。
    # shellcheck disable=SC2034
    local HOST USER OS ARCH ADDED
    worker_conf "$1"
    case $OS in darwin|windows) ;; *) die "目前只能添加 Mac 和 Windows。" ;; esac
    orca_resources >/dev/null || return 2
    if [ "$OS" = windows ]; then
        push_asset "$1" "codex-win-$ARCH"
        return
    fi
    push_asset "$1" "codex-$ARCH" || return
    # Orca 更新很勤，清单换了位置或下载失败都不该卡住接入。它连接工蜂时会自己准备这份文件。
    push_asset "$1" "node-$ARCH" || {
        [ "$?" != 2 ] || return 2
        warn "没能提前准备 Orca 组件，不影响接入。之后连接时 Orca 会自己准备，可能要多等一会儿。"
    }
}

agents_status() {
    local status
    valid_name "${1:-}" || die "请指定有效的工蜂名。"
    status=$(remote_hive "$1" codex-status 2>/dev/null) || status=offline
    case "$status" in
        logged_in|not_logged_in|not_installed|bad_config|unknown) echo "$status" ;;
        *) echo offline ;;
    esac
}

# 回复可能在路上丢了，多问两次。重新开始登录只是换一张新网页，不碍事。
_login_request() {
    local attempt reply
    for attempt in 1 2 3; do
        if reply=$(remote_hive "$1" "$2") && [ -n "$reply" ] && [ "$reply" != busy ]; then
            printf '%s\n' "$reply"
            return 0
        fi
        [ "$attempt" = 3 ] || sleep 1
    done
    return 1
}

# 工蜂返回的内容不可信。只打开 OpenAI 的登录页，登录完只能回到本机的这两个端口之一。
_login_port() {
    local LC_ALL=C page='^https://auth\.openai\.com/oauth/authorize\?[A-Za-z0-9._~%&=+-]+$'
    local back='&redirect_uri=http%3A%2F%2F127\.0\.0\.1%3A(1455|1457)%2Fauth%2Fcallback&'
    [[ $1 =~ $page && $1 =~ $back ]] && printf '%s\n' "${BASH_REMATCH[1]}"
}

_login_probe() { curl -qs --noproxy '*' --max-time 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$1/"; }

# 登录网页最后会跳回本机的这个端口，要转给工蜂上等着的 Codex。登录锁一放开，通道跟着关。
_login_tunnel() {
    local lock=$3 deadline=$((SECONDS + 3))
    # 上一台刚登录完时，它的通道要过一会儿才关。一直关不上，就是有别的程序在用这个端口
    while [ "$(_login_probe "$2")" != 000 ]; do
        (( SECONDS < deadline )) || return 1
        command sleep 0.5
    done
    { while kill -0 $$ && [ -f "$lock/$$" ]; do command sleep 1; done; } 2>/dev/null |
        forward=$2 hive_ssh_stdin "$1" 'cat >/dev/null' >/dev/null 2>&1 &
    tunnel=$!
    deadline=$((SECONDS + 15))
    while (( SECONDS < deadline )); do
        # 工蜂上的 Codex 不认识这个地址，会回 404，说明已经通了
        [ "$(_login_probe "$2")" != 404 ] || return 0
        kill -0 "$tunnel" 2>/dev/null || return 1
        command sleep 0.5
    done
    return 1
}

cmd_login() (
    local name=${1:-} url port tunnel='' lost=0 started status next lock
    [ "$#" = 1 ] && valid_name "$name" || die "请告诉我要登录哪台工蜂。"
    _enroll_auto_update "$name"
    case "$(agents_status "$name")" in
        logged_in) say "工蜂 $name 的 Codex 已登录。"; return ;;
        not_installed) die "工蜂 $name 还没安装 Codex，请先完成添加工蜂的步骤。" ;;
        not_logged_in) : ;;
        bad_config) die "工蜂 $name" '上原来的 Codex 设置读不了，多半是旧版留下的。请在那台电脑的终端里运行 mv ~/.codex/config.toml ~/.codex/config-old-'"$(date +%m%d%H%M%S)"'.toml ，再告诉我“重试”。设置还在，只是改了名。' ;;
        *) die "暂时查不到工蜂 $name 的登录状态，请稍后重试。" ;;
    esac

    # 每台工蜂都用同一个端口收登录结果，一次只能登录一台。
    lock="$(hive_home)/login.lock"
    if ! hive_lock "$lock"; then
        say "另一台工蜂正在登录，等它登录好，再登录工蜂 ${name}。"
        until hive_lock "$lock"; do sleep 2; done
    fi
    hive_on_exit hive_unlock "$lock"

    local sign_in
    sign_in=$(hive_text 打开登录网页 'Open sign-in page')
    say "主力电脑会弹出一个小窗口，请点‘${sign_in}’。"
    hive_dialog "$(hive_text "登录工蜂 Codex" 'Sign in to Codex for the worker computer')" "$sign_in" \
        "$(hive_text "请在接下来打开的网页里，登录你自己的 ChatGPT 账号。工蜂 $name 干活，用的就是这个账号的额度。" \
            "Sign in with your own ChatGPT account on the page that opens. Worker computer $name will use this account.")"
    case $? in
        0) : ;;
        1) say "先不登录了。想接着登录，请告诉我‘继续登录’。"; exit 1 ;;
        *) say "小窗口没能打开，直接打开登录网页。" ;;
    esac
    url=$(_login_request "$name" codex-login-start) || die "暂时联系不上工蜂 ${name}，请看看那台电脑是不是睡着或断网了，再告诉我‘继续登录’。"
    case "$url" in
        logged_in) say "工蜂 $name 的 Codex 已登录。"; return ;;
        unknown) die "暂时查不到工蜂 $name 的登录状态，请稍后重试。" ;;
    esac
    port=$(_login_port "$url") && _login_tunnel "$name" "$port" "$lock" ||
        die "这次没能在主力电脑上登录，可以告诉我‘重试’。还不行，就到工蜂 $name 那台电脑，打开‘终端’（Windows 先重启，再打开 PowerShell），输入 codex login 按回车，在弹出的网页里登录，再告诉我‘继续’。"
    if hive_open_url "$url"; then say "登录网页已经打开。"; else say "网页没能自动打开，请在主力电脑的浏览器里打开这个网址：$url"; fi
    say "请照网页提示登录并确认，看到 Signed in to Codex（已登录 Codex）就可以关掉网页。最多等 10 分钟。"
    started=$SECONDS next=$((SECONDS + 30))
    while :; do
        status=$(_login_request "$name" codex-login-poll) ||
            die "和工蜂 $name 的连接断了。请看看那台电脑是不是睡着或断网了，再告诉我‘继续登录’。"
        case "$status" in
            logged_in)
                # 等浏览器读完“已登录”那一页，再断开
                sleep 3
                say "工蜂 $name 的 Codex 已登录。"; return ;;
            pending)
                kill -0 "$tunnel" 2>/dev/null || _login_tunnel "$name" "$port" "$lock" || (( ++lost < 3 )) ||
                    die "登录网页和工蜂 $name 之间断了。请关掉原来的网页，告诉我‘继续登录’，我再打开一张新的。"
                if (( SECONDS >= next )); then
                    say "还在等你登录（已等 $((SECONDS - started)) 秒）"
                    next=$((SECONDS + 30))
                fi
                sleep 3 ;;
            failed)
                (( SECONDS - started < 590 )) || die "等了 10 分钟，还没登录好。请关掉原来的网页，告诉我‘继续登录’，我再打开一张新的。"
                die "工蜂 $name 没能登录，原因写在刚才的网页上。多半是那台电脑连不上 OpenAI。它靠代理软件上网的话，请打开 TUN 模式（也叫虚拟网卡），再告诉我‘继续登录’。" ;;
            *) die "暂时无法确认登录结果，请稍后告诉我‘继续登录’。" ;;
        esac
    done
)
