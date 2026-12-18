"""首屏的两个入口按钮（画出来的按钮图，替代 <kbd> 拼的按钮）。

btn-start.svg      主按钮「接入另一台 Mac」：蜂蜜色实底、深蓝字，左边一个带加号的小蜂巢格，右边一个箭头。
btn-more.svg       次按钮「看看能做什么」：米色底、深蓝描边，右边一个向下的箭头（跳到页面下面）。
btn-more-dark.svg  次按钮深色版：深蓝底、浅米描边和字（深色页面上米色按钮太亮，会抢主按钮）。
*-en.svg           英文版：Connect another Mac / See what it can do。

尺寸按 1:1 像素画（README 里写 height="52"）：按钮本体高 46，下面 4 像素是深蓝"硬阴影"，
和线稿插图一样是实线、不模糊。字号 17（英文 16，词更长），系统字体，所以不用嵌字体。
两个按钮同宽：电脑上并排；手机放不下时自然换行，上下两个一样宽，看着整齐。
文字用 text-anchor="middle" 居中在图标和箭头之间，不同系统字体宽度差几像素也不会歪。
主按钮只有一版：蜂蜜色在浅色、深色页面上都清楚；深色页面上深蓝阴影看不见，按钮就是平的。
"""
from hive_art import NAVY, HONEY, CREAM, DARK_TEXT, text_w, write

H = 52
BODY = 46          # 按钮本体高；下面 4 是阴影，再留 2 透明
SHADOW = 4
RX = 12            # 圆角（和设备圆角一致）
SW = 1.5           # 描边
PAD = 20
MX = 6             # 左右各留 6 透明边：两个按钮之间只隔一个普通空格，也有约 16 的间距；换行时仍左右对称
FONT = ('-apple-system, BlinkMacSystemFont, &quot;Segoe UI&quot;, &quot;PingFang SC&quot;, '
        '&quot;Hiragino Sans GB&quot;, &quot;Microsoft YaHei&quot;, &quot;Noto Sans CJK SC&quot;, '
        '&quot;Helvetica Neue&quot;, Arial, sans-serif')

TEXT = {
    "zh": {"start": "接入另一台 Mac", "more": "看看能做什么", "fs": 17, "w": 212},
    "en": {"start": "Connect another Mac", "more": "See what it can do", "fs": 16, "w": 260},
}


def hex_plus(cx, cy, r, ink, fill):
    """小蜂巢格 + 加号（"接入一台"）。尖顶六边形，和插图里的蜂巢格同一朝向。"""
    k = .866
    d = (f'M{cx:g} {cy-r:g}L{cx+k*r:.2f} {cy-r/2:g}V{cy+r/2:g}L{cx:g} {cy+r:g}'
         f'L{cx-k*r:.2f} {cy+r/2:g}V{cy-r/2:g}Z')
    p = r * .45
    return (f'<path d="{d}" fill="{fill}" stroke="{ink}" stroke-width="{SW}" stroke-linejoin="round"/>'
            f'<path d="M{cx-p:g} {cy:g}H{cx+p:g}M{cx:g} {cy-p:g}V{cy+p:g}" stroke="{ink}" stroke-width="1.8" '
            f'stroke-linecap="round"/>')


def arrow(x, cy, ink, down=False):
    """细线箭头，x 是左边（右箭头）或中线（下箭头）。"""
    s = f'fill="none" stroke="{ink}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"'
    if down:
        return f'<path d="M{x:g} {cy-6:g}V{cy+6:g}M{x-5:g} {cy+1:g}L{x:g} {cy+6:g}L{x+5:g} {cy+1:g}" {s}/>'
    return f'<path d="M{x:g} {cy:g}H{x+13:g}M{x+8:g} {cy-5:g}L{x+13:g} {cy:g}L{x+8:g} {cy+5:g}" {s}/>'


def button(label, w, fs, kind, dark=False):
    """kind: start 主按钮 / more 次按钮。"""
    if kind == "start":
        fill, ink, edge, shadow = HONEY, NAVY, NAVY, NAVY
    elif not dark:
        fill, ink, edge, shadow = CREAM, NAVY, NAVY, NAVY
    else:
        fill, ink, edge, shadow = NAVY, DARK_TEXT, DARK_TEXT, None
    cy = 1 + BODY / 2
    parts = []
    if shadow:
        parts.append(f'<rect x="{1 + SW/2:g}" y="{1 + SW/2 + SHADOW:g}" width="{w - 2 - SW:g}" height="{BODY - SW:g}" '
                     f'rx="{RX}" fill="{shadow}"/>')
    parts.append(f'<rect x="{1 + SW/2:g}" y="{1 + SW/2:g}" width="{w - 2 - SW:g}" height="{BODY - SW:g}" rx="{RX}" '
                 f'fill="{fill}" stroke="{edge}" stroke-opacity="{".55" if dark else "1"}" stroke-width="{SW}"/>')
    if kind == "start":
        left, right = PAD + 20 + 8, w - PAD - 13 - 8          # 文字区：图标右边 → 箭头左边
        parts.append(hex_plus(PAD + 10, cy, 10, NAVY, CREAM))
        parts.append(arrow(w - PAD - 13, cy, ink))
    else:
        tw = text_w(label, fs)
        left = (w - tw - 8 - 10) / 2                         # 文字 + 下箭头整组居中
        right = left + tw
        parts.append(arrow(right + 8 + 5, cy, ink, down=True))
    parts.append(f'<text x="{(left + right) / 2:g}" y="{cy + fs * .36:g}" text-anchor="middle" font-family="{FONT}" '
                 f'font-size="{fs}" font-weight="600" fill="{ink}">{label}</text>')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w + 2*MX}" height="{H}" viewBox="{-MX} 0 {w + 2*MX} {H}" '
            f'role="img" aria-label="{label}">\n<title>{label}</title>\n' + "\n".join(parts) + "\n</svg>\n")


def build():
    for lang, t in TEXT.items():
        sfx = "" if lang == "zh" else "-en"
        w, fs = t["w"], t["fs"]
        write(f"btn-start{sfx}.svg", button(t["start"], w, fs, "start"))
        write(f"btn-more{sfx}.svg", button(t["more"], w, fs, "more"))
        write(f"btn-more{sfx}-dark.svg", button(t["more"], w, fs, "more", dark=True))


if __name__ == "__main__":
    build()
