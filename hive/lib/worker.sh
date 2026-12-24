# shellcheck shell=bash
# 工蜂端。只在调用时改 PATH 和权限掩码。
worker_codex_ready() (
    local root target sha version entry="$HOME/.local/bin/codex" dir
    root="$(hive_home)/opt/codex"
    asset "$1" || return 1
    dir=${2:-$root/$version}
    if [ "$#" = 1 ]; then
        ! _codex_own_ready || return 0
        [ "$(readlink "$entry")" = "$root/current/bin/codex" ] &&
            [ "$(readlink "$root/current")" = "$version" ] || return 1
    fi
    [ -x "$dir/bin/codex" ] && [ -x "$dir/bin/codex-code-mode-host" ] && [ -x "$dir/codex-path/rg" ] &&
        [ "$(cat "$dir/.sha256" 2>/dev/null)" = "$sha" ] &&
        [ "$(json_get "$dir/codex-package.json" target)" = "$target" ] &&
        [ "$(json_get "$dir/codex-package.json" version)" = "$version" ] &&
        [ "$("$dir/bin/codex" --version)" = "codex-cli $version" ]
)

# 本人自己装的 Codex 不覆盖。够新就直接用它，0.179 是实测过的最旧一版。
_codex_own_version() {
    local entry="$HOME/.local/bin/codex" pattern='^codex-cli ([0-9]+\.[0-9]+\.[0-9]+)'
    [ -e "$entry" ] && [ "$(readlink "$entry")" != "$(hive_home)/opt/codex/current/bin/codex" ] &&
        [[ $("$entry" --version 2>/dev/null </dev/null) =~ $pattern ]] && echo "${BASH_REMATCH[1]}"
}

_codex_own_ready() {
    local version minor
    version=$(_codex_own_version) || return 1
    minor=${version#*.}
    (( 10#${version%%.*} > 0 || 10#${minor%%.*} >= 179 ))
}

# 太旧或打不开的，请本人处理。退出码 2 的含义见 _disk_full。
worker_codex_own() {
    local entry="$HOME/.local/bin/codex" backup=codex-old i=0 move version
    [ -e "$entry" ] || [ -L "$entry" ] || return 0
    [ "$(readlink "$entry")" != "$(hive_home)/opt/codex/current/bin/codex" ] || return 0
    ! _codex_own_ready || return 0
    while [ -e "$HOME/.local/bin/$backup" ] || [ -L "$HOME/.local/bin/$backup" ]; do
        i=$((i+1))
        backup=codex-old-$i
    done
    move="mv -n ~/.local/bin/codex ~/.local/bin/$backup"
    if version=$(_codex_own_version); then
        printf '出错了：工蜂上原来的 Codex 是 %s 版，太旧了，我没有动它。请在那台 Mac 的“终端”里运行 codex update ，再告诉我“重试”。更新不了，就改成运行 %s ，再告诉我“重试”。\n' "$version" "$move" >&2
    else
        printf '出错了：工蜂上已有另一份 Codex，我没有动它。请在那台 Mac 的“终端”里运行 %s ，再告诉我“重试”。\n' "$move" >&2
    fi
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

# 等本人在主力电脑的网页上登录，最多 10 分钟。open 没了就停。
_codex_login_wait() (
    trap '' HUP
    umask 077
    local dir url pid started=$SECONDS
    dir="$(hive_home)/login"
    # 走 Codex 给其他软件留的接口：只给出登录网址，不在工蜂上打开浏览器，也不用抄验证码。
    {
        printf '%s\n' '{"id":1,"method":"initialize","params":{"clientInfo":{"name":"hivelan","title":"HiveLAN","version":"1"}}}' \
            '{"method":"initialized"}' '{"id":2,"method":"account/login/start","params":{"type":"chatgpt"}}'
        while [ -e "$dir/open" ]; do sleep 1; done
    } | codex app-server >"$dir/output" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && [ -e "$dir/open" ] && (( SECONDS - started < 600 )); do
        if [ ! -e "$dir/url" ]; then
            url=$(sed -n 's/.*"authUrl":"\([^"]*\)".*/\1/p' "$dir/output")
            [ -z "$url" ] || { printf '%s\n' "$url" >"$dir/url.tmp" && mv "$dir/url.tmp" "$dir/url"; }
        fi
        # 浏览器收到登录结果以后，它才报完成
        ! grep -q '"method":"account/login/completed"' "$dir/output" || break
        sleep 1
    done
    rm -f "$dir/open"
    kill "$pid" 2>/dev/null
    wait "$pid" || :
    rm -f "$dir/output" "$dir/url" "$dir/url.tmp"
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

# 每次都换一张新网页。上次没登录完的先停下。
worker_codex_login_start() (
    umask 077
    local dir started=$SECONDS monitor
    dir="$(hive_home)/login"
    mkdir -p "$dir" && chmod 700 "$dir" || die "无法创建工蜂的登录目录。"
    rm -f "$dir/open"
    until hive_lock "$dir/lock.d"; do
        (( SECONDS - started < 10 )) || { echo busy; return 0; }
        sleep 0.2
    done
    hive_on_exit hive_unlock "$dir/lock.d"
    PATH="$(worker_codex_path):$PATH"
    command -v codex >/dev/null 2>&1 || die "请先安装 Codex。"
    case $(worker_codex_status) in
        logged_in) echo logged_in; return 0 ;;
        not_logged_in) : ;;
        *) echo unknown; return 0 ;;
    esac
    rm -f "$dir/url" && : >"$dir/output" && : >"$dir/open" || die "无法写入登录信息。"
    # 断开 SSH 后继续等本人登录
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
        if [ -s "$dir/url" ]; then cat "$dir/url"; return; fi
        kill -0 "$monitor" 2>/dev/null || break
        sleep 0.2
    done
    rm -f "$dir/open"
    die "Codex 没给出登录网址。"
)

worker_codex_login_poll() (
    local dir ended=failed
    dir="$(hive_home)/login"
    # 先看登录进程还在不在，再查结果。反过来的话，刚好在中间登录成功会被说成失败。
    if [ -d "$dir" ]; then
        if hive_lock "$dir/lock.d"; then
            hive_on_exit hive_unlock "$dir/lock.d"
        else
            [ -d "$dir/lock.d" ] || die "无法检查登录进度。"
            ended=pending
        fi
    fi
    case $(worker_codex_status) in
        logged_in) echo logged_in ;;
        not_logged_in) echo "$ended" ;;
        # 正在写登录资料时可能只读到一半，写完再看
        *) if [ "$ended" = pending ]; then echo pending; else echo unknown; fi ;;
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
