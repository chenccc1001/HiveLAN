"""生成离线演示页、Chrome 全页截图和首屏索引。依赖 playwright、Pillow 和 Google Chrome。"""
import json
import runpy
from copy import deepcopy
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
from playwright.sync_api import sync_playwright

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


def scenes():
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
            s.update(role="helper", main_id=main["id"], pair_pending=True,
                     computers=[b, main], helpers=[], display="工人机 B", name=b["name"])
            d["jobs"] = []
        elif name == "long":
            for j, c in enumerate((a, b)):
                c["info"]["display"] = s["helpers"][j]["name"] = "演示组长时间运行测试专用电脑" + chr(65+j)
        elif name == "pending":
            s["unconfirmed"] = ["demo-request-001"]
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
    # 用浏览器实测的中心点反推六边形轴坐标，能发现缩放、错行、重叠和跳圈。
    box = page.locator("#topo").bounding_box()
    queen = page.locator("#cells .queen").bounding_box()
    assert abs(queen["x"] + queen["width"]/2 - box["x"] - box["width"]/2) <= 2, name
    cells = page.locator("#cells .node:not(.queen)").evaluate_all(
        "nodes => nodes.map(n => n.getBoundingClientRect().toJSON())")
    slots = set()
    for cell in cells:
        for dim in ("width", "height"):
            assert abs(cell[dim] - queen[dim]) <= 1, (name, dim, cell)
        r = (cell["y"] - queen["y"]) / (.75 * queen["height"])
        q = (cell["x"] - queen["x"]) / queen["width"] - r/2
        assert abs(q - round(q)) < .04 and abs(r - round(r)) < .04, (name, q, r)
        slots.add((round(q), round(r)))
    rings = sorted(max(abs(q), abs(r), abs(q+r)) for q, r in slots)
    assert rings == [1]*min(6, count) + [2]*max(0, count-6), (name, rings)


def check_state(page, name):
    if name in {"01-invite", "02-connect", "03-login", "04-test", "06-upgrade", "07-error", "15-joining"}:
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
        # 波浪的上下振幅是格高的 1.4%，留一点余量。
        assert page.locator(".node.busy").evaluate_all("""nodes => nodes.every(n => {
          const box = n.getBoundingClientRect();
          const y = box.y + parseFloat(n.style.getPropertyValue('--line')) / 100 * box.height;
          return y < n.querySelector('.nm').getBoundingClientRect().top - .015 * box.height ||
                 y > n.querySelector('.nm').getBoundingClientRect().bottom + .015 * box.height;
        })""")
    if name == "14-verify":
        assert "需要重新连接" in page.locator(".node.alert").get_attribute("aria-label")
        assert "需要重新连接" in page.locator("#fleet").inner_text()
        assert page.locator('[data-act="reconnect"]:visible').count() == 1
        assert not page.locator('[data-act="start"]:visible').count()
    if name == "16-long":
        labels = page.locator(".node:not(.queen) .nm")
        assert labels.evaluate_all("nodes => nodes.every(n => n.scrollWidth <= n.clientWidth)")
        assert labels.all_inner_texts() == ["Mac 2", "Mac 3"]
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
    check_layout(page, name, count)
    assert page.locator(".queen .tiara").count() == 1
    assert page.locator(".node").evaluate_all("""ns => ns.every(n =>
        n.title === n.getAttribute('aria-label') && n.innerText.trim() === n.querySelector('.nm').innerText)""")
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
    SHOTS.mkdir(parents=True, exist_ok=True)
    rows = []
    with sync_playwright() as pw:
        chrome = pw.chromium.launch(channel="chrome", headless=True)
        print(chrome.version)
        for name, data in scenes():
            path = generate(name, data)
            count = max(len(data["status"]["computers"])-1, int(data["pair"]["active"]))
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
