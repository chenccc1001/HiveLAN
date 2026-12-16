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
    if (!r.ok) {
      const e = new Error(j.error || r.statusText);
      e.status = r.status;
      e.pendingId = j.pending_request_id;
      if (j.state === "not_sent" && !j.uncertain) e.refusedId = j.request_id || "";
      throw e;
    }
    return j;
  });
let writeSeq = 0; // 每次改东西 +1：改之前发出的查询，回来时作废（旧状态不能盖住刚改的）
const post = (p, body) => { writeSeq++; return api(p, { method: "POST", body: JSON.stringify(body || {}) }).finally(() => writeSeq++); };
// 页面过期：马上清掉屏幕上的邀请、验证码等，停止刷新
let dead = false;
function expired() {
  if (dead) return;
  dead = true;
  document.body.innerHTML = '<div class="expired"><h2>页面过期了</h2><p>为了安全，这个页面已经清空。在终端运行 <code>~/.local/bin/hivelan open</code> 重新打开（或对你的 AI 说"打开 HiveLAN 网页"）。</p></div>';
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
const fullName = c => c?.info?.display || short(c?.name);
const nameOf = c => c?.label || compactName(fullName(c));
// 同名按稳定编号排序，网络返回顺序变化不会对调。
function labelComputers(cs) {
  const groups = new Map();
  for (const c of cs) {
    const key = compactName(fullName(c));
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(c);
  }
  for (const [name, group] of groups) if (group.length > 1)
    group.sort((a, b) => a.id.localeCompare(b.id)).forEach((c, i) => c.label = name + " " + (i + 1));
}
const nameById = (id, fallback) => { const c = S && S.computers.find((x) => x.id === id); return c ? nameOf(c) : short(fallback); };
const ST = { queued: "排队中", running: "进行中", canceling: "正在停止", saving: "正在保存结果", done: "完成", failed: "失败", canceled: "已取消" };
const AGN = { codex: "Codex", claude: "Claude", antigravity: "Antigravity" };
const LOGIN_CMD = { claude: "claude", antigravity: "agy" }; // 只能在那台电脑上登录的 AI：在终端运行什么
const ready = (a) => a.installed && a.allowed && a.logged_in === "yes";
const autoOK = (a) => ready(a) && a.name !== "antigravity"; // 自动挑选只用这些（和后台同一套规则）；Antigravity 是实验支持，要明确指定
const unsure = (a) => a.installed && a.allowed && a.logged_in === "unknown"; // 登录状态查不出来

// 警告：结果还在保存（不要重派）和 AI 执行时有的操作没做，是两回事
function jobWarnings(j) {
  const save = j.save_warning || (j.status === "saving" ? "结果正在保存，请勿重派。" : "");
  return html`${j.warning ? html`<div class="err">⚠️ 部分操作没有执行：${j.warning}</div>` : ""}
    ${save ? html`<div class="hint">💾 ${save}</div>` : ""}`;
}
function toast(s) { const t = $("toast"); t.textContent = s; t.classList.add("show"); clearTimeout(t._h); t._h = setTimeout(() => t.classList.remove("show"), 1800); }
async function copy(s) { try { await navigator.clipboard.writeText(s); toast("已复制"); } catch { toast("复制不了，请手动选中复制"); } }
// ---------- 状态 ----------
let S = null;          // /api/status
let P = { active: false }; // /api/pair
let startErr = "";      // 新建邀请失败的原因（重画后也还在）
let loginErr = null;   // 第 3 步：替那台登录 Codex 出错时 {agent, err}（成功的网址和验证码由后台保存在 P.login）
let recheckAt = "";     // 上次点"重新检测"的时间（显示给用户看，知道点过了）
let celebrated = "";   // 已经为哪次加电脑刷新过任务
// ---------- 角色和电脑分组 ----------
const leaving = () => S.role === "helper" && (S.unpairing || S.bind === "unpairing");
const listed = (id) => (S.helpers || []).some((h) => h.id === id); // 名单里有、但暂时核对不了权限的，也还是帮手（不用重装）
function groups() {
  // 解除期间，上一轮负载不能让本机仍显示为正在接活。
  const cs = leaving() ? S.computers.map(c => c.self
    ? { ...c, info: { ...c.info, running: 0, paused: true } } : c) : S.computers;
  const self = cs.find((c) => c.self);
  const role = S ? S.role || "" : "";
  let main, helpers;
  if (role === "helper") {
    main = S.main_id ? cs.find((c) => c.id === S.main_id) || { id: S.main_id, name: "指挥电脑", online: false } : null;
    helpers = cs.filter((c) => c.self || c.member);
  } else {
    main = self;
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
// 配对和试跑共用一个巢格。收起引导不会把尚未试跑成功的电脑算作帮手。
function dispatchRefused(c) {
  return S.role === "main" && c?.online && !c.self && c.info && !c.info.paused &&
      (c.member || listed(c.id)) && (!c.member || c.info.trusts_you === false) &&
      !(P.active && P.paired?.id === c.id && P.test?.status !== "ok");
}
function connectionIssue(c) {
  const sources = [c];
  if (c?.self && S.role === "helper") sources.push(S);
  if (c?.id && c.id === P.paired?.id && P.active) sources.push(P, P.paired, P.computer);
  if (c?.id) sources.push(S.helpers?.find(h => h.id === c.id));
  if (sources.some(x => ["verify", "revoked"].includes(x?.bind))) return "需要重新连接";
  if (sources.some(x => x?.bind === "unknown")) return "请检查权限";
  if (dispatchRefused(c)) return "已暂停派活";
  if (sources.some(x => x?.needs_upgrade)) return "需要升级";
  return "";
}
function joining(c) {
  if (connectionIssue(c)) return false;
  if (S.role === "helper") return c.self && !leaving() && (S.pair_pending || !S.main_id);
  return P.active && P.paired && P.paired.id === c.id && P.test?.status !== "ok";
}
function joiningStatus() {
  const t = P.test;
  if (t?.unsure || t?.status === "unknown") return "试跑待确认";
  if (["wrong", "failed"].includes(t?.status)) return "试跑失败";
  return ["queued", "running", "saving", "canceling"].includes(t?.status) ? "正在试跑" : "正在加入…";
}

// 四个固定水位。低档在字行下方，高档在字行上方，切档时液面也不会划过文字。
function workload(info) {
  if (!info?.running) return { status: info?.paused ? "暂停接活" : "闲着", level: 0 };
  const cpu = (info.load1 || 0) / Math.max(1, info.cpus || 1);
  const load = Math.max(cpu, info.max_jobs > 0 ? info.running / info.max_jobs : 0);
  if (load >= .95) return { status: "满负荷", level: 100 };
  if (load >= .5) return { status: "很忙", level: 60 };
  return { status: "有点忙", level: 16 };
}

// 按字宽预算保留首尾，避免不同电脑只差最后一个字母时无法区分。
function compactName(name, budget = 10) {
  const chars = Array.from(name);
  const units = ch => /[ -~]/.test(ch) && !/[WM@]/.test(ch) ? .65 : 1;
  if (chars.reduce((sum, ch) => sum + units(ch), 0) <= budget) return name;
  let end = chars.pop(), start = chars.shift();
  let left = budget - 1 - units(start) - units(end);
  while (chars.length) {
    const head = start.length <= end.length;
    const next = head ? chars.shift() : chars.pop();
    if ((left -= units(next)) < 0) break;
    if (head) start += next;
    else end = next + end;
  }
  return start + "…" + end;
}

function pcCard(c, roleName) {
  const name = nameOf(c);
  const issue = connectionIssue(c);
  const status = issue || (roleName === "帮手" && c.capability?.reason) || (joining(c) ? joiningStatus() :
    roleName === "帮手" && !c.self && c.online && !c.member ? "请检查目录权限" : "");
  const agents = agentStates(c);
  const state = status || (!c.online ? "未联网或关机" : !c.info ? c.error || "等待回应" :
    !c.info.running && !c.info.paused && !agents.some(a => !a.sleep) ? "暂无可用的 AI" : workload(c.info).status);
  const details = html`<details data-pc="${c.id}"><summary>详细</summary><div class="sub">${fullName(c)} · ${state}</div>
    ${agents.map(a => html`<div class="sub">${a.label}</div>`)}`;
  const i = c.info;
  const cls = roleName === "指挥" ? "main" : roleName === "帮手" ? "help" : "none";
  const sub = !c.online ? "不在线" : i ? `${i.os || ""}${c.self ? " · 这台" : c.latency_ms ? ` · ${c.latency_ms} 毫秒` : ""}` : c.error || "";
  let body = html`<div class="sub">${status || sub}</div>${details}</details>`;
  if (c.online && i && (c.self || (c.member && i.trusts_you))) {
    const load = (i.load1 / Math.max(1, i.cpus)) * 100; // 系统负载（不能和进程 CPU 相减，分开显示）
    const hiveCPU = i.hive_cpu || 0;
    const hiveMem = i.mem_total_gb ? ((i.hive_mem_gb || 0) / i.mem_total_gb) * 100 : 0;
    const usable = agents.filter(a => !a.sleep);
    body = html`<div class="sub">${state}</div>
      ${cls === "main" ? "" : html`<div class="chips">${usable.map((a) => html`<span class="chip ok">${AGN[a.name] || a.name}</span>`)}</div>`}
      ${details}
      <div class="sub">${sub} · ${i.running || 0} 个活</div>
      ${agents.length ? "" : html`<div class="sub">没安装 AI</div>`}
      <div class="legend"><span class="l1">派的活</span><span class="l2">电脑自己的</span></div>
      ${meter("CPU 负载", 0, load, `${i.cpus} 核${hiveCPU >= 1 ? ` · 派活约 ${Math.round(hiveCPU)}%` : ""}`)}
      ${meter("内存（含显存，估算）", hiveMem, i.mem_used_pct - hiveMem, `${i.mem_total_gb} GB`)}
      </details>`;
  } else if (c.online && i) {
    body = html`<div class="hint">${status || (i.role === "main" ? "指挥电脑：只派活，不接活" : i.awaiting_pair ? "装好了，正在配对" : c.member ? "正在同步…" : "不在你的组里")}</div>${details}<div class="sub">${sub}</div></details>`;
  }
  const repair = S.role === "main" && roleName === "帮手" && S.next_action?.kind === "dispatch"
    ? ["verify", "revoked"].includes(c.bind) ? html`<button class="btn ghost sm" data-act="reconnect" data-id="${c.id}">重新连接${name}</button>`
    : P.hidden && c.id === P.paired?.id && P.test?.status !== "ok" ? html`<button class="btn ghost sm" data-act="resume">继续设置</button>` : "" : "";
  return html`<div class="pc ${c.online ? "" : "off"}">
    <h4>${name}<span class="role ${cls}">${roleName}</span></h4>${body}${repair}${issue && c.error ? html`<div class="err">${c.error}</div>` : ""}</div>`;
}
function renderFleet() {
  const { main, helpers, others, role } = groups();
  const list = [];
  if (main && main.name) list.push(pcCard(main, role === "" ? "这台" : "指挥"));
  helpers.forEach((c) => list.push(pcCard(c, "帮手")));
  others.forEach((c) => list.push(pcCard(c, "其他")));
  const fleet = $("fleet"), view = html`${list}`;
  if (fleet._view === view.s) return;
  const open = new Set([...fleet.querySelectorAll("details[open]")].map((d) => d.dataset.pc));
  const focused = fleet.contains(document.activeElement) && document.activeElement.closest("details")?.dataset.pc;
  put(fleet, view);
  fleet._view = view.s;
  for (const d of fleet.querySelectorAll("details")) {
    d.open = open.has(d.dataset.pc);
    if (focused === d.dataset.pc) d.querySelector("summary").focus({ preventScroll: true });
  }
}

// ---------- 蜂巢 ----------
// 官方图形只定义一次，所有气泡共用，避免重复 SVG 蒙版和滤镜 ID。
const USE_OFFICIAL_MARKS = true;
const AGENT_MARKS = {
  codex: { letters: "Cx", svg: `<symbol id="mark-codex" viewBox="29 29 122 122"><path fill="#000" d="M75.91 73.628V62.232c0-.96.36-1.68 1.199-2.16l22.912-13.194c3.119-1.8 6.838-2.639 10.676-2.639 14.394 0 23.511 11.157 23.511 23.032 0 .839 0 1.799-.12 2.758l-23.752-13.914c-1.439-.84-2.879-.84-4.318 0L75.91 73.627Zm53.499 44.383v-27.23c0-1.68-.72-2.88-2.159-3.719L97.142 69.55l9.836-5.638c.839-.48 1.559-.48 2.399 0l22.912 13.195c6.598 3.839 11.035 11.995 11.035 19.912 0 9.116-5.397 17.513-13.915 20.992v.001Zm-60.577-23.99-9.836-5.758c-.84-.48-1.2-1.2-1.2-2.16v-26.39c0-12.834 9.837-22.55 23.152-22.55 5.039 0 9.716 1.679 13.676 4.678L70.993 55.516c-1.44.84-2.16 2.039-2.16 3.719v34.787-.002Zm21.173 12.234L75.91 98.339V81.546l14.095-7.917 14.094 7.917v16.793l-14.094 7.916Zm9.056 36.467c-5.038 0-9.716-1.68-13.675-4.678l23.631-13.676c1.439-.839 2.159-2.038 2.159-3.718V85.863l9.956 5.757c.84.48 1.2 1.2 1.2 2.16v26.389c0 12.835-9.957 22.552-23.27 22.552v.001Zm-28.43-26.75L47.72 102.778c-6.599-3.84-11.036-11.996-11.036-19.913 0-9.236 5.518-17.513 14.034-20.992v27.35c0 1.68.72 2.879 2.16 3.718l29.989 17.393-9.837 5.638c-.84.48-1.56.48-2.399 0Zm-1.318 19.673c-13.555 0-23.512-10.196-23.512-22.792 0-.959.12-1.919.24-2.879l23.63 13.675c1.44.84 2.88.84 4.32 0l30.108-17.392v11.395c0 .96-.361 1.68-1.2 2.16l-22.912 13.194c-3.119 1.8-6.837 2.639-10.675 2.639Zm29.748 14.274c14.515 0 26.63-10.316 29.39-23.991 13.434-3.479 22.071-16.074 22.071-28.91 0-8.396-3.598-16.553-10.076-22.43.6-2.52.96-5.039.96-7.557 0-17.153-13.915-29.99-29.989-29.99-3.239 0-6.358.48-9.477 1.56-5.398-5.278-12.835-8.637-20.992-8.637-14.515 0-26.63 10.316-29.39 23.991-13.434 3.48-22.07 16.074-22.07 28.91 0 8.396 3.598 16.553 10.075 22.431-.6 2.519-.96 5.038-.96 7.556 0 17.154 13.915 29.989 29.99 29.989 3.238 0 6.357-.479 9.476-1.559 5.397 5.278 12.835 8.637 20.992 8.637Z"/></symbol>` },
  claude: { letters: "Cl", svg: `<symbol id="mark-claude" viewBox="0 0 248 248"><path d="M52.4285 162.873L98.7844 136.879L99.5485 134.602L98.7844 133.334H96.4921L88.7237 132.862L62.2346 132.153L39.3113 131.207L17.0249 130.026L11.4214 128.844L6.2 121.873L6.7094 118.447L11.4214 115.257L18.171 115.847L33.0711 116.911L55.485 118.447L71.6586 119.392L95.728 121.873H99.5485L100.058 120.337L98.7844 119.392L97.7656 118.447L74.5877 102.732L49.4995 86.1905L36.3823 76.62L29.3779 71.7757L25.8121 67.2858L24.2839 57.3608L30.6515 50.2716L39.3113 50.8623L41.4763 51.4531L50.2636 58.1879L68.9842 72.7209L93.4357 90.6804L97.0015 93.6343L98.4374 92.6652L98.6571 91.9801L97.0015 89.2625L83.757 65.2772L69.621 40.8192L63.2534 30.6579L61.5978 24.632C60.9565 22.1032 60.579 20.0111 60.579 17.4246L67.8381 7.49965L71.9133 6.19995L81.7193 7.49965L85.7946 11.0443L91.9074 24.9865L101.714 46.8451L116.996 76.62L121.453 85.4816L123.873 93.6343L124.764 96.1155H126.292V94.6976L127.566 77.9197L129.858 57.3608L132.15 30.8942L132.915 23.4505L136.608 14.4708L143.994 9.62643L149.725 12.344L154.437 19.0788L153.8 23.4505L150.998 41.6463L145.522 70.1215L141.957 89.2625H143.994L146.414 86.7813L156.093 74.0206L172.266 53.698L179.398 45.6635L187.803 36.802L193.152 32.5484H203.34L210.726 43.6549L207.415 55.1159L196.972 68.3492L188.312 79.5739L175.896 96.2095L168.191 109.585L168.882 110.689L170.738 110.53L198.755 104.504L213.91 101.787L231.994 98.7149L240.144 102.496L241.036 106.395L237.852 114.311L218.495 119.037L195.826 123.645L162.07 131.592L161.696 131.893L162.137 132.547L177.36 133.925L183.855 134.279H199.774L229.447 136.524L237.215 141.605L241.8 147.867L241.036 152.711L229.065 158.737L213.019 154.956L175.45 145.977L162.587 142.787H160.805V143.85L171.502 154.366L191.242 172.089L215.82 195.011L217.094 200.682L213.91 205.172L210.599 204.699L188.949 188.394L180.544 181.069L161.696 165.118H160.422V166.772L164.752 173.152L187.803 207.771L188.949 218.405L187.294 221.832L181.308 223.959L174.813 222.777L161.187 203.754L147.305 182.486L136.098 163.345L134.745 164.2L128.075 235.42L125.019 239.082L117.887 241.8L111.902 237.31L108.718 229.984L111.902 215.452L115.722 196.547L118.779 181.541L121.58 162.873L123.291 156.636L123.14 156.219L121.773 156.449L107.699 175.752L86.304 204.699L69.3663 222.777L65.291 224.431L58.2867 220.768L58.9235 214.27L62.8713 208.48L86.304 178.705L100.44 160.155L109.551 149.507L109.462 147.967L108.959 147.924L46.6977 188.512L35.6182 189.93L30.7788 185.44L31.4156 178.115L33.7079 175.752L52.4285 162.873Z" fill="#D97757"/></symbol>` },
  antigravity: { letters: "Ag", svg: `<symbol id="mark-antigravity" viewBox="24 25 88 88" fill="none">
  <g transform="translate(12 10)">
    <path d="M89.6992 93.695C94.3659 97.195 101.366 94.8617 94.9492 88.445C75.6992 69.7783 79.7825 18.445 55.8659 18.445C31.9492 18.445 36.0325 69.7783 16.7825 88.445C9.78251 95.445 17.3658 97.195 22.0325 93.695C40.1159 81.445 38.9492 59.8617 55.8659 59.8617C72.7825 59.8617 71.6159 81.445 89.6992 93.695Z" fill="#3186FF"/>
    <mask id="ag_fav_m" style="mask-type:alpha" maskUnits="userSpaceOnUse" x="13" y="18" width="85" height="78">
      <path d="M89.6992 93.695C94.3659 97.195 101.366 94.8617 94.9492 88.445C75.6992 69.7783 79.7825 18.445 55.8659 18.445C31.9492 18.445 36.0325 69.7783 16.7825 88.445C9.78251 95.445 17.3658 97.195 22.0325 93.695C40.1159 81.445 38.9492 59.8617 55.8659 59.8617C72.7825 59.8617 71.6159 81.445 89.6992 93.695Z" fill="black"/>
    </mask>
    <g mask="url(#ag_fav_m)">
      <g filter="url(#ag_fav_f0)"><ellipse cx="22.7873" cy="26.8098" rx="22.7873" ry="26.8098" transform="matrix(-0.112784 0.99362 -0.99362 -0.112781 66.2473 -15.5344)" fill="#FFE432"/></g>
      <g filter="url(#ag_fav_f1)"><ellipse cx="96.491" cy="35.1231" rx="29.5007" ry="30.1492" transform="rotate(76.9243 96.491 35.1231)" fill="#FC413D"/></g>
      <g filter="url(#ag_fav_f2)"><ellipse cx="9.02988" cy="41.6647" rx="30.832" ry="39.9417" transform="rotate(74.1257 9.02988 41.6647)" fill="#00B95C"/></g>
      <g filter="url(#ag_fav_f3)"><ellipse cx="11.2212" cy="42.8915" rx="30.22" ry="33.2695" transform="rotate(45.6065 11.2212 42.8915)" fill="#00B95C"/></g>
      <g filter="url(#ag_fav_f4)"><ellipse cx="75.7546" cy="104.822" rx="29.0177" ry="27.943" transform="rotate(76.9243 75.7546 104.822)" fill="#3186FF"/></g>
      <g filter="url(#ag_fav_f5)"><ellipse cx="33.5661" cy="35.4043" rx="33.5661" ry="35.4043" transform="matrix(-0.409539 0.912293 -0.912294 -0.409537 101.25 -15.1674)" fill="#FBBC04"/></g>
      <g filter="url(#ag_fav_f6)"><path d="M2.56802 149.695C-15.8116 142.48 15.5987 83.1163 23.4093 63.2203C31.22 43.3244 52.4514 33.0447 70.831 40.26C89.2107 47.4753 110.996 87.2162 103.185 107.112C95.3742 127.008 20.9477 156.91 2.56802 149.695Z" fill="#3186FF"/></g>
      <g filter="url(#ag_fav_f7)"><path d="M113.934 75.8079C109.013 81.5509 96.1724 78.6224 85.253 69.2667C74.3335 59.911 69.4704 47.6711 74.391 41.928C79.3116 36.185 92.1525 39.1136 103.072 48.4692C113.991 57.8249 118.855 70.0648 113.934 75.8079Z" fill="#749BFF"/></g>
      <g filter="url(#ag_fav_f8)"><ellipse cx="92.611" cy="23.7962" rx="44.2411" ry="27.5016" transform="rotate(34.0763 92.611 23.7962)" fill="#FC413D"/></g>
      <g filter="url(#ag_fav_f9)"><ellipse cx="23.4949" cy="29.5887" rx="23.7071" ry="13.7869" transform="rotate(112.516 23.4949 29.5887)" fill="#FFEE48"/></g>
    </g>
  </g>
  <defs>
    <filter id="ag_fav_f0" x="2.49348" y="-26.5423" width="69.0899" height="61.2525" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="3.89034"/></filter>
    <filter id="ag_fav_f1" x="28.7524" y="-32.0333" width="135.477" height="134.313" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="18.8078"/></filter>
    <filter id="ag_fav_f2" x="-62.2884" y="-21.9253" width="142.637" height="127.18" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="15.9884"/></filter>
    <filter id="ag_fav_f3" x="-52.5697" y="-20.8346" width="127.582" height="127.452" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="15.9884"/></filter>
    <filter id="ag_fav_f4" x="17.3619" y="45.4646" width="116.786" height="118.715" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="15.1937"/></filter>
    <filter id="ag_fav_f5" x="-7.44765" y="-60.4737" width="125.303" height="122.858" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="13.7698"/></filter>
    <filter id="ag_fav_f6" x="-27.7086" y="13.3597" width="157.119" height="162.029" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="12.297"/></filter>
    <filter id="ag_fav_f7" x="50.4638" y="16.981" width="87.3973" height="83.7738" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="11.0036"/></filter>
    <filter id="ag_fav_f8" x="34.2604" y="-28.457" width="116.701" height="104.506" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="9.29385"/></filter>
    <filter id="ag_fav_f9" x="-15.1522" y="-15.9493" width="77.2941" height="91.076" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="11.5027"/></filter>
  </defs>
  </symbol>` }
};
const markDefs = USE_OFFICIAL_MARKS ? html`<svg width="0" height="0" aria-hidden="true" style="position:absolute"><defs>
  ${Object.values(AGENT_MARKS).map(m => raw(m.svg))}</defs></svg>` : "";
let workingAgents = new Map();

// 巢格的无障碍说明保留全名和卡片短名。
const computerLabels = () => fullName;

function agentStates(c) {
  const paused = dispatchRefused(c);
  return (c?.info?.agents || []).filter(a => a.installed).map(a => {
    const sleep = !c.online || !ready(a);
    const working = !sleep && !(c.self && leaving()) && (workingAgents.get(c.id)?.has(a.name) ||
      (c.self && workingAgents.get("local")?.has(a.name)));
    const status = !c.online ? "离线" : !a.allowed ? "不开放" : a.logged_in === "no" ? "没登录" :
      sleep ? "登录未确认" : working ? "干活中" : paused ? "已暂停派活" : "闲着";
    return { name: a.name, sleep, working, label: `${AGN[a.name] || a.name} ${status}` };
  });
}

function workerBee({ name, sleep, working }) {
  const mark = Object.hasOwn(AGENT_MARKS, name) && AGENT_MARKS[name];
  return html`<svg class="worker ${sleep ? "asleep" : working ? "working" : ""}" viewBox="0 0 48 48">
    ${name && html`<path class="bubble" d="M-2 6a7 7 0 1 1 4 0l-2 3Z"/>
      ${USE_OFFICIAL_MARKS && mark ? html`<use href="#mark-${name}" x="-5" y="-5.5" width="10" height="10"/>` :
        html`<text x="0" y="2" font-size="7" font-weight="600" text-anchor="middle">${mark.letters || name.slice(0, 2)}</text>`}`}
    <g class="bee">
      <use href="${working ? "#hl-flight" : "#wings"}" class="wings"/>
      <use href="#hl-feelers"/><use href="#bee"/>
      <use href="${sleep ? "#sleep" : "#awake"}"/>
      ${working ? html`<path fill="none" d="M5 12q-2 3 0 6M1 13v3"/>` : ""}
    </g>
  </svg>`;
}

function hiveCell(c, queen, pending, shortName) {
  const info = c?.info;
  const issue = connectionIssue(c);
  const check = !queen && !c?.self && S.role !== "helper" && !c?.member;
  const state = issue ? "alert" : pending ? "pending" : c?.online === false ? "offline" :
    check ? "alert" : info?.running ? "busy" : "idle";
  const bees = agentStates(c);
  const load = workload(info);
  const level = state === "busy" ? load.level : 0;
  const status = {
    pending: joiningStatus(), offline: "未联网或关机",
    alert: issue || "请检查目录权限", busy: load.status,
    idle: !info ? "等待回应" : !info.paused && !bees.some(b => !b.sleep) ? "暂无可用的 AI" : load.status
  }[state];
  const name = nameOf(c) || (queen ? "指挥电脑" : "新电脑");
  const description = [shortName, name, queen && "指挥电脑", status, ...bees.map(b => b.label)].filter(Boolean).join(" · ");
  if (!bees.length && c?.online === false) bees.push({ sleep: true });
  return html`<div class="node ${queen ? "queen" : ""} ${state} ${level >= 60 ? "high" : ""}" role="img" title="${description}" aria-label="${description}" data-pc="${c?.id}" style="--line:${level === 100 ? -2 : 100 - level}%">
    <div class="comb"></div>
    ${level ? html`<div class="comb liquid" aria-hidden="true"><div class="nectar"></div></div>` : ""}
    <svg class="rim" viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
      <polygon points="50,0 100,25 100,75 50,100 0,75 0,25" vector-effect="non-scaling-stroke"/>
    </svg>
    ${state === "alert" ? html`<svg class="attention" viewBox="56 5 24 24" aria-hidden="true"><use href="#attention" width="80" height="72"/></svg>` : ""}
    ${queen ? html`<svg class="royal" viewBox="0 0 55 42" aria-hidden="true"><use href="#queen-bee"/><use class="tiara" href="#hl-tiara"/></svg>` :
      html`<div class="swarm ${bees.length === 3 ? "trio" : ""}" aria-hidden="true">${bees.map(workerBee)}</div>`}
  </div>`;
}

// 第二圈从正上方开始等分。8 格和 10 格时成对留空，避免取整破坏镜像对称。
function outerSlot(n, i) {
  // 右上、左下的边中点各与第一圈两格相邻。
  if (n <= 2) return [11, 5][i];
  if (n === 8) return [1, 2, 4, 5, 7, 8, 10, 11][i];
  if (n === 10) return i < 5 ? i + 1 : i + 2;
  return (9 + Math.round(i * 12 / n)) % 12;
}

function hiveLayout(count, available, narrow) {
  const queen = Math.min(192, available / 3);
  let rings = 1;
  while (3 * rings * (rings + 1) < count) rings++;
  const gap = Math.min(queen * .05, (available - queen) / (12 * rings));
  // 工蜂很小时，第二圈边中点会靠近蜂王的尖角，给外圈预留额外距离。
  const pitch = (available - queen) / (2 * rings);
  const clearance = pitch < queen / 4 ? queen / 6 : 0;
  const worker = Math.min(queen * .76, pitch - clearance / rings - gap);
  const points = [[0, 0, queen]];
  // 单台帮手在窄屏上与蜂王共用中轴，两格尖角之间留出间隙。
  if (narrow && count === 1) return [...points, [0, (queen + worker) / 2 + gap, worker]];
  const corners = [[1,0], [.5,.75], [-.5,.75], [-1,0], [-.5,-.75], [.5,-.75]];
  for (let ring = 1; count > 0; ring++) {
    const n = Math.min(count, 6 * ring);
    // 每圈半径都补上蜂王比工蜂宽出的半格，边上的格子等距排列。
    const radius = (queen - worker) / 2 + ring * (worker + gap) + (ring > 1 ? clearance : 0);
    for (let i = 0; i < n; i++) {
      const slot = ring === 2 ? outerSlot(n, i) :
        n === 4 ? [1, 2, 4, 5][i] * ring : Math.round(i * 6 * ring / n);
      const side = Math.floor(slot / ring), t = slot / ring - side;
      const [x, y] = corners[side], [u, v] = corners[(side + 1) % 6];
      points.push([(x + (u - x) * t) * radius, (y + (v - y) * t) * radius, worker]);
    }
    count -= n;
  }
  return points;
}

function renderTopo() {
  const box = $("combScroll"), stage = $("cells");
  const { main, helpers, role } = groups();
  const workers = helpers.slice();
  if (role !== "helper" && guiding() && P.test?.status !== "ok" &&
      !workers.some(c => c.id === P.paired?.id)) {
    workers.push(P.paired || { name: P.found?.name, placeholder: true });
  }
  const pending = c => c.placeholder || joining(c);
  const joined = workers.filter(c => !pending(c));
  const count = workers.length - joined.length;
  $("workerCount").textContent = S.net.state === "running"
    ? `· ${joined.length} 台帮手${count ? ` · ${count} 台加入中` : ""}` : "";
  const busy = joined.filter(c => c.online && c.info?.running && !connectionIssue(c) && (c.self || c.member));
  $("busySummary").hidden = joined.length < 3 || !busy.length;
  $("idleSummary").hidden = joined.length < 3 || !!busy.length;
  $("busyCount").textContent = `${busy.length} 台在忙`;
  $("busyNames").textContent = busy.map(nameOf).join("、");
  $("meshCap").hidden = !S.mesh;

  // 窄屏只画第一圈，外圈放进原生折叠区，刷新时保留展开状态。
  const narrow = box.clientWidth <= 576;
  const visible = narrow ? Math.min(workers.length, 6) : workers.length;
  const points = hiveLayout(visible, box.clientWidth - 16, narrow);
  const aspect = 2 / Math.sqrt(3);
  // 宽屏单台帮手时，按两格的外边界整体居中。
  const centerX = !narrow && visible === 1
    ? (Math.min(...points.map(([x, , size]) => x - size / 2)) +
       Math.max(...points.map(([x, , size]) => x + size / 2))) / 2 : 0;
  const above = Math.max(...points.map(([, y, size]) => size / 2 - y));
  const below = Math.max(...points.map(([, y, size]) => size / 2 + y));
  stage.style.height = (above + below) * aspect + "px";
  const label = computerLabels();
  const nodes = [hiveCell(main, true, role === "helper" && !main, label(main)),
    ...workers.map(c => hiveCell(c, false, pending(c), label(c)))];
  const cells = html`${markDefs}${points.map(([x, y, size], i) =>
    html`<div class="slot" style="left:calc(50% + ${x - centerX - size / 2}px);top:${(y + above - size / 2) * aspect}px;width:${size}px;height:${size * aspect}px">${nodes[i]}</div>`)}`;
  const extra = nodes.slice(points.length);
  if (extra.length) $("outerCells").style.setProperty("--worker-width", points[1][2] + "px");
  $("moreWorkers").hidden = !extra.length;
  $("moreCount").textContent = `还有 ${extra.length} 台`;
  for (const [target, view] of [[stage, cells], [$("outerCells"), html`${extra}`]]) {
    if (target._view !== view.s) {
      put(target, view);
      target._view = view.s;
    }
  }
}
// ---------- 右：步骤 ----------
const STEPS = ["在帮手电脑上安装 HiveLAN", "连接帮手电脑", "登录帮手电脑上的 AI", "自动试跑一个小活"];

function pairedComputer() { return P.paired && S ? S.computers.find((c) => c.id === P.paired.id) : null; }
function pairedReady() { const c = pairedComputer(); return !!(c && c.online && c.member && c.info && c.info.trusts_you); }
function agentsOK() { const c = pairedComputer(); return pairedReady() && (c.info.agents || []).some(autoOK); }
let backToLogin = ""; // 试跑失败后用户点了"回到登录检查"（记下是哪一次试跑）
const settingUp = () => P.active && !P.hidden;
const guiding = () => settingUp() && (P.found || P.paired); // 收起的引导不占右边
function curStep() {
  if (!settingUp()) return 0;
  if (!P.found && !P.paired) return 1;
  if (!P.paired) return 2;
  if (backToLogin === P.sid + "/" + P.attempt || (!agentsOK() && !P.test)) return 3; // 用户自己点了"回到上一步"优先
  return 4;
}
const minsLeft = () => Math.max(0, Math.ceil((new Date(P.expires).getTime() - Date.now()) / 60000));
const waitedLong = () => P.created && Date.now() - new Date(P.created).getTime() > 90 * 1000;
function stepBody(k) {
  if (k === 0) return html`
    <div class="hint">把这句话发给那台电脑上的 Codex、Claude Code 或 Antigravity。</div>
    <div class="copy"><code>${P.say}</code><button class="btn honey" data-copy="${P.say}">复制邀请</button></div>
    <details class="hint"><summary>那台电脑上没有 AI？</summary>
      打开「终端」，粘贴这一行回车：<div class="copy" style="margin-top:var(--s2)"><code>${P.cmd}</code><button class="btn sm ghost" data-copy="${P.cmd}">复制</button></div></details>
    <div class="wait"><div class="spin"></div><span>等待加入，正在寻找同一 Wi-Fi 下的帮手…</span></div>
    ${waitedLong() ? html`<details class="hint"><summary>装好了还找不到？</summary>打开帮手的 HiveLAN 网页，或让它的 AI 运行 <code>~/.local/bin/hivelan status</code>，把登录链接拿到这台电脑打开，用同一个账号登录。</details>` : ""}
    <div class="hint">邀请还有 ${minsLeft()} 分钟有效，只能用一次 · <button class="link" data-act="cancel">先不加了</button></div>`;
  if (k === 1) return html`
    <div class="found">✓ 发现了「${P.found.name}」</div>
    <a class="btn" href="${P.found.auth_url}" target="_blank" rel="noopener noreferrer">在这台电脑上打开授权页</a>
    <div class="hint">用和这台<b>同一个账号</b>登录，点「Connect / 连接」。</div>
    <div class="wait"><div class="spin"></div><span>等它上线…（邀请还有 ${minsLeft()} 分钟有效）</span></div>
    <div class="hint"><button class="link" data-act="cancel">先不加了</button></div>`;
  if (k === 2) {
    const c = pairedComputer();
    if (!pairedReady()) {
      const off = c && !c.online;
      return html`<div class="wait"><div class="spin"></div><span>${off ? html`「${nameById(P.paired.id, P.paired.name)}」现在不在线（关机或断网了），开机后会自动继续` : html`正在连接「${nameById(P.paired.id, P.paired.name)}」…`}</span></div>
        <div class="hint"><button class="link" data-act="recheck">重新检测</button>${recheckAt ? `（${recheckAt} 查过）` : ""} · <button class="link" data-act="cancel">以后再继续</button></div>`;
    }
    const ags = (c.info.agents || []).filter((a) => a.installed);
    if (!ags.length) return html`<div class="err">请在那台电脑上安装并登录 Codex、Claude Code 或 Antigravity。</div>
      <div class="hint"><button class="link" data-act="recheck">重新检测</button>${recheckAt ? `（${recheckAt} 查过）` : ""} · <button class="link" data-act="cancel">以后再继续</button></div>`;
    return html`${ags.map((a) => {
      if (ready(a) && a.name === "antigravity") return html`<div class="agent ok"><b>Antigravity</b><span>✓ 已经登录（实验支持：不会自动用它）</span>
        <button class="btn sm ghost" data-act="trytest" data-agent="antigravity">用实验版 Antigravity 试跑</button></div>`;
      if (ready(a)) return html`<div class="agent ok"><b>${AGN[a.name]}</b><span>✓ 已经登录</span></div>`;
      if (!a.allowed) return html`<div class="agent"><b>${AGN[a.name]}</b><span class="hint">那台电脑没开放它</span></div>`;
      if (unsure(a)) return html`<div class="agent"><b>${AGN[a.name]}</b><span class="hint">查不出登录没有</span><button class="btn sm" data-act="trytest" data-agent="${a.name}">用它试跑看看</button></div>`;
      if (a.name === "codex") {
        const L = P.login && P.login.agent === "codex" && P.login.url ? P.login : null;
        if (L) return html`<div class="agent">
          <span class="hint">在这台电脑上打开 Codex 授权页，输入验证码。</span>
          <span class="bigcode">${L.code}</span>
          <a class="btn" href="${L.url}" target="_blank" rel="noopener noreferrer">打开授权页</a>
          <details class="hint"><summary>打不开或验证码过期？</summary>
            <button class="link" data-act="login" data-agent="codex">重新授权</button>，或在那台电脑的终端运行 <code>codex login</code>。</details>
          ${loginErr && loginErr.agent === "codex" ? html`<span class="err">${loginErr.err}</span>` : ""}</div>`;
        return html`<div class="agent"><b>Codex</b><span class="hint">还没登录</span><button class="btn sm" data-act="login" data-agent="codex">在这台上授权</button>
          ${loginErr && loginErr.agent === "codex" ? html`<span class="err">${loginErr.err}</span>` : ""}</div>`;
      }
      return html`<div class="agent"><b>${AGN[a.name] || a.name}</b><span class="hint">请在那台电脑的终端运行 <code>${LOGIN_CMD[a.name] || a.name}</code>，按提示登录。</span></div>`;
    })}${backToLogin && agentsOK() ? html`<div><button class="btn sm" data-act="resumeTest">登录好了，再试跑一次</button></div>` : ""}<div class="hint"><button class="link" data-act="recheck">重新检测</button>${recheckAt ? `（${recheckAt} 查过）` : ""} · <button class="link" data-act="cancel">以后再继续</button></div>`;
  }
  if (k === 3) {
    const t = P.test, st = t ? t.status : "";
    const got = st === "ok" || st === "wrong";
    return html`<div class="run">
      <div class="${t ? "on" : ""}">派一个小活过去：算 2 的 100 次方</div>
      <div class="${st === "running" || got ? "on" : ""}">「${nameById(P.paired.id, P.paired.name)}」的 ${AGN[t?.agent] || "AI"} 收到，开始干活</div>
      <div class="${got ? "on" : ""}">拿回结果${got ? "：" + (t.result || "").slice(0, 60) : ""}</div></div>
      ${t ? jobWarnings(t) : ""}
      ${st === "saving" && t.execution_status ? html`<div>执行结果：${ST[t.execution_status] || t.execution_status}</div>` : ""}
      ${st === "wrong" ? html`<div class="err">它回了，但答案不对。可能是 AI 没登录好或出了错。</div>${retryButtons(t)}` : ""}
      ${st === "failed" ? html`<div class="err">没跑通：${t.error || "失败"}</div>${retryButtons(t)}` : ""}
      ${(st === "failed" || st === "wrong") && !t.unsure ? html`<div class="hint"><button class="link" data-act="backlogin">回到上一步，检查 AI 登录</button></div>` : ""}
      ${!t || st === "queued" ? html`<div class="wait"><div class="spin"></div><span>正在派…</span></div>` : ""}
      ${st === "unknown" ? html`<div class="wait"><div class="spin"></div><span>暂时查不到进度（${t.error || "那台电脑没回应"}），会自动再查</span></div>` : ""}
      <div class="hint"><button class="link" data-act="cancel">以后再继续</button></div>`;
  }
  return html``;
}

// 试跑失败后的重试：同一个 AI 再试，或换那台电脑上另一个已登录的 AI
function retryButtons(t) {
  if (t.unsure) return html`<div class="hint">上次试跑时网络断了，那台电脑可能已经在跑。</div><button class="btn sm" data-act="retest" data-agent="${t.agent || ""}">确认上次试跑</button>`;
  const c = pairedComputer();
  const others = c && c.info ? (c.info.agents || []).filter((a) => ready(a) && a.name !== t.agent) : [];
  return html`<button class="btn sm" data-act="retest" data-agent="${t.agent || ""}">再试一次</button>
    ${others.map((a) => html` <button class="btn sm ghost" data-act="retest" data-agent="${a.name}">换 ${AGN[a.name] || a.name}${a.name === "antigravity" ? "（实验版）" : ""} 试</button>`)}`;
}

function rightView() {
  if (!S) return html`<div class="wait"><div class="spin"></div><span>正在连接 HiveLAN…</span></div>`;
  const a = S.next_action;
  if (S.net.state === "needs_login") return html`${loginView(S.net)}${cancelInviteButton()}`;
  if (S.role === "helper" && a?.kind !== "unpause") return helperView();
  if (!a) return html`<div class="hint">暂时查不到下一步，请刷新页面。</div>`;
  if (a.kind === "network") return loginView(S.net);
  if (a.kind === "confirm") return html`<div class="hint">确认结果已更新。<button class="btn sm" data-act="checkPair">重新检查</button></div>`;
  if (a.kind === "done" && P.paired?.id === a.target) return doneView(a);
  if (a.kind === "setup" || a.kind === "done") {
    if (!settingUp() || (P.paired?.id || "") !== (a.target || "")) return html`<div class="hint">正在更新配对进度…</div>`;
    return setupView();
  }
  const more = !["start", "expired", "reconnect", "unpause"].includes(a.kind)
    ? html`<details class="hint"><summary>更多</summary><button class="btn ghost" data-act="start">再加一台帮手</button></details>` : "";
  const error = startErr ? html`<div class="err">${startErr}</div>` : "";
  if (a.kind === "dispatch") return html`<div class="dispatch">
    <span class="hint">${a.title}</span>
    <button class="btn honey" data-act="dispatch" aria-controls="manual">${a.button}</button>
    </div>${more}${error}`;
  if (a.kind === "start" || a.kind === "expired") {
    const first = a.kind === "start";
    if (!first && !P.expired) return html`邀请状态已变，请先核对。<button class="btn" data-act="checkPair">重新检查</button>`;
    return html`<div class="steps"><div class="step active"><span class="circ">${first ? "＋" : "!"}</span>
      <div style="flex:1"><div class="t big">${a.title}</div>
      <div class="why" style="margin-top:var(--s1)">${first ? "准备好另一台电脑，跟着走 4 步就行。" : "请把新邀请发给那台电脑的 AI。"}</div>
      <div class="body"><button class="btn honey" data-act="start" data-id="${first ? "" : P.target_id}">${a.button}</button>${error}</div></div></div>
      ${first ? html`<details class="hint"><summary>查看 4 个步骤</summary><ol>${STEPS.map(s => html`<li>${s}</li>`)}</ol></details>`
        : html`<button class="link" data-act="cancel">先不加了</button>`}</div>`;
  }
  const issue = S.computers.find(c => c.id === a.target)?.error;
  const button = a.kind === "upgrade"
    ? html`<button class="btn honey" data-copy="把这台电脑的 HiveLAN 升级到最新版">${a.button}</button>`
    : html`<button class="btn honey" data-act="${a.kind}" data-id="${a.target}">${a.button}</button>`;
  return html`<div class="banner">${a.title}
    ${issue && a.kind === "reconnect" ? html`<div class="err">${issue}</div>` : ""}
    ${button}${error}</div>${more}`;
}
function setupView() {
  const cur = curStep();
  return html`<div class="progress">
      ${cur > 1 ? html`<span>已完成 ${cur - 1} 步</span>` : ""}
      <div class="track"><div class="fill" style="width:${((cur - 1) / 4) * 100}%"></div></div><span>第 ${cur} / 4 步</span></div>
    <div class="step active"><div style="flex:1">
      <h2>${STEPS[cur - 1]}</h2><div class="body">${stepBody(cur - 1)}</div>
    </div></div>`;
}
function sayBox(a) {
  const s = P.test && P.test.agent === "antigravity" ? "把这个活放到帮手电脑上，用 Antigravity 做" : "把这个活放到帮手电脑上做";
  return html`<div class="copy"><code>“${s}”</code><button class="btn honey" data-copy="${s}">${a.button}</button></div>`;
}
function doneView(a) {
  return html`<div class="done-card">
    <div class="big"><span class="success">✓</span> ${a.title}</div>
    ${P.test && P.test.warning ? html`<div class="err">⚠️ 答案对了、电脑已经连通，但试跑时有操作没有执行（${P.test.warning}）。真正干活时可能需要在那台电脑上给它更多权限。</div>` : ""}
    <div class="hint">以后直接对这台电脑上的 AI 说：</div>
    ${sayBox(a)}
    <details class="hint"><summary>更多</summary><button class="btn ghost" data-act="start">再加一台帮手</button></details>
    ${startErr ? html`<div class="err">${startErr}</div>` : ""}
    <button class="link" data-act="cancel">好了，先这样</button></div>`;
}
function loginView(net) {
  if (net.state === "needs_login" && net.auth_url) return html`<div class="steps"><div class="step active"><span class="circ">1</span><div style="flex:1">
    <div class="t big">先让这台电脑上线</div><div class="why" style="margin-top:var(--s1)">请在每台电脑上用同一个账号登录。</div>
    <div class="body"><a class="btn" href="${net.auth_url}" target="_blank" rel="noopener noreferrer">去登录</a>
    <details class="hint"><summary>登录说明</summary>用谷歌、微软、苹果或 GitHub 账号登录 Tailscale，让电脑加密互联。</details></div></div></div></div>`;
  if (net.state === "error") return html`<div class="err">网络出了问题：${net.error}</div><div class="hint">对你的 AI 说「运行 ~/.local/bin/hivelan doctor，告诉我卡在哪」。</div>`;
  return html`<div class="wait"><div class="spin"></div><span>正在连接网络…${net.proxy && net.proxy !== "not_found" ? "（已自动兼容你的代理软件）" : ""}</span></div>
    ${net.proxy === "not_found" ? html`<div class="err">检测到代理软件的「假 IP」模式，但没找到能用的代理端口：试试关掉代理软件的「虚拟网卡 / 增强模式」。</div>` : ""}
    <div class="hint" style="margin-top:var(--s2)">一直卡在这里的话，检查网络或代理软件，或对你的 AI 说「运行 ~/.local/bin/hivelan doctor，告诉我卡在哪」。</div>`;
}
function cancelInviteButton() {
  return !S.main_id && S.invite_main_id && S.invite_sid && !leaving()
    ? html`<button class="link" data-act="cancelInvite" data-id="${S.invite_main_id}" data-sid="${S.invite_sid}">取消邀请</button>` : "";
}
function legacyUnpairButton() {
  return html`<button class="btn sm" data-act="legacyUnpair" data-owner="${S.invite_main_id}" data-invite="${S.invite_sid}" data-id="${S.main_id}" data-name="${nameById(S.main_id, "指挥电脑")}">清理旧配对</button>`;
}
function helperView() {
  const check = html`<button class="btn sm" data-act="checkPair">重新检查</button>`;
  if (leaving()) return html`<div class="banner">正在解除，稍等。已暂停接活，请检查磁盘空间和写入权限，保存前请勿重启。${check}</div>`;
  if (S.main_id && S.awaiting) return html`<div class="banner">已收到新邀请，回指挥电脑等待确认。</div>`;
  if (S.main_id && !S.bound_sid) return html`<div class="banner">与「${nameById(S.main_id, "指挥电脑")}」的旧配对无法核对，已暂停接活。${legacyUnpairButton()}</div>`;
  if (S.bind === "unknown") return html`<div class="banner">暂时核对不了配对，请检查撤销记录能否读取。${check}</div>`;
  if (S.bind === "revoked" || S.bind === "verify") return html`<div class="banner">请在指挥电脑上生成新邀请，重新连接这台帮手。${check}</div>`;
  const { main } = groups();
  const net = S.net;
  if (net.state !== "running" && S.main_id) return loginView(net); // 网络没好（出错、要重新登录、正在连）先说网络，别显示"已连上"
  if (net.state === "error") return html`${loginView(net)}${cancelInviteButton()}`;
  if (S.main_id && S.pair_pending) return html`<div class="steps"><div class="step active"><span class="circ">…</span><div style="flex:1">
    <div class="t big">快好了：在等指挥电脑确认</div><div class="why" style="margin-top:var(--s1)">请在 30 分钟内打开指挥电脑，让它自动确认配对。</div>
    <div class="body"><div class="wait"><div class="spin"></div><span>等待中…</span></div></div></div></div></div>`;
  if (S.main_id && S.mesh_paused) return html`<div class="banner">帮手互派已暂停，请检查磁盘空间并让指挥电脑上线同步名单，仍未恢复时重新配对。${check}</div>`;
  if (S.main_id) return html`<div class="done-card"><div class="big"><span class="success">✓</span> 这台是帮手电脑</div>
    <div class="hint">回到「${main ? nameOf(main) : "指挥电脑"}」，直接对 AI 说要做什么。</div>
    ${main && main.online === false ? html`<div class="hint">指挥电脑现在不在线，开机后会自动连上。</div>` : ""}</div>`;
  return html`<div class="steps"><div class="step active"><span class="circ">…</span><div style="flex:1">
    <div class="t big">${S.awaiting ? "装好了，等指挥电脑来配对" : "这台还没加入任何指挥电脑"}</div>
    <div class="why" style="margin-top:var(--s1)">${S.awaiting ? html`回到你的<b>指挥电脑</b>，它的网页会自动往下走。` : html`在指挥电脑的网页上点「加一台电脑」，把那句话发给这台的 AI。`}</div>
    <div class="body"><div class="wait"><div class="spin"></div><span>等待中…</span></div></div>${cancelInviteButton()}
  </div></div></div>`;
}
let rightKey = "";
function renderRight() {
  const v = rightView();
  const manual = $("manual");
  manual.hidden = S?.net.state === "needs_login" || S?.role !== "helper" && S?.next_action?.kind !== "dispatch";
  if (manual.hidden) manual.open = false;
  if (v.s === rightKey) return; // 内容没变就不重画（不打断复制、展开）
  rightKey = v.s;
  put($("right"), v);
}

// ---------- 自动推进 ----------
async function autoActions() {
  if (!P.active || !S || S.role === "helper") return;
  // 第 4 步的试跑由后台自动派，这里只刷新任务
  if (P.test && P.test.status === "ok" && celebrated !== P.sid) {
    celebrated = P.sid; refreshJobs();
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
    workingAgents = new Map();
    for (const j of js) {
      if (j.status !== "running" || j.stale || !j.request?.agent) continue;
      if (!workingAgents.has(j.computer_id)) workingAgents.set(j.computer_id, new Set());
      workingAgents.get(j.computer_id).add(j.request.agent);
    }
    if (S) { renderFleet(); renderTopo(); }
    const box = $("jobs");
    if (!js.length) { put(box, html`<div class="hint">还没有活。</div>`); return; }
    const nAct = js.filter((j) => ["queued", "running", "canceling", "saving"].includes(j.status)).length;
    put(box, html`${js.slice(0, nAct + 20).map((j) => {
      const key = (j.computer_id || "local") + "/" + j.id;
      const dir = j.direction === "out" ? `派给 ${nameById(j.computer_id, j.computer)}` : j.direction === "in" ? `${nameById(j.from_id, j.from_name)} 派来的` : "本机";
      const outcome = j.status === "saving" ? j.execution_status || "saving" : j.status;
      const active = ["queued", "running"].includes(j.status);
      return html`<div class="job"><div class="head"><span>${j.direction === "in" ? "这台电脑" : dir}</span>
        <span class="st st-${ST[outcome] ? outcome : "failed"}">${ST[outcome] || "未知"}${j.error && outcome !== "canceled" ? "：" + j.error : ""}</span>
        ${active ? html`<button class="btn ghost sm" data-act="cancelJob" data-path="${jobPath(j)}">取消</button>` : ""}</div>
        ${j.stale ? html`<div class="hint">那台电脑现在连不上，状态可能已经变了</div>` : ""}
        <div class="prompt">${j.request.prompt}</div>
        ${jobWarnings(j)}
        <details data-key="${key}" data-path="${jobPath(j)}" ${openJobs.has(key) ? "open" : ""}><summary>详情</summary>
          <div class="hint">${j.direction === "in" ? dir + " · " : ""}${AGN[j.request.agent] || j.request.agent} · ${j.request.mode === "review" ? "独立评审" : "任务"} · ${new Date(j.created).toLocaleString()}</div>
          <div class="jd">${j.result ? html`<div class="res">${j.result}</div>` : ""}</div></details></div>`;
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
    const result = j.result || out.querySelector(".res")?.textContent;
    put(out, html`${jobWarnings(j)}${result ? html`<b>结果</b><pre>${result}</pre>` : ""}${j.changes ? html`<b>改动的文件（在那台电脑上）</b><pre>${j.changes}</pre>` : ""}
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
    put($("groupList"), leaving() ? html`正在解除，稍等。` : S.main_id && S.awaiting ? html`已收到新邀请，等待确认。` : S.main_id
      ? html`<div class="row"><span>指挥电脑：${nameById(S.main_id, "指挥电脑")}</span>
          ${S.bound_sid ? html`<button class="btn ghost sm" data-act="unpair" data-owner="${S.invite_main_id}" data-invite="${S.invite_sid}" data-id="${S.main_id}" data-sid="${S.bound_sid}">解除配对</button>` : legacyUnpairButton()}</div>`
      : html`还没配对。${cancelInviteButton()}`);
  } else {
    $("groupTitle").textContent = "我的帮手电脑";
    put($("groupList"), (S.helpers || []).length ? html`${S.helpers.map((h) => html`<div class="row"><span>${nameById(h.id, h.name)}</span><button class="btn ghost sm" data-act="removeHelper" data-candidate="${S.computers.find(c => c.id === h.id)?.candidate_sid || ""}" data-id="${h.id}" data-sid="${h.sid || ""}" data-name="${nameById(h.id, h.name)}">移除</button></div>`)}` : html`还没有。`);
  }
  $("adv").hidden = S.role !== "main";
  $("acceptSettings").hidden = S.role === "main" || leaving(); // 指挥电脑不接活：不显示接活的设置
  if (advOpen) renderAdv();
  const ps = Object.entries(S.projects || {});
  put($("projectList"), ps.length ? html`${ps.map(([k, v]) => html`<div class="row"><span><b>${k}</b> · ${v}</span><button class="btn ghost sm" data-act="unproject" data-name="${k}">移除</button></div>`)}` : html`还没有。`);
  $("ver").textContent = S.version + (S.build ? "（" + String(S.build).slice(0, 12) + "）" : ""); // 内测时一眼看出是不是同一个版本
}
// 按编号保存摘要，不存任务原文和地址。后台还没收到的请求也能在别页确认。
const PK = "hivelan_pending2", RK = "hivelan_request_result";
function pendAll() {
  const m = JSON.parse(localStorage.getItem(PK) || "{}");
  if (!m || typeof m !== "object" || Array.isArray(m)) throw new Error("待确认记录损坏");
  return m;
}
function pendPut(id, v, replaceId) {
  try {
    const m = pendAll();
    if (replaceId) delete m[replaceId];
    if (v) m[id] = v; else delete m[id];
    localStorage.setItem(PK, JSON.stringify(m));
    return true;
  } catch { return false; }
}
const storageErr = "浏览器读写不了待确认记录，请检查存储空间和权限，暂时不要重派。";
const legacy = new Map();
function migratePending() {
  for (const getStore of [() => localStorage, () => sessionStorage]) {
    try {
      const st = getStore(), o = JSON.parse(st.getItem("hivelan_pending") || "null");
      if (!o?.id || !o.h) continue;
      if (!pendRecords()[o.id]?.install_id && !pendPut(o.id, { h: o.h })) { legacy.set(o.id, o); continue; }
      st.removeItem("hivelan_pending");
      legacy.delete(o.id);
    } catch {}
  }
}
migratePending();
let fBusy = false, clearing = 0;
let needNew = false;
const memory = new Map(), notes = new Map(), resolved = new Map(); // 旧轮询和迟到回复不能复活已处理的编号
function pendRecords() {
  try { return pendAll(); } catch { return {}; }
}
function pendIds() {
  return [...new Set([...memory.keys(), ...Object.keys(pendRecords()), ...legacy.keys(), ...(S?.unconfirmed || [])])].filter(id => !resolved.has(id));
}
// 后台列出的待确认编号属于当前安装。浏览器留下的旧记录不能借此补签身份。
function pendingRecord(id) {
  return memory.get(id) || pendRecords()[id] || legacy.get(id) ||
    (S?.unconfirmed?.includes(id) ? { install_id: S.install_id } : {});
}
function canCheck(record) { return !!S?.install_id && record.install_id === S.install_id; }
function showPend() {
  if (dead) return;
  const ids = pendIds(), busy = fBusy || clearing > 0 || !S;
  const blocked = !!ids.length || needNew;
  const login = S?.net.state === "needs_login";
  $("pend").hidden = login || !blocked;
  $("fsubmit").hidden = blocked;
  $("fsubmit").disabled = busy || blocked || login;
  // 断网时浏览器可能还保留着后台看不到的编号，同样只显示当前一个。
  const action = S?.next_action;
  const confirm = action?.kind === "confirm" ? action : null;
  // 正文中断时，临时号保有表单摘要。后台会沿别名查到原号。
  const id = ids.find(k => {
    const r = pendingRecord(k);
    return r.h && !S?.unconfirmed?.includes(k) && canCheck(r);
  })
    || (ids.includes(confirm?.target) ? confirm.target : ids[0]);
  $("right").hidden = blocked && !login;
  const record = id && pendingRecord(id);
  const cards = !id ? (needNew ? html`上个活已派出，请核对表单内容。
    <button class="btn sm" type="button" data-act="newTask">开始新任务</button>` : html``)
    : !canCheck(record) ? html`这条记录来自旧安装，请先核对「最近的活」。
      <button class="link" type="button" id="dismiss" data-dismiss="${id}" ${busy ? "disabled" : ""}>核对过了，移除浏览器提醒</button>
      <details><summary>查看编号</summary>${id}</details>`
    : record.conflict ? html`<span>${notes.get(id) || "编号冲突，对应另一个活，请核对最近的活。"}</span>
      <button class="btn sm" type="button" id="fdiscard" data-abandon="${id}" ${busy ? "disabled" : ""}>我已核对，结束确认</button>`
    : html`<span data-request-id="${id}" id="pendMsg">${notes.get(id) || confirm?.title || "上个活可能已经在运行，先确认一下，避免重复派活。"}</span>
    <button class="btn sm" type="button" id="pendCheck" data-confirm="${id}" ${busy ? "disabled" : ""}>${confirm?.button || "帮我确认"}</button>
    ${ids.length > 1 ? html`<span>另有${S?.unconfirmed?.length === 20 ? "至少" : ""} ${ids.length - 1} 个待确认</span>` : ""}
    <details><summary>更多</summary>编号：${id}
    <button class="link" type="button" id="fdiscard" data-abandon="${id}" ${busy ? "disabled" : ""}>放弃确认（原来的活可能继续）</button></details>`;
  if ($("pend")._view !== cards.s) { put($("pend"), cards); $("pend")._view = cards.s; }
}
function formError(message, id = "") {
  $("ferr").dataset.requestId = id;
  $("ferr").textContent = id ? id + " · " + message : message;
}
function superseded(id, state) {
  return resolved.has(id) && !(state === "sent" && resolved.get(id) === "abandoned");
}
async function applyResult({ id, state, h, install_id, original }) {
  if (dead || !id || superseded(id, state) || !["sent", "not_sent", "abandoned", "conflict"].includes(state)) return;
  const record = pendingRecord(id);
  if (install_id !== S?.install_id || (record.install_id && record.install_id !== install_id)) return;
  h = record.h || h;
  notes.delete(id);
  if (state === "conflict") {
    memory.set(id, { ...record, h, install_id, conflict: true, original });
  } else {
    resolved.set(id, state);
    if (original && !superseded(original, state)) {
      resolved.set(original, state);
      memory.delete(original);
      notes.delete(original);
    }
    if (state !== "abandoned") memory.delete(id);
    legacy.delete(id);
    if ($("ferr").dataset.requestId === id) formError("");
    if (state === "abandoned") toast(id + " 已放弃确认，已派出的活仍会继续");
    if (state === "not_sent") formError("确认了，这个活没有派出去。需要的话再派一次。", id);
    if (state === "sent") {
      refreshJobs();
      if (!h) needNew = true;
      else {
        const snap = JSON.stringify(formNow());
        clearing++; showPend();
        try { if (await digest(snap) === h && !dead && JSON.stringify(formNow()) === snap) clearForm(); }
        finally { clearing--; showPend(); }
      }
    }
  }
  showPend();
}
function resultValue() { try { return localStorage.getItem(RK); } catch { return null; } }
let lastResult = resultValue();
function readResult(value) {
  if (!value) return;
  try { return applyResult(JSON.parse(value)); } catch {}
}
window.addEventListener("storage", (e) => {
  if (e?.key === RK || (!e?.key && resultValue() !== lastResult)) {
    lastResult = e?.newValue ?? resultValue();
    return readResult(lastResult);
  }
  if (!e?.key || e.key === PK) showPend();
});
const withPendLock = fn => navigator.locks?.request ? navigator.locks.request(PK, fn) : fn();
function finishRequest(id, state, record, original) {
  return withPendLock(async () => {
    if (superseded(id, state) || !canCheck(record)) return;
    const result = { id, state, original, h: record.h, install_id: record.install_id };
    await applyResult(result);
    // 跨页同步失败也不撤回本页确证。保留共享待确认记录，其他页面仍可查证。
    try {
      const value = JSON.stringify(result);
      localStorage.setItem(RK, value);
      lastResult = value;
      if (pendPut(id, state === "conflict" ? { ...record, conflict: true, original } : null, original)) return;
    } catch {}
    formError("其他页面可能还没同步，请检查浏览器存储空间后刷新。", id);
  });
}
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
  if (dead || !S || S.net.state === "needs_login" || fBusy || clearing || needNew || !$("prompt").value || pendIds().length) return showPend();
  fBusy = true; showPend();
  try { await submitForm(); }
  catch (err) { if (!dead) formError(err.message); }
  finally { fBusy = false; showPend(); }
});
async function submitForm() {
  formError("");
  const body = formNow();
  if (S.next_action?.kind === "dispatch" && S.next_action.target && (body.agent === "auto" || body.computer === "auto"))
    return formError("请先选好帮手电脑和 AI，还没派出。");
  if (credRe.test(body.repo)) return formError("仓库地址里带了账号或口令：去掉它们，用 https://github.com/… 这样的地址");
  const before = lastResult, sig = JSON.stringify(body), h = await digest(sig);
  const { request_id: issued, install_id } = await post("/api/requests/new", { prefix: "web" });
  if (!issued || !install_id || install_id !== S.install_id) return formError("取不到当前安装的编号，请刷新页面。");
  const record = { h, install_id };
  // 锁只覆盖登记，网络慢时其他页仍能确认。排队期间另一页也可能已派完并删了编号。
  function register() {
    const current = resultValue();
    if (current !== before) { lastResult = current; return readResult(current); }
    if (dead || clearing || needNew || !canCheck(record) || pendIds().length) return;
    if (JSON.stringify(formNow()) !== sig) return formError("内容已改，还没派出");
    if (!pendPut(issued, record)) return formError(storageErr);
    memory.set(issued, record);
    return issued;
  }
  const id = await withPendLock(register);
  if (!id || resolved.has(id)) return;
  try {
    const r = await post("/api/dispatch", { ...body, request_id: id });
    if (!r?.id) throw new Error("没收到完整的回执，点「帮我确认」");
    await finishRequest(id, "sent", record);
    toast("派出去了");
  } catch (err) {
    if (dead || resolved.has(id)) return;
    const old = err.pendingId;
    if (err.status === 409 && old && !err.uncertain) {
      await withPendLock(() => {
        // 同一笔写入替换临时编号，保留原编号已有的摘要和冲突标记。
        const original = resolved.has(old) ? null : pendRecords()[old] || record;
        if (!pendPut(old, original, id)) return formError(storageErr, id);
        if (old !== id) { resolved.set(id, "replaced"); memory.delete(id); }
        if (original) {
          memory.set(old, original);
          notes.set(old, "已有相同的活，先确认这个编号。");
        }
      });
    } else if (err.status === 409 && err.refusedId === id && !err.uncertain) {
      await finishRequest(id, "not_sent", record);
      const reason = err.message;
      formError(reason.includes("正忙") ? "帮手正忙，等一会儿再点「派出去」" :
        reason.includes("暂停接活中") ? "帮手已暂停接活，恢复后再点「派出去」" : reason);
    } else if (err.refusedId !== undefined) {
      notes.set(id, "回执对不上，请先确认上次的活。");
    } else notes.set(id, err.status === 409 ? "没收到完整回执，请先确认上次的活。" : err.message);
  }
}
async function checkRequest(id, abandon) {
  if (!S || fBusy || clearing || !id || !pendIds().includes(id)) return;
  const current = resultValue();
  if (current !== lastResult) {
    lastResult = current;
    await readResult(current);
    if (fBusy || clearing || !pendIds().includes(id)) return;
  }
  const record = pendingRecord(id);
  if (!canCheck(record)) return showPend();
  if (abandon && !record.conflict && !confirm("不等 " + id + " 的确认了？如果已经派出去，那边会照样做完；之后派的是新活。")) return;
  fBusy = true; notes.set(id, abandon ? "正在放弃确认…" : "正在确认…"); showPend();
  try {
    const r = await post("/api/requests/" + encodeURIComponent(id) + (abandon ? "/abandon" : "/confirm"), { install_id: record.install_id });
    const state = r.state || (abandon && r.ok ? "abandoned" : "");
    if (["sent", "not_sent", "conflict", "abandoned"].includes(state)) {
      await finishRequest(id, state, record, r.pending_request_id || record.original);
      if (state === "conflict" && r.error && !resolved.has(id)) notes.set(id, r.error);
      if (state === "sent") toast("确认了，这个活已经派出去了");
    } else notes.set(id, "还确认不了：" + (r.error || "过一会儿再点「帮我确认」"));
  } catch (err) {
    if (!resolved.has(id)) notes.set(id, (abandon ? "没放弃成功：" : "还确认不了：") + err.message);
  } finally { fBusy = false; showPend(); refresh(); }
}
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
const mark = (ok, now) => html`<span class="m">${ok ? "✓" : now ? "●" : "○"}</span>`;
// 用 Orca 当操作台：只在这台（指挥电脑）上用 Orca。帮手不用装、不用连。
function orcaSteps() {
  if (!O) return html`<div class="wait" style="margin-left:var(--indent)"><div class="spin"></div><span>正在检查 Orca…</span></div>`;
  if (O.error) return html`<div class="err" style="margin-left:var(--indent)">查不出来：${O.error}</div>`;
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
      : html`<div class="sub2">说明书没装上。对这台的 AI 说：<div class="copy" style="margin-top:var(--s2)"><code>${skillSay()}</code><button class="btn sm ghost" data-copy="${skillSay()}">复制</button></div>装好后这里自动打勾。</div>`}</div></div>`;
  const n = [s1, s2, s3].filter(Boolean).length;
  return html`<div class="sub2" style="margin:var(--s3) 0 0 var(--indent)">已完成 ${n} / 3</div><div class="asteps">${step1}${step2}${step3}</div>
    ${orcaMsg ? html`<div class="err" style="margin-left:var(--indent)">${orcaMsg}</div>` : ""}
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
function meshNotice() {
  const pending = S.group_pending, upgrade = S.mesh_upgrade;
  const warning = upgrade ? `请先升级 ${upgrade} 台旧版帮手的 HiveLAN。` : "";
  if (pending) return warning + (S.mesh
    ? `还有 ${pending} 台帮手没同步，联网后会自动重试。`
    : `还有 ${pending} 台帮手未确认关闭，可能仍能互派，联网后会自动重试。`);
  if (upgrade) return S.mesh ? `${upgrade} 台旧版帮手无法参与互派，请升级它们的 HiveLAN。` : warning;
  return S.mesh ? "已同步到所有帮手。请让它们每天至少联系指挥电脑一次。" : "";
}
function renderAdv() {
  if (!S) return;
  const card = (key, ic, t, dsc, right, body) => html`<div class="acard ${advCard === key ? "open" : ""}"><div class="top2"><span class="ic">${ic}</span><div><div class="tt">${t}</div><div class="dd">${dsc}</div></div>${right}</div>${advCard === key ? body : ""}</div>`;
  const fold = (key) => html`<button class="btn sm ${advCard === key ? "ghost" : ""}" data-act="advCard" data-card="${key}">${advCard === key ? "收起" : "跟着做"}</button>`;
  put($("advSheet"), html`<div class="head"><h2>⚙️ 高级设置</h2><button class="btn sm ghost" data-act="advClose">关闭</button></div>
    <div class="sub2">这些设置都可以跳过。</div>
    ${card("orca", "🖥️", "用 Orca 当操作台", "在这台电脑的 Orca 里说话派活。", fold("orca"), orcaSteps())}
    ${card("phone", "📱", "用手机当遥控器", "从手机给帮手派活。", fold("phone"), phoneSteps())}
    ${card("mesh", "🔁", "帮手之间互相派活", "只有帮手也要派活时才打开。",
      html`<button class="sw ${S.mesh ? "on" : ""}" data-act="mesh" title="${S.mesh ? "关掉" : "打开"}"></button>`,
      html``)}
    ${meshErr ? html`<div class="err" style="margin:var(--s2) 0 0 var(--s1)">${meshErr}</div>` : ""}
    ${S.mesh || S.group_pending || S.mesh_upgrade ? html`<div class="sub2" style="margin:var(--s2) 0 0 var(--s1)">${meshNotice()}</div>` : ""}`);
}
$("paddBtn").addEventListener("click", async () => {
  $("perr").textContent = "";
  try { await post("/api/projects", { name: $("pname").value.trim(), dir: $("pdir").value.trim() }); $("pname").value = $("pdir").value = ""; refresh(); }
  catch (e) { $("perr").textContent = e.message; }
});

// 新邀请可以换 SID，其他操作只能更新发起时的邀请。轮询也要防止覆盖后发的操作。
let pairSeq = 0, pairBusy = 0;
function pairGuard() {
  const seq = pairSeq, sid = P.sid;
  return () => !dead && seq === pairSeq && sid === P.sid;
}
async function pairAction(t, d) {
  const op = ++pairSeq;
  pairBusy = op;
  const current = pairGuard(), sid = P.sid;
  const start = d.act === "start" || d.act === "reconnect";
  try {
    let next;
    if (start) {
      startErr = "";
      if (d.act === "reconnect" && !d.id) throw new Error("请刷新网页，核对要重新连接的电脑");
      next = await post("/api/pair/new", { sid: P.active ? sid : "", target_id: d.id || undefined });
    } else if (d.act === "cancel") {
      await post("/api/pair/cancel", { sid: P.active ? sid : "" });
      if (current()) next = await api("/api/pair");
    } else if (d.act === "resume") {
      next = await post("/api/pair/resume", { sid });
    } else if (d.act === "login") {
      t.disabled = true; t.textContent = "正在请那台电脑准备…"; loginErr = null;
      await post("/api/pair/agent-login", { agent: d.agent, sid });
      if (current()) next = await api("/api/pair");
    } else {
      const c = pairedComputer(), agent = d.agent || c?.info?.agents?.find(ready)?.name || "codex";
      t.disabled = true;
      next = await post("/api/pair/test", { after: P.attempt || 0, agent, sid });
    }
    if (!current() || !next || (!start && next.sid !== sid && !(d.act === "cancel" && !next.active))) return;
    P = next;
    if (start) loginErr = null;
    if (d.act !== "login") backToLogin = "";
  } catch (err) {
    if (!current()) return;
    if (start) startErr = err.message;
    else if (d.act === "login") loginErr = { agent: d.agent, err: err.message };
    else toast(err.message);
  } finally {
    if (pairBusy === op) {
      pairBusy = 0; pairSeq++;
      if (!dead) { rightKey = ""; await refresh(); renderAll(); }
    }
  }
}

// ---------- 点击 ----------
document.addEventListener("click", async (e) => {
  const t = e.target.closest("button"); if (!t) return;
  const d = t.dataset;
  if (d.act === "dispatch") {
    $("manual").open = true;
    const target = S.computers.find(c => c.id === S.next_action.target);
    if (target?.capability?.mode === "explicit") {
      if ($("computer").value === "auto") $("computer").value = target.id;
      $("agent").focus();
    } else $("prompt").focus();
    return;
  }
  if (d.copy) return copy(d.copy);
  if (d.act === "newTask") { needNew = false; showPend(); return; }
  if (d.dismiss) return withPendLock(() => {
    const id = d.dismiss;
    if (legacy.has(id)) migratePending();
    if (canCheck(pendingRecord(id))) return showPend();
    if (legacy.has(id) || !pendPut(id, null)) return formError(storageErr);
    memory.delete(id);
    notes.delete(id);
    showPend();
  });
  if (d.confirm || d.abandon) return checkRequest(d.confirm || d.abandon, !!d.abandon);
  try {
    if (["start", "reconnect", "cancel", "resume", "retest", "trytest", "resumeTest", "login"].includes(d.act)) return pairAction(t, d);
    if (d.act === "backlogin") { pairSeq++; backToLogin = P.sid + "/" + P.attempt; rightKey = ""; renderAll(); }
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
    if (d.act === "removeHelper" && confirm(`把「${d.name}」移出帮手？以后不再往它派新的活。\n\n注意：它上面正在跑的活不会自动停，移除后这里也看不到了。要停的话，先在「最近的活」里点取消，再移除。`)) { await post("/api/helpers/remove", { id: d.id, candidate_sid: d.candidate || "", sid: d.sid || "" }); refresh(); }
    if (d.act === "unpause") { await post("/api/pause", { paused: false }); await refresh(); }
    if (d.act === "offline") { await refresh(); toast("帮手开机联网后会自动连接"); }
    if (d.act === "checkPair" || d.act === "paused") {
      await refresh();
      if (leaving() || S.mesh_paused) toast("仍在等待，后台会自动重试");
    }
    if (d.act === "legacyUnpair" && confirm(`清理与「${d.name}」的旧配对和待用邀请？要继续接活，请让指挥电脑重新邀请这台。`)) {
      await post("/api/unpair/legacy", { main_id: d.id, sid: "", invite_main_id: d.owner, invite_sid: d.invite });
      await refresh();
    }
    if (d.act === "unpair" && confirm("解除配对？这台会马上停止接指挥电脑的活。")) {
      await post("/api/unpair", { main_id: d.id, sid: d.sid, invite_main_id: d.owner, invite_sid: d.invite });
      await refresh();
    }
    if (d.act === "cancelInvite") {
      await post("/api/invite/cancel", { main_id: d.id, sid: d.sid });
      await refresh();
    }
    if (d.act === "recheck") {
      t.disabled = true;
      try { await post("/api/recheck", { id: d.id || "" }); recheckAt = new Date().toLocaleTimeString(); toast("已请它重新检测，几秒后更新"); }
      finally { t.disabled = false; rightKey = ""; renderAll(); }
    }
    if (d.act === "unproject") { await post("/api/projects", { name: d.name, remove: true }); refresh(); }
  } catch (err) {
    if (dead) return; // 页面已经过期清空了
    if (advOpen) { orcaMsg = err.message; renderAdv(); } else toast(err.message);
    rightKey = ""; renderAll(); // 出错后重画，按钮不会一直卡在"处理中"
  }
});

// ---------- 刷新 ----------
function renderWho() {
  const n = S.net;
  $("whoDot").classList.toggle("on", n.state === "running");
  const role = { main: "指挥电脑", helper: "帮手电脑" }[S.role] || "这台电脑";
  const me = S.computers.find((c) => c.self);
  $("account").textContent = `${role}：${me ? nameOf(me) : short(S.name)}${n.account ? " · " + n.account : ""}`;
  $("who").textContent = n.state === "running" ? "已联网" : n.state === "needs_login" ? "还没登录" : n.state === "error" ? "网络出了问题" : "正在连接…";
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
  const seq = writeSeq, current = pairGuard();
  let s2, p2;
  try { s2 = await api("/api/status"); } catch (e) { $("who").textContent = "连不上 HiveLAN 后台：" + e.message; return; }
  try { p2 = await api("/api/pair"); } catch {}
  if (seq !== writeSeq) return; // 查询期间改过东西：这次的结果可能是旧的，等下一轮
  S = s2;
  labelComputers(S.computers);
  const action = S.next_action, target = S.computers.find(c => c.id === action?.target);
  if (target && fullName(target)) {
    for (const k of ["title", "button"]) if (action[k]) action[k] = action[k].replace(fullName(target), () => nameOf(target));
  }
  if (p2 && current() && (!pairBusy || p2.sid !== P.sid)) P = p2;
  await autoActions();
  renderAll(); showPend();
}
new ResizeObserver(() => S && renderTopo()).observe($("topo"));
refresh(); refreshJobs();
setInterval(refresh, 2500);
setInterval(refreshJobs, 5000);
