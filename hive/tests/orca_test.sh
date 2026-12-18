#!/bin/bash
set -u
umask 077
fail() { echo "失败：$*" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" HIVE_HOME="$tmp/hive home"
source "$root/lib/common.sh" || exit 1
# 即使本机装有 Orca，也只访问临时目录。
sed 's|app=/Applications/Orca.app|app="$HOME/Applications/Orca.app"|' "$root/lib/orca.sh" >"$tmp/orca.sh" || exit 1
source "$tmp/orca.sh" || exit 1
targets="$HOME/Applications/Orca.app/Contents/Resources/orcad-template/targets"
cd "$tmp" || exit 1
reject() {
    if orca_preflight "$1" >out 2>err; then fail "接受错误清单"; fi
    [ ! -s out ] && grep -Fq '这个版本的 Orca 暂不支持自动准备，请联系我们' err || fail "错误提示"
}
if orca_preflight arm64 >out 2>err; then fail "没有桌面应用"; fi
grep -q '拖到.*应用程序' err && ! grep -q '版本' err || fail "未区分缺少应用"
mkdir -p "$targets" || exit 1
reject arm64
reject unknown
for arch in arm64 x86_64; do
    case $arch in arm64) cpu=arm64; v=22.3.4 ;; *) cpu=x64; v=25.6.7 ;; esac
    d="$targets/darwin-$cpu"
    pkg="node-v$v-darwin-$cpu"
    key=node-$arch
    mkdir -p "$d" "$pkg/bin" || exit 1
    printf '#!/bin/bash\necho v%s\n' "$v" >"$pkg/bin/node"
    tar -czf fake.part "$pkg/bin/node" || exit 1
    bin=$(shasum -a 256 <"$pkg/bin/node"); bin=${bin%% *}
    pack=$(shasum -a 256 <fake.part); pack=${pack%% *}
    printf 'var t={"darwin-%s":{source:"official",archive:"%s.tar.gz",archiveSha256:"%s",executableSha256:"%s",executableSize:1}};\n' "$cpu" "$pkg" "$pack" "$bin" >"$d/orcad.js"
    echo "$pack" >"$d/.runtime-node"
    reject "$arch"
    echo "$bin" >"$d/.runtime-node"
    orca_preflight "$arch" >out && [ ! -s out ] && [ "$version" = "$v" ] &&
        [ "$node_sha" = "$bin" ] && [ "$sha" = "$pack" ] && [ "$archive" = "$pkg.tar.gz" ] &&
        [ "$urls" = "https://npmmirror.com/mirrors/node/v$v/$archive https://nodejs.org/dist/v$v/$archive" ] || fail "读取 $arch"
    cache="$HOME/.orca-remote/runtimes/node-$bin"
    for round in 1 2; do
        worker_orca_node_install "$key" fake.part >out && worker_orca_node_ready "$key" >>out &&
            [ ! -s out ] && [ -f "$cache/.verified" ] && [ ! -s "$cache/.verified" ] &&
            [ "$(readlink "$HIVE_HOME/opt/node/current")" = "$v" ] &&
            cmp "$pkg/bin/node" "$HIVE_HOME/opt/node/current/bin/node" && [ -s fake.part ] || fail "安装 $arch 第 $round 次"
        rm "$cache/.verified" || exit 1
        if worker_orca_node_ready "$key"; then fail "缺少标记"; fi
    done
    touch "$cache/.verified"
    chmod -x "$cache/bin/node"
    if worker_orca_node_ready "$key"; then fail "缺少执行权限"; fi
    chmod +x "$cache/bin/node"
    echo broken >>"$cache/bin/node"
    if worker_orca_node_ready "$key"; then fail "缓存损坏"; fi
    printf '#!/bin/bash\ntouch ran\necho v%s\n' "$v" >"$pkg/bin/node"
    tar -czf bad.part "$pkg/bin/node" || exit 1
    if worker_orca_node_install "$key" bad.part || [ -e ran ]; then fail "执行了错误文件"; fi
    cp "$d/orcad.js" one && cat one >>"$d/orcad.js"
    reject "$arch"
done
mkdir -p "$HIVE_HOME/workers" || exit 1
printf 'HOST=100.x.y.z\nUSER=worker-a\n' >"$HIVE_HOME/workers/a.conf"
printf '名称：工蜂 a\n电脑地址：worker-a@100.x.y.z\n钥匙文件位置：%s/keys/queen_ed25519\n' "$HIVE_HOME" >expected
orca_hint a >out && cmp expected out || fail "连接三项"
echo "通过：两种架构、清单校验、重复安装、损坏缓存和连接提示"

# 执行说明书中的交接命令，确认新增工蜂不会覆盖原记录。
Q="$tmp/练习 目录"
mkdir "$Q" || exit 1
save=$(grep -F '>"$Q/.hive-orca-$A.txt"' "$root/SKILL.md") || fail "缺少交接命令"
for A in a b; do
    H="ssh-$A" E="env-$A" W="/练习 目录/$A"
    ( H=; eval "$save" ) && fail "缺少编号也能写入"
    eval "$save" || fail "交接失败"
done
for A in a b; do
    printf '%s\n' "ssh-$A" "env-$A" "/练习 目录/$A" | cmp - "$Q/.hive-orca-$A.txt" || fail "记录不符"
done
grep -Fq '.hive-orca-a.txt' "$root/MAIN.md" && grep -Fq 'orcadDeployment.sshTargetId' "$root/MAIN.md" || fail "教程未核对记录"
[ "$(grep -c '关闭编辑页.*未连接且不在连接中时点该行 Connect' "$root/SKILL.md")" = 2 ] || fail "自动或手动复用漏了连接"
for guide in SKILL.md MAIN.md; do
    grep -q 'ORCA_CLI_COMMAND.*未设置才用.*command -v orca' "$root/$guide" || fail "$guide 缺少命令定位"
    grep -q "普通文件夹，不用 Git 项目.*开发工具" "$root/$guide" || fail "$guide 漏了练习目录提醒"
done
