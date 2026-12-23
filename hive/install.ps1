# 主力电脑是 Windows 时先运行这一份：没有 Git 就装上，再用它自带的 Bash 运行 install.sh。
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$places = "$env:ProgramFiles\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe"
$git = (Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
# git.exe 在 cmd 或 bin 里，bash.exe 在同一个 Git 的 bin 里
if ($git) { $places += Join-Path (Split-Path (Split-Path $git)) 'bin\bash.exe' }
$bash = $places | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (!$bash) {
    $tag = 'v2.56.1.windows.2'
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $name = 'Git-2.56.1.2-arm64.exe'; $sha = '5ff5bb442ad5cfead030b4a3e490dc7e7d74b83f3a6b1ed85c8e66529c36cbff' }
    else { $name = 'Git-2.56.1.2-64-bit.exe'; $sha = '4666c08263a3d9e2b2631cc27a4b4b4fac67ce9815470b8fe10219dc09bd8b1f' }
    $official = "https://github.com/git-for-windows/git/releases/download/$tag/$name"
    # 不用 $env:TEMP。账号名是中文时它是短名字，旧版 PowerShell 有几个命令认不得
    $file = "$env:LOCALAPPDATA\Temp\hive-$name"
    Write-Output '正在下载 Git，可能要几分钟。'
    foreach ($url in "https://registry.npmmirror.com/-/binary/git-for-windows/$tag/$name", "https://gh-proxy.com/$official", $official) {
        & "$env:SystemRoot\System32\curl.exe" -q -fsSL --proto '=https' --connect-timeout 20 --speed-time 30 --speed-limit 1024 --max-time 900 -o $file $url
        if ($LASTEXITCODE -eq 0 -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $sha) { $ready = $true; break }
    }
    if (!$ready) { Write-Output 'Git 没能完整下载。请检查网络后，说“重试安装”。'; exit 1 }
    # 只装给当前账号，不用管理员批准
    $process = Start-Process $file -ArgumentList '/VERYSILENT /CURRENTUSER /NORESTART /SUPPRESSMSGBOXES /NOCANCEL /SP-' -Wait -PassThru
    Remove-Item -LiteralPath $file
    $bash = $places | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($process.ExitCode -ne 0 -or !$bash) { Write-Output 'Git 没能装上。请从 https://git-scm.com/download/win 下载安装，保留默认选项，再说“重试安装”。'; exit 1 }
}
& $bash "$PSScriptRoot/install.sh".Replace('\', '/')
exit $LASTEXITCODE
