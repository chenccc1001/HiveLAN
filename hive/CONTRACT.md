# HiveLAN 实现约定

**一台电脑指挥，几台电脑一起干活。** HiveLAN 负责接入电脑并备好软件，Orca 负责聊天和分工。设计背景见 [设计 v3](../docs/00-设计-v3.md)。双机全流程尚未实测。

## 0. 总规则

- 语言：bash，**兼容 macOS 自带的 bash 3.2**（不用关联数组、`${x,,}`、`mapfile`、`readarray`、`|&`）；不用 GNU 专有参数（`sed -i ''` 写法、`date` 只用 POSIX 格式）。
- 每个脚本 `set -u`；不依赖 `set -e`，每一步显式检查返回值。
- 面向用户的输出：中文、大白话、一行一件事。错误用 `die "..."`（退出码 1）。
- JSON 只用 `common.sh` 的 `json_get`（macOS 用 `plutil`，不依赖 python）。
- 仓库要公开：代码、注释、测试数据里**不得出现真实 IP、主机名、用户名、邮箱、账号、令牌**。示例用 `hive-a`、`<user>`、`100.x.y.z`。
- 蜂王电脑**永远不**往自己的 `authorized_keys` 加任何钥匙、不打开远程登录（"蜂王不开门"）。
- 只碰 HiveLAN 自己的东西：不改 `~/.ssh/config`；改 `authorized_keys` 只增删带 `hive-queen` 注释的行，改前备份为 `authorized_keys.hive-bak-<时间>`。

## 1. 模块分工

入口 `bin/hive` 按清单加载 `lib/` 里的模块，每个模块只定义函数。蜂王的 `enroll.sh` 管设备，`agents.sh` 管安装和登录，`depot.sh` 管下载、传输和进度，`orca.sh` 读 Orca 的要求、预置工蜂缓存并给出连接资料。`worker.sh` 负责工蜂内部命令分派、Codex 安装和登录。

安装包的 `SOURCE` 两行分别为仓库和完整提交号。`install.sh` 在蜂王安装程序、规则、`SKILL.md` 和 `MAIN.md`，记录同包 `join.sh` 的 SHA-256。工蜂只执行核验通过的入网脚本。

## 2. 电脑上的目录

### 蜂王（`~/.hive/`，权限 700）

| 路径 | 内容 |
|---|---|
| `config` | 可 source 的 `KEY=VALUE`：`HIVE_ROLE=queen`、`HIVE_RAW_BASE=<join.sh 所在的原始文件网址前缀>`、`HIVE_RELEASE_BASE=<发布页下载前缀>`、`HIVE_TS_VERSION=<tailscale 版本>`、`HIVE_JOIN_SHA256=<入网脚本摘要>` |
| `secrets/tailscale_api_token` | Tailscale API 令牌（600） |
| `keys/queen_ed25519`、`.pub` | 蜂王钥匙，公钥注释 `hive-queen` |
| `workers/<name>.conf` | `HOST=<tailscale 名字或 100.x>`、`USER=<登录名>`、`OS=darwin`、`ARCH=arm64\|x86_64`、`ADDED=<时间>` |
| `ssh_config` | 由 workers/ 生成；Host 别名 `hive-<name>` |
| `known_hosts` | HiveLAN 专用 |
| `cache/<归档摘要>` | 验过的归档，未完成时加 `.part` |
| `progress/<name>` | 最近一次添加进度，临时文件改名更新 |
| `MAIN.md` | 蜂王练习窗口的入门指引 |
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
| `~/.hive/bin/hive`、`~/.hive/lib/`、`~/.hive/VERSION` | 蜂王拷过来的程序 |
| `~/.hive/cache/<归档摘要>.part` | 正在接收的包，安装成功后清理 |
| `~/.hive/opt/codex/<版本>/` | 完整平台目录，`current` 指向该版本 |
| `~/.local/bin/codex` | 指向 `~/.hive/opt/codex/current/bin/codex` 的入口 |
| `~/.hive/opt/node/<版本>/bin/node` | 经核对的可执行文件，`current` 指向版本目录 |
| `~/.orca-remote/runtimes/node-<可执行文件摘要>/` | Orca 使用的 `bin/node` 和空标记 `.verified` |

蜂王只把自己的公钥交给工蜂。新安装不生成或分发共用私钥，不给工蜂写互连配置。旧版已有的互连授权不会自动撤销。

## 3. 名字和编号

- 工蜂名：`[a-z0-9-]`，1–16 字符，不以 `-` 开头。
- Tailscale 设备名：`hive-<name>--<用户名的十六进制>`（只含 `[0-9a-f]`）。蜂王从设备名解出 SSH 登录名，用户不用告诉蜂王登录名。总长 ≤ 63，所以登录名 ≤ 20 字节；超长时 join.sh 报错说明。

## 4. common.sh 公共函数

| 函数 | 作用 |
|---|---|
| `say <文字>` / `warn <文字>` / `die <文字>` | 输出；die 退出 1 |
| `hive_home` | 打印 `${HIVE_HOME:-$HOME/.hive}`（测试可改） |
| `load_config` | source `config`，缺失则 die 提示先 `hive init` |
| `valid_name <name>` | 校验，失败返回 1 |
| `worker_conf <name>` | source `workers/<name>.conf`（设 HOST USER OS ARCH） |
| `hive_ssh <name> <命令字符串>` | 在工蜂上执行。默认 `ssh -T -F <hive_home>/ssh_config -o BatchMode=yes hive-<name> -- <命令>`；若设了 `HIVE_SSH_SHIM`，改为执行 `"$HIVE_SSH_SHIM" <name> <命令>`（测试用：在本机模拟工蜂） |
| `hive_ssh_stdin <name> <命令>` | 同上，标准输入转给远端 |
| `remote_hive <name> <子命令...>` | `hive_ssh_stdin <name> '~/.hive/bin/hive _worker <子命令...>'`（参数逐个 shell 转义） |
| `shell_quote <字符串>` | 单引号转义 |
| `json_get <文件> <键路径>` | macOS 用 `plutil -extract <键路径> raw -o - <文件>`；键路径用点分 |
| `tailscale_cli` | 打印蜂王上能用的 tailscale 命令：PATH 里的 `tailscale`，或 `/Applications/Tailscale.app/Contents/MacOS/Tailscale` |
| `now_iso` | 当前时间 |

工蜂端被远程调用时，`bin/hive` 先把 `~/.local/bin`、`/opt/homebrew/bin`、`/usr/local/bin` 加进 PATH。

## 5. 蜂王命令

| 命令 | 说明 |
|---|---|
| `hive init` | 建目录，只生成蜂王钥匙，重跑沿用已有钥匙 |
| `hive token` | 首次由用户在本机隐藏弹窗粘贴，取消就停，验证成功才替换原令牌 |
| `hive invite <name>` | 创建一次性、预授权、一小时内有效的邀请。按 jsDelivr、镜像、原站的顺序获取固定提交的入网脚本，验证后只执行一次 |
| `hive add <name>` | 等设备上线，写蜂王连接配置，检查远程登录，建工蜂目录并写角色，拷贝程序，预检 Orca，依次传 Codex 和 Node |
| `hive progress <name>` | 只读进度。百分比表示字节，添加成功以原命令退出码为准 |
| `hive login <name>` | 在工蜂登录，蜂王即时转述设备码。新登录和已登录都只在成功后调用 `orca_hint` |
| `hive list`、`hive status [name]` | 在线、系统、登录状态。后者也显示负载，任务进度在 Orca 里查看 |
| `hive remove <name> [--force]` | 备份后删除工蜂上蜂王的授权行及工蜂的 `~/.hive`，更新蜂王记录。离线强制删除只清本机记录。项目和 Orca 记录另管 |
| `hive update` | 只拷贝新版 HiveLAN 程序 |

添加、登录、准备练习和查看负载时，蜂王会先检查工蜂版本。按主、次、补丁版本号逐段比较，仅当工蜂还没有版本记录或版本落后时自动同步。升级失败记在蜂王的 `connection.log` 中，仍尝试原操作。首次安装失败时添加无法继续。两端都在暂存目录中检查入口，然后整体替换 `lib/`，最后更新版本号。

## 6. 软件准备与传输

- 蜂王从已装 Orca.app 的 `Contents/Resources/orcad-template/targets/darwin-<架构>/` 读 `.runtime-node` 和 `orcad.js` 中同一目标的固定记录。Intel 对应 x64。版本从归档名提取，可执行文件摘要必须相符。未知格式、冲突或缺失时停止，不猜版本。
- `asset` 按工蜂机型选择归档。Node 先试 npmmirror，再试 nodejs.org。蜂王与工蜂都验整包摘要，工蜂仅提取相应的 `bin/node`，另验可执行文件摘要后才运行版本检查。安装到位后写空标记并复查。Codex 必须包含配套的 host 和 rg，保留用户已有的非自有入口。
- 工蜂 `_worker offset <键> <版本> <归档摘要> <程序摘要>` 返回 READY 或已收字节数。若已收字节数超长，蜂王再请求一次 offset，末尾附整包长度，工蜂核实超长后删除分片并返回 0。键为 `codex-<ARCH>` 或 `node-<ARCH>`，Codex 的程序摘要位置填 `-`。`receive` 追加起点和总字节数两个参数，标准输入接收剩余内容，标准输出只报字节和成功的 OK，诊断写到标准错误。短包保留，校验错误清除。
- 内部另保留 `codex-status`、`codex-login-start`、`codex-login-poll`。

## 7. 接到 Orca

入网脚本先从镜像再从原站获取 Tailscale，校验后安装。用户在工蜂看到准备好就回蜂王说“好了”。蜂王前台保留添加会话，每约十秒读进度，成功后自动登录。具体交互见 [操作说明](SKILL.md)。

登录成功后给助手名称、电脑地址和蜂王钥匙路径三项，优先用 Orca Computer Use 填表。托管环境可达后才登记练习文件夹，在本机原生聊天打开 [main-蜂王](MAIN.md)。两端目录互相独立。后续新增工蜂复用已建窗口。

## 8. 测试

- 每个模块在 `hive/tests/<模块>_test.sh` 放可直接运行的测试，不需要真实的第二台电脑：用 `HIVE_HOME`、`HIVE_SSH_SHIM`（在本机用另一个假 HOME 模拟工蜂）。
- **不得在开发机上安装或启动 tailscaled、不得改开发机的 Tailscale、SSH 设置和 `~/.codex` 登录**（开发机正在用官方 Tailscale App）。需要试 Codex 登录时用临时 `CODEX_HOME`。
