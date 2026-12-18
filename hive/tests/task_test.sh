#!/bin/bash
# 只在临时目录建本地 Git 仓库。模拟 SSH 和 Codex，不需要已配对的设备。
set -u
umask 077
fail() { echo "失败：$*" >&2; exit 1; }
reject() {
    if "$@" </dev/null >"$tmp/rejected" 2>&1; then fail "意外成功：$*"; fi
    grep -q 'unbound variable' "$tmp/rejected" && fail "参数未检查：$*"
    return 0
}
contains() { grep -qF -- "$2" "$1" || fail "未找到 $2"; }
src=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/queen" HIVE_HOME="$tmp/queen/.hive" HIVE_SSH_SHIM="$tmp/ssh"
export HIVE_GIT_URL_PREFIX="$tmp/c/hive/repos" GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
project="$HOME/test 'repo"
worker="$tmp/c"
hive="$HIVE_HOME/bin/hive"
mkdir -p "$HIVE_HOME/bin" "$HIVE_HOME/lib" "$HIVE_HOME/workers" "$project/sub" || exit 1
echo HIVE_ROLE=queen >"$HIVE_HOME/config"
cp "$src"/lib/*.sh "$HIVE_HOME/lib/" || exit 1
# 允许各模块汇合前单独跑。汇合后直接使用正式入口和公共函数。
if [ -f "$src/bin/hive" ]; then
    cp "$src/bin/hive" "$hive" || exit 1
else
    cat >"$hive" <<'ENTRY'
#!/bin/bash
set -u
for file in "$HIVE_HOME"/lib/*.sh; do source "$file" || exit 1; done
action=$1
shift
if [ "$action" = _worker ]; then
    export PATH="$HOME/.local/bin:$PATH"
    worker_main "$@"
else
    "cmd_$action" "$@"
fi
ENTRY
fi
if [ ! -f "$HIVE_HOME/lib/common.sh" ]; then
    cat >"$HIVE_HOME/lib/common.sh" <<'COMMON'
say() { echo "$*"; }
warn() { echo "$*" >&2; }
die() { warn "$*"; exit 1; }
hive_home() { echo "$HIVE_HOME"; }
load_config() { source "$HIVE_HOME/config" || exit 1; }
valid_name() { [[ $1 =~ ^[a-z0-9][a-z0-9-]{0,15}$ ]]; }
valid_task_id() { [[ $1 =~ ^t[0-9]{6}-[0-9]{6}-[0-9a-f]{4}$ ]]; }
worker_conf() { valid_name "$1" && [ -f "$HIVE_HOME/workers/$1.conf" ] || die "没有工蜂"; }
remote_hive() {
    local name=$1 cmd='~/.hive/bin/hive _worker' arg
    shift
    for arg in "$@"; do cmd="$cmd $(printf '%q' "$arg")"; done
    "$HIVE_SSH_SHIM" "$name" "$cmd"
}
json_get() { plutil -extract "$2" raw -o - "$1"; }
now_iso() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }
COMMON
fi
if [ ! -f "$HIVE_HOME/lib/agents.sh" ]; then
    echo 'agents_status() { remote_hive "$1" codex-status; }' >"$HIVE_HOME/lib/agents.sh"
fi
if [ ! -f "$HIVE_HOME/lib/worker_agents.sh" ]; then
    echo 'worker_codex_status() { if codex login status; then echo logged_in; else echo not_logged_in; fi; }' >"$HIVE_HOME/lib/worker_agents.sh"
fi
cat >"$HIVE_SSH_SHIM" <<'SHIM'
#!/bin/bash
set -u
case $1 in b|c) ;; *) exit 255 ;; esac
export HOME="$(dirname "$0")/$1"
export HIVE_HOME="$HOME/.hive" CODEX_HOME="$HOME/.codex"
cd "$HOME" || exit 1
if [ -f "$HOME/drop" ] && [[ $2 = *start* ]]; then
    bash -c "$2" || exit 1
    exit 255
fi
exec bash -c "$2"
SHIM
cat >"$tmp/codex" <<'CODEX'
#!/bin/bash
set -u
if [ "$1" = login ]; then [ -f "$HOME/logged-in" ]; exit $?; fi
[ "$1" = exec ] || exit 2
shift
mode=start
if [ "$1" = resume ]; then mode=resume; shift; fi
while [ "$#" -gt 0 ]; do
    case $1 in
        --json) json=y ;;
        --skip-git-repo-check) skip=y ;;
        --dangerously-bypass-approvals-and-sandbox) bypass=y ;;
        -C) [ "$mode" = start ] && [ "$2" = "$PWD" ] || exit 3; cd_arg=y; shift ;;
        -o) last=$2; shift ;;
        test-thread) [ "$mode" = resume ] || exit 4; session=y ;;
        -) break ;;
        *) exit 5 ;;
    esac
    shift
done
[ "$json$skip$bypass" = yyy ] && [ "$#" = 1 ] && [ "$1" = - ] || exit 6
[ "${cd_arg:-}${session:-}" = y ] || exit 7
cat >"$HOME/in"
grep -q '不要执行 git commit' "$HOME/in" || exit 8
echo '{"type":"thread.started","thread_id":"test-thread"}'
if grep -q '等待' "$HOME/in"; then
    for ((i=0; i<200; i++)); do
        [ -f "$HOME/go" ] && break
        sleep .1
    done
    [ -f "$HOME/go" ] || exit 9
fi
if grep -q '故意失败' "$HOME/in"; then
    echo '旧错误' >&2
    for ((i=1; i<=20; i++)); do printf '错误%s\033\007\r\n' "$i" >&2; done
    exit 23
fi
if ! grep -q '只读' "$HOME/in"; then echo "$mode" >>result.txt; fi
echo "完成 $mode" >"$last"
echo '{"type":"turn.completed"}'
CODEX
chmod +x "$hive" "$HIVE_SSH_SHIM" "$tmp/codex" || exit 1
for name in a b c; do
    echo OS=darwin >"$HIVE_HOME/workers/$name.conf"
    mkdir -p "$tmp/$name/.local/bin" || exit 1
    cp "$tmp/codex" "$tmp/$name/.local/bin/" &&
        cp -R "$HIVE_HOME" "$tmp/$name/.hive" || exit 1
done
printf '#!/bin/bash\nexit 64\n' >"$worker/.local/bin/lockf"
cat >"$worker/.local/bin/caffeinate" <<'SH'
#!/bin/bash
[ "$1" = -i ] || exit 1
echo "$5" >>"$HOME/awake"
[ ! -e "$HOME/crash" ] || exit 42
exec /usr/bin/caffeinate "$@"
SH
chmod +x "$worker/.local/bin/"* || exit 1
touch "$worker/logged-in"
wait_for() {
    local i
    for ((i=0; i<100; i++)); do
        "$hive" show "$1" >"$tmp/show" || fail show
        if grep -qF "$2" "$tmp/show"; then return 0; fi
        grep -q running "$tmp/show" || break
        sleep .1
    done
    cat "$tmp/show" "$worker/.hive/tasks/$1/stderr.log" >&2
    fail "没等到 $2"
}

cd "$project" && git init -q &&
    git config user.name queen && git config user.email hive@localhost || exit 1
echo base >file
echo ignored >.gitignore
git add . && git commit -qm base || exit 1
head=$(git rev-parse HEAD)
cd sub || exit 1
reject "$hive" send a 离线
reject "$hive" send c --project "$HOME" 非仓库
reject "$hive" show ../config
reject "$hive" more t000000-000000-abcd 错误
reject "$hive" fetch wrong
reject "$hive" send c -
[ ! -d "$worker/hive/work" ] || fail 空任务创建了工作目录
echo '通过：离线、非仓库、错误编号、空任务'

mkdir "$worker/.hive/task.lock.d" && touch "$worker/.hive/task.lock.d/99999999" || exit 1
touch ../.DS_Store
cat >../.git/hooks/pre-push <<'SH'
#!/bin/bash
touch "$HOME/hook-ran"
exit 1
SH
chmod +x ../.git/hooks/pre-push && git config core.fsmonitor "$project/.git/hooks/pre-push" || exit 1
printf '%s\n' '等待' '原文 $(exit 1)' | "$hive" send auto - >"$tmp/send" 2>"$tmp/notice" || fail send
id=$(awk 'END {print $NF}' "$tmp/send")
dir="$worker/.hive/tasks/$id"
contains "$tmp/notice" 未跟踪
[ ! -e "$worker/hive/work/$id/.DS_Store" ] && [ ! -e "$HOME/hook-ran" ] || fail "发送未跟踪文件或触发钩子"
git config --unset core.fsmonitor && rm ../.DS_Store || exit 1
echo '通过：回收失效锁、跳过 pre-push 和 fsmonitor、未跟踪文件只提示不发送'
contains "$dir/prompt.txt" '原文 $(exit 1)'
"$hive" tasks >"$tmp/tasks" && contains "$tmp/tasks" "$id  c" || fail tasks
wait_for "$id" running
"$HIVE_SSH_SHIM" c '~/.hive/bin/hive _worker list' >"$tmp/list" || fail list
contains "$tmp/list" "$id running"
reject "$hive" more "$id" 忙碌
reject "$hive" send auto 忙碌
reject "$hive" send c 忙碌
touch "$worker/go"
wait_for "$id" done
contains "$worker/awake" "$id"
contains "$tmp/show" '完成 start'
contains "$tmp/show" '提交：有'
contains "$dir/session" test-thread
echo '通过：auto 跳过离线和未登录，running → done，忙碌不重复派活'

echo 追加 | "$hive" more "$id" - || fail more
wait_for "$id" done
contains "$tmp/show" '完成 resume'
contains "$worker/in" 追加
"$hive" fetch "$id" >"$tmp/fetch" || fail fetch
contains "$tmp/fetch" result.txt
contains "$tmp/fetch" '先检查再决定合并'
ref="hive/c/$id"
[ "$(git rev-list --count "$head..$ref")" = 2 ] || fail 提交数
[ "$(git log -1 --format='%an <%ae>' "$ref")" = 'hive-c <hive@localhost>' ] || fail 作者
[ "$(git show "$ref:result.txt")" = "$(printf 'start\nresume')" ] || fail 续跑
[ ! -e ../result.txt ] && [ "$(git rev-parse HEAD)" = "$head" ] || fail 蜂王分支被改
echo '通过：more → fetch，同一对话，两次提交，蜂王分支未动'
git worktree add -q "$tmp/checked" "$ref" || fail "检出分支"
reject "$hive" fetch "$id"
contains "$tmp/rejected" 切回原分支
git worktree remove "$tmp/checked" || exit 1
echo '通过：取回分支在其他工作目录检出时提示切回原分支'

cd "$project" || exit 1
echo staged >file
git add file || exit 1
echo unstaged >file
echo new >new
echo private >ignored
index=$(git write-tree)
reject "$hive" send c 未提交
cd "$HOME" || exit 1
"$hive" send c --project "$project" --include-uncommitted 只读 >"$tmp/send" || fail 快照
next=$(awk 'END {print $NF}' "$tmp/send")
wait_for "$next" done
contains "$tmp/show" '提交：无'
work="$worker/hive/work/$next"
contains "$work/file" unstaged
contains "$work/new" new
[ ! -e "$work/ignored" ] || fail 忽略文件
[ "$(git -C "$project" write-tree)" = "$index" ] && [ "$(git -C "$project" rev-parse HEAD)" = "$head" ] || fail 暂存或分支被改
"$hive" fetch "$next" >"$tmp/fetch" || fail 取回快照
if grep -q 'changed' "$tmp/fetch"; then fail 快照差异; fi
"$hive" fetch "$id" >"$tmp/fetch" && contains "$tmp/fetch" result.txt || fail 再次取回
echo '通过：临时快照、忽略文件、无改动、项目外取回'

"$hive" more "$next" 故意失败 || fail 失败测试
wait_for "$next" failed
contains "$tmp/show" '退出码：23'
contains "$tmp/show" 错误20
if LC_ALL=C grep -Eq '[[:cntrl:]]|旧错误' "$tmp/show"; then fail "错误日志控制字符或超出 20 行"; fi
if grep -q '完成 start' "$tmp/show"; then fail 旧回复; fi
echo '通过：失败状态、退出码和旧回复清理'

touch "$worker/drop"
reject "$hive" send c --project "$project" --include-uncommitted 只读
lost=$(sed -n 's/.*hive show \([^ ]*\) .*/\1/p' "$tmp/rejected")
[ -n "$lost" ] || fail 断线后丢失编号
wait_for "$lost" done
echo '通过：模拟工蜂接手后连接中断，保留编号并查到结果'

rm "$worker/drop" || exit 1
git -C "$project" commit --allow-empty -qm 第二次提交 &&
    git clone -q --depth=1 "file://$project" "$HOME/shallow" || fail "浅克隆"
[ "$(git -C "$HOME/shallow" rev-parse --is-shallow-repository)" = true ] || fail "不是浅克隆"
"$hive" send c --project "$HOME/shallow" 写入 >"$tmp/send" || fail "推送浅克隆"
shallow=$(awk 'END {print $NF}' "$tmp/send")
wait_for "$shallow" done
"$hive" fetch "$shallow" >"$tmp/fetch" && contains "$tmp/fetch" result.txt || fail "取回浅克隆"
echo '通过：浅克隆推送、提交和取回'

touch "$worker/crash"
"$hive" more "$shallow" 中断 || fail "启动中断测试"
wait_for "$shallow" failed
contains "$tmp/show" '任务进程已退出'
[ -s "$worker/.hive/tasks/$shallow/finished" ] || fail 结束时间
rm "$worker/crash"
"$hive" more "$shallow" 恢复 || fail "进程中断后重试"
wait_for "$shallow" done
echo '通过：caffeinate 防睡眠、进程中断改为 failed、显示原因和继续派活'
