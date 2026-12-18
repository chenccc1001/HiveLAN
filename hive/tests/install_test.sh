#!/bin/bash
# 在临时仓库和个人目录中测试。只用模拟的 App 与 init，不改本机设置。
set -u
die() { echo "失败：$*" >&2; exit 1; }
src=$(cd "$(dirname "$0")/.." && pwd -P) || die "找不到安装器"
work=$(mktemp -d) || die "临时目录"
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
mkdir -p "$repo/hive/bin" "$repo/hive/lib" "${fake%/*}" "$CODEX_HOME/rules" "$HOME/hive/repos" || die "准备目录"
touch "$HOME/hive/repos/keep" "$CODEX_HOME/rules/other.rules" || die "保留文件"
cd "$repo" || die "切换目录"
cp -R "$src/install.sh" "$src/join.sh" "$src/rules" "$src/SKILL.md" "$src/VERSION" "$src/TS_VERSION" hive/ || die "复制安装包"
cp "$src/lib/common.sh" hive/lib/ || die "复制公共函数"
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
git init -q && git add hive && git -c user.name=hive -c user.email=hive@localhost -c commit.gpgsign=false commit -qm test || die "准备 Git"
revision=$(git rev-parse HEAD) || die "读取版本"
git remote add origin https://github.com/hive-a/example.git || die "准备远端地址"
run_install() { /bin/bash hive/install.sh "$@"; }
expect_failure() {
    if run_install >"$work/error" 2>&1 || ! grep -Fq "$1" "$work/error"; then
        cat "$work/error" >&2
        die "应当提示 $1"
    fi
}
mode() { [ "$(stat -f '%Lp' "$1")" = "$2" ] || die "权限 $1"; }
expect_failure "安装官方"
chmod +x "$fake" || die "模拟 App"
FAKE_STATE=NeedsLogin expect_failure "完成登录"
git update-ref refs/remotes/other/main "$revision" || die "模拟其他远端"
expect_failure "还没推送"
[ ! -e "$root" ] || die "检查失败时不应写入蜂王目录"
git update-ref refs/remotes/origin/main "$revision" || die "模拟已推送"
run_install || die "首次安装"
mode "$root" 700
mode "$entry" 700
mode "$root/bin/hive" 700
for file in "$root/config" "$rule" "$root/VERSION" "$skill"; do mode "$file" 600; done
for file in VERSION lib/common.sh bin/hive; do cmp "hive/$file" "$root/$file" || die "$file"; done
grep -Fq "'$entry' send " "$skill" || die "说明书缺少完整路径"
if grep -Eq '`(hive |~/.local/bin/hive)' "$skill"; then die "说明书还在使用未展开的入口"; fi
command_line=$(awk -F'`' '{for (i=2;i<=NF;i+=2) if ($i ~ / status$/) print $i}' "$skill")
[ "$(PATH=/usr/bin:/bin /bin/bash -c "$command_line")" = ok ] || die "照说明书调用入口"
[ ! -e "$HOME/.codex" ] && [ ! -e "$HOME/.ssh" ] || die "不应触碰默认设置"
printf 'KEEP=yes\n' >>"$root/config" || die "模拟用户设置"
cp "$root/config" "$work/before" || die "备份设置"
host=github.com
git remote set-url origin "git@$host:hive-a/example.git" || die "更换地址格式"
run_install || die "重复安装"
cmp "$work/before" "$root/config" || die "重复安装改动了设置"
(
    source "$root/config" &&
    [ "$HIVE_RAW_BASE" = "https://raw.githubusercontent.com/hive-a/example/$revision" ] &&
    [ "$HIVE_RELEASE_BASE" = "https://github.com/hive-a/example/releases/download" ] &&
    [ "$HIVE_ROLE/$HIVE_TS_VERSION/$KEEP" = "queen/$(cat hive/TS_VERSION)/yes" ]
) || die "下载地址或原有设置"
git -c user.name=hive -c user.email=hive@localhost commit --allow-empty -qm 本地改动 || die "模拟未推送更新"
expect_failure "还没推送"
cmp "$work/before" "$root/config" || die "未推送更新不应更改原有下载地址"
git remote set-url origin 'https://github.com/hive-a/example;bad' || die "模拟无效地址"
expect_failure "检查 GitHub"
cmp "$work/before" "$root/config" || die "无效地址损坏原设置"
echo "通过：App 命令行模式、未推送拦截、安装、完整路径、文件权限、重复安装和下载地址"
if command -v codex >/dev/null 2>&1; then
    codex --version || die "Codex 版本"
    check_policy() {
        local expected=$1 result
        shift
        result=$(codex execpolicy check --resolve-host-executables --rules "$rule" -- "$@") || die "规则解析"
        printf '%s\n' "$result" >"$work/result"
        if [ "$expected" = allow ]; then
            [ "$(plutil -extract decision raw -o - "$work/result")" = allow ] || die "应放行 $*"
        else
            [ "$result" = '{"matchedRules":[]}' ] || die "误放行 $*"
        fi
    }
    for sub in init token invite add login list status send tasks show more fetch remove update; do
        check_policy miss hive "$sub"
        check_policy allow "$entry" "$sub"
    done
    check_policy miss hive _worker
    check_policy miss "$entry" _worker
    check_policy miss "$entry" unknown
    check_policy miss "$entry"
    check_policy miss hive
    check_policy miss /tmp/hive send
    check_policy miss ssh hive-a
    check_policy miss bash -c 'hive list'
    echo "通过：Codex 仅放行完整路径的 14 个子命令，14 个裸名调用及 8 个其他反例均未匹配"
else
    echo "跳过规则实测：未安装 Codex CLI"
fi
run_install --uninstall && run_install --uninstall || die "卸载"
for file in "$entry" "$root" "$skill" "$rule"; do [ ! -e "$file" ] || die "卸载残留 $file"; done
[ -f "$HOME/hive/repos/keep" ] && [ -f "$CODEX_HOME/rules/other.rules" ] || die "误删用户文件"
echo keep >"$entry" || die "准备同名文件"
expect_failure "同名文件"
if run_install --uninstall 2>/dev/null; then die "不应卸载他人程序"; fi
[ "$(cat "$entry")" = keep ] || die "覆盖了他人程序"
echo "通过：重复卸载、保留项目及其他规则、保护同名文件"
