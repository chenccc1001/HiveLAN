# shellcheck shell=bash
# 工蜂端。只在调用时改 PATH 和权限掩码。
worker_codex_ready() (
    local root target sha version entry="$HOME/.local/bin/codex" dir
    root="$(hive_home)/opt/codex"
    asset "$1" || return 1
    dir=${2:-$root/$version}
    if [ "$#" = 1 ]; then
        [ "$(readlink "$entry")" = "$root/current/bin/codex" ] &&
            [ "$(readlink "$root/current")" = "$version" ] || return 1
    fi
    [ -x "$dir/bin/codex" ] && [ -x "$dir/bin/codex-code-mode-host" ] && [ -x "$dir/codex-path/rg" ] &&
        [ "$(cat "$dir/.sha256" 2>/dev/null)" = "$sha" ] &&
        [ "$(json_get "$dir/codex-package.json" target)" = "$target" ] &&
        [ "$(json_get "$dir/codex-package.json" version)" = "$version" ] &&
        [ "$("$dir/bin/codex" --version)" = "codex-cli $version" ]
)

# 本人自己装的 Codex 不覆盖。退出码 2 的含义见 _disk_full。
worker_codex_own() {
    local entry="$HOME/.local/bin/codex" backup=codex-old i=0
    [ -e "$entry" ] || [ -L "$entry" ] || return 0
    [ "$(readlink "$entry")" != "$(hive_home)/opt/codex/current/bin/codex" ] || return 0
    while [ -e "$HOME/.local/bin/$backup" ] || [ -L "$HOME/.local/bin/$backup" ]; do
        i=$((i+1))
        backup=codex-old-$i
    done
    printf '出错了：工蜂上已有另一份 Codex，我没有动它。请在那台 Mac 的“终端”里运行 %s ，再告诉我“重试”。\n' \
        "mv -n ~/.local/bin/codex ~/.local/bin/$backup" >&2
    return 2
}

worker_codex_install() (
    local root target sha version entry="$HOME/.local/bin/codex" tmp dir
    root="$(hive_home)/opt/codex"
    asset "$1" || return 1
    worker_codex_own || return
    mkdir -p "$root" "${entry%/*}" && tmp=$(mktemp -d "$root/.install.XXXXXXXX") || return 1
    hive_on_exit rm -rf "$tmp"
    dir="$tmp/package/vendor/$target"
    # 整包已经核对过，解不开多半是空间不够。
    tar -xzf "$2" -C "$tmp" "package/vendor/$target" || _disk_full 工蜂
    echo "$sha" >"$dir/.sha256" && worker_codex_ready "$1" "$dir" || die "工蜂上的 Codex 没通过检查。"
    if [ -d "$root/$version" ]; then mv "$root/$version" "$tmp/previous" || return 1; fi
    mv "$dir" "$root/$version" && ln -sfn "$version" "$root/current" &&
        { [ -L "$entry" ] || ln -s "$root/current/bin/codex" "$entry"; } && worker_codex_ready "$1"
)

worker_codex_path() { printf '%s\n' "$HOME/.local/bin"; }

worker_codex_status() (
    local result
    PATH="$(worker_codex_path):$PATH"
    if ! command -v codex >/dev/null 2>&1; then
        echo not_installed
    elif result=$(codex login status 2>&1); then
        echo logged_in
    elif [ "$?" = 1 ] && [ "${result%$'\r'}" = 'Not logged in' ]; then
        echo not_logged_in
    elif [[ $result = *'Error loading configuration'* ]]; then
        echo bad_config
    else
        # 读不到登录资料时不能发新码，也不把诊断或账号信息传回去。
        echo unknown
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

# 等本人在网页上确认，最多 15 分钟。
_codex_login_wait() (
    trap '' HUP
    umask 077
    local dir info pid started=$SECONDS
    dir="$(hive_home)/login"
    codex login --device-auth >"$dir/output" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        # 首次回包可能丢失。只保留本轮核实过的两项，结束即删除。
        if [ -s "$dir/output" ]; then
            info=$(_codex_device_info "$dir/output") || info=
            if [ -n "$info" ]; then
                printf '%s\n' "$info" >"$dir/code.tmp" && mv "$dir/code.tmp" "$dir/code" && rm "$dir/output"
            fi
        fi
        if (( SECONDS - started >= 900 )) ||
            { (( SECONDS - started >= 30 )) && [ -e "$dir/output" ]; }; then
            kill "$pid" 2>/dev/null
            break
        fi
        sleep 1
    done
    wait "$pid" || :
    rm -f "$dir/output" "$dir/code" "$dir/code.tmp"
)

# Windows 上由系统另外启动，接过前台留下的锁。
worker_codex_login_wait() {
    local lock
    lock="$(hive_home)/login/lock.d"
    PATH="$(worker_codex_path):$PATH"
    mv "$lock/$1" "$lock/$$" || return 1
    hive_on_exit hive_unlock "$lock"
    _codex_login_wait </dev/null >/dev/null 2>&1
}

worker_codex_login_start() (
    umask 077
    local dir started monitor
    dir="$(hive_home)/login"
    mkdir -p "$dir" && chmod 700 "$dir" || die "无法创建工蜂的登录目录。"
    hive_lock "$dir/lock.d" || {
        [ -d "$dir/lock.d" ] || die "无法打开登录锁。"
        if [ -s "$dir/code" ]; then cat "$dir/code"; else echo busy; fi
        return 0
    }
    hive_on_exit hive_unlock "$dir/lock.d"
    PATH="$(worker_codex_path):$PATH"
    command -v codex >/dev/null 2>&1 || die "请先安装 Codex。"
    rm -f "$dir/code" || return 1
    case $(worker_codex_status) in
        logged_in) echo logged_in; return 0 ;;
        not_logged_in) : ;;
        *) echo unknown; return 0 ;;
    esac
    : >"$dir/output" || die "无法写入登录信息。"
    # 断开 SSH 后继续等待授权。只向蜂王返回校验过的网址和验证码。
    if hive_on_windows; then
        # 另外启动的程序接手这把锁，再把自己的编号写进去
        hive_detach "exec \"\$HOME/.hive/bin/hive\" _worker codex-login-wait $$" || die "没能开始登录，请重试。"
        for ((started=SECONDS; SECONDS - started < 20; )); do [ -f "$dir/lock.d/$$" ] || break; sleep 0.2; done
        [ ! -f "$dir/lock.d/$$" ] || die "没能开始登录，请重试。"
        for monitor in "$dir/lock.d"/[0-9]*; do monitor=${monitor##*/}; done
    else
        _codex_login_wait </dev/null >/dev/null 2>&1 &
        monitor=$!
        mv "$dir/lock.d/$$" "$dir/lock.d/$monitor" || die "无法保存登录进程编号。"
    fi
    started=$SECONDS
    trap - EXIT
    while (( SECONDS - started < 30 )); do
        if [ -s "$dir/code" ]; then cat "$dir/code"; return; fi
        kill -0 "$monitor" 2>/dev/null || break
        sleep 0.2
    done
    die "没拿到有效的 OpenAI 登录网址和验证码，请检查工蜂网络和设备码登录设置。"
)

worker_codex_login_poll() (
    local dir
    dir="$(hive_home)/login"
    if [ -d "$dir" ]; then
        hive_lock "$dir/lock.d" || {
            [ -d "$dir/lock.d" ] || die "无法检查登录进度。"
            echo pending
            return 0
        }
        hive_on_exit hive_unlock "$dir/lock.d"
    fi
    case $(worker_codex_status) in
        logged_in) echo logged_in ;;
        not_logged_in) echo failed ;;
        *) echo unknown ;;
    esac
)

worker_main() {
    local action=${1:-}
    [ "$#" -ge 1 ] || die "缺少工蜂命令。"
    shift
    case $action in
        offset) { [ "$#" = 4 ] || [ "$#" = 5 ]; } && worker_asset "$@" ;;
        receive) [ "$#" = 6 ] && worker_asset "$@" ;;
        codex-status) worker_codex_status "$@" ;;
        codex-login-start) worker_codex_login_start "$@" ;;
        codex-login-wait) [ "$#" = 1 ] && worker_codex_login_wait "$1" ;;
        codex-login-poll) worker_codex_login_poll "$@" ;;
        *) die "不认识这个工蜂命令。" ;;
    esac
}
