# Windows 工蜂加入草案（尚未实测）

只在准备当**工蜂**的专用测试机上试。它会让蜂王能远程登录这台电脑，还会改变整机的 SSH 默认命令环境和防火墙。蜂王请看[蜂王运行方案](queen-notes.md)，不要运行加入脚本。

首轮限定 x64 Windows 10 1809 以上或 Windows 11，使用系统自带的 64 位 Windows PowerShell 5.1 和本地账户。建议先用普通用户，准备一个能通过 UAC 的管理员账户。暂不支持域、云账户、ARM64、自定义 SSH 配置和已有其他用途的 SSH 服务。脚本只检查当前用户的默认蜂王配置，无法判断其他用户是否在这台机器上当蜂王。

## 怎样预演和加入

先用本地文件看计划。预演只检查工蜂名和版本格式，不下载、不提权、不写文件，也不打印成功标记。可用 `-DryRun` 代替 `-WhatIf`。

```powershell
.\hive\windows\join.ps1 -Name a -TsVersion 1.2.3 -WhatIf
```

下面是拟由蜂王生成的**一行**，尖括号内都是占位，不能原样执行。用新开的 Windows PowerShell 窗口，先核实下载地址属于受信任的固定版本并检查脚本。运行即同意 WinGet 自动接受软件源和 Git 安装协议。一次性钥匙在一小时内有效，可能留在剪贴板和命令历史中，不要把整行发到公开渠道。

```powershell
& { irm '<HIVE_RAW_BASE>/hive/windows/join.ps1' -UseBasicParsing -ErrorAction Stop | iex; Join-Hive -Name 'a' -QueenKey '<蜂王整行 Ed25519 公钥，末尾为 hive-queen>' -AuthKey '<一次性入网钥匙>' -TsVersion '<三段式版本号>' -ReleaseBase '<HIVE_RELEASE_BASE>' }
```

[irm](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/invoke-restmethod?view=powershell-5.1) 取回源码，[iex](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/invoke-expression?view=powershell-5.1) 执行源码定义函数，参数传给 `Join-Hive`。外层花括号把定义限制在本次调用。也可以下载检查后直接给脚本文件传同一组参数。Windows 从官方源下载 MSI，保留 `-ReleaseBase` 仅为配合邀请参数。若源码显示乱码，请改用带 UTF-8 BOM 的本地文件，见[脚本编码](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_character_encoding?view=powershell-5.1)。

成功时末行应为 `HIVE-JOIN-OK name=a`。这只表示本地准备完成，仍需蜂王执行 `hive add a` 验证连接和安装 Codex。Windows 对接尚未完成，不能据此认定能派活。

## 这一行做什么

1. **认准登录人。** 在提权前用 [Get-LocalUser](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.localaccounts/get-localuser) 和 [whoami /groups](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/whoami) 查原账户与管理员组 SID。按[接口约定](../../docs/01-接口约定.md)第 3 节 生成 `hive-<name>--<小写登录名的 UTF-8 十六进制>`，登录名超过 20 字节就停止。十六进制可以还原，网内成员能看到登录名。
2. **一次授权。** 用 [Start-Process -Verb RunAs -Wait -PassThru](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/start-process?view=powershell-5.1) 集中执行管理员步骤，已提权时直接执行。入网钥匙放在只授权原用户和管理员组的随机临时文件中，不放进提权命令或 MSI 参数，退出时清理。异常断电可能残留，需撤销未用的邀请。
3. **安装 Git 和 Tailscale。** 缺少 Git Bash 时用 [Git 推荐的 Git.Git 包](https://git-scm.com/install/windows) 和 [WinGet](https://learn.microsoft.com/en-us/windows/package-manager/winget/install) 的机器范围静默安装。管理员账户需有可用的 WinGet，缺少时可先按默认位置装 Git for Windows。缺少 Tailscale 时下载[官方稳定包](https://pkgs.tailscale.com/stable/) `tailscale-setup-<版本>-amd64.msi`，检查 [Authenticode 签名](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.security/get-authenticodesignature) 和发布者，按 [MSI 说明](https://tailscale.com/docs/install/windows/msi) 运行 [msiexec /i "<文件>" /quiet /norestart](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/msiexec)。若提示需要重启，重启后重试。已安装时沿用当前版本。
4. **接入网络。** 只有状态为 `NeedsLogin` 时执行 [tailscale up](https://tailscale.com/docs/reference/tailscale-cli/up) 的 `--auth-key=file:<文件> --hostname=<设备名> --unattended=true --timeout=60s`，让机器[注销后仍在线](https://tailscale.com/docs/how-to/run-unattended)。重跑只接受运行中且设备 DNS 名首段完全匹配的连接，不会强行退出已有网络。名称不能证明网络身份，请核对设备所属网络和无人值守设置。重名被自动加后缀、没有 DNS 名、网卡别名变化或只有 IPv6 时会停止。状态字段见[官方源码](https://github.com/tailscale/tailscale/blob/main/ipn/ipnstate/ipnstate.go)。
5. **限制 SSH 入口。** 用 [Windows 可选功能](https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh_install_firstuse) 安装 OpenSSH Server。先禁用系统自动创建的宽泛规则 `OpenSSH-Server-In-TCP`，再用 [New-NetFirewallRule](https://learn.microsoft.com/en-us/powershell/module/netsecurity/new-netfirewallrule) 仅允许从 Tailscale 网卡进入、目标为本机 [tailscale ip -4](https://tailscale.com/docs/reference/tailscale-cli) 地址的 SSH 流量。其他放行规则和组策略仍可能扩大入口，脚本没有禁用密码登录。请检查实际生效的规则，并在组网策略里限制来访设备。地址改变需重跑。
6. **选择 Git Bash。** 在 [OpenSSH 注册表项](https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh-server-configuration) 配置 `DefaultShell` 为 `%ProgramFiles%\Git\bin\bash.exe`，按 [Win32-OpenSSH 说明](https://github.com/PowerShell/Win32-OpenSSH/wiki/DefaultShell) 设 `DefaultShellCommandOption=-c`。现有远程命令依赖 Bash 引号、路径和重定向，换成 PowerShell 就要重写调用层。已有其他默认 shell 或独立运行的 sshd 会报错停止。
7. **授权与启动。** 根据[微软公钥文档](https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh_keymanagement)，普通用户在原窗口写 `~\.ssh\authorized_keys`，管理员组用户由提权进程写 `C:\ProgramData\ssh\administrators_authorized_keys`（实际取系统数据目录）。后者由所有管理员共享，同一把钥匙可能登录其他管理员账户。用 [icacls](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/icacls) 在新文件上执行 `/inheritance:r /grant:r "*S-1-5-32-544:F" "*S-1-5-18:F"`，只给管理员组和 SYSTEM 完全控制。内容变更前备份到原名加 `.hive-bak-<时间>`，替换标准的 `hive-queen` 行，保留其他行。sshd 设为自动启动并启动，最后在原用户的 `~\.hive\role` 写入 `worker`。

## 真机验收清单（尚未实测）

失败时按窗口提示排查。脚本没有整机回滚，失败后先检查 SSH 是否已开放。测试建议使用可恢复快照，记录原有防火墙、服务和默认 shell 设置。

- [ ] 在 PowerShell 5.1 验证下载、中文、UAC 同账户与换账户、取消授权、无 WinGet、MSI 签名和重启分支。检查临时文件权限和退出清理，不记录入网钥匙。
- [ ] 分别用普通用户和管理员组用户加入，核对设备名、组 SID、共享文件 ACL 和实际 SSH 登录人。覆盖中文、空格、20 字节边界和超长登录名。
- [ ] 重复加入、换蜂王公钥、过期钥匙、重名和已有其他网络。核对备份、非 HiveLAN 行、成功末行、重启后无人登录仍在线。
- [ ] 从蜂王用组网 IPv4 登录，另从普通局域网测试应无法登录。核实 Win→Win、Mac→Win 的非交互 Bash、Codex 登录与 Orca 连接恢复，再按[蜂王方案](queen-notes.md)试 Win→Mac。
