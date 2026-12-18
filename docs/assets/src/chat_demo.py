"""装完以后 chat-demo.svg（1200×404）：main-蜂王 对话窗口 + 右边工蜂 a 的笔记本。

蜂王：我来派第一件活 → 蜂王：已派给工蜂 a，去找练习卡片（带 Codex 气泡）
→ 蜂王：工蜂 a 报回「示例卡-7Q2mK8」✓ 第一次派活成功
→ 你：让工蜂 a 把测试全跑一遍 → 蜂王：跑完了：3 个失败

窗口只留 4 行高，像真的聊天窗口一样往上滚，不会出现大半个空窗口。
右边是工蜂 a 的笔记本（和 who-for / start-steps 同一画法），用一根连线接在窗口右边：
派活时 Codex 气泡沿线跑过去，笔记本里蜂蜜升起；做完一个蜂蜜色小点沿线跑回来，蜂王报结果。
前三条（第一次派活成功）从第 0 帧起就在——静态截图、预览工具也能看到完整的第一次派活；
后两条 12 秒一循环：出现 → 窗口上滚一行 → 停住 → 再滚回去（第一条从上面滑回来），所以循环重置时也不会突然清空。
减少动态效果时停在最后的画面：后四条消息都在、工蜂已做完。
"""
from hive_art import (FONT, NAVY, HONEY, GREY, LINE, CREAM, REDUCE, LW, LW_FINE, BEE_HERO,
                      FS_BODY, defs, board, card, bee, laptop, screen_box, bubble, check,
                      latin_hyphen, text_w, svg_doc, write)

W, H = 1200, 404
WX, WY, WW = 24, 24, 800              # 对话窗口
HEAD = 56                             # 标题栏高
BH, PITCH = 54, 70                    # 气泡高、行距
ROWS = 4                              # 窗口里能看到的行数
TOP = WY + HEAD + 18                  # 第一行顶边
WH = HEAD + 18 + (ROWS - 1) * PITCH + BH + 18
BUB = 2.3

MSGS = [  # (谁, 文字, 附件)
    ("q", "我来派第一件活", None),
    ("q", "已派给工蜂 a，去找练习卡片", "codex"),
    ("q", "工蜂 a 报回「示例卡-7Q2mK8」", "ok"),
    ("me", "让工蜂 a 把测试全跑一遍", None),
    ("q", "跑完了：3 个失败", None),
]
LOOP = 12


def build():
    css = []
    T = f"{LOOP}s infinite"
    rise = "opacity:0;transform:translateY(10px)"
    on = "opacity:1;transform:translateY(0)"

    # ---- 循环：第 4 条 8% 出现；14–18% 窗口上滚一行；第 5 条 44% 出现；88–96% 滚回、后两条淡出 ----
    css.append(f"@keyframes m3{{0%,8%{{{rise}}}11%,88%{{{on}}}94%,100%{{opacity:0;transform:translateY(0)}}}}"
               f".m3{{opacity:0;animation:m3 {T} ease-out}}")
    css.append(f"@keyframes m4{{0%,44%{{{rise}}}47%,88%{{{on}}}94%,100%{{opacity:0;transform:translateY(0)}}}}"
               f".m4{{opacity:0;animation:m4 {T} ease-out}}")
    css.append(f"@keyframes scr{{0%,14%{{transform:translateY(0)}}18%,88%{{transform:translateY(-{PITCH}px)}}"
               f"96%,100%{{transform:translateY(0)}}}}.scr{{animation:scr {T} cubic-bezier(.45,0,.2,1)}}")
    # “…”正在输入（第 5 行）
    typ = [(4, "0%,19%{opacity:0}20%,43%{opacity:1}44%,100%{opacity:0}", T)]
    for j, (_, k, a) in enumerate(typ):
        css.append(f"@keyframes t{j}{{{k}}}.t{j}{{opacity:0;animation:t{j} {a}}}")
    css.append("@keyframes dot{0%,100%{transform:translateY(0)}50%{transform:translateY(-5px)}}"
               ".d1{animation:dot 1s infinite}.d2{animation:dot 1s .15s infinite}.d3{animation:dot 1s .3s infinite}")

    # ---- 右边：工蜂 a 的笔记本 ----
    LX, LTOP = 1008, 116
    ix, iy, iw, ih = screen_box(LX, LTOP)
    ly = LTOP + 60                                # 连线高度 = 屏幕中线
    x0, x1 = WX + WW, LX - 92                     # 连线两端：窗口右边、笔记本左边
    # 蜂蜜：平时 0（空），干活时升起
    css.append("@keyframes wk{0%,25%{transform:translateY(0)}31%,38%{transform:translateY(-70px)}52%,100%{transform:translateY(0)}}"
               f".wk{{animation:wk {T} cubic-bezier(.45,0,.2,1)}}")
    # 笔记本上方的 Codex 气泡：活在身上时显示
    css.append("@keyframes wb{0%,24.5%{opacity:0;transform:translateY(8px)}25.5%,39%{opacity:1;transform:translateY(0)}40%,100%{opacity:0}}"
               f".wb{{opacity:0;animation:wb {T}}}")
    # 沿线跑：去程气泡 g*，回程蜂蜜点 r*
    span = x1 - x0
    tr = lambda d: f"transform:translateX({d:g}px)"
    css.append(f"@keyframes gl{{0%,19.5%{{{tr(0)};opacity:0}}20%{{opacity:1}}24.5%{{{tr(span)};opacity:1}}"
               f"25.5%,100%{{{tr(span)};opacity:0}}}}.gl{{opacity:0;animation:gl {T} ease-in}}")
    css.append(f"@keyframes rl{{0%,39.5%{{{tr(span)};opacity:0}}40%{{opacity:1}}43.5%{{{tr(0)};opacity:1}}"
               f"44%,100%{{{tr(0)};opacity:0}}}}.rl{{opacity:0;animation:rl {T} ease-in}}")
    css.append(REDUCE + "*{animation:none!important}.m1,.m2,.m3,.m4{opacity:1;transform:none}"
               f".scr{{transform:translateY(-{PITCH}px)}}"
               ".t0,.wb,.gl,.rl{opacity:0}.wk{transform:none}}")

    parts = [card(W, H), board(600, 200, W, H, opacity=".07")]

    # ---- 窗口 ----
    parts.append(f'<rect x="{WX}" y="{WY}" width="{WW}" height="{WH}" rx="14" fill="#ffffff" stroke="{NAVY}" '
                 f'stroke-opacity=".14" stroke-width="{LW_FINE}"/>')
    parts.append("".join(f'<circle cx="{WX+28+i*20}" cy="{WY+28}" r="6" fill="{c}"/>'
                         for i, c in enumerate(("#e7b0a3", "#efd39a", "#b9d6a8"))))
    parts.append(f'<text x="{WX+WW/2:g}" y="{WY+38}" text-anchor="middle" font-family="{FONT}" font-size="{FS_BODY}" '
                 f'font-weight="500" fill="{NAVY}">{latin_hyphen("main-蜂王")}</text>')
    parts.append(f'<path d="M{WX} {WY+HEAD}H{WX+WW}" stroke="{NAVY}" stroke-opacity=".08" stroke-width="{LW_FINE}"/>')
    parts.append(f'<clipPath id="body"><rect x="{WX}" y="{WY+HEAD+6}" width="{WW}" height="{WH-HEAD-8}"/></clipPath>')

    tf = f'font-family="{FONT}" font-size="{FS_BODY}" fill="{NAVY}"'
    L = WX + 90          # 蜂王消息左边
    R = WX + WW - 24     # 我的消息右边
    PAD = 22
    AV = 29              # 头像半径

    def slot_y(i):
        return TOP + i * PITCH

    msgs = []
    for i, (who, txt, att) in enumerate(MSGS):
        y = slot_y(i)
        tw = text_w(txt)
        inner = []
        shown = latin_hyphen(txt)
        if who == "me":
            bw = tw + 2 * PAD
            x = R - bw
            inner.append(f'<rect x="{x:g}" y="{y}" width="{bw:g}" height="{BH}" rx="18" fill="{HONEY}" fill-opacity=".22" '
                         f'stroke="{HONEY}" stroke-width="{LW_FINE}"/>')
            inner.append(f'<text x="{x+PAD:g}" y="{y+BH/2+FS_BODY*.36:g}" {tf}>{shown}</text>')
        else:
            extra, tail = 0, ""
            if att == "ok":
                after = "第一次派活成功"
                extra = 12 + 30 + 10 + text_w(after)
                cx_ = L + PAD + tw + 12 + 15
                tail = (check(cx_, y + BH / 2, 15, sw=3.4)
                        + f'<text x="{cx_+25:g}" y="{y+BH/2+FS_BODY*.36:g}" {tf} font-weight="600">{after}</text>')
            bw = tw + extra + 2 * PAD
            # 头像：蜂蜜色圆底 + 戴王冠的蜂王（比原来大一圈，一眼看出是蜂王）
            ay = y + BH / 2
            inner.append(f'<circle cx="{WX+46}" cy="{ay}" r="{AV}" fill="{HONEY}" fill-opacity=".18" '
                         f'stroke="{HONEY}" stroke-opacity=".7" stroke-width="{LW_FINE}"/>'
                         + bee(WX + 44, ay + 3, .78, "queen"))
            inner.append(f'<rect x="{L}" y="{y}" width="{bw:g}" height="{BH}" rx="18" fill="{CREAM}" '
                         f'stroke="{NAVY}" stroke-opacity=".3" stroke-width="{LW_FINE}"/>')
            inner.append(f'<text x="{L+PAD}" y="{y+BH/2+FS_BODY*.36:g}" {tf}>{shown}</text>' + tail)
            if att == "codex":
                inner.append(f'<g transform="translate({L+bw+28:g} {y+BH/2-4})" stroke="{NAVY}">{bubble("codex", BUB)}</g>')
        msgs.append(f'<g class="m{i}">{"".join(inner)}</g>')

    for j, (slot, _, _) in enumerate(typ):
        y = slot_y(slot)
        msgs.append(f'<g class="t{j}"><rect x="{L}" y="{y}" width="96" height="{BH}" rx="18" fill="{CREAM}" '
                    f'stroke="{NAVY}" stroke-opacity=".3" stroke-width="{LW_FINE}"/>'
                    + "".join(f'<circle class="d{k+1}" cx="{L+28+k*20}" cy="{y+BH/2}" r="5" fill="{GREY}"/>' for k in range(3))
                    + "</g>")
    parts.append(f'<g clip-path="url(#body)"><g class="scr">{"".join(msgs)}</g></g>')

    # ---- 连线：窗口右边 → 工蜂 a 的笔记本，两端各一个接口点 ----
    parts.append(f'<path d="M{x0} {ly}H{x1}" stroke="{NAVY}" stroke-opacity=".28" stroke-width="{LW}" stroke-linecap="round"/>'
                 f'<circle cx="{x0}" cy="{ly}" r="5" fill="#ffffff" stroke="{NAVY}" stroke-opacity=".5" stroke-width="{LW_FINE}"/>')
    honey = (f'<g clip-path="url(#scr)"><g transform="translate({LX} {iy+ih+10})"><g class="wk">'
             f'<path d="M-100 0C-40 -10 40 10 100 0V140H-100Z" fill="{HONEY}"/></g></g></g>')
    parts.append(laptop(LX, LTOP, inner=honey + bee(LX - 6, iy + ih / 2 + 4, BEE_HERO), clip_id="scr")[0])
    parts.append(f'<circle cx="{x1}" cy="{ly}" r="5" fill="#ffffff" stroke="{NAVY}" stroke-opacity=".5" stroke-width="{LW_FINE}"/>')
    for c in ("wb",):
        parts.append(f'<g class="{c}"><g transform="translate({LX} {LTOP-26})" stroke="{NAVY}">{bubble("codex", BUB)}</g></g>')
    # 沿线跑的东西：去程小气泡、回程蜂蜜点
    for c in ("gl",):
        parts.append(f'<g class="{c}"><g transform="translate({x0} {ly-14})" stroke="{NAVY}">{bubble("codex", 1.8)}</g></g>')
    for c in ("rl",):
        parts.append(f'<g class="{c}">{check(x0, ly, 11, sw=2.6)}</g>')
    parts.append(f'<text x="{LX}" y="{LTOP+178}" text-anchor="middle" font-family="{FONT}" font-size="{FS_BODY}" '
                 f'font-weight="500" fill="{GREY}">工蜂 a</text>')

    svg = svg_doc(W, H, "在 main-蜂王 窗口里派活",
                  "一个名为 main-蜂王 的对话窗口。蜂王先说“我来派第一件活”，接着说“已派给工蜂 a，去找练习卡片”，"
                  "旁边一个 Codex 气泡；最后回复“工蜂 a 报回「示例卡-7Q2mK8」”，后面一个对勾和“第一次派活成功”。"
                  "然后你说“让工蜂 a 把测试全跑一遍”，蜂王回复“跑完了：3 个失败”。"
                  "右边一根线连着工蜂 a 的笔记本：派活时气泡沿线跑过去，笔记本里的蜂蜜升起，做完一个对勾沿线跑回来。",
                  "\n".join(parts), css="\n".join(css), defs_xml=defs())
    write("chat-demo.svg", svg)


if __name__ == "__main__":
    build()
