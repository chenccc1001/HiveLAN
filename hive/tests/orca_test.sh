#!/bin/bash
set -u
source "$(dirname "$0")/helper.sh" || exit 1
umask 077
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" HIVE_HOME="$tmp/hive home"
source "$root/lib/common.sh" || exit 1
# 即使本机装有 Orca，也只访问临时目录。
sed 's|app=/Applications/Orca.app|app="$HOME/Applications/Orca.app"|' "$root/lib/orca.sh" >"$tmp/orca.sh" || exit 1
# shellcheck source=lib/orca.sh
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

# 每次独立进程调用，重试和新增共用蜂王目录。
mkdir -p "$HOME" || exit 1
cp "$root/MAIN.md" "$HIVE_HOME/" && cp "$HIVE_HOME/workers/"{a,b}.conf || exit 1
export HIVE_SSH_SHIM="$tmp/shim"
cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
if [[ $2 == *工蜂练习* && -n ${BAD:-} ]]; then printf '%s\n' "$BAD"; exit; fi
HOME="$HOME/$1" /bin/zsh -fc "$2"
SH
chmod +x "$HIVE_SSH_SHIM" && mkdir "$HOME/a" "$HOME/b" || exit 1
practice() { "$root/bin/hive" practice "$@"; }
for A in a b; do
    mkdir -p "$HOME/$A/.hive" || exit 1
    echo worker >"$HOME/$A/.hive/role"
done
for args in 'a H' 'a H E relative'; do
    if practice $args 2>/dev/null; then fail "接受不完整参数"; fi
done
if practice '' H E 2>/dev/null || practice a '' E 2>/dev/null || practice a H E '' 2>/dev/null ||
    BAD=relative/示例卡-abcdef practice a H E 2>/dev/null; then fail "空值或相对路径通过"; fi
for bad in '/folder' '/folder/other' $'/folder\n/示例卡-abcdef'; do
    if BAD=$bad practice a H E 2>/dev/null; then fail "接受错误卡片路径"; fi
done
for A in a b; do
    practice "$A" "ssh-$A" "env-$A" >out || fail "准备练习"
    cmp "$root/VERSION" "$HOME/$A/.hive/VERSION" || fail "练习前未同步"
    Q=$(head -1 out); W=$(tail -1 out)
    [[ $(wc -l <out) -eq 2 && -f "$Q/入门指引.md" && -d $W && $W = "$HOME/$A/"* ]] || fail "目录不符"
    card=$(ls -A "$W") || fail "读取练习目录"
    [[ $card =~ ^示例卡-[a-zA-Z0-9]{6}$ && -f $W/$card && ! -s $W/$card ]] || fail "缺少唯一空卡"
    absent out "$card"
    absent "$Q/入门指引.md" "$card"
    printf '%s\n' "ssh-$A" "env-$A" "$W" "$card" >"expected-$A"
    mode "$Q/.hive-orca-$A.txt" 600
    practice "$A" "ssh-$A" "env-$A" "$Q" >again && cmp out again || fail "重试丢目录"
    [[ $(ls -A "$W") = "$card" ]] || fail "重复生成或替换卡片"
done
if practice a ssh-a env-b 2>/dev/null; then fail "复用错误环境"; fi
for A in a b; do
    cmp "expected-$A" "$Q/.hive-orca-$A.txt" || fail "记录不符"
done
record="$Q/.hive-orca-b.txt"
for bad in '其他文件' $'示例卡-abcdef\n多余行' ''; do
    head -3 expected-b >"$record"
    printf '%s\n' "$bad" >>"$record"
    if practice b ssh-b env-b 2>/dev/null; then fail "接受错误卡片记录"; fi
done
head -3 expected-b >"$record"
rm "$W/$card" || exit 1
echo 原有文件 >"$W/原有文件"
echo 用户改过的教程 >"$Q/入门指引.md"
practice b ssh-b env-b >again && cmp out again || fail "旧记录无法复用"
[[ $(ls -A "$W") = 原有文件 && $(cat "$Q/入门指引.md") = 用户改过的教程 ]] || fail "改动旧练习"
echo "通过：两台工蜂各有一张空卡，名字只记在蜂王，重试和升级不改旧目录"

grep -Fq '.hive-orca-a.txt' "$root/MAIN.md" && grep -Fq 'orcadDeployment.sshTargetId' "$root/MAIN.md" || fail "教程未核对记录"
grep -q '自动或手填.*关闭编辑页.*未连接且不在连接中时点该行 Connect' "$root/SKILL.md" || fail "复用漏了连接"
for field in 'Label.*名称' 'Host or alias.*电脑地址' 'Identity file.*钥匙文件位置'; do
    grep -q "^| $field" "$root/SKILL.md" || fail "手填漏项 $field"
done
contains "$root/SKILL.md" '只要求接入就到此为止，不派活'
contains "$root/SKILL.md" '--prompt "本人已要求一次只读练习。工蜂 a，练习目录「${W##*/}」'
contains "$root/MAIN.md" '不把卡片名'
contains "$root/MAIN.md" '逐字相同'
contains "$root/MAIN.md" 'task-list --environment local'
for guide in SKILL.md MAIN.md; do
    absent "$root/$guide" '下一步'
    contains "$root/$guide" '查原任务，不重派'
    contains "$root/$guide" '工蜂 a 找到了〈名字〉，第一次派活成功'
    grep -q 'ORCA_CLI_COMMAND.*未设置才用.*command -v orca' "$root/$guide" || fail "$guide 缺少命令定位"
    grep -q "普通文件夹，不用 Git 项目.*开发工具" "$root/$guide" || fail "$guide 漏了练习目录提醒"
done
echo "通过：连接手填三项、一次只读练习、回执丢失与核对话术"
