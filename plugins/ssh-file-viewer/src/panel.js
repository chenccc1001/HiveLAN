// SSH 文件查看面板：目录浏览 + 代码 / 表格 / PDF / 图片预览。所有读取都交给 worker（ssh 只读）。
import hljs from '../vendor/highlight.min.js'

let HOME = '~'
const TEXT_FIRST = 512 * 1024
const TEXT_MAX = 2 * 1024 * 1024
const TABLE_ROWS = 1000
const CHUNK = 600 * 1024
const PDF_MAX = 80 * 1024 * 1024
const IMG_MAX = 30 * 1024 * 1024

const $ = (id) => document.getElementById(id)
const els = {
  path: $('path'), filter: $('filter'), status: $('status'), entries: $('entries'),
  listView: $('list-view'), fileView: $('file-view'), fileName: $('file-name'),
  fileMeta: $('file-meta'), fileBody: $('file-body')
}

let cwd = HOME
let openToken = 0
let hovered = null // 鼠标所在的列表项
let currentFile = null // 正在预览的文件

// ---------- 复制路径 / 右键菜单 ----------
const toastEl = document.createElement('div')
toastEl.id = 'toast'
document.body.append(toastEl)
let toastTimer = 0
function toast(text, isError = false) {
  toastEl.textContent = text
  toastEl.classList.toggle('error', isError)
  toastEl.classList.add('show')
  clearTimeout(toastTimer)
  toastTimer = setTimeout(() => toastEl.classList.remove('show'), 1800)
}
async function copyText(text) {
  try {
    await req('clip.copy', { text }, 10000)
    toast(`已复制：${text}`)
  } catch (e) {
    toast(`复制失败：${errText(e)}`, true)
  }
}
const menuEl = document.createElement('div')
menuEl.id = 'menu'
menuEl.hidden = true
document.body.append(menuEl)
function hideMenu() { menuEl.hidden = true }
function showMenu(x, y, items) {
  menuEl.replaceChildren(...items.map((it) => {
    if (!it) { const hr = document.createElement('div'); hr.className = 'sep'; return hr }
    const [label, key, fn] = it
    const b = document.createElement('div')
    b.className = 'item'
    const l = document.createElement('span'); l.textContent = label
    const k = document.createElement('span'); k.className = 'key'; k.textContent = key
    b.append(l, k)
    b.addEventListener('click', () => { hideMenu(); fn() })
    return b
  }))
  menuEl.hidden = false
  const w = menuEl.offsetWidth, h = menuEl.offsetHeight
  menuEl.style.left = `${Math.max(4, Math.min(x, window.innerWidth - w - 4))}px`
  menuEl.style.top = `${Math.max(4, Math.min(y, window.innerHeight - h - 4))}px`
}
document.addEventListener('mousedown', (e) => { if (!menuEl.contains(e.target)) hideMenu() })
window.addEventListener('blur', hideMenu)
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') return hideMenu()
  // ⌥⌘C：复制鼠标所在项（或正在预览的文件）的完整路径
  if (e.metaKey && e.altKey && !e.shiftKey && !e.ctrlKey && e.code === 'KeyC') {
    const target = !els.fileView.hidden ? currentFile : (selected || hovered)?.path || cwd
    if (target) { e.preventDefault(); copyText(target) }
  }
})

const req = (name, input, timeoutMs = 60000) => orca.plugin.request(name, input, { timeoutMs })

function fmtSize(n) {
  if (!Number.isFinite(n)) return ''
  if (n < 1024) return `${n} B`
  const u = ['KB', 'MB', 'GB', 'TB']
  let i = -1
  do { n /= 1024; i++ } while (n >= 1024 && i < u.length - 1)
  return `${n.toFixed(n < 10 ? 1 : 0)} ${u[i]}`
}
const join = (dir, name) => (dir.endsWith('/') ? dir + name : `${dir}/${name}`)
const parent = (p) => {
  if (p === '/' || p === '~') return p
  const t = p.replace(/\/+$/, '')
  const i = t.lastIndexOf('/')
  return i <= 0 ? '/' : t.slice(0, i)
}
const errText = (e) => (e && (e.message || e.code)) || String(e)

function lower(name) { return name.toLowerCase() }
function kindOf(name) {
  const n = lower(name).replace(/\.gz$/, '')
  const ext = n.includes('.') ? n.slice(n.lastIndexOf('.') + 1) : ''
  if (ext === 'pdf' && !lower(name).endsWith('.gz')) return 'pdf'
  if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg'].includes(ext) && !lower(name).endsWith('.gz')) return 'image'
  if (['tsv', 'csv', 'tab'].includes(ext)) return 'table'
  return 'text'
}
const LANG = {
  r: 'r', rmd: 'markdown', qmd: 'markdown', py: 'python', ipynb: 'json', sh: 'bash', bash: 'bash', zsh: 'bash',
  js: 'javascript', mjs: 'javascript', ts: 'typescript', json: 'json', yml: 'yaml', yaml: 'yaml', md: 'markdown',
  toml: 'ini', ini: 'ini', cfg: 'ini', conf: 'ini', c: 'c', h: 'c', cpp: 'cpp', hpp: 'cpp', java: 'java',
  go: 'go', rs: 'rust', sql: 'sql', html: 'xml', xml: 'xml', css: 'css', pl: 'perl', smk: 'python',
  nf: 'groovy', makefile: 'makefile', mk: 'makefile', dockerfile: 'dockerfile', diff: 'diff', patch: 'diff'
}
function langOf(name) {
  const n = lower(name).replace(/\.gz$/, '')
  if (n === 'makefile' || n === 'snakefile') return n === 'snakefile' ? 'python' : 'makefile'
  if (n === 'dockerfile') return 'dockerfile'
  const ext = n.includes('.') ? n.slice(n.lastIndexOf('.') + 1) : ''
  return LANG[ext]
}

// ---------- 目录树 ----------
// 节点：{ name, type, size, path, depth, parent, expanded, children(null=没读过), loading, error }
let root = null
let selected = null
let visible = [] // 当前显示的节点（扁平）

function setStatus(text, isError = false) {
  els.status.textContent = text
  els.status.classList.toggle('error', isError)
}

const makeNode = (e, parentNode) => ({
  name: e.name, type: e.type, size: e.size,
  path: join(parentNode.path, e.name), depth: parentNode.depth + 1, parent: parentNode,
  expanded: false, children: null, loading: false, error: null
})

async function loadChildren(node) {
  node.loading = true
  node.error = null
  renderTree()
  try {
    const res = await req('remote.list', { path: node.path })
    if (node === root) node.path = res.path
    node.children = res.entries.map((e) => makeNode(e, node))
  } catch (e) {
    node.error = errText(e)
    node.children = null
  }
  node.loading = false
}

/** 换根目录 */
async function go(path) {
  showList()
  setStatus('读取中…')
  els.path.value = path
  const node = { name: '', type: 'd', path, depth: -1, parent: null, expanded: true, children: null }
  await loadChildren(node)
  if (node.error) {
    els.path.value = root ? root.path : path
    setStatus(`打不开：${node.error}`, true)
    if (root) renderTree()
    return
  }
  root = node
  cwd = root.path
  selected = null
  els.path.value = cwd
  els.filter.value = ''
  renderTree()
  try { await orca.storage.set('lastPath', cwd) } catch {}
}

async function toggle(node, open = !node.expanded) {
  if (node.type !== 'd') return
  node.expanded = open
  if (open && node.children === null && !node.loading) await loadChildren(node)
  renderTree()
}

/** 重新读取已展开的目录，保留展开状态 */
async function refresh() {
  if (!root) return go(cwd)
  const openPaths = new Set()
  const walk = (n) => { if (n.expanded) { openPaths.add(n.path); (n.children || []).forEach(walk) } }
  walk(root)
  const selPath = selected?.path
  setStatus('刷新中…')
  const reload = async (n) => {
    await loadChildren(n)
    for (const c of n.children || []) {
      if (openPaths.has(c.path)) { c.expanded = true; await reload(c) }
    }
  }
  await reload(root)
  selected = null
  const find = (n) => { for (const c of n.children || []) { if (c.path === selPath) selected = c; find(c) } }
  if (selPath) find(root)
  renderTree()
}

function flatten() {
  const out = []
  const f = lower(els.filter.value.trim())
  const matches = (n) => lower(n.name).includes(f)
  // 筛选时：显示名字匹配的项及其上级（只在已读取的目录里找）
  const keep = (n) => !f || matches(n) || (n.children || []).some(keep)
  const walk = (n) => {
    for (const c of n.children || []) {
      if (!keep(c)) continue
      out.push(c)
      if ((c.expanded || (f && (c.children || []).some(keep))) && c.children) walk(c)
      else if (c.expanded && (c.loading || c.error)) out.push({ placeholder: true, depth: c.depth + 1, text: c.loading ? '读取中…' : `打不开：${c.error}` })
    }
  }
  if (root) walk(root)
  return out
}

function renderTree() {
  if (!root) return
  visible = flatten()
  els.entries.replaceChildren(...visible.map((n) => {
    const li = document.createElement('li')
    li.style.paddingLeft = `${6 + n.depth * 14}px`
    if (n.placeholder) {
      li.className = 'placeholder'
      li.textContent = n.text
      return li
    }
    if (n === selected) li.classList.add('selected')
    const twisty = document.createElement('span')
    twisty.className = 'twisty'
    twisty.textContent = n.type === 'd' ? (n.expanded ? '⌄' : '›') : ''
    const icon = document.createElement('span')
    icon.className = 'icon'
    icon.textContent = n.type === 'd' ? '' : n.type === 'l' ? '⛓' : iconFor(n.name)
    const name = document.createElement('span')
    name.className = 'name'
    name.textContent = n.name
    name.title = n.path
    const size = document.createElement('span')
    size.className = 'size'
    size.textContent = n.type === 'd' ? '' : fmtSize(n.size)
    li.append(twisty)
    if (n.type !== 'd') li.append(icon)
    li.append(name, size)
    // 单击：选中；文件夹单击同时展开/收起。双击文件：打开预览
    li.addEventListener('click', () => {
      selected = n
      if (n.type === 'd') toggle(n)
      else renderTree()
    })
    li.addEventListener('dblclick', () => { if (n.type !== 'd') openFile(n.path, n) })
    li.addEventListener('mouseenter', () => { hovered = n })
    li.addEventListener('mouseleave', () => { if (hovered === n) hovered = null })
    li.addEventListener('contextmenu', (ev) => {
      ev.preventDefault()
      selected = n
      renderTree()
      const dir = n.parent ? n.parent.path : cwd
      showMenu(ev.clientX, ev.clientY, [
        ['复制完整路径', '⌥⌘C', () => copyText(n.path)],
        ['复制文件名', '', () => copyText(n.name)],
        ['复制所在文件夹路径', '', () => copyText(dir)],
        null,
        n.type === 'd'
          ? ['设为根目录', '', () => go(n.path)]
          : ['预览', '', () => openFile(n.path, n)]
      ])
    })
    return li
  }))
  const top = root.children || []
  const dirs = top.filter((e) => e.type === 'd').length
  const f = els.filter.value.trim()
  setStatus(`${dirs} 个文件夹，${top.length - dirs} 个文件${f ? `（筛选：只在已展开的文件夹里找）` : ''}`)
  els.entries.querySelector('li.selected')?.scrollIntoView({ block: 'nearest' })
}

/** 键盘：↑↓ 移动，← 收起/到上级，→ 展开，回车 打开 */
function onTreeKey(e) {
  if (!els.fileView.hidden || e.metaKey || e.ctrlKey || e.altKey) return
  if (document.activeElement === els.path || document.activeElement === els.filter) return
  const items = visible.filter((n) => !n.placeholder)
  const i = items.indexOf(selected)
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault()
    const j = i < 0 ? 0 : Math.max(0, Math.min(items.length - 1, i + (e.key === 'ArrowDown' ? 1 : -1)))
    selected = items[j]
    renderTree()
  } else if (e.key === 'ArrowRight' && selected?.type === 'd') {
    e.preventDefault()
    toggle(selected, true)
  } else if (e.key === 'ArrowLeft' && selected) {
    e.preventDefault()
    if (selected.type === 'd' && selected.expanded) toggle(selected, false)
    else if (selected.parent && selected.parent !== root) { selected = selected.parent; renderTree() }
  } else if (e.key === 'Enter' && selected) {
    e.preventDefault()
    selected.type === 'd' ? toggle(selected) : openFile(selected.path, selected)
  }
}

function iconFor(name) {
  const k = kindOf(name)
  return k === 'pdf' ? '📕' : k === 'image' ? '🖼' : k === 'table' ? '▦' : langOf(name) ? '📝' : '📄'
}

// ---------- 文件 ----------
function showList() {
  currentFile = null
  openToken++
  pinchHandler = null
  els.fileView.hidden = true
  els.listView.hidden = false
}

function openFile(path, entry) {
  currentFile = path
  const token = ++openToken
  pinchHandler = null
  els.listView.hidden = true
  els.fileView.hidden = false
  els.fileName.textContent = entry.name
  els.fileName.title = path
  els.fileMeta.textContent = fmtSize(entry.size)
  els.fileBody.replaceChildren(note('读取中…'))
  els.fileBody.classList.remove('wrap')
  els.fileBody.scrollTop = 0
  const k = kindOf(entry.name)
  const job = k === 'pdf' ? showPdf(path, entry, token)
    : k === 'image' ? showImage(path, entry, token)
    : k === 'table' ? showTable(path, entry, token)
    : showText(path, entry, token, TEXT_FIRST)
  job.catch((e) => {
    if (token === openToken) els.fileBody.replaceChildren(note(`读取失败：${errText(e)}`, true))
  })
}

function note(text, isError = false) {
  const d = document.createElement('div')
  d.className = isError ? 'note error' : 'note'
  d.textContent = text
  return d
}

async function showText(path, entry, token, maxBytes) {
  const r = await req('remote.readText', { path, maxBytes })
  if (token !== openToken) return
  if (r.binary) {
    els.fileBody.replaceChildren(note('这是二进制文件，没法当文本显示。'))
    return
  }
  const pre = document.createElement('pre')
  pre.className = 'code'
  const code = document.createElement('code')
  const lang = langOf(entry.name)
  // 太大的文件不做高亮，免得卡
  if (lang && r.text.length <= 400 * 1024 && hljs.getLanguage(lang)) {
    try {
      code.innerHTML = hljs.highlight(r.text, { language: lang, ignoreIllegals: true }).value
      code.className = 'hljs'
    } catch { code.textContent = r.text }
  } else code.textContent = r.text
  pre.append(code)
  const bar = toolbar()
  const wrapBtn = button('自动换行', () => els.fileBody.classList.toggle('wrap'))
  bar.append(wrapBtn)
  if (lower(entry.name).endsWith('.gz')) bar.append(span('（已解压显示）'))
  const parts = [bar, pre]
  if (r.truncated) {
    if (maxBytes < TEXT_MAX) {
      parts.push(button(`只显示了前 ${fmtSize(maxBytes)}，加载到 ${fmtSize(TEXT_MAX)}`, () => {
        els.fileBody.replaceChildren(note('读取中…'))
        showText(path, entry, token, TEXT_MAX).catch((e) => els.fileBody.replaceChildren(note(errText(e), true)))
      }, 'more'))
    } else parts.push(note(`文件太大，只显示前 ${fmtSize(maxBytes)}。完整内容请在服务器上用命令查看。`))
  }
  els.fileBody.replaceChildren(...parts)
}

function parseDelimited(text, sep) {
  // 简单 CSV/TSV 解析：TSV 按制表符切；CSV 支持双引号
  const lines = text.split(/\r?\n/)
  if (sep === '\t') return lines.map((l) => l.split('\t'))
  return lines.map((line) => {
    const out = []
    let cur = ''
    let inQ = false
    for (let i = 0; i < line.length; i++) {
      const c = line[i]
      if (inQ) {
        if (c === '"' && line[i + 1] === '"') { cur += '"'; i++ }
        else if (c === '"') inQ = false
        else cur += c
      } else if (c === '"') inQ = true
      else if (c === ',') { out.push(cur); cur = '' }
      else cur += c
    }
    out.push(cur)
    return out
  })
}

async function showTable(path, entry, token) {
  const r = await req('remote.readText', { path, maxBytes: TEXT_MAX })
  if (token !== openToken) return
  if (r.binary) return void els.fileBody.replaceChildren(note('这是二进制文件，没法当表格显示。'))
  const name = lower(entry.name).replace(/\.gz$/, '')
  let rows = parseDelimited(r.text, name.endsWith('.csv') ? ',' : '\t')
  if (r.truncated) rows.pop() // 最后一行可能被截断
  while (rows.length && rows[rows.length - 1].length === 1 && rows[rows.length - 1][0] === '') rows.pop()
  const total = rows.length
  const header = rows.shift() || []
  const body = rows.slice(0, TABLE_ROWS)
  const ncol = Math.max(header.length, ...body.slice(0, 50).map((x) => x.length))
  // 行名列：表头比数据少一列时（R 的 write.table 常见），补一个空表头
  const head = header.length === ncol - 1 ? ['', ...header] : header

  const table = document.createElement('table')
  table.className = 'grid'
  const thead = table.createTHead().insertRow()
  thead.append(cell('th', '#', 'rn'), ...Array.from({ length: ncol }, (_, i) => cell('th', head[i] ?? '')))
  const tb = table.createTBody()
  body.forEach((row, i) => {
    const tr = tb.insertRow()
    tr.append(cell('td', String(i + 1), 'rn'), ...Array.from({ length: ncol }, (_, j) => cell('td', row[j] ?? '')))
  })
  const bar = toolbar()
  bar.append(span(`${ncol} 列，显示前 ${body.length} 行${r.truncated || total - 1 > TABLE_ROWS ? '（文件更长，只预览开头）' : ''}`))
  bar.append(button('看原文', () => {
    els.fileBody.replaceChildren(note('读取中…'))
    showText(path, entry, token, TEXT_FIRST).catch((e) => els.fileBody.replaceChildren(note(errText(e), true)))
  }))
  els.fileBody.replaceChildren(bar, table)
}

function cell(tag, text, cls) {
  const c = document.createElement(tag)
  c.textContent = text
  c.title = text
  if (cls) c.className = cls
  return c
}
function saveButton(bytes, name) {
  const b = button('保存到本机', async () => {
    try {
      const buf = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength)
      const r = await orca.files.saveAs({ data: buf, suggestedName: name }); if (r?.status === "saved") b.textContent = "已保存"
    } catch (e) { b.textContent = `保存失败：${errText(e)}` }
  })
  b.style.marginLeft = 'auto'
  return b
}
function toolbar() { const d = document.createElement('div'); d.className = 'toolbar'; return d }
function span(t) { const s = document.createElement('span'); s.className = 'note'; s.style.padding = '0'; s.textContent = t; return s }
function button(t, fn, cls) { const b = document.createElement('button'); b.textContent = t; if (cls) b.className = cls; b.addEventListener('click', fn); return b }

async function fetchBytes(path, size, token, onProgress) {
  const out = new Uint8Array(size)
  let off = 0
  while (off < size) {
    const r = await req('remote.readChunk', { path, offset: off, length: Math.min(CHUNK, size - off) }, 120000)
    if (token !== openToken) throw Object.assign(new Error('cancelled'), { cancelled: true })
    const bin = atob(r.data)
    if (bin.length === 0) break
    for (let i = 0; i < bin.length; i++) out[off + i] = bin.charCodeAt(i)
    off += bin.length
    onProgress?.(off, size)
  }
  return out.subarray(0, off)
}

// ---------- 双指缩放（Mac 触控板捏合 = 按住 Ctrl 的滚轮事件） ----------
let pinchHandler = null
els.fileBody.addEventListener('wheel', (e) => {
  if (!e.ctrlKey || !pinchHandler) return
  e.preventDefault()
  pinchHandler(Math.exp(-e.deltaY * 0.01), e)
}, { passive: false })

/** 缩放后保持锚点（手指位置）下的内容不动；anchor 为 null 时以视窗中心为锚 */
function keepAnchor(anchor, ratio, relayout) {
  const box = els.fileBody
  const r = box.getBoundingClientRect()
  const x = anchor ? anchor.clientX - r.left : box.clientWidth / 2
  const y = anchor ? anchor.clientY - r.top : box.clientHeight / 2
  const cx = box.scrollLeft + x
  const cy = box.scrollTop + y
  relayout()
  box.scrollLeft = cx * ratio - x
  box.scrollTop = cy * ratio - y
}

async function showImage(path, entry, token) {
  if (entry.size > IMG_MAX) return void els.fileBody.replaceChildren(note(`图片太大（${fmtSize(entry.size)}），不预览。`))
  const bytes = await fetchBytes(path, entry.size, token, (a, b) => els.fileBody.replaceChildren(note(`下载中 ${Math.round((a / b) * 100)}%`)))
  const ext = lower(entry.name).split('.').pop()
  const type = ext === 'svg' ? 'image/svg+xml' : ext === 'jpg' ? 'image/jpeg' : `image/${ext}`
  const img = document.createElement('img')
  img.src = URL.createObjectURL(new Blob([bytes], { type }))
  img.style.maxWidth = 'none'
  let scale = 1 // 1 = 适应宽度
  const fit = () => Math.max(50, Math.min(img.naturalWidth || 800, els.fileBody.clientWidth - 16))
  const maxScale = () => Math.max(8, (4 * (img.naturalWidth || 800)) / fit())
  const info = span('100%')
  const apply = () => {
    img.style.width = `${fit() * scale}px`
    info.textContent = `${Math.round(scale * 100)}%`
  }
  const zoomTo = (next, anchor) => {
    next = Math.min(maxScale(), Math.max(0.2, next))
    const ratio = next / scale
    scale = next
    keepAnchor(anchor, ratio, apply)
  }
  img.addEventListener('load', apply)
  img.title = '双指捏合缩放'
  pinchHandler = (f, e) => zoomTo(scale * f, e)
  const wrap = document.createElement('div')
  wrap.className = 'img-wrap'
  wrap.append(img)
  const bar = toolbar()
  bar.classList.add('pin')
  bar.append(button('－', () => zoomTo(scale / 1.25)), button('＋', () => zoomTo(scale * 1.25)), button('适应', () => zoomTo(1)), info, saveButton(bytes, entry.name))
  els.fileBody.replaceChildren(bar, wrap)
}

let pdfjs = null
async function loadPdfjs() {
  if (!pdfjs) {
    pdfjs = await import('../vendor/pdf.min.mjs')
    pdfjs.GlobalWorkerOptions.workerSrc = new URL('../vendor/pdf.worker.min.mjs', import.meta.url).href
  }
  return pdfjs
}

async function showPdf(path, entry, token) {
  if (entry.size > PDF_MAX) return void els.fileBody.replaceChildren(note(`PDF 太大（${fmtSize(entry.size)}），不预览。`))
  const [lib, bytes] = await Promise.all([
    loadPdfjs(),
    fetchBytes(path, entry.size, token, (a, b) => els.fileBody.replaceChildren(note(`下载中 ${Math.round((a / b) * 100)}%`)))
  ])
  if (token !== openToken) return
  const doc = await lib.getDocument({ data: bytes.slice(), isEvalSupported: false }).promise
  if (token !== openToken) return

  let zoom = 1 // 1 = 适应宽度
  const fitWidth = Math.max(200, els.fileBody.clientWidth - 24)
  const bar = toolbar()
  const pagesBox = document.createElement('div')
  pagesBox.className = 'pdf-pages'
  const info = span('')
  const showInfo = () => { info.textContent = `${Math.round(zoom * 100)}% · 共 ${doc.numPages} 页` }
  bar.classList.add('pin')
  bar.append(button('－', () => zoomTo(zoom / 1.25)), button('＋', () => zoomTo(zoom * 1.25)), button('适应', () => zoomTo(1)), info, saveButton(bytes, entry.name))
  els.fileBody.replaceChildren(bar, pagesBox)

  /** @type {{page:any, canvas:HTMLCanvasElement, w1:number, h1:number, drawn:number}[]} */
  const pages = []
  let moreBtn = null
  const layout = () => {
    for (const p of pages) {
      p.canvas.style.width = `${p.w1 * zoom}px`
      p.canvas.style.height = `${p.h1 * zoom}px`
    }
    showInfo()
  }

  // 先按 CSS 放大（马上跟手），手停下后再按新清晰度重画
  let drawId = 0
  let drawTimer = 0
  const scheduleDraw = (delay = 250) => {
    clearTimeout(drawTimer)
    drawTimer = setTimeout(drawAll, delay)
  }
  async function drawAll() {
    const id = ++drawId
    const dpr = window.devicePixelRatio || 1
    // 先画视窗附近的页
    const view = els.fileBody.getBoundingClientRect()
    const order = [...pages].sort((a, b) => dist(a) - dist(b))
    function dist(p) {
      const r = p.canvas.getBoundingClientRect()
      return r.bottom < view.top ? view.top - r.bottom : r.top > view.bottom ? r.top - view.bottom : 0
    }
    for (const p of order) {
      if (id !== drawId || token !== openToken) return
      if (p.drawn === zoom) continue
      const base = p.page.getViewport({ scale: 1 })
      const vp = p.page.getViewport({ scale: (p.w1 / base.width) * zoom * dpr })
      const off = document.createElement('canvas')
      off.width = Math.floor(vp.width)
      off.height = Math.floor(vp.height)
      await p.page.render({ canvasContext: off.getContext('2d'), viewport: vp }).promise
      if (id !== drawId) return
      p.canvas.width = off.width
      p.canvas.height = off.height
      p.canvas.getContext('2d').drawImage(off, 0, 0)
      p.drawn = zoom
    }
  }

  const zoomTo = (next, anchor) => {
    next = Math.min(6, Math.max(0.3, next))
    const ratio = next / zoom
    zoom = next
    keepAnchor(anchor, ratio, layout)
    scheduleDraw()
  }
  pinchHandler = (f, e) => zoomTo(zoom * f, e)

  async function addPages(upTo) {
    moreBtn?.remove()
    for (let i = pages.length + 1; i <= upTo; i++) {
      const page = await doc.getPage(i)
      if (token !== openToken) return
      const base = page.getViewport({ scale: 1 })
      const canvas = document.createElement('canvas')
      const p = { page, canvas, w1: fitWidth, h1: (fitWidth * base.height) / base.width, drawn: 0 }
      pages.push(p)
      pagesBox.append(canvas)
    }
    layout()
    if (pages.length < doc.numPages) {
      moreBtn = button(`再显示 ${Math.min(30, doc.numPages - pages.length)} 页`, () => addPages(Math.min(doc.numPages, pages.length + 30)), 'more')
      pagesBox.append(moreBtn)
    }
    scheduleDraw(0)
  }
  await addPages(Math.min(doc.numPages, 30))
}

// ---------- 主题 ----------
function syncTheme() {
  const dark = document.documentElement.classList.contains('dark')
  $('hl-theme').href = new URL(`../vendor/hl-${dark ? 'dark' : 'light'}.css`, import.meta.url).href
}

// ---------- 启动 ----------
$('btn-up').addEventListener('click', () => go(parent(cwd)))
$('btn-home').addEventListener('click', () => go(HOME))
$('btn-refresh').addEventListener('click', refresh)
$('btn-back').addEventListener('click', showList)
els.fileName.addEventListener('contextmenu', (ev) => {
  ev.preventDefault()
  if (!currentFile) return
  const name = currentFile.slice(currentFile.lastIndexOf('/') + 1)
  showMenu(ev.clientX, ev.clientY, [
    ['复制完整路径', '⌥⌘C', () => copyText(currentFile)],
    ['复制文件名', '', () => copyText(name)],
    ['复制所在文件夹路径', '', () => copyText(parent(currentFile))]
  ])
})
els.path.addEventListener('keydown', (e) => { if (e.key === 'Enter') go(els.path.value.trim() || HOME) })
els.filter.addEventListener('input', renderTree)
document.addEventListener('keydown', onTreeKey)
try { orca.on('theme', syncTheme) } catch {}
syncTheme()

try {
  const cfg = await req('remote.config', {})
  if (cfg && cfg.home) HOME = cfg.home
  $('btn-home').title = `回到 ${HOME}（${cfg.host}）`
} catch {}
let start = HOME
try {
  const saved = await orca.storage.get('lastPath')
  if (typeof saved === 'string' && saved) start = saved
} catch {}
go(start)
