# 插图源文件

`docs/assets/` 里的插图都由这里的脚本生成，改图请改脚本，不要手改 SVG。

需要：Python 3.9 或更高（只用标准库）。`social.png` 还需要 Google Chrome（用无头模式截图；别的位置用环境变量 `CHROME` 指定）。

```bash
cd docs/assets/src
python3 build.py          # 全部重新生成
python3 hive_story.py     # 只生成主动画 hive-story.svg
```

| 脚本 | 生成 |
|---|---|
| `hive_art.py` | 公共部件：颜色、蜂巢格、线稿蜜蜂、气泡、字体（不单独运行） |
| `marks.svgfrag` | Codex / Claude / Antigravity 图标片段，图标归各自所有者，仅用于标识 |
| `hive_story.py` | `hive-story.svg` 主动画（20 秒一循环） |
| `wordmark.py` | `wordmark-light.svg` / `wordmark-dark.svg` 字标 |
| `who_for.py` | `who-for.svg` 适合谁 |
| `start_steps.py` | `start-steps.svg` 开始三步（12 秒一循环） |
| `chat_demo.py` | `chat-demo.svg` 对话演示（16 秒一循环） |
| `social.py` | `src/social.svg` → `social.png` 社交预览图（1280×640） |

约定：画布宽 1200（社交图 1280）；图里文字不小于 28px（主动画的图例和步骤条约 20–22px）；每张 SVG 不超过 60KB；动画周期不短于 6 秒，并且在“减少动态效果”时停在完成后的画面。改图后在 README 的图片地址里把 `?v=` 版本号加一，避免 GitHub 缓存旧图。
