#!/bin/bash
# 蜂王安装器。卸载也能在没有 git、Tailscale 或其他模块时运行。
set -u
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }

case "$#" in
    0) action=install ;;
    1) [ "$1" = --uninstall ] || die "用法：bash hive/install.sh [--uninstall]"
       action=uninstall ;;
    *) die "用法：bash hive/install.sh [--uninstall]" ;;
esac

[[ ${HOME:-} = /* && $HOME != / ]] || die "找不到个人文件夹。"
root=${HIVE_HOME:-$HOME/.hive}
codex_dir=${CODEX_HOME:-$HOME/.codex}
[[ $root = /* && $codex_dir = /* ]] || die "请给安装目录和 Codex 目录填写完整路径。"
entry=$HOME/.local/bin/hive
skill=$HOME/.agents/skills/hive/SKILL.md
rule=$codex_dir/rules/hive.rules
marker=$root/.queen-install
for file in "$root" "$marker" "$entry" "${skill%/*}" "$skill" "$rule" "$root/config"; do
    [ ! -L "$file" ] || die "安装位置有同名的链接，已停止，请先检查：$file"
done
[ ! -e "$root/role" ] || die "这里已有工蜂，请勿在工蜂上安装或卸载蜂王。"

# 标记同时记录规则位置，避免换了 CODEX_HOME 后遗留放行规则。
if [ -f "$marker" ]; then
    [ "$(cat "$marker")" = "$rule" ] || die "请使用上次安装时的 Codex 目录。"
elif [ -e "$root" ] || [ -e "$entry" ] || [ -e "$skill" ] || [ -e "$rule" ]; then
    die "发现同名文件或目录，无法确认归属，请先备份并移开。"
elif [ "$action" = uninstall ]; then
    echo "没有已安装的蜂王。"
    exit 0
fi

if [ "$action" = uninstall ]; then
    for file in "$rule" "$entry" "$skill"; do
        if [ -e "$file" ]; then
            unlink "$file" || die "未能移除：$file"
        fi
    done
    rmdir "${skill%/*}" 2>/dev/null || :
    # 仅删除带安装标记的专用目录。~/hive/ 是独立的项目目录。
    [[ $root != / && $root != "$HOME" && $root != "$HOME/hive" ]] || die "安装目录有误，已停止。"
    find "$root" -depth -delete || die "未能完全移除蜂王文件。"
    echo "蜂王已卸载，项目仓库保留。请重启 Codex，并到 Tailscale 后台撤销不用的令牌。"
    exit 0
fi

[ "$(uname -s)" = Darwin ] || die "蜂王目前只支持 macOS。"
git --version >/dev/null 2>&1 || die "请运行 xcode-select --install，装好命令行开发者工具后重试。"
src=$(cd "$(dirname "$0")" && pwd -P) || die "找不到安装包。"
for file in bin/hive lib/common.sh VERSION SKILL.md rules/hive.rules; do
    [ -f "$src/$file" ] || die "安装包缺少 $file，请重新下载完整仓库。"
done
# shellcheck source=lib/common.sh
source "$src/lib/common.sh" || die "无法读取蜂王工具。"
app=/Applications/Tailscale.app/Contents/MacOS/Tailscale
cli=$(tailscale_cli) || cli=
case "$cli" in */Tailscale.app/Contents/MacOS/Tailscale) app=$cli ;; esac
[ -x "$app" ] || die "请从 https://tailscale.com/download/mac 安装官方 Tailscale，打开、登录并连接后重试。"

tmp=$(mktemp -d) || die "无法创建临时目录。"
trap 'find "$tmp" -depth -delete' EXIT
TAILSCALE_BE_CLI=1 "$app" status --json >"$tmp/status" 2>/dev/null &&
    [ "$(json_get "$tmp/status" BackendState 2>/dev/null)" = Running ] ||
    die "请打开 Tailscale，完成登录并连接后重试。"

# 只接受 GitHub 的两个路径段，绝不将远端凭据或任意 shell 文本写入 config。
remote=$(git -C "$src" config --get remote.origin.url) || die "找不到 origin，请从 GitHub 克隆完整仓库再安装。"
host=github.com
case "$remote" in
    https://github.com/*|ssh://git@"$host"/*) repo=${remote#*github.com/} ;;
    git@"$host":*) repo=${remote#*:} ;;
    *) die "请将 origin 设为不带令牌的 GitHub 仓库地址。" ;;
esac
repo=${repo%/}
repo=${repo%.git}
[[ $repo =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ && ${repo#*/} != . && ${repo#*/} != .. ]] ||
    die "请检查 GitHub 仓库地址。"
revision=$(git -C "$src" rev-parse --verify HEAD) || die "找不到当前仓库版本。"
[[ $revision =~ ^[a-f0-9]+$ ]] || die "仓库版本有误。"
published=$(git -C "$src" branch -r --contains "$revision" --list 'origin/*') ||
    die "无法检查远端分支，请先运行 git fetch origin 后重试。"
[[ -n $published ]] ||
    die "在 origin 的远端分支中找不到当前提交，可能还没推送，工蜂会下载不到 join.sh。请运行 git fetch origin，切换到已推送的版本后重试。"
git -C "$src" cat-file -e "$revision:hive/join.sh" 2>/dev/null ||
    die "当前提交没有 hive/join.sh，请切换到包含入网脚本的版本后重试。"
raw=https://raw.githubusercontent.com/$repo/$revision
release=https://github.com/$repo/releases/download

# 不依赖 App 的 PATH。规则用原始路径，说明书用 shell 可直接执行的绝对路径。
[[ $entry != *[[:cntrl:]]* ]] || die "个人文件夹路径含控制字符。"
escaped=$(printf '%s' "$entry" | sed -e 's/[\\"]/\\&/g' -e 's/[\\&|]/\\&/g') || die "无法处理入口路径。"
sed "s|/@HIVE_ENTRY@/hive|$escaped|g" "$src/rules/hive.rules" >"$tmp/rules" || die "无法生成规则。"
quoted=$(shell_quote "$entry" | sed 's/[\\&|]/\\&/g') || die "无法引用入口路径。"
sed "s|~/\.local/bin/hive|$quoted|g" "$src/SKILL.md" >"$tmp/skill" || die "无法生成说明书。"
cat >"$tmp/entry" <<'WRAPPER' || die "无法生成入口。"
#!/bin/bash
set -u
export TAILSCALE_BE_CLI=1
exec "${HIVE_HOME:-$HOME/.hive}/bin/hive" "$@"
WRAPPER

mkdir -p "$root" && chmod 700 "$root" &&
    printf '%s\n' "$rule" >"$marker" || die "无法创建蜂王目录。"
for dir in bin lib; do
    [ ! -L "$root/$dir" ] && mkdir -p "$root/$dir" || die "无法创建 $dir。"
    for file in "$src/$dir/"*; do
        [ -f "$file" ] && install -m 700 "$file" "$root/$dir/" || die "无法安装 $dir。"
    done
done
install -m 600 "$src/VERSION" "$root/VERSION" || die "无法写入版本。"
"$root/bin/hive" init || die "蜂王初始化失败。"
config=$root/config
[ -f "$config" ] || die "初始化没有生成设置文件。"
new=$(mktemp "$root/config.XXXXXX") || die "无法准备设置文件。"
tsver=$(tr -d '[:space:]' <"$src/TS_VERSION") && [[ $tsver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
    die "无法读取 Tailscale 版本。"
awk -v raw="$raw" -v release="$release" -v tsver="$tsver" '
    /^HIVE_RAW_BASE=/ { if (!r++) print "HIVE_RAW_BASE=" raw; next }
    /^HIVE_RELEASE_BASE=/ { if (!d++) print "HIVE_RELEASE_BASE=" release; next }
    /^HIVE_TS_VERSION=/ { if (!v++) print "HIVE_TS_VERSION=" tsver; next }
    { print }
    END {
        if (!r) print "HIVE_RAW_BASE=" raw
        if (!d) print "HIVE_RELEASE_BASE=" release
        if (!v) print "HIVE_TS_VERSION=" tsver
    }
' "$config" >"$new" &&
    mv "$new" "$config" || die "无法保存下载地址。"
mkdir -p "${entry%/*}" "${skill%/*}" "${rule%/*}" &&
    install -m 700 "$tmp/entry" "$entry" &&
    install -m 600 "$tmp/skill" "$skill" &&
    install -m 600 "$tmp/rules" "$rule" || die "无法安装入口、说明书或规则。"
echo "蜂王已安装，可以直接继续设置，不用重启 Codex。这次对话里运行 hive 可能要点几次“批准”，下次打开 Codex 起就不用了。"
echo "首次使用请在 Tailscale 后台生成 API 访问令牌，交给蜂王保存。"
