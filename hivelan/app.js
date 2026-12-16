// HiveLAN 网页。别的电脑发来的名字等都当作不可信：一律经过 html`` 转义后再插入。
"use strict";
const $ = (id) => document.getElementById(id);
// 页面口令：登录时放在网址 # 后面，存进本标签页，随后从地址栏去掉。别的网页拿不到它。
(() => {
  const m = location.hash.match(/k=([0-9a-f]{32})/);
  if (m) { sessionStorage.setItem("hivelan_k", m[1]); history.replaceState(null, "", "/"); }
})();
const KEY = sessionStorage.getItem("hivelan_k") || "";
const api = (p, opt = {}) =>
  fetch(p, { ...opt, credentials: "same-origin", headers: { "X-HiveLAN-UI": KEY, "Content-Type": "application/json" } }).then(async (r) => {
    const j = await r.json().catch(() => ({}));
    if (r.status === 401) { expired(); throw new Error("页面过期了：在终端运行 ~/.local/bin/hivelan open 重新打开"); }
    if (!r.ok) { const e = new Error(j.error || r.statusText); e.status = r.status; e.uncertain = !!j.uncertain; throw e; }
    return j;
  });
let writeSeq = 0; // 每次改东西 +1：改之前发出的查询，回来时作废（旧状态不能盖住刚改的）
async function fetchP() { const seq = writeSeq, p = await api("/api/pair"); if (seq === writeSeq) P = p; }
const post = (p, body) => { writeSeq++; return api(p, { method: "POST", body: JSON.stringify(body || {}) }).finally(() => writeSeq++); };
// 页面过期：马上清掉屏幕上的邀请、验证码等，停止刷新
let dead = false;
function expired() {
  if (dead) return;
  dead = true;
  document.body.innerHTML = '<div style="max-width:520px;margin:80px auto;font:15px -apple-system,sans-serif;line-height:1.7"><h2>页面过期了</h2><p>为了安全，这个页面已经清空。在终端运行 <code>~/.local/bin/hivelan open</code> 重新打开（或对你的 AI 说"打开 HiveLAN 网页"）。</p></div>';
}

// 安全的模板：${} 里的内容自动转义；raw() 包着的是本页自己生成的 HTML
class Raw { constructor(s) { this.s = s; } }
const raw = (s) => new Raw(s);
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const part = (v) => (v instanceof Raw ? v.s : Array.isArray(v) ? v.map(part).join("") : v === false || v == null ? "" : esc(v));
function html(strs, ...vals) { let o = strs[0]; vals.forEach((v, i) => { o += part(v) + strs[i + 1]; }); return raw(o); }
const put = (el, h) => { el.innerHTML = h.s; };

const short = (n) => String(n || "").replace(/^hivelan-/, "");
// 给人看的名字：优先用系统设置里的电脑名（可以有中文），没有再用网络名
const nameOf = (c) => (c && c.info && c.info.display) || short(c && c.name);
const nameById = (id, fallback) => { const c = S && S.computers.find((x) => x.id === id); return c ? nameOf(c) : short(fallback); };
const ST = { queued: "排队中", running: "进行中", canceling: "正在停止", saving: "做完了，正在保存结果", done: "完成", failed: "失败", canceled: "已取消" };
const AGN = { codex: "Codex", claude: "Claude", antigravity: "Antigravity" };
const LOGIN_CMD = { claude: "claude", antigravity: "agy" }; // 只能在那台电脑上登录的 AI：在终端运行什么
const ready = (a) => a.installed && a.allowed && a.logged_in === "yes";
const autoOK = (a) => ready(a) && a.name !== "antigravity"; // 自动挑选只用这些（和后台同一套规则）；Antigravity 是实验支持，要明确指定
const unsure = (a) => a.installed && a.allowed && a.logged_in === "unknown"; // 登录状态查不出来

// 警告：结果还在保存（不要重派）和 AI 执行时有的操作没做，是两回事
const warnLine = (j) => j.status === "saving"
  ? html`<div class="hint">💾 任务已经做完，结果正在保存（自动重试）。<b>不要重新派这个活。</b></div>`
  : html`<div class="err">⚠️ 已返回结果，但部分操作没有执行：${j.warning}</div>`;
function toast(s) { const t = $("toast"); t.textContent = s; t.classList.add("show"); clearTimeout(t._h); t._h = setTimeout(() => t.classList.remove("show"), 1800); }
async function copy(s) { try { await navigator.clipboard.writeText(s); toast("已复制"); } catch { toast("复制不了，请手动选中复制"); } }
function confetti() {
  const box = $("confetti"), cols = ["#f5a524", "#5b5bd6", "#1fa971", "#ffd27a", "#8b8bf0"];
  for (let i = 0; i < 50; i++) {
    const e = document.createElement("i");
    e.style.left = Math.random() * 100 + "%"; e.style.background = cols[i % cols.length];
    e.style.animationDelay = Math.random() * 0.4 + "s";
    box.appendChild(e); setTimeout(() => e.remove(), 2600);
  }
}

const ICON = {
  monitor: `<svg width="46" height="38" viewBox="0 0 46 38" fill="none"><rect x="2" y="2" width="42" height="27" rx="5" fill="#eef0ff" stroke="#5b5bd6" stroke-width="2"/><path d="M17 36h12M23 29v7" stroke="#5b5bd6" stroke-width="2" stroke-linecap="round"/></svg>`,
  laptop: (c) => `<svg width="44" height="32" viewBox="0 0 44 32" fill="none"><rect x="7" y="3" width="30" height="20" rx="3" fill="${c}22" stroke="${c}" stroke-width="2"/><path d="M2 27h40l-3 3H5z" fill="${c}" opacity=".9"/></svg>`,
};

// ---------- 状态 ----------
let S = null;          // /api/status
let P = { active: false }; // /api/pair
let startErr = "";      // 新建邀请失败的原因（重画后也还在）
let loginErr = null;   // 第 3 步：替那台登录 Codex 出错时 {agent, err}（成功的网址和验证码由后台保存在 P.login）
let recheckAt = "";     // 上次点"重新检测"的时间（显示给用户看，知道点过了）
let celebrated = "";   // 已经为哪次加电脑撒过彩纸
const seen = new Set(); // 左侧已经出现过的电脑（新来的播放动画）

// ---------- 角色和电脑分组 ----------
function groups() {
  const cs = S ? S.computers : [];
  const self = cs.find((c) => c.self);
  const role = S ? S.role || "" : "";
  let main, helpers;
  if (role === "helper") {
    main = S.main_id ? cs.find((c) => c.id === S.main_id) || { id: S.main_id, name: "指挥电脑", online: false } : null;
    helpers = cs.filter((c) => c.self || c.member);
  } else {
    main = self;
    const listed = (id) => (S.helpers || []).some((h) => h.id === id); // 名单里有、但暂时核对不了权限的，也还是帮手（不用重装）
    helpers = cs.filter((c) => !c.self && (c.member || listed(c.id)));
  }
  const others = cs.filter((c) => c !== main && !helpers.includes(c));
  return { self, main, helpers, others, role };
}

// ---------- 左：电脑们 ----------
function meter(label, hive, other, right) {
  hive = Math.max(0, Math.min(100, hive)); other = Math.max(0, Math.min(100 - hive, other));
  return html`<div class="meter"><div class="lbl"><span>${label} <b>${Math.round(hive + other)}%</b></span><span>${right}</span></div>
    <div class="bar"><i class="hive" style="width:${hive.toFixed(1)}%"></i><i class="other" style="width:${other.toFixed(1)}%"></i></div></div>`;
}
function pcCard(c, roleName) {
  const i = c.info;
  const cls = roleName === "指挥" ? "main" : roleName === "帮手" ? "help" : "none";
  const isNew = !seen.has(c.id); seen.add(c.id);
  const sub = !c.online ? "不在线" : i ? `${i.os || ""}${c.self ? " · 这台" : c.latency_ms ? ` · ${c.latency_ms} 毫秒` : ""}` : c.error || "";
  let body = html``;
  if (c.online && i && (c.self || (c.member && i.trusts_you))) {
    const load = (i.load1 / Math.max(1, i.cpus)) * 100; // 系统负载（不能和进程 CPU 相减，分开显示）
    const hiveCPU = i.hive_cpu || 0;
    const hiveMem = i.mem_total_gb ? ((i.hive_mem_gb || 0) / i.mem_total_gb) * 100 : 0;
    const ag = (i.agents || []).filter((a) => a.installed);
    body = html`<div class="chips">${ag.length ? ag.map((a) => html`<span class="chip ${ready(a) ? "ok" : ""}">${AGN[a.name] || a.name}${ready(a) ? "" : !a.allowed ? " 不开放" : a.logged_in === "no" ? " 没登录" : " 登录未确认"}</span>`) : html`<span class="chip">没有 AI</span>`}</div>
      ${meter("CPU 负载", 0, load, `${i.cpus} 核${hiveCPU >= 1 ? ` · 派的活约占 ${Math.round(hiveCPU)}%` : ""}`)}
      ${meter("内存（含显存，估算）", hiveMem, i.mem_used_pct - hiveMem, `${i.mem_total_gb} GB`)}
      ${i.paused ? html`<div class="hint" style="margin-top:6px">暂停接活中</div>` : ""}`;
  } else if (c.online && i) {
    body = html`<div class="hint">${i.role === "main" ? "指挥电脑：只派活，不接活" : i.awaiting_pair ? "装好了，正在配对" : c.member ? "正在同步…" : "不在你的组里"}</div>`;
  }
  return html`<div class="pc ${isNew && S._ready ? "enter" : ""} ${c.online ? "" : "off"}">
    <h4>${nameOf(c)}<span class="role ${cls}">${roleName}</span></h4><div class="sub">${sub}</div>${body}</div>`;
}
function renderFleet() {
  const { main, helpers, others, role } = groups();
  const list = [];
  if (main && main.name) list.push(pcCard(main, role === "" ? "这台" : "指挥"));
  helpers.forEach((c) => list.push(pcCard(c, "帮手")));
  others.forEach((c) => list.push(pcCard(c, "其他")));
  put($("fleet"), html`${list}`);
}

// ---------- 中：连线图 ----------
function renderTopo() {
  const box = $("topo"), W = box.clientWidth;
  box.querySelectorAll(".node").forEach((n) => n.remove());
  const node = (cls, x, y, ico, nm, ns) => {
    const d = document.createElement("div");
    d.className = "node " + cls; d.style.left = x + "px"; d.style.top = y + "px";
    d.innerHTML = `<div class="ico">${ico}</div>${nm ? `<div class="nm">${esc(nm)}</div>` : ""}${ns ? `<div class="ns">${esc(ns)}</div>` : ""}`;
    box.appendChild(d);
  };
  const { main, helpers, role } = groups();
  const pairing = role !== "helper" && guiding() && !(P.test && P.test.status === "ok");
  const slots = helpers.filter((c) => !(pairing && P.paired && c.id === P.paired.id)).map((c) => ({ c }));
  if (pairing) slots.push({ pending: true, name: P.paired ? nameById(P.paired.id, P.paired.name) : P.found ? P.found.name : "新电脑" });
  else if (role !== "helper" && S && S.net.state === "running") slots.push({ idle: true });
  const mx = W / 2, my = 62, y = 250, busY = 160;
  const n = slots.length, gap = Math.min(150, (W - 60) / Math.max(1, n)), x0 = W / 2 - (gap * (n - 1)) / 2;
  node("main" + (role !== "helper" ? " me" : "") + (main && main.online === false ? " offline" : ""), mx, my, ICON.monitor,
    `${main && main.name ? nameOf(main) : "这台"} · 指挥电脑${role !== "helper" ? "（这台）" : ""}`, main && main.online === false ? "不在线" : "");
  let p = "";
  const xs = slots.map((_, i) => x0 + i * gap);
  if (n) {
    p += `<path d="M${mx} ${my + 36} V${busY}" stroke="#8b8bf0" stroke-width="2" fill="none"/>`;
    p += `<path d="M${Math.min(...xs, mx)} ${busY} H${Math.max(...xs, mx)}" stroke="#8b8bf0" stroke-width="2" fill="none" opacity=".55"/>`;
  }
  slots.forEach((s, i) => {
    const x = xs[i];
    if (s.idle) { node("idle", x, y, "+", helpers.length ? "再加一台" : "第一台帮手", ""); }
    else if (s.pending) { node("pending", x, y, ICON.laptop("#d98a0c"), s.name, `正在连接 · 第 ${Math.min(curStep(), 4)} / 4 步`); }
    else {
      const c = s.c, ag = (c.info?.agents || []).filter(ready).map((a) => AGN[a.name]).join(" · ");
      node((c.online ? "" : "offline") + (c.self ? " me" : ""), x, y, ICON.laptop(c.online ? "#5b5bd6" : "#9aa1b2"), nameOf(c), c.self ? "这台" : c.online ? ag || "—" : "不在线");
    }
    const col = s.idle ? "#c9cde0" : s.pending ? "#f5a524" : "#8b8bf0";
    p += `<path class="${s.pending ? "flow" : ""}" d="M${x} ${busY} V${y - 38}" stroke="${col}" stroke-width="2" ${s.idle ? `stroke-dasharray="4 6"` : ""} fill="none" marker-end="url(#ar${s.idle ? "g" : s.pending ? "h" : "v"})"/>`;
  });
  $("meshCap").hidden = !(S && S.mesh);
  for (let i = 0; S && S.mesh && i < n - 1; i++) {
    if (slots[i].idle || slots[i + 1].idle || slots[i].pending || slots[i + 1].pending) continue;
    p += `<path d="M${xs[i] + 44} ${y} H${xs[i + 1] - 44}" stroke="#f5a524" stroke-width="2" stroke-dasharray="2 5" stroke-linecap="round" fill="none" marker-end="url(#arh)" marker-start="url(#arhs)"/>`;
  }
  $("svg").innerHTML = markers() + p;
}
function markers() {
  const m = (id, c, o = "auto", rx = 7) => `<marker id="${id}" viewBox="0 0 10 10" refX="${rx}" refY="5" markerWidth="7" markerHeight="7" orient="${o}"><path d="M0 0L10 5L0 10z" fill="${c}"/></marker>`;
  return `<defs>${m("arv", "#8b8bf0")}${m("arh", "#f5a524")}${m("arhs", "#f5a524", "auto-start-reverse", 3)}${m("arg", "#c9cde0")}</defs>`;
}
// ---------- 右：步骤 ----------
const STEPS = [
  { t: "在那台电脑上装好 HiveLAN", where: "there", why: html`为了：让它能<b>接你派的活</b>。一般只有这一步要去那台电脑上做。` },
  { t: "让它加入你的网络", where: "here", why: html`为了：两台电脑能<b>安全地找到对方</b>（全程加密；连不上直连时走加密中转，中转方看不到内容）。` },
  { t: "登录它上面的 AI", where: "mixed", why: html`为了：它用<b>它上面登录的 Codex / Claude / Antigravity</b> 干活。` },
  { t: "试跑一个小活", where: "auto", why: html`为了：<b>亲眼确认</b>一切都通了。` },
];
const whereTag = (w) => w === "there" ? html`<span class="where there">在那台电脑上</span>` : w === "here" ? html`<span class="where here">在这台上点</span>` :
  w === "mixed" ? html`<span class="where here">已登录就自动跳过</span>` : html`<span class="where here">自动</span>`;

function pairedComputer() { return P.paired && S ? S.computers.find((c) => c.id === P.paired.id) : null; }
function pairedReady() { const c = pairedComputer(); return !!(c && c.online && c.member && c.info && c.info.trusts_you); }
function agentsOK() { const c = pairedComputer(); return pairedReady() && (c.info.agents || []).some(autoOK); }
let backToLogin = ""; // 试跑失败后用户点了"回到登录检查"（记下是哪一次试跑）
const guiding = () => P.active && !P.hidden; // 收起的引导不占右边
function curStep() {
  if (!guiding()) return 0;
  if (!P.found && !P.paired) return 1;
  if (!P.paired) return 2;
  if (backToLogin === P.sid + "/" + P.attempt || (!agentsOK() && !P.test)) return 3; // 用户自己点了"回到上一步"优先
  return 4;
}
const minsLeft = () => Math.max(0, Math.ceil((new Date(P.expires).getTime() - Date.now()) / 60000));
const waitedLong = () => P.created && Date.now() - new Date(P.created).getTime() > 90 * 1000;
function helperCount() { return groups().helpers.length; }
function headline() {
  const n = helperCount(), hs = groups().helpers;
  const stale = hs.filter((c) => c.bind === "revoked" || c.bind === "verify").length, stuck = hs.filter((c) => !c.member && c.bind !== "revoked" && c.bind !== "verify").length;
  if (stale) return { q: "有帮手要重新连接", s: `有 ${stale} 台要重新连接一次（旧配对失效了，或者是升级前重新加过、这版核对不了）。它先不接活，也不会被删掉：点下面「再加一台帮手电脑」，把它重新加一次就好。` };
  if (stuck) return { q: "帮手电脑都还在", s: `有 ${stuck} 台暂时核对不了权限，先不往它派活。不用重装，也不用重新加：通常是 ~/.hivelan 的权限被改了，修好后自动恢复。` };
  return n === 0
    ? { q: "让第一台电脑替你跑 agent 吗？", s: "把闲着的电脑叫来帮忙：你在这台说一句，它在那边干活。" }
    : { q: "再叫一台电脑来帮忙？", s: `已经有 ${n} 台在帮你。加进来以后，这台就能把活分给它。` };
}

function stepBody(k) {
  if (k === 0) return html`
    <div class="hint">在那台电脑上打开 Codex、Claude Code 或 Antigravity，把这句话发给它：</div>
    <div class="copy"><code>${P.say}</code><button class="btn sm ghost" data-copy="${P.say}">复制</button></div>
    <details class="hint"><summary style="font-size:11.5px;color:inherit;font-weight:500">那台电脑上没有 AI？</summary>
      打开「终端」，粘贴这一行回车：<div class="copy" style="margin-top:6px"><code>${P.cmd}</code><button class="btn sm ghost" data-copy="${P.cmd}">复制</button></div></details>
    <div class="wait"><div class="spin"></div><span>正在等它出现…（在同一个 Wi-Fi 会自动发现）</span></div>
    ${waitedLong() ? html`<div class="hint">装好了但这里一直没反应（比如两台不在同一个 Wi-Fi）？在那台电脑上打开 HiveLAN 网页（或让它的 AI 运行 <code>~/.local/bin/hivelan status</code>），把里面的<b>登录链接</b>拿到这台的浏览器里打开，用同一个账号登录。</div>` : ""}
    <div class="hint">邀请还有 ${minsLeft()} 分钟有效，只能用一次 · <button class="link" data-act="cancel">先不加了</button></div>`;
  if (k === 1) return html`
    <div class="found">✓ 发现了「${P.found.name}」</div>
    <a class="btn" href="${P.found.auth_url}" target="_blank" rel="noopener noreferrer">在这台电脑上打开授权页</a>
    <div class="hint">用和这台<b>同一个账号</b>登录，点「Connect / 连接」。登录完会自动往下走。</div>
    <div class="wait"><div class="spin"></div><span>等它上线…（邀请还有 ${minsLeft()} 分钟有效）</span></div>
    <div class="hint"><button class="link" data-act="cancel">先不加了</button></div>`;
  if (k === 2) {
    const c = pairedComputer();
    if (!pairedReady()) {
      const off = c && !c.online;
      return html`<div class="wait"><div class="spin"></div><span>${off ? html`「${nameById(P.paired.id, P.paired.name)}」现在不在线（关机或断网了），开机后会自动继续` : html`正在和「${nameById(P.paired.id, P.paired.name)}」握手…`}</span></div>
        <div class="hint"><button class="link" data-act="recheck">重新检测</button>${recheckAt ? `（${recheckAt} 查过）` : ""} · <button class="link" data-act="cancel">以后再继续（已经装好的不受影响，首页会留一个「继续设置」）</button></div>`;
    }
    const ags = (c.info.agents || []).filter((a) => a.installed);
    if (!ags.length) return html`<div class="err">那台电脑上还没有 Codex、Claude Code 或 Antigravity。先在那台电脑上装一个并登录，这里会自动打勾。</div>
      <div class="hint"><button class="link" data-act="recheck">重新检测</button>${recheckAt ? `（${recheckAt} 查过）` : ""} · <button class="link" data-act="cancel">以后再继续</button></div>`;
    return html`${ags.map((a) => {
      if (ready(a) && a.name === "antigravity") return html`<div class="agent ok"><b>Antigravity</b><span>✓ 已经登录（实验支持：不会自动用它）</span>
        <button class="btn sm ghost" data-act="trytest" data-agent="antigravity">用实验版 Antigravity 试跑</button></div>`;
      if (ready(a)) return html`<div class="agent ok"><b>${AGN[a.name]}</b><span>✓ 已经登录</span></div>`;
      if (!a.allowed) return html`<div class="agent"><b>${AGN[a.name]}</b><span class="hint">那台电脑没开放它</span></div>`;
      if (unsure(a)) return html`<div class="agent"><b>${AGN[a.name]}</b><span class="hint">查不出登录没有</span><button class="btn sm" data-act="trytest" data-agent="${a.name}">用它试跑看看</button></div>`;
      if (a.name === "codex") {
        const L = P.login && P.login.agent === "codex" && P.login.url ? P.login : null;
        if (L) return html`<div class="agent"><b>Codex</b>
          <a class="btn sm" href="${L.url}" target="_blank" rel="noopener noreferrer">打开授权页</a>
          <span class="hint">页面要你输入验证码时，填：</span><span class="bigcode">${L.code}</span><span class="hint">授权完成后自动打勾。</span>
          <span class="hint">打不开或验证码过期？<button class="link" data-act="login" data-agent="codex">重新授权</button>，或者在那台电脑的终端运行 <code>codex login</code> 自己登录。</span>
          ${loginErr && loginErr.agent === "codex" ? html`<span class="err">${loginErr.err}</span>` : ""}</div>`;
        return html`<div class="agent"><b>Codex</b><span class="hint">还没登录</span><button class="btn sm" data-act="login" data-agent="codex">在这台上授权</button>
          ${loginErr && loginErr.agent === "codex" ? html`<span class="err">${loginErr.err}</span>` : ""}</div>`;
      }
      return html`<div class="agent"><b>${AGN[a.name] || a.name}</b><span class="hint">还没登录。${AGN[a.name] || a.name} 需要在那台电脑上登录一次：在那台的终端运行 <code>${LOGIN_CMD[a.name] || a.name}</code>，按提示登录。</span></div>`;
    })}${backToLogin && agentsOK() ? html`<div><button class="btn sm" data-act="resumeTest">登录好了，再试跑一次</button></div>` : ""}<div class="hint">至少有一个 AI 登录好就能继续（登录完这里会自动打勾，可能要等几分钟）。<button class="link" data-act="recheck">我已经登录了，重新检测</button>${recheckAt ? `（${recheckAt} 查过）` : ""} · <button class="link" data-act="cancel">以后再继续</button></div>`;
  }
  if (k === 3) {
    const t = P.test, st = t ? t.status : "";
    const got = st === "ok" || st === "wrong";
    return html`<div class="run">
      <div class="${t ? "on" : ""}">派一个小活过去：算 2 的 100 次方</div>
      <div class="${st === "running" || got ? "on" : ""}">「${nameById(P.paired.id, P.paired.name)}」的 ${AGN[t?.agent] || "AI"} 收到，开始干活</div>
      <div class="${got ? "on" : ""}">拿回结果${got ? "：" + (t.result || "").slice(0, 60) : ""}</div></div>
      ${t && t.warning ? warnLine(t) : ""}
      ${st === "wrong" ? html`<div class="err">它回了，但答案不对。可能是 AI 没登录好或出了错。</div>${retryButtons(t)}` : ""}
      ${st === "failed" ? html`<div class="err">没跑通：${t.error || "失败"}</div>${retryButtons(t)}` : ""}
      ${(st === "failed" || st === "wrong") && !t.unsure ? html`<div class="hint"><button class="link" data-act="backlogin">回到上一步，检查 AI 登录</button></div>` : ""}
      ${!t || st === "queued" ? html`<div class="wait"><div class="spin"></div><span>正在派…</span></div>` : ""}
      ${st === "unknown" ? html`<div class="wait"><div class="spin"></div><span>暂时查不到进度（${t.error || "那台电脑没回应"}），会自动再查</span></div>` : ""}
      <div class="hint"><button class="link" data-act="cancel">以后再继续（帮手已经加好，首页会留一个「继续设置」）</button></div>`;
  }
  return html``;
}

// 试跑失败后的重试：同一个 AI 再试，或换那台电脑上另一个已登录的 AI
function retryButtons(t) {
  if (t.unsure) return html`<div class="hint">上次试跑时网络断了，那台电脑可能已经在跑。</div><button class="btn sm" data-act="retest" data-agent="${t.agent || ""}">用同一个 AI 再试（只确认上次的，不会重复跑）</button>`;
  const c = pairedComputer();
  const others = c && c.info ? (c.info.agents || []).filter((a) => ready(a) && a.name !== t.agent) : [];
  return html`<button class="btn sm" data-act="retest" data-agent="${t.agent || ""}">再试一次</button>
    ${others.map((a) => html` <button class="btn sm ghost" data-act="retest" data-agent="${a.name}">换 ${AGN[a.name] || a.name}${a.name === "antigravity" ? "（实验版）" : ""} 试</button>`)}`;
}

function rightView() {
  if (!S) return html`<div class="wait"><div class="spin"></div><span>正在连接 HiveLAN…</span></div>`;
  const net = S.net, role = S.role || "";
  if (role === "helper") return helperView();
  if (net.state !== "running") return loginView(net);
  if (guiding() && P.test && P.test.status === "ok") return doneView();
  const h = headline();
  if (!P.active && P.expired) {
    return html`<div class="steps"><div class="step active"><span class="circ">!</span><div style="flex:1">
      <div class="t big">邀请过期了</div><div class="why" style="margin-top:4px">之前复制的那句话已经不能用了（为了安全，邀请 30 分钟后作废）。点下面重新生成一句，再发给那台电脑的 AI。</div>
      <div class="body"><button class="btn honey" data-act="start">重新生成邀请</button> <button class="link" data-act="cancel">先不加了</button>
      ${startErr ? html`<div class="err">${startErr}</div>` : ""}</div></div></div></div>`;
  }
  if (!guiding()) {
    const resume = P.active && P.hidden && P.paired && !(P.test && P.test.status === "ok");
    return html`${resume ? html`<div class="banner">「${nameById(P.paired.id, P.paired.name)}」还没设置完。<button class="btn sm" data-act="resume">继续设置</button></div>` : ""}<div class="steps">
      <div class="step active"><span class="circ">＋</span>
        <div style="flex:1"><div class="t big">${h.q}</div><div class="why" style="margin-top:4px">${h.s}</div>
        <div class="body"><button class="btn honey" data-act="start" style="font-size:15px;padding:12px 22px">${helperCount() ? "再加一台帮手电脑" : "添加第一台帮手电脑"}</button>
        <div class="hint" style="margin-top:8px">一共 <b>4 步</b>，大约 3 分钟：第 1 步去那台电脑上发一句话，后面基本自动。</div>
        ${startErr ? html`<div class="err">${startErr}</div>` : ""}</div></div></div>
      ${STEPS.map((s, k) => html`<div class="step todo"><span class="circ">${k + 1}</span><div style="flex:1"><div class="t">${s.t}${whereTag(s.where)}</div><div class="why">${s.why}</div></div></div>`)}
    </div>`;
  }
  if (!P.paired && P.expires && Date.now() > new Date(P.expires).getTime()) {
    return html`<div class="steps"><div class="step active"><span class="circ">!</span><div style="flex:1">
      <div class="t big">邀请过期了</div><div class="why" style="margin-top:4px">为了安全，邀请 30 分钟后作废。点下面重新生成一句，再发给那台电脑的 AI。</div>
      <div class="body"><button class="btn honey" data-act="start">重新生成</button> <button class="link" data-act="cancel">先不加了</button>
      ${startErr ? html`<div class="err">${startErr}</div>` : ""}</div></div></div></div>`;
  }
  const cur = curStep();
  return html`<div class="progress"><div class="track"><div class="fill" style="width:${((cur - 1) / 4) * 100}%"></div></div><span>第 ${cur} / 4 步</span></div>
    <div class="steps">
      <div class="step done"><span class="circ">✓</span><div><div class="t">${h.q}</div></div></div>
      ${STEPS.map((s, k) => {
        const i = k + 1, st = i < cur ? "done" : i === cur ? "active" : "todo";
        return html`<div class="step ${st}"><span class="circ">${st === "done" ? "✓" : i}</span>
          <div style="flex:1;min-width:0"><div class="t">${s.t}${st === "done" ? "" : whereTag(s.where)}</div><div class="why">${s.why}</div>
          ${st === "active" ? html`<div class="body">${stepBody(k)}</div>` : ""}</div></div>`;
      })}
    </div>`;
}
function sayBox() {
  const s = P.test && P.test.agent === "antigravity" ? "把这个活放到帮手电脑上，用 Antigravity 做" : "把这个活放到帮手电脑上做";
  return html`<div class="copy"><code>“${s}”</code><button class="btn sm ghost" data-copy="${s}">复制</button></div>
    <div class="hint">也可以说：“让另一台电脑跑这个测试”“请另一台的 Claude 独立检查一下我的结论”。</div>`;
}
function doneView() {
  return html`<div class="done-card">
    <div class="big"><span style="color:#1fa971">✓</span> 「${nameById(P.paired.id, P.paired.name)}」已经在替你干活了</div>
    ${P.test && P.test.warning ? html`<div class="err">⚠️ 答案对了、电脑已经连通，但试跑时有操作没有执行（${P.test.warning}）。真正干活时可能需要在那台电脑上给它更多权限。</div>` : ""}
    <div class="hint">以后不用打开这个页面，直接对你的 Codex / Claude / Antigravity 说话就行：</div>
    ${sayBox()}
    <button class="btn honey" data-act="start">再叫一台电脑来帮忙</button>
    ${startErr ? html`<div class="err">${startErr}</div>` : ""}
    <button class="link" data-act="cancel">好了，先这样</button></div>`;
}
function loginView(net) {
  if (net.state === "needs_login" && net.auth_url) return html`<div class="steps"><div class="step active"><span class="circ">1</span><div style="flex:1">
    <div class="t big">先让这台电脑上线</div><div class="why" style="margin-top:4px">登录一个账号（谷歌 / 微软 / 苹果 / GitHub 都行），你的电脑们靠它<b>安全地互相找到</b>。以后加的每台电脑都用同一个账号。</div>
    <div class="body"><a class="btn" href="${net.auth_url}" target="_blank" rel="noopener noreferrer">去登录</a>
    <div class="hint">登录页由 Tailscale 提供，负责加密直连；HiveLAN 没有服务器，也不接管你的上网流量。</div></div></div></div></div>`;
  if (net.state === "error") return html`<div class="err">网络出了问题：${net.error}</div><div class="hint">对你的 AI 说「运行 ~/.local/bin/hivelan doctor，告诉我卡在哪」。</div>`;
  return html`<div class="wait"><div class="spin"></div><span>正在连接网络…${net.proxy && net.proxy !== "not_found" ? "（已自动兼容你的代理软件）" : ""}</span></div>
    ${net.proxy === "not_found" ? html`<div class="err">检测到代理软件的「假 IP」模式，但没找到能用的代理端口：试试关掉代理软件的「虚拟网卡 / 增强模式」。</div>` : ""}
    <div class="hint" style="margin-top:8px">一直卡在这里的话，检查网络或代理软件，或对你的 AI 说「运行 ~/.local/bin/hivelan doctor，告诉我卡在哪」。</div>`;
}
function helperView() {
  const { main } = groups();
  const net = S.net;
  if (net.state !== "running" && S.main_id) return loginView(net); // 网络没好（出错、要重新登录、正在连）先说网络，别显示"已连上"
  if (net.state === "error") return loginView(net);
  if (S.main_id && S.pair_pending) return html`<div class="steps"><div class="step active"><span class="circ">…</span><div style="flex:1">
    <div class="t big">快好了：在等指挥电脑确认</div><div class="why" style="margin-top:4px">指挥电脑确认记下这台以后才开始接活（通常几秒钟）。指挥电脑关着的话，打开它就会自动确认；30 分钟内没确认，这次配对会自动作废。</div>
    <div class="body"><div class="wait"><div class="spin"></div><span>等待中…</span></div></div></div></div></div>`;
  if (S.main_id) return html`<div class="done-card"><div class="big"><span style="color:#1fa971">✓</span> 这台是帮手电脑</div>
    <div class="hint">已经连上指挥电脑「${main ? nameOf(main) : "指挥电脑"}」。这台不用做任何事——回到指挥电脑，对 Codex / Claude / Antigravity 说话就行。</div>
    ${main && main.online === false ? html`<div class="hint">指挥电脑现在不在线，开机后会自动连上。</div>` : ""}</div>`;
  return html`<div class="steps"><div class="step active"><span class="circ">…</span><div style="flex:1">
    <div class="t big">${S.awaiting ? "装好了，等指挥电脑来配对" : "这台还没加入任何指挥电脑"}</div>
    <div class="why" style="margin-top:4px">${S.awaiting ? html`回到你的<b>指挥电脑</b>，它的网页会自动往下走。` : html`在指挥电脑的网页上点「加一台电脑」，把那句话发给这台的 AI。`}</div>
    ${net.state === "needs_login" && net.auth_url ? html`<div class="body"><div class="hint">指挥电脑那边一直没反应（比如两台不在同一个 Wi-Fi）？在<b>指挥电脑</b>的浏览器里打开这个链接，用同一个账号登录：</div>
      <div class="copy"><code>${net.auth_url}</code><button class="btn sm ghost" data-copy="${net.auth_url}">复制</button></div></div>` : html`<div class="body"><div class="wait"><div class="spin"></div><span>等待中…</span></div></div>`}
  </div></div></div>`;
}
let rightKey = "";
function renderRight() {
  const v = rightView();
  if (v.s === rightKey) return; // 内容没变就不重画（不打断复制、展开）
  rightKey = v.s;
  put($("right"), v);
}

// ---------- 自动推进 ----------
async function autoActions() {
  if (!P.active || !S || S.role === "helper") return;
  // 第 4 步的试跑由后台自动派，这里只负责庆祝
  if (P.test && P.test.status === "ok" && celebrated !== P.sid) {
    celebrated = P.sid; confetti(); refreshJobs();
  }
}

// ---------- 最近的活 ----------
const openJobs = new Set();
const jobPath = (j) => `/api/jobs/${encodeURIComponent(j.computer_id || "local")}/${encodeURIComponent(j.id)}`;
let jobsBusy = false, jobsAgain = false;
async function refreshJobs() {
  if (dead) return;
  if (jobsBusy) { jobsAgain = true; return; } // 上一次还没回来：等它回来再查一次，不叠加请求、不丢结果
  jobsBusy = true;
  try { await loadJobs(); } finally { jobsBusy = false; if (jobsAgain) { jobsAgain = false; refreshJobs(); } }
}
async function loadJobs() {
  try {
    const js = (await api("/api/jobs")) || [];
    const box = $("jobs");
    if (!js.length) { put(box, html`<div class="hint">还没有活。连好电脑后，直接对你的 Codex / Claude / Antigravity 说"把这个放到帮手电脑上做"。</div>`); return; }
    const nAct = js.filter((j) => ["queued", "running", "canceling"].includes(j.status)).length;
    put(box, html`${js.slice(0, nAct + 20).map((j) => {
      const key = (j.computer_id || "local") + "/" + j.id;
      const dir = j.direction === "out" ? `派给 ${nameById(j.computer_id, j.computer)}` : j.direction === "in" ? `${nameById(j.from_id, j.from_name)} 派来的` : "本机";
      const active = ["queued", "running"].includes(j.status);
      return html`<div class="job"><div class="head"><span>${dir} · ${AGN[j.request.agent] || j.request.agent}${j.request.mode === "review" ? " · 独立评审" : ""} · ${new Date(j.created).toLocaleString()}</span>
        <span class="st st-${ST[j.status] ? j.status : "failed"}">${ST[j.status] || "未知"}${j.error ? "：" + j.error : ""}</span>
        ${active ? html`<button class="btn ghost sm" data-act="cancelJob" data-path="${jobPath(j)}">取消</button>` : ""}</div>
        ${j.stale ? html`<div class="hint">那台电脑现在连不上，状态可能已经变了</div>` : ""}
        <div class="prompt">${j.request.prompt}</div>
        ${j.result ? html`<div class="res">${j.result}</div>` : ""}
        ${j.warning ? warnLine(j) : ""}
        <details data-key="${key}" data-path="${jobPath(j)}" ${openJobs.has(key) ? "open" : ""}><summary style="font-size:12px;font-weight:500">详情</summary><div class="jd"></div></details></div>`;
    })}`);
    box.querySelectorAll("details[data-key]").forEach((d) => {
      if (d.open) loadDetail(d);
      d.addEventListener("toggle", () => { if (d.open) { openJobs.add(d.dataset.key); loadDetail(d); } else openJobs.delete(d.dataset.key); });
    });
  } catch {}
}
async function loadDetail(d) {
  const out = d.querySelector(".jd");
  try {
    const j = await api(d.dataset.path);
    put(out, html`${j.warning ? warnLine(j) : ""}${j.result ? html`<b>结果</b><pre>${j.result}</pre>` : ""}${j.changes ? html`<b>改动的文件（在那台电脑上）</b><pre>${j.changes}</pre>` : ""}
      <b>日志（最后几十行）</b><pre>${j.log_tail || "（空）"}</pre><div class="hint">工作文件夹：${j.work_dir}${j.head ? " · 版本 " + j.head.slice(0, 10) : ""}</div>`);
  } catch (e) { put(out, html`<div class="err">${e.message}</div>`); }
}

// ---------- 手动派活和设置 ----------
let compKey = "";
function renderForm() {
  const cs = S.computers.filter((c) => !c.self && c.member);
  const key = S.role + cs.map((c) => c.id + nameOf(c) + c.online).join();
  if (key !== compKey) {
    compKey = key;
    const sel = $("computer"), cur = sel.value;
    // 选中的电脑掉线了也保留在列表里（标"不在线"），不会悄悄换成"自动"
    put(sel, html`<option value="auto">自动挑最闲的帮手</option>${cs.map((c) => html`<option value="${c.id}">${nameOf(c)}${c.online ? "" : "（不在线）"}</option>`)}${S.role === "helper" ? html`<option value="local">这台电脑</option>` : ""}`);
    if (cur && cur !== "auto" && ![...sel.options].some((o) => o.value === cur)) {
      put(sel, html`${raw(sel.innerHTML)}<option value="${cur}">${nameById(cur, cur)}（已不在名单里）</option>`); // 不悄悄换成"自动"
    }
    if (cur) sel.value = cur;
  }
  $("pauseBtn").textContent = S.paused ? "恢复接活" : "暂停";
  $("pauseBtn").dataset.paused = S.paused ? "1" : "";
  if (S.role === "helper") {
    $("groupTitle").textContent = "配对";
    put($("groupList"), S.main_id ? html`<div class="row"><span>指挥电脑：${nameById(S.main_id, "指挥电脑")}</span><button class="btn ghost sm" data-act="unpair">解除配对</button></div>` : html`还没配对。`);
  } else {
    $("groupTitle").textContent = "我的帮手电脑";
    put($("groupList"), (S.helpers || []).length ? html`${S.helpers.map((h) => html`<div class="row"><span>${nameById(h.id, h.name)}</span><button class="btn ghost sm" data-act="removeHelper" data-id="${h.id}" data-sid="${h.sid || ""}" data-name="${nameById(h.id, h.name)}">移除</button></div>`)}` : html`还没有。`);
  }
  $("adv").hidden = S.role !== "main";
  $("acceptSettings").hidden = S.role === "main"; // 指挥电脑不接活：不显示接活的设置
  if (advOpen) renderAdv();
  const ps = Object.entries(S.projects || {});
  put($("projectList"), ps.length ? html`${ps.map(([k, v]) => html`<div class="row"><span><b>${k}</b> · ${v}</span><button class="btn ghost sm" data-act="unproject" data-name="${k}">移除</button></div>`)}` : html`还没有。`);
  $("ver").textContent = S.version + (S.build ? "（" + String(S.build).slice(0, 12) + "）" : ""); // 内测时一眼看出是不是同一个版本
}
// 正在派、还没确认的手动派活：本标签页只记编号和内容的摘要（不存任务原文和地址），刷新后再派同样的内容仍用同一个编号（不会派两遍）
// 待确认的手动派活：后台记着网页派过、还没确认的编号（S.unconfirmed：多开网页、关掉再开都一样）；
// 浏览器只多记"刚要发、后台可能还没收到"的编号，按编号分开存，每个网页只删自己确认过的那个
const PK = "hivelan_pending2";
function pendAll() { try { const m = JSON.parse(localStorage.getItem(PK) || "{}"); return m && typeof m === "object" && !Array.isArray(m) ? m : {}; } catch { return {}; } }
function pendPut(id, v) { const m = pendAll(); if (v) m[id] = v; else delete m[id]; try { localStorage.setItem(PK, JSON.stringify(m)); return true; } catch { return false; } }
try { // 上一版的记录接过来，一律先确认
  for (const st of [localStorage, sessionStorage]) { const o = JSON.parse(st.getItem("hivelan_pending") || "null"); if (o && o.id && o.h) pendPut(o.id, { h: o.h }); st.removeItem("hivelan_pending"); }
} catch {}
let fBusy = false, pendNote = "";
const pendIds = () => [...new Set([...Object.keys(pendAll()), ...((S && S.unconfirmed) || [])])];
function showPend() {
  const ids = pendIds();
  $("pend").hidden = !ids.length && !pendNote;
  $("fsubmit").hidden = !!ids.length; // 有没确认的：只有一个主按钮「帮我确认」
  $("pendCheck").hidden = $("fdiscard").hidden = !ids.length;
  $("pendMsg").textContent = pendNote || (ids.length > 1 ? `有 ${ids.length} 个活还没确认派出去没有，可能已经在那台电脑上运行。` : "上一个活还没确认，可能已经在那台电脑上运行。");
  for (const id of ["fsubmit", "fdiscard", "pendCheck"]) $(id).disabled = fBusy;
}
window.addEventListener("storage", showPend); // 别的网页改了：马上跟着变
async function digest(s) {
  const b = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
}
const credRe = /^(https?|ssh):\/\/[^\/@\s]*:[^\/@\s]*@|^https?:\/\/[^\/@\s]+@/i;
const formNow = () => ({ computer: $("computer").value, agent: $("agent").value, prompt: $("prompt").value,
  mode: $("review").checked ? "review" : "task", repo: $("repo").value.trim(), commit: $("commit").value.trim(), project: $("project").value.trim() });
function clearForm() { for (const id of ["prompt", "repo", "commit", "project"]) $(id).value = ""; $("review").checked = false; }
$("f").addEventListener("submit", async (e) => {
  e.preventDefault();
  if (fBusy) return;
  if (pendIds().length) { $("pendCheck").click(); return; } // 上一个还没确认：先确认，不派新的
  fBusy = true; pendNote = ""; showPend(); // 第一个 await 之前就锁住
  try { await submitForm(); } finally { fBusy = false; showPend(); }
});
async function submitForm() {
  $("ferr").textContent = "";
  const body = formNow();
  if (credRe.test(body.repo)) { $("ferr").textContent = "仓库地址里带了账号或口令：去掉它们，用 https://github.com/… 这样的地址"; return; }
  const sig = JSON.stringify(body), h = await digest(sig);
  const id = "web-" + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  if (!pendPut(id, { h })) { $("ferr").textContent = "浏览器存不下待确认记录（存储满了或被关掉了）：先让你的 AI 派活，网页手动派活暂时不能用"; return; }
  try {
    const r = await post("/api/dispatch", { ...body, request_id: id });
    if (!r || !r.id) { const e = new Error("没收到完整的回执：这个活可能已经派出去了。点「帮我确认」"); e.uncertain = true; throw e; }
    pendPut(id, null);
    if (JSON.stringify(formNow()) === sig) clearForm(); // 用户在等回执时又改了表单：不清掉新写的
    toast("派出去了"); refreshJobs();
  } catch (err) {
    $("ferr").textContent = err.message;
    if (!err.uncertain && err.status && err.status < 500) pendPut(id, null); // 明确拒绝：没派出去
  }
}
$("fdiscard").addEventListener("click", async () => {
  const id = pendIds()[0];
  if (fBusy || !id || !confirm("不等这个活的确认了？如果它其实已经派出去了，那边会照样做完；之后派的会是新活。")) return;
  fBusy = true; showPend();
  try { await post("/api/requests/" + encodeURIComponent(id) + "/abandon"); pendPut(id, null); pendNote = ""; }
  catch (err) { pendNote = "没放弃成功：" + err.message; }
  finally { fBusy = false; await refresh(); showPend(); }
});
// 「帮我确认」：只凭编号问一下上一个活派出去没有，不用重新输入内容
$("pendCheck").addEventListener("click", async () => {
  const id = pendIds()[0];
  if (fBusy || !id) return;
  const mine = pendAll()[id];
  fBusy = true; pendNote = "正在确认…"; showPend();
  try {
    const r = await post("/api/requests/" + encodeURIComponent(id) + "/confirm");
    if (r.state === "sent") {
      pendPut(id, null); pendNote = ""; toast("确认了：这个活已经派出去了，在下面「最近的活」里"); refreshJobs();
      if (mine && mine.h) { const snap = JSON.stringify(formNow()); if ((await digest(snap)) === mine.h && JSON.stringify(formNow()) === snap) clearForm(); }
    } else if (r.state === "not_sent") { pendPut(id, null); pendNote = ""; toast("确认了：这个活没有派出去"); $("ferr").textContent = "确认了：上一个活没有派出去。需要的话再派一次。"; }
    else if (r.state === "conflict") pendNote = r.error + "（点「不等了」继续）";
    else pendNote = "还确认不了：" + (r.error || "过一会儿再点「帮我确认」");
  } catch (err) { pendNote = "还确认不了：" + err.message; }
  finally { fBusy = false; await refresh(); showPend(); }
});
showPend();
$("pauseBtn").addEventListener("click", () => post("/api/pause", { paused: !$("pauseBtn").dataset.paused }).then(refresh, (e) => toast(e.message)));
const skillSay = () => `帮我修好 HiveLAN 的说明书：从 ${(O && O.repo) || "HiveLAN 的仓库"} 取 SKILL.md，放到 ~/.claude/skills/hivelan/ 和 ~/.agents/skills/hivelan/ 里（只放说明书，不要重装 HiveLAN）`;
// ---------- 高级设置：每一项"一句话说明 + 一个开关/按钮"，打开后是"跟着做"清单，做完的自动打勾 ----------
let advOpen = false, advCard = "", O = null, orcaMsg = "", meshErr = "", orcaBusy = false, orcaLoading = false;
$("advBtn").addEventListener("click", () => { advOpen = true; $("advModal").hidden = false; renderAdv(); });
$("advModal").addEventListener("click", (e) => { if (e.target === $("advModal")) closeAdv(); });
function closeAdv() { advOpen = false; $("advModal").hidden = true; }
async function loadOrca() {
  if (orcaLoading) return; // 同一时间只查一次
  orcaLoading = true;
  try { O = await api("/api/orca"); } catch (e) { O = { error: e.message }; } finally { orcaLoading = false; }
  if (advOpen) renderAdv();
}
setInterval(() => { if (advOpen && advCard === "orca" && !orcaBusy && !dead) loadOrca(); }, 5000);
const mark = (ok, now) => html`<span class="m">${ok ? "✓" : now ? "→" : "○"}</span>`;
// 用 Orca 当操作台：只在这台（指挥电脑）上用 Orca。帮手不用装、不用连。
function orcaSteps() {
  if (!O) return html`<div class="wait" style="margin-left:36px"><div class="spin"></div><span>正在检查 Orca…</span></div>`;
  if (O.error) return html`<div class="err" style="margin-left:36px">查不出来：${O.error}</div>`;
  const sk = O.skills || {}, s1 = !!O.running, s2 = s1 && !O.projects_err && O.projects > 0, s3 = !!(sk.claude || sk.codex);
  const step1 = html`<div class="ast ${s1 ? "ok" : "now"}">${mark(s1, true)}<div>这台电脑装好并打开 Orca
    ${s1 ? html`<span class="sub2">（自动检测到）</span>`
      : !O.cli && !O.app ? html`<div class="sub2">还没装：<a href="https://orca.dev/download" target="_blank" rel="noopener noreferrer">去 Orca 官网下载</a>，拖进「应用程序」，打开它。装好后这里自动打勾。</div>`
      : !O.cli ? html`<div class="sub2">Orca 装了，但这里找不到它的命令行：打开 Orca，在它的设置里装上命令行工具（orca 命令），这里会自动打勾。</div>`
      : O.status_err ? html`<div class="sub2">${O.status_err}</div>`
      : html`<div class="sub2">装了但没打开：打开 Orca，这里会自动打勾。</div>`}</div></div>`;
  const step2 = html`<div class="ast ${s2 ? "ok" : s1 ? "now" : ""}">${mark(s2, s1)}<div>在 Orca 里有一个这台电脑上的项目
    ${s2 ? html`<span class="sub2">（已经有 ${O.projects} 个，用哪个都行）</span>`
      : O.projects_err ? html`<div class="sub2">查不出 Orca 里的项目：${O.projects_err}</div>`
      : s1 ? html`<div class="sub2">在 Orca 左边点「添加项目」选一个你平时的文件夹；或者让 HiveLAN 建一个空的：</div>
        <button class="btn sm" data-act="orcaProject" ${orcaBusy ? "disabled" : ""}>${orcaBusy ? "正在建…" : "建一个 HiveLAN-指挥 项目"}</button>` : ""}</div></div>`;
  const step3 = html`<div class="ast ${s3 ? "ok" : "now"}">${mark(s3, true)}<div>Orca 里的 AI 认识 HiveLAN
    ${s3 ? html`<span class="sub2">（已装好：${[sk.claude ? "Claude Code" : "", sk.codex ? "Codex / Antigravity" : ""].filter(Boolean).join("、")}。只用别的 AI 的话，对它说一下"读 HiveLAN 仓库里的 SKILL.md"）</span>`
      : html`<div class="sub2">说明书没装上。对这台的 AI 说：<div class="copy" style="margin-top:6px"><code>${skillSay()}</code><button class="btn sm ghost" data-copy="${skillSay()}">复制</button></div>装好后这里自动打勾。</div>`}</div></div>`;
  const n = [s1, s2, s3].filter(Boolean).length;
  return html`<div class="sub2" style="margin:10px 0 0 36px">已完成 ${n} / 3</div><div class="asteps">${step1}${step2}${step3}</div>
    ${orcaMsg ? html`<div class="err" style="margin-left:36px">${orcaMsg}</div>` : ""}
    <div class="atip">👉 配好以后：在 Orca 里打开这台的项目，对 AI 说「把这个活放到帮手电脑上做」。活由 HiveLAN 派出去，<b>进度在这个网页的「最近的活」里看</b>。
      帮手电脑不用装 Orca。</div>`;
}
function phoneSteps() {
  return html`<div class="asteps">
    <div class="ast">${mark(false)}<div>先做好上面的「用 Orca 当操作台」<div class="sub2">手机连的就是这台电脑的 Orca。帮手电脑不用管。</div></div></div>
    <div class="ast">${mark(false)}<div>让这台电脑一直开着、不睡眠<div class="sub2">系统设置 → 电池（或节能）→ 打开「防止自动进入睡眠」。合盖的笔记本不适合当这台。</div></div></div>
    <div class="ast">${mark(false)}<div>手机装 Orca，和这台配对<div class="sub2">在<b>这台</b>的 Orca 设置里找到「手机（Mobile）」，打开配对，用<b>你自己的手机</b>扫出现的二维码。
      手机不在家里的 Wi-Fi 时要用 Orca 的中转（Relay）：这台的 Orca 需要登录；在同一个 Wi-Fi 里可以直接连。</div></div></div>
    <div class="ast">${mark(false)}<div>在手机上打开这台的项目，对 AI 说话<div class="sub2">比如「把这个放到帮手电脑上做」。手机关了、断网了都不影响，活照样在帮手上跑完。</div></div></div></div>
    <div class="atip">⚠️ 配对后，手机能操作这台电脑上的终端、文件和 AI，只配你自己的手机。手机丢了：在这台 Orca 的「手机（Mobile）」设置里，从已配对设备里把它移除，并确认列表里已经没有它。这是 Orca 自己的授权，HiveLAN 管不到。</div>`;
}
function renderAdv() {
  if (!S) return;
  const card = (key, ic, t, dsc, right, body) => html`<div class="acard ${advCard === key ? "open" : ""}"><div class="top2"><span class="ic">${ic}</span><div><div class="tt">${t}</div><div class="dd">${dsc}</div></div>${right}</div>${advCard === key ? body : ""}</div>`;
  const fold = (key) => html`<button class="btn sm ${advCard === key ? "ghost" : ""}" data-act="advCard" data-card="${key}">${advCard === key ? "收起" : "跟着做"}</button>`;
  put($("advSheet"), html`<div class="head"><h2>⚙️ 高级设置</h2><button class="btn sm ghost" data-act="advClose">关闭</button></div>
    <div class="sub2">不懂可以不开，全部关着也能正常用。每一项都有「跟着做」。</div>
    ${card("orca", "🖥️", "用 Orca 当操作台", "适合已经在用 Orca 的人：在这台电脑的 Orca 里说话派活。做完的步骤自动打勾。", fold("orca"), orcaSteps())}
    ${card("phone", "📱", "用手机当遥控器", "在手机上对这台电脑的 AI 说话；活照样派给帮手。", fold("phone"), phoneSteps())}
    ${card("mesh", "🔁", "帮手之间互相派活", "默认关：只有这台能派活。只在「指挥用的 AI」放在某台帮手上时才需要。",
      html`<button class="sw ${S.mesh ? "on" : ""}" data-act="mesh" title="${S.mesh ? "关掉" : "打开"}"></button>`,
      html``)}
    ${meshErr ? html`<div class="err" style="margin:6px 0 0 4px">${meshErr}</div>` : ""}
    ${S.mesh || S.group_pending ? html`<div class="sub2" style="margin:6px 0 0 4px">${S.group_pending ? (S.mesh ? `还有 ${S.group_pending} 台帮手没同步这个设置（不在线的上线后自动同步）。` : `还有 ${S.group_pending} 台帮手还没收到"关掉"（它们之间可能仍能互派，最多 24 小时）；上线后自动补发。`) : "已同步到所有帮手。"}${S.mesh ? " 开着时，每台帮手每天要能联系上这台一次，否则它们之间自动停止互派。" : ""}</div>` : ""}`);
}
$("paddBtn").addEventListener("click", async () => {
  $("perr").textContent = "";
  try { await post("/api/projects", { name: $("pname").value.trim(), dir: $("pdir").value.trim() }); $("pname").value = $("pdir").value = ""; refresh(); }
  catch (e) { $("perr").textContent = e.message; }
});

// ---------- 点击 ----------
document.addEventListener("click", async (e) => {
  const t = e.target.closest("button"); if (!t) return;
  const d = t.dataset;
  if (d.copy) return copy(d.copy);
  try {
    if (d.act === "start") { startErr = ""; P = await post("/api/pair/new", { sid: P.active ? P.sid : "" }); loginErr = null; renderAll(); }
    if (d.act === "cancel") { await post("/api/pair/cancel", { sid: P.active ? P.sid : "" }); await fetchP(); rightKey = ""; renderAll(); }
    if (d.act === "resume") { P = await post("/api/pair/resume", { sid: P.sid }); backToLogin = ""; rightKey = ""; renderAll(); }
    if (d.act === "backlogin") { backToLogin = P.sid + "/" + P.attempt; rightKey = ""; renderAll(); }
    if (d.act === "retest" || d.act === "trytest" || d.act === "resumeTest") {
      const c = pairedComputer(), ok = c && c.info ? (c.info.agents || []).filter(ready) : [];
      const agent = d.agent || (ok[0] && ok[0].name) || "codex";
      t.disabled = true; backToLogin = ""; P = await post("/api/pair/test", { after: P.attempt || 0, agent, sid: P.sid }); renderAll();
    }
    if (d.act === "login") {
      t.disabled = true; t.textContent = "正在请那台电脑准备…"; loginErr = null;
      try { await post("/api/pair/agent-login", { agent: d.agent, sid: P.sid }); await fetchP(); }
      catch (err) { loginErr = { agent: d.agent, err: err.message }; }
      finally { rightKey = ""; renderAll(); }
    }
    if (d.act === "advClose") closeAdv();
    if (d.act === "advCard") { advCard = advCard === d.card ? "" : d.card; orcaMsg = ""; renderAdv(); if (advCard === "orca") loadOrca(); }
    if (d.act === "mesh") {
      const on = !S.mesh; meshErr = "";
      if (on && !confirm("打开后，帮手电脑上的 AI 也能把活派给别的帮手。只在你把指挥用的 AI 放在帮手电脑上时才需要。确定打开？")) return;
      try { await post("/api/mesh", { on }); } catch (err) { meshErr = on ? "没打开：" + err.message : err.message; } // 关的时候后台会说清楚哪一步没完成
      await refresh(); renderAdv();
    }
    if (d.act === "orcaProject") {
      orcaBusy = true; orcaMsg = ""; renderAdv();
      try { await post("/api/orca/project"); toast("建好了：在 Orca 左边能看到 HiveLAN-指挥"); }
      catch (err) { orcaMsg = err.message; }
      finally { orcaBusy = false; await loadOrca(); }
    }
    if (d.act === "cancelJob") { const r = await post(d.path + "/cancel"); if (!r.ok) toast(r.message || "没能取消"); refreshJobs(); }
    if (d.act === "removeHelper" && confirm(`把「${d.name}」移出帮手？以后不再往它派新的活。\n\n注意：它上面正在跑的活不会自动停，移除后这里也看不到了。要停的话，先在「最近的活」里点取消，再移除。`)) { await post("/api/helpers/remove", { id: d.id, sid: d.sid || "" }); refresh(); }
    if (d.act === "unpair" && confirm("解除配对？这台会马上停止接指挥电脑的活。")) { await post("/api/unpair", { main_id: S.main_id || "", sid: S.bound_sid || "" }); refresh(); }
    if (d.act === "recheck") {
      t.disabled = true;
      try { await post("/api/recheck", { id: d.id || "" }); recheckAt = new Date().toLocaleTimeString(); toast("已请它重新检测，几秒后更新"); }
      finally { t.disabled = false; rightKey = ""; renderAll(); }
    }
    if (d.act === "unproject") { await post("/api/projects", { name: d.name, remove: true }); refresh(); }
  } catch (err) {
    if (dead) return; // 页面已经过期清空了
    if (d.act === "start") startErr = err.message; else if (advOpen) { orcaMsg = err.message; renderAdv(); } else toast(err.message);
    rightKey = ""; renderAll(); // 出错后重画，按钮不会一直卡在"处理中"
  }
});

// ---------- 刷新 ----------
function renderWho() {
  const n = S.net;
  $("whoDot").classList.toggle("on", n.state === "running");
  const role = { main: "指挥电脑", helper: "帮手电脑" }[S.role] || "这台电脑";
  const me = S.computers.find((c) => c.self);
  $("who").textContent = n.state === "running" ? `${role}：${me ? nameOf(me) : short(S.name)}（这台） · ${n.account}` : n.state === "needs_login" ? "还没登录" : n.state === "error" ? "网络出了问题" : "正在连接…";
}
function renderAll() {
  if (!S) return renderRight();
  renderWho(); renderFleet(); renderTopo(); renderRight(); renderForm();
  S._ready = true;
}
let refreshing = false;
async function refresh() {
  if (dead || refreshing) return; // 上一次还没回来就不再发：两个回答倒序回来会让旧邀请盖住新的
  refreshing = true;
  try { await refresh1(); } finally { refreshing = false; }
}
async function refresh1() {
  const seq = writeSeq;
  let s2, p2;
  try { s2 = await api("/api/status"); } catch (e) { $("who").textContent = "连不上 HiveLAN 后台：" + e.message; return; }
  try { p2 = await api("/api/pair"); } catch {}
  if (seq !== writeSeq) return; // 查询期间改过东西：这次的结果可能是旧的，等下一轮
  S = s2; if (p2) P = p2;
  await autoActions();
  renderAll(); showPend();
}
new ResizeObserver(() => S && renderTopo()).observe($("topo"));
refresh(); refreshJobs();
setInterval(refresh, 2500);
setInterval(refreshJobs, 5000);
