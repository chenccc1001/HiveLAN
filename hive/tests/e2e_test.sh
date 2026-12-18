#!/bin/bash
# 在 Mac 上运行 bash hive/tests/e2e_test.sh。只模拟网络、系统管理和 Codex。
# 发布包不匹配时记录失败，换用可用的版本或架构继续联调，最后仍返回非零。
set -u -o pipefail
umask 077
if [ "${1:-}" != --isolated ]; then
    exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C /bin/bash "$0" --isolated
fi
fail() { echo "失败：$*" >&2; exit 1; }
has() { grep -Fq -- "$2" "$1" || fail "$1 缺少 $2"; }
check_queen() {
    cmp "$LAB/original" "$HOME/.ssh/authorized_keys" && [ ! -e "$HOME/.ssh/config" ] ||
        fail "蜂王的 SSH 设置被修改"
}
passed() { check_queen; echo "通过：$*"; }
src=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
[ "$(uname -s)" = Darwin ] || fail "需要 macOS 的 plutil 和 caffeinate"
[ -x "$src/tests/e2e/mock" ] && [ -x "$src/tests/e2e/codex" ] || fail "测试替身不可执行"
LAB=$(mktemp -d /private/tmp/hive-e2e.XXXXXXXX) || exit 1
trap 'rm -rf "$LAB"' EXIT
export LAB TMPDIR="$LAB" HOME="$LAB/queen" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export CODEX_HOME="$HOME/.codex" HIVE_SSH_SHIM="$LAB/bin/ssh-shim" GIT_ALLOW_PROTOCOL=file
export PATH="$LAB/bin:$PATH" RELEASE=https://github.com/hive-a/example/releases/download
unset HIVE_HOME HIVE_TS_VERSION HIVE_GIT_URL_PREFIX
q="$HOME/.hive"
a="$LAB/a/home"
b="$LAB/b/home"
hive="$HOME/.local/bin/hive"
errors=0
mkdir -p "$HOME/.ssh" "$LAB/bin" "$LAB/dist" "$LAB/src" || exit 1
echo '# 原有内容' >"$LAB/original" && cp "$LAB/original" "$HOME/.ssh/authorized_keys" || exit 1
for cmd in curl open ssh-shim tailscale ssh sudo; do
    ln -s "$src/tests/e2e/mock" "$LAB/bin/$cmd" || exit 1
done

# 用完整的本地提交生成邀请网址，可按提交号取出同一份 join.sh。
commit_all() {
    git init -q && git add . && git -c user.name=hive -c user.email=hive@localhost commit -qm 测试 ||
        fail "创建临时 Git 仓库"
}
cd "$LAB/src" && cp -R "$src" hive || exit 1
commit_all
git remote add origin https://github.com/hive-a/example.git || exit 1
REV=$(git rev-parse HEAD) || exit 1
git update-ref refs/remotes/origin/main "$REV" || fail "模拟已推送的版本"
export REV
# install.sh 只接受以大写 Tailscale 结尾的 App 路径，用 bash 的命令缓存指定替身。
app="$LAB/Tailscale.app/Contents/MacOS/Tailscale"
mkdir -p "${app%/*}" && ln -s "$src/tests/e2e/mock" "$app" || exit 1
printf 'hash -p %q tailscale || exit 1\n' "$app" >"$LAB/app.env" || exit 1
BASH_ENV="$LAB/app.env" /bin/bash hive/install.sh || fail install
[ -f "$LAB/status" ] && [ -x "$hive" ] && [ -s "$q/config" ] &&
    [ -s "$q/keys/queen_ed25519" ] && [ -s "$q/keys/swarm_ed25519" ] &&
    [ -s "$HOME/.agents/skills/hive/SKILL.md" ] || fail "安装文件"
has "$HOME/.agents/skills/hive/SKILL.md" "'$hive' invite a"
has "$CODEX_HOME/rules/hive.rules" "$hive"
passed install
"$hive" token fake-api || fail token
token="$q/secrets/tailscale_api_token"
[ "$(cat "$token")" = fake-api ] && [ "$(stat -f %Lp "$token")" = 600 ] || fail "令牌或权限"
passed token

# 从构建脚本读默认版本和清单，不能照着 join.sh 请求的文件名造包。
build="$LAB/src/hive/build/build-tailscale.sh"
VERSION=$(tr -d '[:space:]' <"${build%/build/*}/TS_VERSION")
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "找不到构建默认版本"
export VERSION
cd "$LAB/dist" && touch tailscale tailscaled || exit 1
sed -n '/^ *set -- /p' "$build" | grep -Eo 'tailscaled-\$version-darwin-[[:alnum:]_]+\.tar\.gz' \
    >packages || fail "找不到构建清单"
[ "$(wc -l <packages)" -eq 2 ] || fail "构建清单应包含两种架构"
while read -r package; do
    tar -czf "${package/\$version/$VERSION}" tailscale tailscaled || exit 1
done <packages
shasum -a 256 tailscaled-*.tar.gz >SHA256SUMS || exit 1

# 保留 invite 打印的引号和整条管道。只执行临时仓库和假 API 产生的邀请。
join_worker() {
    local name=$1 arch=$2 r="$LAB/$1" line
    echo "$arch" >"$r/arch" || exit 1
    INVITEE="$name" "$hive" invite "$name" >"$r/invite" || fail "invite $name"
    line=$(grep '^curl ' "$r/invite") || fail "缺少邀请命令"
    [[ $line == "curl -fsSL 'https://raw.githubusercontent.com/hive-a/example/$REV/hive/join.sh' | bash -s -- --name $name "* &&
        $line != *$'\n'* && -s $r/key ]] || fail "邀请网址或参数"
    passed "invite $name"
    HOME="$r/home" CODEX_HOME="$r/home/.codex" HIVE_JOIN_ROOT="$r" HIVE_JOIN_DRYRUN=1 \
        /bin/bash -o pipefail -c "$line" >"$r/log" 2>&1 || return 1
    [ "$(tail -1 "$r/log")" = "HIVE-JOIN-OK name=$name" ] &&
        [ -s "$r/joined" ] && [ ! -e "$r/key" ] || fail "join $name 未完成"
    has "$r/home/.ssh/authorized_keys" "$(cat "$q/keys/queen_ed25519.pub")"
    passed "join $name ($arch)"
}

enroll() {
    local name=$1 arch=$2 r="$LAB/$1" w="$LAB/$1/home" cmd hash conf
    mkdir -p "$r/mock" "$r/tmp" "$w/.ssh" "$w/.local/bin" || exit 1
    cp "$LAB/original" "$w/.ssh/authorized_keys" || exit 1
    for cmd in uname id curl xcode-select git; do
        ln -s "$src/tests/e2e/mock" "$r/mock/$cmd" || exit 1
    done
    # 工蜂只查本机，模拟 DNS 重名。其他管理员操作仍由原有替身核对。
    cat >"$r/mock/sudo" <<'MOCK' || exit 1
#!/bin/bash
set -u
r=$HIVE_JOIN_ROOT
if [[ $* == "-n $r/usr/local/bin/tailscale status --json --peers=false" ]]; then
    [ -s "$r/joined" ] || { echo '{"BackendState":"NeedsLogin"}'; exit 0; }
    host=$(cat "$r/joined")
    printf '{"BackendState":"Running","Self":{"HostName":"%s","DNSName":"%s-1.example.invalid."}}\n' "$host" "$host"
else
    exec "$LAB/bin/sudo" "$@"
fi
MOCK
    chmod +x "$r/mock/sudo" || exit 1
    if ! join_worker "$name" "$arch"; then
        cat "$r/log" >&2
        [ -s "$r/missing" ] && [ ! -e "$r/joined" ] || fail "join $name"
        echo "失败：join $name 请求了清单外的文件 $(cat "$r/missing")" >&2
        errors=$((errors + 1))
        if [ "$name" = a ]; then
            echo "继续验证，临时蜂王改用构建默认版本 $VERSION"
            HIVE_TS_VERSION="$VERSION" "$hive" init || fail "重新指定版本"
        else
            echo "继续验证，改用模拟的 Apple 芯片工蜂"
            arch=arm64
        fi
        join_worker "$name" "$arch" || { cat "$r/log" >&2; fail "重试 join $name"; }
    fi
    ln -s "$r/mock/uname" "$w/.local/bin/uname" &&
        ln -s "$LAB/bin/curl" "$w/.local/bin/curl" || exit 1
    # _worker 会把系统软件目录加回 PATH。若那里已有 Codex，预置替身遮住它。
    if PATH="/opt/homebrew/bin:/usr/local/bin:$PATH" command -v codex >/dev/null; then
        cp "$src/tests/e2e/codex" "$w/.local/bin/codex" || exit 1
        echo "预置假 Codex，检查已安装路径"
    else
        case $arch in arm64) BIN=codex-aarch64-apple-darwin ;; *) BIN=codex-x86_64-apple-darwin ;; esac
        export BIN
        cp "$src/tests/e2e/codex" "$BIN" && tar -czf "$BIN.tar.gz" "$BIN" || exit 1
        hash=$(shasum -a 256 "$BIN.tar.gz") || exit 1
        printf '{"tag_name":"rust-v1.2.3","assets":[{"name":"%s.tar.gz","digest":"sha256:%s"}]}\n' \
            "$BIN" "${hash%% *}" >codex.json || exit 1
    fi
    "$hive" add "$name" || fail "add $name"
    conf="$q/workers/$name.conf"
    has "$conf" "HOST=peer-$name"
    has "$conf" "USER=worker-$name"
    has "$conf" "ARCH=$arch"
    [ "$(cat "$w/.hive/role")" = worker ] && [ ! -e "$w/.hive/keys/queen_ed25519" ] &&
        cmp "$q/keys/swarm_ed25519" "$w/.hive/keys/swarm_ed25519" &&
        cmp "$q/bin/hive" "$w/.hive/bin/hive" && [ -x "$w/.local/bin/codex" ] &&
        cmp "$src/tests/e2e/codex" "$w/.local/bin/codex" ||
        fail "add $name 未正确分发文件"
    has "$w/.ssh/authorized_keys" "$(cat "$q/keys/swarm_ed25519.pub")"
    passed "add $name"
}

enroll a arm64
"$hive" login a >"$LAB/login" || fail "login a"
has "$LAB/login" XXXX-XXXXX
has "$LAB/login" '已登录 Codex'
[ -f "$a/.codex/authorized" ] && [ ! -e "$a/.hive/login/output" ] || fail "设备码登录"
passed "login a"
enroll b x86_64

# ssh -G 只解析指定配置，不连接。两端实际接受的公钥也要匹配。
check_peer() {
    local cfg=$1 name=$2 key=$3
    /usr/bin/ssh -G -F "$cfg" "hive-$name" true >"$LAB/effective" || fail "解析 ssh_config"
    has "$LAB/effective" "hostname peer-$name"
    has "$LAB/effective" "user worker-$name"
    has "$LAB/effective" "identityfile ~/.hive/keys/${key}_ed25519"
    has "$LAB/$name/home/.ssh/authorized_keys" "$(cat "$q/keys/${key}_ed25519.pub")"
}
for name in a b; do
    cfg="$LAB/$name/home/.hive/ssh_config"
    [ "$(grep -c '^Host ' "$cfg")" = 1 ] || fail "工蜂只应看到另一台"
    check_peer "$q/ssh_config" "$name" queen
done
check_peer "$a/.hive/ssh_config" b swarm
check_peer "$b/.hive/ssh_config" a swarm
passed "蜂王到两台工蜂、工蜂之间的 SSH 配置和公钥"

wait_done() {
    local i
    for ((i=0; i<100; i++)); do
        "$hive" show "$id" >"$LAB/show" || fail show
        if grep -Fxq '状态：done' "$LAB/show"; then
            has "$LAB/show" "完成$1"
            [ "$(cat "$task/exit_code")" = 0 ] && [ "$(cat "$task/session")" = test-thread ] &&
                [ "$(cat "$task/prompt.txt")" = "写入$1" ] && [ -s "$task/finished" ] ||
                fail "$1 的任务记录"
            passed "show $1 done"
            return
        fi
        grep -Fxq '状态：running' "$LAB/show" || break
        sleep .1
    done
    cat "$LAB/show" "$task/stderr.log" >&2
    fail "$1 没有完成"
}

export HIVE_GIT_URL_PREFIX="$a/hive/repos"
mkdir "$HOME/project" && cd "$HOME/project" && echo 起点 >result.txt || exit 1
commit_all
base=$(git rev-parse HEAD) || exit 1
"$hive" send a 写入第一轮 >"$LAB/send" || fail send
id=$(awk 'END {print $NF}' "$LAB/send")
[[ $id =~ ^t[0-9]{6}-[0-9]{6}-[0-9a-f]{4}$ ]] || fail "活编号"
task="$a/.hive/tasks/$id"
repo="$a/hive/repos/project.git"
has "$q/tasks/$id.conf" WORKER=a
has "$q/tasks/$id.conf" "BRANCH=hive/$id"
[ "$(git --git-dir="$repo" rev-parse refs/heads/queen)" = "$base" ] &&
    [ -f "$a/hive/work/$id/.git" ] && [ -s "$task/pid" ] || fail "推送或 worktree"
passed send
wait_done 第一轮
"$hive" more "$id" 写入第二轮 >"$LAB/more" || fail more
has "$LAB/more" "$id"
passed more
wait_done 第二轮
"$hive" fetch "$id" >"$LAB/fetch" || fail fetch
ref="hive/a/$id"
has "$LAB/fetch" "$ref"
has "$LAB/fetch" result.txt
[ "$(git rev-list --count "$base..$ref")" = 2 ] &&
    git show "$ref:result.txt" | cmp - <(printf '起点\n第一轮\n第二轮\n') || fail "取回两轮提交"
[ "$(git rev-parse HEAD)" = "$base" ] && [ "$(cat result.txt)" = 起点 ] &&
    git diff --quiet HEAD || fail "蜂王项目被改动"
passed "fetch 到独立分支，原项目不变"

for action in list status; do
    "$hive" "$action" >"$LAB/$action.out" || fail "$action"
    grep -Eq '^a .*在线.*Codex *(logged_in|已登录)$' "$LAB/$action.out" &&
        grep -Eq '^b .*在线.*Codex *(not_logged_in|未登录)$' "$LAB/$action.out" || fail "$action 的在线和登录状态"
    if grep -q 'logged_in' "$LAB/$action.out"; then
        echo "提示：$action 直接显示了内部登录状态" >&2
        grep 'logged_in' "$LAB/$action.out" >&2
    fi
    if [ "$action" = status ]; then
        [ "$(grep -c '^负载及运行情况  .' "$LAB/status.out")" = 2 ] || fail "负载"
        if grep -Fq "$id" "$LAB/status.out"; then fail "已完成的活仍在运行"; fi
    fi
    passed "$action"
done

"$hive" remove a || fail remove
[ ! -e "$q/workers/a.conf" ] && [ ! -e "$a/.hive" ] &&
    cmp "$LAB/original" "$a/.ssh/authorized_keys" &&
    [ "$(git --git-dir="$repo" rev-parse "refs/heads/hive/$id")" = "$(git rev-parse "$ref")" ] ||
    fail "移除后钥匙、配置或仓库错误"
[ "$(grep '^Host ' "$q/ssh_config")" = 'Host hive-b' ] &&
    [ -f "$b/.hive/ssh_config" ] && [ ! -s "$b/.hive/ssh_config" ] || fail "移除后未刷新连接配置"
passed "remove a"
echo 旧版 >"$b/.hive/VERSION" || exit 1
"$hive" update >"$LAB/update" || fail update
has "$LAB/update" "已更新工蜂 b"
cmp "$q/VERSION" "$b/.hive/VERSION" && cmp "$q/lib/worker.sh" "$b/.hive/lib/worker.sh" &&
    [ ! -e "$a/.hive" ] && [ ! -s "$b/.hive/ssh_config" ] || fail "更新范围"
passed "update b"
[ "$errors" = 0 ] || fail "共 $errors 处入网下载失败，后续流程已验证"
echo "端到端联调通过"
