"""装完以后 chat-demo.svg（1200×404）：main-蜂王 对话窗口 + 右边工蜂 a 的笔记本。

蜂王：我来派第一件活 → 蜂王：已派给工蜂 a，去找练习卡片（带 Codex 气泡）
→ 蜂王：工蜂 a 报回「示例卡-7Q2mK8」✓ 第一次派活成功
→ 你：让工蜂 a 跑一遍测试 → 蜂王：跑完了：3 个没通过

窗口只留 4 行高，像真的聊天窗口一样往上滚，不会出现大半个空窗口。
右边是工蜂 a 的笔记本（和 who-for / start-steps 同一画法），用一根连线接在窗口右边：
派活时 Codex 气泡沿线跑过去，笔记本里蜂蜜升起；做完一个蜂蜜色小点沿线跑回来，蜂王报结果。
前三条（第一次派活成功）从第 0 帧起就在——静态截图、预览工具也能看到完整的第一次派活；
后两条 12 秒一循环：出现 → 窗口上滚一行 → 停住 → 再滚回去（第一条从上面滑回来），所以循环重置时也不会突然清空。
减少动态效果时停在最后的画面：后四条消息都在、工蜂已做完。
"""
from hive_art import (FONT, NAVY, HONEY, GREY, LINE, CREAM, REDUCE, LW, LW_FINE, BEE_HERO,
                      FS_BODY, defs, board, card, bee, laptop, screen_box, bubble, check,
                      latin_hyphen, text_w, text_w_en, svg_doc, write, dark_mode)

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
    ("me", "让工蜂 a 跑一遍测试", None),
    ("q", "跑完了：3 个没通过", None),
]
LOOP = 12

# 英文版：5 条按中文意译；对话名 main-queen、卡名 card-7Q2mK8 是英文系统上程序真的会用的名字。
# 每条可以是几行（元组）；"ok" 的对勾和 First task done 在英文里总是另起一行。
MSGS_EN = [
    ("q", "I'll hand out the first task", None),
    ("q", "Sent to worker a: find the practice card", "codex"),
    ("q", "Worker a reported card-7Q2mK8", "ok"),
    ("me", "Run all the tests on worker a", None),
    ("q", "Done: 3 tests failed", None),
]
MSGS_EN_MOBILE = [MSGS_EN[0], ("q", ("Sent to worker a:", "find the practice card"), "codex"),
                  ("q", "Worker a: card-7Q2mK8", "ok"), MSGS_EN[3], MSGS_EN[4]]


class Layout:
    """桌面版和手机版的尺寸。手机版：窗口 552 宽，“第一次派活成功”换到第二行，工蜂 a 的笔记本放在窗口下面。"""
    def __init__(self, mobile=False, lang="zh"):
        self.mobile = mobile
        self.en = lang == "en"
        if not mobile:
            self.W, self.WW, self.AVX, self.L = W, WW, WX + 46, WX + 90
            self.heights = [BH] * len(MSGS)
        else:
            self.W, self.WW, self.AVX, self.L = 600, 552, WX + 42, WX + 86
            self.heights = [BH, BH, BH + LINE2, BH, BH]
        self.msgs = MSGS
        if self.en:
            self.msgs = [(who, (t,) if isinstance(t, str) else t, att)
                         for who, t, att in (MSGS_EN_MOBILE if mobile else MSGS_EN)]
            self.heights = [BH + LINE2 * (len(t) - 1 + (att == "ok")) for _, t, att in self.msgs]
        self.gap = PITCH - BH
        self.slots = [TOP + sum(h + self.gap for h in self.heights[:i]) for i in range(len(MSGS))]
        self.scroll = self.slots[1] - self.slots[0]
        # 窗口高：正好放下前 ROWS 行（往上滚一行后正好放下后 ROWS 行）
        self.WH = HEAD + 18 + self.slots[ROWS - 1] + self.heights[ROWS - 1] - TOP + 18
        if not mobile:
            self.H = H + (self.WH - WH)       # 英文版窗口高一行，整张跟着加高，笔记本下移一半
            self.LX, self.LTOP = 1008, 116 + (self.WH - WH) // 2
        else:
            self.LX, self.LTOP = 244, WY + self.WH + 64
            self.H = self.LTOP + 120 + 12 + 26


LINE2 = 40   # 手机版气泡第二行的行高


def _render(m):
    css = []
    T = f"{LOOP}s infinite"
    rise = "opacity:0;transform:translateY(10px)"
    on = "opacity:1;transform:translateY(0)"
    W_, WW_, WH_ = m.W, m.WW, m.WH

    # ---- 循环：第 4 条 8% 出现；14–18% 窗口上滚一行；第 5 条 44% 出现；88–96% 滚回、后两条淡出 ----
    css.append(f"@keyframes m3{{0%,8%{{{rise}}}11%,88%{{{on}}}94%,100%{{opacity:0;transform:translateY(0)}}}}"
               f".m3{{opacity:0;animation:m3 {T} ease-out}}")
    css.append(f"@keyframes m4{{0%,44%{{{rise}}}47%,88%{{{on}}}94%,100%{{opacity:0;transform:translateY(0)}}}}"
               f".m4{{opacity:0;animation:m4 {T} ease-out}}")
    css.append(f"@keyframes scr{{0%,14%{{transform:translateY(0)}}18%,88%{{transform:translateY(-{m.scroll}px)}}"
               f"96%,100%{{transform:translateY(0)}}}}.scr{{animation:scr {T} cubic-bezier(.45,0,.2,1)}}")
    # “…”正在输入（第 5 行）
    typ = [(4, "0%,19%{opacity:0}20%,43%{opacity:1}44%,100%{opacity:0}", T)]
    for j, (_, k, a) in enumerate(typ):
        css.append(f"@keyframes t{j}{{{k}}}.t{j}{{opacity:0;animation:t{j} {a}}}")
    css.append("@keyframes dot{0%,100%{transform:translateY(0)}50%{transform:translateY(-5px)}}"
               ".d1{animation:dot 1s infinite}.d2{animation:dot 1s .15s infinite}.d3{animation:dot 1s .3s infinite}")

    # ---- 工蜂 a 的笔记本：桌面版在窗口右边（横线连过去），手机版在窗口下面（竖线连下来）----
    LX, LTOP = m.LX, m.LTOP
    ix, iy, iw, ih = screen_box(LX, LTOP)
    if not m.mobile:
        ly = LTOP + 60                                # 连线高度 = 屏幕中线
        x0, x1 = WX + WW_, LX - 92                    # 连线两端：窗口右边、笔记本左边
        span = x1 - x0
        tr = lambda d: f"transform:translateX({d:g}px)"
    else:
        lx = LX                                       # 竖线 x = 笔记本中线
        y0, y1 = WY + WH_, LTOP
        span = y1 - y0
        tr = lambda d: f"transform:translateY({d:g}px)"
    # 蜂蜜：平时 0（空），干活时升起
    css.append("@keyframes wk{0%,25%{transform:translateY(0)}31%,38%{transform:translateY(-70px)}52%,100%{transform:translateY(0)}}"
               f".wk{{animation:wk {T} cubic-bezier(.45,0,.2,1)}}")
    # 笔记本上方的 Codex 气泡：活在身上时显示
    css.append("@keyframes wb{0%,24.5%{opacity:0;transform:translateY(8px)}25.5%,39%{opacity:1;transform:translateY(0)}40%,100%{opacity:0}}"
               f".wb{{opacity:0;animation:wb {T}}}")
    # 沿线跑：去程气泡 g*，回程蜂蜜点 r*
    css.append(f"@keyframes gl{{0%,19.5%{{{tr(0)};opacity:0}}20%{{opacity:1}}24.5%{{{tr(span)};opacity:1}}"
               f"25.5%,100%{{{tr(span)};opacity:0}}}}.gl{{opacity:0;animation:gl {T} ease-in}}")
    css.append(f"@keyframes rl{{0%,39.5%{{{tr(span)};opacity:0}}40%{{opacity:1}}43.5%{{{tr(0)};opacity:1}}"
               f"44%,100%{{{tr(0)};opacity:0}}}}.rl{{opacity:0;animation:rl {T} ease-in}}")
    css.append(REDUCE + "*{animation:none!important}.m1,.m2,.m3,.m4{opacity:1;transform:none}"
               f".scr{{transform:translateY(-{m.scroll}px)}}"
               ".t0,.wb,.gl,.rl{opacity:0}.wk{transform:none}}")

    parts = [card(W_, m.H), board(W_ // 2, m.H // 2 if m.mobile else 200, W_, m.H, opacity=".07")]

    # ---- 窗口 ----
    parts.append(f'<rect x="{WX}" y="{WY}" width="{WW_}" height="{WH_}" rx="14" fill="#ffffff" stroke="{NAVY}" '
                 f'stroke-opacity=".14" stroke-width="{LW_FINE}"/>')
    parts.append("".join(f'<circle cx="{WX+28+i*20}" cy="{WY+28}" r="6" fill="{c}"/>'
                         for i, c in enumerate(("#e7b0a3", "#efd39a", "#b9d6a8"))))
    parts.append(f'<text x="{WX+WW_/2:g}" y="{WY+38}" text-anchor="middle" font-family="{FONT}" font-size="{FS_BODY}" '
                 f'font-weight="500" fill="{NAVY}">{latin_hyphen("main-queen" if m.en else "main-蜂王")}</text>')
    parts.append(f'<path d="M{WX} {WY+HEAD}H{WX+WW_}" stroke="{NAVY}" stroke-opacity=".08" stroke-width="{LW_FINE}"/>')
    parts.append(f'<clipPath id="body"><rect x="{WX}" y="{WY+HEAD+6}" width="{WW_}" height="{WH_-HEAD-8}"/></clipPath>')

    tf = f'font-family="{FONT}" font-size="{FS_BODY}" fill="{NAVY}"'
    L = m.L              # 蜂王消息左边
    R = WX + WW_ - 24    # 我的消息右边
    PAD = 22
    AV = 29              # 头像半径

    msgs = []
    tw_ = text_w_en if m.en else text_w
    for i, (who, txt, att) in enumerate(m.msgs):
        y = m.slots[i]
        bh = m.heights[i]
        inner = []
        lines = txt if isinstance(txt, tuple) else (txt,)   # 英文：一条消息可以有几行
        nl = len(lines)
        tw = max(tw_(t) for t in lines)
        shown = latin_hyphen(lines[0]) if nl == 1 else "".join(
            f'<tspan x="{{X}}" dy="{0 if k == 0 else LINE2}">{latin_hyphen(t)}</tspan>' for k, t in enumerate(lines))
        if who == "me":
            bw = tw + 2 * PAD
            x = R - bw
            inner.append(f'<rect x="{x:g}" y="{y}" width="{bw:g}" height="{BH}" rx="18" fill="{HONEY}" fill-opacity=".22" '
                         f'stroke="{HONEY}" stroke-width="{LW_FINE}"/>')
            inner.append(f'<text x="{x+PAD:g}" y="{y+BH/2+FS_BODY*.36:g}" {tf}>{shown.replace("{X}", f"{x+PAD:g}")}</text>')
        else:
            extra, tail = 0, ""
            if att == "ok":
                after = "First task done" if m.en else "第一次派活成功"
                aw = text_w_en(after, weight=600) if m.en else text_w(after)
                if bh == BH:          # 同一行：文字后面接对勾和“第一次派活成功”
                    extra = 12 + 30 + 10 + aw
                    cx_, cy_ = L + PAD + tw + 12 + 15, y + BH / 2
                else:                 # 换到下一行
                    extra = max(0, 30 + 10 + aw - tw)
                    cx_, cy_ = L + PAD + 15, y + BH / 2 + LINE2 * nl
                tail = (check(cx_, cy_, 15, sw=3.4)
                        + f'<text x="{cx_+25:g}" y="{cy_+FS_BODY*.36:g}" {tf} font-weight="600">{after}</text>')
            bw = tw + extra + 2 * PAD
            # 头像：蜂蜜色圆底 + 戴王冠的蜂王（比原来大一圈，一眼看出是蜂王）
            ay = y + BH / 2
            inner.append(f'<circle cx="{m.AVX}" cy="{ay}" r="{AV}" fill="{HONEY}" fill-opacity=".18" '
                         f'stroke="{HONEY}" stroke-opacity=".7" stroke-width="{LW_FINE}"/>'
                         + bee(m.AVX - 2, ay + 3, .78, "queen"))
            inner.append(f'<rect x="{L}" y="{y}" width="{bw:g}" height="{bh}" rx="18" fill="{CREAM}" '
                         f'stroke="{NAVY}" stroke-opacity=".3" stroke-width="{LW_FINE}"/>')
            inner.append(f'<text x="{L+PAD}" y="{y+BH/2+FS_BODY*.36:g}" {tf}>{shown.replace("{X}", str(L + PAD))}</text>' + tail)
            if att == "codex":
                inner.append(f'<g transform="translate({L+bw+28:g} {y+bh/2-4})" stroke="{NAVY}">{bubble("codex", BUB)}</g>')
                assert L + bw + 28 + 24 <= WX + WW_, "Codex 气泡超出窗口"
            assert L + bw <= WX + WW_ - 12, f"气泡超出窗口：{txt}"
        msgs.append(f'<g class="m{i}">{"".join(inner)}</g>')

    for j, (slot, _, _) in enumerate(typ):
        y = m.slots[slot]
        msgs.append(f'<g class="t{j}"><rect x="{L}" y="{y}" width="96" height="{BH}" rx="18" fill="{CREAM}" '
                    f'stroke="{NAVY}" stroke-opacity=".3" stroke-width="{LW_FINE}"/>'
                    + "".join(f'<circle class="d{k+1}" cx="{L+28+k*20}" cy="{y+BH/2}" r="5" fill="{GREY}"/>' for k in range(3))
                    + "</g>")
    parts.append(f'<g clip-path="url(#body)"><g class="scr">{"".join(msgs)}</g></g>')

    honey = (f'<g clip-path="url(#scr)"><g transform="translate({LX} {iy+ih+10})"><g class="wk">'
             f'<path d="M-100 0C-40 -10 40 10 100 0V140H-100Z" fill="{HONEY}"/></g></g></g>')
    port = lambda x, y: (f'<circle cx="{x}" cy="{y}" r="5" fill="#ffffff" stroke="{NAVY}" stroke-opacity=".5" '
                         f'stroke-width="{LW_FINE}"/>')
    who_a = "Worker a" if m.en else "工蜂 a"
    if not m.mobile:
        # ---- 连线：窗口右边 → 工蜂 a 的笔记本，两端各一个接口点 ----
        parts.append(f'<path d="M{x0} {ly}H{x1}" stroke="{NAVY}" stroke-opacity=".28" stroke-width="{LW}" stroke-linecap="round"/>'
                     + port(x0, ly))
        parts.append(laptop(LX, LTOP, inner=honey + bee(LX - 6, iy + ih / 2 + 4, BEE_HERO), clip_id="scr")[0])
        parts.append(port(x1, ly))
        wb_at, gl_at, rl_at = (LX, LTOP - 26), (x0, ly - 14), (x0, ly)
        name = (f'<text x="{LX}" y="{LTOP+178}" text-anchor="middle" font-family="{FONT}" font-size="{FS_BODY}" '
                f'font-weight="500" fill="{GREY}">{who_a}</text>')
    else:
        # ---- 连线：窗口下边 → 工蜂 a 的笔记本顶边 ----
        parts.append(f'<path d="M{lx} {y0}V{y1}" stroke="{NAVY}" stroke-opacity=".28" stroke-width="{LW}" stroke-linecap="round"/>')
        parts.append(laptop(LX, LTOP, inner=honey + bee(LX - 6, iy + ih / 2 + 4, BEE_HERO), clip_id="scr")[0])
        parts.append(port(lx, y0) + port(lx, y1))
        wb_at, gl_at, rl_at = (LX + 60, LTOP - 26), (lx, y0 + 4), (lx, y0)
        name = (f'<text x="{LX + 112 + 36}" y="{LTOP + 60 + FS_BODY*.36:g}" font-family="{FONT}" font-size="{FS_BODY}" '
                f'font-weight="500" fill="{GREY}">{who_a}</text>')
    parts.append(f'<g class="wb"><g transform="translate({wb_at[0]} {wb_at[1]})" stroke="{NAVY}">{bubble("codex", BUB)}</g></g>')
    # 沿线跑的东西：去程小气泡、回程蜂蜜点
    parts.append(f'<g class="gl"><g transform="translate({gl_at[0]} {gl_at[1]})" stroke="{NAVY}">{bubble("codex", 1.8)}</g></g>')
    parts.append(f'<g class="rl">{check(rl_at[0], rl_at[1], 11, sw=2.6)}</g>')
    parts.append(name)

    if m.en:
        where = "To the right" if not m.mobile else "Below"
        return svg_doc(W_, m.H, "Handing out tasks in the main-queen chat",
                       "A chat window named main-queen. The queen says “I'll hand out the first task”, then “Sent to "
                       "worker a: find the practice card” with a Codex bubble beside it, then reports that worker a "
                       "sent back the card name card-7Q2mK8, followed by a checkmark and “First task done”. "
                       "Then you say “Run all the tests on worker a” and the queen replies “Done: 3 tests failed”. "
                       f"{where}, a line connects to worker a's laptop: when a task is sent, a bubble travels along "
                       "the line, honey rises on the laptop, and when it's done a checkmark travels back.",
                       "\n".join(parts), css="\n".join(css), defs_xml=defs())
    where = "右边" if not m.mobile else "下面"
    svg = svg_doc(W_, m.H, "在 main-蜂王 窗口里派活",
                  "一个名为 main-蜂王 的对话窗口。蜂王先说“我来派第一件活”，接着说“已派给工蜂 a，去找练习卡片”，"
                  "旁边一个 Codex 气泡；最后回复“工蜂 a 报回「示例卡-7Q2mK8」”，后面一个对勾和“第一次派活成功”。"
                  "然后你说“让工蜂 a 跑一遍测试”，蜂王回复“跑完了：3 个没通过”。"
                  f"{where}一根线连着工蜂 a 的笔记本：派活时气泡沿线跑过去，笔记本里的蜂蜜升起，做完一个对勾沿线跑回来。",
                  "\n".join(parts), css="\n".join(css), defs_xml=defs())
    return svg


def build():
    write("chat-demo.svg", _render(Layout()))


def build_mobile():
    write("chat-demo-mobile.svg", _render(Layout(mobile=True)))


def build_en():
    """英文版 chat-demo-en.svg / chat-demo-en-mobile.svg：同一套画面，消息按中文意译。"""
    write("chat-demo-en.svg", _render(Layout(lang="en")))
    write("chat-demo-en-mobile.svg", _render(Layout(mobile=True, lang="en")))


def build_all():
    """浅色 4 张 + 深色 4 张（*-dark.svg）。"""
    for dark in (False, True):
        with dark_mode(dark):
            build()
            build_mobile()
            build_en()


if __name__ == "__main__":
    build_all()
