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
expect_failure '安装，打开并登录，连上后再对 Codex 说“重试安装”'
cp "$src/lib/windows.sh" hive/lib/ || exit 1
cat >"$work/mock-windows" <<'SH'
uname() { echo MINGW64_NT; }
cygpath() { printf '%s\n' "${@: -1}"; }
SH
USERPROFILE=$HOME PROGRAMFILES="$work/Program Files" BASH_ENV="$work/mock-windows" expect_failure '安装，打开并登录，连上后再对 Codex 说“重试安装”'
chmod +x "$fake" || fail "模拟 App"
FAKE_STATE=NeedsLogin expect_failure '登录并连接，再对 Codex 说“重试安装”'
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
grep -Fq -- '--connect-timeout 10 --max-time 30' "$src/README.md" || fail "小安装包等待过久"
grep -Eq 'curl\.exe.*--connect-timeout 10 --max-time 30 ' "$src/README.md" || fail "Windows 安装包没有硬超时"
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
# 官方安装脚本下载失败时，终端不能把空输入当成一次成功安装。
cat >"$work/bin/curl" <<'SH'
#!/bin/bash
if [ "${CODEX_SCRIPT:-}" = ready ]; then
    printf '%s\n' 'echo Codex演练安装'
else
    exit 28
fi
SH
line=$(grep 'https://chatgpt.com/codex/install.sh' "$src/README.md") || fail "缺少 Codex 安装备选"
if /bin/zsh -fc "$line" >"$work/result" 2>&1; then fail "Codex 下载失败被当成安装成功"; fi
grep -Fq '没能下载 Codex 安装脚本' "$work/result" || fail "Codex 下载失败没有中文提示"
CODEX_SCRIPT=ready /bin/zsh -fc "$line" >"$work/result" 2>&1 || fail "无法运行官方安装脚本"
grep -Fxq 'Codex演练安装' "$work/result" || fail "没有运行完整的安装脚本"
grep -Fq '如果主力电脑是 Windows' "$src/README.md" || fail "缺少 Windows 上安装 Codex 的备选说明"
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
# main-蜂王 读的是练习文件夹里的那份教程。没改过就跟着更新，本人改过的不动。
mkdir "$HOME/练习" && printf '%s\n' "$HOME/练习" >"$root/practice-path" && cp "$root/MAIN.md" "$HOME/练习/入门指引.md" &&
    echo 新版的一句话 >>hive/MAIN.md && run_install >/dev/null && cmp hive/MAIN.md "$HOME/练习/入门指引.md" || fail "升级后练习文件夹里还是旧教程"
echo 我自己加的 >>"$HOME/练习/入门指引.md" && cp "$HOME/练习/入门指引.md" "$work/mine" && echo 又一句 >>hive/MAIN.md &&
    run_install >"$work/upgrade" 2>&1 && cmp "$work/installed" "$work/upgrade" &&
    cmp "$work/mine" "$HOME/练习/入门指引.md" && cmp hive/MAIN.md "$root/MAIN.md" || fail "覆盖了本人改过的教程，或升级输出混入比较结果"
echo "通过：无需 Git、来源检查、安装、教程同步、完整路径、权限、重复安装和下载地址"

# 程序已换成新版，教程、下载地址和规则尚未写完时，重装应补齐这些文件。
next_revision=$(printf '%040d' 2)
printf 'hive-a/example\n%s\n' "$next_revision" >hive/SOURCE &&
    printf '99.0.1\n' >hive/VERSION &&
    printf '\n新版内容\n' >>hive/SKILL.md || fail "准备新版包"
cat >"$work/interrupt" <<'STUB'
install() {
    case $2/$3 in 600/*/MAIN.md) return 1 ;; esac
    command install "$@"
}
STUB
BASH_ENV="$work/interrupt" expect_failure "无法保存教程"
cmp hive/VERSION "$root/VERSION" && cmp "$work/before" "$root/config" ||
    fail "没有停在程序已替换、设置尚未更新的阶段"
absent "$skill" "新版内容"
run_install >/dev/null && cmp hive/MAIN.md "$root/MAIN.md" &&
    cmp "$work/mine" "$HOME/练习/入门指引.md" || fail "重装后教程错误"
contains "$skill" "新版内容"
contains "$root/config" "HIVE_RAW_BASE=https://raw.githubusercontent.com/hive-a/example/$next_revision"
contains "$root/config" "KEEP=yes"
echo "通过：升级中断后重装补齐文件，保留原设置和本人改过的教程"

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
    for sub in init token connect invite add login attach practice list status progress remove update; do
        check_policy miss hive "$sub"
        check_policy allow "$entry" "$sub"
    done
    for sub in send tasks show more fetch; do check_policy miss "$entry" "$sub"; done
    for pair in 'host list' 'environment list' status 'repo list' 'repo add' 'agent models' 'orchestration task-list' 'orchestration worker-list' 'orchestration worker-read' 'chat rename' 'skills get'; do
        check_policy allow "$ORCA_CLI_COMMAND" $pair --json
    done
    for pair in 'agent launch' 'agent list' 'skills installed' 'skills install' 'computer permissions' 'computer capabilities' 'computer list-apps' 'computer get-app-state' 'computer click' 'computer set-value' 'computer hotkey' 'computer perform-secondary-action'; do
        check_policy miss "$ORCA_CLI_COMMAND" $pair --json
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
# Windows 上直接用 Git Bash 卸载，它认的个人文件夹可能在别处。
mv "$entry" "$entry.cmd"
personal=$HOME
mkdir -p "$HOME/.ssh" && printf 'Host my-server\n\n  User me' >"$work/mine" || fail "准备本人的连接设置"
{ printf 'Include "~/.hive/ssh_config"\n\n'; cat "$work/mine"; } >"$HOME/.ssh/config"
USERPROFILE=$personal HOME=$work/elsewhere BASH_ENV="$work/mock-windows" run_install --uninstall >"$work/uninstalled" && run_install --uninstall || fail "卸载"
cmp "$work/mine" "$HOME/.ssh/config" || fail "没改回本人的连接设置"
[ ! -e "$entry.cmd" ] || fail "Windows 的入口没删掉"
contains "$work/uninstalled" '请重启 Codex，并到 Tailscale 后台撤销不用的令牌'
for file in "$entry" "$root" "$skill" "$rule"; do [ ! -e "$file" ] || fail "卸载残留 $file"; done
[ -f "$HOME/hive/repos/keep" ] && [ -f "$CODEX_HOME/rules/other.rules" ] || fail "误删用户文件"
# 原来是指向空文件的链接，卸载后仍应指向那个空文件。
rm "$HOME/.ssh/config" && ln -s "$work/settings" "$HOME/.ssh/config" || exit 1
printf 'Include "~/.hive/ssh_config"\r\n\r\n' >"$work/settings"
run_install >/dev/null && run_install --uninstall >/dev/null &&
    [ -L "$HOME/.ssh/config" ] && [ ! -s "$work/settings" ] || fail "卸载弄丢了原来的链接"
echo keep >"$entry" || fail "准备同名文件"
expect_failure "同名文件"
if run_install --uninstall 2>/dev/null; then fail "不应卸载他人程序"; fi
[ "$(cat "$entry")" = keep ] || fail "覆盖了他人程序"
echo "通过：重复卸载、保留项目及其他规则、保护同名文件"
