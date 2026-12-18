# hive（v3 第 1 级）实现约定

> 所有模块必须遵守这份约定，才能并行开发后拼在一起。设计背景见 `docs/00-设计-v3.md`。
> 状态：尚未实测。改约定要先和蜂王（协调者）确认。

## 0. 总规则

- 语言：bash，**兼容 macOS 自带的 bash 3.2**（不用关联数组、`${x,,}`、`mapfile`、`readarray`、`|&`）；不用 GNU 专有参数（`sed -i ''` 写法、`date` 只用 POSIX 格式）。
- 每个脚本 `set -u`；不依赖 `set -e`，每一步显式检查返回值。
- 面向用户的输出：中文、大白话、一行一件事。错误用 `die "..."`（退出码 1）。
- JSON 只用 `common.sh` 的 `json_get`（macOS 用 `plutil`，不依赖 python）。
- 仓库要公开：代码、注释、测试数据里**不得出现真实 IP、主机名、用户名、邮箱、账号、令牌**。示例用 `hive-a`、`<user>`、`100.x.y.z`、`tskey-auth-XXXX`。
- 蜂王电脑**永远不**往自己的 `authorized_keys` 加任何钥匙、不打开远程登录（"蜂王不开门"）。
- 只碰 HiveLAN 自己的东西：不改 `~/.ssh/config`；改 `authorized_keys` 只增删带 `hive-queen` / `hive-swarm` 注释的行，改前备份为 `authorized_keys.hive-bak-<时间>`。

## 1. 目录结构（仓库内）

```
hive/
  CONTRACT.md          本文件
  VERSION              例如 0.1.0
  bin/hive             入口：解析子命令，source lib/*.sh，调 cmd_<名字>   （W3）
  lib/common.sh        公共函数（见第 4 节）                              （W3）
  lib/enroll.sh        init / invite / token / add / list / status / remove / update  （W3）
  lib/agents.sh        远程装 Codex CLI、设备码登录转发、登录状态          （W4）
  lib/sync.sh          git 同步（推给工蜂、拉回结果）                      （W5）
  lib/task.sh          send / tasks / show / more / fetch                  （W5）
  lib/worker.sh        工蜂端：`hive _worker ...` 的实现                   （W5，W4 加 codex 相关子命令）
  join.sh              新电脑上粘贴的那一行命令下载执行的脚本（macOS）      （W2）
  install.sh           蜂王端安装：放 hive、说明书、Codex 免确认规则        （W6）
  SKILL.md             蜂王的说明书（Codex 读）                            （W6）
  rules/               Codex 免确认规则文件                                （W6）
  build/               编 tailscale / tailscaled 的脚本                     （W1）
  windows/             Windows 版草案（尚未实测）                           （W7）
  tests/               各模块测试（文件名带模块前缀）
```

每个模块文件**只定义函数，不在 source 时执行任何动作**。

## 2. 电脑上的目录

### 蜂王（`~/.hive/`，权限 700）

| 路径 | 内容 |
|---|---|
| `config` | 可 source 的 `KEY=VALUE`：`HIVE_ROLE=queen`、`HIVE_RAW_BASE=<join.sh 所在的原始文件网址前缀>`、`HIVE_RELEASE_BASE=<发布页下载前缀>`、`HIVE_TS_VERSION=<tailscale 版本>` |
| `secrets/tailscale_api_token` | Tailscale API 令牌（600） |
| `keys/queen_ed25519`、`.pub` | 蜂王钥匙，公钥注释 `hive-queen` |
| `keys/swarm_ed25519`、`.pub` | 蜂群钥匙（工蜂之间互通），注释 `hive-swarm`。蜂王只保管、发给工蜂，自己不接受它 |
| `workers/<name>.conf` | `HOST=<tailscale 名字或 100.x>`、`USER=<登录名>`、`OS=darwin`、`ARCH=arm64\|x86_64`、`ADDED=<时间>` |
| `ssh_config` | 由 workers/ 生成；Host 别名 `hive-<name>` |
| `known_hosts` | HiveLAN 专用 |
| `tasks/<task_id>.conf` | `WORKER=`、`PROJECT=`、`AGENT=codex`、`BRANCH=hive/<task_id>`、`CREATED=` |
| `lib/`、`bin/` | 安装后的 hive 本体（install.sh 放） |

`ssh_config` 每个 Host 块：

```
Host hive-<name>
  HostName <HOST>
  User <USER>
  IdentityFile ~/.hive/keys/queen_ed25519
  IdentitiesOnly yes
  StrictHostKeyChecking accept-new
  UserKnownHostsFile ~/.hive/known_hosts
  ServerAliveInterval 30
  ConnectTimeout 10
```

### 工蜂

| 路径 | 内容 |
|---|---|
| `~/.hive/role` | 内容 `worker` |
| `~/.hive/keys/swarm_ed25519` | 蜂群私钥（600） |
| `~/.hive/ssh_config` | 其他工蜂（不含自己、不含蜂王），用蜂群钥匙 |
| `~/.hive/bin/hive`、`~/.hive/lib/` | 蜂王拷过来的 hive 本体 |
| `~/hive/repos/<project>.git` | 裸仓库（备份 + 同步用） |
| `~/hive/work/<task_id>/` | 每个活一个 git worktree |
| `~/.hive/tasks/<task_id>/` | `prompt.txt`、`events.jsonl`（agent 标准输出）、`stderr.log`、`last.txt`（最后一条回复）、`session`（对话编号）、`status`（`running\|done\|failed`）、`exit_code`、`pid`、`started`、`finished` |

## 3. 名字和编号

- 工蜂名：`[a-z0-9-]`，1–16 字符，不以 `-` 开头。
- Tailscale 设备名：`hive-<name>--<用户名的十六进制>`（只含 `[0-9a-f]`）。蜂王从设备名解出 SSH 登录名，用户不用告诉蜂王登录名。总长 ≤ 63，所以登录名 ≤ 20 字节；超长时 join.sh 报错说明。
- 活编号：`t<YYMMDD>-<HHMMSS>-<4 位十六进制>`。
- 项目名：git 顶层目录名，只保留 `[A-Za-z0-9._-]`，其余换 `-`。

## 4. common.sh 公共函数（W3 实现，其他模块只调用）

| 函数 | 作用 |
|---|---|
| `say <文字>` / `warn <文字>` / `die <文字>` | 输出；die 退出 1 |
| `hive_home` | 打印 `${HIVE_HOME:-$HOME/.hive}`（测试可改） |
| `load_config` | source `config`，缺失则 die 提示先 `hive init` |
| `valid_name <name>` / `valid_task_id <id>` | 校验，失败返回 1 |
| `worker_conf <name>` | source `workers/<name>.conf`（设 HOST USER OS ARCH） |
| `hive_ssh <name> <命令字符串>` | 在工蜂上执行。默认 `ssh -F <hive_home>/ssh_config -o BatchMode=yes hive-<name> -- <命令>`；若设了 `HIVE_SSH_SHIM`，改为执行 `"$HIVE_SSH_SHIM" <name> <命令>`（测试用：在本机模拟工蜂） |
| `hive_ssh_stdin <name> <命令>` | 同上，标准输入转给远端 |
| `hive_git_ssh` | 打印给 `GIT_SSH_COMMAND` 用的命令；测试时若设 `HIVE_GIT_URL_PREFIX`，sync 改用本地路径 |
| `remote_hive <name> <子命令...>` | `hive_ssh <name> '~/.hive/bin/hive _worker <子命令...>'`（参数逐个 shell 转义） |
| `shell_quote <字符串>` | 单引号转义 |
| `json_get <文件> <键路径>` | macOS 用 `plutil -extract <键路径> raw -o - <文件>`；键路径用点分 |
| `tailscale_cli` | 打印蜂王上能用的 tailscale 命令：PATH 里的 `tailscale`，或 `/Applications/Tailscale.app/Contents/MacOS/Tailscale` |
| `now_iso` | 当前时间 |

工蜂端被远程调用时，`bin/hive` 先把 `~/.local/bin`、`/opt/homebrew/bin`、`/usr/local/bin` 加进 PATH。

## 5. 用户命令

| 命令 | 模块 | 说明 |
|---|---|---|
| `hive init` | W3 | 建目录、生成两把钥匙、写 config |
| `hive token <令牌>` | W3 | 保存 Tailscale API 令牌，并用 API 验一次 |
| `hive invite <name>` | W3 | 用 API 生成一次性入网钥匙（一次性、预授权、1 小时），打印那一行命令 |
| `hive add <name>` | W3 | 等 `hive-<name>--…` 出现在网里 → 写 workers/ 和 ssh_config → 登录 → 放蜂群钥匙 → 同步工蜂之间的 ssh_config → 拷 hive 本体 → 调 `agents_install <name>` → 提示下一步 `hive login <name>` |
| `hive login <name>` | W4 | 在工蜂上跑设备码登录，把网址和验证码转给用户，等完成 |
| `hive list` | W3 | 工蜂列表：在线、系统、Codex 是否登录（调 `agents_status <name>`） |
| `hive status [name]` | W3 | 负载、在跑的活 |
| `hive send <name\|auto> [--project <目录>] <任务\|->` | W5 | 推代码 → 在工蜂上开分支和 worktree → 后台跑 Codex → 打印活编号 |
| `hive tasks` | W5 | 列出活 |
| `hive show <task_id>` | W5 | 状态 + 最后一条回复 |
| `hive more <task_id> <补充\|->` | W5 | 接着同一个对话继续干 |
| `hive fetch <task_id>` | W5 | 拉回到蜂王仓库的 `hive/<name>/<task_id>` 分支，打印改动统计；**不合并、不运行** |
| `hive remove <name>` | W3 | 删工蜂上的 hive 钥匙行和 `~/.hive`（保留 `~/hive/` 里的仓库），更新其余工蜂 |
| `hive update` | W3 | 把新版 hive 本体拷给所有工蜂 |
| `hive _worker <子命令>` | W5/W4 | 工蜂端内部命令，用户不直接用 |

## 6. 工蜂上的 Codex

- 安装：官方编好的 Codex CLI 放到 `~/.local/bin/codex`，不用管理员权限（W4 核实下载地址和校验方式）。
- 干活：`codex exec --json --skip-git-repo-check -C <worktree> -o <last.txt> -`，任务说明走标准输入。权限：工蜂按信任模型给全权（W5 核实当前版本对应参数，如 `--dangerously-bypass-approvals-and-sandbox`）。
- 对话编号：从 `--json` 输出的 `thread.started` 事件取 `thread_id`（W5 以实际输出为准）。
- 接着干：`codex exec resume <对话编号> ...`（W5 以 `--help` 为准）。
- 活干完：worker.sh 在 worktree 里 `git add -A && git commit`（作者 `hive-<name> <hive@localhost>`，只在该仓库设），状态写 `done`。

## 7. 一次性入网命令（W3 生成，W2 实现 join.sh）

```
curl -fsSL <HIVE_RAW_BASE>/hive/join.sh | bash -s -- --name <name> --queen-key '<蜂王公钥整行>' --authkey <tskey> --ts-version <版本> --release-base <HIVE_RELEASE_BASE>
```

join.sh 必须：只要一次 sudo 密码；可重复运行；每一步说人话；最后一行打印 `HIVE-JOIN-OK name=<name>`。失败时说清楚卡在哪一步、怎么办。

## 8. 测试

- 每个模块在 `hive/tests/<模块>_test.sh` 放可直接运行的测试，不需要真实的第二台电脑：用 `HIVE_HOME`、`HIVE_SSH_SHIM`（在本机用另一个假 HOME 模拟工蜂）、`HIVE_GIT_URL_PREFIX`。
- **不得在开发机上安装或启动 tailscaled、不得改开发机的 Tailscale、SSH 设置和 `~/.codex` 登录**（开发机正在用官方 Tailscale App）。需要试 Codex 登录时用临时 `CODEX_HOME`。
