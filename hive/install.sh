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

case "$(uname -s)" in
    Darwin) windows=no ;;
    # Git Bash 认的个人文件夹可能在别处，一律用系统的
    MINGW*|MSYS*) windows=yes; HOME=$(cygpath -u "$USERPROFILE") ;;
    *) die "蜂王目前只支持 macOS 和 Windows。" ;;
esac
[[ ${HOME:-} = /* && $HOME != / ]] || die "找不到个人文件夹。"
root=${HIVE_HOME:-$HOME/.hive}
codex_dir=${CODEX_HOME:-$HOME/.codex}
entry=$HOME/.local/bin/hive
if [ "$windows" = yes ]; then
    # Codex 在 Windows 上用 PowerShell，入口要是它能直接运行的 .cmd
    entry=$entry.cmd
    [[ $codex_dir = /* ]] || codex_dir=$(cygpath -u "$codex_dir")
fi
[[ $root = /* && $codex_dir = /* ]] || die "请给安装目录和 Codex 目录填写完整路径。"
skill=$HOME/.agents/skills/hive/SKILL.md
rule=$codex_dir/rules/hive.rules
marker=$root/.queen-install
for file in "$root" "$marker" "$entry" "${skill%/*}" "$skill" "$rule" "$root/config"; do
    [ ! -L "$file" ] || die "安装位置有同名的链接，已停止，请先检查：$file"
done
[ ! -e "$root/role" ] || die "这里已有工蜂，请勿在工蜂上安装或卸载蜂王。"

# 标记同时记录规则位置，避免换了 CODEX_HOME 后遗留放行规则。
if [ -f "$marker" ]; then
    # 换过用户名，个人文件夹连同规则都搬走了，原来的位置什么也没有，照常安装或卸载。
    last=$(cat "$marker")
    [ "$last" = "$rule" ] || [ ! -e "$last" ] || die "请使用上次安装时的 Codex 目录。"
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
    # 接工蜂时在 ~/.ssh/config 最上面加过一行，只拿掉它和下面的空行。
    config=$HOME/.ssh/config
    # shellcheck disable=SC2088
    [ "$root" = "$HOME/.hive" ] && line='Include "~/.hive/ssh_config"' || line="Include \"$root/ssh_config\""
    if grep -Fxq -e "$line" -e "$line"$'\r' "$config" 2>/dev/null; then
        # 保留原有换行，包括最后一行没换行的情况。写回原文件，不换掉本人的软链接。
        rest=$(LINE="$line" perl -0777 -pe 's/^\Q$ENV{LINE}\E(?:\r?\n(?:\r?\n)?|\z)//m' <"$config" && echo .) ||
            die "读不到：$config"
        rest=${rest%.}
        if [ -n "$rest" ] || [ -L "$config" ]; then printf '%s' "$rest" >"$config"; else rm "$config"; fi || die "未能改回：$config"
    fi
    # 仅删除带安装标记的专用目录。~/hive/ 是独立的项目目录。
    [[ $root != / && $root != "$HOME" && $root != "$HOME/hive" ]] || die "安装目录有误，已停止。"
    find "$root" -depth -delete || die "未能完全移除蜂王文件。"
    echo "蜂王已卸载，项目仓库保留。请重启 Codex，并到 Tailscale 后台撤销不用的令牌。"
    exit 0
fi

src=$(cd "$(dirname "$0")" && pwd -P) || die "找不到安装包。"
for file in bin/hive lib/common.sh VERSION TS_VERSION SOURCE join.sh join.ps1 MAIN.md SKILL.md rules/hive.rules; do
    [ -f "$src/$file" ] || die "安装包不完整，请重新下载。"
done
# shellcheck source=lib/common.sh
source "$src/lib/common.sh" || die "无法读取蜂王工具。"
if [ "$windows" = yes ]; then
    # shellcheck source=lib/windows.sh
    source "$src/lib/windows.sh" || die "无法读取蜂王工具。"
    app=$(tailscale_cli 2>/dev/null) || die '主力电脑上找不到 Tailscale。请从 https://tailscale.com/download/windows 安装，打开并登录，连上后再对 Codex 说“重试安装”。'
else
    app=/Applications/Tailscale.app/Contents/MacOS/Tailscale
    cli=$(tailscale_cli) || cli=
    case "$cli" in */Tailscale.app/Contents/MacOS/Tailscale) app=$cli ;; esac
    [ -x "$app" ] || die '主力电脑上找不到 Tailscale。请从 https://tailscale.com/download/mac 安装，打开并登录，连上后再对 Codex 说“重试安装”。'
fi

tmp=$(mktemp -d) || die "无法创建临时目录。"
trap 'find "$tmp" -depth -delete' EXIT
TAILSCALE_BE_CLI=1 "$app" status --json >"$tmp/status" 2>/dev/null &&
    [ "$(json_get "$tmp/status" BackendState 2>/dev/null)" = Running ] ||
    die '主力电脑的 Tailscale 没连上。请打开 Tailscale，登录并连接，再对 Codex 说“重试安装”。'

# 包内来源只允许两行，写入设置前先检查。
{ IFS= read -r repo && IFS= read -r revision && ! IFS= read -r extra && [ -z "$extra" ]; } <"$src/SOURCE" &&
    [[ $repo =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_.-]+$ && ${repo#*/} != . && ${repo#*/} != .. && $revision =~ ^[a-f0-9]{40}$ ]] ||
    die "这份安装包没通过检查，请重新下载。"
join_sha=$(shasum -a 256 <"$src/join.sh") || die "无法检查安装包。"
join_sha=${join_sha%% *}
ps1_sha=$(shasum -a 256 <"$src/join.ps1") || die "无法检查安装包。"
ps1_sha=${ps1_sha%% *}
tsver=$(cat "$src/TS_VERSION") && [[ $tsver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
    die "无法读取 Tailscale 版本。"
raw=https://raw.githubusercontent.com/$repo/$revision
release=https://github.com/$repo/releases/download

# 不依赖 App 的 PATH。规则用原始路径，说明书用 shell 可直接执行的绝对路径。
[[ $entry != *[[:cntrl:]]* ]] || die "个人文件夹路径含控制字符。"
shown=$entry
[ "$windows" = no ] || shown=$(cygpath -w "$entry")
escaped=$(printf '%s' "$shown" | sed -e 's/[\\"]/\\&/g' -e 's/[\\&|]/\\&/g') || die "无法处理入口路径。"
orca_cli=${ORCA_CLI_COMMAND:-$(command -v orca)}
orca_rule='/\/@ORCA_CLI@\/orca/d'
if hive_absolute "$orca_cli" && [[ $orca_cli != *[[:cntrl:]]* && -f $orca_cli && -x $orca_cli ]]; then
    [ "$windows" = no ] || orca_cli=$(cygpath -w "$orca_cli")
    orca_path=$(printf '%s' "$orca_cli" | sed -e 's/[\\"]/\\&/g' -e 's/[\\&|]/\\&/g') || die "无法处理 Orca 路径。"
    orca_rule="s|/@ORCA_CLI@/orca|$orca_path|g"
fi
sed -e "$orca_rule" -e "s|/@HIVE_ENTRY@/hive|$escaped|g" "$src/rules/hive.rules" >"$tmp/rules" || die "无法生成规则。"
if [ "$windows" = no ]; then quoted=$(shell_quote "$entry")
# 开头写了 & 的命令，Codex 对不上放行规则，每次都要问。路径里没有特殊符号就直接写。
elif [[ $shown = *[\ \'\`\$\&\;,\(\)\{\}@#]* ]]; then q="'"; quoted="& '${shown//$q/$q$q}'"
else quoted=$shown; fi
quoted=$(printf '%s' "$quoted" | sed 's/[\\&|]/\\&/g') || die "无法引用入口路径。"
sed "s|~/\.local/bin/hive|$quoted|g" "$src/SKILL.md" >"$tmp/skill" || die "无法生成说明书。"
if [ "$windows" = yes ]; then
    # 批处理文件按系统编码读，中文路径会变成乱码。只写系统变量，不写实际路径。
    git=$(cygpath -w /)
    git=${git%\\}
    case $git in
        "$PROGRAMFILES\\Git") git='%ProgramFiles%\Git' ;;
        "$LOCALAPPDATA\\Programs\\Git") git='%LOCALAPPDATA%\Programs\Git' ;;
        *[!A-Za-z0-9\ .:_\\-]*) die "Git 装在带特殊文字的文件夹里。请重新安装 Git，保留默认位置。" ;;
    esac
    printf '@set "HOME=%%USERPROFILE%%"\r\n@"%s\\bin\\bash.exe" "%%USERPROFILE%%\\.hive\\bin\\hive" %%*\r\n' "$git" >"$tmp/entry" ||
        die "无法生成入口。"
else
    cat >"$tmp/entry" <<'WRAPPER' || die "无法生成入口。"
#!/bin/bash
set -u
export TAILSCALE_BE_CLI=1
exec "${HIVE_HOME:-$HOME/.hive}/bin/hive" "$@"
WRAPPER
fi

mkdir -p "$root" && chmod 700 "$root" &&
    printf '%s\n' "$rule" >"$marker" || die "无法创建蜂王目录。"
(set -o pipefail; COPYFILE_DISABLE=1 tar -C "$src" -cf - bin/hive lib VERSION | hive_stage "$root") ||
    die "无法安装蜂王程序。"
if [ "$windows" = yes ]; then
    # 旧版 PowerShell 看到开头的标记，才知道这是 UTF-8，不会读成乱码。
    { printf '\357\273\277' && sed "s|~/\.local/bin/hive|$quoted|g" "$src/MAIN.md"; } >"$tmp/MAIN.md"
else
    cp "$src/MAIN.md" "$tmp/"
fi || die "无法生成教程。"
# main-蜂王 读的是练习文件夹里的那份。本人没改过，就跟着换成新的。
if IFS= read -r practice 2>/dev/null <"$root/practice-path" && cmp -s "$root/MAIN.md" "$practice/入门指引.md"; then
    cp "$tmp/MAIN.md" "$practice/入门指引.md" || die "没能更新练习文件夹里的教程。"
fi
install -m 600 "$tmp/MAIN.md" "$root/" || die "无法保存教程。"
"$root/bin/hive" init || die "蜂王初始化失败。"
config=$root/config
[ -f "$config" ] || die "初始化没有生成设置文件。"
new=$(mktemp "$root/config.XXXXXX") || die "无法准备设置文件。"
awk -v join_sha="$join_sha" -v ps1_sha="$ps1_sha" -v raw="$raw" -v release="$release" -v tsver="$tsver" '
    /^HIVE_JOIN_SHA256=/ { if (!j++) print "HIVE_JOIN_SHA256=" join_sha; next }
    /^HIVE_JOIN_PS1_SHA256=/ { if (!p++) print "HIVE_JOIN_PS1_SHA256=" ps1_sha; next }
    /^HIVE_RAW_BASE=/ { if (!r++) print "HIVE_RAW_BASE=" raw; next }
    /^HIVE_RELEASE_BASE=/ { if (!d++) print "HIVE_RELEASE_BASE=" release; next }
    /^HIVE_TS_VERSION=/ { if (!v++) print "HIVE_TS_VERSION=" tsver; next }
    { print }
    END {
        if (!j) print "HIVE_JOIN_SHA256=" join_sha
        if (!p) print "HIVE_JOIN_PS1_SHA256=" ps1_sha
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
echo "主力电脑已装好 HiveLAN，可以接入其他电脑了。"
