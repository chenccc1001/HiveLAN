# hivelan（v2 程序，开发中）

设计见 [../docs/00-设计-v2.md](../docs/00-设计-v2.md)。

| 文件 | 作用 |
|---|---|
| `node.go` | 内嵌网络（tsnet）：登录、发现同账号的 hivelan 电脑、核对对方身份 |
| `proxy.go` | 中国网络：检测代理软件的假 IP 模式，自动改走本机代理 |
| `info.go` | 本机情况：负载、内存、装了哪些 agent、登录没有 |
| `jobs.go` | 接活：用本机 Codex / Claude 干活，记录和日志存在 `~/.hivelan/jobs/` |
| `server.go` | 后台：本机接口（网页 + MCP，127.0.0.1:7788，带口令）和网络接口（:7789，只认同账号） |
| `web.html` | 网页 |
| `mcp.go` | MCP 工具：`hivelan_computers`、`hivelan_dispatch`、`hivelan_job` |
| `main.go` | 命令：up / down / status / dispatch / job / setup-agents / doctor / mcp / run |

编译：`go build -o ~/.local/bin/hivelan .`（Go 1.25+）

本机设置 `~/.hivelan/config.json`：`agents` 决定别的电脑能用这台的哪些 agent（例如只给 `["codex"]`），`max_jobs` 同时接几个活。
