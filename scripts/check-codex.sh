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

# 登录工蜂要靠 Codex 给其他软件留的接口。照工蜂平时那样启动它，核对网址的样子、登录结果送不送得到、登录完认不认得出来。
hive() { /bin/bash "$repo/hive/bin/hive" "$@"; }
# shellcheck source=hive/lib/agents.sh
source "$repo/hive/lib/agents.sh"
url=$(hive _worker codex-login-start) && port=$(_login_port "$url") || bad "登录网址变了：${url:-没给出来}"
[ "$(_login_probe "$port")" = 404 ] || bad '看不出登录通道通没通'
[ "$(curl -qs --noproxy '*' "http://127.0.0.1:$port/auth/callback?code=x&state=x")" = 'State mismatch' ] || bad '登录结果送不到'
[ "$(hive _worker codex-login-poll)" = pending ] || bad '还在等登录时认不出来'
# 再来一次，换成登录到本机替身。它不问账号，直接当作本人点了同意。
python3 -I - "$HOME/issuer" <<'PY' &
from base64 import urlsafe_b64encode
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse
import json, sys, time

def encode(data):
    return urlsafe_b64encode(data).rstrip(b'=').decode()

class Issuer(BaseHTTPRequestHandler):
    challenge = None

    def log_message(self, *_):
        pass

    def do_GET(self):
        query = {k: v[0] for k, v in parse_qs(urlparse(self.path).query).items()}
        Issuer.challenge = query['code_challenge']
        self.send_response(302)
        self.send_header('Location', f"{query['redirect_uri']}?code=yes&state={query['state']}")
        self.end_headers()

    def do_POST(self):
        form = {k: v[0] for k, v in parse_qs(self.rfile.read(int(self.headers['Content-Length'])).decode()).items()}
        good = self.path == '/oauth/token' and encode(sha256(form.get('code_verifier', '').encode()).digest()) == Issuer.challenge
        now = int(time.time())
        account = {'chatgpt_plan_type': 'plus', 'chatgpt_account_id': 'test'}
        claims = {'iat': now, 'exp': now + 3600, 'https://api.openai.com/auth': account}
        token = '.'.join(encode(json.dumps(part).encode()) for part in ({'alg': 'none'}, claims, 'x'))
        reply = {'id_token': token, 'access_token': token, 'refresh_token': 'test', 'token_type': 'Bearer', 'expires_in': 3600}
        body = json.dumps(reply if good else {'error': 'invalid_grant'}).encode()
        self.send_response(200 if good else 400)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

server = HTTPServer(('127.0.0.1', 0), Issuer)
Path(sys.argv[1]).write_text(f'http://127.0.0.1:{server.server_port}')
server.serve_forever()
PY
issuer=$!
trap 'kill "$issuer"' EXIT
until [ -s "$HOME/issuer" ]; do sleep 0.1; done
url=$(CODEX_APP_SERVER_LOGIN_ISSUER=$(cat "$HOME/issuer") hive _worker codex-login-start) || bad '不能换一张新的登录网页'
curl -qsSL --noproxy '*' --max-time 20 "$url" | grep -q 'Signed in to Codex' || bad '登录完的网页变了'
[ "$(hive _worker codex-login-poll)" = logged_in ] || bad '网页登录以后识别不出来'
for ((i=0; i<50; i++)); do [ -e "$HOME/.hive/login/output" ] || break; sleep 0.1; done
[ ! -e "$HOME/.hive/login/output" ] || bad '登录完没有收尾'
rm "$HOME/.codex/auth.json"
[ "$(worker_codex_status)" = not_logged_in ] || bad '退出登录以后识别不出来'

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
