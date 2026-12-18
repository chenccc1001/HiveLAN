"""页尾收尾图 footer-light.svg / footer-dark.svg（1200×120，透明底，图里没有字）。

一条两头渐隐的细线，中间停着一个装了半格蜂蜜的小蜂巢格，里面一只小工蜂，两边各一颗小六边形"珠子"。
和首屏的蜂巢、字标呼应，替掉 GitHub 上很粗的 `---` 分隔线。
深色版：线和格子轮廓改成浅米色；格子内底仍是米色（蜜蜂白肚子要有底色），和字标深色版同一做法。
静态图，不加动画（页尾不抢注意力）。
"""
from hive_art import NAVY, DARK_TEXT, LW_FINE, defs, cell, svg_doc, write

W, H = 1200, 120
CX, CY = 600, 60
S = .66            # 格子缩放（半径约 42）


def footer(dark=False):
    ink = DARK_TEXT if dark else NAVY
    line_op = ".32" if dark else ".22"
    gap = 74                                  # 线在格子两边断开的距离
    grad = (f'<linearGradient id="fl" gradientUnits="userSpaceOnUse" x1="80" x2="{CX-gap-22}" y1="0" y2="0"><stop offset="0" stop-color="{ink}" stop-opacity="0"/>'
            f'<stop offset=".5" stop-color="{ink}" stop-opacity="{line_op}"/><stop offset="1" stop-color="{ink}" stop-opacity="{line_op}"/></linearGradient>'
            f'<linearGradient id="fr" gradientUnits="userSpaceOnUse" x1="{CX+gap+22}" x2="{W-80}" y1="0" y2="0"><stop offset="0" stop-color="{ink}" stop-opacity="{line_op}"/><stop offset=".5" stop-color="{ink}" stop-opacity="{line_op}"/>'
            f'<stop offset="1" stop-color="{ink}" stop-opacity="0"/></linearGradient>')
    bead = lambda x: (f'<path transform="translate({x} {CY}) scale(.1)" d="M0 -64L55.43 -32V32L0 64 -55.43 32V-32Z" '
                      f'fill="none" stroke="{ink}" stroke-opacity="{".55" if dark else ".4"}" stroke-width="{LW_FINE / .1:g}" '
                      f'stroke-linejoin="round"/>')
    body = (f'<path d="M80 {CY}H{CX-gap-22}" stroke="url(#fl)" stroke-width="{LW_FINE}"/>'
            f'<path d="M{CX+gap+22} {CY}H{W-80}" stroke="url(#fr)" stroke-width="{LW_FINE}"/>'
            + bead(CX - gap) + bead(CX + gap)
            + cell(CX, CY, S, level=26, outline=ink, opacity=".7" if dark else ".55"))
    return grad, body


def build():
    for dark in (False, True):
        grad, body = footer(dark)
        name = "footer-dark.svg" if dark else "footer-light.svg"
        svg = svg_doc(W, H, "HiveLAN",
                      "页尾分隔：一条细线，中间一个装了半格蜂蜜的小蜂巢格，里面一只小蜜蜂。",
                      body, defs_xml=defs(with_marks=False, extra=grad))
        write(name, svg)


if __name__ == "__main__":
    build()
