// worker 在 Orca 桌面端（你的主力电脑）运行，用 ssh 到远端服务器执行只读命令：find / head / dd / stat。
// 不在服务器上安装任何东西，也不执行任何写入、删除命令。
// 连哪台服务器：读 ~/.config/orca-ssh-file-viewer/config.json 里的 host（~/.ssh/config 里的别名）。
import type { OrcaWorkerApi } from 'orca/worker'
import { spawn } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import type { Entry } from './protocol.ts'

const CONFIG_PATH = join(homedir(), '.config', 'orca-ssh-file-viewer', 'config.json')

/** 每次请求都重新读配置，改了配置不用重载插件 */
function loadConfig(): { host: string; home: string } {
  let raw: { host?: unknown; home?: unknown } = {}
  try {
    raw = JSON.parse(readFileSync(CONFIG_PATH, 'utf8'))
  } catch {
    throw Object.assign(new Error(`还没配置服务器：请创建 ${CONFIG_PATH}，内容如 {"host": "my-server", "home": "~"}`), { code: 'no_config' })
  }
  const host = typeof raw.host === 'string' ? raw.host.trim() : ''
  // 只接受普通的 ssh 别名 / 主机名，防止被当成 ssh 选项
  if (!/^[A-Za-z0-9][A-Za-z0-9._@-]{0,200}$/.test(host)) {
    throw Object.assign(new Error(`配置里的 host 不合法：${CONFIG_PATH}`), { code: 'bad_config' })
  }
  const home = typeof raw.home === 'string' && raw.home.trim() ? raw.home.trim() : '~'
  return { host, home }
}
const MAX_OUTPUT = 4 * 1024 * 1024
const MAX_CHUNK = 600 * 1024
const MAX_TEXT = 2 * 1024 * 1024

const SSH_ARGS = [
  '-o', 'BatchMode=yes',
  '-o', 'ConnectTimeout=10',
  // 复用一条连接，翻目录时不用每次重新握手
  '-o', 'ControlMaster=auto',
  '-o', 'ControlPath=/tmp/orca-ssh-file-viewer-%C',
  '-o', 'ControlPersist=300'
]

/** 远端 sh 的单引号转义 */
function q(s: string): string {
  return `'${s.replace(/'/g, `'\\''`)}'`
}

function checkPath(p: unknown): string {
  if (typeof p !== 'string' || p.length === 0 || p.length > 4096 || /[\0\n\r]/.test(p)) {
    throw Object.assign(new Error('路径不合法'), { code: 'bad_path' })
  }
  return p
}

// 公共前缀：把 ~ 展开成远端 $HOME
const PRELUDE = `set -e
p=$1
case "$p" in "~") p="$HOME";; "~/"*) p="$HOME/\${p#\\~/}";; esac
`

function runRemote(script: string, args: string[], signal?: AbortSignal): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const remote = `sh -s -- ${args.map(q).join(' ')}`
    const { host } = loadConfig()
    const child = spawn('/usr/bin/ssh', [...SSH_ARGS, '--', host, remote], { stdio: ['pipe', 'pipe', 'pipe'] })
    const out: Buffer[] = []
    let outLen = 0
    let err = ''
    const timer = setTimeout(() => child.kill('SIGTERM'), 60_000)
    const onAbort = () => child.kill('SIGTERM')
    signal?.addEventListener('abort', onAbort, { once: true })
    child.stdout.on('data', (b: Buffer) => {
      outLen += b.length
      if (outLen > MAX_OUTPUT) child.kill('SIGTERM')
      else out.push(b)
    })
    child.stderr.on('data', (b: Buffer) => {
      if (err.length < 4000) err += b.toString('utf8')
    })
    child.on('error', (e) => {
      clearTimeout(timer)
      reject(e)
    })
    child.on('close', (code) => {
      clearTimeout(timer)
      signal?.removeEventListener('abort', onAbort)
      if (code === 0) resolve(Buffer.concat(out))
      else {
        const msg = err.trim().split('\n').slice(-2).join(' ') || `ssh 退出码 ${code}`
        reject(Object.assign(new Error(msg), { code: 'remote_failed' }))
      }
    })
    child.stdin.end(script)
  })
}

async function list(path: string, signal?: AbortSignal) {
  const script = `${PRELUDE}cd -- "$p"
pwd
find . -mindepth 1 -maxdepth 1 -printf '%Y\\t%s\\t%T@\\t%P\\0'
`
  const buf = (await runRemote(script, [path], signal)).toString('utf8')
  const nl = buf.indexOf('\n')
  const abs = buf.slice(0, nl)
  const entries: Entry[] = []
  for (const rec of buf.slice(nl + 1).split('\0')) {
    if (!rec) continue
    const [type, size, mtime, ...rest] = rec.split('\t')
    entries.push({ type: type === 'N' ? 'l' : type, size: Number(size), mtime: Number(mtime) * 1000, name: rest.join('\t') })
  }
  entries.sort((a, b) => Number(b.type === 'd') - Number(a.type === 'd') || a.name.localeCompare(b.name))
  return { path: abs, entries }
}

async function readText(path: string, maxBytes: number, signal?: AbortSignal) {
  const n = Math.max(1024, Math.min(MAX_TEXT, Math.floor(maxBytes) || 0))
  // 先输出文件大小一行，再输出内容开头（.gz 先解压）
  const script = `${PRELUDE}stat -L -c %s -- "$p"
case "$p" in *.gz) gzip -dc -- "$p" 2>/dev/null | head -c ${n + 1} || true;; *) head -c ${n + 1} -- "$p";; esac
`
  const buf = await runRemote(script, [path], signal)
  const nl = buf.indexOf(10)
  const size = Number(buf.subarray(0, nl).toString('utf8'))
  let body = buf.subarray(nl + 1)
  const truncated = body.length > n
  if (truncated) body = body.subarray(0, n)
  const binary = body.subarray(0, 8192).includes(0)
  return { size, text: binary ? '' : body.toString('utf8'), truncated, binary }
}

async function readChunk(path: string, offset: number, length: number, signal?: AbortSignal) {
  const off = Math.max(0, Math.floor(offset) || 0)
  const len = Math.max(1, Math.min(MAX_CHUNK, Math.floor(length) || 0))
  const script = `${PRELUDE}stat -L -c %s -- "$p"
dd if="$p" iflag=skip_bytes,count_bytes skip=${off} count=${len} bs=65536 status=none | base64 -w0
`
  const buf = (await runRemote(script, [path], signal)).toString('utf8')
  const nl = buf.indexOf('\n')
  return { size: Number(buf.slice(0, nl)), data: buf.slice(nl + 1).trim() }
}

/** 写入本机剪贴板（pbcopy），只写不读 */
function copyLocal(text: unknown): Promise<{ ok: true }> {
  if (typeof text !== 'string' || text.length > 100_000) {
    throw Object.assign(new Error('内容不合法'), { code: 'bad_text' })
  }
  return new Promise((resolve, reject) => {
    const child = spawn('/usr/bin/pbcopy', [], { stdio: ['pipe', 'ignore', 'ignore'], env: { ...process.env, LANG: 'en_US.UTF-8', LC_ALL: 'en_US.UTF-8' } })
    child.on('error', reject)
    child.on('close', (code) => (code === 0 ? resolve({ ok: true }) : reject(new Error(`pbcopy 退出码 ${code}`))))
    child.stdin.end(text)
  })
}

export default function activate(orca: OrcaWorkerApi): void {
  orca.panels.handle('remote.config', async () => loadConfig())
  orca.panels.handle('remote.list', async ({ path }, { signal }) => list(checkPath(path), signal))
  orca.panels.handle('remote.readText', async ({ path, maxBytes }, { signal }) =>
    readText(checkPath(path), maxBytes, signal)
  )
  orca.panels.handle('clip.copy', async ({ text }) => copyLocal(text))
  orca.panels.handle('remote.readChunk', async ({ path, offset, length }, { signal }) =>
    readChunk(checkPath(path), offset, length, signal)
  )
}
