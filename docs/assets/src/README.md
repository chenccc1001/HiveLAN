# 插图源文件

`docs/assets/` 里的插图都由这里的脚本生成，改图请改脚本，不要手改 SVG。

需要：Python 3.9 或更高（只用标准库）。`social.png` 还需要 Google Chrome（用无头模式截图；别的位置用环境变量 `CHROME` 指定）。

```bash
cd docs/assets/src
python3 build.py          # 全部重新生成
python3 hive_story.py     # 只生成主动画 hive-story.svg、英文版 hive-story-en.svg 和两者的深色版
python3 who_for.py        # 只生成适合谁的 8 张（中英 × 桌面/手机 × 浅/深），start_steps.py、chat_demo.py、how_it_works.py 同理
```

| 脚本 | 生成 |
|---|---|
| `hive_art.py` | 公共部件和线稿规范：颜色、线宽、字号、蜂巢格 `cell()`、蜜蜂 `bee()`、笔记本 `laptop()`、气泡，原理图用的钥匙、门、包裹、一句话、路由器；深色配色表 `DARK` 和 `dark_mode()`（不单独运行） |
| `marks.svgfrag` | Codex / Claude / Antigravity 图标片段，图标归各自所有者，仅用于标识 |
| `hive_story.py` | `hive-story.svg` 主动画（20 秒一循环）；`hive-story-en.svg` 英文版（只换四步名和图例）；两张各有深色版 `*-dark.svg` |
| `wordmark.py` | `wordmark-light.svg` / `wordmark-dark.svg` 字标 |
| `who_for.py` | `who-for.svg` 适合谁（10 秒一循环）；`who-for-mobile.svg` 手机竖排版；英文版 `who-for-en.svg`、`who-for-en-mobile.svg`；以上 4 张各有深色版 `*-dark.svg` |
| `start_steps.py` | `start-steps.svg` 开始三步（12 秒一循环）；`start-steps-mobile.svg` 手机版（三步竖排，每步左边步骤名、右边小笔记本）；英文版 `start-steps-en.svg`、`start-steps-en-mobile.svg`；以上 4 张各有深色版 `*-dark.svg` |
| `chat_demo.py` | `chat-demo.svg` 对话演示（12 秒一循环）；`chat-demo-mobile.svg` 手机竖排版；英文版 `chat-demo-en.svg`、`chat-demo-en-mobile.svg`；以上 4 张各有深色版 `*-dark.svg` |
| `how_it_works.py` | `how-it-works.svg` 原理（14 秒一循环）：Orca 派活、Tailscale 铺路、SSH 开门、Codex 干活；`how-it-works-mobile.svg` 手机版（两台电脑上下排）；英文版 `how-it-works-en.svg`、`how-it-works-en-mobile.svg`；以上 4 张各有深色版 `*-dark.svg` |
| `buttons.py` | 首屏入口按钮 `btn-start.svg`、`btn-more.svg`、`btn-more-dark.svg`，英文版 `*-en.svg`（静态） |
| `footer.py` | `footer-light.svg` / `footer-dark.svg` 页尾收尾图（静态） |
| `social.py` | `src/social.svg` → `social.png` 社交预览图（1280×640） |

约定：画布宽 1200（社交图 1280；手机版 600；按钮按 1:1 像素画）；图里文字不小于 28px（主动画的图例和步骤条约 20–22px）；每张 SVG 不超过 60KB；动画周期不短于 6 秒，并且在“减少动态效果”时停在完成后的画面。改图后在 README 的图片地址里把 `?v=` 版本号加一，避免 GitHub 缓存旧图。

## 线稿规范

辅助插图（适合谁、开始三步、对话演示、原理、页尾）都按这一套画，数值写在 `hive_art.py` 顶部，脚本只引用常量，不自己写数字。主动画 `hive-story.svg` 是用户定稿的，不按这里改。

**颜色**（和主动画一致）

| 用途 | 值 |
|---|---|
| 线稿、主文字 | 深蓝 `#1d2233`（`NAVY`） |
| 蜂蜜、强调、完成 | 蜂蜜橙 `#eda94a`（`HONEY`） |
| 卡片底、蜜蜂肚子 | 米色 `#fffbf6`（`CREAM`） |
| 次要文字、未进行的步骤 | 灰蓝 `#5b6275`（`GREY`，米色底上对比度约 6:1） |
| 连接线（未激活） | `#d9d3c9`（`LINE`） |
| 深色版线条和字 | 浅米 `#f3ede3`（`DARK_TEXT`） |

深色版的整套换色见下面「深浅两版」。

**线条**（画布单位，缩放后的部件按比例反算，画出来一样粗）

- 主轮廓 2.5：设备外框、蜂巢格、任务路线。设备轮廓用 85% 深蓝，蜂巢格轮廓用 42% 深蓝（和主动画一致）。
- 细节 1.5：屏幕内框、分隔线、转轴缝、气泡描边、蛛网。
- 蜜蜂描边 2.2：两档蜜蜂都一样粗（`bee()` 自动反算）。
- 圆角：大卡 16、小卡 14、设备 12、屏幕 6；圆头圆角连接。

**设备和角色**

- 一台电脑一律画成线稿笔记本（`laptop()`，屏幕比例约 1.53；小号 184×120，开始三步用大号 264×170）。
- 主力电脑：屏幕里或屏幕右上角放戴王冠的蜂王；另一台电脑：放工蜂。开始三步里三台笔记本的蜜蜂都趴在屏幕右上角同一位置。
- 蜂巢格只用在主动画、字标、“格内蜂”（工蜂头像、几台电脑并排）。
- 蜜蜂两档：主角 `BEE_HERO`（缩放 1.5，约 80 宽，笔记本屏幕里唯一的角色）；格内 `BEE_SMALL`（缩放 1.0，约 55 宽，蜂巢格里、趴在屏幕角上）。格内蜂所在的格子缩放 0.72（半径约 46）。对话头像是格内蜂再缩到 0.78，放在直径 58 的蜂蜜色圆底里。
- 任务气泡统一缩放 2.3；任务路线用蜂蜜色圆点虚线 + 小箭头。
- 原理图例外：Codex 图标在那里只表示“干活的 Codex”，路上走的活画成 `message()`（窗口里那句话的缩小版），免得看成 Codex 自己跑过去；路多一层淡蜂蜜色路面，不加箭头。

**字号阶梯**

- 图里所有字都是 28（`FS_LABEL` = `FS_BODY` = 28）。在 1012 宽的页面上约 23px，比 GitHub 的 H2（24px 粗体）小一点，图不会抢标题。
- 同一级用同一字重：标签（卡片标题、名字、窗口标题）500 中等；正文（对话气泡）400 常规；只有“当前步骤”和“第一次派活成功”用 600 加粗。
- 未进行的步骤用灰蓝 `#5b6275` 常规字重，不再降透明度。
- 名字里的英文连字符（`main-蜂王`、`示例卡-7Q2mK8`）用 `latin_hyphen()` 换成西文字体，否则 PingFang 会把 `-` 画得像长破折号。

**深浅两版**

- 透明底的图（字标、页尾）做深浅两版：深色版线条和字改成浅米，蜂巢格内底仍是米色（蜜蜂白肚子要有底色）。
- 四张米色卡片图（适合谁、开始三步、对话演示、原理）连同手机版、英文版，各出一张深色版 `*-dark.svg`（共 16 张）。四块米色面板连排在深色页面上像一串光斑，所以换成真正的深色版。
- 主动画 `hive-story.svg` 的深色版 `hive-story-dark.svg`、`hive-story-en-dark.svg`（用户同意后加的）：构图、文字、动画逐帧不变，只换颜色，配色同上；中间那格最后由深蓝实底变成浅米实底。生成方法是 `hive_story.py` 里的 `dark()` 对浅色输出做替换，浅色版逐字节不变。
- 深色版不另画：同一个 `build()` 在 `hive_art.dark_mode()` 里再跑一遍，`write()` 按 `DARK` 表换色、文件名加 `-dark`。不在深色模式时部件输出和原来一样，浅色版逐字节不变（改脚本后用 `shasum` 对比）。
- 深色配色（`hive_art.py` 顶部 `DARK`）：

| 浅色 | 深色 | 用途 |
|---|---|---|
| 米色 `#fffbf6` | `#161b22` | 大卡片底（GitHub 深色页面上一层的灰）、对话气泡 |
| 白 `#ffffff` | `#1c2129` | 内层小卡、对话窗口、笔记本外壳：比大卡片亮一档，层次和浅色版一样 |
| 深蓝 `#1d2233` | 浅米 `#f3ede3` | 线稿、主文字（对小卡约 14:1） |
| 灰蓝 `#5b6275` | 暖灰 `#a9a398` | 次要文字、未进行的步骤（对小卡约 6.5:1） |
| `#d9d3c9` / `#ebe5db` | `#3a3f48` / `#2e343d` | 未激活的连接线、手机版时间线 |
| 米色（蜂巢格内底） | 暖深色 `#2a2620` | 格子里的蜜蜂和蜂蜜有自己的底，和蜂蜜同一色相 |
| 米色（笔记本屏幕）/ 深蓝（终端） | `#12161c` / `#0d1117` | 屏幕比外壳暗，像熄着的屏 |
| 大卡片描边 | 蜂蜜色 30% | 一圈淡淡的暖边，和页顶米色的主动画呼应 |

- 不换色的东西：蜂蜜橙、品牌图标、窗口三色点；蜜蜂和任务气泡是“实物”，仍是米色身子 + 深蓝条纹和眼睛（部件里用 `keep()` 标出）。只有蜜蜂身体外面贴着底色的触角和尾针改成浅米，否则在深色底上看不见。
- 背景蜂巢纹理在深色版里透明度减半，否则显得花。
- README 里每张图的 `<picture>` 写 4 个分支，顺序固定（已在真实 GitHub 页面上实测）：

```html
<picture>
  <source media="(prefers-color-scheme: dark) and (max-width: 600px)" srcset="docs/assets/who-for-mobile-dark.svg?v=1" />
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/who-for-dark.svg?v=1" />
  <source media="(max-width: 600px)" srcset="docs/assets/who-for-mobile.svg?v=1" />
  <img src="docs/assets/who-for.svg?v=3" width="100%" alt="…" />
</picture>
```

- 跟的是 GitHub 的主题设置（`<picture>` 的媒体查询），不要把深色写进 SVG 内部的 `@media (prefers-color-scheme: dark)`：`<img>` 里的 SVG 跟的是操作系统设置，系统浅色、GitHub 深色时会对不上。
- 徽章（shields.io）的深蓝标签在深色页面上和底色几乎一样，看不出边界；深色下用 `<picture>` 换成浅一档的深蓝 `labelColor=3a4158`，浅色仍是 `1d2233`。

**手机版（`*-mobile.svg`）**

- 适合谁、开始三步、对话演示、原理各有一张手机版，画布宽 600，内容竖着排。README 里用 `<picture>` 加 `<source media="(max-width: 600px)" srcset="…-mobile.svg?v=N" />`，窄屏自动换成手机版（已在真实 GitHub 页面上实测）；深色手机版见上面「深浅两版」。主动画不做手机版。
- 手机版不重新画插画：同一个脚本里的同一套部件和动画，只是排法不同（插画按桌面坐标画好，再整体平移到手机卡片里），所以两版永远一致。
- 图里字仍是 28：600 宽画布在 390 宽手机上缩到约 0.6 倍，字约 17px，能读。
- 高度控制在手机上一屏以内（最高的开始三步约 600px）。
- 放不下一行的文字换成两行（适合谁的标签、对话里“第一次派活成功”），不缩字号。

**英文版（`*-en.svg`、`*-en-mobile.svg`）**

- README_EN 用英文版插图：同一个脚本、同一套插画和动画，只换图里的字。中文图逐字节不变（改脚本后用 `shasum` 对比）。
- 文案和 README_EN 的意思一致：适合谁的标签只写在图里；开始三步的步骤名是三个步骤标题的短写；对话 5 条按中文意译。聊天名和卡名照英文系统上真的会显示的写：`main-queen`、`card-7Q2mK8`。
- 英文字长，字号不变（仍是 28），放不下就分两行，卡片按需加高：适合谁、开始三步、原理的标签都是两行；对话里“First task done”总是另起一行，手机版再把长消息拆成两行。
- 英文字宽用 `text_w_en()` 估算（Chrome 里实测的字宽表）；中文图仍用 `text_w()`，免得中文图跟着变。
- 主动画英文版：构图、动画不动；四步名换成 Connect the hive / Add workers / Dispatch tasks / Crown the queen，图例换成英文。步骤条按英文字宽重排（圈、字、连线间距同中文版，底条变宽），图例框宽 196→200（再宽会盖住左上角还没飞进来的格子）。

**按钮**

- 主按钮蜂蜜色实底 + 深蓝字，左边带加号的小蜂巢格，右边箭头；次按钮米色底 + 深蓝描边，右边向下箭头。都是深蓝描边加 4 像素深蓝“硬阴影”，和线稿插图一样不模糊。
- 按 1:1 像素画（按钮本体高 46，加阴影共 52），README 里写 `height="52"`；字号 17（英文 16），系统字体。两个按钮同宽，手机放不下时上下换行也整齐。
- 次按钮的米色在深色页面上太亮，做了深色版（深蓝底、浅米描边和字），用 `prefers-color-scheme` 的 `<picture>` 切换；主按钮只有一版。

**动画**

- 周期 ≥ 6 秒；第 0 帧就要是一张完整、能看懂的图（静态截图、预览工具只看得到第 0 帧）。
- 循环重置不能突然清空大片区域：用淡出 + 回滚，或者让“未轮到”的部分一直画着完整画面。
- `prefers-reduced-motion` 时停在完成后的画面。
