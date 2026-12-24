# 只在 GitHub 的一次性 Windows 11 上运行。会卸载 Git、移除预装的 SSH 服务并创建本地用户。
param([Parameter(Mandatory=$true)][string]$Headscale)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$utf8 = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $utf8
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:PROCESSOR_ARCHITECTURE -ne 'ARM64' -or (Get-CimInstance Win32_OperatingSystem).Caption -notlike '*Windows 11*') {
    throw '只能在 GitHub 托管的 Windows 11 ARM 上运行。'
}

$repo = (Resolve-Path "$PSScriptRoot\..\..\..").Path
$root = New-Item -ItemType Directory "$env:RUNNER_TEMP\hive-win11"
$git = "$env:ProgramFiles\Git"
$tailscale = "$env:ProgramFiles\Tailscale\tailscale.exe"
$sshdFeature = 'OpenSSH.Server~~~~0.0.1.0'
$inviteTool = "$PSScriptRoot\win11-invite.sh"
$psExe = "$PSHOME\powershell.exe"
$admin = 'S-1-5-32-544'
$system = 'S-1-5-18'
$failed = 0

function Check([bool]$Ok, [string]$Message) {
    if ($Ok) { Write-Host "通过 $Message" }
    else { Write-Host "::error::$Message"; $script:failed++ }
}

function Timed([string]$Name, [scriptblock]$Action) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    Write-Host "开始 $Name"
    try { & $Action }
    finally { Write-Host ("用时 {0:F1} 秒｜{1}" -f $watch.Elapsed.TotalSeconds, $Name) }
}

function Remove-Git {
    $uninstall = Get-ChildItem -LiteralPath $git -Filter 'unins*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($uninstall) {
        $process = Start-Process $uninstall.FullName -ArgumentList '/VERYSILENT /NORESTART /SUPPRESSMSGBOXES' -Wait -PassThru
        if ($process.ExitCode -ne 0) { throw "Git 卸载退出 $($process.ExitCode)" }
    }
    $env:Path = ($env:Path -split ';' | Where-Object { $_ -notmatch '(?i)[\\/]Git(?:[\\/]|$)' }) -join ';'
    if ((Get-Command git.exe -ErrorAction SilentlyContinue) -or (Test-Path "$git\bin\bash.exe") -or
        (Test-Path "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe")) { throw '仍能找到预装 Git' }
    Write-Host 'Git 按命令和默认位置均找不到'
}

function Join-TempDirs {
    Get-ChildItem -LiteralPath "$env:SystemRoot\Temp" -Directory -Force |
        Where-Object Name -Match '^[a-z0-9]{8}\.[a-z0-9]{3}$' | Select-Object -ExpandProperty Name
}

function Safe-Text([string]$Line) {
    if ($Line -match '-AuthKey|-QueenKey|hive-join\.ps1.*https://') { return '[邀请已隐藏]' }
    foreach ($secret in @($auth, $queenKey, $env:COMPUTERNAME, $env:USERNAME, $env:USERPROFILE, $root.FullName)) {
        if ($secret) { $Line = $Line -ireplace [regex]::Escape($secret), '[已隐藏]' }
    }
    $Line -replace '\b\d{1,3}(?:\.\d{1,3}){3}\b', '[地址已隐藏]'
}

function Read-StepLog([string]$Path) {
    # 不直接公布进程参数或原始文件，邀请和账号信息可能出现在 PowerShell 的报错里。
    [IO.File]::ReadAllLines($Path, $utf8) |
        Where-Object { $_ -and $_ -notmatch '^\s*#+\s+[\d.]+%' } |
        Select-Object -Last 25 | ForEach-Object { Write-Host (Safe-Text $_) }
}

function Run-PowerShell([string]$Name, [string]$File, [hashtable]$Extra = @{}) {
    $stdout = "$root\$Name.out"
    $stderr = "$root\$Name.err"
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $options = @{
        FilePath = $psExe
        ArgumentList = ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $File)
        WorkingDirectory = $env:SystemRoot
        Wait = $true
        PassThru = $true
        RedirectStandardOutput = $stdout
        RedirectStandardError = $stderr
    }
    $process = Start-Process @options @Extra
    $seconds = $watch.Elapsed.TotalSeconds
    Read-StepLog $stdout
    Read-StepLog $stderr
    Write-Host ('退出码 {0}｜用时 {1:F1} 秒' -f $process.ExitCode, $seconds)
    [pscustomobject]@{
        Code = $process.ExitCode
        Seconds = $seconds
        Lines = @([IO.File]::ReadAllLines($stdout, $utf8) | ForEach-Object Trim | Where-Object { $_ })
    }
}

$env:HIVE_LANG = 'zh'

function Verify-Join($Result, [string]$Label, [string[]]$Before) {
    Check ($Result.Code -eq 0) "$Label 返回 0"
    Check ($Result.Lines.Count -ge 3 -and $Result.Lines[-3] -ceq '插着电（笔记本别合盖子），这台电脑就不会睡着，屏幕照样会关。' -and
        $Result.Lines[-2] -ceq '准备好了。回主力电脑看进度就行，这个窗口可以关了。' -and
        $Result.Lines[-1] -ceq 'HIVE-JOIN-OK name=a') "$Label 显示成功的最后两句及完成标记"
    Check (@(Join-TempDirs | Where-Object { $_ -notin $Before }).Count -eq 0) "$Label 清理系统临时工作目录"
    Check (!(Test-Path -LiteralPath "$env:TEMP\hive-join.ps1")) "$Label 清理邀请下载的临时脚本"
}

function Verify-SSH {
    $service = Get-Service sshd -ErrorAction SilentlyContinue
    Check ($service.Status -eq 'Running' -and $service.StartType -eq 'Automatic') 'sshd 正在运行且开机自动启动'
    $file = "$env:ProgramData\ssh\administrators_authorized_keys"
    if (Test-Path -LiteralPath $file) {
        $lines = [IO.File]::ReadAllLines($file)
        Check ($lines.Count -eq 1 -and $lines[0] -ceq $queenKey) '授权文件恰好一行蜂王公钥'
        $acl = Get-Acl -LiteralPath $file
        $sidType = [Security.Principal.SecurityIdentifier]
        $users = @($acl.GetAccessRules($true, $true, $sidType))
        $sids = @($users | ForEach-Object { $_.IdentityReference.Value })
        $full = @($users | Where-Object {
            $_.AccessControlType -eq 'Allow' -and $_.FileSystemRights -eq 'FullControl'
        })
        Check ($acl.AreAccessRulesProtected -and $acl.GetOwner($sidType).Value -in $admin, $system -and
            $users.Count -eq 2 -and $admin -in $sids -and $system -in $sids -and $full.Count -eq 2) '授权文件归管理员组或系统所有，且只有两者有完全控制权限'
    } else { Check $false '管理员授权文件存在' }

    $rules = @(Get-NetFirewallRule -PolicyStore ActiveStore -Enabled True -Direction Inbound -Action Allow)
    $hive = @($rules | Where-Object Name -eq HiveLAN-SSH)
    $ports = @($hive | Get-NetFirewallPortFilter)
    $interfaces = @($hive | Get-NetFirewallInterfaceFilter)
    Check ($hive.Count -eq 1 -and $hive[0].Profile -eq 'Any' -and $ports.Count -eq 1 -and
        $ports[0].Protocol -eq 'TCP' -and ($ports[0].LocalPort -join ',') -eq '22' -and
        $interfaces.Count -eq 1 -and ($interfaces[0].InterfaceAlias -join ',') -ceq 'Tailscale') 'HiveLAN 只在 Tailscale 网卡允许入站 TCP 22'
    $other = @($rules | Where-Object Name -ne HiveLAN-SSH | Get-NetFirewallPortFilter | Where-Object {
        $_.Protocol -in 'TCP', 'Any' -and @($_.LocalPort | Where-Object {
            $_ -eq '22' -or ($_ -match '^(\d+)-(\d+)$' -and [int]$Matches[1] -le 22 -and [int]$Matches[2] -ge 22)
        }).Count -gt 0
    })
    Check ($other.Count -eq 0) "其他显式开放 TCP 22 的入站规则数为 $($other.Count)"
}

function Test-Login {
    if (!(Test-Path $tailscale) -or !(Test-Path "$git\usr\bin\ssh.exe")) {
        Check $false 'SSH 实登所需的 Tailscale 和 Git SSH 客户端存在'
        return
    }
    $address = & $tailscale ip -4 2>$null
    if ($LASTEXITCODE -ne 0 -or $address -notmatch '^\d+(\.\d+){3}$') {
        Check $false 'SSH 实登前拿到 Tailscale IPv4 地址'
        return
    }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $login = $identity.Split('\')[-1]
    $sshOptions = @('-4', '-T', '-o', 'ConnectTimeout=10', '-o', 'BatchMode=yes', '-o', 'IdentitiesOnly=yes',
        '-o', 'LogLevel=ERROR', '-o', 'StrictHostKeyChecking=accept-new', '-o', "UserKnownHostsFile=$root\known_hosts",
        '-i', "$root\queen\.hive\keys\queen_ed25519", "$login@$address")
    $ErrorActionPreference = 'Continue'
    $who = & "$git\usr\bin\ssh.exe" @sshOptions whoami 2>"$root\ssh.err"
    $whoCode = $LASTEXITCODE
    Read-StepLog "$root\ssh.err"
    Check ($whoCode -eq 0 -and $who -eq $identity) "蜂王经 Tailscale 运行 whoami 退出 $whoCode，并核对了账号"
    # PowerShell 5.1 会改写传给 ssh.exe 的双引号，这样写就用不着引号。
    $version = & "$git\usr\bin\ssh.exe" @sshOptions 'cd /d %ProgramFiles%\Git\bin&& bash.exe --version' 2>"$root\bash.err"
    $bashCode = $LASTEXITCODE
    Read-StepLog "$root\bash.err"
    $versionLine = $version | Where-Object { $_ -match '^GNU bash, version ' } | Select-Object -First 1
    if ($versionLine) { Write-Host $versionLine }
    Check ($bashCode -eq 0 -and [bool]$versionLine) "蜂王经 Tailscale 运行 Git Bash 退出 $bashCode"
}

Push-Location $root
try {
    Timed '记录运行器起点' {
        $os = Get-CimInstance Win32_OperatingSystem
        $defender = Get-MpComputerStatus -ErrorAction SilentlyContinue
        $uac = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System').EnableLUA
        $elevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
        Write-Host "$($os.Caption) $($os.Version) $env:PROCESSOR_ARCHITECTURE｜PowerShell $($PSVersionTable.PSVersion)｜执行策略 $(Get-ExecutionPolicy)｜磁盘 $(@(Get-Disk).Count)"
        Write-Host "管理员=$elevated｜UAC=$uac｜Defender 防病毒=$($defender.AntivirusEnabled)｜实时保护=$($defender.RealTimeProtectionEnabled)"
    }
    Timed '启动本机 Headscale 并创建一次性邀请' {
        & "$git\bin\bash.exe" $inviteTool config
        if ($LASTEXITCODE -ne 0) { throw '写 Headscale 配置失败' }
        $script:headscaleProcess = Start-Process $Headscale -ArgumentList 'serve -c config.yaml' -WorkingDirectory $root.FullName -PassThru -NoNewWindow `
            -RedirectStandardOutput "$root\headscale.out" -RedirectStandardError "$root\headscale.err"
        for ($i = 0; $i -lt 30; $i++) {
            try { $health = Invoke-WebRequest -UseBasicParsing -Uri 'http://127.0.0.1:8080/health' -TimeoutSec 2 } catch {}
            if ($health.StatusCode -eq 200 -or $headscaleProcess.HasExited) { break }
            Start-Sleep 1
        }
        if ($health.StatusCode -ne 200) { Read-StepLog "$root\headscale.err"; throw '本机 Headscale 未就绪' }
        & $Headscale -c config.yaml users create win11 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Headscale 创建账号失败' }
        $user = (& $Headscale -c config.yaml users list -o json | ConvertFrom-Json)
        if ($LASTEXITCODE -ne 0 -or !$user.id) { throw 'Headscale 没有返回账号编号' }
        $key = & $Headscale -c config.yaml preauthkeys create --user $user.id --expiration 1h -o json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $key.key -cnotmatch '^[a-z]+key-[A-Za-z0-9_-]+$') { throw 'Headscale 没有返回可用的入网钥匙' }
        $script:auth = $key.key
        Set-Content -LiteralPath auth -Value $auth -Encoding ASCII
        & "$git\bin\bash.exe" $inviteTool invite
        if ($LASTEXITCODE -ne 0) { throw 'HiveLAN 生成邀请失败' }
        $script:queenKey = [IO.File]::ReadAllText("$root\queen\.hive\keys\queen_ed25519.pub").Trim()
        $line = [IO.File]::ReadAllText("$root\invite").Trim()
        if (!$line.Contains($auth) -or !$line.Contains($queenKey)) { throw 'HiveLAN 未生成包含两把钥匙的邀请' }
        [IO.File]::WriteAllText("$root\paste.ps1", "[Console]::OutputEncoding = [Text.UTF8Encoding]::new(`$false)`r`n$line`r`nexit `$LASTEXITCODE`r`n", [Text.UTF8Encoding]::new($true))

        # 与 pair-worker.sh 一样，只改 Tailscale 控制服务器入口，原样执行邀请和下载的程序。
        $policy = 'HKLM:\SOFTWARE\Policies\Tailscale'
        New-Item -Path $policy -Force | Out-Null
        New-ItemProperty -Path $policy -Name LoginURL -Value 'http://127.0.0.1:8080' -Force | Out-Null
    }
    Timed '移除预装软件并核对起点' {
        Remove-Git
        $feature = Get-WindowsCapability -Online -Name $sshdFeature
        if ($feature.State -eq 'Installed') {
            $removed = Remove-WindowsCapability -Online -Name $sshdFeature
            if ($removed.RestartNeeded) { throw '移除系统 OpenSSH Server 后需要重启' }
        }
        if (Get-Service sshd -ErrorAction SilentlyContinue) {
            throw '仍有 sshd 服务，运行器可能预装了 MSI 版 OpenSSH'
        }
        if ((Test-Path $tailscale) -or (Get-Service Tailscale -ErrorAction SilentlyContinue)) { throw '运行器已有 Tailscale' }
        Write-Host '未发现 sshd 或 Tailscale'
    }
    # 临时电脑从不睡着，先改成和家里的电脑一样
    powercfg /change standby-timeout-ac 30
    powercfg /change hibernate-timeout-ac 180
    $before = @(Join-TempDirs)
    $first = Timed '第一次原样执行邀请' { Run-PowerShell first "$root\paste.ps1" }
    Verify-Join $first '第一次接入' $before
    foreach ($what in 'STANDBYIDLE', 'HIBERNATEIDLE') {
        # 倒数第二个数是插电时的，最后一个是用电池时的
        $index = @([regex]::Matches((powercfg /query SCHEME_CURRENT SUB_SLEEP $what | Out-String), '0x[0-9a-f]{8}') | ForEach-Object Value)
        Check ($index[-2] -eq '0x00000000') "插着电时不会自己睡着：$what 是 $($index[-2])"
    }
    Check ((Test-Path "$git\bin\bash.exe") -and (Test-Path "$git\cmd\git.exe")) 'Git 和 Bash 装在 Program Files 的预定位置'
    Check (Test-Path $tailscale) 'Tailscale 装在 Program Files 的预定位置'
    Check ((Test-Path "$env:USERPROFILE\.hive\role") -and (Get-Content "$env:USERPROFILE\.hive\role") -eq 'worker') '工蜂身份已写入真实个人目录'
    if ($first.Code -eq 0) {
        $second = Timed '第二次原样执行同一条邀请' { Run-PowerShell second "$root\paste.ps1" }
        Verify-Join $second '重复接入' $before
        Check ($second.Seconds -le 45) '重复接入最多用 45 秒'
    }
    Timed '核对 sshd、授权文件和防火墙' { Verify-SSH }
    Timed '用蜂王钥匙通过 Tailscale 实登' { Test-Login }

    Timed '用普通账号张三在中文目录运行 install.ps1 和 hive.cmd list' {
        if (!(Test-Path $tailscale)) { throw '尚未安装蜂王安装器要求的 Tailscale' }
        Remove-Git
        $app = New-Item -ItemType Directory "$root\安装 测试"
        foreach ($file in Get-Content -LiteralPath "$repo\hive\build\runtime-files.txt") {
            $dst = Join-Path $app $file
            New-Item -ItemType Directory -Force (Split-Path -Parent $dst) | Out-Null
            Copy-Item -LiteralPath (Join-Path $repo $file) -Destination $dst
        }
        [IO.File]::WriteAllText("$app\hive\SOURCE", "$env:GITHUB_REPOSITORY`n$env:GITHUB_SHA`n", $utf8)
        $password = ConvertTo-SecureString ("Hv1!" + [Guid]::NewGuid().ToString('N')) -AsPlainText -Force
        $script:testUser = New-LocalUser -Name '张三' -Password $password
        Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $testUser
        & "$env:SystemRoot\System32\icacls.exe" $app.FullName /grant "*$($testUser.SID):(OI)(CI)RX" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw '不能让张三读取安装包' }
        $credential = [pscredential]::new($testUser.Name, $password)
        Copy-Item -LiteralPath "$PSScriptRoot\win11-install.ps1" -Destination "$app\hive\tests-install.ps1"
        $install = Run-PowerShell install "$app\hive\tests-install.ps1" @{ Credential=$credential; LoadUserProfile=$true }
        Check ($install.Code -eq 0) "张三的安装及 hive.cmd list 退出 $($install.Code)"
    }
} finally {
    Pop-Location
    if ($headscaleProcess -and !$headscaleProcess.HasExited) { Stop-Process -Id $headscaleProcess.Id }
    if ($testUser) { Remove-LocalUser -SID $testUser.SID }
    Remove-Item -LiteralPath $root -Recurse -Force
}
if ($failed) { exit 1 }
