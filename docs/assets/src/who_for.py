"""适合谁 who-for.svg（1200×400）：三张小卡。

左：好几台电脑一起用 —— 三个挨着的蜂巢格，各有一只工蜂和一个 AI 气泡。
中：闲置电脑别吃灰 —— 落灰的笔记本上睡着一只蜜蜂，循环里醒来，屏幕里的蜂蜜升起（开始干活）。
右：给主力电脑减负 —— 笔记本里是平静的蜂王，任务气泡顺着虚线飞到工蜂格子里。
动画 10 秒一循环；减少动态效果时停在"醒着、蜂蜜满、气泡已送到"的画面。
"""
from hive_art import (FONT, NAVY, GREY, MUTED, LINE, INK, REDUCE, defs, board, card,
                      honey_cell, worker, queen, bubble, svg_doc, write)

W, H = 1200, 400
CW, CH, CY = 360, 340, 30
XS = [36, 420, 804]
LABELS = ["好几台电脑一起用", "闲置电脑别吃灰", "给主力电脑减负"]

SLEEPY = ('<g transform="translate(-33 -34) scale(1.38)"><use href="#hl-wings"/><use href="#hl-feelers"/>'
          '<use href="#hl-body"/><path class="eyeC" fill="none" stroke-width="1.6" d="M34.6 27.6q3.4 2.6 6.8 0"/>'
          '<use class="eyeO" href="#hl-smile"/></g>')


def laptop(cx, top, sw, sh, inner=""):
    """线稿笔记本：屏幕 sw×sh，底座比屏幕宽一些。"""
    x = cx - sw / 2
    bw = sw + 44
    return (f'<g stroke-opacity=".85"><rect x="{x:g}" y="{top:g}" width="{sw:g}" height="{sh:g}" rx="10" fill="#fffbf6"/>'
            f'<rect x="{x+8:g}" y="{top+8:g}" width="{sw-16:g}" height="{sh-16:g}" rx="5" fill="#fffbf6" stroke-opacity=".25"/>'
            f'</g>{inner}<g stroke-opacity=".85">'
            f'<path d="M{cx-bw/2:g} {top+sh+2:g}H{cx+bw/2:g}l-6 12H{cx-bw/2+6:g}Z" fill="#fffbf6"/>'
            f'<path d="M{cx-18:g} {top+sh+2:g}v3h36v-3" fill="none" stroke-width="1.6"/></g>')


def build():
    css = [
        # 中间：睡 → 醒 → 再睡
        "@keyframes zz{0%,28%{opacity:1}34%,86%{opacity:0}92%,100%{opacity:1}}.zz{animation:zz 10s infinite}",
        "@keyframes ec{0%,30%{opacity:1}31%,88%{opacity:0}89%,100%{opacity:1}}.eyeC{animation:ec 10s infinite}",
        "@keyframes eo{0%,30%{opacity:0}31%,88%{opacity:1}89%,100%{opacity:0}}.eyeO{opacity:0;animation:eo 10s infinite}",
        "@keyframes du{0%,30%{opacity:.55}40%,86%{opacity:0}94%,100%{opacity:.55}}.dust{animation:du 10s infinite}",
        "@keyframes hm{0%,34%{transform:translateY(74px)}56%,86%{transform:translateY(4px)}96%,100%{transform:translateY(74px)}}"
        ".hm{transform:translateY(74px);animation:hm 10s infinite cubic-bezier(.45,0,.2,1)}",
        # 右边：气泡沿虚线飞过去
        "@keyframes fly{0%,12%{transform:translate(1000px,104px);opacity:0}16%{opacity:1;transform:translate(1000px,104px)}"
        "30%{transform:translate(1050px,84px)}44%,84%{transform:translate(1086px,112px);opacity:1}90%,100%{transform:translate(1086px,112px);opacity:0}}"
        ".fly{opacity:0;animation:fly 10s infinite ease-in-out}",
    ]
    css.append(REDUCE + "*{animation:none!important}.zz,.eyeC,.dust{opacity:0}.eyeO{opacity:1}"
               ".hm{transform:translateY(4px)}.fly{opacity:1;transform:translate(1086px,112px)}}")

    parts = [card(W, H), board(600, 200, W, H, opacity=".07")]
    for x in XS:
        parts.append(f'<rect x="{x}" y="{CY}" width="{CW}" height="{CH}" rx="14" fill="#ffffff" '
                     f'stroke="{NAVY}" stroke-opacity=".08"/>')

    # 左卡：三个挨着的格子
    cx = XS[0] + CW / 2
    s = .8
    dx = 55.43 * 2 * s
    levels = [12, -6, 30]
    brands = ["codex", "claude", "antigravity"]
    left = []
    for i in range(3):
        x = cx + (i - 1) * dx
        left.append(f'<g transform="translate({x:g} 196) scale({s:g})">'
                    f'{honey_cell(level=levels[i], inner=worker())}</g>')
        left.append(f'<g transform="translate({x:g} 116)">{bubble(brands[i], 2.5)}</g>')
    parts.append(f'<g {INK}>{"".join(left)}</g>')

    # 中卡：落灰的笔记本，蜜蜂醒来后屏幕里的蜂蜜升起（这台电脑开始干活）
    lx = XS[1] + CW // 2
    dust = "".join(f'<circle cx="{lx+dx_:g}" cy="{dy:g}" r="{r:g}"/>' for dx_, dy, r in [
        (-78, 113, 2.6), (-52, 117, 2), (-26, 112, 2.4), (4, 117, 1.8), (30, 113, 2.6), (58, 117, 2), (80, 112, 2.2),
        (-96, 243, 2.2), (-50, 245, 2.6), (22, 243, 2), (70, 245, 2.4), (110, 244, 2)])
    honey = (f'<clipPath id="scr"><rect x="{lx-92}" y="108" width="184" height="120" rx="5"/></clipPath>'
             f'<g clip-path="url(#scr)"><g transform="translate({lx} 168)"><g class="hm">'
             f'<path d="M-100 0C-40 -12 40 12 100 0V200H-100Z" fill="#eda94a" stroke="none"/></g></g></g>')
    mid = laptop(lx, 100, 200, 136,
                 inner=honey + f'<g transform="translate({lx-8} 170) scale(1.05)">{SLEEPY}</g>')
    zz = (f'<g class="zz" font-family="{FONT}" font-weight="600" fill="{MUTED}" stroke="none">'
          f'<text x="{lx+30}" y="150" font-size="28">z</text><text x="{lx+52}" y="130" font-size="22">z</text></g>')
    parts.append(f'<g {INK}>{mid}<g class="dust" fill="{GREY}" stroke="none" opacity=".55">{dust}</g>{zz}</g>')

    # 右卡：蜂王的笔记本 —— 虚线 —— 工蜂格子
    rx = XS[2] + 128
    right = laptop(rx, 102, 176, 122, inner=f'<g transform="translate({rx+2} 164) scale(.66)">{queen()}</g>')
    path = f'M{rx+72} 100Q1040 74 1086 104'
    parts.append(f'<path d="{path}" fill="none" stroke="{LINE}" stroke-width="2.5" stroke-dasharray="2 9" stroke-linecap="round"/>')
    parts.append(f'<g {INK}>{right}<g transform="translate(1086 176) scale(.72)">'
                 f'{honey_cell(level=-14, inner=worker())}</g>'
                 f'<g class="fly">{bubble("codex", 2.3)}</g></g>')

    # 标签
    for x, label in zip(XS, LABELS):
        parts.append(f'<text x="{x+CW/2:g}" y="{CY+CH-30}" text-anchor="middle" font-family="{FONT}" '
                     f'font-size="36" font-weight="600" fill="{NAVY}">{label}</text>')

    svg = svg_doc(W, H, "HiveLAN 适合谁",
                  "三张小卡。第一张：三个挨着的蜂巢格，每格一只蜜蜂，头顶分别是 Codex、Claude、Antigravity 的图标，"
                  "标签“好几台电脑一起用”。第二张：一台落灰的笔记本里睡着一只蜜蜂，它醒来后屏幕里的蜂蜜升起、开始干活，"
                  "标签“闲置电脑别吃灰”。第三张：笔记本里是平静的蜂王，任务气泡顺着虚线飞到另一台电脑的工蜂那里，"
                  "标签“给主力电脑减负”。",
                  "\n".join(parts), css="\n".join(css), defs_xml=defs())
    write("who-for.svg", svg)


if __name__ == "__main__":
    build()
