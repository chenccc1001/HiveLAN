# 由 win11.ps1 用新建的本地普通账号运行。
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
if ($me.Name.Split('\')[-1] -cne '张三' -or $me.Claims.Value -contains 'S-1-5-32-544' -or
    $env:USERPROFILE -notlike '*张三*' -or $PSScriptRoot -notlike '*安装 测试*') {
    throw '未进入张三的普通账号、中文个人目录和中文安装目录'
}
if ((Get-Command git.exe -ErrorAction SilentlyContinue) -or
    (Test-Path "$env:ProgramFiles\Git\bin\bash.exe") -or
    (Test-Path "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe")) { throw '张三的环境已有 Git' }

# Tailscale 只让登录它的那个账号用，张三看不到。换成只回“已连上”的替身。
$fake = "$env:LOCALAPPDATA\替身"
New-Item -ItemType Directory "$fake\Tailscale" | Out-Null
Add-Type -OutputType ConsoleApplication -OutputAssembly "$fake\Tailscale\tailscale.exe" -TypeDefinition @'
class P { static void Main() { System.Console.Write("{\"BackendState\":\"Running\"}"); } }
'@
# ARM 上的 Git 是模拟运行的 x64 程序，启动时系统会用 ProgramW6432 重写 ProgramFiles。
$env:ProgramFiles = $env:ProgramW6432 = $fake

$watch = [Diagnostics.Stopwatch]::StartNew()
& "$PSScriptRoot\install.ps1"
$code = $LASTEXITCODE
Write-Host ('install.ps1 用时 {0:F1} 秒，退出 {1}' -f $watch.Elapsed.TotalSeconds, $code)
if ($code -ne 0) { exit $code }
if (!(Test-Path "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe") -or
    !(Test-Path "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe")) { throw 'Git 没有装到当前账号的预定位置' }
Write-Host '通过 张三在中文目录安装，Git 已自动装到当前账号'

$watch.Restart()
$result = & "$env:USERPROFILE\.local\bin\hive.cmd" list
$code = $LASTEXITCODE
Write-Host ('hive.cmd list 用时 {0:F1} 秒，退出 {1}' -f $watch.Elapsed.TotalSeconds, $code)
if ($code -ne 0 -or ($result -join "`n") -notmatch '还没有接入其他电脑。') {
    throw 'hive.cmd list 没有返回预期的空列表'
}
Write-Host '通过 hive.cmd list 返回了空列表'
