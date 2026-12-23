# 主力电脑是 Windows 时先运行这一份：没有 Git 就装上，再用它自带的 Bash 运行 install.sh。
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$places = "$env:ProgramFiles\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe"
$git = (Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
# git.exe 在 cmd 或 bin 里，bash.exe 在同一个 Git 的 bin 里
if ($git) { $places += Join-Path (Split-Path (Split-Path $git)) 'bin\bash.exe' }
$bash = $places | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
# 用解开就能用的那种包。Git 的安装程序在管理员账号下一定会弹授权窗口，点了“否”就装不上
$tag = 'v2.56.1.windows.2'
if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { $name = 'PortableGit-2.56.1.2-arm64.7z.exe'; $sha = '6f417e0941afd7fb2db81ffea2984bb77b8df23e595cb183bc38fb3b6d43e30e' }
else { $name = 'PortableGit-2.56.1.2-64-bit.7z.exe'; $sha = '61c3b2828a05e801c8b0f70abfd6df3d8af8c25dfd117d96aadb28f6f326f391' }
# 不用 $env:TEMP。账号名是中文时它是短名字，旧版 PowerShell 有几个命令认不得
$file = "$env:LOCALAPPDATA\Temp\hive-$name"
$dir = "$env:LOCALAPPDATA\Programs\Git"
# 装在这里的要查齐。解到一半时 bash.exe 可能已经在了，别的还没有。用户自己在别处装好的就直接用
$parts = 'bin\bash.exe', 'cmd\git.exe', 'usr\bin\msys-2.0.dll' | ForEach-Object { "$dir\$_" }
if (!$bash -or ($bash -like "$dir\*" -and ([IO.File]::Exists($file) -or (Test-Path -LiteralPath $parts) -contains $false))) {
    $official = "https://github.com/git-for-windows/git/releases/download/$tag/$name"
    Write-Output '正在下载 Git，可能要几分钟。'
    # 上次关掉窗口后，它可能还在后台解，占着安装包。等它停下来再往下走
    Get-Process ([IO.Path]::GetFileNameWithoutExtension($file)) -ErrorAction SilentlyContinue | Wait-Process
    # 每个地址试三次。太慢或断开就换下一个，接着已下载的部分
    foreach ($url in @("https://registry.npmmirror.com/-/binary/git-for-windows/$tag/$name", "https://gh-proxy.com/$official", $official) * 3) {
        $http = & "$env:SystemRoot\System32\curl.exe" -q -fsL --ssl-no-revoke --proto '=https' -C - --connect-timeout 20 --speed-time 30 --speed-limit 8192 -w '%{http_code}' -o $file $url
        $rc = $LASTEXITCODE
        if ($rc -eq 23) { Write-Output '主力电脑存不下 Git。请清理出一些磁盘空间，再对 Codex 说“重试安装”。'; exit 1 }
        $exists = [IO.File]::Exists($file)
        if ($exists -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $sha) { $ready = $true; break }
        # 只是断线就留着接着下。下完了却不对，或服务器不支持接着下，就从头来
        if ($exists -and ($rc -in 0, 33, 36 -or $http -eq '416')) { Remove-Item -LiteralPath $file }
    }
    if (!$ready) { Write-Output 'Git 没能完整下载。请检查主力电脑的网络，再对 Codex 说“重试安装”。'; exit 1 }
    Write-Output '正在安装 Git，要一分钟左右。'
    $process = Start-Process $file -ArgumentList "-y -o`"$dir`"" -WindowStyle Hidden -Wait -PassThru
    # 没装成就把包留着，下次从这里接着来
    if ($process.ExitCode -ne 0 -or (Test-Path -LiteralPath $parts) -contains $false) {
        Write-Output 'Git 没能装上，多半是磁盘满了。请清理出 1 GB 空间，再对 Codex 说“重试安装”。还是不行，就从 https://git-scm.com/download/win 下载安装，保留默认选项，再说一次。'
        exit 1
    }
    # Orca 从这里找 Git。改完要通知系统，新打开的程序才看得到，顺手清一个不存在的变量就会通知
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    $path = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    if ("$path;" -notlike "*$dir\cmd;*") { $key.SetValue('Path', "$($path.TrimEnd(';'));$dir\cmd".TrimStart(';'), 'ExpandString') }
    [Environment]::SetEnvironmentVariable('HIVE_NONE', $null, 'User')
    Remove-Item -LiteralPath $file
    $bash = $parts[0]
}
# Git Bash 有时把个人文件夹认到别处，例如公司的网络盘。Codex 只认系统的那个，要和它一致
$env:HOME = $env:USERPROFILE
& $bash "$PSScriptRoot/install.sh".Replace('\', '/')
exit $LASTEXITCODE
