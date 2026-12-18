"""开始三步 start-steps.svg（1200×460）。

三块屏幕：① 主力电脑发一句话 ② 另一台粘贴一行 ③ 派出第一个任务。
12 秒一循环，当前那一步亮、其余淡到 60%（仍画着各自那一步的完整画面，像分镜），下面的序号圈依次变成琥珀色对勾（和主动画底部步骤条同一种样子）。
减少动态效果时：三块都亮，三个圈都打勾，气泡已经送进格子。
"""
from hive_art import (FONT, NAVY, HONEY, GREY, MUTED, RING, LINE, INK, REDUCE, defs, board, card,
                      honey_cell, worker, queen, bubble, check, svg_doc, write)

W, H = 1200, 460
PW, PH, PY = 340, 292, 26
XS = [30, 430, 830]
LABELS = ["主力电脑发一句话", "另一台粘贴一行", "派出第一个任务"]
LY = 396           # 标签行中线
FS = 34            # 标签字号
SX, SY, SW, SH = 152, 62, 304, 180   # 屏幕相对面板中心的半宽、顶边、宽、高


def monitor(cx, inner, screen_fill="#fffbf6"):
    x = cx - SW / 2
    bot = SY + SH
    return (f'<path d="M{cx-20:g} {bot}h40l8 30h-56Z" fill="#fffbf6" stroke-opacity=".85"/>'
            f'<rect x="{cx-58:g}" y="{bot+30}" width="116" height="8" rx="4" fill="#fffbf6" stroke-opacity=".85"/>'
            f'<rect x="{x:g}" y="{SY}" width="{SW}" height="{SH}" rx="12" fill="#fffbf6" stroke-opacity=".85"/>'
            f'<rect x="{x+9:g}" y="{SY+9}" width="{SW-18}" height="{SH-18}" rx="6" fill="{screen_fill}" '
            f'stroke-opacity=".25"/>{inner}')


def build():
    T = "12s infinite"
    css = []

    def kf(name, pts, prop="opacity"):
        return f"@keyframes {name}{{" + "".join(f"{p}{{{prop}:{v}}}" for p, v in pts) + "}"

    # 面板亮 / 淡。没轮到的面板淡到 .6（不是 .4），并且一直画着自己那一步的完整画面，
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
    # 面板 1：那句话只在循环开头短暂重打一遍
    css.append(kf("say", [("0%", 0), ("5%,98.5%", 1), ("100%", 0)]) + f".say{{animation:say {T}}}")
    # 面板 2：平时显示已粘贴好的命令；轮到它时清空，再一段段出现
    for j, s in enumerate((38, 43, 48)):
        css.append(kf(f"k{j}", [("0%,33%", 1), ("34%", 0), (f"{s}%", 0), (f"{s+2}%,100%", 1)]) + f".k{j}{{animation:k{j} {T}}}")
    css.append(kf("ok", [("0%,33%", 1), ("34%,56%", 0), ("59%,100%", 1)]) + f".ok{{animation:ok {T}}}")
    # 面板 3：平时气泡已在工蜂头顶、蜂蜜已升起；轮到它时回到蜂王头顶，再飞过去
    BQ, BC = (958, 158), (1070, 124)   # 气泡起点（蜂王头顶）、终点（工蜂头顶）
    q = lambda p: f"transform:translate({p[0]}px,{p[1]}px)"
    mid = ((BQ[0] + BC[0]) // 2, min(BQ[1], BC[1]) + 12)
    css.append(f"@keyframes fl{{0%,65%{{{q(BC)};opacity:1}}66%{{{q(BC)};opacity:0}}67%,70%{{{q(BQ)};opacity:0}}72%{{{q(BQ)};opacity:1}}"
               f"77%{{{q(mid)}}}82%,100%{{{q(BC)};opacity:1}}}}.fl{{{q(BC)};animation:fl {T} ease-in-out}}")
    css.append("@keyframes hr{0%,65%{transform:translateY(8px)}67%,80%{transform:translateY(74px)}90%,100%{transform:translateY(8px)}}"
               f".hr{{transform:translateY(8px);animation:hr {T}}}")
    css.append(REDUCE + "*{animation:none!important}.p1,.p2,.p3,.say,.k0,.k1,.k2,.ok,.fl,.s1d,.s2d,.s3d,.a1,.a2{opacity:1}"
               ".s1c,.s2c,.s3c,.s2u,.s3u{opacity:0}"
               f".fl{{transform:translate({BC[0]}px,{BC[1]}px)}}.hr{{transform:translateY(8px)}}}}")

    parts = [card(W, H), board(600, 230, W, H, opacity=".07")]

    # 面板底板
    for x in XS:
        parts.append(f'<rect x="{x}" y="{PY}" width="{PW}" height="{PH}" rx="14" fill="#ffffff" stroke="{NAVY}" stroke-opacity=".08"/>')

    # 面板之间的箭头
    ay = PY + PH / 2
    for i in range(2):
        x1, x2 = XS[i] + PW + 14, XS[i + 1] - 14
        for cls, col in (("", LINE), (f' class="a{i+1}"', HONEY)):
            parts.append(f'<g{cls} fill="none" stroke="{col}" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round">'
                         f'<path d="M{x1} {ay}H{x2}"/><path d="M{x2-8} {ay-8}L{x2} {ay}L{x2-8} {ay+8}"/></g>')

    # ① 主力电脑：对话窗口里一句话，右上角趴着蜂王
    c1 = XS[0] + PW // 2
    dots = "".join(f'<circle cx="{c1-SX+26+i*14}" cy="{SY+24}" r="4" stroke="none" fill="{c}"/>'
                   for i, c in enumerate(("#e7b0a3", "#efd39a", "#b9d6a8")))
    chat = (dots + f'<path d="M{c1-SX+18} {SY+40}H{c1+SX-18}" stroke-opacity=".12"/>'
            f'<rect x="{c1-SX+26}" y="{SY+56}" width="120" height="14" rx="7" fill="{LINE}" stroke="none"/>'
            f'<rect x="{c1-SX+26}" y="{SY+78}" width="80" height="14" rx="7" fill="{LINE}" stroke="none"/>'
            f'<g class="say"><rect x="{c1-134}" y="{SY+106}" width="268" height="50" rx="16" fill="{HONEY}" '
            f'fill-opacity=".25" stroke-width="1.8"/>'
            f'<text x="{c1}" y="{SY+141}" text-anchor="middle" font-family="{FONT}" font-size="28" '
            f'stroke="none" fill="{NAVY}">帮我装 HiveLAN…</text></g>')
    p1 = monitor(c1, chat) + f'<g transform="translate({c1+SX-28} {SY-14}) scale(.5)">{queen()}</g>'
    parts.append(f'<g class="p1" {INK}>{p1}</g>')

    # ② 另一台：终端里粘贴一行，左上角趴着抱纸条的工蜂
    c2 = XS[1] + PW // 2
    tx = c2 - SX + 28
    term = (f'<text x="{tx}" y="{SY+70}" font-family="ui-monospace, Menlo, Consolas, monospace" font-size="30" '
            f'font-weight="700" fill="{HONEY}" stroke="none">$</text>'
            + "".join(f'<rect class="k{j}" x="{x}" y="{SY+50}" width="{w}" height="14" rx="7" fill="#fffbf6" '
                      f'fill-opacity=".55" stroke="none"/>'
                      for j, (x, w) in enumerate(((tx + 30, 62), (tx + 100, 86), (tx + 194, 36))))
            + f'<rect x="{tx+30}" y="{SY+84}" width="120" height="14" rx="7" class="ok" fill="#fffbf6" fill-opacity=".3" stroke="none"/>'
            + f'<g class="ok">{check(tx+176, SY+91, 13, sw=3)}</g>'
            + f'<rect x="{tx+30}" y="{SY+116}" width="16" height="26" rx="2" fill="{HONEY}" stroke="none"/>')
    note = (f'<g transform="translate({c2-SX+62} {SY-34}) rotate(10)"><path d="M0 0h26l8 8v26H0Z" fill="#ffffff" stroke-width="2"/>'
            f'<path d="M26 0v8h8" fill="none" stroke-width="2"/><path d="M6 14h20M6 22h14" stroke-width="2" stroke-opacity=".45"/></g>')
    p2 = (monitor(c2, term, screen_fill=NAVY)
          + f'<g transform="translate({c2-SX+30} {SY-14}) scale(.8) translate(-33 -34) scale(1.38)">'
            f'<use href="#hl-flight"/><use href="#hl-feelers"/><use href="#hl-body"/><use href="#hl-smile"/></g>' + note)
    parts.append(f'<g class="p2" {INK}>{p2}</g>')

    # ③ 主力电脑：Orca 的 main-蜂王 窗口，蜂王把气泡派进工蜂格子
    c3 = XS[2] + PW // 2
    tab = (f'<path d="M{c3-SX+9} {SY+56}H{c3+SX-9}" stroke-opacity=".15"/>'
           f'<path d="M{c3-SX+22} {SY+56}V{SY+22}q0-8 8-8h148q8 0 8 8V{SY+56}" fill="#ffffff" stroke-opacity=".35"/>'
           f'<text x="{c3-SX+104}" y="{SY+46}" text-anchor="middle" font-family="{FONT}" font-size="28" '
           f'font-weight="600" stroke="none" fill="{NAVY}">main-蜂王</text>')
    win = (tab + f'<g transform="translate({c3-62} {SY+120}) scale(.72)">{queen()}</g>'
           f'<g transform="translate({c3+70} {SY+118}) scale(.6)">{honey_cell(cls="hr", inner=worker())}</g>')
    p3 = monitor(c3, win) + f'<g class="fl">{bubble("codex", 2.1)}</g>'
    parts.append(f'<g class="p3" {INK}>{p3}</g>')

    # 序号圈 + 标签
    for i, (x, label) in enumerate(zip(XS, LABELS), 1):
        r = 20
        tw = len(label) * FS
        gx = x + PW / 2 - (2 * r + 14 + tw) / 2
        ccx, tx_ = gx + r, gx + 2 * r + 14
        ty = LY + FS * .36
        t = f'font-family="{FONT}" font-size="{FS}"'
        if i > 1:
            # 还没轮到：灰蓝色（#5b6275）整组淡到 .7，比原来的浅米灰对比更足
            parts.append(f'<g class="s{i}u"><g opacity=".7"><circle cx="{ccx:g}" cy="{LY}" r="{r-1}" fill="none" stroke="{GREY}" stroke-width="2.5"/>'
                         f'<text x="{ccx:g}" y="{LY+10}" text-anchor="middle" font-family="{FONT}" font-size="28" fill="{GREY}">{i}</text>'
                         f'<text x="{tx_:g}" y="{ty:g}" {t} fill="{GREY}">{label}</text></g></g>')
        parts.append(f'<g class="s{i}c"><circle cx="{ccx:g}" cy="{LY}" r="{r}" fill="{NAVY}"/>'
                     f'<text x="{ccx:g}" y="{LY+10}" text-anchor="middle" font-family="{FONT}" font-size="28" font-weight="600" fill="#fffbf6">{i}</text>'
                     f'<text x="{tx_:g}" y="{ty:g}" {t} font-weight="600" fill="{NAVY}">{label}</text></g>')
        parts.append(f'<g class="s{i}d">{check(ccx, LY, r, sw=4.2)}'
                     f'<text x="{tx_:g}" y="{ty:g}" {t} font-weight="600" fill="{GREY}">{label}</text></g>')

    svg = svg_doc(W, H, "HiveLAN 开始三步",
                  "三块屏幕依次亮起。第一步“主力电脑发一句话”：主力电脑的对话窗口里发出“帮我装 HiveLAN…”。"
                  "第二步“另一台粘贴一行”：另一台电脑的终端里粘贴一行命令，旁边的蜜蜂抱着纸条。"
                  "第三步“派出第一个任务”：在 Orca 的 main-蜂王 窗口里，蜂王把一个 Codex 气泡派给工蜂，工蜂格子里的蜂蜜升起。"
                  "下面的序号圈依次变成对勾。",
                  "\n".join(parts), css="\n".join(css), defs_xml=defs())
    write("start-steps.svg", svg)


if __name__ == "__main__":
    build()
