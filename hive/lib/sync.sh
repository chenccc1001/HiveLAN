# 已冻结，派活改用 Orca
# 由 hive 入口在 set -u 下加载。蜂王主动推、主动取，工蜂不用知道蜂王地址。

# 本次同步跳过项目的钩子和文件监视器，不改用户的 Git 配置。
queen_git() {
    git -c core.hooksPath=/dev/null -c core.fsmonitor= "$@"
}

sync_project() {
    printf '%s\n' "${1##*/}" | sed 's/[^A-Za-z0-9._-]/-/g'
}

# 独立的暂存区，连未跟踪的文件一起保存。用户的分支、暂存和工作目录不动。
sync_snapshot() (
    local dir tree
    dir=$(mktemp -d) || return 1
    trap 'rm -rf "$dir"' EXIT
    export GIT_INDEX_FILE="$dir/index"
    queen_git read-tree "$1" && queen_git add -A || return 1
    tree=$(queen_git write-tree) || return 1
    queen_git -c user.name=hive-queen -c user.email=hive@localhost \
        commit-tree "$tree" -p "$1" -m '派活时的临时快照'
)

# 测试时前缀直接指向假工蜂的 hive/repos 目录。
sync_git() (
    local name=$1 project=$2 url
    shift 2
    if [ -n "${HIVE_GIT_URL_PREFIX:-}" ]; then
        url="${HIVE_GIT_URL_PREFIX%/}/$project.git"
    else
        url="hive-$name:hive/repos/$project.git"
        GIT_SSH_COMMAND=$(hive_git_ssh) || return 1
        export GIT_SSH_COMMAND
    fi
    # 只传指定分支，不递归访问子模块或同步额外标签。
    case $1 in
        push) queen_git push --no-verify -q --no-follow-tags --recurse-submodules=no "$url" "+$2:refs/heads/queen" ;;
        fetch) queen_git fetch -q --no-tags --no-recurse-submodules "$url" "refs/heads/$2:refs/heads/$3" ;;
    esac
)

sync_push() {
    remote_hive "$1" prepare "$2" </dev/null || die "工蜂 $1 无法准备项目，请检查连接和磁盘空间。"
    sync_git "$1" "$2" push "$3" </dev/null || die "推送项目到工蜂 $1 失败。"
}

sync_fetch() {
    local dest="hive/$1/$3" trees
    trees=$(queen_git worktree list --porcelain) || die "无法检查本地分支。"
    if grep -Fxq "branch refs/heads/$dest" <<< "$trees"; then
        die "$dest 已在本机检出，请先在对应工作目录切回原分支，再运行 hive fetch $3。"
    fi
    sync_git "$1" "$2" fetch "hive/$3" "$dest" || die "取回失败，请检查工蜂连接和本地分支。"
    say "已取回到 ${dest}，未合并。"
    say "先检查再决定合并；工蜂的代码不要在蜂王这台运行。"
    # queen 会随下一次派活移动。对比本次派活时的 queen，不占用用户同名分支。
    queen_git merge-base --is-ancestor "$4" "refs/heads/$dest" || die "取回的分支和派活时的起点不符。"
    queen_git diff --stat --no-ext-diff --no-textconv "$4...refs/heads/$dest" -- || die "无法统计改动。"
}
