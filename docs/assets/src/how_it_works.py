"""原理 how-it-works.svg（1200×404）：一件活从左走到右，经过四样东西。

左边主力电脑的 Orca 窗口（屏幕角上是蜂王）→ Tailscale 铺的路，从路由器上面跨过去
→ SSH 的钥匙和门 → 右边另一台电脑里的工蜂。名字写在对应的东西下面，从左读到右就是一件活走的路线。
只有右边有门、只有左边有钥匙：主力电脑能进另一台，反过来不行。两台电脑上各有一个 Codex 气泡；
路上走的活不用 Codex 气泡，画成窗口里那句话的缩小版，免得看成 Codex 自己跑过去了。

14 秒一循环，第 0 帧就是完整的一张图（路上正走着一件活），然后从头演一遍：
退回没接上的样子（路变灰、门关上、工蜂睡着）→ 路从左铺到右 → 钥匙沿路过去开门，装着 Codex 的包裹搬进去，工蜂醒来
→ Orca 里发出一句话，这句话沿路过去 → 蜂蜜升起，对勾沿原路回来，窗口里出现结果 → 下一件活上路，接回第 0 帧。
轮到谁，谁的名字加粗，其他名字变灰。减少动态效果时停在第 0 帧。
手机版：两台电脑上下排，中间那段路、钥匙和门还是同一套画法。英文版只换字，名字和动作分两行。
"""
from hive_art import (FONT, NAVY, HONEY, GREY, LINE, REDUCE, LW_FINE, BEE_HERO, BEE_SMALL,
                      FS_LABEL, FS_BODY, W_LABEL, W_CURRENT, DOOR_H, DOOR_W, defs, board, card, bee, laptop, screen_box,
                      bubble, check, key, door, door_css, message, parcel, router, text_w, text_w_en, svg_doc, write, dark_mode)

LOOP = 14
LW_, LH_ = 264, 170        # 笔记本屏幕，和开始三步同一档
BUB = 2.3
ROAD_W = 30                # 路面宽
DOT_GAP = 13.5             # 路中间圆点的间距

TEXT = {
    "zh": dict(names=("主力电脑", "另一台电脑"), say="找错别字", reply="找到 3 处",
               labels=(("Orca 派活",), ("Tailscale 铺路",), ("SSH 开门",), ("Codex 干活",))),
    "en": dict(names=("Main computer", "Other computer"), say="Find typos", reply="Found 3",
               labels=(("Orca", "hands out tasks"), ("Tailscale", "builds the road"), ("SSH", "opens the door"),
                       ("Codex", "does the work"))),
}

# ---- 时间表（秒）----
BACK = (1.0, 1.5)          # 退回没接上的样子
PAVE = (1.7, 3.2)          # Tailscale：路从左铺到右
KEY = (3.5, 4.8)           # SSH：钥匙沿路过去
TURN = (4.9, 5.2)          # 转一下
OPEN = (5.2, 5.8)          # 门开，钥匙挂到门上方
BOX = (5.7, 7.0)           # 包裹搬进去
WAKE = (7.0, 7.4)          # 工蜂醒来，头上有了 Codex
SAY = (7.6, 8.0)           # Orca：话发出去
TASK = (8.0, 9.4)          # 任务过去
WORK = (9.5, 10.7)         # Codex：蜂蜜升起
DONE = (10.8, 12.0)        # 结果回来
SHOW = (12.0, 12.4)        # 窗口里出现结果
NEXT = 13.0                # 下一件活上路，第 14 秒正好走到半路，接上第 0 帧
# 哪段时间轮到谁（Orca 有两段：派出去、收回来）
TURNS = [[(SAY[0] - .1, WORK[0]), (DONE[0], SHOW[1] + .2)], [(PAVE[0] - .2, KEY[0])], [(KEY[0], SAY[0] - .1)], [(WORK[0], DONE[0])]]


class Road:
    """一条路，由几段三次贝塞尔拼成，按走过的路程取点。"""
    def __init__(self, *pts):
        self.d = f"M{pts[0][0]} {pts[0][1]}" + "".join(
            f"C{a[0]} {a[1]} {b[0]} {b[1]} {c[0]} {c[1]}" for a, b, c in zip(pts[1::3], pts[2::3], pts[3::3]))
        self.pts, self.len = [pts[0]], [0]
        for i in range(0, len(pts) - 1, 3):
            p = pts[i:i + 4]
            for k in range(1, 61):
                t = k / 60
                q = [(1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t * t * c + t ** 3 * d for a, b, c, d in zip(*p)]
                x, y = self.pts[-1]
                self.len.append(self.len[-1] + ((q[0] - x) ** 2 + (q[1] - y) ** 2) ** .5)
                self.pts.append(q)
        self.total = self.len[-1]

    def at(self, f):
        """走了 f（0 到 1）时的位置。"""
        s = f * self.total
        for i in range(1, len(self.len)):
            if self.len[i] >= s:
                k = (s - self.len[i - 1]) / (self.len[i] - self.len[i - 1])
                return tuple(a + (b - a) * k for a, b in zip(self.pts[i - 1], self.pts[i]))
        return tuple(self.pts[-1])


class Layout:
    def __init__(self, mobile=False, lang="zh"):
        self.en = lang == "en"
        self.t = TEXT[lang]
        self.mobile = mobile
        if not mobile:
            # 两块面板同样大，右边那块的门骑在左边线上；所有东西站在同一条地面线上
            self.W, self.H = 1200, 424 if self.en else 404
            self.panels = [(24, 24, 376, 276), (800, 24, 376, 276)]
            self.c1, self.top1, self.c2, self.top2 = 228, 90, 1004, 90
            g = 272
            self.door = (800, g)
            self.router = (554, g)
            self.road = Road((320, g - 15), (430, g - 15), (450, 140), (554, 140), (650, 140), (634, g - 15), (776, g - 15))
            self.names = [(44, 68, "start"), (820, 68, "start")]
            xs = (228, 554, 786, 1010) if self.en else (228, 554, 776, 1004)
            self.labels = [(x, 352 if self.en else 362, "middle") for x in xs]
            self.pitch = 36
        else:
            # 上下两块面板，中间一段路：从上面的电脑下来，跨过路由器，走到下面那台的门口
            self.W = 600
            band = 224 + (38 if self.en else 0)
            y2 = 24 + 266 + band
            self.H = y2 + 266 + 24
            self.panels = [(24, 24, 552, 266), (24, y2, 552, 266)]
            self.c1, self.top1, self.c2, self.top2 = 192, 86, 192, y2 + 62
            g = y2
            self.door = (452, g)
            self.router = (248, g)
            self.road = Road((74, 230), (74, g - 104), (96, g - 92), (190, g - 92), (210, g - 92), (228, g - 92), (248, g - 92),
                             (330, g - 92), (300, g - 15), (428, g - 15))
            tx, self.pitch = (352 if self.en else 366), 40
            self.names, self.labels = [], []
            n = 2 if self.en else 1
            for top in (self.top1, self.top2):
                y = top + 91 - n * self.pitch / 2 + 10
                self.names.append((tx, y, "start"))
                self.labels.append((tx, y + self.pitch, "start"))
            self.labels[1:1] = [(248, 336, "middle"), (472 if self.en else 446, 336, "middle")]
        self.lock = (self.door[0] - DOOR_W / 2 + 13, self.door[1] - DOOR_H * .48)     # 门关着时锁的位置
        self.hang = (self.door[0] - 17, self.door[1] - DOOR_H - 26)                   # 开完门，钥匙挂在门的上方，不挡路


class Css:
    """按秒写关键帧。"""
    def __init__(self):
        self.out = []

    def track(self, cls, frames, ease=""):
        """frames：[(秒, CSS 声明)]。写了 0 秒的话，自动在结尾补上同样的一帧，循环接得上。"""
        frames = sorted(frames, key=lambda f: f[0])
        if frames[0][0] == 0 and frames[-1][0] < LOOP:
            frames.append((LOOP, frames[0][1]))
        body = "".join(f"{t / LOOP * 100:.4g}%{{{v}}}" for t, v in frames)
        self.out.append(f"@keyframes {cls}{{{body}}}.{cls}{{animation:{cls} {LOOP}s {ease or 'linear'} infinite}}")

    def show(self, cls, on, off, fade=.35, shift=0):
        """平时看得见；off 秒开始淡出，on 秒淡入。shift：淡入时从下面多少像素升上来。"""
        up = f";transform:translateY({shift}px)" if shift else ""
        flat = ";transform:translateY(0)" if shift else ""
        self.track(cls, [(0, "opacity:1" + flat), (off, "opacity:1" + flat), (off + fade, "opacity:0" + flat),
                         (on - .01, "opacity:0" + up), (on + fade, "opacity:1" + flat)])

    def hide(self, cls, on, off, fade=.35):
        """平时看不见；on 秒淡入，off 秒淡出。"""
        self.track(cls, [(0, "opacity:0"), (on, "opacity:0"), (on + fade, "opacity:1"), (off, "opacity:1"), (off + fade, "opacity:0")])


def pos(p):
    return f"transform:translate({p[0]:.1f}px,{p[1]:.1f}px)"


def walk(road, t0, t1, dy=0, a=0.0, b=1.0, n=12, ease=.3):
    """沿路走：t0 到 t1 秒从路程 a 走到 b，返回关键帧。起步和停下各占 ease 这么多的时间，中间匀速。"""
    v = 1 / (1 - ease)
    out = []
    for i in range(n + 1):
        p = i / n
        q = min(p, 1 - p)
        u = (2 * ease * q / v) ** .5 if q < v * ease / 2 else ease / 2 + q / v
        x, y = road.at(a + (b - a) * p)
        out.append((t0 + (t1 - t0) * (u if p <= .5 else 1 - u), pos((x, y + dy))))
    return out


def hop(t0, t1, n, h=6):
    """t0 到 t1 秒之间轻轻跳 n 下。"""
    d = (t1 - t0) / n / 2
    return [(0, "transform:translateY(0)")] + [(t0 + k * d, f"transform:translateY({-h if k % 2 else 0}px)") for k in range(2 * n + 1)]


def _orca(m, css):
    """主力电脑屏幕里的 Orca 窗口：我说一句，下面回一句。还没轮到时，两个气泡里是灰条。"""
    ix, iy, iw, ih = screen_box(m.c1, m.top1, LW_, LH_)
    tw = text_w_en if m.en else text_w
    head, bh = 38, 45
    tf = f'font-family="{FONT}" font-size="{FS_BODY}" fill="{NAVY}"'
    pill = lambda x, y, w: f'<rect x="{x:g}" y="{y - 6:g}" width="{w:g}" height="12" rx="6" fill="{LINE}"/>'
    out = ["".join(f'<circle cx="{ix + 17 + i * 14:g}" cy="{iy + head / 2:g}" r="4" fill="{c}"/>'
                   for i, c in enumerate(("#e7b0a3", "#efd39a", "#b9d6a8"))),
           f'<text x="{m.c1}" y="{iy + 29:g}" text-anchor="middle" {tf} font-weight="{W_LABEL}">Orca</text>'
           f'<path d="M{ix:g} {iy + head:g}h{iw:g}" stroke="{NAVY}" stroke-opacity=".12" stroke-width="{LW_FINE}"/>']
    # 我说的话（右边，蜂蜜色）
    w = tw(m.t["say"]) + 34
    x, y = ix + iw - 10 - w, iy + head + 8
    out.append(f'<g class="say"><rect x="{x:g}" y="{y:g}" width="{w:g}" height="{bh}" rx="16" fill="{HONEY}" fill-opacity=".22" '
               f'stroke="{HONEY}" stroke-width="{LW_FINE}"/><g class="g1" opacity="0">{pill(x + 20, y + bh / 2, w - 40)}</g>'
               f'<text class="m1" x="{x + 17:g}" y="{y + bh / 2 + 10:g}" {tf}>{m.t["say"]}</text></g>')
    # 回来的结果（左边）
    w = tw(m.t["reply"]) + 66
    x, y = ix + 10, y + bh + 7
    out.append(f'<rect x="{x:g}" y="{y:g}" width="{w:g}" height="{bh}" rx="16" fill="#ffffff" stroke="{NAVY}" stroke-opacity=".3" '
               f'stroke-width="{LW_FINE}"/><g class="g2" opacity="0">{pill(x + 20, y + bh / 2, w - 40)}</g>'
               f'<g class="m2">{check(x + 28, y + bh / 2, 13, sw=3)}<text x="{x + 49:g}" y="{y + bh / 2 + 10:g}" {tf}>{m.t["reply"]}</text></g>')
    for i, t in (("1", SAY[0]), ("2", SHOW[0])):              # 字和灰条一前一后换，不叠在一起
        css.show("m" + i, t, BACK[0], .22)
        css.hide("g" + i, BACK[0] + .22, t - .22, .22)
    s, e = SAY
    css.track("say", [(0, "transform:translateY(0)"), (s, "transform:translateY(0)"), (s + .2, "transform:translateY(-5px)"),
                      (e + .1, "transform:translateY(0)")], "ease-in-out")
    return "".join(out)


def _worker(m, css):
    """另一台电脑的屏幕：没接上时工蜂睡着，接上后醒来，干活时蜂蜜升起。"""
    ix, iy, iw, ih = screen_box(m.c2, m.top2, LW_, LH_)
    rest, full, empty = ih * .67, ih * .5, ih + 14           # 蜂蜜顶边离屏幕顶的距离
    lv = lambda y: f"transform:translateY({y:.0f}px)"
    css.track("hn", [(0, lv(rest)), (BACK[0], lv(rest)), (BACK[1] + .3, lv(empty)), (WORK[0], lv(empty)), (WORK[1], lv(full)),
                     (DONE[1], lv(rest))], "cubic-bezier(.45,0,.2,1)")
    honey = (f'<g clip-path="url(#scr)"><g transform="translate({m.c2} {iy:g})"><g class="hn" transform="translate(0 {rest:.0f})">'
             f'<path d="M-140 0C-56 -12 56 12 140 0V200H-140Z" fill="{HONEY}"/></g></g></g>')
    x, y = m.c2 - 6, iy + ih / 2 + 4
    zz = (f'<g class="zz" opacity="0" font-family="{FONT}" font-weight="600" fill="{GREY}"><text x="{x + 46:g}" y="{y - 14:g}" '
          f'font-size="28">z</text><text x="{x + 66:g}" y="{y - 34:g}" font-size="36">Z</text></g>')
    css.hide("zz", BACK[1], WAKE[0], .3)
    css.track("eyeC", [(0, "opacity:0"), (BACK[1], "opacity:0"), (BACK[1] + .1, "opacity:1"), (WAKE[0], "opacity:1"), (WAKE[0] + .1, "opacity:0")])
    css.track("eyeO", [(0, "opacity:1"), (BACK[1], "opacity:1"), (BACK[1] + .1, "opacity:0"), (WAKE[0], "opacity:0"), (WAKE[0] + .1, "opacity:1")])
    css.out.append(".eyeC{opacity:0}")                       # 不播动画时只留睁着的眼睛
    css.track("bz", hop(WORK[0], DONE[0], 3), "ease-in-out")
    return honey + f'<g class="bz">{bee(x, y, BEE_HERO, "sleepy")}</g>' + zz


def _codex(x, y, cls=""):
    c = f' class="{cls}"' if cls else ""
    return f'<g{c}><g transform="translate({x:g} {y:g})" stroke="{NAVY}">{bubble("codex", BUB)}</g></g>'


def _render(m):
    css = Css()
    r = m.road
    parts = [card(m.W, m.H), board(m.W // 2, m.H // 2 if m.mobile else 200, m.W, m.H, opacity=".07")]
    for x, y, w, h in m.panels:
        parts.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="14" fill="#ffffff" stroke="{NAVY}" stroke-opacity=".08"/>')

    # ---- 路：底下一排灰点一直在，铺好以后变成蜂蜜色 ----
    parts.append(router(*m.router, led="led"))
    css.track("led", [(0, f"stroke:{HONEY}"), (BACK[0], f"stroke:{HONEY}"), (BACK[1], f"stroke:{LINE}"), (sum(PAVE) / 2 - .1, f"stroke:{LINE}"),
                      (sum(PAVE) / 2 + .1, f"stroke:{HONEY}")])
    line = lambda color, w, extra: f'<path d="{r.d}" fill="none" stroke="{color}" stroke-width="{w}" {extra}/>'
    dotted = f'stroke-linecap="round" stroke-dasharray="0 {DOT_GAP}"'
    solid = f'class="rd" stroke-dasharray="{r.total:.0f} {r.total:.0f}"'
    mask = f'<mask id="dots" maskUnits="userSpaceOnUse" x="0" y="0" width="{m.W}" height="{m.H}">{line("white", 5, dotted)}</mask>'
    parts.append(line(LINE, 5, dotted) + line(HONEY, ROAD_W, f'stroke-opacity=".2" {solid}')
                 + f'<g mask="url(#dots)">{line(HONEY, 6, solid)}</g>')
    full, none = "stroke-dashoffset:0", f"stroke-dashoffset:{r.total:.0f}"
    css.track("rd", [(0, f"opacity:1;{full}"), (BACK[0], f"opacity:1;{full}"), (BACK[1], f"opacity:0;{full}"), (BACK[1] + .02, f"opacity:0;{none}"),
                     (PAVE[0], f"opacity:1;{none}"), (PAVE[1], f"opacity:1;{full}")])

    # ---- 门、钥匙、沿路走的东西 ----
    hole, leaf = door(*m.door)
    (o, oe), (c, ce) = door_css(True), door_css(False)
    for cls, a, b in (("door", o, c), ("doore", oe, ce)):
        css.track(cls, [(0, f"transform:{a}"), (BACK[0], f"transform:{a}"), (BACK[1], f"transform:{b}"), (OPEN[0], f"transform:{b}"),
                        (OPEN[1], f"transform:{a}")], "cubic-bezier(.45,0,.2,1)")
    ex, ey = r.at(1)
    inside = lambda dy: pos((m.door[0] - 6, ey + dy))        # 走进门里

    def go(cls, dy, t0, t1, first=()):
        """从左边的电脑后面出来，沿路走到门口，进门后消失。"""
        f = walk(r, t0, t1 - .2, dy=dy)
        return ([(t0 - .02, "opacity:0;" + f[0][1]), (t0, "opacity:1;" + f[0][1])] + f[1:-1]
                + [(t1 - .2, "opacity:1;" + f[-1][1]), (t1, "opacity:0;" + inside(dy))])

    # 包裹
    css.track("bx", [(0, "opacity:0")] + go("bx", -13, *BOX))
    # 派出去的那句话：第 0 帧正走到路中间；第二趟在 SAY 之后
    dy = -20
    mid = next(f / 500 for f in range(500) if r.at(f / 500)[0] >= m.router[0])
    half = LOOP - NEXT
    ride = walk(r, NEXT, LOOP, dy=dy, b=mid, n=6, ease=0)
    rest = pos((r.at(mid)[0], r.at(mid)[1] + dy))
    css.track("tk", [(0, "opacity:1;" + rest)] + walk(r, 0, half - .15, dy=dy, a=mid, n=6, ease=0)[1:-1]
              + [(half - .15, "opacity:1;" + pos((ex, ey + dy))), (half, "opacity:0;" + inside(dy))]
              + go("tk", dy, *TASK) + [(NEXT - .02, "opacity:0;" + ride[0][1]), (NEXT, "opacity:1;" + ride[0][1])] + ride[1:-1]
              + [(LOOP, "opacity:1;" + rest)])
    # 对勾：从门里出来，沿原路回去
    back = walk(r, DONE[0] + .2, DONE[1], dy=-2, a=1, b=0)
    css.track("ok", [(0, "opacity:0"), (DONE[0], "opacity:0;" + inside(-2)), (DONE[0] + .2, "opacity:1;" + back[0][1])] + back[1:-1]
              + [(DONE[1], "opacity:1;" + back[-1][1]), (DONE[1] + .02, "opacity:0;" + back[-1][1])])
    # 钥匙：平时挂在门的上方。沿路过来，插进锁里转一下，门开后升到门上方，把路让出来
    kr = m.hang
    kin = (m.lock[0] - 32, m.lock[1])
    stop = next(f / 200 for f in range(200) if r.at(f / 200)[0] >= m.lock[0] - 69)
    way = walk(r, KEY[0], KEY[1] - .25, dy=-16, b=stop)
    turn = lambda k: f" scale(1,{k})"
    mt = sum(TURN) / 2
    css.track("ky", [(0, "opacity:1;" + pos(kr) + turn(1)), (BACK[0], "opacity:1;" + pos(kr) + turn(1)), (BACK[1], "opacity:0;" + pos(kr) + turn(1)),
                     (KEY[0] - .02, "opacity:0;" + way[0][1] + turn(1)), (KEY[0], "opacity:1;" + way[0][1] + turn(1))]
              + [(t, v + turn(1)) for t, v in way[1:]]
              + [(KEY[1], pos(kin) + turn(1)), (TURN[0], pos(kin) + turn(1)), (mt, pos(kin) + turn(.25)), (mt + .01, pos(kin) + turn(-.25)),
                 (TURN[1], pos(kin) + turn(-1)), (OPEN[0] + .2, pos(kin) + turn(-1)), (OPEN[0] + .35, pos(kin) + turn(-.25)),
                 (OPEN[0] + .36, pos(kin) + turn(.25)), (OPEN[1] - .1, pos(kin) + turn(1)), (OPEN[1] + .3, "opacity:1;" + pos(kr) + turn(1))])
    at = lambda p: f'transform="translate({p[0]:.1f} {p[1]:.1f})"'
    mr = (r.at(mid)[0], r.at(mid)[1] + dy)
    parts += [hole,
              f'<g class="bx" opacity="0" {at(r.at(0))}>{parcel(0, 0)}</g>',
              f'<g class="ok" opacity="0" {at(r.at(0))}>{check(0, 0, 14, sw=3.4)}</g>',
              f'<g class="tk" {at(mr)}>{message(0, 0)}</g>',
              leaf,
              f'<g class="ky" {at(kr)}>{key(0, 0)}</g>']

    # ---- 两台电脑 ----
    parts.append(laptop(m.c1, m.top1, LW_, LH_, inner=_orca(m, css))[0])
    parts.append(bee(m.c1 + LW_ / 2 - 38, m.top1 - 12, BEE_SMALL, "queen"))
    parts.append(_codex(m.c1 + 46, m.top1 - 24, "cq"))
    css.track("cq", hop(SAY[0], TASK[0] + .4, 2), "ease-in-out")
    parts.append(laptop(m.c2, m.top2, LW_, LH_, inner=_worker(m, css), clip_id="scr")[0])
    parts.append(f'<g class="cx">{_codex(m.c2 + 62, m.top2 - 24, "cw")}</g>')
    css.show("cx", WAKE[0], BACK[0], .3, 8)
    css.track("cw", hop(WORK[0], DONE[0], 3), "ease-in-out")

    # ---- 字 ----
    for (x, y, a), s in zip(m.names, m.t["names"]):
        parts.append(f'<text x="{x}" y="{y:g}" text-anchor="{a}" font-family="{FONT}" font-size="{FS_LABEL}" font-weight="{W_LABEL}" '
                     f'fill="{GREY}">{s}</text>')
    first, last = PAVE[0] - .2, SHOW[1] + .2
    for i, ((x, y, a), lines) in enumerate(zip(m.labels, m.t["labels"])):
        inner = lines[0] if len(lines) == 1 else "".join(
            f'<tspan x="{x}" dy="{0 if k == 0 else m.pitch}">{s}</tspan>' for k, s in enumerate(lines))
        parts.append(f'<text class="n{i}" x="{x}" y="{y:g}" text-anchor="{a}" font-family="{FONT}" font-size="{FS_LABEL}" '
                     f'font-weight="{W_LABEL}" fill="{NAVY}">{inner}</text>')
        rest_, on, off = (f"fill:{c};font-weight:{w}" for c, w in ((NAVY, W_LABEL), (NAVY, W_CURRENT), (GREY, 400)))
        f = [(0, rest_), (first, rest_)]
        t = first
        for a_, b_ in TURNS[i]:
            if a_ > t:
                f.append((t + .15, off)) if t == first else None
                f.append((a_, off))
            f += [(a_ + .15, on), (b_, on)]
            t = b_
            f.append((b_ + .15, off if b_ < last else rest_))
        if TURNS[i][-1][1] < last:
            f += [(last, off), (last + .15, rest_)]
        css.track(f"n{i}", f)

    css.out.append(REDUCE + "*{animation:none!important}}")
    return svg_doc(m.W, m.H, *_words(m), "\n".join(parts), css="\n".join(css.out), defs_xml=defs(extra=mask))


def _words(m):
    """标题和图的说明（给读屏软件和搜索用）。"""
    if m.en:
        where = "On the left" if not m.mobile else "At the top"
        there = "On the right" if not m.mobile else "At the bottom"
        return ("How HiveLAN works",
                f"{where}, the main computer shows an Orca window with a queen bee perched on the screen corner; the message in it says "
                "“Find typos”. Tailscale builds the road: a honey-colored road runs from this computer over a router to a door. SSH opens "
                "the door: a key travels along the road and unlocks it, and a parcel carrying Codex goes inside. "
                f"{there}, a worker bee on the other computer wakes up. Orca hands out tasks: the message goes down the road. "
                "Codex does the work: honey rises, and a checkmark comes back along the same road as “Found 3” in the Orca window. "
                "Only the other computer has a door, and only the main computer has the key.")
    where, there = ("左边", "右边") if not m.mobile else ("上面", "下面")
    return ("HiveLAN 的原理",
            f"{where}是主力电脑，屏幕里是 Orca 窗口，角上趴着蜂王，窗口里有一句“找错别字”。Tailscale 铺路：一条蜂蜜色的路从这台电脑出来，"
            "从路由器上面跨过去，通到一扇门前。SSH 开门：一把钥匙沿路过来把门打开，装着 Codex 的包裹搬进去，"
            f"{there}另一台电脑里的工蜂醒来。Orca 派活：窗口里那句话沿路过去。Codex 干活：蜂蜜升起，做完一个对勾沿原路回来，"
            "Orca 窗口里出现“找到 3 处”。只有另一台电脑有门，只有主力电脑有钥匙。")


def build(lang="zh"):
    write("how-it-works-en.svg" if lang == "en" else "how-it-works.svg", _render(Layout(lang=lang)))


def build_mobile(lang="zh"):
    write("how-it-works-en-mobile.svg" if lang == "en" else "how-it-works-mobile.svg", _render(Layout(mobile=True, lang=lang)))


def build_all():
    """浅色 4 张 + 深色 4 张（*-dark.svg）。"""
    for dark in (False, True):
        with dark_mode(dark):
            build()
            build_mobile()
            build("en")
            build_mobile("en")


if __name__ == "__main__":
    build_all()
