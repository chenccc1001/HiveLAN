# Windows 当蜂王（方案草案，尚未实测）

建议第一轮用 **Git Bash 跑 hive，Windows 原生 Codex 做蜂王，官方 Tailscale 客户端负责联网**。先从 Windows 向 Mac 派活，单独验证蜂王，再接入 Windows 工蜂。暂时不引入 WSL，避免同时维护两套用户目录、SSH 钥匙和网络环境。

蜂王只主动连工蜂。**不要运行 join.ps1，不安装或启用 SSH 服务端，不写入任何 authorized_keys，不开放入站规则。** 蜂王只保管蜂群钥匙并分发给工蜂。工蜂交回的文字当资料看，代码取回后先审查，测试仍在工蜂上跑。

## Git Bash 能直接跑哪些部分

[Git for Windows](https://gitforwindows.org/) 提供 Bash 和 Git。[发行说明](https://github.com/git-for-windows/build-extra/blob/main/ReleaseNotes.md) 记录了随包工具和外部 SSH 选项。先在 Git Bash 核对实际安装，缺任一项就先修正工具路径。Windows 内置 OpenSSH 客户端和 Git 自带 SSH 对路径的理解可能不同，建议 hive 与 Git 传输统一用随包 SSH。

```bash
for tool in bash git ssh ssh-keygen curl tar cygpath powershell.exe; do
  command -v "$tool" || exit 1
done
git --version
ssh -V
curl --version
command -v tailscale.exe || test -x '/c/Program Files/Tailscale/tailscale.exe'
```

- **入口与目录。** 先用 `bash ~/.hive/bin/hive list` 做只读验证。Codex 从 PowerShell 发起时可调用 `& "$env:ProgramFiles\Git\bin\bash.exe" -lc 'bash ~/.hive/bin/hive list'`。派活时把任务走标准输入，避免把任务文本拼进命令。需验证 PATH、LF 换行、脚本执行权限和 Git Bash 的 HOME 是否与 Windows 用户目录一致。私钥和令牌用 NTFS ACL 保护，不能只检查 `chmod 600`。
- **组网。** 在蜂王安装[官方 Windows 客户端](https://tailscale.com/docs/install/windows)并登录。建议 `tailscale_cli` 先找 PATH 中的 `tailscale.exe`，再将 [默认路径](https://tailscale.com/docs/how-to/run-unattended) `C:\Program Files\Tailscale\tailscale.exe` 用 `cygpath -u` 转换。调用时给整个路径加双引号。检查 `status --json`、设备发现、API 凭据和代理设置。Windows 端邀请命令应以文本交付给工蜂，不能在蜂王本地执行。
- **JSON。** Windows 没有 macOS 的 plutil。建议在 `common.sh` 的 `json_get <文件> <键路径>` 内分支，Windows 用系统 PowerShell 的 [ConvertFrom-Json](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/convertfrom-json?view=powershell-5.1)。用 `cygpath -w` 转文件名，文件和键路径通过环境变量传入固定脚本，不插入 PowerShell 源码。按 UTF-8 读整个文件，用点拆键，数字段在数组上取下标，其他段在 `PSObject.Properties` 取值。缺键或越界返回非零，保留 0 和 false，用 UTF-8 输出标量并核对布尔值、空值、换行与 macOS 一致。PowerShell 5.1 需防单元素数组被管道展开。真机还要测逐行读事件的启动耗时。
- **传输。** 先用 `hive_ssh` 检查 `pwd`、`command -v git` 和 `command -v bash`，再验证 `hive_ssh_stdin` 的 tar 字节流与 Git 推拉。留意 [MSYS2 的自动路径转换](https://www.msys2.org/docs/filesystem-paths/)，尤其是远程路径、含空格的 `-F` 参数与传给原生程序的 `-C`。仅对发生误转换的调用设置 `MSYS2_ARG_CONV_EXCL`。不要让 PowerShell 5.1 文本管道中转二进制数据。

## Codex 的两种角色

[官方 Windows 部署说明](https://learn.chatgpt.com/docs/enterprise/windows-deployment)提供原生 CLI 安装方式，[Windows 沙箱说明](https://developers.openai.com/codex/windows/)覆盖原生运行。下面是待验证的使用顺序。

| 角色 | 安装与登录 | 真机要确认 |
|---|---|---|
| 蜂王 | 使用 Windows 桌面应用，或已有 Node.js 时用 `npm install -g @openai/codex`、`codex login` 登录本机 CLI | 应用能否调用 Git Bash、读取专用密钥和访问网络。仅放行明确的 hive 入口，避免给任意 Bash 文本免确认权限 |
| 工蜂 | 蜂王经 SSH 从 [Codex 官方发布页](https://github.com/openai/codex/releases)选固定版本的 Windows MSVC 包，校验摘要，按架构解压到用户目录，保留配套文件并提供 `~/.local/bin/codex.exe` 入口 | 用同一 SSH 账户跑 `codex --version`、`codex login --device-auth`，仅将网址和验证码转给蜂王操作，随后用 `codex login status` 检查 |

[设备码登录](https://learn.chatgpt.com/docs/auth?surface=cli)可能需要先在账户或工作区启用。每台独立登录，不复制凭据，不把验证码写进任务日志。核对非交互 SSH 和重新登录后是否还能读取同一用户的凭据。若原生沙箱首次配置需要桌面交互，应记录为“一次授权”流程的障碍。

[非交互模式](https://developers.openai.com/codex/noninteractive/)和 [CLI 参数说明](https://learn.chatgpt.com/docs/cli/reference)支持用 `codex exec` 运行脚本任务。先在工蜂的隔离测试仓库中做只读探测，以下路径变量沿用 Git Bash，原生程序的文件参数手动转为 Windows 路径。

```bash
codex exec --json --skip-git-repo-check -C "$(cygpath -w "$worktree")" \
  -o "$(cygpath -w "$task/last.txt")" - < "$task/prompt.txt" \
  > "$task/events.jsonl" 2> "$task/stderr.log"
```

记录退出码，验证 `thread.started` 的 `thread_id`、末条回复和 `codex exec resume --help` 对应的续跑命令。正式写入权限按 CONTRACT §6 在受信工蜂单独核准。Windows SSH 断开可能终止子进程，需用真实长任务验证 `nohup`、PID、状态和续跑；若失败，再评估同一账户的任务计划程序及其凭据访问。蜂王不执行取回的工蜂代码。

## 建议协调后修改 CONTRACT（本文未改约定）

| 条款 | 建议 |
|---|---|
| §0、§7 | 保持核心 Bash 3.2 兼容，允许 Windows 加入入口用 PowerShell 5.1。邀请增加目标系统选择，输出 [Windows 一行命令](README.md)，明确版本号不含 v、Windows 的 ReleaseBase 保留不用 |
| §2、§3 | 增加 `OS=windows`，首轮 `ARCH=x86_64`。明确登录名使用本地账户小写 UTF-8，解码后检查控制字符、空格和引号，安全写入配置。约定 Windows 私钥和令牌的等效 ACL |
| §4 | 保留公共函数名，补充 JSON、CLI 搜索路径、原生路径转换与非交互 Git Bash 的 PATH 初始化。Windows 工蜂 SSH 先实测 `~/.hive/bin/hive _worker` 的引用规则 |
| §5 | add、remove 和蜂群公钥轮换共用 Windows 公钥位置判定，管理员共享文件须保留 ACL 和其他行。验证普通用户与管理员登录后的实际权限，不能依赖远程弹 UAC |
| §6 | 增加 Windows 可执行文件、配套文件、摘要校验和断线后后台进程的验收标准。安装脚本及蜂王的 Codex 规则需另做 Windows 分支 |

验收顺序为 Win→Mac、Mac→Win、Win→Win。每组走完邀请、加入、认领、登录、派活、断线、追问、取回与移除。确认蜂王没有新增 SSH 入口，取回只产生分支，移除保留项目和非 HiveLAN 公钥。
