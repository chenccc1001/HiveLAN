# 安全待办（v3 第 1 级）

> 当前阶段先跑通核心流程，以下问题已知、暂不修。来源：2026-12 独立安全审核。按严重程度排列。

1. **免确认范围太宽**：`hive/rules/hive.rules` 放行全部子命令。被诱导的蜂王 AI 可用 `hive send` 把蜂王上的文件或任意仓库发到工蜂。修法：只读命令（list/status/tasks/show）免确认，其余要确认；或 `--project` 只接受登记过的项目。
2. **git 仓库配置可执行命令**：`hive send --project <任意目录>` 在沙箱外跑 git，仓库里的 `core.fsmonitor` 等配置会被执行。修法：git 调用统一加 `-c core.fsmonitor= -c core.hooksPath=/dev/null -c protocol.allow=never -c protocol.ssh.allow=always`。
3. **`hive add` 只凭设备名认工蜂**：网里任何设备改名就能冒充、拿到蜂群私钥。修法：只认同一用户、非共享设备；或邀请时生成一次性随机值，join.sh 写到工蜂，`add` 先核对。
4. **旧版分发过的蜂群钥匙不会自动撤销**：新版已不再给工蜂互连钥匙；用旧版接入过的工蜂上可能还留着，需要时手动从 `~/.ssh/authorized_keys` 删掉带 `hive-swarm` 的行。
5. **Tailscale API 令牌权限过大且经聊天传递**：改用只含 auth_keys 写、devices 读的 OAuth 客户端；引导用户在终端 `hive token -` 输入。
6. **远程登录对所有网卡开放、允许密码登录**：写 `sshd_config.d` 关密码登录；钥匙行加 `from="100.64.0.0/10,fd7a:115c:a1e0::/48"`。
7. **下载包与校验清单同源**：把各架构 SHA-256 固定进 join.sh 或由 `hive invite` 传入。
8. **工蜂输出原样打到终端**：显示前过滤控制字符。
9. **取回只给统计**：对 `AGENTS.md`、`.codex/`、`.envrc`、`package.json` scripts 等改动单独警告。
10. **入网钥匙留在进程参数和 shell 历史**：入网后用 API 撤销该钥匙。
11. **同名或非法设备名可让 `hive add` 一直失败**：跳过并提示，而不是退出。
