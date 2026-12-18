"""GitHub 社交预览图 social.png（1280×640）。

先生成 src/social.svg，再用无头 Chrome 截成 ../social.png。
左边：字标 + 一句话 + "Mac · Codex · Orca"；右边：主动画最后一帧的蜂巢（中间是戴王冠的蜂王）。
Chrome 路径可用环境变量 CHROME 指定；找不到 Chrome 时只生成 SVG。
"""
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from hive_art import (SRC, ASSETS, FONT, NAVY, HONEY, GREY, INK, defs, board, honey_cell,
                      worker, queen, bubble, svg_doc)

W, H = 1280, 640
HX, HY, HS = 990, 320, 1.12      # 右边蜂巢中心、缩放

# 和主动画最后一帧一样：格子位置、蜂蜜高度、气泡
OFF = {'A': (-60, -104), 'B': (60, -104), 'C': (120, 0), 'D': (-120, 0), 'E': (60, 104), 'F': (-60, 104)}
LEVEL = {'A': -21, 'C': 21, 'F': 21}
BUBBLES = {'A': [(-16, 'claude'), (16, 'codex')], 'C': [(0, 'antigravity')], 'F': [(0, 'codex')]}


def hive():
    out = []
    for k, (x, y) in OFF.items():
        inner = '' if k == 'E' else worker()
        out.append(f'<g transform="translate({x} {y})">{honey_cell(level=LEVEL.get(k), inner=inner)}</g>')
    out.append('<use href="#cell" fill="#fffbf6" stroke="#1d2233" stroke-opacity=".42"/>'
               '<use href="#cell" transform="scale(1.09)"/>' + queen())
    for k, bs in BUBBLES.items():
        x, y = OFF[k]
        for dx, brand in bs:
            out.append(f'<g transform="translate({x+dx} {y-40})">{bubble(brand)}</g>')
    return f'<g transform="translate({HX} {HY}) scale({HS})" {INK}>{"".join(out)}</g>'


def build_svg():
    # 淡淡的背景蜂巢格，和主动画对齐
    bg = board(HX, HY, W, H, opacity=".08")
    left = f'''<g transform="translate(139 176) scale(.98)"><g {INK}>{honey_cell(level=8, inner=worker(), outline_opacity="1")}</g></g>
<text x="232" y="212" font-family="{FONT}" font-size="100" font-weight="700" letter-spacing="1"><tspan fill="{NAVY}">Hive</tspan><tspan fill="{HONEY}">LAN</tspan></text>
<g font-family="{FONT}" font-size="54" font-weight="600" fill="{NAVY}">
<text x="84" y="350">一台电脑指挥，</text>
<text x="84" y="428">几台电脑一起干活</text>
</g>
<text x="86" y="520" font-family="{FONT}" font-size="32" fill="{GREY}" letter-spacing="1">Mac · Codex · Orca</text>'''
    body = f'<rect width="{W}" height="{H}" fill="#fffbf6"/>{bg}{hive()}{left}'
    return svg_doc(W, H, "HiveLAN：一台电脑指挥，几台电脑一起干活",
                   "HiveLAN 社交预览图：左边是字标和一句话，右边是七格蜂巢，中间是戴王冠的蜂王，周围是工蜂。",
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
