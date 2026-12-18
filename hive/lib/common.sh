# 供 bin/hive 和各模块共用。加载时只定义函数。
say()  { printf '%s\n' "$*"; }
warn() { printf '提示：%s\n' "$*" >&2; }
die()  { printf '出错了：%s\n' "$*" >&2; exit 1; }

hive_home() { printf '%s\n' "${HIVE_HOME:-$HOME/.hive}"; }

load_config() {
    local file
    file="$(hive_home)/config"
    [ -f "$file" ] || die "请先运行 hive init 初始化蜂王。"
    source "$file" || die "读取蜂王配置失败，请检查 config。"
}

valid_name() {
    local LC_ALL=C
    case ${1:-} in
        ''|-*|*[!a-z0-9-]*) return 1 ;;
    esac
    [ "${#1}" -le 16 ]
}

valid_task_id() {
    local LC_ALL=C pattern='^t[0-9]{6}-[0-9]{6}-[0-9a-f]{4}$'
    [[ ${1:-} =~ $pattern ]]
}

worker_conf() {
    local file
    valid_name "${1:-}" || die "工蜂名不正确，请运行 hive list 查看。"
    file="$(hive_home)/workers/$1.conf"
    [ -f "$file" ] || die "找不到工蜂 $1，请先运行 hive add $1。"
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
        ssh -F "$(hive_home)/ssh_config" -o BatchMode=yes "hive-$1" -- "$2"
    fi
}

hive_ssh() {
    hive_ssh_stdin "$1" "$2" </dev/null
}

hive_git_ssh() {
    printf 'ssh -F %s -o BatchMode=yes\n' "$(shell_quote "$(hive_home)/ssh_config")"
}

remote_hive() {
    local name=$1 arg cmd='~/.hive/bin/hive _worker'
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
