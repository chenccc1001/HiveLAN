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
        workers.append(c)
        if busy:
            job = deepcopy(demo["JOBS"][0])
            job.update(id=f"demo-{i}", computer_id=c["id"], computer=label)
            job["request"]["prompt"] = f"检查第 {i+1} 组测试结果，列出失败原因。"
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
    dest = SHOTS / f"{name}-{width}.png"
    page.screenshot(path=dest, full_page=True, animations="disabled")
    print(name, width, page.evaluate("""() => {
      const y = s => Math.round(document.querySelector(s).getBoundingClientRect().top);
      const box = document.querySelector("#topo");
      return [y('#right'), y('#manual'), box.scrollWidth - box.clientWidth,
              document.querySelectorAll('.job').length, document.querySelector('#right').innerText.slice(0,20)]
    }"""))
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
        chrome.close()
    overview(rows)
