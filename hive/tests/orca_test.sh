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
template="$HOME/Applications/Orca.app/Contents/Resources/orcad-template"
cd "$tmp" || exit 1
reject() {
    if (orca_node_asset "$1") >out 2>err; then fail "接受错误清单 $2"; fi
    [ ! -s out ] || fail "失败时仍有输出"
}
reject arm64 没有桌面应用
grep -q '拖到.*应用程序' err || fail "未提示安装桌面应用"
mkdir -p "$template" || exit 1
reject arm64 空目录
[ ! -s err ] || fail "清单读不懂时由调用方提示"
reject unknown 未知芯片
# 照真的 Orca 摆放：各系统的记录写在同一个 orcad.js 的一行里，摘要文件按芯片分目录。
records='"linux-x64-glibc":{source:"official",archive:"node-v1.2.3-linux-x64.tar.gz",archiveSha256:"'$(printf %064d 1)'",executableSha256:"'$(printf %064d 2)'",executableSize:1}'
for cpu in arm64 x64; do
    case $cpu in arm64) v=22.3.4 ;; *) v=25.6.7 ;; esac
    pkg="node-v$v-darwin-$cpu"
    mkdir -p "$template/targets/darwin-$cpu" "$pkg/bin" || exit 1
    printf '#!/bin/bash\necho v%s\n' "$v" >"$pkg/bin/node"
    tar -czf "$cpu.part" "$pkg/bin/node" || exit 1
    records="$records,\"darwin-$cpu\":{source:\"official\",archive:\"$pkg.tar.gz\",archiveSha256:\"$(digest "$cpu.part")\",executableSha256:\"$(digest "$pkg/bin/node")\",executableSize:122586e3}"
done
printf '"use strict";\nvar t={%s},n=1;\n' "$records" >"$template/orcad.js"
cp "$template/orcad.js" good
for arch in arm64 x86_64; do
    case $arch in arm64) cpu=arm64; v=22.3.4 ;; *) cpu=x64; v=25.6.7 ;; esac
    marker="$template/targets/darwin-$cpu/.runtime-node"
    pkg="node-v$v-darwin-$cpu"
    key=node-$arch
    bin=$(digest "$pkg/bin/node"); pack=$(digest "$cpu.part")
    reject "$arch" 缺少摘要文件
    echo "$pack" >"$marker"
    reject "$arch" 摘要对不上
    printf '%s\n\n' "$bin" >"$marker"
    orca_node_asset "$arch" >out && [ ! -s out ] && [ "$version" = "$v" ] &&
        [ "$node_sha" = "$bin" ] && [ "$sha" = "$pack" ] && [ "$archive" = "$pkg.tar.gz" ] &&
        [ "$urls" = "https://npmmirror.com/mirrors/node/v$v/$archive https://nodejs.org/dist/v$v/$archive" ] || fail "读取 $arch"
    cat good good >"$template/orcad.js"
    reject "$arch" 同一芯片有两条记录
    mv "$template/orcad.js" "$template/targets/darwin-$cpu/"
    reject "$arch" 清单换了位置
    rm "$template/targets/darwin-$cpu/orcad.js"
    cp good "$template/orcad.js"
    cache="$HOME/.orca-remote/runtimes/node-$bin"
    for round in 1 2; do
        worker_orca_node_install "$key" "$cpu.part" >out && worker_orca_node_ready "$key" >>out &&
            [ ! -s out ] && [ -f "$cache/.verified" ] && [ ! -s "$cache/.verified" ] &&
            [ "$(readlink "$HIVE_HOME/opt/node/current")" = "$v" ] &&
            cmp "$pkg/bin/node" "$HIVE_HOME/opt/node/current/bin/node" && [ -s "$cpu.part" ] || fail "安装 $arch 第 $round 次"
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
done
mkdir -p "$HIVE_HOME/workers" || exit 1
printf 'HOST=100.x.y.z\nUSER=worker-a\n' >"$HIVE_HOME/workers/a.conf"
printf '名称：工蜂 a\n电脑地址：worker-a@100.x.y.z\n钥匙文件位置：%s/keys/queen_ed25519\n' "$HIVE_HOME" >expected
orca_hint a >out && cmp expected out || fail "连接三项"
echo "通过：两种架构、清单校验、重复安装、损坏缓存和连接提示"

# 手填的小窗口。替身记下每一步的按钮、当时剪贴板里的内容和窗口里的文字。
mkdir bin && cat >bin/osascript <<'SH' && cat >bin/pbcopy <<'SH2' || exit 1
#!/bin/bash
[ -z "${BLOCKED:-}" ] || exit 1
button="${@: -2:1}" text="${@: -1}"
[ "$button" != 已点连接 ] || printf '%s\n' "$text" >last-step
printf '%s｜%s\n' "$button" "$(cat clip 2>/dev/null)" >>steps
[ "$button" != 贴好了 ] || grep -Fxq "$(cat clip)" <<<"$text" || echo 窗口里写的和剪贴板不同 >>steps
if [ "$(grep -c . steps)" = "${CANCEL:-}" ]; then echo 取消; else echo "$button"; fi
SH
#!/bin/bash
cat >clip
[ -z "${CHANGED:-}" ] || echo changed >clip
SH2
printf '#!/bin/bash\ncat clip\n' >bin/pbpaste
chmod +x bin/* || exit 1
fill() { rm -f steps clip; PATH="$tmp/bin:$PATH" "$root/bin/hive" fill "$@"; }
printf '%s\n' '打开了｜' '贴好了｜工蜂 a' '贴好了｜worker-a@100.x.y.z' "贴好了｜$HIVE_HOME/keys/queen_ed25519" \
    "已点连接｜$HIVE_HOME/keys/queen_ed25519" >expected
fill a >out && cmp expected steps && contains out '工蜂 a 的连接资料填完了' || fail "手填的步骤"
contains last-step '“返回应用”（Back to app），回到聊天'
if CANCEL=3 fill a >out 2>err; then fail "取消后还往下走"; fi
[ "$(grep -c . steps)" = 3 ] && [ ! -s out ] && contains err '继续填' || fail "取消手填"
if BLOCKED=1 fill a >out 2>err; then fail "弹窗被拦仍报完成"; fi
[ ! -e clip ] && contains err '请回到聊天，让我列出三项连接资料，照着填' || fail "弹窗被拦后缺少手填办法"
if CHANGED=1 fill a >out 2>err; then fail "剪贴板变了仍报完成"; fi
[ "$(grep -c . steps)" = 1 ] && contains err '没能复制连接资料' || fail "剪贴板变了仍请人粘贴"
if fill 2>/dev/null || fill 没有 2>/dev/null; then fail "接受错误的工蜂名"; fi
echo "通过：手填的五步按顺序来，要贴的已经复制好，取消就停"

# 每次独立进程调用，重试和新增共用蜂王目录。
mkdir -p "$HOME" || exit 1
cp "$root/MAIN.md" "$HIVE_HOME/" && cp "$HIVE_HOME/workers/"{a,b}.conf || exit 1
export HIVE_SSH_SHIM="$tmp/shim"
cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
if [[ $2 == *工蜂练习* && -n ${BAD:-} ]]; then printf '%s\n' "$BAD"; exit; fi
if [[ $2 == 'if [ '* && -n ${DROP:-} ]]; then exit 255; fi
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
    contains "$Q/AGENTS.md" '先读这里的《入门指引.md》'
    printf '%s\n' "ssh-$A" "env-$A" "$W" "$card" >"expected-$A"
    mode "$Q/.hive-orca-$A.txt" 600
    practice "$A" "ssh-$A" "env-$A" >again && cmp out again || fail "重试丢目录"
    [[ $(ls -A "$W") = "$card" ]] || fail "重复生成或替换卡片"
done
if DROP=1 practice b ssh-b env-b 2>/dev/null; then fail "连不上也当成准备好了"; fi
for A in a b; do
    cmp "expected-$A" "$Q/.hive-orca-$A.txt" || fail "记录不符"
done
rm "$Q/入门指引.md"
practice b ssh-b env-b >again && cmp out again && cmp "$root/MAIN.md" "$Q/入门指引.md" &&
    cmp expected-a "$Q/.hive-orca-a.txt" || fail "只删了教程，却丢了原来的练习目录和其他工蜂"
echo 用户改过的教程 >"$Q/入门指引.md"
echo 用户改过的 >"$Q/AGENTS.md"

# 旧资料用不上就另备一份，不停下，也不动工蜂上原来的文件夹。
record="$Q/.hive-orca-b.txt"
renew() {
    practice b "$1" "$2" >again || fail "$3，没能重新准备"
    new=$(tail -1 again)
    [[ $(head -1 again) = "$Q" && $new = "$HOME/b/"* && $new != "$W" ]] || fail "$3，还在用旧文件夹"
    card=$(ls -A "$new")
    [[ $card =~ ^示例卡-[a-zA-Z0-9]{6}$ ]] && printf '%s\n' "$1" "$2" "$new" "$card" | cmp - "$record" || fail "$3，记录不符"
    W=$new
}
kept=$(ls -A "$W")
old=$W
renew ssh-b2 env-b '在 Orca 里删掉重加过'
renew ssh-b2 env-b2 '工蜂那边重装过'
[ "$(ls -A "$old")" = "$kept" ] || fail "动了旧文件夹"
rm -r "$W"
renew ssh-b2 env-b2 '工蜂上的文件夹删了'
rm "$W/$card" && mkdir "$W/$card" || exit 1
renew ssh-b2 env-b2 '卡片变成同名文件夹'
for bad in '其他文件' ''; do
    printf '%s\n' ssh-b2 env-b2 "$W" "$bad" >"$record"
    renew ssh-b2 env-b2 '记录坏了'
done
head -3 expected-b >"$record"
renew ssh-b env-b '旧版只有三行'
cmp expected-a "$Q/.hive-orca-a.txt" && [ "$(cat "$Q/入门指引.md" "$Q/AGENTS.md")" = $'用户改过的教程\n用户改过的' ] || fail "动了别的资料"
rm -r "$Q"
practice a ssh-a env-a >again || fail "蜂王的文件夹删了，没能重新准备"
[[ $(head -1 again) != "$Q" ]] && cmp "$root/MAIN.md" "$(head -1 again)/入门指引.md" || fail "没有新的蜂王文件夹"
rm -r "$(head -1 again)" "$HIVE_HOME/practice-path"
practice a ssh-a env-a >one & practice b ssh-b env-b >two; wait "$!" && [ -s two ] && [ "$(head -1 one)" = "$(head -1 two)" ] &&
    [ -f "$(head -1 one)/.hive-orca-a.txt" ] && [ -f "$(head -1 one)/.hive-orca-b.txt" ] || fail "同时准备两台，各建了一个蜂王文件夹"
echo "通过：两台工蜂各有一张空卡，名字只记在蜂王，重试沿用，旧资料用不上就另备一份"

grep -Fq '.hive-orca-a.txt' "$root/MAIN.md" && grep -Fq 'orcadDeployment.sshTargetId' "$root/MAIN.md" || fail "教程未核对记录"
grep -q '关闭编辑页。该行未连接且不在连接中时点“连接”' "$root/SKILL.md" || fail "复用漏了连接"
for field in '标签（Label）.*名称' '主机或别名（Host or alias）.*电脑地址' '身份文件（Identity file）.*钥匙文件'; do
    grep -q "^| $field" "$root/SKILL.md" && grep -q "^| $field\|^| ${field%%.*} |" "$root/README.md" || fail "手填漏项 $field"
done
contains "$root/SKILL.md" 'hive invite a --new'
for guide in SKILL.md MAIN.md; do contains "$root/$guide" "每个单引号写成 \`'\\''\`"; done
contains "$root/SKILL.md" '另一个名字（hive-b）'
contains "$root/SKILL.md" '工蜂上已有另一份 Codex'
# Codex 默认只把名字和位置给 AI 看，说明文字不给，名字要一看就懂
contains "$root/SKILL.md" 'name: hivelan-connect-worker-computers'
contains "$root/SKILL.md" '只要求接入就到此为止，不派活'
for state in starting ready start_unknown stopping stop_unknown; do
    grep -F 'orca orchestration worker-list --environment local --include-remote --json' "$root/SKILL.md" |
        grep -Fq '`'"$state"'`' || fail "移除工蜂时漏了状态 $state"
done
contains "$root/SKILL.md" '--prompt "本人已要求一次只读练习。工蜂 a，练习目录「${W##*[\\/]}」'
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
