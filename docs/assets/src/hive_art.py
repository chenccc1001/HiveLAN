"""HiveLAN 插图公共部件：颜色、蜂巢格、线稿蜜蜂、气泡、品牌图标。

所有生成脚本都从这里取部件，保证整套图是同一只蜜蜂、同一种线条。
路径一律相对于本文件，不写任何本机绝对路径。
"""
from pathlib import Path

SRC = Path(__file__).resolve().parent
ASSETS = SRC.parent  # docs/assets/

# ---- 颜色 ----
CREAM = "#fffbf6"    # 卡片底 / 米色
NAVY = "#1d2233"     # 线稿、主文字
HONEY = "#eda94a"    # 蜂蜜、强调、完成
GREY = "#5b6275"     # 次要文字
MUTED = "#b8b2a7"    # 未进行的文字
RING = "#c9c2b6"     # 未进行的圆圈描边
LINE = "#d9d3c9"     # 连接线
DARK_TEXT = "#f3ede3"  # 深色模式字标文字

FONT = ('-apple-system, &quot;PingFang SC&quot;, &quot;Hiragino Sans GB&quot;, '
        '&quot;Microsoft YaHei&quot;, &quot;Noto Sans CJK SC&quot;, sans-serif')

# 蜂巢格（半径 64）与它的内侧裁剪
CELL_D = "M0 -64L55.43 -32V32L0 64 -55.43 32V-32Z"
CLIP_D = "M0 -63L54.56 -31.5V31.5L0 63 -54.56 31.5V-31.5Z"
# 一层蜂蜜（带波浪的顶边），用 translateY 控制高低
WAVE = '<path d="M-60 0C-14 -13 12 13 60 0V140H-60Z" fill="#eda94a" stroke="none"/>'

# 线稿蜜蜂部件（坐标系约 0..56 × 0..42）
BEE_DEFS = '''<path id="hl-wings" fill="#fffbf6" fill-opacity=".93" d="M26 22C34 2 17 2 20 13L24 22Z M25 22C15 1 1 13 12 20Q17 23 25 22Z"/>
<path id="hl-flight" fill="#fffbf6" fill-opacity=".93" d="M26 22C35 2 20 0 21 11L24 22Z M25 22C21 -5 3 5 13 16Q17 20 25 22Z"/>
<g id="hl-feelers" fill="none"><path d="M32 20Q32 15 29 13M38 20Q39 14 43 13"/><circle cx="29" cy="13" r=".8"/><circle cx="43" cy="13" r=".8"/></g>
<g id="hl-body"><path d="M6 27L1 29 6 31Z"/><ellipse cx="20" cy="29" rx="15" ry="10" fill="#fffbf6"/><path stroke="none" d="M13 20Q8 29 13 38L18 39Q13 29 18 19Z M21 19Q16 29 21 39L25 38Q20 29 25 20Z"/><circle cx="35" cy="28" r="9" fill="#fffbf6"/></g>
<circle id="hl-smile" cx="38" cy="27" r="1.8" stroke="none"/>
<g id="hl-royal"><path d="M1 29L7 26C16 15 39 15 41 28C41 41 15 43 7 32Z" fill="#eda94a"/><path stroke="none" d="M15 21Q9 29 15 37L20 39Q14 29 20 19Z M25 18Q19 29 25 39L30 38Q24 29 30 18Z"/><circle cx="43" cy="28" r="9.5" fill="#fffbf6"/><circle cx="46" cy="27" r="1.9" stroke="none"/></g>
<path id="hl-tiara" fill="#eda94a" d="M35 16L32 5 40 10 43 3 47 10 54 5 51 16Z"/>'''

CELL_DEFS = f'''<path id="cell" d="{CELL_D}"/>
<clipPath id="hc"><path d="{CLIP_D}"/></clipPath>'''

# 线稿描边的统一属性（放在外层 <g> 上，部件继承）
INK = f'fill="{NAVY}" stroke="{NAVY}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"'

# 工蜂 / 蜂王在一个蜂巢格中心的摆放（和主动画一模一样）
BEE_T = "translate(-33 -34) scale(1.38)"
QUEEN_T = "translate(-53 -43) scale(1.92)"


def marks():
    """Codex / Claude / Antigravity 图标（<symbol> 片段）。"""
    return (SRC / "marks.svgfrag").read_text(encoding="utf-8")


def defs(with_marks=True, extra=""):
    return BEE_DEFS + "\n" + CELL_DEFS + "\n" + (marks() if with_marks else "") + extra


def worker(t=BEE_T, flight=False, cls=""):
    """一只工蜂（需在 INK 描边环境里）。"""
    c = f' class="{cls}"' if cls else ""
    w = "hl-flight" if flight else "hl-wings"
    return (f'<g{c} transform="{t}"><use href="#{w}"/><use href="#hl-feelers"/>'
            f'<use href="#hl-body"/><use href="#hl-smile"/></g>')


def queen(t=QUEEN_T):
    """戴王冠的蜂王。"""
    return (f'<g transform="{t}"><use href="#hl-wings" transform="translate(11 2) scale(.88)"/>'
            f'<use href="#hl-royal"/><use href="#hl-tiara"/></g>')


def bubble(brand="codex", scale=2.1):
    """装着品牌图标的小气泡，尖角朝下，中心在 (0,0)。"""
    return (f'<g transform="scale({scale:g})"><path d="M-2 6a7 7 0 1 1 4 0l-2 3Z" fill="#fffbf6" '
            f'stroke="#1d2233" stroke-width=".8"/><use href="#mk-{brand}" x="-5" y="-5.5" '
            f'width="10" height="10" stroke="none"/></g>')


def honey_cell(level=None, cls="", inner="", outline_opacity=".42"):
    """米色蜂巢格，可装蜂蜜（level=translateY 像素，74 空，-21 满；或用 cls 驱动动画）。"""
    honey = ""
    if level is not None or cls:
        lv = f' transform="translate(0 {level})"' if level is not None and not cls else ""
        c = f' class="{cls}"' if cls else ""
        honey = f'<g clip-path="url(#hc)"><g{c}{lv}>{WAVE}</g></g>'
    return (f'<use href="#cell" fill="#fffbf6" stroke="none"/>{honey}{inner}'
            f'<use href="#cell" fill="none" stroke="#1d2233" stroke-opacity="{outline_opacity}"/>')


def board(cx, cy, w, h, opacity=".09", keep=None):
    """淡淡的背景蜂巢格（半径 64，横距 120 纵距 104，和主动画对齐）。keep(x,y) 返回 False 的格子不画。"""
    out = []
    for j in range(-8, 9):
        y = cy + 104 * j
        if y < -80 or y > h + 80:
            continue
        for i in range(-12, 13):
            x = cx + 120 * i + (60 if j % 2 else 0)
            if -80 <= x <= w + 80 and (keep is None or keep(x, y)):
                out.append(f'<use href="#cell" x="{x}" y="{y}"/>')
    return (f'<g stroke="#5b6275" fill="none" opacity="{opacity}" stroke-width="2" '
            f'stroke-linejoin="round">{"".join(out)}</g>')


def card(w, h):
    return (f'<rect width="{w}" height="{h}" rx="16" fill="#fffbf6"/>'
            f'<rect x=".5" y=".5" width="{w-1}" height="{h-1}" rx="15.5" fill="none" '
            f'stroke="#1d2233" stroke-opacity=".06"/>')


def check(cx, cy, r, fill=HONEY, sw=None):
    """实心圆 + 白色对勾。"""
    s = r / 8
    sw = sw or 1.8 * s
    return (f'<circle cx="{cx:g}" cy="{cy:g}" r="{r:g}" fill="{fill}"/>'
            f'<path d="M{cx-3.6*s:g} {cy+.2*s:g}l{2.5*s:g} {2.6*s:g} {4.8*s:g} {-5.2*s:g}" fill="none" '
            f'stroke="#fffbf6" stroke-width="{sw:g}" stroke-linecap="round" stroke-linejoin="round"/>')


REDUCE = "@media (prefers-reduced-motion:reduce){"


def svg_doc(w, h, title, desc, body, css="", defs_xml=""):
    style = f"<style>\n{css}\n</style>" if css else ""
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" role="img" aria-labelledby="title desc">
<title id="title">{title}</title>
<desc id="desc">{desc}</desc>
<defs>
{defs_xml}
{style}
</defs>
{body}
</svg>
'''


def write(name, svg):
    p = ASSETS / name
    p.write_text(svg, encoding="utf-8")
    n = len(svg.encode("utf-8"))
    print(f"{name}: {n} bytes")
    assert n <= 60_000, f"{name} 超过 60KB"
    return p
