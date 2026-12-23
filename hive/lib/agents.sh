# shellcheck shell=bash
# 蜂王端。工蜂负责保存登录凭据，蜂王只接收一次性验证码。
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

_login_confirm() {
    say '请打开 https://chatgpt.com/settings/security ，在“应用安全”里打开名字带“设备代码登录”的开关。已打开就跳过这步。'
    say '准备好后，在主力电脑点“获取验证码”。'
    hive_dialog "登录工蜂 Codex" 获取验证码 '请先按聊天里的链接打开 ChatGPT 的“设备代码登录”。已打开就直接点“获取验证码”。'
    case $? in
        0) return 0 ;;
        1) die "已暂停登录，还没有发码。要接着登录请告诉我‘继续登录’。" ;;
        *) die "登录弹窗没能打开。请在聊天里告诉我，‘设备代码登录’打开了没有。" ;;
    esac
}

_login_copy() {
    local shown=$SECONDS
    hive_dialog "登录工蜂 Codex" 复制并打开授权页 "工蜂 $1 的验证码是 $2。网页打开后按 $(hive_paste_key) 粘贴。只确认自己发起的登录。" 60
    case $? in
        0) hive_copy "$2" && hive_open_url https://auth.openai.com/codex/device ;;
        # 窗口到时自动关闭也返回 1，仍可在其他浏览器用同一个码。
        1) (( SECONDS - shown >= 60 )) || die "已暂停登录。请先别填码，要接着登录请告诉我‘继续登录’。"
           return 1 ;;
        *) return 1 ;;
    esac
}

_login_done() {
    say "工蜂 $1 已登录，正在帮你接到 Orca。"
    orca_hint "$1"
}

cmd_login() {
    local name=${1:-} info url code started status next
    [[ $# = 1 || ( $# = 2 && $2 = --ready ) ]] && valid_name "$name" || die "请告诉我要登录哪台工蜂。"
    _enroll_auto_update "$name"
    case "$(agents_status "$name")" in
        logged_in) _login_done "$name"; return ;;
        not_installed) die "工蜂 $name 还没安装 Codex，请先完成添加工蜂的步骤。" ;;
        not_logged_in) : ;;
        bad_config) die "工蜂 $name" '上原来的 Codex 设置读不了，多半是旧版留下的。请在那台电脑的终端里运行 mv ~/.codex/config.toml ~/.codex/config-old-'"$(date +%m%d%H%M%S)"'.toml ，再告诉我“重试”。设置还在，只是改了名。' ;;
        *) die "暂时查不到工蜂 $name 的登录状态，请稍后重试。" ;;
    esac

    [ "${2:-}" = --ready ] || _login_confirm
    info=$(_login_request "$name" codex-login-start) || die "没拿到验证码，请检查工蜂网络后告诉我‘继续登录’。"
    case "$info" in
        logged_in) _login_done "$name"; return ;;
        unknown) die "暂时查不到工蜂 $name 的登录状态，请稍后重试。" ;;
    esac
    url=${info%% *}
    code=${info#* }
    # 工蜂返回的内容不可信。只打开设备码页面，不接受参数、跳转地址或多余行。
    [ "$url" = https://auth.openai.com/codex/device ] && [[ $code =~ ^[A-Z0-9]{4,5}-[A-Z0-9]{4,5}$ ]] ||
        die "工蜂返回的登录网址或验证码异常，已停止登录。"
    started=$SECONDS
    say "$code"
    say "网页要的验证码就在上面。请点‘复制并打开授权页’，在 $url 粘贴并确认，请勿转发。"
    _login_copy "$name" "$code" || say "请手动复制上面的验证码，打开授权页粘贴。"
    say "正在等待授权，最多等 15 分钟。"
    next=$((SECONDS + 30))
    # 两端计时起点不同。只有工蜂确认登录进程已结束，才宣布旧码作废。
    while :; do
        status=$(_login_request "$name" codex-login-poll) ||
            die "连接暂时断了，请先别填码，请检查工蜂网络后告诉我‘继续登录’。"
        case "$status" in
            logged_in) _login_done "$name"; return ;;
            pending)
                if (( SECONDS >= next )); then
                    say "还在等网页确认（已等 $((SECONDS - started)) 秒）"
                    next=$((SECONDS + 30))
                fi
                sleep 3 ;;
            failed)
                if (( SECONDS - started >= 900 )); then
                    die "等待授权已超时。旧码作废，请关掉旧页面，告诉我‘重新发起登录’。"
                fi
                die "工蜂 $name 登录失败。旧码作废，请关掉旧页面，告诉我‘重新发起登录’。" ;;
            *) die "暂时无法确认登录结果，请先别填码，稍后告诉我‘继续登录’。" ;;
        esac
    done
}
