#!/bin/bash
# 拿真的 Orca 核对我们依赖的三样东西：Node 清单、说明书里的命令、设置页的文字。
# 测试里的假 Orca 只能证明代码自洽，Orca 几乎每天更新，得靠这个脚本发现它变了。
# 用法：bash scripts/check-orca.sh [Orca.app 的位置...]   不带参数就下载两种芯片的最新版。
set -u -o pipefail
cd "$(dirname "$0")/.." || exit 2
tmp=$(mktemp -d) || exit 2
cleanup() {
    local m
    for m in "$tmp"/mnt-*; do [ ! -d "$m" ] || hdiutil detach "$m" -quiet; done
    rm -rf "$tmp"
}
trap cleanup EXIT

apps=("$@")
if [ "$#" = 0 ]; then
    # 本机能运行的那种放第一个，下面要用它读命令清单。
    [ "$(uname -m)" = arm64 ] && chips='arm64 x64' || chips='x64 arm64'
    for chip in $chips; do
        mkdir "$tmp/mnt-$chip"
        curl -qfsSL --retry 3 --connect-timeout 20 --max-time 900 -o "$tmp/$chip.dmg" \
            "https://github.com/stablyai/orca/releases/latest/download/orca-macos-$chip.dmg" &&
            hdiutil attach -nobrowse -readonly -quiet -mountpoint "$tmp/mnt-$chip" "$tmp/$chip.dmg" ||
            { echo "没能下载或打开 $chip 版 Orca。" >&2; exit 2; }
        apps+=("$tmp/mnt-$chip/Orca.app")
    done
fi

failed=0
bad() { printf '不符：%s\n' "$*" >&2; failed=1; }

# 用产品自己的函数读，只把应用位置换掉。
source hive/lib/common.sh && source hive/lib/orca.sh || exit 2
orca_resources() { printf '%s/Contents/Resources\n' "$REAL_ORCA"; }
for REAL_ORCA in "${apps[@]}"; do
    [ -d "$REAL_ORCA" ] || { bad "找不到 $REAL_ORCA"; continue; }
    echo "Orca $(defaults read "$REAL_ORCA/Contents/Info" CFBundleShortVersionString)"
    for arch in arm64 x86_64; do
        if ! orca_node_asset "$arch"; then bad "读不懂它给 $arch 工蜂准备的 Node 清单"; continue; fi
        # 和 Node 官方公布的校验值对一遍，防止读到了格式相同的别的东西。
        sums=$(curl -qfsSL --retry 3 --max-time 60 "https://nodejs.org/dist/v$version/SHASUMS256.txt")
        grep -Fqx "$sha  $archive" <<<"$sums" || bad "$archive 的校验值和 Node 官方公布的不同"
        curl -qfsSIL --retry 3 --max-time 60 -o /dev/null "${urls%% *}" || bad "国内镜像还没有 $archive"
        echo "  $arch 工蜂用 Node $version"
    done
done

# 命令和文字只看一份，两种芯片相同。这条命令只读本地清单，不启动 Orca。
REAL_ORCA=${apps[0]}
env -i HOME="$tmp" PATH=/usr/bin:/bin ORCA_USER_DATA_PATH="$tmp/data" \
    "$REAL_ORCA/Contents/Resources/bin/orca" agent-context --json >"$tmp/commands.json" ||
    bad "读不到 Orca 的命令清单"
python3 -I - "$REAL_ORCA/Contents/Resources/app.asar.unpacked/out" "$tmp/commands.json" \
    hive/SKILL.md hive/MAIN.md hive/README.md <<'PY' || failed=1
import glob, json, re, shlex, sys
out, commands, *guides = sys.argv[1:]
bad = []
text = {g: open(g, encoding='utf-8').read() for g in guides}

known = {c['command']: set(c['flags']) for c in json.load(open(commands))['commands']}
used = set()
for body in text.values():
    used.update(re.findall(r'`(orca [^`]+)`', body) + re.findall(r'^(orca .+)$', body, re.M))
for line in sorted(used):
    words = shlex.split(line)[1:]
    name = next((' '.join(words[:n]) for n in (3, 2, 1) if ' '.join(words[:n]) in known), None)
    if name is None:
        bad.append(f'没有这条命令：{line}')
        continue
    for flag in {w[2:].split('=')[0] for w in words if w.startswith('--')} - known[name]:
        bad.append(f'orca {name} 没有 --{flag}')
if len(used) < 15:
    bad.append(f'说明书里只找到 {len(used)} 条 orca 命令，核对方法可能失效了')

def flat(node, path=''):
    if isinstance(node, dict):
        for key, value in node.items():
            yield from flat(value, f'{path}.{key}')
    else:
        yield path, node
def words(pattern):
    files = [f for f in glob.glob(f'{out}/**/{pattern}', recursive=True) if 'Hant' not in f]
    return dict(flat(json.load(open(files[0], encoding='utf-8')))) if files else {}
english, chinese = words('en-*.json'), words('zh-*.json')
labels = [('远程主机', 'Remote hosts', '.settings.pages.remoteHosts'),
          ('SSH 远程主机', 'SSH hosts', '.settings.Settings.'),
          ('添加主机', 'Add host', '.settings.Ssh'), ('标签', 'Label', '.settings.SshTargetForm'),
          ('主机或别名', 'Host or alias', '.settings.SshTargetForm'),
          ('身份文件', 'Identity file', '.settings.SshTargetForm'),
          ('连接', 'Connect', '.settings.SshTargetCard'),
          ('使用 Node.js 镜像…', 'Use a Node.js mirror…', '.settings.nodeDistMirrorDialog')]
for zh, en, where in labels:
    if not any(where in key and str(value).rstrip(' *') == en and
               str(chinese.get(key)).rstrip(' *') == zh for key, value in english.items()):
        bad.append(f'设置页里找不到“{zh}”（{en}）')
    if zh not in text['hive/SKILL.md']:
        bad.append(f'说明书没提到“{zh}”')

print(f'  核对了 {len(used)} 条命令、{len(labels)} 处界面文字')
for item in bad:
    print('不符：' + item, file=sys.stderr)
sys.exit(bool(bad))
PY
[ "$failed" = 0 ] && echo "和真的 Orca 一致" || { echo "Orca 变了，请按上面的提示更新代码或说明书。" >&2; exit 1; }
