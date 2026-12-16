"""生成离线演示页、Chrome 全页截图和首屏索引。依赖 playwright、Pillow 和 Google Chrome。"""
import json
import runpy
import os
import shutil
import subprocess
import sys
from copy import deepcopy
from pathlib import Path


HERE = Path(__file__).resolve().parent
OUT = HERE.parent / "review"
SHOTS = OUT / "states"
demo = runpy.run_path(str(HERE / "make-demo.py"))
SIZES = [(1280, 900), (390, 844)]


def fleet(n):
    main = deepcopy(demo["MAIN"])
    main["info"]["display"] = "主力机"
    workers = []
    jobs = []
    for i in range(n):
        label = "工人机 " + chr(65 + i)
        busy = i % 4 == 0
        c = demo["pc"](f"DEMO{i:04}", label, "macOS", 8, 1, 16, 40,
                       demo["agents"](), hive_cpu=24 if busy else 0,
                       hive_mem=1 if busy else 0)
        # 大蜂群同时覆盖低、中、满三种有活的档位。
        if busy and n >= 13:
            c["info"]["max_jobs"] = [4, 2, 1, 2][(i // 4) % 4]
        if n >= 2 and i % 3:
            c["info"]["agents"] = demo["agents"]("yes", "yes")
            if i % 3 == 2:
                c["info"]["agents"].append(dict(name="antigravity", installed=True, allowed=True,
                                                logged_in="no" if i == 5 else "yes"))
        workers.append(c)
        if busy:
            job = deepcopy(demo["JOBS"][0])
            job.update(id=f"demo-{i}", computer_id=c["id"], computer=label)
            job["request"]["prompt"] = f"检查第 {i+1} 组测试结果，列出失败原因。"
            job["request"]["agent"] = c["info"]["agents"][i % 3]["name"]
            jobs.append(job)
    status = demo["status"]([main, *workers], workers)
    status.update(display="主力机", net={"state": "running"})
    return dict(status=status, jobs=jobs, pair={"active": False})


def inputs():
    yield "00-start", fleet(0)
    for k, name in enumerate(("invite", "connect", "login", "test", "done", "upgrade", "error"), 1):
        d = fleet(int(k >= 3))
        p = d["pair"] = dict(active=True, sid="demo", attempt=1,
                             say="请安装 HiveLAN，加入我的蜂巢。（演示邀请）")
        if k == 2:
            p["found"] = dict(name="工人机 A", auth_url="#")
        if k >= 3:
            c = d["status"]["computers"][1]
            p["paired"] = dict(id=c["id"], name="工人机 A")
            d["jobs"] = []
            if k != 4:
                c["info"].update(running=0, hive_cpu=0, hive_mem_gb=0)
            if k == 3:
                c["info"]["agents"] = demo["agents"]("no")
            else:
                p["test"] = dict(status={4: "running", 5: "ok"}.get(k, "failed"), agent="codex")
                if k >= 6:
                    p["test"]["error"] = ("请先在工人机 A 上升级 HiveLAN。" if k == 6
                                          else "帮手没有回应，请检查网络。")
        yield f"{k:02}-{name}", d
    for i, n in enumerate((1, 2, 6, 8, 13), 8):
        yield f"{i:02}-workers-{n}", fleet(n)
    for i, name in enumerate(("offline", "verify", "joining", "long", "pending", "many"), 13):
        d = fleet(2)
        s = d["status"]
        main, a, b = s["computers"]
        if name == "offline":
            b.update(online=False, info=None, name="工人机 B")
        elif name == "verify":
            b.update(member=False, bind="verify")
            s["helpers"][1]["bind"] = "verify"
        elif name == "joining":
            main.update(self=False, member=False)
            b.update(self=True, member=False)
            s.update(role="helper", main_id=main["id"], pair_pending=True, bound_sid="demo", bind="ok",
                     computers=[b, main], helpers=[], display="工人机 B", name=b["name"])
            d["jobs"] = []
            legacy = deepcopy(d)
            legacy["status"].update(pair_pending=False, bound_sid="", bind="verify")
        elif name == "long":
            for j, c in enumerate((a, b)):
                c["info"]["display"] = s["helpers"][j]["name"] = "演示组长时间运行测试专用电脑" + chr(65+j)
        elif name == "pending":
            s["install_id"] = "demo-install"
            s["unconfirmed"] = ["demo-request-001", "demo-request-002", "demo-request-003"]
        else:
            for j in range(25):
                job = deepcopy(demo["JOBS"][1])
                job.update(id=f"done-{j}", computer_id=b["id"], computer="工人机 B")
                job["request"]["prompt"] = f"复查第 {25-j} 组演示数据。"
                d["jobs"].append(job)
        yield f"{i:02}-{name}", d


    expired = fleet(0)
    expired["pair"]["expired"] = True
    yield "19-expired", expired
    yield "20-manual", fleet(1)
    yield "21-legacy", legacy

    for i, (name, kind) in enumerate((("offline-only", "offline"), ("paused", "paused"),
                                      ("resume", "resume"), ("refused", "checkPair")), 22):
        d = fleet(1)
        d["jobs"] = []
        a = d["status"]["computers"][1]
        a["info"].update(running=0, hive_cpu=0, hive_mem_gb=0)
        if kind == "offline":
            a.update(online=False, info=None, name="工人机 A")
        elif kind == "paused":
            a["info"]["paused"] = True
        else:
            d["pair"] = dict(active=True, sid="demo", paired=dict(id=a["id"], name="工人机 A"), hidden=kind == "resume")
            if kind == "resume":
                a["info"]["agents"] = demo["agents"]("no")
            else:
                a["info"]["trusts_you"] = False
                d["pair"]["test"] = dict(status="ok", agent="codex")
        yield f"{i:02}-{name}", d
    mixed = fleet(2)
    mixed["jobs"] = []
    mixed["status"]["computers"][1].update(online=False, info=None, name="工人机 A", needs_upgrade=True)
    yield "26-mixed", mixed
    for name in ("explicit", "records", "old"):
        d = fleet(1)
        info = d["status"]["computers"][1]["info"]
        info.update(running=0, hive_cpu=0, hive_mem_gb=0)
        d["jobs"] = []
        if name == "explicit":
            info["agents"] = [dict(name="antigravity", installed=True, allowed=True, logged_in="yes")]
            d["pair"] = dict(active=True, sid="demo", paired=dict(id="DEMO0000", name="工人机 A"),
                             test=dict(status="ok", agent="antigravity"))
        elif name == "records":
            info["records_ready"] = False
        else:
            info.update(grant_proto=True, request_generation="")
        yield name, d


def scenes():
    data = dict(inputs())
    for d in data.values():
        for c in d["status"]["computers"]:
            if c.get("info"):
                c["info"].setdefault("request_generation", "demo")
    go = shutil.which("go") or Path.home() / ".hivelan/go/bin/go"
    output = subprocess.check_output([go, "test", "-count=1", "-run", "^TestHomeFixtures$", "-v"],
        cwd=HERE.parents[1] / "hivelan", text=True,
        env=dict(os.environ, HIVELAN_HOME_SCENES=json.dumps(data, ensure_ascii=False)))
    result = json.loads(next(line[10:] for line in output.splitlines() if line.startswith("HOME_JSON ")))
    for key, d in data.items():
        d["status"].update(result[key])
        yield key, d


def generate(name, data):
    stub = demo["STUB"] % json.dumps(data, ensure_ascii=False)
    stub = stub.replace("window.fetch =", """
    D.pair.created = new Date().toISOString();
    D.pair.expires = new Date(Date.now() + 1800000).toISOString();
    window.fetch =""")
    if name == "20-manual":
        stub += '<script>document.getElementById("manual").open = true;</script>'
    tag = '<script src="/app.js"></script>'
    assert tag in demo["WEB"]
    path = HERE / f"demo-state-{name}.html"
    path.write_text(demo["WEB"].replace(tag, stub + "<script>\n" + demo["APP"] + "\n</script>"))
    return path


def check_layout(page, name, count):
    box = page.locator("#topo").bounding_box()
    queen = page.locator("#cells .queen").bounding_box()
    cells = page.locator("#cells .node:not(.queen)").evaluate_all(
        "nodes => nodes.map(n => n.getBoundingClientRect().toJSON())")
    assert len(cells) == count, name
    assert abs(queen["width"] - min(192, (box["width"] - 16) / 3)) < 1, name
    cx, cy = queen["x"] + queen["width"]/2, queen["y"] + queen["height"]/2
    mid = (queen["x"] + cells[0]["right"])/2 if count == 1 and box["width"] > 576 else cx
    assert abs(mid - box["x"] - box["width"]/2) <= 2, name
    stacked = count == 1 and box["width"] <= 576
    top = min(c["y"] for c in [queen, *cells])
    bottom = max(c["y"] + c["height"] for c in [queen, *cells])
    assert abs((top + bottom)/2 - box["y"] - box["height"]/2) <= 7, name
    centers = [(0, 0, queen["width"])]
    for cell in cells:
        w = cell["width"]
        assert 0 < w <= queen["width"] * .8 and abs(w - cells[0]["width"]) < 1, name
        assert abs(cell["height"] - w * 2 / 3**.5) < 1, name
        assert box["x"] <= cell["x"] and cell["x"] + w <= box["x"] + box["width"], name
        assert box["y"] <= cell["y"] and cell["bottom"] <= box["y"] + box["height"], name
        x, y = cell["x"] + w/2 - cx, cell["y"] + cell["height"]/2 - cy
        # 沿正六边形的三条边法线投影，至少有一个方向留出间隙。
        for u, v, width in centers:
            dx, dy = abs(x-u), abs(y-v)
            assert max(dx, (dx + dy * 3**.5)/2) > (w + width)/2 + 1, (name, x, y, u, v)
        centers.append((x, y, w))
    for index, ring in enumerate((centers[1:7], centers[7:])):
        if not ring:
            continue
        if index and 9 <= count <= 18:
            for x, y, _ in ring:
                assert any(abs(x + u) < 1 and abs(y - v) < 1 for u, v, _ in ring), name
        if len(ring) == 1:
            if index:
                assert ring[0][0] > 0 and ring[0][1] < 0, name
            elif stacked:
                assert abs(ring[0][0]) < 1 and ring[0][1] > 0, name
            else:
                assert ring[0][0] > 0 and abs(ring[0][1]) < 1, name
        if len(ring) == 2:
            if index:
                assert all(x * y < 0 for x, y, w in ring), name
            else:
                assert all(abs(y) < 1 for x, y, w in ring), name
        if len(ring) in (2, 3, 4, 6):
            assert abs(sum(x for x, y, w in ring)) < 1 and abs(sum(y for x, y, w in ring)) < 1, name
        # 外圈可能同时占据边中点与顶角，用六边形轴坐标判断是否同圈。
        radii = [max(abs(x) + abs(y)/3**.5, 2*abs(y)/3**.5) for x, y, w in ring]
        assert max(radii) - min(radii) < 1, name


# 等待中的步骤不需要主按钮。反向断言可发现「等待确认」误出清理入口。
EXPECTED = {
    "explicit": ("派一个活", "明确选择"),
    "records": ("重新检查", "任务记录异常"),
    "old": ("复制升级指令", "请升级"),
    "00-start": ("添加第一台帮手电脑", "准备好另一台电脑"),
    "01-invite": ("复制邀请", "等待加入"),
    "02-connect": ("在这台电脑上打开授权页", "同一个账号"),
    "03-login": ("在这台上授权", "还没登录"),
    "04-test": (None, "收到，开始干活"),
    "05-done": ("复制派活说法", "已加入蜂巢"),
    "06-upgrade": ("再试一次", "升级 HiveLAN"),
    "07-error": ("再试一次", "检查网络"),
    "14-verify": ("派一个活", "可以接活"),
    "15-joining": (None, "请在 30 分钟内打开指挥电脑"),
    "17-pending": ("帮我确认", "另有 2 个待确认"),
    "19-expired": ("重新生成邀请", "邀请过期了"),
    "20-manual": ("派出去", "要做什么"),
    "21-legacy": ("清理旧配对", "旧配对无法核对"),
    "22-offline-only": ("打开帮手电脑，等待连接", "暂时不在线"),
    "23-paused": ("重新检查", "请在帮手电脑上恢复接活"),
    "24-resume": ("继续设置", "还没设置完"),
    "25-refused": ("重新检查", "已暂停派活"),
    **{name: ("派一个活", "有帮手可以接活") for name in (
        "08-workers-1", "09-workers-2", "10-workers-6", "11-workers-8", "12-workers-13",
        "13-offline", "16-long", "18-many", "26-mixed")},
}


def check_state(page, name):
    button, hint = EXPECTED[name]
    actual = page.locator(".controls .btn:visible").all_inner_texts()
    assert actual == ([button] if button else []), (name, actual, button)
    assert hint in page.locator(".controls").inner_text(), (name, hint)
    if name == "25-refused":
        cell = page.locator(".node:not(.queen)")
        for attr in ("title", "aria-label"):
            label = cell.get_attribute(attr)
            assert "已暂停派活" in label and "闲着" not in label, label
        assert "已暂停派活" in page.locator("#fleet").inner_text()
    if name == "26-mixed":
        assert "需要升级" in page.locator("#fleet").inner_text()
    if name == "14-verify":
        assert page.locator('[data-act="reconnect"]').get_attribute("data-id") == "DEMO0001"
    if name == "15-joining":
        assert "清理旧配对" not in page.locator("#right").inner_text()
    if name == "21-legacy":
        assert "30 分钟" not in page.locator("#right").inner_text()
    if name == "01-invite":
        assert "加入中" not in page.locator("#workerCount").inner_text()
    if name in {"02-connect", "03-login", "04-test", "06-upgrade", "07-error", "15-joining"}:
        counts = page.locator("#workerCount").inner_text().replace(" ", "")
        assert "0台帮手" in counts and "1台加入中" in counts, (name, counts)
    if name in {"04-test", "06-upgrade", "07-error"}:
        expected = "正在试跑" if name == "04-test" else "试跑失败"
        assert expected in page.locator(".node:not(.queen)").get_attribute("title"), name
        assert expected in page.locator("#fleet").inner_text(), name
    if name == "12-workers-13":
        assert page.locator("#topo").evaluate("e => e.scrollWidth <= e.clientWidth")
        assert page.locator("#busyCount").inner_text() == "4 台在忙"
        labels = page.locator(".node:not(.queen)").evaluate_all("ns => ns.map(n => n.title.split(' · ')[2])")
        assert page.locator(".working").count() == 4
        assert page.locator(".working > use").evaluate_all(
            "ns => ns.map(n => n.getAttribute('href'))") == ["#mark-codex", "#mark-claude", "#mark-antigravity", "#mark-codex"]
        assert page.locator(".asleep").count() == 1
        assert set(labels) == {"闲着", "有点忙", "很忙", "满负荷"}
        assert set(page.locator(".node.busy").evaluate_all(
            "ns => ns.map(n => n.style.getPropertyValue('--line'))")) == {"84%", "40%", "-2%"}
    if name == "14-verify":
        assert "需要重新连接" in page.locator(".node.alert").get_attribute("aria-label")
        assert "需要重新连接" in page.locator("#fleet").inner_text()
        assert page.locator('[data-act="reconnect"]:visible').count() == 1
        assert not page.locator('[data-act="start"]:visible').count()
    if name == "16-long":
        for suffix in "AB":
            full = "演示组长时间运行测试专用电脑" + suffix
            assert page.locator(f'.node[title*="{full}"]').count() == 1
            assert page.locator("#fleet details").filter(has_text=full).count() == 1
    first = {"00-start": '[data-act="start"]', "12-workers-13": '[data-act="dispatch"]',
             "17-pending": "#pendCheck"}.get(name)
    if first:
        target = page.locator(first + ":visible")
        bounds = target.bounding_box()
        assert bounds and 0 <= bounds["y"] <= page.viewport_size["height"] - bounds["height"], name
        page.keyboard.press("Tab")
        assert target.evaluate("n => n === document.activeElement"), (
            name, page.evaluate("document.activeElement.outerHTML.slice(0,120)"))
        if name == "12-workers-13":
            page.keyboard.press("Enter")
            assert page.locator("#prompt:focus").count() == 1


def capture(browser, path, width, height, count):
    page = browser.new_page(viewport=dict(width=width, height=height), reduced_motion="reduce")
    errors = []
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.route("https://**/*", lambda route: route.abort())
    page.goto(path.as_uri())
    page.wait_for_selector("#cells .queen")
    page.evaluate("document.fonts.ready")
    assert page.locator(".node:not(.queen)").count() == count
    assert page.evaluate("document.documentElement.scrollWidth") == width
    name = path.stem.removeprefix("demo-state-")
    visible = min(6, count) if width == 390 else count
    check_layout(page, name, visible)
    more = page.locator("#moreWorkers summary")
    assert more.is_visible() == (visible < count), name
    assert page.locator(".node:visible").count() == visible + 1, name
    assert page.locator(".queen .tiara").count() == 1
    assert page.locator(".node").evaluate_all("""ns => ns.every(n =>
        n.title && n.title === n.getAttribute('aria-label') && !n.textContent.trim())""")
    dest = SHOTS / f"{name}-{width}.png"
    page.screenshot(path=dest, full_page=True, animations="disabled")
    print(name, width, page.evaluate("""() => {
      const y = s => Math.round(document.querySelector(s).getBoundingClientRect().top);
      const box = document.querySelector("#topo");
      return [y('#right'), y('#manual'), box.scrollWidth - box.clientWidth,
              document.querySelectorAll('.job').length, document.querySelector('#right').innerText.slice(0,20)]
    }"""))
    # 截图之后再操作键盘，保留页面初始状态。
    check_state(page, name)
    if visible < count:
        assert more.inner_text() == f"还有 {count-visible} 台"
        more.click()
        assert page.locator(".node:visible").count() == count + 1
        assert page.locator("#outerCells .node").evaluate_all("""ns => ns.every(n => {
            const b = n.getBoundingClientRect();
            return b.left >= 0 && b.right <= innerWidth && Math.abs(b.width / b.height - .866) < .01;
        })""")
        more.click()
        assert page.locator(".node:visible").count() == visible + 1
    assert not errors, errors
    page.close()
    return dest


def overview(rows):
    board = Image.new("RGB", (1800, 380*((len(rows)+2)//3)), "#eeeae2")
    draw = ImageDraw.Draw(board)
    font = ImageFont.load_default(size=20)
    for i, (name, shots) in enumerate(rows):
        x, y = i % 3 * 600 + 12, i // 3 * 380 + 8
        draw.text((x, y), name, font=font, fill="#1d2233")
        for offset, w, (width, height), path in zip((0, 448), (440, 140), SIZES, shots):
            with Image.open(path) as im:
                tile = im.crop((0, 0, width, height)).resize((w, round(height*w/width)), Image.Resampling.LANCZOS)
                board.paste(tile, (x+offset, y+32))
    board.save(OUT / "states-overview.png")


if __name__ == "__main__":
    if "--fixtures" in sys.argv:
        print(json.dumps(dict(scenes()), ensure_ascii=False))
        sys.exit()
    from PIL import Image, ImageDraw, ImageFont
    from playwright.sync_api import sync_playwright
    SHOTS.mkdir(parents=True, exist_ok=True)
    rows = []
    with sync_playwright() as pw:
        chrome = pw.chromium.launch(channel="chrome", headless=True)
        print(chrome.version)
        for name, data in scenes():
            path = generate(name, data)
            count = max(len(data["status"]["computers"])-1, int(bool(data["pair"].get("found"))))
            rows.append((name, [capture(chrome, path, w, h, count) for w, h in SIZES]))
        for scene, width, height in [("adding", 1280, 900), ("done", 390, 844)]:
            data = deepcopy(demo["SCENES"][scene])
            data["jobs"] = demo["JOBS"]
            page = chrome.new_page(viewport=dict(width=width, height=height), reduced_motion="reduce")
            page.goto(generate(scene, data).as_uri())
            page.wait_for_selector(".working")
            page.screenshot(path=HERE.parents[1] / "docs/assets" / f"screen-{scene}.png",
                            full_page=True, animations="disabled")
            page.close()
        chrome.close()
    overview(rows)
