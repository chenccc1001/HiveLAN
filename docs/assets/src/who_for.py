"""适合谁 who-for.svg（1200×400）：三张小卡，插画都放在卡片中间、左右至少留 40。

左：好几台电脑一起用 —— 三个挨着的蜂巢格，各有一只工蜂和一个 AI 气泡。
中：闲置电脑别吃灰 —— 一台落灰、结了蛛网的笔记本里睡着一只蜜蜂（z Z），循环里醒来，
    灰尘和蛛网散掉，屏幕里的蜂蜜升起（开始干活）。
右：给主力电脑减负 —— 主力电脑（笔记本里是蜂王）沿一条带箭头的虚线把任务气泡送到工蜂格子里。
线条、蜜蜂尺寸、字号都按 hive_art 里的线稿规范。
动画 10 秒一循环；减少动态效果时停在"醒着、蜂蜜满、气泡已送到"的画面。
英文版 who-for-en.svg / who-for-en-mobile.svg：同一套插画，只换标签（两行）。
"""
from hive_art import (FONT, NAVY, HONEY, GREY, CREAM, REDUCE, LW, LW_FINE, BEE_HERO, FS_LABEL, W_LABEL,
                      defs, board, card, cell, bee, laptop, screen_box, bubble, arrow_head, text_w_en, svg_doc, write, dark_mode)

W, H = 1200, 400
CW, CH, CY = 360, 340, 30
XS = [36, 420, 804]
LABELS = ["好几台电脑一起用", "闲置电脑别吃灰", "给主力电脑减负"]
TOP = 124            # 笔记本屏幕顶边（中卡、右卡一致）
LBL_Y = 330          # 标签基线
BUB = 2.3            # 任务气泡缩放（全套图一致）


def qbez(p0, p1, p2, t):
    return tuple((1 - t) ** 2 * a + 2 * (1 - t) * t * b + t ** 2 * c for a, b, c in zip(p0, p1, p2))


def _scene():
    """三幅插画（按桌面版坐标画好）和共用的动画 CSS。返回 (css 列表, [左, 中, 右])。"""
    css = [
        # 中间：睡 → 醒 → 再睡
        "@keyframes zz{0%,28%{opacity:1}34%,86%{opacity:0}92%,100%{opacity:1}}.zz{animation:zz 10s infinite}",
        "@keyframes ec{0%,30%{opacity:1}31%,88%{opacity:0}89%,100%{opacity:1}}.eyeC{animation:ec 10s infinite}",
        "@keyframes eo{0%,30%{opacity:0}31%,88%{opacity:1}89%,100%{opacity:0}}.eyeO{opacity:0;animation:eo 10s infinite}",
        "@keyframes du{0%,30%{opacity:1}40%,86%{opacity:0}94%,100%{opacity:1}}.dust{animation:du 10s infinite}",
        "@keyframes hm{0%,34%{transform:translateY(74px)}56%,86%{transform:translateY(4px)}96%,100%{transform:translateY(74px)}}"
        ".hm{transform:translateY(74px);animation:hm 10s infinite cubic-bezier(.45,0,.2,1)}",
    ]

    parts = []

    # ---- 左卡：三个挨着的格子（格内蜂），头顶三个 AI 气泡 ----
    cx = XS[0] + CW / 2
    dx = 55.43 * 2 * .72
    levels = [12, -6, 30]
    brands = ["codex", "claude", "antigravity"]
    left = []
    for i in range(3):
        x = cx + (i - 1) * dx
        left.append(cell(x, 206, level=levels[i]))
    for i in range(3):
        x = cx + (i - 1) * dx
        left.append(f'<g transform="translate({x:g} 132)" stroke="{NAVY}" stroke-width="{2/BUB:.3g}">{bubble(brands[i], BUB)}</g>')
    parts.append("".join(left))

    # ---- 中卡：落灰的笔记本，蛛网 + 灰尘 + z Z；醒来后蜂蜜升起 ----
    lx = XS[1] + CW // 2
    honey = (f'<g clip-path="url(#scr2)"><g transform="translate({lx} 184)"><g class="hm">'
             f'<path d="M-100 0C-40 -12 40 12 100 0V200H-100Z" fill="{HONEY}"/></g></g></g>')
    ix, iy, iw, ih = screen_box(lx, TOP)
    # 蛛网：屏幕左上角，三条放射线 + 两道弧
    def web(x, y, sx, sy, k=1.0):
        """角落里的蛛网：三条放射线 + 两道弧；sx/sy=±1 决定朝哪个角。"""
        L = 46 * k
        r1, r2 = 18 * k, 34 * k
        d = (f'M{x} {y}l{sx*L:g} {sy*L*.12:g}M{x} {y}l{sx*L*.72:g} {sy*L*.72:g}M{x} {y}l{sx*L*.12:g} {sy*L:g}'
             f'M{x+sx*r1:g} {y+sy*r1*.12:g}Q{x+sx*r1*.9:g} {y+sy*r1*.55:g} {x+sx*r1*.72:g} {y+sy*r1*.72:g}'
             f'Q{x+sx*r1*.5:g} {y+sy*r1*.9:g} {x+sx*r1*.12:g} {y+sy*r1:g}'
             f'M{x+sx*r2:g} {y+sy*r2*.12:g}Q{x+sx*r2*.92:g} {y+sy*r2*.5:g} {x+sx*r2*.72:g} {y+sy*r2*.72:g}'
             f'Q{x+sx*r2*.5:g} {y+sy*r2*.92:g} {x+sx*r2*.12:g} {y+sy*r2:g}')
        return f'<path d="{d}"/>'
    webs = web(ix + 1, iy + 1, 1, 1) + web(ix + iw - 1, iy + ih - 1, -1, -1, .7)
    # 灰尘：屏幕上零星的灰点
    dots = [(-58, 22, 3), (-30, 12, 2.4), (40, 18, 3.2), (66, 34, 2.4), (-70, 66, 2.6), (58, 70, 3), (24, 84, 2.4), (-40, 88, 3)]
    dust = "".join(f'<circle cx="{lx+a}" cy="{iy+b}" r="{r}"/>' for a, b, r in dots)
    sleepy = bee(lx - 16, 188, BEE_HERO, "sleepy")
    zz = (f'<g class="zz" font-family="{FONT}" font-weight="600" fill="{GREY}">'
          f'<text x="{lx+30}" y="186" font-size="28">z</text><text x="{lx+50}" y="166" font-size="36">Z</text></g>')
    dusty = (f'<g class="dust"><g fill="none" stroke="{GREY}" stroke-linecap="round" stroke-width="{LW_FINE}" '
             f'stroke-opacity=".75">{webs}</g><g fill="{GREY}" fill-opacity=".45">{dust}</g></g>')
    parts.append(laptop(lx, TOP, inner=honey + dusty + sleepy + zz, clip_id="scr2")[0])

    # ---- 右卡：主力电脑（蜂王）→ 带箭头的虚线 → 工蜂格子 ----
    # 整组宽 = 笔记本底座 224 + 格子 80 - 重叠 24 = 280，居中在卡片里，左右各留 40。
    rc = XS[2] + CW / 2
    lcx, ccx, ccy = rc - 28, rc + 100, 206
    parts.append(laptop(lcx, TOP, inner=bee(lcx - 4, 184, BEE_HERO, "queen"))[0])
    parts.append(cell(ccx, ccy, cls="hr"))
    # 路径：从蜂王头顶上方出发，弧到格子上方的气泡位置
    p0, p1, rest = (lcx + 18, TOP - 10), (lcx + 70, TOP - 82), (ccx, ccy - 74)
    end = (ccx - 22, ccy - 84)          # 箭头尖停在气泡左边
    parts.append(f'<path d="M{p0[0]} {p0[1]}Q{p1[0]} {p1[1]} {end[0]} {end[1]}" fill="none" stroke="{HONEY}" '
                 f'stroke-width="{LW}" stroke-dasharray="1 8" stroke-linecap="round"/>'
                 f'<path d="{arrow_head(end[0], end[1], 18, 11)}" fill="none" stroke="{HONEY}" stroke-width="{LW}" '
                 f'stroke-linecap="round" stroke-linejoin="round"/>')
    # 气泡沿弧线飞：开头停在蜂王头顶，6–30% 沿弧飞到格子上方，停到 86%，淡出后回到起点
    pts = [qbez(p0, p1, rest, t / 6) for t in range(7)]
    st = f"transform:translate({pts[0][0]:.0f}px,{pts[0][1]-6:.0f}px)"
    kf = [f"0%,6%{{{st};opacity:1}}"]
    for k in range(1, 7):
        kf.append(f"{6 + k * 4}%{{transform:translate({pts[k][0]:.0f}px,{pts[k][1]:.0f}px);opacity:1}}")
    kf.append(f"86%{{transform:translate({rest[0]:.0f}px,{rest[1]:.0f}px);opacity:1}}"
              f"91%{{transform:translate({rest[0]:.0f}px,{rest[1]:.0f}px);opacity:0}}"
              f"93%{{{st};opacity:0}}100%{{{st};opacity:1}}")
    css.append("@keyframes fly{" + "".join(kf) + "}.fly{opacity:0;animation:fly 10s infinite linear}")
    css.append("@keyframes hr{0%,30%{transform:translateY(74px)}46%,86%{transform:translateY(14px)}96%,100%{transform:translateY(74px)}}"
               ".hr{transform:translateY(74px);animation:hr 10s infinite cubic-bezier(.45,0,.2,1)}")
    parts.append(f'<g class="fly" stroke="{NAVY}" stroke-width="{2/BUB:.3g}">{bubble("codex", BUB)}</g>')

    css.append(REDUCE + "*{animation:none!important}.zz,.eyeC,.dust{opacity:0}.eyeO{opacity:1}"
               f".hm{{transform:translateY(4px)}}.hr{{transform:translateY(14px)}}"
               f".fly{{opacity:1;transform:translate({rest[0]}px,{rest[1]}px)}}}}")
    return css, [parts[0], parts[1], "\n".join(parts[2:])]


DESC = ("三张小卡。第一张：三个挨着的蜂巢格，每格一只蜜蜂，头顶分别是 Codex、Claude、Antigravity 的图标，"
        "标签“好几台电脑一起用”。第二张：一台落灰、结了蛛网的笔记本里睡着一只蜜蜂，它醒来后灰尘散掉、"
        "屏幕里的蜂蜜升起、开始干活，标签“闲置电脑别吃灰”。第三张：主力电脑的笔记本里是平静的蜂王，"
        "任务气泡顺着带箭头的虚线飞到另一台电脑的工蜂格子里，标签“给主力电脑减负”。")


def build(lang="zh"):
    en = lang == "en"
    h, ch = (H_EN, CH_EN) if en else (H, CH)
    css, illos = _scene()
    parts = [card(W, h), board(600, 200, W, h, opacity=".07")]
    for x in XS:
        parts.append(f'<rect x="{x}" y="{CY}" width="{CW}" height="{ch}" rx="14" fill="#ffffff" '
                     f'stroke="{NAVY}" stroke-opacity=".08"/>')
    parts += illos

    # ---- 标签（同一字号、中等字重）；英文太长，分两行 ----
    for i, x in enumerate(XS):
        lines = EN_LINES[i] if en else (LABELS[i],)
        for k, line in enumerate(lines):
            y = (EN_LBL_Y + k * EN_PITCH) if en else LBL_Y
            parts.append(f'<text x="{x+CW/2:g}" y="{y}" text-anchor="middle" font-family="{FONT}" '
                         f'font-size="{FS_LABEL}" font-weight="{W_LABEL}" fill="{NAVY}">{line}</text>')

    if en:
        svg = svg_doc(W, h, "Who HiveLAN is for", DESC_EN, "\n".join(parts), css="\n".join(css), defs_xml=defs())
        write("who-for-en.svg", svg)
    else:
        svg = svg_doc(W, H, "HiveLAN 适合谁", DESC, "\n".join(parts), css="\n".join(css), defs_xml=defs())
        write("who-for.svg", svg)


# ---- 英文版 who-for-en.svg（1200×428）：英文标签和 README_EN 的三条要点一致，太长就分两行，卡片加高 ----
EN_LINES = [("Several Macs,", "one team"), ("Put an idle", "Mac to work"), ("Lighten your", "main Mac")]
H_EN, CH_EN = 428, 368
EN_LBL_Y, EN_PITCH = 326, 36
DESC_EN = ("Three small cards. First: three honeycomb cells side by side, each with a bee, topped with the Codex, "
           "Claude and Antigravity icons, labeled “Several Macs, one team”. Second: a dusty laptop with cobwebs "
           "and a sleeping bee; the bee wakes up, the dust clears and honey rises on the screen as it starts working, "
           "labeled “Put an idle Mac to work”. Third: a calm queen on the main Mac's laptop sends a task bubble "
           "along a dotted arrow into a worker's cell on another Mac, labeled “Lighten your main Mac”.")


# ---- 手机版 who-for-mobile.svg（600 宽）：三张卡竖着排，每张左边插画、右边两行标签 ----
MW = 600
M_PAD, M_GAP, M_PH = 24, 16, 224          # 外边距、卡间距、每张卡高
M_LINES = [("好几台电脑", "一起用"), ("闲置电脑", "别吃灰"), ("给主力电脑", "减负")]
# 每幅插画在桌面坐标里的范围（左右半宽、上下 y），用来在手机卡片里居中
M_BOUNDS = [(120, 104, 254), (112, 124, 256), (140, 70, 256)]
M_ART_CX = M_PAD + 24 + 140               # 插画中心 x（最宽的右图半宽 140，离卡片左边 24）
M_TXT_X = M_ART_CX + 140 + 30             # 标签左边


def build_mobile(lang="zh"):
    en = lang == "en"
    css, illos = _scene()
    H_ = M_PAD * 2 + 3 * M_PH + 2 * M_GAP
    parts = [card(MW, H_), board(300, H_ // 2, MW, H_, opacity=".07")]
    for i, (g, (hw, y0, y1), lines) in enumerate(zip(illos, M_BOUNDS, EN_LINES if en else M_LINES)):
        top = M_PAD + i * (M_PH + M_GAP)
        parts.append(f'<rect x="{M_PAD}" y="{top}" width="{MW - 2 * M_PAD}" height="{M_PH}" rx="14" fill="#ffffff" '
                     f'stroke="{NAVY}" stroke-opacity=".08"/>')
        dx = M_ART_CX - (XS[i] + CW / 2)
        dy = top + M_PH / 2 - (y0 + y1) / 2
        parts.append(f'<g transform="translate({dx:g} {dy:g})">{g}</g>')
        mid = top + M_PH / 2
        for k, line in enumerate(lines):
            y = mid + (k - .5) * 42 + FS_LABEL * .36
            parts.append(f'<text x="{M_TXT_X}" y="{y:g}" font-family="{FONT}" font-size="{FS_LABEL}" '
                         f'font-weight="{W_LABEL}" fill="{NAVY}">{line}</text>')
    if en:
        assert max(text_w_en(l, FS_LABEL) for ls in EN_LINES for l in ls) + M_TXT_X <= MW - M_PAD - 16
        svg = svg_doc(MW, H_, "Who HiveLAN is for", DESC_EN.replace("Three small cards", "Three stacked cards"),
                      "\n".join(parts), css="\n".join(css), defs_xml=defs())
        write("who-for-en-mobile.svg", svg)
        return
    svg = svg_doc(MW, H_, "HiveLAN 适合谁", DESC.replace("三张小卡", "三张竖着排的小卡"), "\n".join(parts),
                  css="\n".join(css), defs_xml=defs())
    write("who-for-mobile.svg", svg)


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
