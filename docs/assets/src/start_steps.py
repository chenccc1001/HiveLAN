"""开始三步 start-steps.svg（1200×404）。

三台同一画法的笔记本：① 主力电脑发一句话 ② 另一台粘贴一行 ③ 看第一次派活。
每台笔记本屏幕右上角趴着一只蜜蜂，位置完全一样：主力电脑是戴王冠的蜂王，另一台是工蜂。
12 秒一循环，当前那一步亮、其余淡到 60%（仍画着各自那一步的完整画面，像分镜），
下面的序号圈依次变成琥珀色对勾（和主动画底部步骤条同一种样子）。
减少动态效果时：三块都亮，三个圈都打勾，气泡已经送进格子。
英文版 start-steps-en.svg / start-steps-en-mobile.svg：同一套分镜，屏幕里的话和步骤名换成英文（步骤名两行）。
"""
from hive_art import (FONT, NAVY, HONEY, GREY, LINE, CREAM, REDUCE, LW, LW_FINE, BEE_SMALL,
                      FS_LABEL, FS_BODY, W_CURRENT, defs, board, card, cell, bee, laptop, screen_box,
                      bubble, check, latin_hyphen, text_w_en, svg_doc, write, keep, dark_mode)

W, H = 1200, 404
PW, PH, PY = 352, 276, 24
XS = [24, 424, 824]
LABELS = ["主力电脑发一句话", "另一台粘贴一行", "看第一次派活"]
LY = 352           # 标签行中线
LW_, LH_ = 264, 170          # 笔记本屏幕（大号，比例和 who-for 的一样）
TOP = PY + 66                # 笔记本屏幕顶边：整台（含趴着的蜜蜂，共约 220 高）在面板里上下居中
BUB = 2.3


def perch(cx, kind):
    """趴在屏幕右上角的蜜蜂（三张卡同一位置）。"""
    return bee(cx + LW_ / 2 - 40, TOP - 12, BEE_SMALL, kind)


def _scene(lang="zh"):
    """三块分镜（按桌面版坐标画好，各自包在 .p1/.p2/.p3 里）和共用的动画 CSS。返回 (css 列表, [p1, p2, p3])。"""
    T = "12s infinite"
    css = []

    def kf(name, pts, prop="opacity"):
        return f"@keyframes {name}{{" + "".join(f"{p}{{{prop}:{v}}}" for p, v in pts) + "}"

    # 面板亮 / 淡。没轮到的面板淡到 .6，并且一直画着自己那一步的完整画面，
    # 像分镜一样——访客什么时候滚到这里，三块都不是空的；轮到哪块，哪块亮起并重演一遍。
    DIM = .6
    css.append(kf("p1", [("0%,32%", 1), ("34%,88%", DIM), ("91%,100%", 1)]) + f".p1{{animation:p1 {T}}}")
    css.append(kf("p2", [("0%,32%", DIM), ("34%,64%", 1), ("67%,88%", DIM), ("91%,97%", 1), ("99%,100%", DIM)])
               + f".p2{{opacity:{DIM};animation:p2 {T}}}")
    css.append(kf("p3", [("0%,64%", DIM), ("67%,97%", 1), ("99%,100%", DIM)]) + f".p3{{opacity:{DIM};animation:p3 {T}}}")
    # 序号圈：u 未到 / c 进行中 / d 完成
    spans = [(0, 33), (33, 66), (66, 90)]
    for i, (a, b) in enumerate(spans, 1):
        if i > 1:
            css.append(kf(f"s{i}u", [(f"0%,{a-.5}%", 1), (f"{a+.5}%,97.5%", 0), ("98.5%,100%", 1)]) + f".s{i}u{{animation:s{i}u {T}}}")
            css.append(kf(f"s{i}c", [(f"0%,{a-.5}%", 0), (f"{a+.5}%,{b-.5}%", 1), (f"{b+.5}%,100%", 0)]) + f".s{i}c{{opacity:0;animation:s{i}c {T}}}")
        else:
            css.append(kf("s1c", [("0%,32.5%", 1), ("33.5%,97.5%", 0), ("98.5%,100%", 1)]) + f".s1c{{animation:s1c {T}}}")
        css.append(kf(f"s{i}d", [(f"0%,{b-.5}%", 0), (f"{b+.5}%,97.5%", 1), ("98.5%,100%", 0)]) + f".s{i}d{{opacity:0;animation:s{i}d {T}}}")
    for i, b in ((1, 33), (2, 66)):
        css.append(kf(f"a{i}", [(f"0%,{b-.5}%", 0), (f"{b+.5}%,97.5%", 1), ("98.5%,100%", 0)]) + f".a{i}{{opacity:0;animation:a{i} {T}}}")
    # 面板 1：那句话一开始就在（第 0 帧不空），轮到它时轻轻"发出去"一次
    css.append("@keyframes say{0%,2%{transform:translateY(0)}5%{transform:translateY(-6px)}8%,100%{transform:translateY(0)}}"
               f".say{{animation:say {T} ease-in-out}}")
    # 面板 2：平时显示已粘贴好的命令；轮到它时清空，再一段段出现
    for j, s in enumerate((38, 43, 48)):
        css.append(kf(f"k{j}", [("0%,33%", 1), ("34%", 0), (f"{s}%", 0), (f"{s+2}%,100%", 1)]) + f".k{j}{{animation:k{j} {T}}}")
    css.append(kf("ok", [("0%,33%", 1), ("34%,56%", 0), ("59%,100%", 1)]) + f".ok{{animation:ok {T}}}")

    parts = []

    pill = lambda x, y, w, fill=LINE, op="1", cls="": (
        f'<rect{(" class=" + chr(34) + cls + chr(34)) if cls else ""} x="{x:g}" y="{y:g}" width="{w}" height="12" rx="6" '
        f'fill="{fill}" fill-opacity="{op}"/>')

    # ① 主力电脑：对话窗口里一句话；右上角趴着蜂王
    c1 = XS[0] + PW / 2
    ix, iy, iw, ih = screen_box(c1, TOP, LW_, LH_)
    dots = "".join(f'<circle cx="{ix+18+i*14:g}" cy="{iy+17:g}" r="4" fill="{c}"/>'
                   for i, c in enumerate(("#e7b0a3", "#efd39a", "#b9d6a8")))
    bw = 238
    chat = (dots + f'<path d="M{ix:g} {iy+32:g}h{iw:g}" stroke="{NAVY}" stroke-opacity=".12" stroke-width="{LW_FINE}"/>'
            + pill(ix + 16, iy + 46, 120) + pill(ix + 16, iy + 66, 80)
            + f'<g class="say"><rect x="{c1-bw/2:g}" y="{iy+90:g}" width="{bw}" height="46" rx="16" fill="{HONEY}" '
              f'fill-opacity=".22" stroke="{HONEY}" stroke-width="{LW_FINE}"/>'
              f'<text x="{c1:g}" y="{iy+123:g}" text-anchor="middle" font-family="{FONT}" font-size="{FS_BODY}" '
              f'fill="{NAVY}">{"Install HiveLAN" if lang == "en" else "帮我装 HiveLAN"}</text></g>')
    p1 = laptop(c1, TOP, LW_, LH_, inner=chat)[0] + perch(c1, "queen")
    parts.append(f'<g class="p1">{p1}</g>')

    # ② 另一台：终端里粘贴一行；右上角趴着工蜂
    c2 = XS[1] + PW / 2
    ix, iy, iw, ih = screen_box(c2, TOP, LW_, LH_)
    tx = ix + 22
    term = (f'<text x="{tx:g}" y="{iy+52:g}" font-family="ui-monospace, Menlo, Consolas, monospace" font-size="30" '
            f'font-weight="700" fill="{HONEY}">$</text>'
            + "".join(pill(x, iy + 34, w, keep(CREAM), ".6", f"k{j}")
                      for j, (x, w) in enumerate(((tx + 30, 62), (tx + 100, 76), (tx + 184, 30))))
            + pill(tx + 30, iy + 70, 110, keep(CREAM), ".35", "ok")
            + f'<g class="ok">{check(tx+164, iy+76, 13, sw=3)}</g>'
            + f'<rect x="{tx+30:g}" y="{iy+100:g}" width="15" height="24" rx="2" fill="{HONEY}"/>')
    p2 = laptop(c2, TOP, LW_, LH_, inner=term, screen=NAVY)[0] + perch(c2, "flight")
    parts.append(f'<g class="p2">{p2}</g>')

    # ③ 主力电脑：Orca 的 main-蜂王 窗口，一条派活消息，Codex 气泡飞进工蜂格子；右上角趴着蜂王
    c3 = XS[2] + PW / 2
    ix, iy, iw, ih = screen_box(c3, TOP, LW_, LH_)
    # 英文名长一点：标签靠左、加宽，工蜂格子往右让，免得气泡碰到标签
    chat_name, tx3, tw, gr = ("main-queen", 6, 158, 48) if lang == "en" else ("main-蜂王", 12, 132, 56)
    tab = (f'<path d="M{ix:g} {iy+42:g}h{iw:g}" stroke="{NAVY}" stroke-opacity=".12" stroke-width="{LW_FINE}"/>'
           f'<path d="M{ix+tx3:g} {iy+42:g}V{iy+14:g}q0-6 6-6h{tw}q6 0 6 6V{iy+42:g}" fill="#ffffff" '
           f'stroke="{NAVY}" stroke-opacity=".3" stroke-width="{LW_FINE}"/>'
           f'<text x="{ix+tx3+6+tw/2:g}" y="{iy+35:g}" text-anchor="middle" font-family="{FONT}" font-size="{FS_BODY}" '
           f'font-weight="500" fill="{NAVY}">{latin_hyphen(chat_name)}</text>')
    gx, gy = ix + iw - gr, iy + ih - 50          # 工蜂格子中心
    msg = (pill(ix + 16, iy + 62, 86) +
           f'<rect x="{ix+16:g}" y="{iy+84:g}" width="104" height="36" rx="13" fill="{HONEY}" fill-opacity=".22" '
           f'stroke="{HONEY}" stroke-width="{LW_FINE}"/>' + pill(ix + 30, iy + 96, 62, HONEY, ".55"))
    BQ, BC = (ix + 112, iy + 84), (gx, gy - 66)       # 气泡起点（派活消息右上）、终点（工蜂头顶）
    win = tab + msg + cell(gx, gy, cls="hr")
    p3 = laptop(c3, TOP, LW_, LH_, inner=win)[0] + perch(c3, "queen")
    p3 += f'<g class="fl" stroke="{NAVY}">{bubble("codex", BUB)}</g>'
    parts.append(f'<g class="p3">{p3}</g>')
    q = lambda p: f"transform:translate({p[0]:g}px,{p[1]:g}px)"
    mid = ((BQ[0] + BC[0]) / 2, (BQ[1] + BC[1]) / 2 + 4)   # 近乎直线，避开标签页
    css.append(f"@keyframes fl{{0%,65%{{{q(BC)};opacity:1}}66%{{{q(BC)};opacity:0}}67%,70%{{{q(BQ)};opacity:0}}72%{{{q(BQ)};opacity:1}}"
               f"77%{{{q(mid)}}}82%,100%{{{q(BC)};opacity:1}}}}.fl{{{q(BC)};animation:fl {T} ease-in-out}}")
    css.append("@keyframes hr{0%,65%{transform:translateY(20px)}67%,80%{transform:translateY(74px)}90%,100%{transform:translateY(20px)}}"
               f".hr{{transform:translateY(20px);animation:hr {T}}}")
    css.append(REDUCE + "*{animation:none!important}.p1,.p2,.p3,.k0,.k1,.k2,.ok,.fl,.s1d,.s2d,.s3d,.a1,.a2{opacity:1}"
               ".s1c,.s2c,.s3c,.s2u,.s3u{opacity:0}.say{transform:none}"
               f".fl{{{q(BC)}}}.hr{{transform:translateY(20px)}}}}")
    return css, parts


R_NUM = 19   # 序号圈半径


def _marker(i, label, ccx, cy, pitch=36):
    """序号圈 + 标签（三种状态叠在一起，由动画切换）：未到和已完成用常规字重的灰蓝色（对比度约 6:1），
    只有当前这步加粗、用深蓝。(ccx, cy) 是圈心，标签紧跟在圈右边。"""
    r = R_NUM
    tx_ = ccx + r + 14
    ty = cy + FS_LABEL * .36
    if isinstance(label, tuple):      # 英文：两行，圈在两行中间
        ty = cy - pitch / 2 + FS_LABEL * .36
        label = "".join(f'<tspan x="{tx_:g}" dy="{0 if k == 0 else pitch}">{l}</tspan>' for k, l in enumerate(label))
    t = f'font-family="{FONT}" font-size="{FS_LABEL}"'
    n = f'x="{ccx:g}" y="{cy+10:g}" text-anchor="middle" font-family="{FONT}" font-size="{FS_BODY}"'
    out = []
    if i > 1:
        out.append(f'<g class="s{i}u"><circle cx="{ccx:g}" cy="{cy:g}" r="{r-1}" fill="none" stroke="{GREY}" stroke-width="2"/>'
                   f'<text {n} fill="{GREY}">{i}</text>'
                   f'<text x="{tx_:g}" y="{ty:g}" {t} fill="{GREY}">{label}</text></g>')
    out.append(f'<g class="s{i}c"><circle cx="{ccx:g}" cy="{cy:g}" r="{r}" fill="{NAVY}"/>'
               f'<text {n} font-weight="{W_CURRENT}" fill="{CREAM}">{i}</text>'
               f'<text x="{tx_:g}" y="{ty:g}" {t} font-weight="{W_CURRENT}" fill="{NAVY}">{label}</text></g>')
    out.append(f'<g class="s{i}d">{check(ccx, cy, r, sw=4)}'
               f'<text x="{tx_:g}" y="{ty:g}" {t} fill="{GREY}">{label}</text></g>')
    return out


DESC = ("三台笔记本依次亮起。第一步“主力电脑发一句话”：主力电脑（屏幕角上趴着蜂王）的对话窗口里发出“帮我装 HiveLAN”。"
        "第二步“另一台粘贴一行”：另一台电脑（屏幕角上趴着工蜂）的终端里粘贴一行命令，出现对勾。"
        "第三步“看第一次派活”：回到主力电脑，在 Orca 的 main-蜂王 窗口里，一个 Codex 气泡从派活消息飞进工蜂格子，"
        "格子里的蜂蜜升起。")


def build(lang="zh"):
    en = lang == "en"
    h = H_EN if en else H
    css, panels = _scene(lang)
    parts = [card(W, h), board(600, 200, W, h, opacity=".07")]

    # 面板底板
    for x in XS:
        parts.append(f'<rect x="{x}" y="{PY}" width="{PW}" height="{PH}" rx="14" fill="#ffffff" stroke="{NAVY}" stroke-opacity=".08"/>')

    # 面板之间的箭头
    ay = TOP + LH_ / 2
    for i in range(2):
        x1, x2 = XS[i] + PW + 10, XS[i + 1] - 10
        for cls, col in (("", LINE), (f' class="a{i+1}"', HONEY)):
            parts.append(f'<g{cls} fill="none" stroke="{col}" stroke-width="{LW}" stroke-linecap="round" stroke-linejoin="round">'
                         f'<path d="M{x1} {ay}H{x2}"/><path d="M{x2-8} {ay-8}L{x2} {ay}L{x2-8} {ay+8}"/></g>')
    parts += panels

    for i, (x, label) in enumerate(zip(XS, EN_LABELS if en else LABELS), 1):
        tw = max(text_w_en(l, FS_LABEL, W_CURRENT) for l in label) if en else len(label) * FS_LABEL
        gx_ = x + PW / 2 - (2 * R_NUM + 14 + tw) / 2
        parts += _marker(i, label, gx_ + R_NUM, EN_LY if en else LY)

    if en:
        svg = svg_doc(W, h, "HiveLAN in three steps", DESC_EN + " Below, the numbered circles turn into checkmarks one by one.",
                      "\n".join(parts), css="\n".join(css), defs_xml=defs())
        write("start-steps-en.svg", svg)
        return
    svg = svg_doc(W, H, "HiveLAN 开始三步", DESC + "下面的序号圈依次变成对勾。",
                  "\n".join(parts), css="\n".join(css), defs_xml=defs())
    write("start-steps.svg", svg)


# ---- 英文版 start-steps-en.svg（1200×424）：步骤名是 README_EN 三个步骤标题的短写，太长分两行 ----
EN_LABELS = [("Send a message", "on the main one"), ("Paste one line", "on the other one"),
             ("Watch the first", "task start")]
H_EN, EN_LY = 424, 362
DESC_EN = ("Three laptops light up in turn. Step 1, “Send a message on the main one”: on the main computer (a queen "
           "perched on the screen corner), the chat window sends “Install HiveLAN”. Step 2, “Paste one line on the "
           "other one”: on the other computer (a worker bee perched on the corner), one command is pasted into its "
           "terminal and a checkmark appears. Step 3, “Watch the first task start”: back on the main computer, in Orca's main-queen "
           "window, a Codex bubble flies from the task message into the worker's cell and the honey rises.")


# ---- 手机版 start-steps-mobile.svg（600×600）：三步竖着排，像一条时间线 ----
# 每步一行：左边「序号圈 + 步骤名」，右边一块白底面板放缩小的笔记本（整块分镜缩放 M_S）；
# 序号圈之间用竖线连起来（轮到下一步时变成蜂蜜色）。左右排而不是上下排，整张高度约为原来的 60%，
# 手机上约 360px，不再占满一屏。步骤名仍是 28px（手机上约 17px）；屏幕里的小字只是示意。
MW = 600
M_PAD = 24
M_CX = M_PAD + 40                 # 序号圈和时间线的 x
M_PW = 224                        # 面板宽（英文两行步骤名最长约 242，面板放在它右边）
M_PX = MW - M_PAD - M_PW          # 面板左边
M_PH = 172                        # 面板高 = 一行的高度
M_GAP = 18                        # 行与行之间
M_S = .7                          # 分镜缩放
ART_Y0, ART_Y1 = TOP - 37, TOP + LH_ + 12   # 一块分镜在桌面坐标里的上下范围（含趴着的蜜蜂和底座）


def build_mobile(lang="zh"):
    en = lang == "en"
    css, panels = _scene(lang)
    H_ = M_PAD * 2 + 3 * M_PH + 2 * M_GAP
    parts = [card(MW, H_), board(300, H_ // 2, MW, H_, opacity=".07")]
    tops = [M_PAD + i * (M_PH + M_GAP) for i in range(3)]
    # 时间线：圈 i 下沿 → 圈 i+1 上沿；底下一条浅线，上面一条蜂蜜色的（a1/a2 与桌面版箭头同一个动画）
    for i in range(2):
        y1 = tops[i] + M_PH / 2 + R_NUM + 10
        y2 = tops[i + 1] + M_PH / 2 - R_NUM - 10
        for cls, col in (("", "#ebe5db"), (f' class="a{i+1}"', HONEY)):
            parts.append(f'<g{cls} fill="none" stroke="{col}" stroke-width="{LW}" stroke-linecap="round" stroke-linejoin="round">'
                         f'<path d="M{M_CX} {y1:g}V{y2:g}"/><path d="M{M_CX-8} {y2-8:g}L{M_CX} {y2:g}L{M_CX+8} {y2-8:g}"/></g>')
    for i, (g, label, top) in enumerate(zip(panels, EN_LABELS if en else LABELS, tops), 1):
        parts.append(f'<rect x="{M_PX}" y="{top}" width="{M_PW}" height="{M_PH}" rx="14" fill="#ffffff" '
                     f'stroke="{NAVY}" stroke-opacity=".08"/>')
        # 把桌面坐标里这一块分镜的中心挪到面板中心，再缩放
        ox, oy = XS[i - 1] + PW / 2, (ART_Y0 + ART_Y1) / 2
        cx, cy = M_PX + M_PW / 2, top + M_PH / 2
        parts.append(f'<g transform="translate({cx:g} {cy:g}) scale({M_S}) translate({-ox:g} {-oy:g})">{g}</g>')
        parts += _marker(i, label, M_CX, top + M_PH / 2)
    if en:
        svg = svg_doc(MW, H_, "HiveLAN in three steps", DESC_EN + " On the left, the numbered circles turn into checkmarks one by one.",
                      "\n".join(parts), css="\n".join(css), defs_xml=defs())
        write("start-steps-en-mobile.svg", svg)
        return
    svg = svg_doc(MW, H_, "HiveLAN 开始三步", DESC + "左边的序号圈依次变成对勾。",
                  "\n".join(parts), css="\n".join(css), defs_xml=defs())
    write("start-steps-mobile.svg", svg)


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
