"""主动画 hive-story.svg 的生成器（1200×560，20 秒一循环）。

四步：连接蜂巢 → 填入工蜂 → 派发任务 → 蜂王登基。
运行：python3 hive_story.py   （写到 ../hive-story.svg、英文版 ../hive-story-en.svg 和两者的 -dark 深色版）
"""
from hive_art import ASSETS, marks, FONT

# 第 F 条裁决：GitHub 把 1200 宽的图缩到约 830，图例和步骤条按比例放大，动画不动。
LEG_SCALE = 1.5    # 图例 13.5px → 约 20px
SB_SCALE = 1.55    # 步骤条 14.5px → 约 22.5px
SB_Y = 515         # 放大后的步骤条中心高度（原 528）
LEGACY = False     # True 时输出与旧版逐字节相同（用于核对移植）

DESC = '四步动画。开始时只有中间一台电脑，蜂巢格装满蜂蜜，里面的蜜蜂满头大汗，头顶叠着五个对话气泡，里面是 Codex、Claude、Antigravity 的图标，代表它独自运行的智能体；另外六个空格子（代表其他电脑）零散地分布在远处。一、连接蜂巢：六个格子被拉过来，卡进蜂王周围的空位，围成蜂巢。二、填入工蜂：五个格子里依次出现工蜂，有一格暂时空着。三、派发任务：四个气泡一个个飞到工蜂头顶，一只分到两个，两只各分到一个，两只待命；分到越多蜂蜜越满。剩下一个气泡做完后消失，中间的蜂蜜随之流走，蜜蜂也平静下来。四、蜂王登基：中间的蜂蜜全部流光，格子变成深蓝色，里面出现戴金色王冠的蜂王。左上角图例：六边形格子代表一台电脑，蜜蜂代表 AI 助手，气泡代表正在跑的智能体，蜂蜜多少代表电脑负荷。底部步骤条高亮当前步骤，完成的打勾；停留几秒后循环。'
QX,QY=600,250
off={'A':(-60,-104),'B':(60,-104),'C':(120,0),'D':(-120,0),'E':(60,104),'F':(-60,104)}
end={k:(QX+x,QY+y) for k,(x,y) in off.items()}
start={'A':(420,146),'B':(1020,146),'C':(840,250),'D':(180,354),'E':(900,354),'F':(420,354)}
glide={'A':(5,17),'B':(7,20.5),'C':(4.5,15),'D':(6,19),'E':(8,19.5),'F':(5.5,16)}
A20="20s infinite"
css=[]
def T(x,y): return f"translate({x:g}px,{y:g}px)"
EASE="cubic-bezier(.45,0,.2,1)"
for k in 'ABCDEF':
    S=T(*start[k]);E=T(*end[k])
    g0,g1=glide[k]
    css.append(f"@keyframes m{k}{{0%,{g0}%{{transform:{S};animation-timing-function:{EASE}}}{g1}%,97.8%{{transform:{E}}}98.2%,100%{{transform:{S}}}}}.c{k}{{transform:{S};animation:m{k} {A20}}}")
css.append(f"@keyframes hv{{0%,95.5%{{opacity:1}}97.5%,99%{{opacity:0}}100%{{opacity:1}}}}.hive{{animation:hv {A20}}}")
# wake
wake_order='ABCFD'
for i,k in enumerate(wake_order):
    s=26+i*2.5
    css.append(f"@keyframes a{k}{{0%,{s}%{{opacity:0;transform:scale(.3)}}{s+1.2}%{{opacity:1;transform:scale(1.12)}}{s+2}%,97.8%{{opacity:1;transform:scale(1)}}98.2%,100%{{opacity:0;transform:scale(.3)}}}}.a{k}{{opacity:0;animation:a{k} {A20}}}")
# bubbles
arc=[(-30,-24),(0,-26),(30,-24),(-15,-52),(15,-52)]
brand=['codex','claude','antigravity','codex','claude']
headspots={1:[(0,-40)],2:[(-16,-40),(16,-40)]}
plan=[(4,'A'),(3,'F'),(2,'C'),(1,None),(0,'A')]
counts={'A':2,'C':1,'F':1}
used={k:0 for k in counts}
arrive={k:[] for k in counts}
bub=[]; rm_b=[]
for n,(idx,k) in enumerate(plan):
    s=round(43+n*4,1)
    p0=(QX+arc[idx][0],QY+arc[idx][1])
    f=lambda p:T(round(p[0],1),round(p[1],1))
    if k is None:
        css.append(f"@keyframes b{n}{{0%,{s}%{{transform:{f(p0)} scale(1);opacity:1}}{s+1:.1f}%{{transform:{f(p0)} scale(1.5);opacity:.6}}{s+1.8:.1f}%,97.8%{{transform:{f(p0)} scale(1.9);opacity:0}}98.2%,100%{{transform:{f(p0)} scale(1);opacity:1}}}}.b{n}{{transform:{f(p0)};animation:b{n} {A20}}}")
        rm_b.append(f".b{n}{{opacity:0}}")
        bub.append(f'<g class="b{n}"><g transform="scale(2.1)"><path d="M-2 6a7 7 0 1 1 4 0l-2 3Z" fill="#fffbf6" stroke="#1d2233" stroke-width=".8"/><use href="#mk-{brand[idx]}" x="-5" y="-5.5" width="10" height="10" stroke="none"/></g></g>')
        continue
    hx,hy=headspots[counts[k]][used[k]]; used[k]+=1
    p1=(end[k][0]+hx,end[k][1]+hy)
    mid=((p0[0]+p1[0])/2,(p0[1]+p1[1])/2-34)
    css.append(f"@keyframes b{n}{{0%,{s}%{{transform:{f(p0)};animation-timing-function:ease-in}}{s+1.3:.1f}%{{transform:{f(mid)};animation-timing-function:ease-out}}{s+2.6:.1f}%,97.8%{{transform:{f(p1)}}}98.2%,100%{{transform:{f(p0)}}}}}.b{n}{{transform:{f(p0)};animation:b{n} {A20}}}")
    rm_b.append(f".b{n}{{transform:{f(p1)}}}")
    bub.append(f'<g class="b{n}"><g transform="scale(2.1)"><path d="M-2 6a7 7 0 1 1 4 0l-2 3Z" fill="#fffbf6" stroke="#1d2233" stroke-width=".8"/><use href="#mk-{brand[idx]}" x="-5" y="-5.5" width="10" height="10" stroke="none"/></g></g>')
    arrive[k].append(s+2.6)
L0,L1,L2=74,21,-21
rm_h=[]
for k,arr in arrive.items():
    fr=[f"0%,{arr[0]:.1f}%{{transform:translateY({L0}px)}}"]
    lv=[L1,L2]
    for j,a in enumerate(arr):
        nxt=f",{arr[j+1]:.1f}%" if j+1<len(arr) else ",97.8%"
        fr.append(f"{a+2:.1f}%{nxt}{{transform:translateY({lv[j]}px)}}")
    fr.append(f"98.2%,100%{{transform:translateY({L0}px)}}")
    css.append(f"@keyframes h{k}{{{''.join(fr)}}}.h{k}{{transform:translateY({L0}px);animation:h{k} {A20}}}")
    rm_h.append(f".h{k}{{transform:translateY({lv[len(arr)-1]}px)}}")
css+=[
f"@keyframes hq{{0%,43%{{transform:translateY(-50px)}}63%,66%{{transform:translateY(30px)}}70%,97.8%{{transform:translateY({L0}px)}}98.2%,100%{{transform:translateY(-50px)}}}}.hq{{transform:translateY(-50px);animation:hq {A20}}}",
f"@keyframes fr{{0%,44%{{opacity:1}}62%,97.8%{{opacity:0}}98.2%,100%{{opacity:1}}}}.fr{{animation:fr {A20}}}",
f"@keyframes qo{{0%,70%{{opacity:1}}72%,97.8%{{opacity:0}}98.2%,100%{{opacity:1}}}}.qo{{animation:qo {A20}}}",
f"@keyframes ca{{0%,44%{{opacity:0}}62%,97.8%{{opacity:1}}98.2%,100%{{opacity:0}}}}.qcalm{{opacity:0;animation:ca {A20}}}",
"@keyframes jit{0%,100%{transform:translate(0,0)}25%{transform:translate(-1.2px,.7px)}50%{transform:translate(1px,-.6px)}75%{transform:translate(-.6px,-.8px)}}.jit{animation:jit .28s linear infinite}",
"@keyframes flk{0%,100%{opacity:.55}50%{opacity:.15}}.flk{animation:flk .16s linear infinite}",
f"@keyframes nv{{0%,71%{{transform:scale(0)}}75%{{transform:scale(1.13)}}76.5%,97.8%{{transform:scale(1.09)}}98.2%,100%{{transform:scale(0)}}}}.nv{{transform:scale(0);animation:nv {A20}}}",
f"@keyframes kb{{0%,74.5%{{opacity:0;transform:scale(.4)}}77%{{opacity:1;transform:scale(1.08)}}78.5%,97.8%{{opacity:1;transform:scale(1)}}98.2%,100%{{opacity:0;transform:scale(.4)}}}}.kb{{opacity:0;animation:kb {A20}}}",
]
def kf(name,pts): return f"@keyframes {name}{{"+"".join(f"{p}{{opacity:{o}}}" for p,o in pts)+"}"
steps=[(0,24),(24,42),(42,66),(66,88)]
for i,(a,b) in enumerate(steps,1):
    if i==1: css.append(kf("s1c",[("0%,23.5%",1),("24.5%,97.5%",0),("98.5%,100%",1)])+f".s1c{{animation:s1c {A20}}}")
    else:
        css.append(kf(f"s{i}u",[(f"0%,{a-.5}%",1),(f"{a+.5}%,97.5%",0),("98.5%,100%",1)])+f".s{i}u{{animation:s{i}u {A20}}}")
        css.append(kf(f"s{i}c",[(f"0%,{a-.5}%",0),(f"{a+.5}%,{b-.5}%",1),(f"{b+.5}%,100%",0)])+f".s{i}c{{opacity:0;animation:s{i}c {A20}}}")
    css.append(kf(f"s{i}d",[(f"0%,{b-.5}%",0),(f"{b+.5}%,97.5%",1),("98.5%,100%",0)])+f".s{i}d{{opacity:0;animation:s{i}d {A20}}}")
rm=["*{animation:none!important}"]+[f".c{k}{{transform:{T(*end[k])}}}" for k in 'ABCDEF']+rm_b+rm_h+[
f".hq{{transform:translateY({L0}px)}}.nv{{transform:scale(1.09)}}",
".fr,.qo,.s1c,.s2c,.s3c,.s4c,.s2u,.s3u,.s4u{opacity:0}",
".aA,.aB,.aC,.aD,.aF,.kb,.s1d,.s2d,.s3d,.s4d{opacity:1}"]
css.append("@media (prefers-reduced-motion:reduce){"+"".join(rm)+"}")

WAVE='<path d="M-60 0C-14 -13 12 13 60 0V140H-60Z" fill="#eda94a" stroke="none"/>'
# background board
board=[]
for j in range(-3,4):
    y=QY+104*j
    for i in range(-6,7):
        x=QX+120*i+(60 if j%2 else 0)
        if -120<=x<=1320: board.append(f'<use href="#cell" x="{x}" y="{y}"/>')
BEE='transform="translate(-33 -34) scale(1.38)"'
cells=[]
for k in 'ABCDEF':
    honey=f'<g clip-path="url(#hc)"><g class="h{k}">{WAVE}</g></g>' if k in counts else ''
    ab='' if k=='E' else f'<g class="a{k}"><g {BEE}><use href="#hl-wings"/><use href="#hl-feelers"/><use href="#hl-body"/><use href="#hl-smile"/></g></g>'
    cells.append(f'''<g class="c{k}"><use href="#cell" fill="#fffbf6" stroke="none"/>{honey}{ab}<use href="#cell" fill="none" stroke="#1d2233" stroke-opacity=".42"/></g>''')
queen=f'''<g transform="translate({QX} {QY})"><use href="#cell" fill="#fffbf6" stroke="#1d2233" stroke-opacity=".42"/><g clip-path="url(#hc)"><g class="hq">{WAVE}</g></g>
<g class="qo"><g transform="translate(-27 -4) scale(1.15)"><use href="#hl-flight"/><use href="#hl-feelers"/><use href="#hl-body"/>
<g class="fr"><path fill="none" d="M27.5 25.5Q35 22.5 42.5 25.5"/><circle cx="37" cy="29.5" r="1.8" stroke="none"/>
<g class="jit"><path fill="none" stroke-width="1.6" d="M-6 22h-7M-4 28h-10M-6 34h-6"/>
<path fill="#fffbf6" stroke-width="1.5" d="M46 12q-3 4 0 5.5q3 -1.5 0 -5.5Z M50 22q-2.4 3.2 0 4.4q2.4 -1.2 0 -4.4Z"/></g></g>
<use href="#hl-smile" class="qcalm"/></g></g>
<use href="#cell" class="nv"/>
<g class="kb"><g transform="translate(-53 -43) scale(1.92)"><use href="#hl-wings" transform="translate(11 2) scale(.88)"/><use href="#hl-royal"/><use href="#hl-tiara"/></g></g></g>'''
# step bar
labels=['连接蜂巢','填入工蜂','派发任务','蜂王登基']
Y=528
def step_bar(labels, cx, x1s, x2s, px, pw):
  sb=[f'<rect x="{px:g}" y="507" width="{pw:g}" height="42" rx="21" fill="#fffbf6" stroke="#1d2233" stroke-opacity=".08"/>']
  for i in range(3):
    x1=x1s[i]; x2=x2s[i]
    sb.append(f'<path d="M{x1} {Y}H{x2}" stroke="#d9d3c9" stroke-width="1.5" stroke-linecap="round"/>')
    sb.append(f'<path class="s{i+1}d" d="M{x1} {Y}H{x2}" stroke="#eda94a" stroke-width="1.5" stroke-linecap="round"/>')
  for i,(c,l) in enumerate(zip(cx,labels),1):
    ccx=c-40; tx=c-26
    if i>1:
        sb.append(f'<g class="s{i}u"><circle cx="{ccx}" cy="{Y}" r="8" fill="none" stroke="#c9c2b6" stroke-width="1.3"/><text x="{ccx}" y="{Y+3.8}" text-anchor="middle" font-size="10.5" fill="#b8b2a7">{i}</text><text x="{tx}" y="{Y+5}" fill="#b8b2a7">{l}</text></g>')
    sb.append(f'<g class="s{i}c"><circle cx="{ccx}" cy="{Y}" r="8" fill="#1d2233"/><text x="{ccx}" y="{Y+3.8}" text-anchor="middle" font-size="10.5" font-weight="600" fill="#fffbf6">{i}</text><text x="{tx}" y="{Y+5}" font-weight="600" fill="#1d2233">{l}</text></g>')
    sb.append(f'<g class="s{i}d"><circle cx="{ccx}" cy="{Y}" r="8" fill="#eda94a"/><path d="M{ccx-3.6} {Y+.2}l2.5 2.6 4.8-5.2" fill="none" stroke="#fffbf6" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/><text x="{tx}" y="{Y+5}" fill="#5b6275">{l}</text></g>')
  return sb
cx=[363,521,679,837]
sb=step_bar(labels, cx, [c+44 for c in cx[:3]], [c-58 for c in cx[1:]], 270, 660)

OLDFONT='-apple-system, &quot;PingFang SC&quot;, &quot;Microsoft YaHei&quot;, sans-serif'
LF=OLDFONT if LEGACY else FONT
LT='' if LEGACY else f' transform="translate(16 18) scale({LEG_SCALE:g}) translate(-16 -18)"'
rows=['蜂巢 = 一台电脑','蜜蜂 = AI 助手','气泡 = 正在跑的 agent','蜂蜜 = 电脑负荷']
NS='stroke-width="7"'
def legend(rows, box_w=196):
  LEG=[]
  for i,l in enumerate(rows):
      y=42+i*30
      if i==0: ic=f'<g transform="translate(36 {y}) scale(.2)"><use href="#cell" fill="#fffbf6" stroke="#1d2233" stroke-opacity=".5" {NS}/></g>'
      if i==1: ic=f'<g transform="translate(36 {y}) scale(.52) translate(-23 -26)" fill="#1d2233" stroke="#1d2233" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><use href="#hl-wings"/><use href="#hl-feelers"/><use href="#hl-body"/><use href="#hl-smile"/></g>'
      if i==2: ic=f'<g transform="translate(36 {y-3}) scale(1.35)"><path d="M-2 6a7 7 0 1 1 4 0l-2 3Z" fill="#fffbf6" stroke="#1d2233" stroke-width=".8"/><use href="#mk-codex" x="-5" y="-5.5" width="10" height="10"/></g>'
      if i==3: ic=f'<g transform="translate(36 {y}) scale(.2)"><use href="#cell" fill="#fffbf6"/><g clip-path="url(#hc)"><path transform="translate(0 -21)" d="M-60 0C-14 -13 12 13 60 0V140H-60Z" fill="#eda94a"/></g><use href="#cell" fill="none" stroke="#1d2233" stroke-opacity=".5" {NS}/></g>'
      LEG.append(ic+f'<text x="56" y="{y+5}">{l}</text>')
  return f'<g font-family="{LF}" font-size="13.5" fill="#5b6275"{LT}><rect x="16" y="18" width="{box_w}" height="122" rx="12" fill="#fffbf6" fill-opacity=".92" stroke="#1d2233" stroke-opacity=".06"/>'+"".join(LEG)+'</g>'
LEGEND=legend(rows)
SBT='' if LEGACY else f' transform="translate(600 {SB_Y}) scale({SB_SCALE:g}) translate(-600 -{Y})"'
MARKS=marks()
def render(title, desc, sb, LEGEND):
  return f'''<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="560" viewBox="0 0 1200 560" role="img" aria-labelledby="title desc">
<title id="title">{title}</title>
<desc id="desc">{desc}</desc>
<defs>
<path id="hl-wings" fill="#fffbf6" fill-opacity=".93" d="M26 22C34 2 17 2 20 13L24 22Z M25 22C15 1 1 13 12 20Q17 23 25 22Z"/>
<path id="hl-flight" fill="#fffbf6" fill-opacity=".93" d="M26 22C35 2 20 0 21 11L24 22Z M25 22C21 -5 3 5 13 16Q17 20 25 22Z"/>
<g id="hl-feelers" fill="none"><path d="M32 20Q32 15 29 13M38 20Q39 14 43 13"/><circle cx="29" cy="13" r=".8"/><circle cx="43" cy="13" r=".8"/></g>
<g id="hl-body"><path d="M6 27L1 29 6 31Z"/><ellipse cx="20" cy="29" rx="15" ry="10" fill="#fffbf6"/><path stroke="none" d="M13 20Q8 29 13 38L18 39Q13 29 18 19Z M21 19Q16 29 21 39L25 38Q20 29 25 20Z"/><circle cx="35" cy="28" r="9" fill="#fffbf6"/></g>
<circle id="hl-smile" cx="38" cy="27" r="1.8" stroke="none"/>
<g id="hl-royal"><path d="M1 29L7 26C16 15 39 15 41 28C41 41 15 43 7 32Z" fill="#eda94a"/><path stroke="none" d="M15 21Q9 29 15 37L20 39Q14 29 20 19Z M25 18Q19 29 25 39L30 38Q24 29 30 18Z"/><circle cx="43" cy="28" r="9.5" fill="#fffbf6"/><circle cx="46" cy="27" r="1.9" stroke="none"/></g>
<path id="hl-tiara" fill="#eda94a" d="M35 16L32 5 40 10 43 3 47 10 54 5 51 16Z"/>
<path id="cell" d="M0 -64L55.43 -32V32L0 64 -55.43 32V-32Z"/>
<clipPath id="hc"><path d="M0 -63L54.56 -31.5V31.5L0 63 -54.56 31.5V-31.5Z"/></clipPath>
{MARKS}
<style>
{chr(10).join(css)}
</style>
</defs>
<rect width="1200" height="560" rx="16" fill="#fffbf6"/>
<g transform="translate(600 250) scale(1.2) translate(-600 -250)">
<g stroke="#5b6275" fill="none" opacity=".09" stroke-width="2" stroke-linejoin="round">{"".join(board)}</g>
<g class="hive" fill="#1d2233" stroke="#1d2233" stroke-width="2" stroke-linejoin="round" stroke-linecap="round">
{chr(10).join(cells)}
{queen}
{"".join(bub)}
</g>
</g>
<g font-family="{LF}" font-size="14.5" fill="none"{SBT}>
{chr(10).join(sb)}
</g>
{LEGEND}
</svg>
'''
svg=render('HiveLAN：一台电脑指挥，几台电脑一起干活', DESC, sb, LEGEND)

# ---- 英文版 hive-story-en.svg：构图、动画和中文版完全一样，只把四步名和图例换成英文 ----
# 英文字长：步骤条按字宽重新排（圈、字、连线的间距和中文版相同，连线短一些、底条宽一些）；图例框宽 196→200
# （再宽会盖住左上那个还没飞进来的格子）。中文版不受影响，逐字节不变。
LABELS_EN=['Connect the hive','Add workers','Dispatch tasks','Crown the queen']
ROWS_EN=['Cell = one computer','Bee = AI helper','Bubble = running agent','Honey = computer load']
DESC_EN=('A four-step animation. At first there is only one computer in the middle: its honeycomb cell is full of honey, the bee '
         'inside is sweating, and five chat bubbles with the Codex, Claude and Antigravity icons are stacked over its head, '
         'standing for the agents it runs alone. Six empty cells (other computers) are scattered far away. 1. Connect the hive: '
         'the six cells glide in and lock into place around the queen, forming a hive. 2. Add workers: worker bees appear in '
         'five cells one by one; one cell stays empty for now. 3. Dispatch tasks: four bubbles fly one by one to the workers; '
         'one worker gets two, two get one each, two stand by; the more work, the more honey. The last bubble finishes and '
         'disappears, the honey in the middle drains away and the bee calms down. 4. Crown the queen: the middle cell turns '
         'dark blue and a queen with a golden crown appears. Top-left legend: a hexagon cell is one computer, a bee is an AI '
         'helper, a bubble is a running agent, honey shows computer load. The step bar at the bottom highlights the current '
         'step and checks off finished ones; after a pause the animation loops.')
def _step_bar_en():
    from hive_art import text_w_en
    ws=[text_w_en(l,14.5,600) for l in LABELS_EN]
    PAD,G1,LINK,G2=24,12,22,10          # 底条内边距；字后空、连线长、圈前空（G1/G2 同中文版）
    pw=2*PAD+sum(16+6+w for w in ws)+3*(G1+LINK+G2)
    px=600-pw/2
    cx=[];x1s=[];x2s=[];x=px+PAD
    for w in ws:
        cx.append(round(x+8+40,1))       # c = 圈心 + 40（与中文版 step_bar 的约定一致）
        x+=16+6+w
        x1s.append(round(x+G1,1)); x2s.append(round(x+G1+LINK,1))
        x+=G1+LINK+G2
    return step_bar(LABELS_EN, cx, x1s[:3], x2s[:3], round(px,1), round(pw,1))
svg_en=render('HiveLAN: one computer leads, several work together', DESC_EN, _step_bar_en(), legend(ROWS_EN, 200))

# ---- 深色版 hive-story-dark.svg / hive-story-en-dark.svg：构图、文字、动画完全不变，只换颜色 ----
# 配色和三张辅助图的深色版一致（hive_art.DARK）：底变 GitHub 深灰，线稿和字变浅米，蜂蜜橙不变；
# 蜜蜂和气泡是“实物”，保持米色身子 + 深蓝墨线；蜂巢格内底用暖深色 DARK_CELL；中间那格在最后一步
# 由深蓝实底变成浅米实底（反转后仍是全图最醒目的一格）。浅色版逐字节不变。
def dark(s):
    import hive_art as H
    with H.dark_mode():
        k, kc, cell = H.keep(H.NAVY), H.keep(H.CREAM), H.keep(H.DARK_CELL)
        defs = H._bee_defs_dark()
    for old, new, n in (
        (H.BEE_DEFS, defs, 1),
        ('fill="#fffbf6" stroke="#1d2233" stroke-width=".8"', f'fill="{kc}" stroke="{k}" stroke-width=".8"', None),
        ('<g class="qo">', f'<g class="qo" fill="{k}" stroke="{k}">', 1),
        ('<path fill="#fffbf6" stroke-width="1.5"', f'<path fill="{kc}" stroke-width="1.5"', 1),
        ('<use href="#cell" fill="#fffbf6"', f'<use href="#cell" fill="{cell}"', None),
        ('<g stroke="#5b6275" fill="none" opacity=".09"', '<g stroke="#5b6275" fill="none" opacity=".045"', 1),
        ('<rect width="1200" height="560" rx="16" fill="#fffbf6"/>',
         f'<rect width="1200" height="560" rx="16" fill="#fffbf6"/><rect x=".5" y=".5" width="1199" height="559" rx="15.5" '
         f'fill="none" stroke="{H.keep(H.DARK_EDGE)}" stroke-opacity=".3"/>', 1),
    ):
        assert (s.count(old) == n) if n else s.count(old) > 0, old[:40]
        s = s.replace(old, new)
    return H.recolor(s)
svg_dark, svg_en_dark = dark(svg), dark(svg_en)
if __name__ == '__main__':
    import sys
    out = ASSETS / 'hive-story.svg' if len(sys.argv) < 2 else sys.argv[1]
    open(out, 'w', encoding='utf-8').write(svg); print(f'hive-story.svg: {len(svg.encode())} bytes')
    if len(sys.argv) < 2:
        open(ASSETS / 'hive-story-en.svg', 'w', encoding='utf-8').write(svg_en); print(f'hive-story-en.svg: {len(svg_en.encode())} bytes')
        for n, t in (('hive-story-dark.svg', svg_dark), ('hive-story-en-dark.svg', svg_en_dark)):
            open(ASSETS / n, 'w', encoding='utf-8').write(t); print(f'{n}: {len(t.encode())} bytes')
