#!/bin/bash
# 用临时账号目录和本机替身核对 Codex，不登录真实账号。
set -eu -o pipefail
cd "$(dirname "$0")/.."
repo=$PWD
# Codex 拒绝把自己的辅助命令写到 macOS 自动分配的 TMPDIR。用 /tmp 下独立的目录。
tmp=$(mktemp -d /tmp/hive-codex.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT

case $(uname -m) in
    arm64) cpu=arm64; target=aarch64-apple-darwin ;;
    x86_64) cpu=x64; target=x86_64-apple-darwin ;;
    *) echo '这项检查须在 Mac 上运行。' >&2; exit 2 ;;
esac
get() { curl -qfsSL --retry 3 --connect-timeout 20 --max-time 240 "$@"; }
version=$(get https://registry.npmjs.org/@openai%2fcodex/latest |
    python3 -I -c 'import json,sys; print(json.load(sys.stdin)["version"])')
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
get -o "$tmp/codex.tgz" "https://registry.npmjs.org/@openai/codex/-/codex-$version-darwin-$cpu.tgz"
tar -xzf "$tmp/codex.tgz" -C "$tmp" "package/vendor/$target"
dir="$tmp/package/vendor/$target"

env -i HOME="$tmp" PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/bash -eu -o pipefail -s -- "$repo" "$dir" "$target" "$version" <<'BASH'
repo=$1 dir=$2 expected_target=$3 expected_version=$4
cd "$HOME"
# shellcheck source=hive/lib/worker.sh
source "$repo/hive/lib/worker.sh"
bad() { printf 'Codex %s：%s\n' "$expected_version" "$*" >&2; exit 1; }
asset() { target=$expected_target; version=$expected_version; sha=check; }
# shellcheck source=hive/lib/common.sh
source "$repo/hive/lib/common.sh"
printf 'check\n' >"$dir/.sha256"
worker_codex_ready "codex-$expected_target" "$dir" || bad '安装包结构或版本变了'
mkdir -p "$HOME/.local/bin" "$HOME/.codex"
printf '%s\n' 'cli_auth_credentials_store = "file"' >"$HOME/.codex/config.toml"
ln -s "$dir/bin/codex" "$HOME/.local/bin/codex"
codex="$dir/bin/codex"
[ "$(worker_codex_status)" = not_logged_in ] || bad '未登录时识别不出来'

# 核对真的设备登录命令输出，用本机替身回一个假码，随后立即终止登录。
python3 -I - "$codex" >"$HOME/device-output" <<'PY'
from http.server import BaseHTTPRequestHandler, HTTPServer
from subprocess import PIPE, run
from threading import Thread
import sys

class DeviceCode(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        is_code = self.path == '/api/accounts/deviceauth/usercode'
        self.send_response(200 if is_code else 400)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        if is_code:
            self.wfile.write(b'{"device_auth_id":"test","user_code":"ABCD-EFGH","interval":"0"}')

with HTTPServer(('127.0.0.1', 0), DeviceCode) as server:
    Thread(target=server.serve_forever, daemon=True).start()
    issuer = f'http://127.0.0.1:{server.server_port}'
    result = run([sys.argv[1], 'login', '--device-auth', '--experimental_issuer', issuer],
                 stdout=PIPE, stderr=PIPE, timeout=15, check=False)
    sys.stdout.buffer.write(result.stdout.replace(issuer.encode(), b'https://auth.openai.com'))
PY
[ "$(_codex_device_info "$HOME/device-output")" = 'https://auth.openai.com/codex/device ABCD-EFGH' ] ||
    bad '认不出设备登录命令的输出'
printf '%s\n' 'test-only' | "$codex" login --with-api-key >/dev/null 2>&1 || bad '不能从输入读取登录参数'
[ "$(worker_codex_status)" = logged_in ] || bad '登录以后识别不出来'
"$codex" execpolicy check --rules "$repo/hive/rules/hive.rules" /@HIVE_ENTRY@/hive list |
    python3 -I -c 'import json,sys; sys.exit(json.load(sys.stdin).get("decision") != "allow")' ||
    bad 'Codex 读不懂 HiveLAN 的放行规则'

# Codex 会直接拒绝它认为危险的写法，比如 rm -rf，用户就装不上。让替身模型照说明书回那一行安装命令，看它肯不肯运行。
# 网络指向一个没人听的端口，走到“暂时没装上”就算运行过了，不会真的安装。
CODEX_HOME="$HOME/trial" https_proxy=http://127.0.0.1:9 python3 -I - "$codex" "$repo/hive/README.md" "$HOME" <<'PY' || bad '拒绝运行说明书里的安装命令'
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from subprocess import DEVNULL, run
from threading import Thread
import json, os, sys

codex, readme, home = sys.argv[1:]
line = Path(readme).read_text().split('```bash\n( d=')[1].split('\n```')[0]
call = {'cmd': '( d=' + line, 'yield_time_ms': 30000}
results = []

class Model(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        results.extend(str(i.get('output')) for i in body['input'] if i['type'].endswith('_call_output'))
        if results:
            item = {'type': 'message', 'role': 'assistant', 'id': 'm', 'content': [{'type': 'output_text', 'text': '好'}]}
        elif 'exec_command' in [t.get('name') for t in body['tools']]:
            item = {'type': 'function_call', 'id': 'f', 'call_id': 'c', 'name': 'exec_command', 'arguments': json.dumps(call)}
        else:
            code = f'text(JSON.stringify(await tools.exec_command({json.dumps(call)})))'
            item = {'type': 'custom_tool_call', 'id': 'f', 'call_id': 'c', 'name': 'exec', 'input': code}
        usage = {'input_tokens': 1, 'output_tokens': 1, 'total_tokens': 2}
        events = [{'type': 'response.created', 'response': {'id': 'r'}},
                  {'type': 'response.output_item.done', 'output_index': 0, 'item': item},
                  {'type': 'response.completed', 'response': {'id': 'r', 'usage': usage}}]
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        for event in events:
            self.wfile.write(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n".encode())

with HTTPServer(('127.0.0.1', 0), Model) as server:
    Thread(target=server.serve_forever, daemon=True).start()
    Path(os.environ['CODEX_HOME']).mkdir()
    Path(os.environ['CODEX_HOME'], 'config.toml').write_text(f'''
model = "test"
model_provider = "test"
approval_policy = "never"
sandbox_mode = "danger-full-access"
[model_providers.test]
name = "test"
base_url = "http://127.0.0.1:{server.server_port}/v1"
wire_api = "responses"
''')
    run([codex, 'exec', '--skip-git-repo-check', '-C', home, '安装'],
        stdin=DEVNULL, stdout=DEVNULL, stderr=DEVNULL, timeout=60, check=False)
# 被拒绝时，回给模型的话里会带着整条命令，也有“暂时没装上”，要分开。
if not any('暂时没装上' in r and 'mktemp' not in r for r in results):
    sys.exit('\n'.join(results) or '没有拿到运行结果')
PY
printf 'Codex %s 的安装包、登录、规则和安装命令核对通过\n' "$expected_version"
BASH
