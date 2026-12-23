# shellcheck shell=bash disable=SC2154,SC2034
# 在 GitHub 的临时 Windows 上，替 orca.sh 和 pair.sh 做点窗口、按键这些 Mac 上另有办法的事。
app="$LOCALAPPDATA\\Programs\\orca\\Orca.exe"
export ORCA_CLI_COMMAND="$LOCALAPPDATA\\Programs\\orca\\resources\\bin\\orca.exe"
export PYTHONUTF8=1
# Git 的 Bash 会把像路径的参数改写。给 Windows 程序传 /开关 或原样文字时要关掉。
raw() { MSYS2_ARG_CONV_EXCL='*' "$@"; }
orca() { raw "$ORCA_CLI_COMMAND" "$@"; }
ui() { raw "$node" "$here/orca-ui.mjs" "$@"; }
ps() {
    raw powershell.exe -NoProfile -STA -EncodedCommand "$(printf '%s\n%s' '$ProgressPreference="SilentlyContinue"; [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)' "$1" |
        iconv -f UTF-8 -t UTF-16LE | base64 -w0)" 2>>"$out/ps.log" | tr -d '\r'
}
field() { "$python" -I -X utf8 -c "import json,sys; r=json.load(sys.stdin)['result']; print($1)" | tr -d '\r'; }
# 替用户点弹窗里的按钮。给了第二个参数，就先填进输入框。
click() {
    [ "$(ps "Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
        Add-Type -Name User -Namespace Win -MemberDefinition '[DllImport(\"user32.dll\", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, string l);
            [DllImport(\"user32.dll\")] public static extern bool SetCursorPos(int x, int y); [DllImport(\"user32.dll\")] public static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);'
        \$any = [Windows.Automation.Condition]::TrueCondition
        for (\$i = 0; \$i -lt 40; \$i++) {
            foreach (\$w in [Windows.Automation.AutomationElement]::RootElement.FindAll('Children', \$any)) {
                if (\$w.Current.ClassName -notlike 'WindowsForms*') { continue }
                \$all = @(\$w.FindAll('Descendants', \$any) | ForEach-Object Current)
                \$b = \$all | Where-Object { \$_.Name -eq '$1' -and \$_.ClassName -like '*.BUTTON.*' }; if (!\$b) { continue }
                if ('${2:-}') { \$e = \$all | Where-Object ClassName -like '*.EDIT.*'; [Win.User]::SendMessage([IntPtr]\$e.NativeWindowHandle, 12, 0, '${2:-}') | Out-Null }
                # 用鼠标点，弹窗被挡住就点不到，和真人一样
                \$r = \$b.BoundingRectangle; [Win.User]::SetCursorPos(\$r.X + \$r.Width / 2, \$r.Y + \$r.Height / 2) | Out-Null; Start-Sleep -Milliseconds 300
                [Win.User]::mouse_event(2, 0, 0, 0, 0); [Win.User]::mouse_event(4, 0, 0, 0, 0); 'ok'; exit
            }
            Start-Sleep 1
        }")" = ok ] || { echo "没等到弹窗里的「$1」"; ps 'Get-Process powershell | Where-Object { $_.MainWindowTitle } | Stop-Process'; return 1; }
}
keys() { ps "Add-Type -AssemblyName System.Windows.Forms; [Windows.Forms.SendKeys]::SendWait('$1')"; sleep 1; }
command_key() { keys "^$1"; }
return_key() { keys '{ENTER}'; }
clip() { ps "Set-Clipboard -Value ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$(base64 -w0)')))"; }
# 登录时打开的浏览器没人关，第一次运行的欢迎窗口会盖住 Orca。临时电脑自己的黑窗口也会盖住它，缩到任务栏。
# 别的窗口不能动：带着手填的小窗口要一直浮在 Orca 上面。
front_orca() { raw taskkill.exe /F /T /IM msedge.exe >/dev/null 2>&1; ps "Add-Type -Name Front -Namespace Win -MemberDefinition '[DllImport(\"user32.dll\")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport(\"user32.dll\")] public static extern bool ShowWindow(IntPtr h, int n); [DllImport(\"user32.dll\")] public static extern void keybd_event(byte k, byte s, uint f, IntPtr e);
        [DllImport(\"user32.dll\")] public static extern bool SetCursorPos(int x, int y); [DllImport(\"user32.dll\")] public static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);'
    \$all = Get-Process | Where-Object { \$_.MainWindowHandle -ne 0 }
    \$all | Where-Object Name -eq WindowsTerminal | ForEach-Object { [Win.Front]::ShowWindow(\$_.MainWindowHandle, 6) | Out-Null }
    \$h = (\$all | Where-Object Name -eq Orca | Select-Object -First 1).MainWindowHandle
    # 系统不让后台程序抢到最前面，先按一下 Alt 就可以
    [Win.Front]::keybd_event(18, 0, 0, 0); [Win.Front]::keybd_event(18, 0, 2, 0); [Win.Front]::SetForegroundWindow(\$h) | Out-Null
    # 要按关标签这类快捷键时，再像真人那样点一下右边空白处
    if ('${1:-}') { Start-Sleep -Milliseconds 300; [Win.Front]::SetCursorPos(900, 560) | Out-Null; [Win.Front]::mouse_event(2, 0, 0, 0, 0); [Win.Front]::mouse_event(4, 0, 0, 0, 0) }" >/dev/null; sleep 1; }
open_orca() { ps "Start-Process '$app' -ArgumentList '--remote-debugging-port=9222', '--remote-allow-origins=*'" || fail "打不开 Orca"; }
# 临时 Windows 是英文的，Orca 跟着显示英文。在欢迎页换成中文，好和说明书里写的名称核对。
orca_chinese() {
    local i
    for ((i=0; i<20; i++)); do ! press Language || break; sleep 1; done
    sleep 1; press 中文简体 'span, div, button' && sleep 1 && { press 继续 || press Continue; } || { ui shot 选语言; cat "$out/ui.log"; fail "换不成中文"; }
    sleep 1
}
quit_orca() { raw taskkill.exe /F /T /IM Orca.exe >/dev/null 2>&1; sleep 2; }
codex_file() { find "$(cygpath "$APPDATA")/orca/agent-runtimes" -path '*/bin/codex.exe' -type f 2>/dev/null | head -1; }
shot() { ps "Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    \$b = [Windows.Forms.Screen]::PrimaryScreen.Bounds; \$i = New-Object Drawing.Bitmap(\$b.Width, \$b.Height)
    [Drawing.Graphics]::FromImage(\$i).CopyFromScreen(0, 0, 0, 0, \$i.Size); \$i.Save('$out/shots/$1.png')"; }
