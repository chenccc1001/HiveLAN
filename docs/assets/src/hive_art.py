"""HiveLAN 插图公共部件：颜色、蜂巢格、线稿蜜蜂、气泡、品牌图标。

所有生成脚本都从这里取部件，保证整套图是同一只蜜蜂、同一种线条。
路径一律相对于本文件，不写任何本机绝对路径。
"""
from contextlib import contextmanager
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
DARK_TEXT = "#f3ede3"  # 深色版的线稿和字（字标、页尾、三张辅助插图的深色版）

# ---- 深色版配色（*-dark.svg，见文件末尾 dark_mode()）----
# 浅色 → 深色的整体换色表。没列出的颜色（蜂蜜橙、品牌图标、窗口三色点）不变。
DARK = {
    CREAM: "#161b22",      # 大卡片底：GitHub 深色页面上一层的灰（canvas-subtle），对话气泡、深色圈里的数字跟着变
    "#ffffff": "#1c2129",  # 内层小卡、对话窗口：比大卡片亮一档，卡片层次和浅色版一样是“底 < 卡”
    NAVY: DARK_TEXT,       # 线稿、主文字 → 浅米（对 #1c2129 约 14:1）
    GREY: "#a9a398",       # 次要文字 → 暖灰（对 #1c2129 约 6.5:1，和浅色版的灰蓝对米色差不多）
    MUTED: "#6c727c",
    RING: "#545a64",
    LINE: "#3a3f48",       # 未激活的连接线
    "#ebe5db": "#2e343d",  # 手机版时间线
}
DARK_EDGE = HONEY          # 深色版大卡片的描边：一圈淡淡的蜂蜜色，和页面顶上米色的主动画呼应
DARK_CELL = "#2a2620"      # 深色版蜂巢格内底：暖一点的深色，蜜蜂和蜂蜜在格子里有自己的底
DARK_DEVICE = "#1c2129"    # 深色版笔记本外壳（和内层小卡同色，像浅色版那样只靠线条勾出来）
DARK_SCREEN = "#12161c"    # 深色版笔记本屏幕：比外壳暗，像熄着的屏
DARK_TERM = "#0d1117"      # 深色版终端屏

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


def _bee_defs_dark():
    """深色版的蜜蜂部件：每个部件自带颜色。蜜蜂是“实物”，深色页上仍是米色身子 + 深蓝条纹和眼睛；
    触角和尾针在身体外面、贴着深色底，改成浅米，否则看不见。"""
    ink, cream = keep(NAVY), keep(CREAM)
    t = BEE_DEFS
    for old, new in (
        ('<path id="hl-wings" fill="#fffbf6"', f'<path id="hl-wings" fill="{cream}" stroke="{ink}"'),
        ('<path id="hl-flight" fill="#fffbf6"', f'<path id="hl-flight" fill="{cream}" stroke="{ink}"'),
        ('<g id="hl-feelers" fill="none">', f'<g id="hl-feelers" fill="none" stroke="{DARK_TEXT}">'),
        ('<g id="hl-body"><path d="M6 27L1 29 6 31Z"/>',
         f'<g id="hl-body" fill="{ink}" stroke="{ink}"><path fill="{DARK_TEXT}" stroke="{DARK_TEXT}" d="M6 27L1 29 6 31Z"/>'),
        ('<circle id="hl-smile"', f'<circle id="hl-smile" fill="{ink}"'),
        ('<g id="hl-royal">', f'<g id="hl-royal" fill="{ink}" stroke="{ink}">'),
        ('<path id="hl-tiara"', f'<path id="hl-tiara" stroke="{ink}"'),
    ):
        assert t.count(old) == 1, old
        t = t.replace(old, new)
    return t.replace('fill="#fffbf6"', f'fill="{cream}"')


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
    return (_bee_defs_dark() if _dark else BEE_DEFS) + "\n" + CELL_DEFS + "\n" + (marks() if with_marks else "") + extra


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
    return (f'<g transform="scale({scale:g})"><path d="M-2 6a7 7 0 1 1 4 0l-2 3Z" fill="{keep(CREAM)}" '
            f'stroke="{keep(NAVY)}" stroke-width=".8"/><use href="#mk-{brand}" x="-5" y="-5.5" '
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


def board(cx, cy, w, h, opacity=".09", only=None):
    """淡淡的背景蜂巢格（半径 64，横距 120 纵距 104，和主动画对齐）。only(x,y) 返回 False 的格子不画。"""
    out = []
    for j in range(-8, 9):
        y = cy + 104 * j
        if y < -80 or y > h + 80:
            continue
        for i in range(-12, 13):
            x = cx + 120 * i + (60 if j % 2 else 0)
            if -80 <= x <= w + 80 and (only is None or only(x, y)):
                out.append(f'<use href="#cell" x="{x}" y="{y}"/>')
    if _dark:   # 深色底上纹理显得花，透明度减半
        opacity = f"{float(opacity) / 2:.3g}".lstrip("0")
    return (f'<g stroke="#5b6275" fill="none" opacity="{opacity}" stroke-width="2" '
            f'stroke-linejoin="round">{"".join(out)}</g>')


def card(w, h):
    edge = f'stroke="{DARK_EDGE}" stroke-opacity=".3"' if _dark else 'stroke="#1d2233" stroke-opacity=".06"'
    return (f'<rect width="{w}" height="{h}" rx="16" fill="#fffbf6"/>'
            f'<rect x=".5" y=".5" width="{w-1}" height="{h-1}" rx="15.5" fill="none" '
            f'{edge}/>')


def check(cx, cy, r, fill=HONEY, sw=None):
    """实心圆 + 白色对勾。"""
    s = r / 8
    sw = sw or 1.8 * s
    return (f'<circle cx="{cx:g}" cy="{cy:g}" r="{r:g}" fill="{fill}"/>'
            f'<path d="M{cx-3.6*s:g} {cy+.2*s:g}l{2.5*s:g} {2.6*s:g} {4.8*s:g} {-5.2*s:g}" fill="none" '
            f'stroke="#fffbf6" stroke-width="{sw:g}" stroke-linecap="round" stroke-linejoin="round"/>')


REDUCE = "@media (prefers-reduced-motion:reduce){"


# ==================================================================
# 线稿规范（辅助插图 who-for / start-steps / chat-demo / footer 共用）
# 数值都是画布单位（画布宽 1200）。详见 src/README.md「线稿规范」。
# ==================================================================
LW = 2.5          # 主轮廓：设备外框、窗口外框、蜂巢格
LW_FINE = 1.5     # 细节：屏幕内框、分隔线、转轴缝
LW_BEE = 2.2      # 蜜蜂描边：两档尺寸换算后一样粗
DEVICE_OPACITY = ".85"   # 设备轮廓用 85% 深蓝，比蜜蜂轻一档
CELL_OPACITY = ".42"     # 蜂巢格轮廓（和主动画一致）
R_CARD, R_PANEL, R_DEVICE, R_SCREEN = 16, 14, 12, 6   # 圆角：大卡 / 小卡 / 设备 / 屏幕
BEE_HERO = 1.5    # 主角蜜蜂（约 80 宽）：笔记本屏幕里唯一的角色
BEE_SMALL = 1.0   # 格内 / 趴着 / 头像蜜蜂（约 55 宽）
CELL_SMALL = .72  # 装格内蜂的蜂巢格（半径约 46，正好装下 BEE_SMALL）
FS_LABEL = 28     # 标签：卡片标题、步骤名（1012 宽页面上约 23px，比 GitHub 的 H2 24px 小一点）
FS_BODY = 28      # 内容：对话气泡、屏幕里的字、窗口标题、名字（和标签同一字号，靠字重和颜色分层）
W_LABEL, W_CURRENT = 500, 600   # 标签中等字重；只有当前步骤加粗
LATIN = ('&quot;SF Pro Text&quot;, BlinkMacSystemFont, &quot;Helvetica Neue&quot;, '
         'Helvetica, Arial, sans-serif')

_BEE_ANCHOR = {"worker": (23.9, 24.6), "flight": (23.9, 24.6), "sleepy": (23.9, 24.6),
               "queen": (27.6, 22.4)}


def bee(x, y, s=BEE_SMALL, kind="worker", cls=""):
    """一只线稿蜜蜂，(x, y) 是身体中心，s 是缩放（BEE_HERO / BEE_SMALL）。

    kind: worker 工蜂 / flight 飞行中 / queen 戴王冠的蜂王 / sleepy 睡着（闭眼 .eyeC，睁眼 .eyeO）。
    描边按 LW_BEE 反算，所以两档蜜蜂的线一样粗；自带颜色，不依赖外层 INK。
    """
    ax, ay = _BEE_ANCHOR[kind]
    if kind == "queen":
        inner = ('<use href="#hl-wings" transform="translate(11 2) scale(.88)"/>'
                 '<use href="#hl-royal"/><use href="#hl-tiara"/>')
    elif kind == "sleepy":
        inner = ('<use href="#hl-wings"/><use href="#hl-feelers"/><use href="#hl-body"/>'
                 '<path class="eyeC" fill="none" d="M34.6 27.6q3.4 2.6 6.8 0"/>'
                 '<use class="eyeO" href="#hl-smile"/>')
    else:
        w = "hl-flight" if kind == "flight" else "hl-wings"
        inner = f'<use href="#{w}"/><use href="#hl-feelers"/><use href="#hl-body"/><use href="#hl-smile"/>'
    c = f' class="{cls}"' if cls else ""
    return (f'<g{c} transform="translate({x - ax * s:g} {y - ay * s:g}) scale({s:g})" fill="{keep(NAVY)}" '
            f'stroke="{keep(NAVY)}" stroke-width="{LW_BEE / s:.3g}" stroke-linejoin="round" stroke-linecap="round">'
            f'{inner}</g>')


def cell(x, y, s=CELL_SMALL, level=None, cls="", who="worker", bee_cls="", opacity=CELL_OPACITY, outline=NAVY):
    """米色蜂巢格（中心 x, y，缩放 s），可装蜂蜜和一只蜜蜂。

    level：蜂蜜高度（translateY，74 空 / 26 半格 / -21 满）；cls：驱动蜂蜜的动画类名（写在蜂蜜层上）。
    who：格里的蜜蜂（worker / queen / sleepy / None）。轮廓线宽按 LW 反算。
    """
    t = f'transform="translate({x:g} {y:g}) scale({s:g})"'
    honey = ""
    if level is not None or cls:
        lv = f' transform="translate(0 {level})"' if level is not None and not cls else ""
        c = f' class="{cls}"' if cls else ""
        honey = f'<g clip-path="url(#hc)"><g{c}{lv}>{WAVE}</g></g>'
    b = bee(x, y + 2 * s, s * 1.38, who, bee_cls) if who else ""
    return (f'<g {t}><use href="#cell" fill="{DARK_CELL if _dark else CREAM}" stroke="none"/>{honey}</g>{b}'
            f'<g {t}><use href="#cell" fill="none" stroke="{outline}" stroke-opacity="{opacity}" '
            f'stroke-width="{LW / s:.3g}" stroke-linejoin="round"/></g>')


def screen_box(cx, top, w=184, h=120):
    """笔记本屏幕内框 (x, y, w, h)，和 laptop() 一致。"""
    return cx - w / 2 + 9, top + 9, w - 18, h - 18


def laptop(cx, top, w=184, h=120, inner="", screen=CREAM, clip_id=None):
    """统一的线稿笔记本（屏幕 w×h，比例约 1.53）。HiveLAN 里"一台 Mac"都画成它：
    主力电脑在旁边放蜂王，另一台 Mac 放工蜂。inner 画在屏幕里（坐标仍是画布坐标）。
    clip_id 给定时，会生成一个与屏幕内框同形的 clipPath，方便屏幕里的内容裁剪。
    返回 (svg, 屏幕内框 (x, y, w, h))。
    """
    body = CREAM
    if _dark:
        body = DARK_DEVICE
        screen = {CREAM: DARK_SCREEN, NAVY: DARK_TERM}.get(screen, screen)
    x = cx - w / 2
    ix, iy, iw, ih = screen_box(cx, top, w, h)
    ov = 20                       # 底座两边多出的宽度
    by = top + h                  # 底座顶边
    dev = f'stroke="{NAVY}" stroke-opacity="{DEVICE_OPACITY}" stroke-width="{LW}" stroke-linejoin="round" stroke-linecap="round"'
    fine = f'stroke="{NAVY}" stroke-opacity=".3" stroke-width="{LW_FINE}"'
    clip = (f'<clipPath id="{clip_id}"><rect x="{ix:g}" y="{iy:g}" width="{iw:g}" height="{ih:g}" rx="{R_SCREEN}"/></clipPath>'
            if clip_id else "")
    svg = (f'{clip}<rect x="{x:g}" y="{top:g}" width="{w:g}" height="{h:g}" rx="{R_DEVICE}" fill="{body}" {dev}/>'
           f'<rect x="{ix:g}" y="{iy:g}" width="{iw:g}" height="{ih:g}" rx="{R_SCREEN}" fill="{screen}" {fine}/>'
           f'{inner}'
           f'<path d="M{cx - w/2 - ov:g} {by:g}H{cx + w/2 + ov:g}v4q0 8 -10 8H{cx - w/2 - ov + 10:g}q-10 0 -10 -8Z" '
           f'fill="{body}" {dev}/>'
           f'<path d="M{cx - 22:g} {by:g}v2.5q0 2 2 2h40q2 0 2 -2v-2.5" fill="none" {fine}/>')
    return svg, (ix, iy, iw, ih)


def latin_hyphen(s):
    """把带 ASCII 连字符的英文片段（如 main-、示例卡-7Q2mK8 里的 -7Q2mK8）换成西文字体的 tspan。
    PingFang 里的 '-' 渲染得像长破折号，和正文里的名字看起来不一样。"""
    import re
    return re.sub(r'[A-Za-z0-9]*-[A-Za-z0-9]*',
                  lambda m: f'<tspan font-family="{LATIN}">{m.group(0)}</tspan>', s)


def text_w(s, fs=FS_BODY):
    """粗略估算文字宽度（中文 1em，西文按字形宽窄）。"""
    w = 0
    for ch in s:
        if ord(ch) > 0x2e80:
            w += 1
        elif ch == " ":
            w += .3
        elif ch in "il.-":
            w += .32
        elif ch.isupper() or ch.isdigit():
            w += .64
        else:
            w += .55
    return w * fs


# 英文插图（*-en.svg）用的字宽表：系统字体在 1em 下的字宽（在 Chrome 里实测 FONT 字体栈得到）。
# 中文图仍用上面的 text_w()，这样中文图逐字节不变。
_EN_W = {**dict.fromkeys("ilI.,:;", .26), "'": .24, "’": .34, "j": .27, "f": .34, "t": .36, "r": .37,
         "1": .4, "!": .33, "(": .33, ")": .33, " ": .333, "/": .5, "z": .49, "y": .5, "v": .48,
         "s": .51, "x": .51, "J": .52, "k": .53, "c": .55, "e": .56, "h": .56, "n": .56, "u": .56,
         "a": .56, "“": .54, "”": .54, "?": .54, "7": .55, "F": .58, "L": .59,
         **dict.fromkeys("bdgopq", .59), **dict.fromkeys("0234568", .6), "-": .61, "=": .61,
         "T": .62, "Z": .62, "S": .63, "E": .64, "X": .64, "V": .64, "P": .64, "A": .66, "Y": .66,
         "R": .68, "B": .68, "K": .69, "D": .71, "U": .71, "H": .72, "N": .72, "&": .73, "C": .73,
         "G": .75, "w": .76, "O": .77, "Q": .77, "m": .86, "M": .88, "W": .93}


def text_w_en(s, fs=FS_BODY, weight=400):
    """英文插图用的字宽估算（比 text_w 准；加粗约宽 3%）。中日韩字按 1em。"""
    w = sum(1.0 if ord(ch) > 0x2e80 else _EN_W.get(ch, .6) for ch in s) * fs
    return w * (1.03 if weight >= 600 else 1.0)


def arrow_head(x, y, angle_deg, size=9):
    """开口箭头（两笔），尖端在 (x, y)，朝 angle_deg 方向。"""
    import math
    a = math.radians(angle_deg)
    pts = []
    for d in (150, -150):
        b = a + math.radians(d)
        pts.append((x + size * math.cos(b), y + size * math.sin(b)))
    return f'M{pts[0][0]:.1f} {pts[0][1]:.1f}L{x:g} {y:g}L{pts[1][0]:.1f} {pts[1][1]:.1f}'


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
    if _dark:
        name, svg = name.replace(".svg", "-dark.svg"), recolor(svg)
    p = ASSETS / name
    p.write_text(svg, encoding="utf-8")
    n = len(svg.encode("utf-8"))
    print(f"{name}: {n} bytes")
    assert n <= 60_000, f"{name} 超过 60KB"
    return p


# ==================================================================
# 深色版：同一个 build 函数在 dark_mode() 里再跑一遍，就得到 *-dark.svg。
#   with dark_mode():
#       who_for.build()          # → who-for-dark.svg
# 部件函数（bee / bubble / cell / laptop / card / board）在深色模式下：
#   - 蜜蜂、任务气泡是“实物”，颜色不随页面反转，写成 keep(颜色)；
#   - 蜂巢格、笔记本、大卡片描边直接写深色版的颜色（DARK_CELL 等）；
# 其余颜色在 write() 里按 DARK 表整体换掉。不在 dark_mode() 里时 keep() 原样返回颜色，
# 所以浅色版输出一个字节都不变。
# 脚本里自己写的颜色若在深色下要保持原样（比如终端里的米色字条），也用 keep()。
# ==================================================================
_dark = False


@contextmanager
def dark_mode(on=True):
    global _dark
    old, _dark = _dark, on
    try:
        yield
    finally:
        _dark = old


def keep(color):
    """深色版里保持原色（不参与 DARK 换色）；浅色版原样返回。"""
    return f"keep:{color}" if _dark else color


def recolor(svg):
    """按 DARK 表把浅色 SVG 换成深色；keep: 前缀的颜色保持原样。"""
    import re
    return re.sub(r"(keep:)?(#[0-9a-fA-F]{6})\b",
                  lambda m: m.group(2) if m.group(1) else DARK.get(m.group(2).lower(), m.group(2)), svg)
