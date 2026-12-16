// node scripts/test-web.mjs（通过 Python 和 Go 生成与演示页相同的首页状态）
// 第十三轮回归。标「原版预期失败」的用例在 bd83c16 应当变红，修好后全部应通过。
// 不用 todo 或跳过，失败时保留非零退出码。只跑内存里的网页，不连接真实后台。
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import test from "node:test";
import { setImmediate as tick } from "node:timers/promises";
import { runInNewContext } from "node:vm";

const read = name => readFileSync(new URL("../hivelan/" + name, import.meta.url), "utf8");
const app = read("app.js"), html = read("web.html");
const scenes = JSON.parse(execFileSync("python3", [fileURLToPath(new URL("../design/demo/states.py", import.meta.url)), "--fixtures"]));
const action = name => scenes[name].status.next_action;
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
  status = { install_id: "demo-install" };
  issued = 0;
  leaves = [];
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
          next_action: this.unconfirmed().length
            ? { ...action("17-pending"), target: this.unconfirmed()[0] }
            : this.pair.active && !this.pair.hidden
              ? { ...action("01-invite"), target: this.pair.paired?.id } : action("08-workers-1"),
          unconfirmed: this.unconfirmed(), ...this.status });
      case "POST /api/helpers/remove":
      case "POST /api/unpair":
      case "POST /api/unpair/legacy":
      case "POST /api/invite/cancel":
        this.leaves.push({ path, body: q });
        return reply({ ok: true });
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
        this.status.next_action = { kind: "resume", button: "继续设置" };
        this.pair.hidden = true; // 已配对的邀请收起后仍在
        return reply({ ok: true });
      case "POST /api/pair/new":
        if (q.sid !== (this.pair.sid || "")) break;
        this.status.next_action = { kind: "setup" };
        this.pair = { active: true, sid: "B", target_id: q.target_id, say: "新邀请 B", expires: new Date(Date.now() + 1800000) };
        return reply(this.pair);
      case "POST /api/requests/new":
        if (q.prefix !== "web") break;
        return reply({ request_id: "web-demo-" + ++this.issued, install_id: this.status.install_id });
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
      if (!q.install_id || q.install_id !== this.status.install_id) {
        this.unexpected.push("缺安装身份");
        return reply({}, 409);
      }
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
  // 老版本 Node 没有 Web Locks，测试只用同一把排他锁。
  let released = Promise.resolve();
  const locks = globalThis.navigator?.locks || {
    request(name, fn) {
      assert.equal(name, pending);
      const result = released.then(fn);
      released = result.catch(() => {});
      return result;
    },
  };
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
        focus() { document.activeElement = this; }, contains(node) { return node === this; }, // 测试节点没有子树
        classList: { add() {}, remove() {}, toggle() {} } };
    }
    nodes.agent.value = nodes.computer.value = "auto";
    nodes.computer.options = [{ value: "auto" }, { value: helper.id }];
    const document = { ...events(), activeElement: null, getElementById: id => nodes[id] };
    const timers = [];
    // 兼容 web.html 里的静态按钮和 app.js 重画的卡片。点击时读取画面绑定的编号。
    function delegated(markup, attribute) {
      const tag = markup.match(new RegExp('<button [^>]*' + attribute + '[^>]*>'))?.[0];
      assert.ok(tag && !/\bdisabled\b/.test(tag), "找不到可用按钮 " + attribute);
      const dataset = Object.fromEntries([...tag.matchAll(/data-(\w+)="([^"]*)"/g)].map(([, k, v]) => [k, v]));
      const target = { closest: () => target, dataset };
      return document.emit("click", { target });
    }
    const tab = { ...events(), nodes, document, navigator: { locks }, location: { hash: "" }, TextEncoder,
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
      action(act, panel = "right") { return delegated(nodes[panel].innerHTML, 'data-act="' + act + '"'); },
      notice() { return nodes.pend.innerHTML || nodes.pendMsg.textContent; },
    };
    for (const el of Object.values(nodes)) el.click = () => el.emit("click", { target: el });
    tab.window = tab;
    tab.matchMedia = () => ({ matches: true, addEventListener() {}, removeEventListener() {} }); // 测试里当作"减少动画"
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

test("7、8 台帮手的第二圈紧邻第一圈两格，8 台时中心对称", async t => {
  const tab = await browser(t).open();
  for (const count of [7, 8]) {
    const points = tab.hiveLayout(count, 640, false);
    const first = points.slice(1, 7), outer = points.slice(7);
    assert.equal(outer.length, count - 6);
    assert.ok(outer.some(([x, y]) => x > 0 && y < 0));
    for (const [x, y] of outer) {
      // 还原画面纵横比，以蜂王到第一圈的中心距为相邻距离上限。
      const adjacent = first.filter(([u, v]) =>
        Math.hypot(x - u, (y - v) * 2 / Math.sqrt(3)) <= first[0][0]);
      assert.equal(adjacent.length, 2);
    }
    if (count === 8) {
      assert.equal(outer[0][0], -outer[1][0]);
      assert.equal(outer[0][1], -outer[1][1]);
    }
  }
});

test("宽屏单台帮手与蜂王的左右外边界关于容器中线对称", async t => {
  const { nodes } = await browser(t).open();
  const slots = [...nodes.cells.innerHTML.matchAll(/left:calc\(50% \+ ([-\d.]+)px\);top:[^;]+;width:([\d.]+)px/g)];
  assert.equal(slots.length, 2);
  const left = Number(slots[0][1]), right = Number(slots[1][1]) + Number(slots[1][2]);
  assert.ok(Math.abs(left + right) < .01);
});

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
  a.nodes.prompt.value = "保留这份草稿";
  await a.click("pendCheck");
  await a.poll();
  assert.deepEqual(server.confirms, [r1]);
  assert.equal(a.nodes.fsubmit.hidden, true);
  await a.nodes.f.emit("submit", { preventDefault() {} });
  assert.deepEqual(server.dispatches, []);
  await a.action("newTask", "pend");
  assert.equal(a.nodes.prompt.value, "保留这份草稿");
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

test("409 替换临时编号，重新打开后只确认原编号", async t => {
  const { open, server, local } = browser(t);
  const a = await open();
  server.pendingId = r1;
  a.nodes.prompt.value = "整理示例";
  await a.click("fsubmit");
  assert.deepEqual(Object.keys(JSON.parse(local.get(pending))), [r1]);
  const b = await open();
  await b.click("pendCheck");
  await tick();
  assert.deepEqual(server.confirms, [r1]);
  assert.equal(server.dispatches.length, 1);
  assert.deepEqual(JSON.parse(local.get(pending)), {});
});

async function conflictCard(t) {
  const { open, server, local, deliver } = browser(t);
  local.set(pending, JSON.stringify({ [r1]: { h: "a", install_id: "demo-install" }, [r2]: { h: "b", install_id: "demo-install" } }));
  server.records.set(r1, { outcome: "conflict" });
  server.records.set(r2, {});
  const a = await open(), b = await open();
  await a.click("pendCheck");
  await tick(); // 等确认触发的刷新完成，避免刷新恰好在另一个页面放弃后换掉卡片
  assert.deepEqual(server.confirms, [r1]);
  assert.ok(a.notice().includes(conflict));
  assert.match(a.notice(), /我已核对，结束确认/);
  assert.doesNotMatch(a.notice(), /data-confirm|放弃确认/);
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

function saving(i, execution_status = "done", error = "") {
  return { id: "job-" + i, status: "saving", execution_status, error, created: new Date(), computer_id: "local",
    request: { prompt: "保存第" + i + "项", agent: "codex" },
    warning: "部分文件未更新", save_warning: "结果尚未保存，正在自动重试。" };
}

regression("P2 最近的活保留全部 21 个保存中的任务", async t => {
  const { server, open } = browser(t);
  server.jobs = Array.from({ length: 21 }, (_, i) => saving(i + 1));
  const a = await open();
  for (const { request } of server.jobs)
    assert.ok(a.nodes.jobs.innerHTML.includes(request.prompt), "未显示 " + request.prompt);
});

for (const [status, label, error] of [
  ["done", "完成", ""], ["failed", "失败", ""], ["canceled", "已取消", "用户中止"],
]) {
  regression("P2 保存中仍显示" + label + "并区分两类警告", async t => {
    const { server, open } = browser(t);
    server.jobs = [saving(1, status, error)];
    const a = await open();
    const card = a.nodes.jobs.innerHTML.replace(/<details\b[\s\S]*?<\/details>/g, "");
    assert.ok(card.includes('class="st st-' + status + '">' + label + '</span>'));
    assert.match(card, /<div class="err">[^<]*部分文件未更新<\/div>/);
    assert.match(card, /<div class="hint">[^<]*结果尚未保存，正在自动重试。<\/div>/);
    assert.doesNotMatch(card, /data-act="cancelJob"/);
  });
}

test("旧后台没有执行状态时保留保存提示和失败原因", async t => {
  const { server, open } = browser(t);
  server.jobs = [saving(1, "", "执行失败")];
  delete server.jobs[0].save_warning;
  const a = await open();
  assert.match(a.nodes.jobs.innerHTML, /正在保存结果：执行失败/);
  assert.match(a.nodes.jobs.innerHTML, /请勿重派/);
});

for (const source of ["status", "pair"]) {
  for (const flag of ["verify", "revoked", "unknown", "needs_upgrade"]) {
    test(source + " 的 " + flag + " 优先于历史试跑成功", async t => {
      const { open, server } = browser(t);
      server.status.next_action = flag === "unknown"
        ? { kind: "checkPair", title: "暂时核对不了", button: "重新检查" }
        : flag === "needs_upgrade" ? { kind: "upgrade", title: "请在「工人机 A」上把 HiveLAN 升级到最新版。", button: "复制升级指令" }
        : { kind: "reconnect", target: helper.id, button: "重新连接工人机 A" };
      const binding = flag === "needs_upgrade" ? { bind: "ok", needs_upgrade: true } : { bind: flag };
      server.status.computers = [{ ...helper, bind: "ok", ...(source === "status" ? binding : {}) }];
      server.pair = { active: true, sid: "A", paired: helper, test: { status: "ok" },
        ...(source === "pair" ? binding : {}) };
      const a = await open();
      const view = a.nodes.right.innerHTML;
      assert.doesNotMatch(view, /已加入蜂巢/);
      if (flag === "unknown") {
        assert.match(view, /暂时核对不了/);
        assert.doesNotMatch(view, /重新连接/);
      } else if (flag === "needs_upgrade") {
        assert.match(view, /工人机 A.*升级到最新版/);
      } else {
        assert.equal(view.match(/<button/g)?.length, 1);
        await a.action("reconnect");
        assert.equal(server.pair.target_id, helper.id);
        assert.match(a.nodes.right.innerHTML, /新邀请 B/);
      }
    });
  }
}

test("没有引导时也能从名单直接重新邀请", async t => {
  const { open, server } = browser(t);
  server.status.computers = [{ ...helper, member: false, bind: "revoked" }];
  server.status.next_action = { kind: "reconnect", target: helper.id, button: "重新连接工人机 A" };
  const a = await open();
  await a.action("reconnect");
  assert.equal(server.pair.target_id, helper.id);
  assert.match(a.nodes.right.innerHTML, /新邀请 B/);
});

const bound = { role: "helper", main_id: "main", bound_sid: "bound", bind: "ok" };
const invite = { invite_main_id: "candidate", invite_sid: "invite" };

test("帮手区分待确认、已绑定、无法核对和失效", async t => {
  const { open, server } = browser(t);
  server.status = { ...bound, pair_pending: true };
  const a = await open();
  assert.match(a.nodes.right.innerHTML, /等指挥电脑确认/);
  server.status.pair_pending = false;
  await a.poll();
  assert.match(a.nodes.right.innerHTML, /这台是帮手电脑/);
  for (const bind of ["unknown", "revoked", "verify"]) {
    server.status.bind = bind;
    await a.poll();
    assert.match(a.nodes.right.innerHTML, bind === "unknown" ? /核对不了/ : /重新连接/);
    assert.doesNotMatch(a.nodes.right.innerHTML, /这台是帮手电脑/);
  }
});

test("解除中优先于旧负载和等待配对，不能重复解除", async t => {
  const { open, server } = browser(t);
  for (const state of [{ bind: "unpairing" }, { unpairing: true }]) {
    server.status = { ...bound, ...state, awaiting: true,
      computers: [{ ...helper, self: true, info: { running: 2, cpus: 4 } }] };
    const a = await open();
    assert.match(a.nodes.right.innerHTML, /正在解除，稍等/);
    assert.doesNotMatch(a.nodes.cells.innerHTML + a.nodes.fleet.innerHTML, /正在干/);
    assert.doesNotMatch(a.nodes.groupList.innerHTML, /<button/);
  }
});

test("收到替换邀请时优先等确认，旧配对有无编号都不提示清理或派活", async t => {
  const { open, server } = browser(t);
  for (const sid of ["bound", ""]) {
    server.status = { ...bound, bound_sid: sid, bind: sid ? "ok" : "verify",
      invite_main_id: bound.main_id, invite_sid: "new", awaiting: true };
    const a = await open();
    assert.match(a.nodes.right.innerHTML, /已收到新邀请，回指挥电脑等待确认/);
    assert.doesNotMatch(a.nodes.right.innerHTML + a.nodes.groupList.innerHTML, /直接对 AI|清理旧配对|解除配对|✓/);
  }
});

test("有候选邀请时解除现有配对核对两份编号", async t => {
  const { open, server } = browser(t);
  server.status = { ...bound, ...invite };
  const a = await open();
  await a.action("unpair", "groupList");
  assert.deepEqual(server.leaves, [{ path: "/api/unpair", body: { main_id: "main", sid: "bound", ...invite } }]);
});

for (const panel of ["right", "groupList"]) {
  test(panel + " 未绑定时只取消候选邀请", async t => {
    const { open, server } = browser(t);
    server.status = { role: "helper", bind: "unbound", awaiting: true, ...invite };
    const a = await open();
    assert.match(a.nodes.right.innerHTML, /等指挥电脑来配对/);
    await a.action("cancelInvite", panel);
    assert.deepEqual(server.leaves, [{ path: "/api/invite/cancel", body: { main_id: "candidate", sid: "invite" } }]);
  });
}

test("正在解除时已暂停接活，重新检查只读取状态", async t => {
  const { open, server } = browser(t);
  const a = await open();
  server.status = { role: "helper", main_id: helper.id, bind: "unpairing", unpairing: true, computers: [helper] };
  await a.poll();
  assert.doesNotMatch(a.nodes.right.innerHTML, /直接对 AI|清理旧配对|✓/);
  assert.match(a.nodes.right.innerHTML, /已暂停接活，请检查磁盘空间/);
  server.status = { role: "helper", bind: "unbound" };
  await a.action("checkPair");
  assert.match(a.nodes.right.innerHTML, /还没加入/);
  assert.deepEqual(server.leaves, []);
});

for (const panel of ["right", "groupList"]) {
  test(panel + " 无编号旧配对核对指挥电脑后走专用清理接口", async t => {
    const { open, server } = browser(t);
    server.status = { ...bound, bound_sid: "", bind: "verify", ...invite };
    const a = await open();
    assert.doesNotMatch(a.nodes.right.innerHTML, /直接对 AI|✓/);
    a.confirm = message => { assert.match(message, /主力机/); return false; };
    await a.action("legacyUnpair", panel);
    assert.deepEqual(server.leaves, []);
    a.confirm = () => true;
    await a.action("legacyUnpair", panel);
    assert.deepEqual(server.leaves, [{ path: "/api/unpair/legacy", body: { main_id: "main", sid: "", ...invite } }]);
  });
}

test("旧设置恢复后展示互派暂停，重新同步后恢复正常", async t => {
  const { open, server } = browser(t);
  server.status = { ...bound, mesh_paused: true };
  const a = await open();
  assert.match(a.nodes.right.innerHTML, /互派已暂停.*指挥电脑上线/);
  assert.doesNotMatch(a.nodes.right.innerHTML, /直接对 AI|✓/);
  server.status.mesh_paused = false;
  await a.action("checkPair");
  assert.match(a.nodes.right.innerHTML, /这台是帮手电脑/);
});

test("旧帮手确认关闭仍提示升级，关闭未确认时不承诺时限", async t => {
  const { open, server } = browser(t);
  server.status = { mesh: true, group_pending: 0, mesh_upgrade: 1 };
  const a = await open();
  await a.nodes.advBtn.click();
  const notice = () => a.nodes.advSheet.innerHTML;
  assert.match(notice(), /旧版帮手无法参与互派.*升级/);
  assert.doesNotMatch(notice(), /已同步到所有帮手/);
  server.status = { mesh: false, group_pending: 1, mesh_upgrade: 1 };
  await a.poll();
  assert.match(notice(), /升级.*未确认关闭/);
  assert.doesNotMatch(notice(), /24 小时|已同步到所有帮手/);
  server.status = { mesh: true, group_pending: 0, mesh_upgrade: 0 };
  await a.poll();
  assert.match(notice(), /已同步到所有帮手/);
});

test("已确认关闭的旧帮手不挡住添加电脑，升级提醒保留在互派设置", async t => {
  const { open, server } = browser(t);
  Object.assign(server.status, { mesh: false, group_pending: 0, mesh_upgrade: 1,
    computers: [{ ...helper, bind: "ok", needs_upgrade: true }] });
  const a = await open();
  assert.match(a.nodes.right.innerHTML, /data-act="start"/);
  await a.nodes.advBtn.click();
  assert.match(a.nodes.advSheet.innerHTML, /请先升级/);
});

test("多个待确认只呈现后台指定的一条，其余合计，确认后切换编号", async t => {
  const { server, open } = browser(t);
  server.records.set(r1, {});
  server.records.set(r2, {});
  server.status.next_action = { kind: "confirm", title: "先核对上一个活", button: "帮我确认", target: r2 };
  const a = await open();
  assert.equal(a.nodes.pend.innerHTML.match(/data-confirm=/g).length, 1);
  assert.match(a.nodes.pend.innerHTML, /另有 1 个待确认/);
  assert.match(a.nodes.pend.innerHTML, /先核对上一个活/);
  assert.equal(a.nodes.right.hidden, true);
  await a.click("pendCheck");
  await a.poll();
  assert.deepEqual(server.confirms, [r2]);
  assert.match(a.nodes.pend.innerHTML, /data-confirm="web-first"/);
  assert.doesNotMatch(a.nodes.pend.innerHTML, /另有/);
});

test("恢复接活只在帮手本机提交，指挥电脑给出操作位置", async t => {
  const { server, open } = browser(t);
  server.status = scenes["23-paused"].status;
  const a = await open();
  assert.equal(a.nodes.manual.hidden, true);
  assert.match(a.nodes.right.innerHTML, /请在帮手电脑上恢复接活[\s\S]*重新检查/);
  await a.action("paused");
  server.status = { ...bound, paused: true, next_action: { kind: "unpause", button: "恢复接活" } };
  await a.poll();
  const fetch = a.fetch;
  let submitted;
  a.fetch = async (url, opt) => {
    if (url !== "/api/pause") return fetch(url, opt);
    submitted = JSON.parse(opt.body);
    return reply({ ok: true });
  };
  await a.action("unpause");
  assert.deepEqual(submitted, { paused: false });
});

test("移除帮手带上页面看到的换绑编号", async t => {
  const { open, server } = browser(t);
  server.status = { helpers: [{ ...helper, sid: "old" }], computers: [{ ...helper, candidate_sid: "new" }] };
  const a = await open();
  await a.action("removeHelper", "groupList");
  assert.deepEqual(server.leaves, [{ path: "/api/helpers/remove", body: { id: helper.id, sid: "old", candidate_sid: "new" } }]);
});

// 第十三轮审查附录 C 的五个交错场景。
test("清存储后确认", async t => {
  const { open, server, local } = browser(t), a = await open();
  a.nodes.prompt.value = "整理示例";
  await a.click("fsubmit");
  local.delete(pending);
  await a.poll();
  await a.click("pendCheck");
  await a.poll();
  await a.click("fsubmit");
  assert.equal(server.dispatches.length, 1);
});

test("确认后放弃先回", async t => {
  const { open, server, deliver } = browser(t), a = await open(), b = await open();
  a.nodes.prompt.value = "整理示例";
  await a.click("fsubmit");
  await deliver();
  const fetch = a.fetch, g = gate();
  a.fetch = async (...x) => {
    const r = await fetch(...x);
    if (x[0].endsWith("/confirm")) await g.wait;
    return r;
  };
  const confirmation = a.click("pendCheck");
  await tick();
  await b.click("fdiscard");
  await deliver();
  g.release();
  await confirmation;
  await a.poll();
  await a.click("fsubmit");
  assert.equal(server.dispatches.length, 1);
});

test("409 正文中断", async t => {
  const { open, server, deliver } = browser(t), a = await open(), b = await open();
  server.pendingId = r1;
  const fetch = a.fetch;
  a.fetch = async (...x) => {
    const r = await fetch(...x);
    if (r.status === 409) r.json = async () => { throw Error("正文中断"); };
    return r;
  };
  a.nodes.prompt.value = b.nodes.prompt.value = "整理示例";
  await a.click("fsubmit");
  await deliver();
  assert.doesNotMatch(b.nodes.ferr.textContent, /没有派出去/);
  assert.equal(b.nodes.fsubmit.hidden, true);
});

test("正在解除", async t => {
  const a = await browser(t).open(), fetch = a.fetch;
  a.fetch = async (...x) => x[0] === "/api/status"
    ? reply({ role: "helper", net: { state: "running" }, main_id: helper.id,
      bind: "unpairing", unpairing: true, computers: [helper] }) : fetch(...x);
  await a.poll();
  assert.doesNotMatch(a.nodes.right.innerHTML, /直接对 AI/);
});

test("等待期间配额耗尽", async t => {
  const { open, server } = browser(t), a = await open();
  a.nodes.prompt.value = "整理示例";
  await a.click("fsubmit");
  a.localStorage.full = true;
  await a.click("pendCheck");
  await a.poll();
  assert.equal(server.records.get(server.dispatches[0]).state, "sent");
  assert.equal(a.nodes.prompt.value, "");
  assert.equal(a.nodes.pend.hidden, true);
  assert.match(a.nodes.ferr.textContent, /同步/);
});

for (const status of ["wrong", "failed", "saving"]) {
  test("试跑带警告仍能刷新 " + status, async t => {
    const { open, server } = browser(t);
    const a = await open();
    server.pair = { active: true, sid: "A", paired: helper, attempt: 1,
      test: { status, agent: "codex", warning: "执行提示",
        ...(status === "saving" ? { save_warning: "正在重试保存", execution_status: "failed" } : {}) } };
    await a.poll();
    const panel = a.nodes.right.innerHTML;
    assert.match(panel, /执行提示/);
    if (status === "saving") {
      assert.match(panel, /正在重试保存/);
      assert.match(panel, /失败/);
      assert.doesNotMatch(panel, /data-act="retest"/);
    } else assert.match(panel, /data-act="retest"/);
  });
}

for (const install_id of [undefined, "previous-install"]) {
  test(install_id ? "重装后只核对旧编号" : "旧记录没有安装身份时只核对", async t => {
    const { open, server, local } = browser(t);
    local.set(pending, JSON.stringify({ [r1]: { install_id, h: "demo" } }));
    const a = await open();
    assert.match(a.notice(), /最近的活/);
    assert.doesNotMatch(a.notice(), /data-confirm/);
    await a.click("dismiss");
    assert.deepEqual(server.confirms, []);
    assert.deepEqual(server.abandons, []);
    assert.deepEqual(JSON.parse(local.get(pending)), {});
  });
}

test("取号与保存早于派活，409 正文中断后通过临时编号认领原任务", async t => {
  const { open, server, local } = browser(t);
  const a = await open(), fetch = a.fetch;
  server.pendingId = r1;
  let saved;
  a.fetch = async (url, opt) => {
    if (url === "/api/dispatch") {
      const { request_id } = JSON.parse(opt.body);
      saved = JSON.parse(local.get(pending))[request_id];
      const response = await fetch(url, opt);
      response.json = async () => { throw Error("正文中断"); };
      return response;
    }
    if (url.endsWith("/confirm")) {
      assert.equal(url, "/api/requests/" + server.dispatches[0] + "/confirm");
      assert.equal(JSON.parse(opt.body).install_id, server.status.install_id);
      server.records.get(r1).state = "sent";
      return reply({ state: "sent", pending_request_id: r1 });
    }
    return fetch(url, opt);
  };
  a.nodes.prompt.value = "整理示例";
  await a.click("fsubmit");
  assert.equal(saved.install_id, server.status.install_id);
  assert.ok(saved.h);
  server.records.set(r1, {});
  await a.poll();
  await a.click("pendCheck");
  await a.poll();
  assert.equal(a.nodes.prompt.value, "");
  assert.equal(a.nodes.pend.hidden, true);
  assert.deepEqual(JSON.parse(local.get(pending)), {});
  assert.equal(server.dispatches.length, 1);
});

test("放弃接口返回已派时清理原表单", async t => {
  const { open, server } = browser(t);
  const a = await open(), fetch = a.fetch;
  a.nodes.prompt.value = "整理示例";
  await a.click("fsubmit");
  a.fetch = async (url, opt) => url.endsWith("/abandon") ? reply({ ok: true, state: "sent" }) : fetch(url, opt);
  await a.click("fdiscard");
  await a.click("fsubmit");
  assert.equal(a.nodes.prompt.value, "");
  assert.equal(server.dispatches.length, 1);
});

test("明确拒收后保留表单，再点派出去自动取新号", async t => {
  const { open, server, local } = browser(t);
  const a = await open(), fetch = a.fetch;
  const ids = [];
  a.fetch = async (url, opt) => {
    if (url !== "/api/dispatch") return fetch(url, opt);
    const { request_id, prompt } = JSON.parse(opt.body);
    assert.equal(prompt, "检查示例");
    ids.push(request_id);
    if (ids.length === 1) return reply({ error: "正忙（已有 2 个活）", state: "not_sent", request_id }, 409);
    return reply({ id: "job-demo", request_id });
  };
  a.nodes.prompt.value = "检查示例";
  await a.click("fsubmit");
  assert.equal(a.nodes.ferr.textContent, "帮手正忙，等一会儿再点「派出去」");
  assert.equal(a.nodes.prompt.value, "检查示例");
  assert.deepEqual(JSON.parse(local.get(pending)), {});
  await a.poll();
  await a.click("fsubmit");
  assert.equal(new Set(ids).size, 2);
  assert.equal(server.issued, 2);
  assert.deepEqual(server.confirms, []);
  assert.equal(a.nodes.prompt.value, "");
});

test("拒收回执编号对不上时保留待确认记录", async t => {
  const { open, local } = browser(t);
  const a = await open(), fetch = a.fetch;
  a.fetch = async (url, opt) => url === "/api/dispatch"
    ? reply({ error: "正忙", state: "not_sent", request_id: "web-other" }, 409)
    : fetch(url, opt);
  a.nodes.prompt.value = "检查示例";
  await a.click("fsubmit");
  assert.equal(Object.keys(JSON.parse(local.get(pending))).length, 1);
  assert.match(a.notice(), /回执对不上/);
  assert.equal(a.nodes.fsubmit.hidden, true);
});

test("普通 409 不能清除待确认编号或通知另一页没派出", async t => {
  const { open, local, server } = browser(t);
  const a = await open(), b = await open(), fetch = a.fetch;
  a.fetch = async (url, opt) => url === "/api/dispatch"
    ? reply({ error: "正在维护" }, 409) : fetch(url, opt);
  a.nodes.prompt.value = "检查示例";
  await a.click("fsubmit");
  await b.poll();
  assert.equal(Object.keys(JSON.parse(local.get(pending))).length, 1);
  assert.doesNotMatch(b.notice(), /没有派出去/);
  assert.equal(b.nodes.fsubmit.hidden, true);
  assert.equal(server.issued, 1);
});

test("移除同号浏览器旧提醒后仍能确认这次安装的活", async t => {
  const { server, local, open } = browser(t);
  server.records.set(r1, {});
  local.set(pending, JSON.stringify({ [r1]: { h: "legacy" } }));
  const a = await open();
  await a.click("dismiss");
  for (let i = 0; i < 3; i++) {
    await a.poll();
    assert.match(a.notice(), /data-confirm="web-first"/);
  }
  assert.deepEqual(server.abandons, []);
  await a.click("pendCheck");
  assert.deepEqual(server.confirms, [r1]);
});

test("登录先于确认，登录后回到原编号", async t => {
  const { server, open } = browser(t);
  server.records.set(r1, {});
  server.status.net = { state: "needs_login", auth_url: "#" };
  const a = await open();
  assert.ok(a.nodes.pend.hidden && !a.nodes.right.hidden && a.nodes.manual.hidden);
  assert.match(a.nodes.right.innerHTML, /去登录/);
  server.status.net = { state: "running" };
  await a.poll();
  await a.click("pendCheck");
  assert.deepEqual(server.confirms, [r1]);
});

test("帮手收到新邀请，先登录再等待确认", async t => {
  const { server, open } = browser(t);
  server.status = { ...bound, awaiting: true, bound_sid: "", net: { state: "needs_login", auth_url: "#" } };
  const a = await open();
  assert.match(a.nodes.right.innerHTML, /去登录/);
  assert.doesNotMatch(a.nodes.right.innerHTML, /清理旧配对|等待确认/);
  server.status.net = { state: "running" };
  await a.poll();
  assert.match(a.nodes.right.innerHTML, /等待确认/);
});

test("一台重连不挡另一台派活，修复按钮只留在故障卡片", async t => {
  const { server, open } = browser(t);
  Object.assign(server, structuredClone(scenes["14-verify"]));
  const a = await open();
  assert.match(a.nodes.right.innerHTML, /派一个活/);
  assert.ok(!a.nodes.manual.hidden);
  await a.action("reconnect", "fleet");
  assert.equal(server.pair.target_id, "DEMO0001");
});

test("新邀请尚未发现设备时只突出复制邀请", async t => {
  const { server, open } = browser(t);
  Object.assign(server, structuredClone(scenes["01-invite"]));
  const a = await open();
  assert.match(a.nodes.right.innerHTML, /class="btn honey".*复制邀请/);
  assert.match(a.nodes.right.innerHTML, /等待加入/);
  assert.doesNotMatch(a.nodes.workerCount.textContent, /加入中/);
  assert.equal(a.nodes.cells.innerHTML.match(/class="node /g).length, 1);
});

test("重名电脑换序后下拉、卡片和移除确认仍对应同一编号", async t => {
  const { server, open } = browser(t);
  const cs = ["B", "A"].map(id => ({ ...helper, id, name: "Mac" }));
  server.status.computers = cs;
  server.status.helpers = cs;
  const a = await open();
  for (let i = 0; i < 2; i++) {
    assert.match(a.nodes.computer.innerHTML, /value="B">Mac 2/);
    assert.match(a.nodes.fleet.innerHTML, /<h4>Mac 1<span/);
    assert.match(a.nodes.groupList.innerHTML, /data-id="B".*?data-name="Mac 2"/);
    cs.reverse();
    await a.poll();
  }
  let msg;
  a.confirm = s => { msg = s; return false; };
  await a.action("removeHelper", "groupList");
  assert.match(msg, /Mac 2/);
});

test("取号时修改正文，保留新草稿且不派活", async t => {
  const { server, open } = browser(t);
  const a = await open(), fetch = a.fetch;
  a.nodes.prompt.value = "原文";
  a.fetch = async (path, opt) => {
    if (path === "/api/requests/new") a.nodes.prompt.value = "新草稿";
    return fetch(path, opt);
  };
  await a.click("fsubmit");
  assert.equal(a.nodes.prompt.value, "新草稿");
  assert.equal(a.nodes.ferr.textContent, "内容已改，还没派出");
  assert.deepEqual(server.dispatches, []);
});

test("普通 409 只有错误消息，仍保留原号且不广播未派出", async t => {
  const { open, deliver, local } = browser(t);
  const a = await open(), b = await open(), fetch = a.fetch;
  a.fetch = (path, opt) => path === "/api/dispatch" ? reply({ error: "稍后核对" }, 409) : fetch(path, opt);
  a.nodes.prompt.value = "演示";
  await a.click("fsubmit");
  await deliver();
  assert.match(b.notice(), /data-confirm="web-demo-1"/);
  assert.ok(JSON.parse(local.get(pending))["web-demo-1"]);
  assert.doesNotMatch(b.nodes.ferr.textContent, /没派出去/);
});

for (const [key, hint] of [["explicit", /antigravity/], ["records", /任务记录异常/], ["old", /升级/]]) {
  test("Go 首页接活能力 " + key, async t => {
    const { server, open } = browser(t);
    Object.assign(server, structuredClone(scenes[key]));
    const a = await open();
    assert.match(a.nodes.right.innerHTML, hint);
    assert.equal(a.nodes.manual.hidden, key !== "explicit");
    if (key !== "explicit") return;
    await a.action("dispatch");
    assert.equal(a.nodes.agent.value, "auto");
    a.nodes.prompt.value = "测试";
    await a.click("fsubmit");
    assert.equal(server.issued, 0);
    a.nodes.agent.value = "antigravity";
    server.status.install_id = "demo-install";
    await a.poll();
    await a.click("fsubmit");
    assert.equal(server.dispatches.length, 1);
  });
}

test("过期重连续邀锁定原目标，另一页移除后不能变成通用邀请", async t => {
  const { server, open } = browser(t);
  Object.assign(server, structuredClone(scenes["19-expired"]));
  server.pair.target_id = helper.id;
  const a = await open(), fetch = a.fetch, attempts = [];
  server.pair = { active: false };
  server.status = scenes["00-start"].status;
  a.fetch = (path, opt) => {
    if (path !== "/api/pair/new") return fetch(path, opt);
    const body = JSON.parse(opt.body);
    attempts.push(body);
    return body.target_id ? reply({ error: "页面过期，请刷新" }, 409) : fetch(path, opt);
  };
  await a.action("start");
  assert.deepEqual(attempts, [{ sid: "", target_id: helper.id }]);
  assert.equal(server.pair.active, false);
});

test("以后再继续只收起当前引导，另一台仍可派活", async t => {
  const { server, open } = browser(t);
  Object.assign(server, structuredClone(scenes["09-workers-2"]));
  server.pair = { active: true, hidden: true, paired: { id: "DEMO0001" } };
  const a = await open();
  assert.ok(!a.nodes.manual.hidden);
  assert.match(a.nodes.right.innerHTML, /派一个活/);
  assert.match(a.nodes.fleet.innerHTML, /data-act="resume"/);
});
