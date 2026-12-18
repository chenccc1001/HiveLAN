# 工蜂端。只在调用时改 PATH 和权限掩码。
worker_codex_install() (
    set -u
    export PATH="$HOME/.local/bin:$PATH"
    if command -v codex >/dev/null 2>&1; then
        say "工蜂已有 Codex，跳过安装。"
        return 0
    fi

    local arch bin tmp release tag count i asset digest actual
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64) arch=aarch64 ;;
        Darwin-x86_64) arch=x86_64 ;;
        *) die "目前只能在苹果芯片或英特尔芯片的 Mac 上安装 Codex。" ;;
    esac
    bin="codex-$arch-apple-darwin"
    umask 077
    mkdir -p "$HOME/.local/bin" || die "无法创建用户程序目录。"
    tmp=$(mktemp -d "$HOME/.local/bin/.codex.XXXXXXXX") || die "无法创建下载目录。"
    # Bash 3.2 异常退出时可能已释放 local 变量。
    trap "rm -rf $(shell_quote "$tmp")" EXIT
    release=$tmp/release.json
    _codex_download https://api.github.com/repos/openai/codex/releases/latest "$release" ||
        die "无法查询 Codex 版本，请检查工蜂能否访问 GitHub。"
    tag=$(json_get "$release" tag_name) && [[ $tag =~ ^rust-v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
        die "无法识别 Codex 正式版版本号。"
    # plutil 的 raw 模式对数组返回元素个数。按名称找摘要，下载也锁定同一版本。
    count=$(json_get "$release" assets) && [[ $count =~ ^[0-9]+$ ]] ||
        die "无法读取 Codex 下载列表。"
    digest=
    for ((i=0; i<count; i++)); do
        asset=$(json_get "$release" "assets.$i.name") || die "无法读取 Codex 文件名。"
        if [ "$asset" = "$bin.tar.gz" ]; then
            digest=$(json_get "$release" "assets.$i.digest") || digest=
            break
        fi
    done
    [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || die "官方文件缺少 SHA-256 校验值，已停止安装。"
    _codex_download "https://github.com/openai/codex/releases/download/$tag/$bin.tar.gz" "$tmp/archive" ||
        die "Codex 下载失败，请检查网络后重试。"
    actual=$(shasum -a 256 "$tmp/archive") || die "无法计算文件校验值。"
    [ "${actual%% *}" = "${digest#sha256:}" ] || die "Codex 文件校验失败，已停止安装。"
    tar -xzf "$tmp/archive" -C "$tmp" "$bin" && [ -f "$tmp/$bin" ] && [ ! -L "$tmp/$bin" ] ||
        die "无法解开 Codex 安装包。"
    chmod 755 "$tmp/$bin" && mv "$tmp/$bin" "$HOME/.local/bin/codex" ||
        die "无法把 Codex 装到用户程序目录。"
    say "工蜂已安装 Codex ${tag#rust-v}。"
)

_codex_download() {
    curl -fsSL --proto '=https' --connect-timeout 15 --max-time 600 -o "$2" "$1"
}

worker_codex_status() (
    set -u
    export PATH="$HOME/.local/bin:$PATH"
    if ! command -v codex >/dev/null 2>&1; then
        echo not_installed
    elif codex login status >/dev/null 2>&1; then
        echo logged_in
    else
        echo not_logged_in
    fi
)

_codex_device_info() {
    LC_ALL=C awk '
        { gsub(/\033\[[0-9;]*m|\r/, "") }
        NF == 1 && $1 == "https://auth.openai.com/codex/device" { url=$1 }
        NF == 1 && url && $1 ~ /^[A-Z0-9]{4,5}-[A-Z0-9]{4,5}$/ {
            print url, $1
            exit
        }
    ' "$1"
}

worker_codex_login_start() (
    set -u
    umask 077
    local dir info started monitor
    dir="$(hive_home)/login"
    mkdir -p "$dir" && chmod 700 "$dir" || die "无法创建工蜂的登录目录。"
    hive_lock "$dir/lock.d" || {
        [ -d "$dir/lock.d" ] || die "无法打开登录锁。"
        echo busy
        return 0
    }
    trap "hive_unlock $(shell_quote "$dir/lock.d")" EXIT
    export PATH="$HOME/.local/bin:$PATH"
    command -v codex >/dev/null 2>&1 || die "请先安装 Codex。"
    : >"$dir/output" || die "无法写入登录信息。"
    started=$SECONDS
    # 断开 SSH 后继续等待授权。只向蜂王返回校验过的网址和验证码。
    (
        trap '' HUP
        codex login --device-auth >"$dir/output" 2>&1 &
        pid=$!
        while kill -0 "$pid" 2>/dev/null; do
            # 取到验证码后前台立即删除输出文件。30 秒还没取到就停止。
            if (( SECONDS - started >= 900 )) ||
                { (( SECONDS - started >= 30 )) && [ -e "$dir/output" ]; }; then
                kill "$pid" 2>/dev/null
                break
            fi
            sleep 1
        done
        wait "$pid" || :
        if [ -e "$dir/output" ]; then rm "$dir/output"; fi
    ) </dev/null >/dev/null 2>&1 &
    monitor=$!
    mv "$dir/lock.d/$$" "$dir/lock.d/$monitor" || die "无法保存登录进程编号。"
    trap - EXIT
    while (( SECONDS - started < 30 )); do
        if [ -s "$dir/output" ]; then
            info=$(_codex_device_info "$dir/output" 2>/dev/null) || info=
            if [ -n "$info" ]; then
                rm "$dir/output" || die "无法清理临时验证码。"
                printf '%s\n' "$info"
                return 0
            fi
        fi
        kill -0 "$monitor" 2>/dev/null || break
        sleep 0.2
    done
    die "没拿到有效的 OpenAI 登录网址和验证码，请检查工蜂网络和设备码登录设置。"
)

worker_codex_login_poll() (
    set -u
    local dir
    dir="$(hive_home)/login"
    if [ -d "$dir" ]; then
        hive_lock "$dir/lock.d" || {
            [ -d "$dir/lock.d" ] || die "无法检查登录进度。"
            echo pending
            return 0
        }
        trap "hive_unlock $(shell_quote "$dir/lock.d")" EXIT
    fi
    if [ "$(worker_codex_status)" = logged_in ]; then
        echo logged_in
    else
        echo failed
    fi
)
