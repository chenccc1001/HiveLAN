// node scripts/test-web.mjs（只用 Node 内置模块）
// 第十三轮回归。标「原版预期失败」的用例在 bd83c16 应当变红，修好后全部应通过。
// 不用 todo 或跳过，失败时保留非零退出码。只跑内存里的网页，不连接真实后台。
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";
import { setImmediate as tick } from "node:timers/promises";
import { runInNewContext } from "node:vm";

const read = name => readFileSync(new URL("../hivelan/" + name, import.meta.url), "utf8");
const app = read("app.js"), html = read("web.html");
const legacy = "hivelan_pending", pending = "hivelan_pending2";
const conflict = "这个编号在那台电脑上对应的是另一个活";
const helper = { id: "hive-a", name: "工人机 A", online: true, member: true };
const regression = (name, fn) => test(name + "（原版预期失败）", fn);

function gate() {
  let release;
  const wait = new Promise(resolve => { release = resolve; });
  return { wait, release };
}

function reply(data, status = 200) {
  const body = JSON.stringify(data);
  return { status, ok: status === 200, json: async () => JSON.parse(body) };
}

// 只模拟用到的 server.go 路径。帮手按编号接一次，指挥电脑丢失回执，直到确认才知道结果。
class Server {
  records = new Map();
  dispatches = [];
  confirms = [];
  abandons = [];
  jobs = [];
  pair = { active: false };
  unexpected = [];

  unconfirmed() {
    return [...this.records].filter(([id, rec]) =>
      id.startsWith("web-") && !rec.state && !rec.gone
    ).slice(0, 20).map(([id]) => id);
  }

  async fetch(path, { method = "GET", body }) {
    const q = JSON.parse(body || "{}");
    const route = method + " " + path;
    switch (route) {
      case "GET /api/status":
        return reply({ role: "main", net: { state: "running" }, helpers: [helper],
          computers: [{ id: "main", self: true, online: true, name: "主力机" }, helper],
          unconfirmed: this.unconfirmed() });
      case "GET /api/jobs": return reply(this.jobs);
      case "GET /api/pair": return reply(this.pair);
      case "POST /api/pair/test": {
        if (q.sid !== this.pair.sid || q.after !== this.pair.attempt) break;
        this.pair = { ...this.pair, attempt: q.after + 1, test: { status: "running", agent: q.agent } };
        const snapshot = reply(this.pair);
        await this.delayTest.wait;
        return snapshot;
      }
      case "POST /api/pair/cancel":
        if (q.sid !== this.pair.sid) break;
        this.pair.hidden = true; // 已配对的邀请收起后仍在
        return reply({ ok: true });
      case "POST /api/pair/new":
        if (q.sid !== this.pair.sid) break;
        this.pair = { active: true, sid: "B", say: "新邀请 B", expires: new Date(Date.now() + 1800000) };
        return reply(this.pair);
      case "POST /api/dispatch": {
        const id = q.request_id;
        if (!id?.startsWith("web-") || !q.prompt) break;
        this.dispatches.push(id);
        if (this.pendingId) return reply({ error: "已有相同的活", pending_request_id: this.pendingId }, 409);
        const old = this.records.get(id);
        if (old?.state === "not_sent") return reply({ error: "编号已作废" }, 409);
        if (old?.job) return reply(old.job);
        const job = { id: "job-" + id, request: q, status: "running", computer_id: helper.id };
        this.records.set(id, { job });
        return reply({ uncertain: true, request_id: id, error: "回执不明，先确认" }, 503);
      }
    }
    const match = route.match(/^POST \/api\/requests\/([^/]+)\/(confirm|abandon)$/);
    if (match) {
      const [, id, action] = match;
      const rec = this.records.get(id) || { state: "not_sent" };
      this.records.set(id, rec);
      if (action === "abandon") {
        this.abandons.push(id);
        rec.gone = true;
        return reply({ ok: true });
      }
      this.confirms.push(id);
      rec.state = rec.outcome || rec.state || (rec.job ? "sent" : "not_sent");
      if (rec.state === "sent") this.jobs = [rec.job];
      return reply({ state: rec.state, job: rec.job, error: rec.state === "conflict" ? conflict : undefined });
    }
    // app.js 会捕获部分请求异常，另记下来让测试也能看见。
    this.unexpected.push(route);
    return reply({ error: "未模拟的请求" }, 500);
  }
}

function events() {
  const listeners = new Map();
  return {
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
    emit(type, e) { return Promise.all((listeners.get(type) || []).map(fn => fn(e))); },
  };
}

function storage(data, notify = () => {}) {
  function change(key, value) {
    const oldValue = data.get(key) ?? null;
    if (oldValue === value) return;
    if (value === null) data.delete(key);
    else data.set(key, value);
    notify({ key, oldValue, newValue: value });
  }
  return {
    getItem: key => data.get(key) ?? null,
    setItem(key, value) {
      if (this.full) throw new Error("存储空间不足");
      change(key, String(value));
    },
    removeItem: key => change(key, null),
  };
}

function browser(t) {
  const server = new Server(), local = new Map(), tabs = [], queue = [];
  t.after(() => assert.deepEqual(server.unexpected, []));

  // 写入立即可见，storage 事件稍后只发给其他页面。可在两者之间点击旧卡片。
  async function deliver() {
    await tick();
    while (queue.length) {
      await queue.shift()();
      await tick();
    }
  }

  async function open({ session = new Map(), full = false } = {}) {
    const nodes = {};
    for (const [, tag, id] of html.matchAll(/<([^<>]*?\bid="([^"]+)"[^<>]*)>/g)) {
      nodes[id] = { ...events(), dataset: {}, style: {}, clientWidth: 800, scrollWidth: 800,
        hidden: /\bhidden\b/.test(tag), required: /\brequired\b/.test(tag), disabled: false,
        checked: false, value: "", innerHTML: "", textContent: "", querySelectorAll: () => [],
        classList: { add() {}, remove() {}, toggle() {} } };
    }
    nodes.agent.value = nodes.computer.value = "auto";
    nodes.computer.options = [{ value: "auto" }, { value: helper.id }];
    const document = { ...events(), getElementById: id => nodes[id] };
    const timers = [];
    // 兼容 web.html 里的静态按钮和 app.js 重画的卡片。点击时读取画面绑定的编号。
    function delegated(markup, attribute) {
      const tag = markup.match(new RegExp('<button [^>]*' + attribute + '[^>]*>'))?.[0];
      assert.ok(tag && !/\bdisabled\b/.test(tag), "找不到可用按钮 " + attribute);
      const dataset = Object.fromEntries([...tag.matchAll(/data-(\w+)="([^"]*)"/g)].map(([, k, v]) => [k, v]));
      const target = { closest: () => target, dataset };
      return document.emit("click", { target });
    }
    const tab = { ...events(), nodes, document, navigator: {}, location: { hash: "" }, TextEncoder,
      sessionStorage: storage(session), fetch: server.fetch.bind(server), confirm: () => true,
      ResizeObserver: class { observe() {} }, setTimeout() {}, clearTimeout() {},
      setInterval(fn) { timers.push(fn); },
      crypto: { subtle: { async digest(algorithm, bytes) {
        const result = createHash(algorithm).update(bytes).digest();
        if (tab.delayDigest) await tab.delayDigest.wait;
        return result.buffer.slice(result.byteOffset, result.byteOffset + result.byteLength);
      } } },
      async poll() {
        for (const fn of timers) await fn();
        await tick();
      },
      click(id) {
        if (id !== "fsubmit") {
          assert.equal(nodes.pend.hidden, false, "待确认卡片不可见");
          if (nodes.pend.innerHTML) return delegated(nodes.pend.innerHTML, 'id="' + id + '"');
        }
        const target = nodes[id];
        assert.ok(!target.hidden && !target.disabled, id + " 不可点击");
        if (id === "fsubmit") {
          if (nodes.prompt.required && !nodes.prompt.value) return;
          return nodes.f.emit("submit", { preventDefault() {} });
        }
        return target.click();
      },
      action(act) { return delegated(nodes.right.innerHTML, 'data-act="' + act + '"'); },
      notice() { return nodes.pend.innerHTML || nodes.pendMsg.textContent; },
    };
    for (const el of Object.values(nodes)) el.click = () => el.emit("click", { target: el });
    tab.window = tab;
    tab.localStorage = storage(local, event => {
      for (const other of tabs) if (other !== tab)
        queue.push(() => other.emit("storage", { ...event, storageArea: other.localStorage }));
    });
    tab.localStorage.full = full;
    tabs.push(tab);
    runInNewContext(app, tab, { filename: "app.js" });
    await tick();
    assert.ok(nodes.jobs.innerHTML, "任务列表未加载");
    assert.ok(nodes.right.innerHTML, "首次渲染失败");
    return tab;
  }
  return { server, local, open, deliver };
}

async function confirmedElsewhere(t, edit = false) {
  const { open, server, deliver } = browser(t);
  const a = await open(), b = await open();
  a.nodes.prompt.value = "检查示例项目";
  a.nodes.review.checked = true;
  a.nodes.project.value = "demo";
  await a.click("fsubmit");
  await deliver();
  assert.equal(server.dispatches.length, 1);
  assert.ok(a.nodes.ferr.textContent || a.notice().includes("回执不明"));
  if (edit) a.nodes.prompt.value = "新写的活";
  await b.click("pendCheck");
  assert.deepEqual(server.confirms, server.dispatches);
  assert.equal(server.records.get(server.confirms[0]).state, "sent");
  await deliver();
  await a.poll();
  return { a, server };
}

regression("P0-1 A 另一页确认已派后清表单、旧错误，再点不会重派", async t => {
  const { a, server } = await confirmedElsewhere(t);
  const n = a.nodes;
  const before = { prompt: n.prompt.value, review: n.review.checked, project: n.project.value,
    error: n.ferr.textContent, pending: !n.pend.hidden };
  await a.click("fsubmit");
  assert.deepEqual({ ...before, ids: new Set(server.dispatches).size },
    { prompt: "", review: false, project: "", error: "", pending: false, ids: 1 });
});

test("对照 A 另一页确认已派时保留新编辑的内容", async t => {
  const { a } = await confirmedElsewhere(t, true);
  assert.equal(a.nodes.prompt.value, "新写的活");
});

regression("P0-1 B 两页同时提交同一个活只用一个编号", async t => {
  const { open, server, deliver } = browser(t);
  const a = await open(), b = await open();
  a.nodes.prompt.value = b.nodes.prompt.value = "整理示例";
  // 不要求两页都进入摘要计算，允许修复后在更早的位置互斥。
  b.delayDigest = gate();
  const first = a.click("fsubmit"), second = b.click("fsubmit");
  await deliver();
  b.delayDigest.release();
  await Promise.all([first, second]);
  await deliver();
  assert.equal(new Set(server.dispatches).size, 1, "派活使用的不同编号数");
  assert.equal([...server.records.values()].filter(r => r.job).length, 1);
});

const r1 = "web-first", r2 = "web-second";
test("对照 浏览器无记录时能从后台找回待确认任务", async t => {
  const { server, open } = browser(t);
  server.records.set(r1, { job: { id: "job-first", request: { prompt: "整理示例" } } });
  const a = await open();
  assert.equal(a.nodes.fsubmit.hidden, true);
  await a.click("pendCheck");
  await a.poll();
  assert.deepEqual(server.confirms, [r1]);
  assert.equal(a.nodes.pend.hidden, true);
  assert.equal(a.nodes.fsubmit.hidden, false);
});

// 新接口的可选扩展，旧版后台只返回普通 409。
regression("P0-1 后台返回 409 和原编号时，直接确认原编号", async t => {
  const { open, server } = browser(t);
  const a = await open();
  // 首次轮询后，其他浏览器在后台登记了相同任务。
  server.pendingId = r1;
  server.records.set(r1, { job: { id: "job-first", request: { prompt: "整理示例" } } });
  a.nodes.prompt.value = "整理示例";
  await a.click("fsubmit");
  assert.equal(server.dispatches.length, 1);
  await a.click("pendCheck");
  await tick();
  assert.deepEqual(server.confirms, [r1]);
});

async function conflictCard(t) {
  const { open, server, local, deliver } = browser(t);
  local.set(pending, JSON.stringify({ [r1]: { h: "a" }, [r2]: { h: "b" } }));
  server.records.set(r1, { outcome: "conflict" });
  server.records.set(r2, {});
  const a = await open(), b = await open();
  await a.click("pendCheck");
  await tick(); // 等确认触发的刷新完成，避免刷新恰好在另一个页面放弃后换掉卡片
  assert.deepEqual(server.confirms, [r1]);
  assert.ok(a.notice().includes(conflict));
  await b.click("fdiscard");
  assert.ok(a.notice().includes(conflict), "点击前仍应看到原卡片");
  assert.deepEqual(server.abandons, [r1]);
  return { a, server, deliver };
}

regression("P0-1 C 通知到达前点击旧冲突卡片不能放弃下一项", async t => {
  const { a, server } = await conflictCard(t);
  await a.click("fdiscard");
  assert.deepEqual(server.unconfirmed(), [r2]);
  assert.ok(server.abandons.every(id => id === r1));
});

regression("P0-1 C 通知和轮询后下一项不沿用旧冲突提示", async t => {
  const { a, deliver } = await conflictCard(t);
  await deliver();
  await a.poll();
  assert.equal(a.nodes.pend.hidden, false);
  assert.ok(!a.notice().includes(conflict), a.notice());
});

regression("P2 迁移写入失败时两份旧记录均可恢复", async t => {
  const { local, open } = browser(t);
  const session = new Map();
  local.set(legacy, JSON.stringify({ id: r1, h: "a" }));
  session.set(legacy, JSON.stringify({ id: r2, h: "b" }));
  await open({ session, full: true });
  const saved = JSON.parse(local.get(pending) || "{}");
  for (const store of [local, session]) {
    if (!store.has(legacy)) continue;
    const { id, h } = JSON.parse(store.get(legacy));
    saved[id] = { h };
  }
  assert.deepEqual(saved, { [r1]: { h: "a" }, [r2]: { h: "b" } });
});

regression("P2 本地旧记录损坏不妨碍迁移会话记录", async t => {
  const { local, open } = browser(t);
  local.set(legacy, "{");
  const session = new Map([[legacy, JSON.stringify({ id: r2, h: "b" })]]);
  await open({ session });
  assert.equal(JSON.parse(local.get(pending) || "{}")[r2]?.h, "b");
});

regression("P2 试跑的迟到回复不能覆盖新邀请", async t => {
  const { server, open } = browser(t);
  server.pair = { active: true, sid: "A", paired: helper, attempt: 1, test: { status: "failed", agent: "codex" } };
  server.delayTest = gate();
  const a = await open();
  const late = a.action("retest");
  await tick();
  assert.equal(server.pair.attempt, 2);
  await a.action("cancel");
  await a.action("start");
  const showsNew = () => a.nodes.right.innerHTML.includes("新邀请 B");
  assert.ok(showsNew(), "未进入新邀请");
  server.delayTest.release();
  await late;
  assert.ok(showsNew(), "迟到的试跑回复把新邀请替换掉了");
});

function saving(i, error = "") {
  return { id: "job-" + i, status: "saving", error, created: new Date(), computer_id: "local",
    request: { prompt: "保存第" + i + "项", agent: "codex" },
    warning: "结果尚未保存，正在自动重试。请检查磁盘空间和写入权限，不要重启或重新派活。 部分文件未更新" };
}

regression("P2 最近的活保留全部 21 个保存中的任务", async t => {
  const { server, open } = browser(t);
  server.jobs = Array.from({ length: 21 }, (_, i) => saving(i + 1));
  const a = await open();
  for (const { request } of server.jobs)
    assert.ok(a.nodes.jobs.innerHTML.includes(request.prompt), "未显示 " + request.prompt);
});

for (const error of ["执行失败", "被取消"]) {
  regression("P2 保存中仍显示" + error + "和原执行警告", async t => {
    const { server, open } = browser(t);
    server.jobs = [saving(1, error)];
    const a = await open();
    const card = a.nodes.jobs.innerHTML.replace(/<details\b[\s\S]*?<\/details>/g, "");
    assert.match(card, /保存/);
    assert.match(card, error === "被取消" ? /取消/ : /失败/);
    assert.doesNotMatch(card, /data-act="cancelJob"/);
    assert.deepEqual({ success: /做完了|已完成|执行成功/.test(card), warning: card.includes("部分文件未更新") },
      { success: false, warning: true });
  });
}
