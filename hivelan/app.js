// HiveLAN 网页脚本。所有来自别的电脑的数据都当作不可信：只用 textContent 插入，不拼 HTML。
"use strict";
const $ = (id) => document.getElementById(id);
const api = (p, opt = {}) =>
  fetch(p, { ...opt, credentials: "same-origin", headers: { "X-HiveLAN-UI": "1", "Content-Type": "application/json" } }).then(async (r) => {
    const j = await r.json().catch(() => ({}));
    if (!r.ok) throw new Error(j.error || r.statusText);
    return j;
  });
const post = (p, body) => api(p, { method: "POST", body: JSON.stringify(body || {}) });
const short = (n) => String(n || "").replace(/^hivelan-/, "");
const ST = { queued: "排队中", running: "进行中", canceling: "正在停止", done: "完成", failed: "失败", canceled: "已取消" };
const KIND = { new: "新建的空文件夹", repo: "克隆的仓库", project: "登记的项目" };
const AGENTS = ["codex", "claude"];

// 小工具：建元素
function el(tag, props = {}, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (k === "class") e.className = v;
    else if (k === "text") e.textContent = v;
    else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v);
  }
  for (const k of kids) if (k != null) e.append(k);
  return e;
}

// ---------- 网络和登录状态 ----------
let netSince = Date.now(), lastState = "";
function showNet(s) {
  const n = s.net, b = $("netBanner");
  if (n.state !== lastState) { lastState = n.state; netSince = Date.now(); }
  const waited = (Date.now() - netSince) / 1000;
  $("loginBtn").hidden = true;
  b.hidden = n.state === "running";
  b.className = "banner";
  if (n.state === "starting") {
    $("netTitle").textContent = waited > 20 ? "连接时间有点长…" : "正在连接…";
    $("netText").textContent = waited > 20 ? "正在检查网络。如果你开着代理软件，HiveLAN 会自动尝试兼容。" : "第一次启动要几秒钟。";
    if (waited > 20) b.className = "banner warn";
  } else if (n.state === "needs_login") {
    if (n.auth_url) {
      $("netTitle").textContent = "第一步：登录账号";
      $("netText").textContent = "用谷歌、微软、苹果或 GitHub 账号登录。以后每台电脑都登录同一个账号，它们就会自动认识彼此。";
      $("loginBtn").href = n.auth_url; $("loginBtn").hidden = false;
    } else {
      $("netTitle").textContent = waited > 15 ? "暂时连不上登录服务" : "正在准备登录…";
      $("netText").textContent = waited > 15 ? "请检查网络。开着代理软件的话，可以试试关掉它的「虚拟网卡 / 增强模式」，或在终端运行 hivelan doctor。" : "马上就好。";
      if (waited > 15) b.className = "banner warn";
    }
  } else if (n.state === "error") {
    b.className = "banner bad";
    $("netTitle").textContent = "网络出了问题";
    $("netText").textContent = n.error || "未知错误";
  }
  $("netSub").textContent = "登录页面由 Tailscale 提供：它负责让你的电脑安全地互相连上。HiveLAN 不会接管你的上网流量。" +
    (n.proxy && n.proxy !== "not_found" ? "（已自动兼容你的代理软件）" : "");
}

// ---------- 等待允许 ----------
function showPending(s) {
  const box = $("pendingBox");
  box.replaceChildren();
  for (const c of s.pending || []) {
    box.append(el("div", { class: "banner warn" },
      el("h2", { text: `发现你的另一台电脑「${short(c.Name)}」` }),
      el("p", { text: "允许它把活交给这台电脑做吗？只需点一次，随时可以撤销。" }),
      el("p", {}, el("button", { class: "btn", text: "允许", onclick: () => post("/api/trust", { id: c.ID, allow: true }).then(refresh) }),
        " ", el("button", { class: "btn ghost", text: "先不", onclick: () => post("/api/trust", { id: c.ID, allow: false }).then(refresh) }))));
  }
}

// ---------- 电脑卡片 ----------
function card(c) {
  const i = c.info;
  const name = el("h3", {}, el("span", { class: "dot " + (!c.online ? "off" : i && (i.running > 0 || i.paused) ? "busy" : "ok") }), short(c.name));
  if (c.self) name.append(el("span", { class: "tag", text: "这台" }));
  const box = el("div", { class: "card" }, name);
  if (!i) { box.append(el("div", { class: "row", text: c.error || "不在线" })); return box; }
  if (!c.self && c.online && !i.trusts_you) {
    const note = el("div", { class: "note", text: "还不能用：去这台电脑的 HiveLAN 网页上点一下「允许」。" });
    note.append(" ", el("button", { class: "btn ghost", text: "再提醒它一次", onclick: (e) => post("/api/knock", { id: c.id }).then((r) => {
      e.target.replaceWith(r.trusted ? "它已经允许了" : "已提醒");
    }, (err) => alert(err.message || err)) }));
    box.append(note);
    box.append(trustRow(c));
    return box;
  }
  const load = Math.min(100, Math.round((i.load1 / Math.max(1, i.cpus)) * 100));
  const state = !c.online ? (c.error || "不在线") : i.paused ? "暂停接活" : i.running ? `正在干 ${i.running} 个活` : load > 70 || i.mem_used_pct > 85 ? "有点忙" : "空闲";
  box.append(el("div", { class: "row" }, el("span", { text: state }), el("span", { text: i.os + (c.self ? "" : ` · ${c.latency_ms} 毫秒`) })));
  if (c.stale) box.append(el("div", { class: "note", text: "现在连不上，下面是最后一次的情况" }));
  const bar = (p, w) => { const b = el("div", { class: "bar" }), f = el("i"); f.style.width = p + "%"; if (p > w) f.style.background = "var(--warn)"; b.append(f); return b; };
  box.append(el("div", { class: "row" }, el("span", { text: `负载 ${load}%` }), el("span", { text: `${i.cpus} 核` })), bar(load, 70));
  box.append(el("div", { class: "row" }, el("span", { text: `内存 ${Math.round(i.mem_used_pct)}%` }), el("span", { text: `${i.mem_total_gb} GB` })), bar(i.mem_used_pct, 85));
  const ag = el("div", { class: "agents" });
  for (const a of i.agents || []) {
    if (!AGENTS.includes(a.name)) continue;
    const t = !a.installed ? "没装" : !a.allowed ? "不开放" : a.logged_in === "no" ? "没登录" : a.logged_in === "unknown" ? "未验证" : "✓";
    ag.append(el("span", { text: `${a.name} ${t}` }));
  }
  box.append(ag);
  if (i.projects && i.projects.length) box.append(el("div", { class: "row", text: "项目：" + i.projects.join("、") }));
  if (!c.self) box.append(trustRow(c));
  return box;
}
// "它能不能用这台电脑"——和上面"我能不能用它"是两个方向，文字写清楚
function trustRow(c) {
  return el("div", { class: "row" }, el("span", { text: c.trusted ? "✓ 它可以用这台电脑干活" : "它还不能用这台电脑干活" }),
    el("button", { class: "btn ghost", text: c.trusted ? "撤销" : "允许它用这台", onclick: () => post("/api/trust", { id: c.id, allow: !c.trusted }).then(refresh) }));
}

let computerKey = "";
async function refresh() {
  try {
    const s = await api("/api/status");
    $("ver").textContent = s.version;
    showNet(s);
    showPending(s);
    const n = s.net;
    $("who").textContent = n.state === "running" ? `已登录：${n.account} · 这台电脑叫「${short(s.name)}」` : "还没连上";
    $("alone").hidden = n.state !== "running" || s.computers.length > 1;
    $("computers").replaceChildren(...s.computers.map(card));
    const key = s.computers.map((c) => c.id + c.name).join();
    if (key !== computerKey) {
      computerKey = key;
      const sel = $("computer"), cur = sel.value;
      sel.replaceChildren(el("option", { value: "auto", text: "自动挑最闲的另一台" }),
        ...s.computers.map((c) => el("option", { value: c.self ? "local" : c.id, text: short(c.name) + (c.self ? "（这台）" : "") })));
      if (cur) sel.value = cur;
    }
    $("pauseBtn").textContent = s.paused ? "恢复接活" : "暂停";
    $("pauseBtn").dataset.paused = s.paused ? "1" : "";
    const tl = $("trustedList");
    tl.replaceChildren(...(s.trusted || []).map((t) => el("div", { class: "row" }, el("span", { text: short(t.name) }),
      el("button", { class: "btn ghost", text: "撤销", onclick: () => post("/api/trust", { id: t.id, allow: false }).then(refresh) }))));
    if (!(s.trusted || []).length) tl.textContent = "还没有。";
    const pl = $("projectList"), ps = Object.entries(s.projects || {});
    pl.replaceChildren(...ps.map(([k, v]) => el("div", { class: "row" }, el("span", { text: `${k} → ${v}` }),
      el("button", { class: "btn ghost", text: "删除", onclick: () => post("/api/projects", { name: k, remove: true }).then(refresh) }))));
    if (!ps.length) pl.textContent = "还没有。";
  } catch (e) {
    $("who").textContent = "连不上 HiveLAN 后台：" + e.message;
  }
}

// ---------- 活 ----------
const openJobs = new Set();
const details = new Map(); // 展开着的详情：key → {status, node}，状态没变就不重新读，列表照常刷新
const jobPath = (j) => `/api/jobs/${encodeURIComponent(j.computer_id || "local")}/${encodeURIComponent(j.id)}`;
async function jobDetail(j, box) {
  box.replaceChildren(el("div", { class: "sub", text: "读取中…" }));
  try {
    const d = await api(jobPath(j));
    const parts = [];
    if (d.result) parts.push(el("b", { text: "结果" }), el("pre", { text: d.result }));
    if (d.changes) parts.push(el("b", { text: "改动的文件（在那台电脑上）" }), el("pre", { text: d.changes }));
    parts.push(el("b", { text: "日志（最后几十行）" }), el("pre", { text: d.log_tail || "（空）" }));
    parts.push(el("div", { class: "sub", text: `工作文件夹（${KIND[d.work_kind] || ""}）：${d.work_dir}` + (d.head ? ` · 代码版本 ${d.head.slice(0, 10)}` : "") }));
    box.replaceChildren(...parts);
  } catch (e) { box.replaceChildren(el("div", { class: "err", text: e.message })); }
}
function jobCard(j) {
  const key = (j.computer_id || "local") + "/" + j.id;
  const active = ["queued", "running", "canceling"].includes(j.status);
  const st = el("span", { class: "st-" + (ST[j.status] ? j.status : "failed"), text: (ST[j.status] || "未知") + (j.error ? "：" + j.error : "") });
  const dir = j.direction === "out" ? `派给 ${short(j.computer)}` : j.direction === "in" ? `${short(j.from_name)} 派来的` : "本机";
  const head = el("div", { class: "head" }, el("span", { text: `${dir} · ${j.request.agent}${j.request.mode === "review" ? " · 独立评审" : ""} · ${new Date(j.created).toLocaleString()}` }), st);
  if (j.stale) head.append(el("span", { class: "note", text: "那台电脑现在连不上，状态可能已经变了" }));
  if (active && j.status !== "canceling") {
    st.append(" ", el("button", { class: "btn ghost", text: "取消", onclick: async () => {
      try { const r = await post(jobPath(j) + "/cancel"); if (!r.ok) alert(r.message || "没能取消"); }
      catch (e) { alert("没能取消：" + e.message); }
      refreshJobs();
    } }));
  }
  const det = el("details");
  let body = el("div");
  const cached = details.get(key);
  if (openJobs.has(key)) {
    det.open = true;
    if (cached && cached.status === j.status) body = cached.node;
    else { jobDetail(j, body); details.set(key, { status: j.status, node: body }); }
  }
  det.append(el("summary", { text: "详情" }), body);
  det.addEventListener("toggle", () => {
    if (det.open) { openJobs.add(key); jobDetail(j, body); details.set(key, { status: j.status, node: body }); }
    else { openJobs.delete(key); details.delete(key); }
  });
  return el("div", { class: "job" }, head, el("div", { class: "prompt", text: j.request.prompt }),
    j.result && !det.open ? el("div", { class: "sub", text: j.result }) : null, det);
}
async function refreshJobs() {
  try {
    const js = (await api("/api/jobs")) || [];
    if (!js.length) { $("jobs").replaceChildren(el("div", { class: "sub", text: "还没有活。" })); return; }
    $("jobs").replaceChildren(...js.map(jobCard));
  } catch (e) {}
}

// ---------- 表单 ----------
$("prompt").placeholder = "要做什么？例如：写一个 Python 脚本，统计 100 万以内有多少个质数，运行它，告诉我结果和用了多久。";
// 同一份表单内容重试时沿用同一个编号：网络断了再点一次也不会派两遍
let pendingReq = null;
$("f").addEventListener("submit", async (e) => {
  e.preventDefault();
  $("ferr").textContent = "";
  const body = { computer: $("computer").value, agent: $("agent").value, prompt: $("prompt").value,
    mode: $("review").checked ? "review" : "task", repo: $("repo").value.trim(), commit: $("commit").value.trim(), project: $("project").value.trim() };
  const sig = JSON.stringify(body);
  if (!pendingReq || pendingReq.sig !== sig) pendingReq = { sig, id: "web-" + Date.now().toString(36) + Math.random().toString(36).slice(2, 8) };
  const btn = e.submitter || $("f").querySelector("button[type=submit],button:not([type])");
  if (btn) btn.disabled = true;
  try {
    await post("/api/dispatch", { ...body, request_id: pendingReq.id });
    pendingReq = null;
    for (const id of ["prompt", "repo", "commit", "project"]) $(id).value = "";
    $("review").checked = false; $("adv").open = false;
    refreshJobs();
  } catch (err) { $("ferr").textContent = err.message; }
  finally { if (btn) btn.disabled = false; }
});
$("pauseBtn").addEventListener("click", () => post("/api/pause", { paused: !$("pauseBtn").dataset.paused }).then(refresh));
$("paddBtn").addEventListener("click", async () => {
  $("perr").textContent = "";
  try { await post("/api/projects", { name: $("pname").value.trim(), dir: $("pdir").value.trim() }); $("pname").value = $("pdir").value = ""; refresh(); }
  catch (e) { $("perr").textContent = e.message; }
});

refresh(); refreshJobs();
setInterval(refresh, 3000);
setInterval(refreshJobs, 4000);
