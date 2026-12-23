#!/bin/bash
# 在临时仓库和个人目录中测试。只用模拟的 App 与 init，不改本机设置。
set -u
source "$(dirname "$0")/helper.sh" || exit 1
src=$(cd "$(dirname "$0")/.." && pwd -P) || fail "找不到安装器"
work=$(mktemp -d) || fail "临时目录"
trap 'find "$work" -depth -delete' EXIT
export HOME="$work/home & test"
export CODEX_HOME="$HOME/custom codex"
unset HIVE_HOME GIT_DIR GIT_WORK_TREE TAILSCALE_BE_CLI
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
repo=$work/repo
root=$HOME/.hive
entry=$HOME/.local/bin/hive
skill=$HOME/.agents/skills/hive/SKILL.md
rule=$CODEX_HOME/rules/hive.rules
fake=$HOME/Applications/Tailscale.app/Contents/MacOS/Tailscale
mkdir -p "$repo/hive/bin" "$repo/hive/lib" "${fake%/*}" "$CODEX_HOME/rules" "$HOME/hive/repos" || fail "准备目录"
touch "$HOME/hive/repos/keep" "$CODEX_HOME/rules/other.rules" || fail "保留文件"
cd "$repo" || fail "切换目录"
cp -R "$src/install.sh" "$src/join.sh" "$src/join.ps1" "$src/rules" "$src/SKILL.md" "$src/VERSION" "$src/TS_VERSION" hive/ || fail "复制安装包"
cp "$src/lib/common.sh" hive/lib/ || fail "复制公共函数"
cat >>hive/lib/common.sh <<'STUB'
tailscale_cli() { echo "$HOME/Applications/Tailscale.app/Contents/MacOS/Tailscale"; }
STUB
cat >"$fake" <<'STUB'
#!/bin/bash
set -u
[[ $* == 'status --json' && ${TAILSCALE_BE_CLI:-} == 1 ]] || exit 1
printf '{"BackendState":"%s"}\n' "${FAKE_STATE:-Running}"
STUB
cat >hive/bin/hive <<'STUB'
#!/bin/bash
set -u
case "$1" in
    help) [ -s "$(dirname "$0")/../lib/common.sh" ] ;;
    init)
        cd "$HOME/.hive" || exit 1
        if [ ! -e config ]; then
            printf '%s\n' HIVE_ROLE=queen HIVE_TS_VERSION=test HIVE_RAW_BASE= HIVE_RELEASE_BASE= >config || exit 1
        fi
        ;;
    status) [[ ${TAILSCALE_BE_CLI:-} == 1 ]] && echo "ok" ;;
    *) exit 1 ;;
esac
STUB
echo 教程 >hive/MAIN.md
revision=$(printf '%040d' 1)
printf 'hive-a/example\n%s\n' "$revision" >hive/SOURCE
mkdir "$work/bin"
printf '#!/bin/bash\ntouch "$HOME/git-called"\nexit 1\n' >"$work/bin/git"
chmod +x "$work/bin/git"
export PATH="$work/bin:$PATH"
run_install() { /bin/bash hive/install.sh "$@"; }
expect_failure() {
    if run_install >"$work/error" 2>&1 || ! grep -Fq "$1" "$work/error"; then
        cat "$work/error" >&2
        fail "应当提示 $1"
    fi
}
expect_failure "安装官方"
chmod +x "$fake" || fail "模拟 App"
FAKE_STATE=NeedsLogin expect_failure "完成登录"
for source in 'hive-a/example;bad' 'hive-a/..' 'hive-a' 'a/b/c'; do
    printf '%s\n%s\n' "$source" "$revision" >hive/SOURCE
    expect_failure "没通过检查"
done
printf 'hive-a/example\nabc\n' >hive/SOURCE
expect_failure "没通过检查"
printf 'hive-a/example\n%s\nextra\n' "$revision" >hive/SOURCE
expect_failure "没通过检查"
[ ! -e "$root" ] || fail "检查失败时不应写入蜂王目录"
printf 'hive-a/example\n%s\n' "$revision" >hive/SOURCE
export ORCA_CLI_COMMAND="$HOME/cli & test/orca"
mkdir -p "${ORCA_CLI_COMMAND%/*}" && cp /usr/bin/true "$ORCA_CLI_COMMAND" || fail "模拟入口"
run_install >"$work/installed" || fail "首次安装"
grep -Fxq '主力电脑已装好 HiveLAN，可以接入其他电脑了。' "$work/installed" || fail "安装收尾"
grep -Fq \~/.agents/skills/hive/SKILL.md "$src/README.md" || fail "缺少安装后指引"
# 只替换发布信息，演练首源失败和坏归档，诊断不能混进聊天。
mkdir -p "$work/pkg/hive" || exit 1
echo 'echo 已装好' >"$work/pkg/hive/install.sh"
tar -czf "$work/pkg.tgz" -C "$work/pkg" hive || exit 1
cat >"$work/bin/curl" <<'SH'
#!/bin/bash
while [ "$#" -gt 2 ] && [ "$1" != -o ]; do shift; done
case $3 in
    *gh-proxy*) echo 'curl: timed out' >&2; exit 28 ;;
    *) cp "$PACKAGE" "$2" ;;
esac
SH
chmod +x "$work/bin/curl" || exit 1
echo broken >"$work/bad"
for package in pkg.tgz bad; do
    export PACKAGE="$work/$package"
    sha=$(shasum -a 256 <"$PACKAGE") || exit 1
    line=$(grep '^(' "$src/README.md" | sed -E "s|u='[^']*'|u='https://example.invalid/pkg'|;s|= '([0-9a-f]{64}\|<SHA256>)'|= '${sha%% *}'|")
    /bin/zsh -fc "$line" >"$work/result" 2>&1
    rc=$?
    case $package in
        pkg.tgz) [ "$rc" = 0 ] && [ "$(cat "$work/result")" = 已装好 ] || fail "换源输出" ;;
        bad) [ "$rc" != 0 ] && [ "$(cat "$work/result")" = '暂时没装上。请稍后说“重试安装”。' ] || fail "解包输出" ;;
    esac
done
grep -Fq '先读 [hive/SKILL.md]' "$src/../SKILL.md" || fail "仓库入口未指向新说明"
grep -Fq "给 AI 助手：请先读 [hive/SKILL.md](hive/SKILL.md)" "$src/../README.md" || fail "首页缺少给助手的指引"
if grep -Eq 'HIVE-JOIN-OK|hive (token|add|send|update)|把令牌交给' "$src/README.md"; then fail "仍有旧接入流程"; fi
grep -Fq '中途可能要你点几次批准，之后再去另一台电脑' "$skill" || fail "未预告批准"
grep -Fxq "'$entry' connect a" "$skill" || fail "没有在离开前一起申请批准"
if grep -Fq "'$entry' progress a" "$skill"; then fail "仍需单独查进度"; fi
grep -Fq "所有 hive 命令都在沙箱外运行" "$skill" || fail "未说明执行环境"
grep -Fq "$ORCA_CLI_COMMAND" "$rule" || fail "未替换 Orca 入口"
mode "$root" 700
mode "$entry" 700
mode "$root/bin/hive" 700
for file in "$root/config" "$rule" "$root/VERSION" "$root/MAIN.md" "$skill"; do mode "$file" 600; done
for file in VERSION MAIN.md lib/common.sh bin/hive; do cmp "hive/$file" "$root/$file" || fail "$file"; done
grep -Fq "'$entry' token" "$skill" || fail "说明书缺少完整路径"
if grep -Eq '`(hive |~/.local/bin/hive)' "$skill"; then fail "说明书还在使用未展开的入口"; fi
command_line="'$entry' status"
[ "$(PATH=/usr/bin:/bin /bin/bash -c "$command_line")" = ok ] || fail "照说明书调用入口"
[ ! -e "$HOME/.codex" ] && [ ! -e "$HOME/.ssh" ] || fail "不应触碰默认设置"
printf 'KEEP=yes\n' >>"$root/config" || fail "模拟用户设置"
cp "$root/config" "$work/before" || fail "备份设置"
touch "$root/lib/legacy.sh" || fail "模拟旧模块"
run_install || fail "重复安装"
[ ! -e "$root/lib/legacy.sh" ] || fail "蜂王升级后保留了旧模块"
cmp "$work/before" "$root/config" || fail "重复安装改动了设置"
(
    source "$root/config" &&
    [ "$HIVE_RAW_BASE" = "https://raw.githubusercontent.com/hive-a/example/$revision" ] &&
    [ "$HIVE_RELEASE_BASE" = "https://github.com/hive-a/example/releases/download" ] &&
    [ "$HIVE_JOIN_SHA256" = "$(shasum -a 256 <hive/join.sh | cut -d' ' -f1)" ] &&
    [ "$HIVE_ROLE/$HIVE_TS_VERSION/$KEEP" = "queen/$(cat hive/TS_VERSION)/yes" ]
) || fail "下载地址或原有设置"
printf 'hive-a/example\nbad\n' >hive/SOURCE
expect_failure "没通过检查"
cmp "$work/before" "$root/config" || fail "无效地址损坏原设置"
[ ! -e "$HOME/git-called" ] || fail "安装时调用了 Git"
mv hive/MAIN.md "$work/tutorial"
cmp "$work/tutorial" "$root/MAIN.md" || fail "教程依赖解压目录"
printf 'hive-a/example\n%s\n' "$revision" >hive/SOURCE
mv "$work/tutorial" hive/MAIN.md
CODEX_HOME="$HOME/other codex" expect_failure "上次安装时的 Codex 目录"
# 换过用户名，个人文件夹搬了家，也能重装，说明书和规则换成新位置。
old=$HOME
export HOME="$work/new home" CODEX_HOME="$work/new home/custom codex"
mv "$old" "$HOME" && run_install >/dev/null || fail "个人文件夹搬家后不能重装"
grep -Fq "$HOME/.local/bin/hive" "$HOME/.agents/skills/hive/SKILL.md" && grep -Fq "$HOME/.local/bin/hive" "$CODEX_HOME/rules/hive.rules" &&
    grep -Fq KEEP=yes "$HOME/.hive/config" || fail "搬家后的安装"
mv "$HOME" "$old" && export HOME=$old CODEX_HOME="$old/custom codex" && run_install >/dev/null || fail "搬回原处"
echo "通过：无需 Git、来源检查、安装、教程、完整路径、权限、重复安装和下载地址"
if command -v codex >/dev/null 2>&1; then
    codex --version || fail "Codex 版本"
    check_policy() {
        local expected=$1 result
        shift
        result=$(codex execpolicy check --resolve-host-executables --rules "$rule" -- "$@") || fail "规则解析"
        printf '%s\n' "$result" >"$work/result"
        if [ "$expected" = allow ]; then
            [ "$(plutil -extract decision raw -o - "$work/result")" = allow ] || fail "应放行 $*"
        else
            [ "$result" = '{"matchedRules":[]}' ] || fail "误放行 $*"
        fi
    }
    for sub in init token connect invite add login fill practice list status progress remove update; do
        check_policy miss hive "$sub"
        check_policy allow "$entry" "$sub"
    done
    for sub in send tasks show more fetch; do check_policy miss "$entry" "$sub"; done
    for pair in 'host list' 'environment list' status 'repo list' 'repo add' 'agent launch' 'agent list' 'agent models' 'orchestration task-list' 'orchestration worker-list' 'chat rename' 'skills get' 'skills installed' 'skills install' 'computer permissions' 'computer capabilities' 'computer list-apps' 'computer get-app-state' 'computer click' 'computer set-value'; do
        check_policy allow "$ORCA_CLI_COMMAND" $pair --json
    done
    check_policy miss orca host list
    check_policy miss "$ORCA_CLI_COMMAND" computer
    check_policy miss "$ORCA_CLI_COMMAND" repo remove
    check_policy miss "$ORCA_CLI_COMMAND" orchestration worker-start
    check_policy miss hive _worker
    check_policy miss "$entry" _worker
    check_policy miss "$entry" unknown
    check_policy miss "$entry"
    check_policy miss hive
    check_policy miss /tmp/hive send
    check_policy miss ssh hive-a
    check_policy miss bash -c 'hive list'
    echo "通过：Codex 按完整路径放行蜂王和指定的 Orca 子命令，旧入口均未匹配"
else
    echo "跳过规则实测：未安装 Codex CLI"
fi
run_install --uninstall && run_install --uninstall || fail "卸载"
for file in "$entry" "$root" "$skill" "$rule"; do [ ! -e "$file" ] || fail "卸载残留 $file"; done
[ -f "$HOME/hive/repos/keep" ] && [ -f "$CODEX_HOME/rules/other.rules" ] || fail "误删用户文件"
echo keep >"$entry" || fail "准备同名文件"
expect_failure "同名文件"
if run_install --uninstall 2>/dev/null; then fail "不应卸载他人程序"; fi
[ "$(cat "$entry")" = keep ] || fail "覆盖了他人程序"
echo "通过：重复卸载、保留项目及其他规则、保护同名文件"
