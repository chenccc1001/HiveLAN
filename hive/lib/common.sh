# shellcheck shell=bash
# 供 bin/hive 和各模块共用。加载时只定义函数。
say()  { printf '%s\n' "$*"; }
warn() { printf '提示：%s\n' "$*" >&2; }
die()  { printf '出错了：%s\n' "$*" >&2; exit 1; }

hive_home() { printf '%s\n' "${HIVE_HOME:-$HOME/.hive}"; }

# Bash 3.2 异常退出时可能先释放局部变量，注册时就逐个转义并固定参数。
hive_on_exit() {
    local cleanup
    printf -v cleanup '%q ' "$@" || return 1
    # 清理命令须在本函数返回前确定，不能延后读取 cleanup。
    # shellcheck disable=SC2064
    trap "$cleanup" EXIT
}

# 蜂王和工蜂共用。先在同一卷解包，确认新入口能加载完整模块，再切换。
hive_stage() (
    umask 077
    cd "$1" || exit 1
    [ ! -L lib ] && [ ! -L bin ] && [ ! -d bin/hive ] && [ ! -d VERSION ] || exit 1
    local stage
    stage=$(mktemp -d .upgrade.XXXXXXXX) || exit 1
    hive_on_exit find "$stage" -depth -delete
    tar -xf - -C "$stage" && [ -s "$stage/VERSION" ] &&
        chmod 600 "$stage/VERSION" && chmod 700 "$stage/bin/hive" "$stage/lib" "$stage"/lib/*.sh &&
        "$stage/bin/hive" help >/dev/null && mkdir -p bin || exit 1

    if [ -d lib ]; then
        # macOS 的 mv 不能覆盖非空目录。用系统自带的脚本桥调用 RENAME_SWAP，
        # 旧目录换到暂存区，随暂存区一起清理。
        /usr/bin/osascript -l JavaScript -e '
            function run(args) {
                ObjC.bindFunction("renamex_np", ["int", ["char *", "char *", "unsigned int"]])
                if ($.renamex_np(args[0], "lib", 2) !== 0) throw Error("无法交换模块目录")
            }' "$stage/lib" || exit 1
    else
        [ ! -e lib ] && mv "$stage/lib" lib || exit 1
    fi
    mv -f "$stage/bin/hive" bin/hive && mv -f "$stage/VERSION" VERSION
)

hive_alive() {
    [[ $1 =~ ^[1-9][0-9]*$ ]] && kill -0 "$1" 2>/dev/null
}

# 旧版 macOS 没有可用的 lockf。用目录互斥，文件名记录持有者的 PID。
# 回收时只删看到的旧 PID，避免两个进程同时回收时删掉新锁。
hive_lock() {
    local lock=$1 marker
    if ! mkdir "$lock" 2>/dev/null; then
        [ -d "$lock" ] || return 1
        for marker in "$lock"/[0-9]*; do
            if [ -f "$marker" ]; then
                hive_alive "${marker##*/}" && return 1
                rm "$marker" 2>/dev/null || return 1
            else
                # 刚建好目录时可能还没写入 PID。只回收此前异常退出留下的空目录。
                [ -n "$(find "$lock" -type d -mmin +1 -print 2>/dev/null)" ] || return 1
            fi
        done
        rmdir "$lock" 2>/dev/null && mkdir "$lock" 2>/dev/null || return 1
    fi
    : >"$lock/$$" || return 1
}

hive_unlock() {
    # 锁已交给后台进程时，前台退出不再清理。
    [ -f "$1/$$" ] || return 0
    rm "$1/$$" 2>/dev/null && rmdir "$1" 2>/dev/null
}

load_config() {
    local file
    file="$(hive_home)/config"
    [ -f "$file" ] || die '请先告诉我“设置主力机”。'
    # 本机生成的配置文件，仓库中没有固定路径。
    # shellcheck source=/dev/null
    source "$file" || die "读取蜂王配置失败，请检查 config。"
}

valid_name() {
    local LC_ALL=C
    case ${1:-} in
        ''|-*|*[!a-z0-9-]*) return 1 ;;
    esac
    [ "${#1}" -le 16 ]
}

worker_conf() {
    local file
    valid_name "${1:-}" || die '工蜂名不正确，请告诉我“查看工蜂”。'
    file="$(hive_home)/workers/$1.conf"
    [ -f "$file" ] || die "找不到工蜂 $1，请告诉我"'“再接入一台电脑”。'
    # 本机生成的配置文件，仓库中没有固定路径。
    # shellcheck source=/dev/null
    source "$file" || die "读取工蜂 $1 的配置失败。"
}

shell_quote() {
    local escaped
    escaped=${1//\'/\'\\\'\'}
    printf "'%s'" "$escaped"
}

hive_ssh_stdin() {
    valid_name "$1" || die "工蜂名不正确。"
    if [ -n "${HIVE_SSH_SHIM:-}" ]; then
        "$HIVE_SSH_SHIM" "$1" "$2"
    else
        ssh -E "$(hive_home)/connection.log" -T -F "$(hive_home)/ssh_config" -o BatchMode=yes "hive-$1" -- "$2"
    fi
}

hive_ssh() {
    hive_ssh_stdin "$1" "$2" </dev/null
}

remote_hive() {
    local name=$1 arg cmd=\~'/.hive/bin/hive _worker'
    shift
    for arg in "$@"; do
        cmd="$cmd $(shell_quote "$arg")"
    done
    hive_ssh_stdin "$name" "$cmd"
}

json_get() {
    # 字典返回每行一个键，数组返回元素数。部分系统的 plutil 把错误写到 stdout。
    local value
    value=$(plutil -extract "$2" raw -o - "$1" 2>/dev/null) || return 1
    printf '%s\n' "$value"
}

tailscale_cli() {
    local app=/Applications/Tailscale.app/Contents/MacOS/Tailscale
    if command -v tailscale >/dev/null 2>&1; then
        command -v tailscale
    elif [ -x "$app" ]; then
        printf '%s\n' "$app"
    else
        die "找不到 Tailscale，请先安装并登录。"
    fi
}

now_iso() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }
