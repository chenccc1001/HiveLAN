# Windows PowerShell 5.1，尚未实测。无参数加载时只定义 Join-Hive。
param(
    [string]$Name, [string]$QueenKey, [string]$AuthKey,
    [string]$TsVersion, [string]$ReleaseBase,
    [Alias('DryRun')][switch]$WhatIf
)

function Set-HiveQueenKey([string]$Path, [string]$Key, [bool]$Shared) {
    $dir = Split-Path -Parent $Path
    [void][IO.Directory]::CreateDirectory($dir)
    $utf8 = New-Object Text.UTF8Encoding($false, $true)
    $old = ''
    $exists = [IO.File]::Exists($Path)
    if ($exists) {
        $old = $utf8.GetString([IO.File]::ReadAllBytes($Path))
        if ($old.StartsWith([string][char]0xfeff, [StringComparison]::Ordinal)) {
            throw '请先检查公钥文件编码，需使用不带 BOM 的 UTF-8。'
        }
    }
    # 仅管理带指定注释的 Ed25519 行，保留其他内容和换行。
    $rest = $old -creplace '(?m)^ssh-ed25519[ \t]+[A-Za-z0-9+/=]+[ \t]+hive-queen[ \t]*(?:\r?\n|\z)', ''
    if ($rest.Length -and !$rest.EndsWith("`n")) { $rest += "`r`n" }
    $new = $rest + $Key + "`r`n"
    if ($exists -and $old -cne $new) {
        [IO.File]::Copy($Path, "$Path.hive-bak-$(Get-Date -Format yyyyMMdd-HHmmss-fffffff)")
    }
    if ($Shared) {
        # 新文件先锁权限再写入，避免遗留的显式授权。
        $tmp = Join-Path $dir ([IO.Path]::GetRandomFileName())
        try {
            [IO.File]::Create($tmp).Dispose()
            & "$env:SystemRoot\System32\icacls.exe" $tmp /inheritance:r /grant:r '*S-1-5-32-544:F' '*S-1-5-18:F' | Out-Null
            if ($LASTEXITCODE -ne 0) { throw '管理员公钥权限设置失败。' }
            [IO.File]::WriteAllText($tmp, $new, $utf8)
            Move-Item -LiteralPath $tmp -Destination $Path -Force
        } finally { [IO.File]::Delete($tmp) }
    } elseif ($old -cne $new) {
        [IO.File]::WriteAllText($Path, $new, $utf8)
    }
}

function Install-HiveWorker($Options) {
    $ErrorActionPreference = 'Stop'
    $script:HiveStep = 11
    Write-Host '正在检查 Git for Windows。'
    $bash = "$env:ProgramFiles\Git\bin\bash.exe"
    if (!(Test-Path -LiteralPath $bash)) {
        & winget.exe install --id Git.Git --exact --source winget --scope machine --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
        if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $bash)) { throw 'Git 安装失败。' }
    }

    $script:HiveStep = 12
    Write-Host '正在检查 Tailscale。'
    $ts = "$env:ProgramFiles\Tailscale\tailscale.exe"
    if (!(Test-Path -LiteralPath $ts)) {
        $msi = Join-Path $env:TEMP "$([guid]::NewGuid()).msi"
        try {
            $url = "https://pkgs.tailscale.com/stable/tailscale-setup-$($Options.Version)-amd64.msi"
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $msi
            $sig = Get-AuthenticodeSignature -LiteralPath $msi
            if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '(?:^|, )O="?Tailscale Inc\.?"?(?:,|$)') {
                throw '安装包签名不符合预期。'
            }
            $p = Start-Process "$env:SystemRoot\System32\msiexec.exe" -ArgumentList "/i `"$msi`" /quiet /norestart" -Wait -PassThru
            if ($p.ExitCode -eq 3010) { $script:HiveStep = 19; throw '需要重启。' }
            if ($p.ExitCode -ne 0) { throw '安装失败。' }
        } finally { [IO.File]::Delete($msi) }
    }
    Start-Service Tailscale
    $script:HiveStep = 13
    Write-Host '正在核对当前网络和设备名。'
    # 服务刚启动时，先等本地 API 就绪。
    for ($i = 0; $i -lt 15; $i++) {
        $state = & $ts status --json | ConvertFrom-Json
        if ($LASTEXITCODE -eq 0 -and $state.BackendState -in @('Running', 'NeedsLogin', 'Stopped')) { break }
        Start-Sleep -Seconds 1
    }
    if ($i -eq 15) { throw '无法读取组网状态。' }
    if ($state.BackendState -eq 'NeedsLogin') {
        & $ts up "--auth-key=file:$($Options.KeyFile)" "--hostname=$($Options.Device)" --unattended=true --timeout=60s *> $null
        if ($LASTEXITCODE -ne 0) { throw '入网失败。' }
        $state = & $ts status --json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0) { throw '无法核对入网状态。' }
    }
    if ($state.BackendState -ne 'Running' -or ($state.Self.DNSName -split '\.')[0] -cne $Options.Device) {
        throw '状态或设备名不符，不自动切网或改名。'
    }
    $ip = & $ts ip -4
    if ($LASTEXITCODE -ne 0 -or !$ip) { throw '未取得组网地址。' }
    $adapter = Get-NetIPAddress -IPAddress $ip -AddressFamily IPv4
    if ($adapter.InterfaceAlias -ne 'Tailscale') { throw '未识别组网网卡。' }

    $script:HiveStep = 14
    Write-Host '正在检查 Windows 自带的 OpenSSH 服务端。'
    $rule = 'HiveLAN-OpenSSH'
    $managed = Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue
    $service = Get-Service sshd -ErrorAction SilentlyContinue
    $reg = 'HKLM:\SOFTWARE\OpenSSH'
    $shell = Get-ItemPropertyValue -Path $reg -Name DefaultShell -ErrorAction SilentlyContinue
    if (($service -and $service.Status -eq 'Running' -and !$managed) -or ($shell -and $shell -ne $bash)) {
        throw '已有独立的 SSH 服务或默认 shell。'
    }
    $cap = 'OpenSSH.Server~~~~0.0.1.0'
    if ((Get-WindowsCapability -Online -Name $cap).State -ne 'Installed') {
        if ((Add-WindowsCapability -Online -Name $cap).RestartNeeded) {
            $script:HiveStep = 19
            throw '需要重启。'
        }
    }
    $script:HiveStep = 15
    Write-Host '正在限制 SSH 入站连接。'
    $default = Get-NetFirewallRule -Name OpenSSH-Server-In-TCP -ErrorAction SilentlyContinue
    if ($default) { $default | Disable-NetFirewallRule }
    if ($managed) { $managed | Remove-NetFirewallRule }
    New-NetFirewallRule -Name $rule -DisplayName $rule -Direction Inbound -Action Allow -Protocol TCP -LocalPort 22 -InterfaceAlias Tailscale -LocalAddress $ip -Profile Any | Out-Null

    $script:HiveStep = 16
    Write-Host '正在配置 Git Bash 和 SSH 登录。'
    if (!(Test-Path $reg)) { New-Item -Path $reg | Out-Null }
    New-ItemProperty -Path $reg -Name DefaultShell -Value $bash -PropertyType String -Force | Out-Null
    New-ItemProperty -Path $reg -Name DefaultShellCommandOption -Value '-c' -PropertyType String -Force | Out-Null
    if ($Options.Shared) {
        Set-HiveQueenKey "$env:ProgramData\ssh\administrators_authorized_keys" $Options.PublicKey $true
    }
    Set-Service sshd -StartupType Automatic
    Start-Service sshd
    if ((Get-Service sshd).Status -ne 'Running') { throw '服务未运行。' }
}

function Join-Hive {
    param(
        [string]$Name, [string]$QueenKey, [string]$AuthKey,
        [string]$TsVersion, [string]$ReleaseBase,
        [Alias('DryRun')][switch]$WhatIf
    )
    $ErrorActionPreference = 'Stop'
    if ($Name -cnotmatch '\A[a-z0-9][a-z0-9-]{0,15}\z') { throw '工蜂名需为 1–16 位小写字母、数字或短横线，开头不能是短横线。' }
    if ($TsVersion -cnotmatch '\A\d+\.\d+\.\d+\z') { throw '请给出三段式 Tailscale 版本号。' }
    if ($WhatIf) {
        Write-Host "尚未实测。计划为 hive-$Name 加上登录名的十六进制后缀，申请一次管理员权限。"
        Write-Host "检查 Git 和 Tailscale $TsVersion，入网后限制 SSH 网卡，配置 Git Bash、公钥和工蜂标记。"
        return
    }
    # Ed25519 的固定 SSH 类型和长度头，后接 32 字节公钥。
    $prefix = 'AAAAC3NzaC1lZDI1NTE5AAAAI'
    if ($QueenKey -cnotmatch "\Assh-ed25519 ${prefix}[A-Za-z0-9+/]{43} hive-queen\z" -or $AuthKey -notmatch '\A\S+\z') {
        throw '请从蜂王重新获取完整的公钥和入网钥匙。'
    }
    if ($env:OS -ne 'Windows_NT' -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or $PSVersionTable.PSEdition -ne 'Desktop') {
        throw '请用 x64 Windows 自带的 64 位 Windows PowerShell 5.1。'
    }
    $homeDir = Join-Path $env:USERPROFILE '.hive'
    if (Test-Path -LiteralPath "$homeDir\config") { throw '已有蜂王配置，不能在此账户开通远程登录。' }
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $local = Get-LocalUser -SID $id.User
    if ($local.PrincipalSource -ne 'Local') { throw '请使用本地账户。' }
    $login = $local.Name.ToLowerInvariant()
    $bytes = [Text.Encoding]::UTF8.GetBytes($login)
    if ($bytes.Length -gt 20) { throw '登录名超过 20 字节，请用短一些的本地账户。' }
    $device = "hive-$Name--" + [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
    $groups = & "$env:SystemRoot\System32\whoami.exe" /groups /fo csv /nh
    if ($LASTEXITCODE -ne 0) { throw '无法检查管理员组。' }
    $shared = [bool]($groups -match '"S-1-5-32-544"')
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    $keyFile = Join-Path $env:TEMP ([IO.Path]::GetRandomFileName())
    $options = @{ Device=$device; Version=$TsVersion; KeyFile=$keyFile; Shared=$shared; PublicKey=$QueenKey }
    $steps = @{
        10='请确认 UAC 已允许、管理员能读取临时文件且策略允许 PowerShell。'
        11='请检查管理员的 WinGet，或将 Git for Windows 装在默认位置。'
        12='请检查 Tailscale 版本、官方 MSI 签名、安装路径和服务。'
        13='请核对当前网络、设备名、Tailscale 网卡和入网钥匙，必要时重新邀请。'
        14='请检查已有 SSH 服务、默认 shell 和 Windows 可选功能下载。'
        15='请检查防火墙规则和组织策略。'
        16='请检查管理员公钥权限、注册表和 sshd 服务。'
        17='请检查当前用户的 .ssh 和 .hive 目录权限。'
        19='请重启后重新运行。'
    }
    $script:HiveStep = 10
    $created = $false
    try {
        # 只让发起人和提权后的管理员读取，避免继承共享临时目录权限。
        $acl = New-Object Security.AccessControl.FileSecurity
        $acl.SetAccessRuleProtection($true, $false)
        $admins = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
        foreach ($sid in @($id.User, $admins)) {
            $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', 'Allow')))
        }
        $file = New-Object IO.FileStream($keyFile, [IO.FileMode]::CreateNew, [Security.AccessControl.FileSystemRights]::Write, [IO.FileShare]::None, 4096, [IO.FileOptions]::None, $acl)
        $created = $true
        try {
            $secret = [Text.Encoding]::ASCII.GetBytes($AuthKey)
            $file.Write($secret, 0, $secret.Length)
        } finally { $file.Dispose() }
        if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            Install-HiveWorker $options
        } else {
            Write-Host '请在 Windows 的管理员授权窗口中允许安装。'
            # 仅传函数和非秘密参数。压缩后用 EncodedCommand，避免执行可被替换的临时脚本。
            $data = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($options | ConvertTo-Json -Compress)))
            $code = "function Set-HiveQueenKey { ${function:Set-HiveQueenKey} }`nfunction Install-HiveWorker { ${function:Install-HiveWorker} }`n" + @'
$script:HiveStep = 10
try {
    $options = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('DATA')) | ConvertFrom-Json
    Install-HiveWorker $options
    exit 0
} catch { exit $script:HiveStep }
'@.Replace('DATA', $data)
            $buf = New-Object IO.MemoryStream
            $zip = New-Object IO.Compression.DeflateStream($buf, [IO.Compression.CompressionMode]::Compress)
            $raw = [Text.Encoding]::UTF8.GetBytes($code)
            $zip.Write($raw, 0, $raw.Length)
            $zip.Dispose()
            $loader = @'
$stream = New-Object IO.MemoryStream(, [Convert]::FromBase64String('DATA'))
$zip = New-Object IO.Compression.DeflateStream($stream, [IO.Compression.CompressionMode]::Decompress)
& ([scriptblock]::Create((New-Object IO.StreamReader($zip)).ReadToEnd()))
'@.Replace('DATA', [Convert]::ToBase64String($buf.ToArray()))
            $arg = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($loader))
            $p = Start-Process "$PSHOME\powershell.exe" -Verb RunAs -ArgumentList "-NoProfile -EncodedCommand $arg" -Wait -PassThru
            if ($p.ExitCode -ne 0) {
                if ($steps.ContainsKey($p.ExitCode)) { $script:HiveStep = $p.ExitCode }
                throw '提权步骤失败。'
            }
        }
        $script:HiveStep = 17
        if (!$shared) { Set-HiveQueenKey "$env:USERPROFILE\.ssh\authorized_keys" $QueenKey $false }
        [void][IO.Directory]::CreateDirectory($homeDir)
        [IO.File]::WriteAllText("$homeDir\role", "worker`n", [Text.Encoding]::ASCII)
    } catch {
        throw "加入失败。$($steps[$script:HiveStep])"
    } finally { if ($created) { [IO.File]::Delete($keyFile) } }
    Write-Output "HIVE-JOIN-OK name=$Name"
}

if ($PSBoundParameters.Count) { Join-Hive @PSBoundParameters }
