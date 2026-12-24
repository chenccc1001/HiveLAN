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
$uiLanguage = $env:HIVE_LANG
if ($uiLanguage -cnotin 'zh', 'en') {
    try { $uiLanguage = (Get-UICulture).Name } catch { $uiLanguage = '' }
}
function Hive-Text([string]$Chinese, [string]$English) {
    if (!$uiLanguage -or $uiLanguage.StartsWith('zh') -or !$PSBoundParameters.ContainsKey('English')) { return $Chinese }
    return $English
}
$failed = (Hive-Text '没能接好这台电脑。请先把邀请再粘贴一次。还是这样，就给下面这段话拍张照，发给主力电脑上的 Codex。' 'Setup did not finish. Paste the invitation once more. If this happens again, take a photo of the message below and send it to Codex on your main computer.')

# 能给用户看的话。其他异常只记下来，另给一句中文。
class HiveStop : Exception {
    [bool]$DiskFull
    HiveStop([string]$text, [bool]$diskFull) : base($text) { $this.DiskFull = $diskFull }
}
function Stop-Hive([string]$Chinese, [string]$English, [switch]$DiskFull) {
    if ($PSBoundParameters.ContainsKey('English')) { $Chinese = Hive-Text $Chinese $English }
    throw [HiveStop]::new($Chinese, $DiskFull.IsPresent)
}

function Format-HiveError($Record) {
    if (!$uiLanguage -or $uiLanguage.StartsWith('zh')) { return ($Record | Out-String) }
    return $Record.Exception.Message
}

function Get-Checked([string[]]$Urls, [string]$Sha, [string]$File, [string]$What) {
    Write-Host (Hive-Text "正在下载 $What，可能要几分钟……" "Downloading $What. This may take a few minutes.")
    # 每个地址试三次。太慢或断开就换下一个，接着已下载的部分
    foreach ($url in $Urls * 3) {
        # 系统自带的 curl。别重定向它的报错，旧版 PowerShell 会当成异常。证书的吊销服务国内常连不上，下面会核对摘要，就不查了
        $http = & "$system\curl.exe" -q -fL --progress-bar --ssl-no-revoke --proto '=https' -C - --connect-timeout 20 --speed-time 30 --speed-limit 8192 -w '%{http_code}' -o $File $url
        $rc = $LASTEXITCODE
        if ($rc -eq 23) { Stop-Hive "这台电脑存不下 $What。请清理出一些磁盘空间，再粘贴一次邀请。" "Free up space for $What on this computer, then paste the invitation again." -DiskFull }
        $exists = [IO.File]::Exists($File)
        if ($exists -and (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -eq $Sha) { return }
        Write-Host (Hive-Text '这个地址下载不顺，换一个接着下载……' 'The download slowed down or stopped. Trying another source…')
        # 只是断线就留着接着下。下完了却不对，或服务器不支持接着下，就从头来
        if ($exists -and ($rc -in 0, 33, 36 -or $http -eq '416')) { Remove-Item -LiteralPath $File }
    }
    Stop-Hive "$What 没能完整下载。请检查网络后，再粘贴一次邀请。" "The download for $What did not finish. Check the internet connection and paste the invitation again."
}

function Start-Installer([string]$File, [string]$Arguments, [string]$What) {
    $process = Start-Process $File -ArgumentList $Arguments -Wait -PassThru
    if ($process.ExitCode -in 3010, 1641) { Stop-Hive "装好 $What 要重启一次。请重启这台电脑，再粘贴一次邀请。" "Restart this computer to finish installing $What. Then paste the invitation again." }
    if ($process.ExitCode -eq 112) { Stop-Hive "这台电脑存不下 $What。请清理出一些磁盘空间，再粘贴一次邀请。" "Free up space for $What on this computer, then paste the invitation again." -DiskFull }
    if ($process.ExitCode -ne 0) { throw (Hive-Text "$What 安装程序退出 $($process.ExitCode)" "The installer for $What stopped with code $($process.ExitCode).") }
}

function Install-Git([string]$Arch, [string]$Work) {
    # Orca 建工作区要用 Git，HiveLAN 用它自带的 Bash。位置固定，主力电脑按这里找。
    if (Test-Path -LiteralPath "$env:ProgramFiles\Git\bin\bash.exe") { return }
    $tag = 'v2.56.1.windows.2'
    if ($Arch -eq 'arm64') { $file = 'Git-2.56.1.2-arm64.exe'; $sha = '5ff5bb442ad5cfead030b4a3e490dc7e7d74b83f3a6b1ed85c8e66529c36cbff' }
    else { $file = 'Git-2.56.1.2-64-bit.exe'; $sha = '4666c08263a3d9e2b2631cc27a4b4b4fac67ce9815470b8fe10219dc09bd8b1f' }
    $official = "https://github.com/git-for-windows/git/releases/download/$tag/$file"
    Get-Checked @("https://registry.npmmirror.com/-/binary/git-for-windows/$tag/$file", "https://gh-proxy.com/$official", $official) $sha "$Work\git.exe" 'Git'
    Write-Host (Hive-Text '正在安装 Git……' 'Installing Git…')
    Start-Installer "$Work\git.exe" "/VERYSILENT /NORESTART /SUPPRESSMSGBOXES /NOCANCEL /SP- /DIR=`"$env:ProgramFiles\Git`"" 'Git'
    if (!(Test-Path -LiteralPath "$env:ProgramFiles\Git\bin\bash.exe")) { throw (Hive-Text 'Git 没装到预定位置' 'Git was not installed in the expected folder.') }
}

function Install-Tailscale([string]$Arch, [string]$Work) {
    if (!(Test-Path -LiteralPath $tailscale)) {
        $version = '1.106.6'
        if ($Arch -eq 'arm64') { $file = "tailscale-setup-$version-arm64.msi"; $sha = 'a1eee062b29e7cb4464e212d29aa7f2c7dad526ba2ac710d1d8070515e0b0e99' }
        else { $file = "tailscale-setup-$version-amd64.msi"; $sha = '9b7bef47bc3b6eb717118fc591413321eb0737c59b801c5347ec71dd25cab38b' }
        Get-Checked @("https://pkgs.tailscale.com/stable/$file", "https://dl.tailscale.com/stable/$file") $sha "$Work\tailscale.msi" (Hive-Text '连接程序 Tailscale' 'Tailscale')
        Write-Host (Hive-Text '正在安装连接程序……' 'Installing the connection software…')
        Start-Installer "$system\msiexec.exe" "/i `"$Work\tailscale.msi`" /quiet /norestart TS_NOLAUNCH=1" 'Tailscale'
    }
    Start-Service Tailscale
}

function Get-Network([string]$Work, [string]$What = 'status --json --peers=false') {
    # 结果里有本人的显示名。直接读会按系统编码解，三个汉字的名字会读坏，先存成文件
    Start-Process $tailscale -ArgumentList $What -RedirectStandardOutput "$Work\status" -RedirectStandardError "$Work\error" -NoNewWindow -Wait
    try { [IO.File]::ReadAllText("$Work\status") | ConvertFrom-Json } catch { $null }
}

function Join-Network([string]$Device, [string]$Work) {
    Write-Host (Hive-Text '正在加入网络……' 'Joining the network…')
    for ($i = 0; $i -lt 30; $i++) {
        $state = Get-Network $Work
        if ($state.BackendState -in 'NeedsLogin', 'Running') { break }
        if ($state.BackendState -eq 'Stopped') {
            # 断开后重启过的话，状态里的名字会变回电脑名，要看存下来的设置
            $prefs = Get-Network $Work 'debug prefs'
            if ($prefs) { $state.Self.HostName = $prefs.Hostname }
            # 名字不对的可能是别的账号，连上了主力电脑也找不到，留给下面处理
            if ($state.Self.HostName -cne $Device) { break }
            # 用户自己点过“断开”，重新连上即可。up 不带参数才不动用户改过的设置，但可能一直等，放到后台，到时间就结束它
            if (!$up) { $up = Start-Process $tailscale -ArgumentList 'up' -WindowStyle Hidden -PassThru }
        }
        Start-Sleep 1
    }
    if ($up) { $up | Stop-Process -Force -ErrorAction SilentlyContinue }
    if ($state.BackendState -eq 'NeedsLogin') {
        # 钥匙放进只有管理员能读的临时文件夹，不出现在命令里
        [IO.File]::WriteAllText("$Work\key", $AuthKey)
        # 不加 unattended，注销或没人登录时就会断网。以前登录过、留着别的设置时，不加 reset 会被拒绝
        $said = Invoke-Tailscale @('up', "--auth-key=file:$Work\key", "--hostname=$Device", '--unattended', '--reset', '--timeout=90s')
        $said = "$said".Replace($AuthKey, '').Trim()
        Remove-Item -LiteralPath "$Work\key"
        for ($i = 0; $i -lt 30; $i++) { $state = Get-Network $Work; if ($state.BackendState -eq 'Running') { break }; Start-Sleep 1 }
    }
    if ($state.BackendState -in 'Running', 'Stopped' -and $state.Self.HostName -cne $Device) {
        if ($state.Self.HostName -cmatch '\Ahive-(.+)--[0-9a-f]+\z' -and $Matches[1] -cne $Name) {
            Stop-Hive "这台电脑已经用另一个名字（hive-$($Matches[1])）加入了。请回主力电脑，把这句话告诉 Codex。" "This computer already joined as hive-$($Matches[1]). Send a photo of this message to Codex on your main computer."
        }
        Stop-Hive '这台电脑的 Tailscale 已经登录了别的名字或账号。请点屏幕右下角的“^”，点 Tailscale 图标（九个小圆点），再点账号那一行，选 Log out 退出登录。然后再粘贴一次邀请。' 'Tailscale is signed in under a different name or account. Click the up arrow at the bottom right, then click the Tailscale icon with nine dots. Click the account, choose Log out, and paste the invitation again.'
    }
    # 钥匙不对会马上报错。等满时间的是连不上 Tailscale，换邀请没有用
    if ($state.BackendState -ne 'Running' -and "$said" -like '*timeout waiting*') { Stop-Hive '这台电脑连不上 Tailscale。请检查它的网络，靠代理软件上网的话，打开它的「TUN」模式（也叫虚拟网卡），再把刚才的邀请粘贴一次。' 'This computer could not reach Tailscale. Check its internet connection. If you use a proxy app, turn on its TUN mode, then paste the invitation again.' }
    if ($state.BackendState -notin 'Running', 'NeedsLogin') { Stop-Hive '等了很久还没连上网络。请检查这台电脑的网络，再粘贴一次邀请。' 'The connection took too long. Check the internet connection on this computer and paste the invitation again.' }
    if ($state.BackendState -ne 'Running') { Stop-Hive ((Hive-Text '这台电脑还没加入。请回主力电脑，对 Codex 说“加入失败”，它会换一条邀请给你。' 'Couldn''t join. Go back to your main computer and tell Codex you couldn''t join. It will give you a new invitation.') + $(if ($said) { (Hive-Text "`n（Tailscale：$said）" "`n(Tailscale: $said)") })) }
}

function Invoke-Tailscale([string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    (& $tailscale @Arguments 2>&1 | ForEach-Object { "$_" }) -join "`n"
}

function Install-Ssh([string]$Arch, [string]$Work) {
    if (Get-Service sshd -ErrorAction SilentlyContinue) { return }
    $version = '10.4.0'
    if ($Arch -eq 'arm64') { $file = "OpenSSH-ARM64-v$version.0.msi"; $sha = '75fa139d8975eedb706d9180f454e2148af09d417692825f383fe00610b00e21' }
    else { $file = "OpenSSH-Win64-v$version.0.msi"; $sha = '788d8643464a01eb63640a2fd746f9ed23d106b5a901a35f88dc8cd40e446ac9' }
    $official = "https://github.com/PowerShell/Win32-OpenSSH/releases/download/$version.0p1-Preview/$file"
    $msi = "$Work\ssh.msi"
    # 系统自带的那份要从 Windows 更新里装，实测等了七分钟也没装上。先用微软自己发布的安装包，下载不了才走那条路
    try { Get-Checked @("https://gh-proxy.com/$official", $official) $sha $msi (Hive-Text '远程登录程序 OpenSSH' 'the remote login software') }
    # 磁盘满了就照实说，换一条路也装不下
    catch [HiveStop] { if ($_.Exception.DiskFull) { throw }; $msi = '' }
    if ($msi) { Start-Installer "$system\msiexec.exe" "/i `"$msi`" /quiet /norestart ADDLOCAL=Server" 'OpenSSH' }
    else {
        Write-Host (Hive-Text '改从 Windows 更新里安装，这条路很慢，等半小时也正常，请别关窗口……' 'Installing through Windows Update. This can take 30 minutes. Keep this window open.')
        Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 | Out-Null
    }
    # 刚装的服务只对 Tailscale 开放，不对家里或公共网络开放
    Get-NetFirewallRule -DisplayName 'OpenSSH SSH Server*' -ErrorAction SilentlyContinue | Disable-NetFirewallRule
}

# 只留管理员和系统能读写，SSH 才肯用
function Protect-File([string]$File) {
    & "$system\icacls.exe" $File /inheritance:r /grant:r '*S-1-5-32-544:F' '*S-1-5-18:F' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw (Hive-Text "改不了权限：$File" "Permissions could not be changed for $File.") }
}

function Add-QueenKey([string]$File) {
    # if 的单行输出会变成字符串，直接相加会把两把钥匙拼在同一行。
    $old = @()
    if (Test-Path -LiteralPath $File) { $old = [IO.File]::ReadAllLines($File) }
    if ($old -ccontains $QueenKey) { return }
    if ($old.Count) { Copy-Item -LiteralPath $File "$File.hive-bak-$(Get-Date -Format yyyyMMdd-HHmmss)" }
    [IO.File]::WriteAllLines($File, [string[]]($old + $QueenKey), [Text.UTF8Encoding]::new($false))
}

function Enable-Ssh {
    Write-Host (Hive-Text '正在打开远程登录……' 'Turning on remote login…')
    $shell = (Get-ItemProperty HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -ErrorAction SilentlyContinue).DefaultShell
    if ($shell -and $shell -notlike '*\cmd.exe') {
        Stop-Hive '这台电脑的远程登录改过设置，默认打开的不是 cmd。为免改坏，请先回主力电脑，把这句话告诉 Codex。' 'This computer uses custom remote login settings. Send a photo of this message to Codex on your main computer.'
    }
    # 有些精简过的 Windows 停用了防火墙，没有规则可加，也不用加
    if ((Get-Service MpsSvc).Status -eq 'Running' -and !(Get-NetFirewallRule -Name HiveLAN-SSH -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -Name HiveLAN-SSH -DisplayName (Hive-Text 'HiveLAN 远程登录（只限 Tailscale）' 'HiveLAN remote login (Tailscale only)') -Direction Inbound -Action Allow `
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
    # 账号名是中文时，个人临时文件夹的名字会让旧版 PowerShell 的几个命令出错，编译也会失败。换一个只有英文的
    $work = Join-Path "$env:SystemRoot\Temp" ([IO.Path]::GetRandomFileName())
    New-Item -ItemType Directory $work | Out-Null
    try {
        Protect-File $work
        & "$system\icacls.exe" $work /grant '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
        $env:TEMP = $env:TMP = $work
        Add-Type -Namespace Hive -Name Native -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int id);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr handle, uint mode);
'@
        # 没人碰的话，新电脑几分钟就会睡着，下载全断
        [Hive.Native]::SetThreadExecutionState(2147483649) | Out-Null
        # 点一下这个窗口就会进入选择状态，安装跟着停住。关掉这个功能
        [Hive.Native]::SetConsoleMode([Hive.Native]::GetStdHandle(-10), 0x81) | Out-Null
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
        Install-Git $arch $work
        Install-Tailscale $arch $work
        Install-Ssh $arch $work
        Join-Network (Get-Device) $work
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
        Stop-Hive '邀请不完整，请重新复制整条，再粘贴一次。' 'The invitation is incomplete. Copy the whole invitation again, then paste it here.'
    }
    if ($env:OS -ne 'Windows_NT') { Stop-Hive '这条邀请是给 Windows 的。请回主力电脑，告诉 Codex 另一台是 Mac。' 'This invitation is for Windows. Go back to your main computer and tell Codex the other computer is a Mac.' }
    # “开始”里还有一个带“(x86)”的 PowerShell，用它会找错系统文件夹
    if (![Environment]::Is64BitProcess) {
        if ([Environment]::Is64BitOperatingSystem) { Stop-Hive '打开的是名字里带“(x86)”的 PowerShell。请关掉它，从“开始”里打开不带“(x86)”的“Windows PowerShell”，再粘贴一次邀请。' 'This is the PowerShell with (x86) in its name. Close it, open Windows PowerShell without (x86) from Start, then paste the invitation again.' }
        Stop-Hive '这台电脑的 Windows 是 32 位的，接不进来。请换一台电脑。' 'This computer has 32-bit Windows, which can''t join. Use a different computer.'
    }
    if ([Environment]::OSVersion.Version.Build -lt 17763) { Stop-Hive '这台电脑的 Windows 太旧了。请先在“设置 → Windows 更新”里更新，再粘贴一次邀请。' 'This version of Windows is too old. Update it in Settings → Windows Update, then paste the invitation again.' }
    if (Test-Path -LiteralPath "$env:USERPROFILE\.hive\config") { Stop-Hive '这是主力电脑，请到另一台电脑上粘贴邀请。' 'This is the main computer. Paste the invitation on the other computer.' }
    if ([Text.Encoding]::UTF8.GetByteCount($Login) -gt 20) { Stop-Hive '这台电脑的账号名太长，请换用名字较短的账号。英文最多 20 个字母，中文最多 6 个字。' 'The account name is too long. Switch to an account with a shorter name: up to 20 English letters or 6 Chinese characters.' }
    # 和 lib/enroll.sh 拒绝的一样，免得全装完才说不行
    if ($Login -match '\A[- ]| \z|[\x00-\x1f\x7f"''`$\\/:;|=,+*?<>@\[\]%#]') { Stop-Hive '这台电脑的账号名里有特殊符号，接不进来。请换用只有中文、字母和数字的管理员账号，再粘贴一次邀请。' 'The account name contains unsupported symbols. Sign in with an administrator account whose name uses only letters, numbers, or Chinese characters. Then paste the invitation again.' }
}

function Exit-Hive([int]$Code) { exit $Code }

if ($Elevated) {
    $Host.UI.RawUI.WindowTitle = (Hive-Text 'HiveLAN 正在安装，请别关这个窗口' 'Installing HiveLAN. Keep this window open.')
    try { Install-Worker; Exit-Hive 0 } catch {
        $text = if ($_.Exception -is [HiveStop]) { $_.Exception.Message } else { "$failed`n$(Format-HiveError $_)$($_.ScriptStackTrace)" }
        [IO.File]::WriteAllText($ReportFile, $text)
        Exit-Hive 1
    }
}

$report = ''
try {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ($me.Name -like 'AzureAD\*') { Stop-Hive '这台电脑登录的是公司或学校账号，Windows 不允许这种账号远程登录。请换用这台电脑上的本地管理员账号。' 'Windows does not allow remote login with a work or school account. Switch to a local administrator account on this computer.' }
    # 普通账号远程登录后，系统不许它在后台启动程序，登录 ChatGPT 那一步走不下去
    if ($me.Claims.Value -notcontains 'S-1-5-32-544') { Stop-Hive '这个账号不是管理员。请换成管理员账号登录这台电脑，再粘贴一次邀请。' 'Sign in with an administrator account, then paste the invitation again.' }
    $Login = $me.Name.Split('\')[-1]
    $ProfileDir = $env:USERPROFILE
    Test-Computer
    if (([Security.Principal.WindowsPrincipal]$me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Install-Worker
    } else {
        Write-Host (Hive-Text '接下来会弹出“你要允许此应用对你的设备进行更改吗？”，请点“是”。安装在新窗口里进行，请别关。' 'Click Yes when Windows asks if this app can make changes to your device. Keep the new window open while it installs.')
        $report = [IO.Path]::GetTempFileName()
        $list = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Elevated', '-Name', $Name, '-QueenKey', $QueenKey, '-AuthKey', $AuthKey,
            '-Login', $Login, '-ProfileDir', $ProfileDir, '-ReportFile', $report)
        try { $process = Start-Process "$PSHOME\powershell.exe" -Verb RunAs -PassThru -Wait -ArgumentList (($list | ForEach-Object { "`"$_`"" }) -join ' ') }
        catch { Stop-Hive '没有得到允许，什么都没装。请再粘贴一次邀请，弹窗出来时点“是”。' 'Nothing was installed. Paste the invitation again and click Yes when Windows asks.' }
        if ($process.ExitCode -ne 0) {
            $text = [IO.File]::ReadAllText($report)
            Stop-Hive $(if ($text) { $text } else { (Hive-Text "安装窗口被关掉了。请再粘贴一次邀请，等它自己关。" "The installation window closed early. Paste the invitation again and wait for the window to close on its own.") })
        }
    }
    # 工蜂多半没人看着，睡着了就派不了活。没设成也照样算加入
    & "$system\cmd.exe" /c 'powercfg /change hibernate-timeout-ac 0 >nul 2>&1 & powercfg /change standby-timeout-ac 0 >nul 2>&1'
    if ($LASTEXITCODE -eq 0) { Write-Host (Hive-Text '插着电（笔记本别合盖子），这台电脑就不会睡着，屏幕照样会关。' "Keep it plugged in with the lid open, and this computer won't sleep. The screen still turns off.") }
    Write-Host (Hive-Text '准备好了。回主力电脑看进度就行，这个窗口可以关了。' 'Ready. Check the progress on your main computer. You can close this window.') -ForegroundColor Green
    if ([Console]::IsOutputRedirected) { Write-Output "HIVE-JOIN-OK name=$Name" }
} catch {
    if ($_.Exception -is [HiveStop]) { Write-Host $_.Exception.Message -ForegroundColor Yellow }
    else { Write-Host $failed -ForegroundColor Yellow; Write-Host (Format-HiveError $_) }
    exit 1
} finally { if ($report) { [IO.File]::Delete($report) } }
