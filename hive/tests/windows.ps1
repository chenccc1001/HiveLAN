# 只加载指定的函数，不运行安装入口。也可用 Windows PowerShell 5.1 在临时目录里验证。
param([string]$Temp = [IO.Path]::GetTempPath())
$ErrorActionPreference = 'Stop'
$errors = $null
foreach ($name in 'join', 'install') {
    $ast = [Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot/../$name.ps1", [ref]$null, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    if ($name -eq 'join') { $join = $ast }
}
foreach ($name in 'Hive-Text', 'Add-QueenKey') {
    $fn = $join.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $false)
    . ([scriptblock]::Create($fn.Extent.Text))
}

$dir = [IO.Directory]::CreateDirectory((Join-Path $Temp ([guid]::NewGuid()))).FullName
try {
    $file = Join-Path $dir 'keys'
    $QueenKey = '新记录'
    [IO.File]::WriteAllText($file, '已有记录')
    Add-QueenKey $file
    Add-QueenKey $file
    $lines = [IO.File]::ReadAllLines($file)
    if (($lines -join '|') -cne '已有记录|新记录') { throw "旧记录和新记录没有各占一行：$lines" }
    if ([IO.File]::ReadAllBytes($file)[0] -eq 0xef) { throw '登录名单不应有 UTF-8 标记' }
    Write-Output '通过：已有一条登录记录时追加新行，中文不变，重复加入不重复写'

    # 只取两份脚本的下载循环，把系统 curl 换成本地函数。
    $sha = (Get-FileHash -LiteralPath $file).Hash
    $good = [IO.File]::ReadAllBytes($file)
    function Invoke-FakeCurl {
        $script:calls++
        if ($code -eq 23) { $script:LASTEXITCODE = 23; return '200' }
        if ($script:calls -eq 1) {
            [IO.File]::WriteAllText($file, 'half')
            $script:LASTEXITCODE = 18
            return '200'
        }
        if ([IO.File]::Exists($file)) {
            $script:LASTEXITCODE = $code
            if ($code -eq 0) { [IO.File]::AppendAllText($file, 'mixed') }
            if ($code -eq 22) { return '416' }
            return '200'
        }
        [IO.File]::WriteAllBytes($file, $good)
        $script:LASTEXITCODE = 0
        return '200'
    }
    function Stop-Hive($message) { throw $message }
    $urls = 'mirror', 'origin'
    foreach ($tree in $join, $ast) {
        $loop = $tree.Find({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] -and $n.Variable.VariablePath.UserPath -eq 'url' }, $true)
        $body = $loop.Extent.Text -replace '& "[^"]+\\curl\.exe"', 'Invoke-FakeCurl'
        if ($body -notmatch 'Invoke-FakeCurl' -or $body -match 'curl\.exe') { throw '下载替身未生效' }
        $script:calls = 0
        $code = 23
        try { $errorText = & ([scriptblock]::Create($body.Replace('exit 1', 'return'))) }
        catch { $errorText = $_.Exception.Message }
        if ($script:calls -ne 1 -or $errorText -notmatch '磁盘空间') { throw '写不下时仍在换源或提示不清楚' }
        foreach ($code in 33, 36, 22, 0) {
            [IO.File]::Delete($file)
            $script:calls = 0
            & ([scriptblock]::Create($body))
            if ($script:calls -ne 3 -or (Get-FileHash -LiteralPath $file).Hash -ne $sha) { throw "断点失效后没有从头重试：$code" }
        }
    }
    Write-Output '通过：两份下载程序遇到不支持续传、416 或混合内容，都从头再试一次'
    $fn = $join.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Join-Network' }, $true)
    . ([scriptblock]::Create($fn.Extent.Text))
    # 状态里是电脑名，设置里是 $hostname：断开后重启过就是这样
    $hostname = 'hive-a'
    function Get-Network($Work, $What) { if ($What) { @{ Hostname = $hostname } } else { @{ BackendState = 'Stopped'; Self = @{ HostName = 'MY-PC' } } } }
    function Start-Process($FilePath, $ArgumentList, $WindowStyle, [switch]$PassThru) { $script:calls += "[$ArgumentList]"; 'up' }
    function Stop-Process { $script:calls += '停' }
    function Start-Sleep {}
    $script:calls = ''
    try { Join-Network 'hive-a' $dir; throw '断开时误报成功' }
    catch { if ($_.Exception.Message -notmatch '检查这台电脑的网络') { throw "一直断开时提示不对：$_" } }
    if ($script:calls -cne '[up]停') { throw "重新连上时改了用户的设置，或没有结束它：$script:calls" }
    Write-Output '通过：断开后重启过，仍认得是自己的名字。只请它连上，不改设置，到时间就停，提示检查网络，不叫人换邀请'
    $hostname = ''
    $script:calls = ''
    try { Join-Network 'hive-a' $dir; throw '登录着别的账号时误报成功' }
    catch { if ($_.Exception.Message -notmatch '退出登录' -or $script:calls) { throw "断开前登录着别的账号，提示不对：$_" } }
    Write-Output '通过：断开前登录着别的账号，不擅自连上，请用户先退出登录'
    $check = $join.Find({ param($n) $n -is [Management.Automation.Language.IfStatementAst] -and $n.Extent.Text -match '特殊符号' }, $true)
    foreach ($Login in '张三', 'Li Lei', 'a.b_c-d', "O'Neil", 'abc#1', 'a%b', 'a$b', 'a`b', 'a[1]', '-a', ' a', 'a ') {
        $refused = $false
        try { & ([scriptblock]::Create($check.Extent.Text)) } catch { $refused = $true }
        if ($refused -eq ($Login -in '张三', 'Li Lei', 'a.b_c-d')) { throw "账号名「$Login」的检查和主力电脑不一样" }
    }
    Write-Output '通过：主力电脑不认的账号名，还没安装就请人换账号'
} finally { Remove-Item -LiteralPath $dir -Recurse -Force }
