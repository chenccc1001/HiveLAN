# shellcheck shell=bash disable=SC2154
# 在 GitHub 的临时 Mac 上用。Windows 上的同名函数在 win.sh。
# 替用户点弹窗里的按钮。给了第二个参数，就先填进输入框。
click() {
    local fill='' i
    [ -z "${2:-}" ] || fill="set value of text field 1 of window 1 to \"$2\""
    for ((i=0; i<30; i++)); do
        ! osascript -e 'tell application "System Events"' -e 'tell (first process whose name is "osascript")' \
            -e "$fill" -e "click button \"$1\" of window 1" -e 'end tell' -e 'end tell' >/dev/null 2>"$out/click.log" || return 0
        sleep 1
    done
    echo "没等到弹窗里的「$1」：$(cat "$out/click.log")"
    pkill -f 'display dialog'
    return 1
}
