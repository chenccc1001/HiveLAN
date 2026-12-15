# SSH 文件查看（Orca 插件）

在 Orca 右侧边栏（云朵图标「远端文件」）**只读**浏览远端服务器（GPU 服务器、实验室服务器等）上的文件。

- 目录：树状展开。单击选中，文件夹单击展开 / 收起，**双击文件打开预览**；键盘 ↑↓ 移动、→ 展开、← 收起、回车打开。
  ↑ 上一级、⌂ 回默认目录、⟳ 刷新（保留展开状态）；路径框输入路径回车换根目录；右键文件夹可「设为根目录」。记住上次的根目录。
- 复制路径：右键 → 复制完整路径 / 文件名 / 所在文件夹路径；或 **⌥⌘C** 复制选中项的完整路径。
- 代码 / 文本：语法高亮（R、Python、Shell、YAML 等），先读前 512 KB，可加载到 2 MB；`.gz` 自动解压显示。
- TSV / CSV（含 `.gz`）：表格显示前 1000 行，可切换看原文。
- PDF、图片：触控板双指捏合缩放，也有 －/＋/适应 按钮；可「保存到本机」。

## 配置

1. 主力机（装 Orca 桌面版的那台）的 `~/.ssh/config` 里有一个能免密码登录服务器的别名，比如 `my-server`。
2. 创建 `~/.config/orca-ssh-file-viewer/config.json`：

```json
{ "host": "my-server", "home": "~/projects" }
```

- `host`：SSH 别名（必填）。
- `home`：默认入口目录（可选，默认 `~`）。

改配置后不用重载插件，点 ⟳ 即可。

## 安装（开发模式）

```sh
cp -R plugins/ssh-file-viewer ~/orca-plugins/ssh-file-viewer
orca plugin dev load ~/orca-plugins/ssh-file-viewer      # 首次加载，界面里批准权限
orca plugin dev reload ~/orca-plugins/ssh-file-viewer    # 改代码后重载
```

（macOS 上如果 PATH 里没有 `orca`：`/Applications/Orca.app/Contents/Resources/bin/orca`。具体子命令以 `orca plugin --help` 为准。）

插件只能装在 **Orca 桌面版**；无界面的 Orca 后台不支持插件。

## 原理与安全

- 后台程序（`src/worker.ts`）在主力机上执行 `ssh <host>`，只用 `find / head / stat / dd / gzip -dc` 读取，**不在服务器上安装、写入或删除任何东西**。
- 权限：在本机运行自己的程序（trusted-worker）+ 自己的存储（storage:own，存上次的目录）。
- 剪贴板由本机 `pbcopy` 写入（目前仅 macOS）。
- 服务器端需要 GNU coreutils / findutils（一般 Linux 服务器都有）。

第三方库（`vendor/`）：pdf.js 4.10.38（Apache-2.0）、highlight.js 11.13.0（BSD-3-Clause），许可文件在 `vendor/` 里。
