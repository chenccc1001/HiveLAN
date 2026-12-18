"""字标 wordmark-light.svg / wordmark-dark.svg（720×196，透明底）。

顶部留 56 的透明空白（README 里按 360 宽显示，约 28px），让字标和上面的主动画隔开，不像图注。

一个装了一半蜂蜜的蜂巢格，里面一只小工蜂；右边 "HiveLAN"（Hive 深蓝 / LAN 琥珀）。
深色版：Hive 和格子描边改成浅米色，格子内底仍是米色（蜜蜂白肚子要有底色）。
"""
from hive_art import FONT, NAVY, HONEY, DARK_TEXT, INK, defs, honey_cell, worker, svg_doc, write

TOP_PAD = 56   # 顶部透明留白


def wordmark(dark=False, with_marks=False):
    hive = DARK_TEXT if dark else NAVY
    outline = (f'<use href="#cell" fill="none" stroke="{DARK_TEXT}" stroke-opacity=".7" stroke-width="2.6"/>'
               if dark else "")
    body = f'''<g transform="translate(0 {TOP_PAD})"><g transform="translate(186 70) scale(.94)">
<g {INK}>{honey_cell(level=8, inner=worker(), outline_opacity="1" if not dark else "0")}</g>{outline}
</g>
<text x="270" y="97" font-family="{FONT}" font-size="80" font-weight="700" letter-spacing="1"><tspan fill="{hive}">Hive</tspan><tspan fill="{HONEY}">LAN</tspan></text></g>'''
    return body


def build():
    for dark in (False, True):
        name = "wordmark-dark.svg" if dark else "wordmark-light.svg"
        svg = svg_doc(720, 140 + TOP_PAD, "HiveLAN",
                      "HiveLAN 字标：一个装着蜂蜜的蜂巢格，里面一只小蜜蜂，右边写着 HiveLAN。",
                      wordmark(dark), defs_xml=defs(with_marks=False))
        write(name, svg)


if __name__ == "__main__":
    build()
