# 工蜂端。准备项目时由前台持锁，启动任务后把锁交给后台进程。
worker_lock() {
    local lock="$(hive_home)/task.lock.d"
    hive_lock "$lock" || return 1
    trap "hive_unlock $(shell_quote "$lock")" EXIT
}

worker_repo() {
    local LC_ALL=C
    case $1 in ''|*[!A-Za-z0-9._-]*) die "项目名不正确。" ;; esac
    printf '%s/hive/repos/%s.git\n' "$HOME" "$1"
}

worker_prepare() (
    local repo
    repo=$(worker_repo "$1") || return 1
    worker_lock || die "工蜂正在干活，请稍后再试。"
    mkdir -p "$HOME/hive/repos" || die "无法创建仓库目录。"
    git init --bare -q "$repo" || die "工蜂无法创建项目仓库。"
    git --git-dir="$repo" config receive.shallowUpdate true || die "无法设置工蜂仓库接收浅克隆。"
)

worker_start() {
    local id=$1 project=$2 name=$3 base=$4 dir=$5 work=$6 repo
    valid_name "$name" || die "工蜂名不正确。"
    repo=$(worker_repo "$project") || return 1
    [ "$(git --git-dir="$repo" rev-parse --verify refs/heads/queen)" = "$base" ] ||
        die "项目版本已变，请重新派活。"
    mkdir -p "$HOME/hive/work" && mkdir "$dir" || die "无法创建活目录，请检查编号和磁盘。"
    printf '%s\n' "$base" >"$dir/base" &&
        git --git-dir="$repo" config --local user.name "hive-$name" &&
        git --git-dir="$repo" config --local user.email hive@localhost &&
        git --git-dir="$repo" worktree add -q -b "hive/$id" "$work" "$base" ||
        die "无法在工蜂上建立工作目录。"
}

worker_launch() (
    local mode=$1 id=$2 dir work prompt pid cleanup lock="$(hive_home)/task.lock.d"
    dir="$(hive_home)/tasks/$id"
    work="$HOME/hive/work/$id"
    worker_lock || die "工蜂正在干活，请稍后再试。"
    mkdir -p "$(hive_home)/tasks" || die "无法创建活目录。"
    prompt=$(mktemp "$(hive_home)/tasks/prompt.XXXXXXXX") || die "无法创建任务说明。"
    cleanup="rm -f $(shell_quote "$prompt"); hive_unlock $(shell_quote "$lock")"
    trap "$cleanup" EXIT
    cat >"$prompt" && grep -q '[^[:space:]]' "$prompt" || die "任务说明不能为空。"
    if [ "$mode" = start ]; then
        worker_start "$id" "$3" "$4" "$5" "$dir" "$work" || return 1
    else
        [ -d "$work" ] && [ -s "$dir/session" ] || die "找不到原来的工作目录或对话编号，无法接着干。"
        hive_lock "$dir/state.lock" || die "正在更新任务状态，请稍后再试。"
        trap "hive_unlock $(shell_quote "$dir/state.lock"); $cleanup" EXIT
    fi
    mv "$prompt" "$dir/prompt.txt" &&
        rm -f "$dir/last.txt" "$dir/finished" "$dir/exit_code" &&
        printf '%s\n' "$$" >"$dir/pid" &&
        date +%s >"$dir/started" && printf 'running\n' >"$dir/status" ||
        die "无法保存任务。"
    nohup caffeinate -i "$(hive_home)/bin/hive" _worker run "$id" "$mode" \
        </dev/null >"$dir/stderr.log" 2>&1 &
    pid=$!
    mv "$lock/$$" "$lock/$pid" || die "无法把锁交给任务进程。"
    printf '%s\n' "$pid" >"$dir/pid.new" && mv "$dir/pid.new" "$dir/pid" || die "无法保存进程编号。"
)

worker_prompt() {
    cat <<'PROMPT'
你是工蜂，只在当前工作目录里完成下面的任务。
不要执行 git commit 或 git push，结束后系统会自动提交。
不要连接别的电脑派活。最后用几句话说明改了什么、怎么验证的。

PROMPT
    cat "$1/prompt.txt"
}

worker_session() {
    local dir=$1 event type session
    while IFS= read -r event; do
        case $event in *thread.started*) ;; *) continue ;; esac
        printf '%s\n' "$event" >"$dir/event.json" || return 1
        type=$(json_get "$dir/event.json" type) || continue
        [ "$type" = thread.started ] || continue
        session=$(json_get "$dir/event.json" thread_id) || continue
        case $session in ''|-*|*[!a-zA-Z0-9_-]*) continue ;; esac
        printf '%s\n' "$session" >"$dir/session" || return 1
        break
    done <"$dir/events.jsonl"
    rm -f "$dir/event.json"
}

worker_codex_exec() {
    local dir=$1 mode=$2 session
    local options=(--json --skip-git-repo-check --dangerously-bypass-approvals-and-sandbox -o "$dir/last.txt")
    if [ "$mode" = resume ]; then
        session=$(cat "$dir/session") || return 1
        # resume 没有 -C 参数，由调用方先进入原工作目录。
        codex exec resume "${options[@]}" "$session" -
    else
        codex exec "${options[@]}" -C "$PWD" -
    fi
}

worker_commit() {
    [ "$(git symbolic-ref --short HEAD)" = "hive/$1" ] || return 1
    git add -A || return 1
    git diff --cached --quiet && return 0
    [ "$?" = 1 ] || return 1
    git commit -qm "工蜂完成 $1 的一轮工作"
}

worker_finish() {
    local dir=$1 rc=$2 state=$3
    printf '%s\n' "$rc" >"$dir/exit_code" &&
        date +%s >"$dir/finished" &&
        printf '%s\n' "$state" >"$dir/status.new" &&
        mv "$dir/status.new" "$dir/status" || die "无法保存结束状态。"
}

worker_run() {
    local id=$1 mode=$2 dir rc=1 state=failed
    dir="$(hive_home)/tasks/$id"
    if cd "$HOME/hive/work/$id"; then
        worker_prompt "$dir" | worker_codex_exec "$dir" "$mode" >"$dir/events.jsonl"
        rc=$?
        worker_session "$dir" || warn "没有保存对话编号。"
        worker_commit "$id" || { warn "自动提交失败。"; rc=1; }
    fi
    if [ "$rc" = 0 ]; then state=done; fi
    worker_finish "$dir" "$rc" "$state"
    hive_unlock "$(hive_home)/task.lock.d"
    return "$rc"
}

# show 和 status 都从这里读状态。进程消失后再核对一次，避免覆盖刚完成或续跑的结果。
worker_state() {
    local dir=$1 state
    state=$(cat "$dir/status") || return 1
    if [ "$state" = running ] && ! hive_alive "$(cat "$dir/pid" 2>/dev/null)" &&
        hive_lock "$dir/state.lock"; then
        state=$(cat "$dir/status")
        if [ "$state" = running ] && ! hive_alive "$(cat "$dir/pid" 2>/dev/null)"; then
            printf '\n任务进程已退出，未留下结束状态。\n' >>"$dir/stderr.log"
            state=failed
            worker_finish "$dir" 1 "$state"
        fi
        hive_unlock "$dir/state.lock"
    fi
    say "$state"
}

worker_status() {
    local id=$1 dir state start end head committed=无
    dir="$(hive_home)/tasks/$id"
    [ -f "$dir/status" ] || die "工蜂上没有这个活。"
    state=$(worker_state "$dir") || return 1
    start=$(cat "$dir/started") || return 1
    if [ "$state" = running ]; then
        end=$(date +%s)
    else
        end=$(cat "$dir/finished") || return 1
    fi
    head=$(git -C "$HOME/hive/work/$id" rev-parse HEAD) || die "无法读取工作目录。"
    if [ "$head" != "$(cat "$dir/base")" ]; then committed=有; fi
    say "状态：$state"
    say "用时：$((end - start)) 秒"
    say "提交：$committed"
    if [ "$state" != running ]; then
        say "退出码：$(cat "$dir/exit_code")"
        if [ "$state" = failed ] && [ -s "$dir/stderr.log" ]; then
            say "工蜂报错（最后 20 行）："
            tail -n 20 "$dir/stderr.log" | LC_ALL=C tr -d '\000-\011\013-\037\177'
            printf '\n'
        fi
        if [ -s "$dir/last.txt" ]; then
            say "工蜂最后的回复（仅供参考）："
            cat "$dir/last.txt"
            printf '\n'
        fi
    fi
}

worker_list() {
    local file dir state
    for file in "$(hive_home)"/tasks/*/status; do
        [ -f "$file" ] || continue
        dir=${file%/status}
        state=$(worker_state "$dir") || continue
        if [ "${1:-}" = running ] && [ "$state" != running ]; then continue; fi
        say "${dir##*/} $state"
    done
}

worker_main() {
    local action=${1:-}
    [ "$#" -ge 1 ] || die "缺少工蜂命令。"
    shift
    case $action in
        start|run|status|resume) valid_task_id "${1:-}" || die "活编号格式不对。" ;;
        codex-*) source "$(hive_home)/lib/worker_agents.sh" || die "无法加载工蜂 Codex 模块。" ;;
    esac
    case $action in
        prepare) [ "$#" = 1 ] || die "缺少项目名。"; worker_prepare "$1" ;;
        idle) ( worker_lock ) ;;
        start) [ "$#" = 4 ] || die "派活参数不完整。"; worker_launch start "$@" ;;
        run) [ "$#" = 2 ] || die "运行参数不完整。"; worker_run "$@" ;;
        status) worker_status "$1" ;;
        resume) worker_launch resume "$1" ;;
        list) worker_list "$@" ;;
        codex-install) worker_codex_install "$@" ;;
        codex-status) worker_codex_status "$@" ;;
        codex-login-start) worker_codex_login_start "$@" ;;
        codex-login-poll) worker_codex_login_poll "$@" ;;
        *) die "不认识这个工蜂命令。" ;;
    esac
}
