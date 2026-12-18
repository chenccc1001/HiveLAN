# shellcheck shell=bash
# 蜂王端。工蜂负责保存登录凭据，蜂王只接收一次性验证码。
agents_install() {
    # worker_conf 会给这些字段赋值，全部保留在本函数内。
    # shellcheck disable=SC2034
    local HOST USER OS ARCH ADDED
    worker_conf "$1"
    [ "$OS" = darwin ] || die "目前只能添加 Mac。"
    orca_preflight "$ARCH" || return 2
    push_asset "$1" "codex-$ARCH" && push_asset "$1" "node-$ARCH"
}

agents_status() {
    local status
    valid_name "${1:-}" || die "请指定有效的工蜂名。"
    status=$(remote_hive "$1" codex-status 2>/dev/null) || status=offline
    case "$status" in
        logged_in|not_logged_in|not_installed) echo "$status" ;;
        *) echo offline ;;
    esac
}

# 登录开始可重复请求，同一轮只会返回同一个码。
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

cmd_login() {
    set -u
    local name=${1:-} info url code started status
    [ "$#" -eq 1 ] && valid_name "$name" || die "请告诉我要登录哪台工蜂。"
    _enroll_auto_update "$name"
    case "$(agents_status "$name")" in
        logged_in) say "工蜂 $name 已登录，正在帮你接到 Orca。"; orca_hint "$name"; return ;;
        not_installed) die "工蜂 $name 还没安装 Codex，请先完成添加工蜂的步骤。" ;;
        offline) die "连不上工蜂 $name，请检查它是否在线。" ;;
    esac

    say '请在蜂王浏览器打开 https://chatgpt.com/settings/security ，在“应用安全”里打开“设备代码登录”开关。已经打开就跳过这步。工作区账号可能需要管理员开启。'
    info=$(_login_request "$name" codex-login-start) || die "没拿到验证码，请检查工蜂网络后告诉我‘继续登录’。"
    if [ "$info" = logged_in ]; then
        say "工蜂 $name 已登录，正在帮你接到 Orca。"; orca_hint "$name"; return
    fi
    url=${info%% *}
    code=${info#* }
    # 工蜂返回的内容不可信。只打开设备码页面，不接受参数、跳转地址或多余行。
    [ "$url" = https://auth.openai.com/codex/device ] && [[ $code =~ ^[A-Z0-9]{4,5}-[A-Z0-9]{4,5}$ ]] ||
        die "工蜂返回的登录网址或验证码异常，已停止登录。"
    say "$code"
    say "请在这台电脑的授权页 $url 输入上面这串。网页说的‘终端上的代码’就在这条消息里，不用去另一台电脑找。只确认自己发起的登录，请勿转发。"
    if command -v open >/dev/null 2>&1; then
        open "$url" >/dev/null 2>&1 || warn "浏览器未能自动打开，请手动打开上面的网址。"
    fi
    say "正在等待授权，最多等 15 分钟。"
    # 两端计时起点不同。只有工蜂确认登录进程已结束，才宣布旧码作废。
    started=$SECONDS
    while :; do
        status=$(_login_request "$name" codex-login-poll) ||
            die "连接暂时断了，请先别填码，请检查工蜂网络后告诉我‘继续登录’。"
        case "$status" in
            logged_in) say "工蜂 $name 已登录，正在帮你接到 Orca。"; orca_hint "$name"; return ;;
            pending) sleep 3 ;;
            failed)
                if (( SECONDS - started >= 900 )); then
                    die "等待授权已超时。旧码作废，请关掉旧页面，告诉我‘重新发起登录’。"
                fi
                die "工蜂 $name 登录失败。旧码作废，请关掉旧页面，告诉我‘重新发起登录’。" ;;
            *) die "暂时无法确认登录结果，请先别填码，稍后告诉我‘继续登录’。" ;;
        esac
    done
}
