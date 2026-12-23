"""GitHub 社交预览图 social.png（1280×640）。

先生成 src/social.svg，再用无头 Chrome 截成 ../social.png。
这张图常被缩到约 400 宽（微信 / Twitter / Slack 的链接卡片），所以只放三样东西，字都够大：
左边：字标（和 wordmark 同一个格子 + HiveLAN）+ 一句话（两行）+ 小字 "Mac · Windows · Codex · Orca"。
右边：一台主力笔记本（屏幕里是戴王冠的蜂王），三条蜂蜜色虚线把活派给三个工蜂格子——一眼看懂“一台指挥几台”。
插画按辅助插图的线稿规范画（laptop / cell / bee 都来自 hive_art），整组放大 SCALE 倍，
线和蜜蜂的比例与首页插图一样。四周 56 以内不放内容（GitHub 建议主体离边 40 以上）。
Chrome 路径可用环境变量 CHROME 指定；找不到 Chrome 时只生成 SVG。
"""
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from hive_art import (SRC, ASSETS, FONT, NAVY, HONEY, GREY, INK, LW, BEE_HERO, CELL_SMALL,
                      defs, board, honey_cell, worker, cell, bee, laptop, arrow_head, svg_doc)

W, H = 1280, 640
MARGIN = 56                     # 四周安全边距

# ---- 左：文字 ----
TX = 80                         # 文字左边线
FS_TITLE = 104                  # HiveLAN
FS_TAG = 60                     # 一句话（缩到 400 宽约 19px）
FS_SUB = 32                     # Mac · Windows · Codex · Orca

# ---- 右：插画（局部坐标，笔记本屏幕顶边中点为原点），整组平移到 (AX, AY) 再放大 SCALE ----
# 上面一台主力笔记本，下面一排三个工蜂格子，蜂蜜色虚线从笔记本往下分到每一格：像一张组织图，“一台指挥几台”。
SCALE = 1.45
LAP_W, LAP_H = 184, 120         # 小号笔记本（规范尺寸）
CELL_DX = 132                   # 三个格子的间距
CELL_Y = 292                    # 格子中心 y
LEVELS = (14, -4, 30)           # 蜂蜜高低不同：各自在干活
ART_TOP, ART_BOT = -2, CELL_Y + 64 * CELL_SMALL          # 插画上下边（局部坐标）
AX = 960                                                 # 插画中线
AY = round(H / 2 - (ART_TOP + ART_BOT) / 2 * SCALE)      # 上下居中


def art():
    """主力笔记本（蜂王）→ 三条虚线 → 三个工蜂格子。返回局部坐标的 SVG。"""
    out = [laptop(0, 0, LAP_W, LAP_H, inner=bee(-4, 60, BEE_HERO, "queen"))[0]]
    r = 64 * CELL_SMALL                       # 格子半径（顶点到中心）
    sy = LAP_H + 12 + 14                      # 虚线起点：底座下方
    ey = CELL_Y - r - 14                      # 终点：格子顶点上方
    for i, lv in enumerate(LEVELS):
        x = (i - 1) * CELL_DX
        d = (f"M0 {sy:g}V{ey:g}" if i == 1 else
             f"M0 {sy + 18:g}C0 {sy + 56:g} {x:g} {ey - 52:g} {x:g} {ey:g}")   # 分叉点落在中线的第 3 个圆点上
        out.append(f'<path d="{d}" fill="none" stroke="{HONEY}" stroke-width="{LW}" stroke-dasharray="1 8" '
                   f'stroke-linecap="round"/><path d="{arrow_head(x, ey, 90, 11)}" fill="none" stroke="{HONEY}" '
                   f'stroke-width="{LW}" stroke-linecap="round" stroke-linejoin="round"/>')
        out.append(cell(x, CELL_Y, level=lv))
    return f'<g transform="translate({AX} {AY}) scale({SCALE})">{"".join(out)}</g>'


def build_svg():
    bg = board(AX + 140 * SCALE, AY + 60 * SCALE, W, H, opacity=".07")
    # 字标：和 wordmark.svg 同一个格子（实线轮廓、半格蜂蜜、一只工蜂），格子按字号等比放大
    k = FS_TITLE / 80
    gx, gy = TX + 56 * .94 * k, 150
    left = f'''<g transform="translate({gx:g} {gy}) scale({.94 * k:.3g})"><g {INK}>{honey_cell(level=8, inner=worker(), outline_opacity="1")}</g></g>
<text x="{gx + 84 * k:g}" y="{gy + 27 * k:g}" font-family="{FONT}" font-size="{FS_TITLE}" font-weight="700" letter-spacing="1"><tspan fill="{NAVY}">Hive</tspan><tspan fill="{HONEY}">LAN</tspan></text>
<g font-family="{FONT}" font-size="{FS_TAG}" font-weight="600" fill="{NAVY}">
<text x="{TX}" y="346">一台电脑指挥，</text>
<text x="{TX}" y="432">几台电脑一起干活</text>
</g>
<text x="{TX + 2}" y="{H - MARGIN - 30}" font-family="{FONT}" font-size="{FS_SUB}" font-weight="500" fill="{GREY}" letter-spacing="1">Mac · Windows · Codex · Orca</text>'''
    body = f'<rect width="{W}" height="{H}" fill="#fffbf6"/>{bg}{art()}{left}'
    return svg_doc(W, H, "HiveLAN：一台电脑指挥，几台电脑一起干活",
                   "HiveLAN 社交预览图：左边是字标和一句话“一台电脑指挥，几台电脑一起干活”；右边是一台主力笔记本，"
                   "屏幕里是戴王冠的蜂王，三条蜂蜜色虚线把活派给三个装着工蜂的蜂巢格。",
                   body, defs_xml=defs())


def find_chrome():
    cands = [os.environ.get("CHROME"),
             "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
             shutil.which("google-chrome"), shutil.which("chromium"), shutil.which("chrome")]
    return next((c for c in cands if c and Path(c).exists()), None)


def build():
    svg = build_svg()
    src = SRC / "social.svg"
    src.write_text(svg, encoding="utf-8")
    print(f"src/social.svg: {len(svg.encode())} bytes")
    chrome = find_chrome()
    if not chrome:
        print("没找到 Chrome，跳过 social.png")
        return
    with tempfile.TemporaryDirectory() as d:
        html = Path(d) / "s.html"
        html.write_text(f"<!doctype html><html><body style='margin:0;overflow:hidden'>"
                        f"<img src='{src.as_uri()}' width='{W}' height='{H}' style='display:block'></body></html>",
                        encoding="utf-8")
        png = ASSETS / "social.png"
        subprocess.run([chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                        "--allow-file-access-from-files", f"--window-size={W},{H}",
                        f"--screenshot={png}", html.as_uri()], capture_output=True, check=True)
    print(f"social.png: {png.stat().st_size} bytes")


if __name__ == "__main__":
    build()
