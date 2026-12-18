# 已冻结，派活改用 Orca
# 蜂王端。发给工蜂的参数只用名字、编号和版本，任务正文始终走标准输入。
task_choose_worker() {
    local file name
    for file in "$(hive_home)"/workers/*.conf; do
        [ -f "$file" ] || continue
        name=${file##*/}
        name=${name%.conf}
        valid_name "$name" || continue
        remote_hive "$name" idle </dev/null >/dev/null 2>&1 || continue
        [ "$(agents_status "$name" </dev/null)" = logged_in ] || continue
        printf '%s\n' "$name"
        return 0
    done
    return 1
}

task_deliver() {
    local prompt=$1
    shift
    if [ "$prompt" = - ]; then
        remote_hive "$@"
    else
        printf '%s\n' "$prompt" | remote_hive "$@"
    fi
}

cmd_send() (
    local usage='用法：hive send <工蜂名|auto> [--project <目录>] [--include-uncommitted] <任务|->'
    local name=${1:-} path=. include=no root project base changes answer id file rc
    [ "$#" -ge 2 ] || die "$usage"
    shift
    while [ "$#" -gt 1 ]; do
        case $1 in
            --project) [ "$#" -ge 3 ] || die "$usage"; path=$2; shift 2 ;;
            --include-uncommitted) include=yes; shift ;;
            --) shift; break ;;
            *) die "$usage" ;;
        esac
    done
    [ "$#" = 1 ] && [ -n "$1" ] || die "$usage"
    case $1 in --project|--include-uncommitted) die "$usage" ;; esac
    load_config
    root=$(queen_git -C "$path" rev-parse --show-toplevel 2>/dev/null) || die "请在 Git 项目里派活，或用 --project 指定项目目录。"
    cd "$root" || die "无法进入项目目录。"
    project=$(sync_project "$root") || die "无法读取项目名。"
    base=$(queen_git rev-parse --verify HEAD 2>/dev/null) || die "项目还没有提交，请先提交一次。"
    changes=$(queen_git status --porcelain --untracked-files=normal) || die "无法检查未提交的改动。"
    if [ -n "$changes" ]; then
        if [ "$include" = yes ]; then
            base=$(sync_snapshot "$base") || die "无法保存临时快照。"
        elif ! grep -qv '^?? ' <<< "$changes"; then
            warn "有未跟踪的文件，这次只发送已提交的版本。要一起发送请加 --include-uncommitted。"
        else
            warn "有未提交的改动。要先提交吗？也可以加 --include-uncommitted 发送临时快照。"
            [ -t 0 ] && [ "$1" != - ] || die "请先提交或用 --include-uncommitted 再派活。"
            printf '回车退出去提交，输入 n 只发送已提交的版本：[Y/n] ' >&2
            read -r answer || return 1
            case $answer in n|N) ;; *) say "已取消派活。"; return 1 ;; esac
        fi
    fi
    if [ "$name" = auto ]; then
        name=$(task_choose_worker) || die "没有在线、空闲且已登录 Codex 的工蜂，请用 hive list 检查。"
    fi
    worker_conf "$name"
    sync_push "$name" "$project" "$base"
    id=$(printf 't%s-%04x' "$(date +%y%m%d-%H%M%S)" "$((RANDOM * 2 + RANDOM % 2))")
    mkdir -p "$(hive_home)/tasks" || die "无法创建活目录。"
    file="$(hive_home)/tasks/$id.conf"
    # 路径可能有空格或引号。只保存蜂王本地生成的值，不执行工蜂返回的内容。
    ( set -C
      printf 'WORKER=%q\nPROJECT=%q\nAGENT=codex\nBRANCH=hive/%s\nCREATED=%q\nROOT=%q\nBASE=%s\n' \
          "$name" "$project" "$id" "$(now_iso)" "$root" "$base" >"$file"
    ) || die "无法保存活编号，请重试。"
    task_deliver "$1" "$name" start "$id" "$project" "$name" "$base" || {
        rc=$?
        # SSH 断开时工蜂可能已经接手，保留编号供核实，避免重复派活。
        if [ "$rc" = 255 ]; then
            die "连接中断，请先用 hive show $id 核实工蜂是否已经接手。"
        fi
        rm -f "$file"
        die "派活失败，请检查工蜂 $name 的状态。"
    }
    say "已派给 ${name}，活编号 $id"
)

task_load() {
    local file
    valid_task_id "$1" || die "活编号格式不对，请用 hive tasks 查看。"
    file="$(hive_home)/tasks/$1.conf"
    [ -f "$file" ] || die "没有这个活，请用 hive tasks 查看。"
    source "$file" || die "读取活记录失败。"
}

cmd_tasks() {
    local file id WORKER PROJECT AGENT BRANCH CREATED ROOT BASE found=no
    load_config
    for file in "$(hive_home)"/tasks/*.conf; do
        [ -f "$file" ] || continue
        id=${file##*/}
        id=${id%.conf}
        task_load "$id"
        say "$id  $WORKER  $PROJECT  $CREATED"
        found=yes
    done
    if [ "$found" = no ]; then say "还没派过活。"; fi
}

cmd_show() {
    local WORKER PROJECT AGENT BRANCH CREATED ROOT BASE
    [ "$#" = 1 ] || die "用法：hive show <活编号>"
    load_config
    task_load "$1"
    say "$1  $WORKER  $PROJECT"
    remote_hive "$WORKER" status "$1" </dev/null || die "无法查询，请检查工蜂 $WORKER 和活编号。"
}

cmd_more() {
    local WORKER PROJECT AGENT BRANCH CREATED ROOT BASE
    [ "$#" = 2 ] && [ -n "$2" ] || die "用法：hive more <活编号> <补充|->"
    load_config
    task_load "$1"
    task_deliver "$2" "$WORKER" resume "$1" || die "无法继续，请用 hive show $1 查看。"
    say "工蜂 $WORKER 已接着干，活编号 $1"
}

cmd_fetch() (
    local WORKER PROJECT AGENT BRANCH CREATED ROOT BASE
    [ "$#" = 1 ] || die "用法：hive fetch <活编号>"
    load_config
    task_load "$1"
    cd "$ROOT" && [ "$(queen_git rev-parse --show-toplevel)" = "$ROOT" ] || die "找不到原来的项目目录。"
    sync_fetch "$WORKER" "$PROJECT" "$1" "$BASE"
)
