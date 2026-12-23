#!/bin/bash
# 拿真的 Orca 核对 Node 清单、命令、派单说明和界面文字。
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

# 命令、技能和文字只看一份，两种芯片相同。不启动 Orca，只使用临时目录。
REAL_ORCA=${apps[0]}
isolated_orca() {
    env -i HOME="$tmp" PATH=/usr/bin:/bin ORCA_USER_DATA_PATH="$tmp/data" \
        "$REAL_ORCA/Contents/Resources/bin/orca" "$@"
}
isolated_orca agent-context --json >"$tmp/commands.json" ||
    bad "读不到 Orca 的命令清单"
isolated_orca skills get orca-computer-use >/dev/null || bad "打不开电脑操控说明"
isolated_orca skills get orchestration >/dev/null || bad "打不开派单说明"
isolated_orca skills get orchestration --reference placement-and-remote >/dev/null || bad "打不开远程派活说明"
isolated_orca skills install --skill orchestration --agent codex >/dev/null &&
    [ -s "$tmp/.agents/skills/orchestration/SKILL.md" ] || bad "Codex 的派单说明没有装到技能目录"
[ -x "$REAL_ORCA/Contents/Resources/Orca Computer Use.app/Contents/MacOS/orca-computer-use-macos" ] ||
    bad "找不到打开辅助功能权限时要用的 Orca Computer Use"
python3 -I - "$REAL_ORCA/Contents/Resources/app.asar.unpacked/out" "$tmp/commands.json" \
    hive/SKILL.md hive/MAIN.md hive/README.md README.md <<'PY' || failed=1
import glob, json, re, shlex, sys
out, commands, *guides = sys.argv[1:]
bad = []
text = {g: open(g, encoding='utf-8').read() for g in guides}

known = {c['command']: set(c['flags']) for c in json.load(open(commands))['commands']}
used = set()
for body in text.values():
    used.update(re.findall(r'`(orca [^`]+)`', body) + re.findall(r'^(orca .+)$', body, re.M))
# 自动填写和恢复另有几条表格里的操作和实测命令，正文没有写成长命令。
computer = ' --environment local --app Orca --no-screenshot --json'
used.update([
    'orca computer click --element-index 1' + computer,
    'orca computer set-value --element-index 1 --value example' + computer,
    'orca computer perform-secondary-action --element-index 1 --action Expand' + computer,
    'orca computer hotkey --key CmdOrCtrl+,' + computer,
    'orca environment forget --environment example --yes --json',
    'orca orchestration brief --dispatch example',
    'orca orchestration send --from example --type worker_done --subject example --body example --task-id example --dispatch-id example --outcome succeeded',
    'orca agent send orca_session_id:example example --environment local --json',
])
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

other_labels = {
    '.components.onboarding.agentSurface.chat.label': '聊天界面',
    '.components.onboarding.flow.actions.continue': '继续',
    '.components.managed-runtime.install': '安装 Codex',
    '.components.managed-runtime.failedTitle': '无法安装 Codex',
    '.components.managed-runtime.tryAgain': '重试',
    '.components.native-chat.signInNotice.signIn': '登录',
    '.components.native-chat.state.empty.title': '开始与 Codex 聊天',
    '.dashboard.sidebar.projects': '项目',
    '.auto.components.sidebar.SidebarSettingsHelpMenu.a428c25998': '设置',
    '.auto.components.settings.RuntimeHostAccessForm.addServer': '添加服务器',
    '.auto.components.settings.SshTargetForm.dc1dc52aaa': '用户名',
}
for key, zh in other_labels.items():
    label = re.sub(r'\{\{(?:agent|value0)\}\}', 'Codex', str(chinese.get(key)))
    if label != zh:
        bad.append(f'界面找不到“{zh}”（{key}）')

print(f'  核对了 {len(used)} 条命令、{len(labels) + len(other_labels)} 处界面文字')
for item in bad:
    print('不符：' + item, file=sys.stderr)
sys.exit(bool(bad))
PY
[ "$failed" = 0 ] && echo "和真的 Orca 一致" || { echo "Orca 变了，请按上面的提示更新代码或说明书。" >&2; exit 1; }
