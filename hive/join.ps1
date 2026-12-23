# 全新的 Windows 只下载这一个文件，不能依赖主力电脑的程序。用系统自带的 PowerShell 5.1 运行。
# 先在用户自己的窗口里检查，再请一次管理员授权，由授权后的同一份脚本安装。
param(
    [string]$Name, [string]$QueenKey, [string]$AuthKey,
    # 以下由脚本自己传给授权后的窗口
    [switch]$Elevated, [string]$Login, [string]$ProfileDir, [string]$ReportFile
)
$ErrorActionPreference = 'Stop'
# 进度条会让旧版 PowerShell 的下载慢很多倍
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$system = "$env:SystemRoot\System32"
$tailscale = "$env:ProgramFiles\Tailscale\tailscale.exe"
$failed = '请回主力电脑，对 Codex 说“加入失败”。'

# 能给用户看的话。其他异常只记下来，另给一句中文。
class HiveStop : Exception { HiveStop([string]$text) : base($text) {} }
function Stop-Hive([string]$Text) { throw [HiveStop]::new($Text) }

function Get-Checked([string[]]$Urls, [string]$Sha, [string]$File, [string]$What) {
    Write-Host "正在下载 $What，可能要几分钟……"
    foreach ($url in $Urls) {
        # curl.exe 是系统自带的，会自己断开卡住的连接
        & "$system\curl.exe" -q -fsSL --proto '=https' --retry 2 --connect-timeout 20 --speed-time 30 --speed-limit 1024 --max-time 900 -o $File $url 2>$null
        if ($LASTEXITCODE -eq 0 -and (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -eq $Sha) { return }
    }
    Stop-Hive "$What 没能完整下载。请检查网络后，再粘贴一次邀请。"
}

function Start-Installer([string]$File, [string]$Arguments, [string]$What) {
    $process = Start-Process $File -ArgumentList $Arguments -Wait -PassThru
    if ($process.ExitCode -in 3010, 1641) { Stop-Hive "装好 $What 要重启一次。请重启这台电脑，再粘贴一次邀请。" }
    if ($process.ExitCode -ne 0) { throw "$What 安装程序退出 $($process.ExitCode)" }
}

function Install-Git([string]$Arch, [string]$Work) {
    # Orca 建工作区要用 Git，HiveLAN 用它自带的 Bash。位置固定，主力电脑按这里找。
    if (Test-Path -LiteralPath "$env:ProgramFiles\Git\bin\bash.exe") { return }
    $tag = 'v2.56.1.windows.2'
    if ($Arch -eq 'arm64') { $file = 'Git-2.56.1.2-arm64.exe'; $sha = '5ff5bb442ad5cfead030b4a3e490dc7e7d74b83f3a6b1ed85c8e66529c36cbff' }
    else { $file = 'Git-2.56.1.2-64-bit.exe'; $sha = '4666c08263a3d9e2b2631cc27a4b4b4fac67ce9815470b8fe10219dc09bd8b1f' }
    $official = "https://github.com/git-for-windows/git/releases/download/$tag/$file"
    Get-Checked @("https://registry.npmmirror.com/-/binary/git-for-windows/$tag/$file", "https://gh-proxy.com/$official", $official) $sha "$Work\git.exe" 'Git'
    Write-Host '正在安装 Git……'
    Start-Installer "$Work\git.exe" "/VERYSILENT /NORESTART /SUPPRESSMSGBOXES /NOCANCEL /SP- /DIR=`"$env:ProgramFiles\Git`"" 'Git'
    if (!(Test-Path -LiteralPath "$env:ProgramFiles\Git\bin\bash.exe")) { throw 'Git 没装到预定位置' }
}

function Install-Tailscale([string]$Arch, [string]$Work) {
    if (!(Test-Path -LiteralPath $tailscale)) {
        $version = '1.106.6'
        if ($Arch -eq 'arm64') { $file = "tailscale-setup-$version-arm64.msi"; $sha = 'a1eee062b29e7cb4464e212d29aa7f2c7dad526ba2ac710d1d8070515e0b0e99' }
        else { $file = "tailscale-setup-$version-amd64.msi"; $sha = '9b7bef47bc3b6eb717118fc591413321eb0737c59b801c5347ec71dd25cab38b' }
        Get-Checked @("https://pkgs.tailscale.com/stable/$file", "https://dl.tailscale.com/stable/$file") $sha "$Work\tailscale.msi" '连接程序 Tailscale'
        Write-Host '正在安装连接程序……'
        Start-Installer "$system\msiexec.exe" "/i `"$Work\tailscale.msi`" /quiet /norestart TS_NOLAUNCH=1" 'Tailscale'
    }
    Start-Service Tailscale
}

function Get-Network {
    # 命令行把提示写到标准错误时，旧版 PowerShell 会当成异常
    $ErrorActionPreference = 'Continue'
    try { & $tailscale status --json --peers=false 2>$null | Out-String | ConvertFrom-Json } catch { $null }
}

function Join-Network([string]$Device, [string]$Work) {
    Write-Host '正在加入网络……'
    for ($i = 0; $i -lt 30; $i++) {
        $state = Get-Network
        if ($state.BackendState -in 'NeedsLogin', 'Running') { break }
        # 用户自己点过“断开”时，重新连上即可
        if ($state.BackendState -eq 'Stopped') { Invoke-Tailscale @('up', '--timeout=20s') | Out-Null }
        Start-Sleep 1
    }
    if ($state.BackendState -eq 'NeedsLogin') {
        # 钥匙放进只有管理员能读的临时文件夹，不出现在命令里
        [IO.File]::WriteAllText("$Work\key", $AuthKey)
        # 不加 unattended，注销或没人登录时就会断网。以前登录过、留着别的设置时，不加 reset 会被拒绝
        $said = Invoke-Tailscale @('up', "--auth-key=file:$Work\key", "--hostname=$Device", '--unattended', '--reset', '--timeout=90s')
        $said = "$said".Replace($AuthKey, '').Trim()
        Remove-Item -LiteralPath "$Work\key"
        for ($i = 0; $i -lt 30; $i++) { $state = Get-Network; if ($state.BackendState -eq 'Running') { break }; Start-Sleep 1 }
    }
    if ($state.BackendState -ne 'Running') { Stop-Hive ('这台电脑还没加入。请回主力电脑，对 Codex 说“加入失败”，它会换一条邀请给你。' + $(if ($said) { "`n（Tailscale：$said）" })) }
    if ($state.Self.HostName -cne $Device) {
        if ($state.Self.HostName -cmatch '\Ahive-(.+)--[0-9a-f]+\z' -and $Matches[1] -cne $Name) {
            Stop-Hive "这台电脑已经用另一个名字（hive-$($Matches[1])）加入了。请回主力电脑，把这句话告诉 Codex。"
        }
        Stop-Hive '这台电脑的 Tailscale 已经登录了别的名字或账号。请在屏幕右下角点 Tailscale 图标，选 Log out 退出登录，再粘贴一次邀请。'
    }
}

function Invoke-Tailscale([string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    (& $tailscale @Arguments 2>&1 | ForEach-Object { "$_" }) -join "`n"
}

function Install-Ssh([string]$Arch, [string]$Work) {
    if (Get-Service sshd -ErrorAction SilentlyContinue) { return }
    Write-Host '正在安装 Windows 自带的远程登录（OpenSSH），可能要几分钟……'
    # 这一步要连 Windows 更新，有时一直等不到。最多等五分钟，不行就换微软在 GitHub 上发布的安装包。
    $job = Start-Job { Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 }
    $job | Wait-Job -Timeout 300 | Out-Null
    $job | Stop-Job -PassThru | Remove-Job -Force
    if (!(Get-Service sshd -ErrorAction SilentlyContinue)) {
        $version = '10.4.0'
        if ($Arch -eq 'arm64') { $file = "OpenSSH-ARM64-v$version.0.msi"; $sha = '75fa139d8975eedb706d9180f454e2148af09d417692825f383fe00610b00e21' }
        else { $file = "OpenSSH-Win64-v$version.0.msi"; $sha = '788d8643464a01eb63640a2fd746f9ed23d106b5a901a35f88dc8cd40e446ac9' }
        $official = "https://github.com/PowerShell/Win32-OpenSSH/releases/download/$version.0p1-Preview/$file"
        Get-Checked @("https://gh-proxy.com/$official", $official) $sha "$Work\ssh.msi" '远程登录组件'
        Start-Installer "$system\msiexec.exe" "/i `"$Work\ssh.msi`" /quiet /norestart ADDLOCAL=Server" '远程登录组件'
    }
    # 刚装的服务只对 Tailscale 开放，不对家里或公共网络开放
    Get-NetFirewallRule -Name OpenSSH-Server-In-TCP -ErrorAction SilentlyContinue | Disable-NetFirewallRule
}

# 只留管理员和系统能读写，SSH 才肯用
function Protect-File([string]$File) {
    & "$system\icacls.exe" $File /inheritance:r /grant:r '*S-1-5-32-544:F' '*S-1-5-18:F' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "改不了权限：$File" }
}

function Add-QueenKey([string]$File) {
    $old = if (Test-Path -LiteralPath $File) { @(Get-Content -LiteralPath $File) } else { @() }
    if ($old -ccontains $QueenKey) { return }
    if ($old.Count) { Copy-Item -LiteralPath $File "$File.hive-bak-$(Get-Date -Format yyyyMMdd-HHmmss)" }
    [IO.File]::WriteAllLines($File, [string[]]($old + $QueenKey), [Text.UTF8Encoding]::new($false))
}

function Enable-Ssh {
    Write-Host '正在打开远程登录……'
    $shell = (Get-ItemProperty HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -ErrorAction SilentlyContinue).DefaultShell
    if ($shell -and $shell -notlike '*\cmd.exe') {
        Stop-Hive '这台电脑的远程登录改过设置，默认打开的不是 cmd。为免改坏，请先回主力电脑，把这句话告诉 Codex。'
    }
    if (!(Get-NetFirewallRule -Name HiveLAN-SSH -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -Name HiveLAN-SSH -DisplayName 'HiveLAN 远程登录（只限 Tailscale）' -Direction Inbound -Action Allow `
            -Protocol TCP -LocalPort 22 -InterfaceAlias Tailscale -Profile Any | Out-Null
    }
    # 第一次启动会生成配置和主机钥匙
    Set-Service sshd -StartupType Automatic
    try { Start-Service sshd } catch {
        # 实测过：主机钥匙的权限不对时，服务会一启动就退出
        Get-ChildItem "$env:ProgramData\ssh\ssh_host_*_key" | ForEach-Object {
            & "$system\icacls.exe" $_.FullName /setowner '*S-1-5-32-544' | Out-Null
            Protect-File $_.FullName
        }
        Start-Service sshd
    }
    # 管理员账号的钥匙，系统只认这一个文件。所有者不是管理员组或系统时，SSH 会拒绝用它
    $shared = "$env:ProgramData\ssh\administrators_authorized_keys"
    Add-QueenKey $shared
    & "$system\icacls.exe" $shared /setowner '*S-1-5-32-544' | Out-Null
    Protect-File $shared
    Restart-Service sshd
}

function Install-Worker {
    # 账号名是中文时，个人临时文件夹会写成 C:\Users\3120~1 这样的短名字，旧版 PowerShell 有几个命令认不得
    $work = Join-Path "$env:SystemRoot\Temp" ([IO.Path]::GetRandomFileName())
    New-Item -ItemType Directory $work | Out-Null
    try {
        Protect-File $work
        & "$system\icacls.exe" $work /grant '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
        Install-Git $arch $work
        Install-Tailscale $arch $work
        Join-Network (Get-Device) $work
        Install-Ssh $arch $work
        Enable-Ssh
        New-Item -ItemType Directory -Force "$ProfileDir\.hive" | Out-Null
        [IO.File]::WriteAllText("$ProfileDir\.hive\role", "worker`n")
    } finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

# 登录名写进设备名里，主力电脑就不用另外问。
function Get-Device {
    $hex = [BitConverter]::ToString([Text.Encoding]::UTF8.GetBytes($Login)).Replace('-', '').ToLowerInvariant()
    "hive-$Name--$hex"
}

function Test-Computer {
    if ($Name -cnotmatch '\A[a-z0-9][a-z0-9-]{0,15}\z' -or $QueenKey -cnotmatch '\Assh-ed25519 [A-Za-z0-9+/]{68} hive-queen\z' -or
        $AuthKey -cnotmatch '\A[a-z]+key-[A-Za-z0-9_-]+\z') {
        Stop-Hive '邀请不完整，请回主力电脑重新复制整条邀请。'
    }
    if ($env:OS -ne 'Windows_NT') { Stop-Hive '这条邀请是给 Windows 的。请回主力电脑，告诉 Codex 另一台是 Mac。' }
    if ([Environment]::OSVersion.Version.Build -lt 17763) { Stop-Hive '这台电脑的 Windows 太旧了。请先在“设置 → Windows 更新”里更新，再粘贴一次邀请。' }
    if (Test-Path -LiteralPath "$env:USERPROFILE\.hive\config") { Stop-Hive '这是主力电脑，请到另一台电脑上粘贴邀请。' }
    if ([Text.Encoding]::UTF8.GetByteCount($Login) -gt 20) { Stop-Hive '这台电脑的账号名太长，请换用名字较短的账号。英文最多 20 个字母，中文最多 6 个字。' }
}

function Exit-Hive([int]$Code) { exit $Code }

if ($Elevated) {
    $Host.UI.RawUI.WindowTitle = 'HiveLAN 正在安装，请别关这个窗口'
    try { Install-Worker; Exit-Hive 0 } catch {
        $text = if ($_.Exception -is [HiveStop]) { $_.Exception.Message } else { "没能装好。$failed`n$($_ | Out-String)$($_.ScriptStackTrace)" }
        [IO.File]::WriteAllText($ReportFile, $text)
        Exit-Hive 1
    }
}

$report = ''
try {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ($me.Name -like 'AzureAD\*') { Stop-Hive '这台电脑登录的是公司或学校账号，Windows 不允许这种账号远程登录。请换用这台电脑上的本地账号。' }
    # 普通账号远程登录后，系统不许它在后台启动程序，登录 ChatGPT 那一步走不下去
    if ($me.Claims.Value -notcontains 'S-1-5-32-544') { Stop-Hive '这个账号不是管理员。请换成管理员账号登录这台电脑，再粘贴一次邀请。' }
    $Login = $me.Name.Split('\')[-1]
    $ProfileDir = $env:USERPROFILE
    Test-Computer
    if (([Security.Principal.WindowsPrincipal]$me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Install-Worker
    } else {
        Write-Host '接下来会弹出“你要允许此应用对你的设备进行更改吗？”，请点“是”。安装在新窗口里进行，请别关。'
        $report = [IO.Path]::GetTempFileName()
        $list = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Elevated', '-Name', $Name, '-QueenKey', $QueenKey, '-AuthKey', $AuthKey,
            '-Login', $Login, '-ProfileDir', $ProfileDir, '-ReportFile', $report)
        try { $process = Start-Process "$PSHOME\powershell.exe" -Verb RunAs -PassThru -Wait -ArgumentList (($list | ForEach-Object { "`"$_`"" }) -join ' ') }
        catch { Stop-Hive '没有得到允许，什么都没装。请再粘贴一次邀请，弹窗出来时点“是”。' }
        if ($process.ExitCode -ne 0) {
            $text = [IO.File]::ReadAllText($report)
            Stop-Hive $(if ($text) { $text } else { "安装窗口被关掉了。请再粘贴一次邀请，等它自己关。" })
        }
    }
    Write-Host '准备好了。回主力电脑看进度就行，这个窗口可以关了。' -ForegroundColor Green
    if ([Console]::IsOutputRedirected) { Write-Output "HIVE-JOIN-OK name=$Name" }
} catch {
    if ($_.Exception -is [HiveStop]) { Write-Host $_.Exception.Message -ForegroundColor Yellow }
    else { Write-Host "没能装好。$failed" -ForegroundColor Yellow; Write-Host ($_ | Out-String) }
    exit 1
} finally { if ($report) { [IO.File]::Delete($report) } }
