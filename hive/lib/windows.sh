# shellcheck shell=bash
# 只在 Windows 上加载，排在其他模块后面，用同名函数换掉 Mac 专用的部分。
# 用的都是 Git 自带的 Bash 工具和系统自带的 PowerShell。

hive_ui_language() { /usr/bin/locale.exe -u 2>/dev/null; }

# 运行一段 PowerShell。编码后再传，中文和引号都不会变样。
_win_ps() {
    local code
    code=$(printf '%s\n' '$ProgressPreference="SilentlyContinue"; [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)' "$1" |
        iconv -f UTF-8 -t UTF-16LE | base64 -w0) || return 1
    MSYS2_ARG_CONV_EXCL='*' powershell.exe -NoProfile -STA -EncodedCommand "$code" 2>>"${HIVE_WIN_LOG:-/dev/null}"
}

# 把任意文字写成 PowerShell 的原样字符串。
_win_text() { printf "@'\n%s\n'@" "$1"; }

# Git 自带的 shasum 不在默认的查找位置里，有时会找到别的软件带的那份，把二进制文件算错。
shasum() { sha256sum "${@:3}"; }

hive_size() { stat -c %s "$1"; }

# 给 Orca 和 PowerShell 用的路径
hive_native_path() { cygpath -w "$1"; }

json_get() {
    # Git 自带的 Perl 就能读 JSON，比每次开 PowerShell 快得多。取不到时和 plutil 一样算失败。
    perl -MJSON::PP -e '
        my ($file, $path) = @ARGV;
        my $in = \*STDIN;
        $file eq "-" or open($in, "<", $file) or exit 1;
        local $/; my $value = eval { decode_json(<$in>) }; exit 1 if $@;
        for my $key (split /\./, $path) {
            if (ref $value eq "HASH") { exit 1 unless exists $value->{$key}; $value = $value->{$key} }
            elsif (ref $value eq "ARRAY") { exit 1 unless $key =~ /^\d+$/ && $key < @$value; $value = $value->[$key] }
            else { exit 1 }
        }
        exit 1 unless defined $value;
        binmode STDOUT, ":utf8";
        if (ref $value eq "HASH") { print "$_\n" for sort keys %$value }
        elsif (ref $value eq "ARRAY") { print scalar(@$value), "\n" }
        elsif (JSON::PP::is_bool($value)) { print $value ? "true\n" : "false\n" }
        else { print "$value\n" }' "$1" "$2" 2>/dev/null
}

tailscale_cli() {
    local file
    file="$(cygpath "$PROGRAMFILES")/Tailscale/tailscale.exe"
    [ -x "$file" ] || die "找不到 Tailscale，请先安装并登录。"
    printf '%s\n' "$file"
}

hive_copy() {
    [ "$(_win_ps "\$t = $(_win_text "$1")
        Set-Clipboard -Value \$t
        if ((Get-Clipboard -Raw) -ceq \$t) { 'ok' }" | tr -d '\r')" = ok ]
}

# 一直浮在最上面的小窗口。第四项有字，就多一个不显示内容的输入格。beside 和 until 见 common.sh。
_win_window() {
    _win_ps "Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        [Windows.Forms.Application]::EnableVisualStyles()
        \$f = New-Object Windows.Forms.Form -Property @{ Text = $(_win_text "$1"); TopMost = \$true; AutoSize = \$true
            AutoSizeMode = 'GrowAndShrink'; StartPosition = 'CenterScreen'; FormBorderStyle = 'FixedDialog'; MaximizeBox = \$false; MinimizeBox = \$false
            BackColor = 'White'; Font = New-Object Drawing.Font('$(hive_text 'Microsoft YaHei UI' 'Segoe UI')', 11) }
        \$p = New-Object Windows.Forms.FlowLayoutPanel -Property @{ FlowDirection = 'TopDown'; AutoSize = \$true; WrapContents = \$false
            Padding = New-Object Windows.Forms.Padding(16) }
        \$p.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = $(_win_text "$3"); AutoSize = \$true; UseMnemonic = \$false
            MaximumSize = New-Object Drawing.Size(500, 0); Margin = New-Object Windows.Forms.Padding(3, 3, 3, 16) }))
        \$b = New-Object Windows.Forms.TextBox -Property @{ Width = 480; UseSystemPasswordChar = \$true }
        if ('${4:-}') { \$p.Controls.Add(\$b) }
        \$r = New-Object Windows.Forms.FlowLayoutPanel -Property @{ AutoSize = \$true; Anchor = 'Right'; FlowDirection = 'LeftToRight' }
        \$no = New-Object Windows.Forms.Button -Property @{ Text = $(_win_text "$(hive_text 取消 Cancel)"); AutoSize = \$true; DialogResult = 'Cancel' }
        \$ok = New-Object Windows.Forms.Button -Property @{ Text = $(_win_text "$2"); AutoSize = \$true; DialogResult = 'OK' }
        \$r.Controls.AddRange(@(\$no, \$ok)); \$p.Controls.Add(\$r); \$f.Controls.Add(\$p)
        \$f.CancelButton = \$no
        if ('${beside:-}') { \$f.Add_Load({ \$a = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
            \$f.Location = New-Object Drawing.Point((\$a.Right - \$f.Width - 16), (\$a.Top + 16)) }) } else { \$f.AcceptButton = \$ok }
        \$f.Add_Shown({ \$f.Activate(); if ('${4:-}') { \$b.Focus() } elseif ('${beside:-}') { \$f.ActiveControl = \$null } else { \$ok.Focus() } })
        \$until = $(_win_text "${until:+$(cygpath -w "${until:-.}")}")
        if (\$until) { \$u = New-Object Windows.Forms.Timer -Property @{ Interval = 200 }; \$u.Add_Tick({ if ([IO.File]::Exists(\$until)) { \$f.Close() } }); \$u.Start() }
        if (\$f.ShowDialog() -eq 'OK') { 'ok' + \$b.Text } else { 'no' }" | tr -d '\r'
}

hive_dialog() {
    case $(_win_window "$1" "$2" "$3") in ok) return 0 ;; no) return 1 ;; *) return 2 ;; esac
}

hive_ask_secret() {
    local reply
    reply=$(_win_window HiveLAN "$(hive_text 确定 OK)" "$1" yes)
    case $reply in ok*) printf '%s\n' "${reply#ok}" ;; no) return 1 ;; *) return 2 ;; esac
}

hive_open_url() { _win_ps "Start-Process $(_win_text "$1")"; }
# 不写 explorer.exe，窗口会开在别的窗口后面，只有任务栏闪一下
hive_open_folder() { _win_ps "Start-Process -ErrorAction Stop explorer.exe $(_win_text "\"$(cygpath -w "$1")\"")"; }

# 后台继续跑一段 Bash。SSH 断开时系统会结束它名下的所有程序，要请系统另外启动才留得住。
hive_detach() {
    local code
    # shellcheck disable=SC2016 # 到那边再展开
    code=$(printf 'HOME=$(cygpath "$USERPROFILE")\n%s' "$1" | base64 -w0)
    [ "$(_win_ps "\$s = ([wmiclass]'Win32_ProcessStartup').CreateInstance(); \$s.ShowWindow = 0
        ([wmiclass]'Win32_Process').Create($(_win_text "\"$(cygpath -w /)\\bin\\bash.exe\" -c \"source <(echo $code|base64 -d)\""), \$env:USERPROFILE, \$s).ReturnValue" |
        tr -d '\r')" = 0 ]
}

orca_resources() {
    local dir
    for dir in "$LOCALAPPDATA/Programs/orca" "$PROGRAMFILES/Orca"; do
        dir=$(cygpath "$dir")
        [ ! -f "$dir/Orca.exe" ] || { printf '%s/resources\n' "$dir"; return 0; }
    done
    warn '主力电脑上找不到 Orca。请从 onorca.dev 安装 Windows 版，打开后在本机聊天里继续。'
    return 1
}

# 工蜂端。Windows 建软链接要特殊权限，改成把版本文件夹写进当前账号的 PATH。
_win_codex_bin() { printf '%s\n' "$(hive_home)/opt/codex/$1/bin"; }

# 只动自己写的那一项，别的原样留着，包括里面没展开的变量。
_win_path() {
    _win_ps "\$k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', \$true)
        \$old = [string]\$k.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
        \$list = @(\$old -split ';' | Where-Object { \$_ -and \$_ -notlike '*\\.hive\\opt\\codex\\*' })
        \$add = $(_win_text "$1"); if (\$add) { \$list = @(\$add) + \$list }
        \$k.SetValue('Path', (\$list -join ';'), 'ExpandString'); 'ok'" | grep -q '^ok'
}

worker_codex_path() {
    # shellcheck disable=SC2034 # asset 会一起填好这些
    local target sha version n node_sha label urls
    asset codex-win-x86_64 && _win_codex_bin "$version"
}

# 装在自己的文件夹里，不会和本人装的 Codex 抢位置。
worker_codex_own() { :; }

worker_codex_ready() (
    local target sha version dir
    asset "$1" || return 1
    dir=${2:-$(hive_home)/opt/codex/$version}
    [ -f "$dir/bin/codex.exe" ] && [ -f "$dir/bin/codex-code-mode-host.exe" ] && [ -f "$dir/codex-path/rg.exe" ] &&
        [ "$(cat "$dir/.sha256" 2>/dev/null)" = "$sha" ] &&
        [ "$(json_get "$dir/codex-package.json" target)" = "$target" ] &&
        [ "$(json_get "$dir/codex-package.json" version)" = "$version" ] &&
        [ "$("$dir/bin/codex.exe" --version | tr -d '\r')" = "codex-cli $version" ] || return 1
    # 新登录的窗口都从这里读 PATH
    [ "$#" = 2 ] || _win_ps "[Environment]::GetEnvironmentVariable('Path', 'User')" | grep -Fq "opt\\codex\\$version\\bin"
)

worker_codex_install() (
    local root target sha version tmp dir
    root="$(hive_home)/opt/codex"
    asset "$1" || return 1
    mkdir -p "$root" && tmp=$(mktemp -d "$root/.install.XXXXXXXX") || return 1
    hive_on_exit rm -rf "$tmp"
    dir="$tmp/package/vendor/$target"
    tar -xzf "$2" -C "$tmp" "package/vendor/$target" || _disk_full 工蜂
    echo "$sha" >"$dir/.sha256" && worker_codex_ready "$1" "$dir" || die "工蜂上的 Codex 没通过检查。"
    if [ -d "$root/$version" ]; then mv "$root/$version" "$tmp/previous" || die "工蜂上的 Codex 正在用，请等它做完再试。"; fi
    mv "$dir" "$root/$version" && _win_path "$(cygpath -w "$(_win_codex_bin "$version")")" && worker_codex_ready "$1"
)
