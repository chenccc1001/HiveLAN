# shellcheck shell=bash disable=SC2154
# 在 GitHub 的临时 Mac 上用。Windows 上的同名函数在 win.sh。
ui() { "$node" "$here/orca-ui.mjs" "$@"; }
orca() { "$ORCA_CLI_COMMAND" "$@"; }
field() { "$python" -I -c "import json,sys; r=json.load(sys.stdin)['result']; print($1)"; }
clip() { pbcopy; }
command_key() { osascript -e "tell application \"System Events\" to keystroke \"$1\" using command down"; }
return_key() { osascript -e 'tell application "System Events" to key code 36'; }
shot() { screencapture -x "$out/shots/$1.png"; }
front_orca() { open "$app"; sleep 1; }
# 像用户那样打开应用，避免 Orca 沿用自动检查的权限。
open_orca() { open "$app" --args --remote-debugging-port=9222 '--remote-allow-origins=*' || fail "打不开 Orca"; }
quit_orca() { pkill -U "$UID" -x Orca; while pgrep -U "$UID" -x Orca >/dev/null; do sleep 1; done; }
codex_file() { find "$HOME/Library/Application Support/orca/agent-runtimes" -path '*/bin/codex' -type f 2>/dev/null | head -1; }

# 等旁边那个小窗口出来，而且在 Orca 前面。从前往后数，菜单栏里的图标不算。
beside() {
    local i
    for ((i=0; i<30; i++)); do
        [ "$(osascript -l JavaScript -e 'ObjC.import("CoreGraphics")
            ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(17, 0)))
                .filter(item => item.kCGWindowLayer < 20).map(item => item.kCGWindowOwnerName)
                .find(name => ["Orca", "osascript"].includes(name))')" != osascript ] || return 0
        sleep 1
    done
    return 1
}

# 替用户点弹窗里的按钮。给了第二个参数，就先填进输入框。
click() {
    local fill='' han='' i
    [ -z "${2:-}" ] || fill="set value of text field 1 of window 1 to \"$2\""
    # 英文搭配里，弹窗上一个中文字都不该有
    [ "${REAL_LANG:-}" != en ] || han='if (count static texts of window 1) = 0 then error "读不到弹窗里的字"
        get {name of window 1, value of static texts of window 1, name of buttons of window 1}
        set said to result as text
        repeat with c in said
            if id of c > 19967 and id of c < 40960 then error "弹窗里还有中文：" & said
        end repeat'
    for ((i=0; i<30; i++)); do
        ! osascript -e 'tell application "System Events"' -e 'tell (first process whose name is "osascript")' \
            -e "$han" -e "$fill" -e "click button \"$1\" of window 1" -e 'end tell' -e 'end tell' >/dev/null 2>"$out/click.log" || return 0
        sleep 1
    done
    echo "没等到弹窗里的「$1」：$(cat "$out/click.log")"
    pkill -x osascript
    return 1
}
