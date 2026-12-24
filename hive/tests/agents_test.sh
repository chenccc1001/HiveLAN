#!/bin/bash
# 给工蜂装 Codex。只在临时 HOME 里跑，SSH、下载和 Codex 都用替身。
set -u
source "$(dirname "$0")/helper.sh" || exit 1
root=$(cd "$(dirname "$0")/.." && pwd) || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -r "$tmp"' EXIT
export HOME="$tmp/queen" HIVE_HOME="$tmp/queen/.hive" CODEX_HOME="$tmp/codex-home"
export WORKER="$tmp/worker" HIVE_SSH_SHIM="$tmp/bin/ssh-shim" PATH="$tmp/bin:/usr/bin:/bin"
mkdir -p "$HOME" "$WORKER/.hive/bin" "$tmp/bin" "$CODEX_HOME" || exit 1
export QUEEN="$HOME"
mkdir -p "$HIVE_HOME/workers" "$WORKER/.hive/lib"
cp "$root/bin/hive" "$WORKER/.hive/bin/" && cp "$root"/lib/*.sh "$WORKER/.hive/lib/" || exit 1
source "$root/lib/common.sh" && source "$root/lib/agents.sh" || exit 1
HIVE_ROOT=$root
source "$root/lib/enroll.sh" || exit 1
echo worker >"$WORKER/.hive/role"
cp "$root/VERSION" "$WORKER/.hive/" || exit 1
# 用测试小包替换固定的字节数与校验值，保留实际分派、解包和传输流程。
sed -E 's/n=[0-9]+ sha=[0-9a-f]{64}/n=$TEST_N sha=$TEST_SHA/' "$root/lib/depot.sh" >"$WORKER/.hive/lib/depot.sh"
source "$WORKER/.hive/lib/depot.sh"
cat >"$WORKER/.hive/lib/orca.sh" <<'SHIM'
orca_resources() { [ ! -e "$HOME/no-orca" ]; }
orca_node_asset() {
    [ ! -e "$HOME/unsupported" ] || return 1
    version=1.2.3 sha=$NODE_ARCHIVE node_sha=$NODE_BIN
    urls="https://example.invalid/node"
}
worker_orca_node_ready() { [ -f "$HOME/node-$node_sha" ]; }
worker_orca_node_install() { [ "$version" = 1.2.3 ] && cp "$2" "$HOME/node-$node_sha"; }
SHIM
source "$WORKER/.hive/lib/orca.sh"
expect() { [ "$1" = "$2" ] || fail "预期 $1，得到 $2"; }

cat >"$HIVE_SSH_SHIM" <<'SH'
#!/bin/bash
set -u
[ "$1" = a ] && [ ! -e "$WORKER/offline" ] || exit 255
export HOME="$WORKER" HIVE_HOME="$WORKER/.hive"
case "$2" in
    *receive*) if [ -e "$HOME/full" ]; then export PATH="$HOME/full:$PATH"; fi
        if [ -e "$HOME/no-ack" ]; then cat >/dev/null; echo INVALID; exit; fi ;;
esac
exec /bin/bash -c "$2"
SH
cat >"$tmp/bin/curl" <<'SH'
#!/bin/bash
set -u
while [ "$1" != -o ]; do shift; done
echo "$3" >>"$HOME/downloads"
[ "$HOME" = "$QUEEN" ] || exit 1
case "$3" in
    *npmmirror*) echo bad >"$2" ;;
    *npmjs.org*)
        [ ! -e "$HOME/full" ] || exit 23
        [ ! -e "$HOME/bad" ] || exit 22
        if [ ! -f "$2" ]; then head -c 9 "$HOME/archive" >"$2"; exit 18; fi
        [ "$(stat -f %z "$2")" = 9 ] || exit 1
        tail -c +10 "$HOME/archive" >>"$2" ;;
    *invalid/node) cp "$HOME/node" "$2" ;;
    *) exit 1 ;;
esac
SH
printf '#!/bin/bash\nexit 64\n' >"$tmp/bin/lockf"
chmod +x "$tmp/bin/"* "$WORKER/.hive/bin/hive" || exit 1

cat >"$WORKER/fake" <<'SH'
#!/bin/bash
set -u
case "$*" in
    --version) echo "codex-cli 0.180.0" ;;
    "login status") echo 'Not logged in' >&2; exit 1 ;;
    *) exit 1 ;;
esac
SH

expect not_installed "$(agents_status a)"
touch "$WORKER/offline"
expect offline "$(agents_status a)"
unlink "$WORKER/offline"
entry="$WORKER/.local/bin/codex"
dir="$WORKER/.hive/opt/codex/current"
mkdir -p "${entry%/*}"
echo keep >"$entry"
# 下载只读本地小文件，缩短等待替身退出的轮询间隔。
sleep() { /bin/sleep 0.05; }
for arch in arm64 x86_64; do
    echo "ARCH=$arch" >"$HIVE_HOME/workers/a.conf"
    echo OS=darwin >>"$HIVE_HOME/workers/a.conf"
    target="${arch/arm64/aarch64}-apple-darwin"
    src="$tmp/pkg-$arch/package/vendor/$target"
    mkdir -p "$src/bin" "$src/codex-path" || exit 1
    printf '{"version":"0.180.0","target":"%s"}\n' "$target" >"$src/codex-package.json"
    for item in bin/codex bin/codex-code-mode-host codex-path/rg; do
        cp "$WORKER/fake" "$src/$item" && chmod +x "$src/$item" || exit 1
    done
    tar -czf "$HOME/archive" -C "$tmp/pkg-$arch" package || exit 1
    echo "$arch" >"$HOME/node"
    TEST_N=$(stat -f %z "$HOME/archive") && TEST_SHA=$(digest "$HOME/archive") &&
        NODE_ARCHIVE=$(digest "$HOME/node") && NODE_BIN=$(digest "$WORKER/fake") || exit 1
    export TEST_N TEST_SHA NODE_ARCHIVE NODE_BIN
    if [ "$arch" = arm64 ]; then
        touch "$HOME/no-orca" "$WORKER/offline"
        (agents_install a)
        [ "$?" = 2 ] && [ ! -e "$HOME/downloads" ] || fail "没装 Orca 仍下载"
        rm "$HOME/no-orca" "$WORKER/offline"
        (agents_install a) 2>"$tmp/error"
        [ "$?" = 2 ] && [ ! -e "$HOME/downloads" ] || fail "工蜂上有别的 Codex，应当先说明，不下载也不传"
        contains "$tmp/error" 'mv -n ~/.local/bin/codex ~/.local/bin/codex-old'
        expect keep "$(cat "$entry")"
        # 自己装的太旧，先请本人更新，更新不了才改名
        own() { printf '#!/bin/bash\necho "codex-cli %s"\n' "$1" >"$entry" && chmod +x "$entry" && cp "$entry" "$tmp/own"; }
        own 0.178.0 && (agents_install a) 2>"$tmp/error"
        [ "$?" = 2 ] && [ ! -e "$HOME/downloads" ] && cmp "$entry" "$tmp/own" || fail "旧的 Codex 没有先说明"
        contains "$tmp/error" '是 0.178.0 版，太旧了'
        contains "$tmp/error" '运行 codex update ，'
        contains "$tmp/error" 'mv -n ~/.local/bin/codex ~/.local/bin/codex-old '
        # 够新就直接用，不下载、不传，也不改它
        for version in 0.179.0 0.181.2 1.0.0; do
            own "$version" && agents_install a && cmp "$entry" "$tmp/own" && [ ! -e "$dir" ] || fail "没有直接用本人自己的 $version"
            absent "$HOME/downloads" codex
        done
        rm "$HOME/downloads" "$WORKER/node-$NODE_BIN" && echo keep >"$entry" && chmod -x "$entry" || exit 1
        echo earlier >"$entry-old"
        (agents_install a) 2>"$tmp/error"
        [ "$?" = 2 ] || fail "已有备份时仍安装"
        move=$(sed -n 's/.*运行 \(mv .*\) ，再告诉.*/\1/p' "$tmp/error")
        [ -n "$move" ] && HOME="$WORKER" /bin/bash -c "$move" || fail "不能按提示改名"
        expect earlier "$(cat "$entry-old")"
        [ ! -e "$entry" ] && grep -qx keep "$entry-old-"* || fail "原来的 Codex 没有另存"
        touch "$HOME/bad"
        if (agents_install a) 2>"$tmp/error"; then fail "坏包通过"; fi
        unlink "$HOME/bad"
        touch "$HOME/full"
        (agents_install a) 2>"$tmp/error"
        [ "$?" = 2 ] && contains "$tmp/error" '主力电脑存不下文件' || fail "主力电脑磁盘满时没说清楚"
        unlink "$HOME/full"
        # 工蜂存到一半，或解开时磁盘满了。
        for step in cat tar; do
            mkdir "$WORKER/full" && printf '#!/bin/bash\necho "No space left on device" >&2\nexit 1\n' >"$WORKER/full/$step" &&
                chmod +x "$WORKER/full/$step" || exit 1
            (agents_install a) 2>"$tmp/error"
            [ "$?" = 2 ] && contains "$tmp/error" '工蜂存不下文件' && [ ! -e "$entry" ] || fail "工蜂磁盘满时没说清楚 $step"
            rm -r "$WORKER/full"
        done
        touch "$WORKER/no-ack"
        if (agents_install a); then fail "错误回执通过"; fi
        unlink "$WORKER/no-ack"
        part="$WORKER/.hive/cache/$TEST_SHA.part"
        rm -f "$part"
        if head -c "$TEST_N" /dev/zero | remote_hive a receive codex-arm64 0.180.0 "$TEST_SHA" - 0 "$TEST_N" 2>"$tmp/error" >"$tmp/log"; then
            fail "损坏的整包通过"
        fi
        [ ! -e "$part" ] || fail "损坏的整包未清除"
        { head -c 20 "$HOME/archive"; /bin/sleep 1.6; } |
            remote_hive a receive codex-arm64 0.180.0 "$TEST_SHA" - 0 "$TEST_N" >"$tmp/log" && fail "短包通过"
        [ "$(grep -cx 20 "$tmp/log")" -ge 2 ] || fail "慢速传输中途没有报字节数"
        expect 20 "$(remote_hive a offset codex-arm64 0.180.0 "$TEST_SHA" -)"
        expect 20 "$(remote_hive a offset codex-arm64 0.180.0 "$TEST_SHA" - "$TEST_N")"
        head -c "$((TEST_N+1))" /dev/zero >"$WORKER/.hive/cache/$NODE_ARCHIVE.part"
    else
        head -c "$((TEST_N+1))" /dev/zero >"$WORKER/.hive/cache/$TEST_SHA.part"
    fi
    agents_install a || fail "安装失败"
    [ -L "$entry" ] && [ -L "$dir" ] && [ -x "$entry" ] || fail "链接错误"
    cmp "$HOME/node" "$WORKER/node-$NODE_BIN" || fail "未安装 Orca 所需文件"
    rm "$WORKER/node-$NODE_BIN"
done
touch "$HOME/unsupported"
agents_install a 2>"$tmp/error" && [ -x "$entry" ] && [ ! -e "$WORKER/node-$NODE_BIN" ] || fail "读不懂 Orca 的清单时卡住了接入"
contains "$tmp/error" '不影响接入'
unlink "$HOME/unsupported"
before=$(cat "$HOME/downloads")
for item in bin/codex-code-mode-host codex-path/rg; do
    unlink "$dir/$item" && agents_install a && [ -x "$dir/$item" ] || fail "缺件未补装"
done
agents_install a || exit 1
expect "$before" "$(cat "$HOME/downloads")"
[ ! -e "$WORKER/downloads" ] || fail "工蜂发起下载"
case $(cmd_progress a) in *文件已传完*) ;; *) fail "没有传输进度" ;; esac
mv "$dir" "$dir.saved" && mkdir "$dir" || exit 1
if agents_install a >/dev/null 2>&1; then fail "新入口打不开却报安装成功"; fi
rm -r "$dir" && mv "$dir.saved" "$dir" || exit 1
expect not_logged_in "$(agents_status a)"
unset -f sleep
echo "通过：缺应用就停、清单读不懂只提醒、双架构、坏包换源、保护旧文件、回执、断点续传、补装和缓存"
