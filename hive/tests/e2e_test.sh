#!/bin/bash
# 在 Mac 上运行 bash hive/tests/e2e_test.sh。只模拟网络、系统管理和 Codex。
set -u -o pipefail
umask 077
if [ "${1:-}" != --isolated ]; then
    exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C /bin/bash "$0" --isolated
fi
source "$(dirname "$0")/helper.sh" || exit 1
export HIVE_LANG=zh
check_queen() {
    cmp "$LAB/original" "$HOME/.ssh/authorized_keys" && [ ! -e "$HOME/.ssh/config" ] ||
        fail "蜂王的 SSH 设置被修改"
}
passed() { check_queen; echo "通过：$*"; }
src=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
[ "$(uname -s)" = Darwin ] || fail "需要 macOS 的 plutil"
[ -x "$src/tests/e2e/mock" ] && [ -x "$src/tests/e2e/codex" ] || fail "测试替身不可执行"
LAB=$(mktemp -d /private/tmp/hive-e2e.XXXXXXXX) || exit 1
trap 'rm -rf "$LAB"' EXIT
export LAB TMPDIR="$LAB" HOME="$LAB/queen"
export CODEX_HOME="$HOME/.codex" HIVE_SSH_SHIM="$LAB/bin/ssh-shim" ORCA_CLI_COMMAND="$LAB/bin/orca"
export PATH="$LAB/bin:$PATH" RELEASE=https://github.com/hive-a/example/releases/download
unset HIVE_HOME HIVE_TS_VERSION
q="$HOME/.hive"
a="$LAB/a/home"
b="$LAB/b/home"
hive="$HOME/.local/bin/hive"
mkdir -p "$HOME/.ssh" "$LAB/bin" "$LAB/dist" "$LAB/src" || exit 1
echo '# 原有内容' >"$LAB/original" && cp "$LAB/original" "$HOME/.ssh/authorized_keys" || exit 1
for cmd in curl open orca pbcopy pbpaste osascript ssh-shim tailscale ssh sudo caffeinate defaults; do
    ln -s "$src/tests/e2e/mock" "$LAB/bin/$cmd" || exit 1
done

# 从与发布工作流相同的文件清单打包，测试替身留在包外。
ln -s "$src/tests/e2e/codex" "$LAB/codex" || exit 1
mkdir "$LAB/build" && cd "$LAB/build" && cp -R "$src" hive || exit 1
REV=$(printf '%040d' 1)
VERSION=$(cat hive/TS_VERSION) || exit 1
export REV VERSION
printf 'hive-a/example\n%s\n' "$REV" >hive/SOURCE
COPYFILE_DISABLE=1 tar -czf "$LAB/hive.tar.gz" -T hive/build/runtime-files.txt hive/SOURCE ||
    fail "生成安装包"
cd "$LAB/src" && tar -xzf "$LAB/hive.tar.gz" || fail "解开安装包"
[ ! -e hive/tests ] && [ ! -e hive/build ] || fail "安装包包含开发文件"

# 在首次安装前生成两种机型的假包。只改临时副本中的固定值，仍走完整校验。
depot="$LAB/src/hive/lib/depot.sh"
join="$LAB/src/hive/join.sh"
sed -i '' 's|app=/Applications/Orca.app|app="$HOME/Applications/Orca.app"|' hive/lib/orca.sh || exit 1
source hive/lib/common.sh || exit 1
# shellcheck source=lib/depot.sh
source "$depot" || fail "缺少传输模块"
# 照真的 Orca 摆放：摘要按芯片分目录，两种芯片的记录在上一级的同一个 orcad.js 里。
template="$HOME/Applications/Orca.app/Contents/Resources/orcad-template"
mkdir -p "$template" && printf 'var t={' >"$template/orcad.js" || exit 1
for arch in arm64 x86_64; do
    case $arch in arm64) ts=arm64; cpu=arm64 ;; *) ts=amd64; cpu=x64 ;; esac
    dist="$LAB/dist"
    echo "$arch" >"$dist/tailscale"
    touch "$dist/tailscaled"
    pkg="$dist/tailscaled-$VERSION-darwin-$ts.tar.gz"
    tar -czf "$pkg" -C "$dist" tailscale tailscaled || exit 1
    sed -i '' -E "/ $ts\) expected=/s/[0-9a-f]{64}/$(digest "$pkg")/" "$join" || exit 1
    contains "$join" "$(digest "$pkg")"

    asset "codex-$arch" || fail "读取平台包"
    pkg="$dist/codex-$version-darwin-$cpu.tgz"
    vendor="package/vendor/$target"
    mkdir -p "$vendor/bin" "$vendor/codex-path" || exit 1
    printf '{"version":"%s","target":"%s"}\n' "$version" "$target" >"$vendor/codex-package.json"
    printf '#!/bin/bash\nif [ "$1" = --version ]; then echo "codex-cli %s"; exit; fi\nexec "$LAB/codex" "$@"\n' "$version" >"$vendor/bin/codex"
    touch "$vendor/bin/codex-code-mode-host" "$vendor/codex-path/rg"
    chmod +x "$vendor/bin/"* "$vendor/codex-path/rg"
    tar -czf "$pkg" "$vendor" || exit 1
    sed -i '' "s/n=$n sha=$sha/n=$(stat -f %z "$pkg") sha=$(digest "$pkg")/" "$depot" || exit 1
    contains "$depot" "$(digest "$pkg")"

    dir="$template/targets/darwin-$cpu"
    pkg="node-v23.4.5-darwin-$cpu"
    mkdir -p "$dir" "$pkg/bin" || exit 1
    printf '#!/bin/bash\n# %s\necho v23.4.5\n' "$cpu" >"$pkg/bin/node"
    tar -czf "$dist/$pkg.tar.gz" "$pkg/bin/node" || exit 1
    digest "$pkg/bin/node" >"$dir/.runtime-node"
    printf '"darwin-%s":{source:"official",archive:"%s.tar.gz",archiveSha256:"%s",executableSha256:"%s",executableSize:1},' \
        "$cpu" "$pkg" "$(digest "$dist/$pkg.tar.gz")" "$(cat "$dir/.runtime-node")" >>"$template/orcad.js"
done
echo '};' >>"$template/orcad.js"

# install.sh 只接受以大写 Tailscale 结尾的 App 路径，用 bash 的命令缓存指定替身。
app="$LAB/Tailscale.app/Contents/MacOS/Tailscale"
mkdir -p "${app%/*}" && ln -s "$src/tests/e2e/mock" "$app" || exit 1
printf 'hash -p %q tailscale || exit 1\n' "$app" >"$LAB/app.env" || exit 1
BASH_ENV="$LAB/app.env" /bin/bash hive/install.sh || fail install
[ -f "$LAB/status" ] && [ -x "$hive" ] && [ -s "$q/config" ] &&
    [ -s "$q/keys/queen_ed25519" ] && [ ! -e "$q/keys/swarm_ed25519" ] && cmp hive/MAIN.md "$q/MAIN.md" &&
    [ -s "$HOME/.agents/skills/hive/SKILL.md" ] || fail "安装文件"
contains "$HOME/.agents/skills/hive/SKILL.md" "'$hive' invite a"
contains "$CODEX_HOME/rules/hive.rules" "$hive"
passed install
"$hive" token fake-api || fail token
token="$q/secrets/tailscale_api_token"
[ "$(cat "$token")" = fake-api ] && [ "$(stat -f %Lp "$token")" = 600 ] || fail "令牌或权限"
passed token

join_worker() {
    local name=$1 arch=$2 r="$LAB/$1" line
    echo "$arch" >"$r/arch" || exit 1
    INVITEE="$name" "$hive" invite "$name" >"$r/invite" || fail "invite $name"
    line=$(grep -F -- '--queen-key' "$r/invite") || fail "缺少邀请命令"
    [ "$line" = "$(cat "$LAB/clipboard")" ] || fail "剪贴板和邀请不一致"
    [[ $line == *"$(digest "$join")"* && $line == *"--name $name "* && $line != *$'\n'* && -s $r/key ]] || fail "邀请摘要或参数"
    passed "invite $name"
    # macOS 无参数 mktemp 可能忽略 TMPDIR，限制邀请的临时文件在测试目录内。
    line='mktemp() { /usr/bin/mktemp "$LAB/join.XXXXXXXX"; }; '"$line"
    HOME="$r/home" CODEX_HOME="$r/home/.codex" HIVE_JOIN_ROOT="$r" HIVE_JOIN_DRYRUN=1 \
        /bin/bash -o pipefail -c "$line" >"$r/log" 2>&1 || return 1
    [ -f "$r/prompt-before-download" ] || fail "首次下载前没有显示邀请提示"
    [ "$(tail -1 "$r/log")" = "HIVE-JOIN-OK name=$name" ] &&
        [ -s "$r/joined" ] && [ ! -e "$r/key" ] || fail "join $name 未完成"
    contains "$r/home/.ssh/authorized_keys" "$(cat "$q/keys/queen_ed25519.pub")"
    passed "join $name ($arch)"
}

enroll() {
    local name=$1 arch=$2 r="$LAB/$1" w="$LAB/$1/home" cmd conf
    mkdir -p "$r/mock" "$r/tmp" "$w/.ssh" "$w/.local/bin" || exit 1
    cp "$LAB/original" "$w/.ssh/authorized_keys" || exit 1
    for cmd in uname sw_vers id curl sudo; do
        ln -s "$src/tests/e2e/mock" "$r/mock/$cmd" || exit 1
    done
    join_worker "$name" "$arch" || { cat "$r/log" >&2; fail "join $name"; }
    ln -s "$r/mock/uname" "$w/.local/bin/uname" &&
        ln -s "$LAB/bin/curl" "$w/.local/bin/curl" || exit 1
    "$hive" add "$name" >"$r/front" || fail "add $name"
    # 已经上线的，就不再说在等人粘贴邀请
    absent "$r/front" "粘贴邀请"
    contains "$r/front" "远程登录"
    contains "$r/front" "正在下载工蜂要用的 Codex"
    contains "$r/front" "正在给工蜂 $name 传 Codex，0%"
    contains "$r/front" "文件已传完，正在检查"
    contains "$r/front" "正在给工蜂 $name 传 Orca 组件"
    absent "$r/front" "$LAB"
    "$hive" progress "$name" >"$r/progress" && contains "$r/progress" "工蜂 $name" || fail "添加进度"
    conf="$q/workers/$name.conf"
    contains "$conf" "HOST=peer-$name"
    contains "$conf" "USER=worker-$name"
    contains "$conf" "ARCH=$arch"
    local runtime
    runtime="$w/.orca-remote/runtimes/node-$(digest "$w/.hive/opt/node/current/bin/node")"
    [ "$(cat "$w/.hive/role")" = worker ] && [ ! -e "$w/.hive/keys" ] &&
        [ ! -e "$w/.hive/ssh_config" ] && [ ! -e "$LAB/unexpected" ] &&
        cmp "$q/bin/hive" "$w/.hive/bin/hive" && [ -L "$w/.local/bin/codex" ] &&
        [ -L "$w/.hive/opt/codex/current" ] && [ -x "$w/.local/bin/codex" ] &&
        [ -x "$runtime/bin/node" ] && [ -f "$runtime/.verified" ] ||
        fail "add $name 未正确分发文件"
    if grep -q hive-swarm "$w/.ssh/authorized_keys"; then fail "工蜂获得互连权限"; fi
    finds_codex "$name" || fail "$name 的新终端找不到 Codex，派活会失败"
    passed "add $name"
}

# Orca 派活时开一个新的登录终端，直接敲 codex。
finds_codex() {
    local shell=/bin/zsh
    [ "$1" = a ] || shell=/bin/bash
    [ "$(env -i HOME="$LAB/$1/home" "$shell" -lc 'command -v codex' 2>/dev/null)" = "$LAB/$1/home/.local/bin/codex" ]
}
enroll a arm64
echo 0.0.0 >"$a/.hive/VERSION"
echo 'exit 1' >"$a/.hive/lib/worker.sh"
"$hive" login a >"$LAB/login" || fail "login a"
contains "$LAB/login" '登录网页已经打开'
contains "$LAB/login" '已登录'
contains "$LAB/login" '工蜂 a'
[ -f "$a/.codex/authorized" ] && [ ! -e "$a/.hive/login/output" ] || fail "网页登录"
cmp "$q/VERSION" "$a/.hive/VERSION" || fail "登录前未更新"
passed "login a"
enroll b x86_64

# ssh -G 只解析指定配置，不连接。两端实际接受的公钥也要匹配。
check_peer() {
    local cfg=$1 name=$2 key=$3
    /usr/bin/ssh -G -F "$cfg" "hive-$name" true >"$LAB/effective" || fail "解析 ssh_config"
    contains "$LAB/effective" "hostname peer-$name"
    contains "$LAB/effective" "user worker-$name"
    contains "$LAB/effective" "identityfile ~/.hive/keys/${key}_ed25519"
    contains "$LAB/$name/home/.ssh/authorized_keys" "$(cat "$q/keys/${key}_ed25519.pub")"
}
for name in a b; do
    check_peer "$q/ssh_config" "$name" queen
done
passed "蜂王到两台工蜂的单向连接"
"$hive" unknown >"$LAB/unknown" 2>&1 && fail "接受未知命令"
for action in send tasks show more fetch; do
    if "$hive" "$action" >"$LAB/out" 2>&1; then fail "旧入口 $action"; fi
    cmp -s "$LAB/unknown" "$LAB/out" || fail "旧入口 $action 仍能进入"
done
"$hive" _worker unknown >"$LAB/unknown" 2>&1 && fail "接受未知工蜂命令"
for action in prepare idle start run status resume codex-install list; do
    if "$hive" _worker "$action" >"$LAB/out" 2>&1; then fail "旧工蜂命令 $action"; fi
    cmp -s "$LAB/unknown" "$LAB/out" || fail "旧工蜂命令 $action 仍能进入"
done
for action in list status; do
    "$hive" "$action" >"$LAB/$action.out" || fail "$action"
    grep -Eq '^a .*在线.*Codex *(logged_in|已登录)$' "$LAB/$action.out" &&
        grep -Eq '^b .*在线.*Codex *(not_logged_in|未登录)$' "$LAB/$action.out" || fail "$action 的在线和登录状态"
    if grep -q 'logged_in' "$LAB/$action.out"; then
        echo "提示：$action 直接显示了内部登录状态" >&2
        grep 'logged_in' "$LAB/$action.out" >&2
    fi
    passed "$action"
done

"$hive" remove a || fail remove
[ ! -e "$q/workers/a.conf" ] && [ ! -e "$a/.hive" ] && [ ! -L "$a/.local/bin/codex" ] &&
    cmp "$LAB/original" "$a/.ssh/authorized_keys" && [ ! -e "$a/.zprofile" ] ||
    fail "移除后钥匙、配置或仓库错误"
[ "$(grep '^Host ' "$q/ssh_config")" = 'Host hive-b' ] &&
    [ ! -e "$b/.hive/ssh_config" ] || fail "移除后未刷新连接配置"
passed "remove a"
echo 旧版 >"$b/.hive/VERSION" || exit 1
echo 'exit 99' >"$b/.hive/lib/legacy.sh" || exit 1
"$b/.hive/bin/hive" help >/dev/null || fail "入口加载了多余模块"
mv "$q/lib/worker.sh" "$LAB/worker.sh" || exit 1
if "$hive" update >"$LAB/update" 2>&1; then fail "缺少模块仍能更新"; fi
[ -f "$b/.hive/lib/legacy.sh" ] && [ "$(cat "$b/.hive/VERSION")" = 旧版 ] || fail "损坏的包覆盖了工蜂程序"
[ -z "$(find "$b/.hive" -name '.upgrade.*')" ] || fail "工蜂升级失败后残留暂存目录"
mv "$LAB/worker.sh" "$q/lib/worker.sh" || exit 1
# 换成旧版 HiveLAN 带来的那一份 Codex，更新后要跟着换新。
codex="$b/.hive/opt/codex"
new=$(readlink "$codex/current") && mv "$codex/$new" "$codex/0.1.0" && ln -sfn 0.1.0 "$codex/current" || exit 1
"$hive" update >"$LAB/update" || fail update
contains "$LAB/update" "正在给工蜂 b 传 Codex，0%"
[ "$(readlink "$codex/current")" = "$new" ] && [ "$("$b/.local/bin/codex" --version)" = "codex-cli $new" ] ||
    fail "工蜂的 Codex 没有跟着更新"
[ ! -e "$b/.hive/lib/legacy.sh" ] || fail "工蜂升级后保留了旧模块"
contains "$LAB/update" "已更新工蜂 b"
cmp "$q/VERSION" "$b/.hive/VERSION" && cmp "$q/lib/worker.sh" "$b/.hive/lib/worker.sh" &&
    [ ! -e "$a/.hive" ] && [ ! -e "$b/.hive/ssh_config" ] || fail "更新范围"
passed "update b"
echo "端到端联调通过"
