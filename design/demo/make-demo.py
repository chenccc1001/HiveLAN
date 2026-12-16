#!/usr/bin/env python3
"""用真实的网页（hivelan/web.html + app.js）+ 假数据生成截图用的演示页。
所有名字、账号都是编出来的。用法：python3 design/demo/make-demo.py  → 生成 design/demo/demo-*.html
截图：Chrome --headless=new --window-size=1440,980 --virtual-time-budget=6000 --screenshot=... file://.../demo-adding.html
"""
import json, pathlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
WEB = (ROOT / "hivelan/web.html").read_text()
APP = (ROOT / "hivelan/app.js").read_text()

def agents(codex="yes", claude=None):
    a = [{"name": "codex", "installed": True, "logged_in": codex, "allowed": True}]
    a.append({"name": "claude", "installed": claude is not None, "logged_in": claude or "no", "allowed": True})
    return a

def pc(id, display, os, cpus, load, mem, used, ag, hive_cpu=0, hive_mem=0, self=False, latency=0):
    return {"id": id, "name": "hivelan-" + id.lower(), "self": self, "online": True, "member": not self, "latency_ms": latency,
            "info": {"display": display, "os": os, "cpus": cpus, "load1": load, "mem_total_gb": mem, "mem_used_pct": used,
                     "agents": ag, "trusts_you": True, "role": "main" if self else "helper", "hive_cpu": hive_cpu, "hive_mem_gb": hive_mem,
                     "max_jobs": 2, "running": 1 if hive_cpu else 0}}

MAIN = pc("MAIN0001", "我的 MacBook Pro", "macOS 26", 12, 2.1, 36, 48, agents("yes", "yes"), self=True)
IMAC = pc("IMAC0001", "书房 iMac", "macOS 26", 8, 3.2, 16, 41, agents("yes"), hive_cpu=28, hive_mem=1.6, latency=4)
AIR = pc("AIR00001", "旧 MacBook Air", "macOS 15", 8, 0.4, 8, 35, agents("no"), latency=9)
AIR_OK = pc("AIR00001", "旧 MacBook Air", "macOS 15", 8, 0.9, 8, 38, agents("yes"), latency=9)

def status(computers, helpers):
    return {"net": {"state": "running", "account": "demo@example.com"}, "name": "hivelan-main0001", "display": "我的 MacBook Pro",
            "version": "0.6.0", "build": "demo", "role": "main", "main_id": "", "computers": computers,
            "helpers": [{"id": c["id"], "name": c["info"]["display"]} for c in helpers], "projects": {"my-app": "~/code/my-app"},
            "paused": False, "mesh": False,
            "next_action": (dict(kind="dispatch", title="有帮手可以接活", button="派一个活") if helpers else
                            dict(kind="start", title="让另一台电脑帮你干活", button="添加第一台帮手电脑"))}

JOBS = [
    {"id": "1215-101500-a1b2c3d4", "computer_id": "IMAC0001", "computer": "hivelan-imac0001", "direction": "out", "status": "running",
     "created": "2026-12-15T10:15:00+08:00", "request": {"agent": "codex", "mode": "task", "prompt": "在 my-app 仓库的 3f2a91c 版本上跑完整测试，把失败的用例和原因列出来。"}},
    {"id": "1215-093000-e5f6a7b8", "computer_id": "IMAC0001", "computer": "hivelan-imac0001", "direction": "out", "status": "done",
     "created": "2026-12-15T09:30:00+08:00", "request": {"agent": "codex", "mode": "review", "prompt": "独立检查这份数据清洗脚本有没有把缺失值算错。"},
     "result": "发现 1 处问题：第 42 行把空字符串当成了 0。其余逻辑没问题。"},
]

# 蜂王由 CPU 决定水位，四只工蜂依次为空、30%、70%、满格。
QUEEN = pc("QUEEN001", "指挥电脑", "macOS 26", 10, 5, 32, 35, agents(), self=True)
QUEEN["info"].update(running=1, max_jobs=4)
FULL_QUEEN = dict(QUEEN, info=dict(QUEEN["info"], load1=9.5))
WORKERS = [
    pc("WORKER0" + str(i), name, "macOS 26", 10, load, 16, 40, agents())
    for i, (name, load) in enumerate([("书房电脑", 0), ("客厅电脑", 3), ("工作电脑", 7), ("笔记本", 2)])
]
WORKERS[1]["info"].update(running=1, max_jobs=4)
WORKERS[2]["info"].update(running=1)
WORKERS[3]["info"].update(running=1, max_jobs=1)

SCENES = {
    "load-full": dict(status=status([FULL_QUEEN, *WORKERS], WORKERS), jobs=[], pair={"active": False}),
    "load": dict(status=status([QUEEN, *WORKERS], WORKERS), jobs=[], pair={"active": False}),
    # 第一次打开：只有一个大按钮
    "start": dict(status=status([MAIN], []), jobs=[], pair={"active": False}),
    # 加第二台：第 3 步，替那台登录 Codex，显示验证码
    "adding": dict(status=status([MAIN, IMAC, AIR], [IMAC, AIR]), jobs=JOBS[1:],
                   pair={"active": True, "sid": "0badc0de", "created": "2026-12-15T10:20:00+08:00", "expires": "2026-12-15T10:50:00+08:00",
                         "paired": {"id": "AIR00001", "name": "旧 MacBook Air"}, "attempt": 0,
                         "login": {"paired_id": "AIR00001", "agent": "codex", "url": "https://auth.openai.com/codex/device", "code": "QX7P-4K2M"}}),
    # 加好之后
    "done": dict(status=status([MAIN, IMAC, AIR_OK], [IMAC, AIR_OK]), jobs=JOBS,
                 pair={"active": True, "sid": "0badc0de", "created": "2026-12-15T10:20:00+08:00", "paired": {"id": "AIR00001", "name": "旧 MacBook Air"},
                       "attempt": 1, "test": {"status": "ok", "result": "1267650600228229401496703205376", "agent": "codex"}}),
    # 高级设置：Orca 操作台引导做到一半
    "advanced": dict(status=status([MAIN, IMAC, AIR_OK], [IMAC, AIR_OK]), jobs=JOBS, pair={"active": False}, open="orca",
                     orca={"cli": True, "app": True, "running": True, "projects": 0, "skill": True, "dir": "~/HiveLAN-指挥"}),
}

SCENES["adding"]["status"]["next_action"] = dict(kind="setup", target=AIR["id"])
SCENES["done"]["status"]["next_action"] = dict(kind="done", target=AIR_OK["id"], title="「旧 MacBook Air」已加入蜂巢", button="复制派活说法")

STUB = """<script>
(() => {
  const D = %s;
  window.fetch = async (p) => {
    const body = p === "/api/status" ? D.status : p === "/api/pair" ? D.pair : p === "/api/jobs" ? D.jobs : p === "/api/orca" ? D.orca : {};
    return new Response(JSON.stringify(body), { status: 200, headers: { "Content-Type": "application/json" } });
  };
})();
</script>
"""

if __name__ == "__main__":
    for name, d in SCENES.items():
        opener = ""
        if d.get("open"):  # 演示：自动打开高级设置里的那一项
            opener = "<script>setTimeout(() => { document.getElementById('advBtn').click(); document.querySelector('[data-card=%s]').click(); }, 600);</script>" % d["open"]
        page = WEB.replace('<script src="/app.js"></script>', STUB % json.dumps(d, ensure_ascii=False) + "<script>\n" + APP + "\n</script>" + opener)
        assert page != WEB, "web.html 里找不到 app.js 的引用"
        out = ROOT / "design/demo" / f"demo-{name}.html"
        out.write_text(page)
        print(out.relative_to(ROOT))
