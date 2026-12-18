# 蜂王端。工蜂负责保存登录凭据，蜂王只接收一次性验证码。
agents_install() {
    local HOST USER OS ARCH ADDED
    worker_conf "$1"
    [ "$OS" = darwin ] || die "目前只能添加 Mac。"
    orca_preflight "$ARCH" && push_asset "$1" "codex-$ARCH" && push_asset "$1" "node-$ARCH"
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

cmd_login() {
    set -u
    local name=${1:-} info url code started status
    [ "$#" -eq 1 ] && valid_name "$name" || die "用法：hive login <工蜂名>"
    case "$(agents_status "$name")" in
        logged_in) say "工蜂 $name 已登录 Codex。"; return 0 ;;
        not_installed) die "工蜂 $name 还没安装 Codex，请先完成添加工蜂的步骤。" ;;
        offline) die "连不上工蜂 $name，请检查它是否在线。" ;;
    esac

    say "请先用浏览器打开 https://chatgpt.com/settings/security ，在“应用安全”里打开“为 Codex 启用设备代码登录”（App 里没有这个开关）。工作区账号请联系管理员开启。"
    started=$SECONDS
    info=$(remote_hive "$name" codex-login-start) || die "工蜂 $name 未能开始登录，请稍后重试。"
    [ "$info" != busy ] || die "工蜂 $name 正在等待授权，请完成上一次登录或等验证码过期。"
    url=${info%% *}
    code=${info#* }
    # 工蜂返回的内容不可信。只打开设备码页面，不接受参数、跳转地址或多余行。
    [ "$url" = https://auth.openai.com/codex/device ] && [[ $code =~ ^[A-Z0-9]{4,5}-[A-Z0-9]{4,5}$ ]] ||
        die "工蜂返回的登录网址或验证码异常，已停止登录。"
    say "请在这台电脑上打开 $url"
    say "只为刚才发起的工蜂 $name 登录输入验证码 ${code}，请勿转发。"
    if command -v open >/dev/null 2>&1; then
        open "$url" >/dev/null 2>&1 || warn "浏览器未能自动打开，请手动打开上面的网址。"
    fi
    say "正在等待授权，最多等 15 分钟。"
    while (( SECONDS - started < 900 )); do
        status=$(remote_hive "$name" codex-login-poll) ||
            die "与工蜂 $name 的连接中断，请稍后再运行 hive login $name 查看结果。"
        case "$status" in
            logged_in) say "工蜂 $name 已登录 Codex。"; return 0 ;;
            pending) sleep 3 ;;
            *) die "工蜂 $name 登录失败，请检查设备码登录设置后重试。" ;;
        esac
    done
    die "等待授权已超时，请重新运行 hive login $name 获取新验证码。"
}
