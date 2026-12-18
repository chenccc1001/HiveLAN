"""装完以后 chat-demo.svg（1200×480）：main-蜂王 对话窗口。

你：帮我派第一件活 → 蜂王：已派给工蜂 a，去找练习卡片（带 Codex 气泡）
→ 蜂王：工蜂 a 找到了「卡片-7Q2」✓ 第一次派活成功
→ 你：让工蜂 a 把测试全跑一遍 → 蜂王：跑完了：3 个失败
右边是工蜂 a 的格子：干活时蜂蜜升起、头顶出现 Codex 气泡，做完回落。
16 秒一循环；减少动态效果时显示全部消息、工蜂已做完。
"""
from hive_art import (FONT, NAVY, HONEY, GREY, LINE, INK, REDUCE, defs, board, card,
                      honey_cell, worker, queen, bubble, check, svg_doc, write)

W, H = 1200, 480
WX, WY, WW, WH = 30, 24, 880, 432     # 对话窗口
FS = 29
BH = 54                               # 气泡高
GAP = 17
TOP = WY + 74                         # 第一条消息顶边


def text_w(s, fs=FS):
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


MSGS = [  # (谁, 文字, 附件)
    ("me", "帮我派第一件活", None),
    ("q", "已派给工蜂 a，去找练习卡片", "codex"),
    ("q", "工蜂 a 找到了「卡片-7Q2」", "ok"),
    ("me", "让工蜂 a 把测试全跑一遍", None),
    ("q", "跑完了：3 个失败", None),
]
SHOW = [3, 18, 37, 52, 74]            # 每条出现的时间（%）
TYPING = [(10, 18), (30, 37), (66, 74)]  # “…”出现区间，放在第 2、3、5 条的位置
TYPING_SLOT = [1, 2, 4]


def build():
    T = "16s infinite"
    css = []
    for i, s in enumerate(SHOW):
        css.append(f"@keyframes m{i}{{0%,{s}%{{opacity:0;transform:translateY(10px)}}{s+2}%,97%{{opacity:1;transform:translateY(0)}}"
                   f"99%,100%{{opacity:0;transform:translateY(0)}}}}.m{i}{{opacity:0;animation:m{i} {T} ease-out}}")
    for j, (a, b) in enumerate(TYPING):
        css.append(f"@keyframes t{j}{{0%,{a}%{{opacity:0}}{a+1}%,{b-1}%{{opacity:1}}{b}%,100%{{opacity:0}}}}.t{j}{{opacity:0;animation:t{j} {T}}}")
    css.append("@keyframes dot{0%,100%{transform:translateY(0)}50%{transform:translateY(-5px)}}"
               ".d1{animation:dot 1s infinite}.d2{animation:dot 1s .15s infinite}.d3{animation:dot 1s .3s infinite}")
    # 工蜂格子：两次干活
    css.append("@keyframes wk{0%,20%{transform:translateY(74px)}28%,35%{transform:translateY(0)}41%,54%{transform:translateY(74px)}"
               "62%,72%{transform:translateY(-10px)}79%,100%{transform:translateY(74px)}}"
               f".wk{{transform:translateY(74px);animation:wk {T} cubic-bezier(.45,0,.2,1)}}")
    css.append("@keyframes wb{0%,19%{opacity:0;transform:translateY(8px)}22%,35%{opacity:1;transform:translateY(0)}38%,53%{opacity:0}"
               "56%,72%{opacity:1;transform:translateY(0)}75%,100%{opacity:0}}"
               f".wb{{opacity:0;animation:wb {T}}}")
    css.append(REDUCE + "*{animation:none!important}.m0,.m1,.m2,.m3,.m4{opacity:1;transform:none}"
               ".t0,.t1,.t2,.wb{opacity:0}.wk{transform:translateY(74px)}}")

    parts = [card(W, H), board(600, 240, W, H, opacity=".07")]
    # 窗口
    parts.append(f'<rect x="{WX}" y="{WY}" width="{WW}" height="{WH}" rx="14" fill="#ffffff" stroke="{NAVY}" stroke-opacity=".12" stroke-width="1.5"/>')
    parts.append("".join(f'<circle cx="{WX+28+i*20}" cy="{WY+28}" r="6" fill="{c}"/>'
                         for i, c in enumerate(("#e7b0a3", "#efd39a", "#b9d6a8"))))
    parts.append(f'<text x="{WX+WW/2:g}" y="{WY+38}" text-anchor="middle" font-family="{FONT}" font-size="28" '
                 f'font-weight="600" fill="{NAVY}">main-蜂王</text>')
    parts.append(f'<path d="M{WX} {WY+56}H{WX+WW}" stroke="{NAVY}" stroke-opacity=".08" stroke-width="1.5"/>')

    tf = f'font-family="{FONT}" font-size="{FS}" fill="{NAVY}"'
    L = WX + 92          # 蜂王消息左边
    R = WX + WW - 28     # 我的消息右边
    PAD = 22

    def slot_y(i):
        return TOP + i * (BH + GAP)

    for i, (who, txt, att) in enumerate(MSGS):
        y = slot_y(i)
        tw = text_w(txt)
        inner = []
        if who == "me":
            bw = tw + 2 * PAD
            x = R - bw
            inner.append(f'<rect x="{x:g}" y="{y}" width="{bw:g}" height="{BH}" rx="18" fill="{HONEY}" fill-opacity=".25" '
                         f'stroke="{HONEY}" stroke-opacity=".7" stroke-width="1.5"/>')
            inner.append(f'<text x="{x+PAD:g}" y="{y+BH/2+FS*.36:g}" {tf}>{txt}</text>')
        else:
            extra = 0
            tail = ""
            if att == "ok":
                after = "第一次派活成功"
                extra = 14 + 30 + 10 + text_w(after)
                cx_ = L + PAD + tw + 14 + 15
                tail = (check(cx_, y + BH / 2, 15, sw=3.4)
                        + f'<text x="{cx_+25:g}" y="{y+BH/2+FS*.36:g}" {tf} font-weight="600">{after}</text>')
            bw = tw + extra + 2 * PAD
            inner.append(f'<g transform="translate({WX+46} {y+BH/2}) scale(.56)">'
                         f'<circle r="38" fill="#fffbf6" stroke="{NAVY}" stroke-opacity=".15" stroke-width="2.5"/>'
                         f'<g {INK} transform="translate(-2 2) scale(.62)">{queen()}</g></g>')
            inner.append(f'<rect x="{L}" y="{y}" width="{bw:g}" height="{BH}" rx="18" fill="#fffbf6" '
                         f'stroke="{NAVY}" stroke-opacity=".3" stroke-width="1.5"/>')
            inner.append(f'<text x="{L+PAD}" y="{y+BH/2+FS*.36:g}" {tf}>{txt}</text>' + tail)
            if att == "codex":
                inner.append(f'<g {INK} transform="translate({L+bw+30:g} {y+BH/2-4})">{bubble("codex", 2.3)}</g>')
        parts.append(f'<g class="m{i}">{"".join(inner)}</g>')

    # “…”正在输入
    for j, slot in enumerate(TYPING_SLOT):
        y = slot_y(slot)
        parts.append(f'<g class="t{j}"><rect x="{L}" y="{y}" width="96" height="{BH}" rx="18" fill="#fffbf6" '
                     f'stroke="{NAVY}" stroke-opacity=".3" stroke-width="1.5"/>'
                     + "".join(f'<circle class="d{k+1}" cx="{L+28+k*20}" cy="{y+BH/2}" r="5" fill="{GREY}"/>' for k in range(3))
                     + "</g>")

    # 右边：工蜂 a 的格子
    cx, cy = 1056, 214
    parts.append(f'<path d="M{WX+WW+14} {cy}H{cx-80}" stroke="{LINE}" stroke-width="2.5" stroke-dasharray="2 9" stroke-linecap="round"/>')
    parts.append(f'<g {INK}><g transform="translate({cx} {cy}) scale(1.08)">{honey_cell(cls="wk", inner=worker())}</g>'
                 f'<g class="wb"><g transform="translate({cx} {cy-100})">{bubble("codex", 2.6)}</g></g></g>')
    parts.append(f'<text x="{cx}" y="{cy+118}" text-anchor="middle" font-family="{FONT}" font-size="30" '
                 f'font-weight="600" fill="{GREY}">工蜂 a</text>')

    svg = svg_doc(W, H, "在 main-蜂王 窗口里派活",
                  "一个名为 main-蜂王 的对话窗口。你说“帮我派第一件活”，蜂王回复“已派给工蜂 a，去找练习卡片”，"
                  "旁边一个 Codex 气泡；接着回复“工蜂 a 找到了「卡片-7Q2」”，后面一个对勾和“第一次派活成功”。"
                  "然后你说“让工蜂 a 把测试全跑一遍”，蜂王回复“跑完了：3 个失败”。"
                  "右边是工蜂 a 的蜂巢格，干活时蜂蜜升起，做完回落。",
                  "\n".join(parts), css="\n".join(css), defs_xml=defs())
    write("chat-demo.svg", svg)


if __name__ == "__main__":
    build()
