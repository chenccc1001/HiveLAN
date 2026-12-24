# shellcheck shell=bash
# 供 bin/hive 和各模块共用。加载时只定义函数。
say()  { printf '%s\n' "$*"; }
warn() { printf '提示：%s\n' "$*" >&2; }
die()  { printf '出错了：%s\n' "$*" >&2; exit 1; }

# Windows 上用 Git 自带的 Bash 跑同一份程序，不同的地方在 windows.sh 里另外定义。
# 新旧两版 Git 报的系统名不同，两个都要认。
hive_on_windows() { [[ ${OSTYPE:-} = msys* || ${OSTYPE:-} = cygwin* ]]; }

hive_ui_language() {
    local languages first pattern='^[[:space:]]*"?([A-Za-z][[:alnum:]_-]*)"?[[:space:],]*$'
    languages=$(defaults read -g AppleLanguages 2>/dev/null) || return 1
    first=${languages#*$'\n'}
    first=${first%%$'\n'*}
    [[ $first =~ $pattern ]] && printf '%s\n' "${BASH_REMATCH[1]}"
}

hive_text() {
    local language=${HIVE_LANG:-}
    case $language in
        zh|en) ;;
        *) language=$(hive_ui_language) || language='' ;;
    esac
    case $language in
        ''|zh*) printf '%s\n' "$1" ;;
        *) printf '%s\n' "${2-$1}" ;;
    esac
}

hive_home() { printf '%s\n' "${HIVE_HOME:-$HOME/.hive}"; }

# Bash 3.2 异常退出时可能先释放局部变量，注册时就逐个转义并固定参数。
hive_on_exit() {
    local cleanup
    printf -v cleanup '%q ' "$@" || return 1
    # shellcheck disable=SC2064
    trap "$cleanup" EXIT
}

# 蜂王和工蜂共用。先在同一卷解包，确认新入口能加载完整模块，再切换。
hive_stage() (
    umask 077
    cd "$1" || exit 1
    [ ! -L lib ] && [ ! -L bin ] && [ ! -d bin/hive ] && [ ! -d VERSION ] || exit 1
    local stage expected reported file
    stage=$(mktemp -d .upgrade.XXXXXXXX) || exit 1
    hive_on_exit find "$stage" -depth -delete
    tar -xf - -C "$stage" && [ -s "$stage/VERSION" ] &&
        chmod 600 "$stage/VERSION" && chmod 700 "$stage/bin/hive" "$stage/lib" "$stage"/lib/*.sh &&
        "$stage/bin/hive" help >/dev/null && mkdir -p bin || exit 1

    expected=$(cat "$stage/VERSION") && [ "$expected" = "${2:-$expected}" ] || exit 1
    for file in bin/hive VERSION; do
        [ ! -e "$file" ] || cp -p "$file" "$stage/old-${file##*/}" || exit 1
    done
    if [ -d lib ] && [[ ${OSTYPE:-} = msys* || ${OSTYPE:-} = cygwin* ]]; then
        mv lib "$stage/old-lib" || exit 1
        mv "$stage/lib" lib || { mv "$stage/old-lib" lib; exit 1; }
    elif [ -d lib ]; then
        # macOS 的 mv 不能覆盖非空目录。用系统自带的脚本桥调用 RENAME_SWAP，
        # 旧目录留到新入口和版本都回读成功为止。
        /usr/bin/osascript -l JavaScript -e '
            function run(args) {
                ObjC.bindFunction("renamex_np", ["int", ["char *", "char *", "unsigned int"]])
                if ($.renamex_np(args[0], "lib", 2) !== 0) throw Error("无法交换模块目录")
            }' "$stage/lib" || exit 1
    else
        [ ! -e lib ] && mv "$stage/lib" lib || exit 1
    fi
    if mv -f "$stage/bin/hive" bin/hive && mv -f "$stage/VERSION" VERSION &&
        reported=$(cat VERSION) && [ "$reported" = "$expected" ] && bin/hive help >/dev/null; then
        [ "$#" -lt 2 ] || printf '%s\n' "$reported"
        return 0
    fi

    # 切换后检查失败。恢复期间如磁盘再次出错，保留暂存区供恢复。
    trap - EXIT
    mv lib "$stage/failed" || exit 1
    [ ! -d "$stage/old-lib" ] || mv "$stage/old-lib" lib || exit 1
    [ ! -d "$stage/lib" ] || mv "$stage/lib" lib || exit 1
    for file in bin/hive VERSION; do
        if [ -f "$stage/old-${file##*/}" ]; then
            mv -f "$stage/old-${file##*/}" "$file" || exit 1
        else
            rm -f "$file" || exit 1
        fi
    done
    find "$stage" -depth -delete
    exit 1
)

hive_alive() {
    [[ $1 =~ ^[1-9][0-9]*$ ]] && kill -0 "$1" 2>/dev/null
}

# 旧版 macOS 没有可用的 lockf。用目录互斥，文件名记录持有者的 PID。
# 回收时只删看到的旧 PID，避免两个进程同时回收时删掉新锁。
hive_lock() {
    local lock=$1 marker
    if ! mkdir "$lock" 2>/dev/null; then
        [ -d "$lock" ] || return 1
        for marker in "$lock"/[0-9]*; do
            if [ -f "$marker" ]; then
                hive_alive "${marker##*/}" && return 1
                rm "$marker" 2>/dev/null || return 1
            else
                # 刚建好目录时可能还没写入 PID。只回收此前异常退出留下的空目录。
                [ -n "$(find "$lock" -type d -mmin +1 -print 2>/dev/null)" ] || return 1
            fi
        done
        rmdir "$lock" 2>/dev/null && mkdir "$lock" 2>/dev/null || return 1
    fi
    : >"$lock/$$" || return 1
}

hive_unlock() {
    # 锁已交给后台进程时，前台退出不再清理。
    [ -f "$1/$$" ] || return 0
    rm "$1/$$" 2>/dev/null && rmdir "$1" 2>/dev/null
}

load_config() {
    local file
    file="$(hive_home)/config"
    [ -f "$file" ] || die '请先告诉我“设置主力电脑”。'
    # 本机生成的配置文件，仓库中没有固定路径。
    # shellcheck source=/dev/null
    source "$file" || die "读取蜂王配置失败，请检查 config。"
}

valid_name() {
    local LC_ALL=C
    case ${1:-} in
        ''|-*|*[!a-z0-9-]*) return 1 ;;
    esac
    [ "${#1}" -le 16 ]
}

worker_conf() {
    local file
    valid_name "${1:-}" || die '工蜂名不正确，请告诉我“查看工蜂”。'
    file="$(hive_home)/workers/$1.conf"
    [ -f "$file" ] || die "找不到工蜂 $1，请告诉我"'“再接入一台电脑”。'
    # 本机生成的配置文件，仓库中没有固定路径。
    # shellcheck source=/dev/null
    source "$file" || die "读取工蜂 $1 的配置失败。"
}

# 工蜂是不是 Windows。刚找到设备时就会记下来，连接时要用。
worker_is_windows() { grep -Fqx OS=windows "$(hive_home)/workers/$1.conf" 2>/dev/null; }

hive_size() { /usr/bin/stat -f %z "$1"; }

# 交给 Orca 的路径。Windows 上要换成 C:\ 开头的写法。
hive_native_path() { printf '%s\n' "$1"; }
hive_absolute() { [[ $1 = /* || $1 =~ ^[A-Za-z]:\\ ]]; }

# 弹出带两个按钮的小窗口。点了指定的按钮才成功，点取消返回 1，窗口没能打开返回 2。
# 第四项是中间多出来的一个按钮，点它返回 3。只有 Mac 对 Mac 发邀请时用得到。
# 设了 beside 就靠右上角，浮在最上面，不挡 Orca 中间的内容。until 是个文件，它一出现窗口就自己关掉。
hive_dialog() {
    local button cancel
    cancel=$(hive_text 取消 Cancel)
    if [ -n "${beside:-}" ]; then
        button=$(osascript -l JavaScript -e '
            ObjC.import("Cocoa")
            var until, app = $.NSApplication.sharedApplication
            ObjC.registerSubclass({ name: "HiveWatch", methods: {
                "press:": { types: ["void", ["id"]], implementation: button => app.stopModalWithCode(button.tag) },
                "look:": { types: ["void", ["id"]], implementation: () => {
                    if (!$.NSFileManager.defaultManager.fileExistsAtPath(until)) return
                    app.stopModalWithCode(0)
                    // 没人动鼠标和键盘时，要补一个空事件，窗口才会马上关掉
                    app.postEventAtStart($.NSEvent.otherEventWithTypeLocationModifierFlagsTimestampWindowNumberContextSubtypeData1Data2(
                        15, $.NSMakePoint(0, 0), 0, 0, 0, $(), 0, 0, 0), true)
                } }
            } })
            function run([title, ok, text, file, cancel]) {
                until = file
                app.setActivationPolicy(1)
                // 少了这一句，读屏软件看不见这个窗口
                app.finishLaunching
                // 不用系统的 NSAlert：它要先等图标服务，刚开机时能等上二十秒，步骤也只能居中
                const win = $.NSPanel.alloc.initWithContentRectStyleMaskBackingDefer($.NSMakeRect(0, 0, 340, 0), 32769, 2, false)
                const watch = $.HiveWatch.alloc.init, area = $.NSScreen.mainScreen.visibleFrame
                const add = (view, x, y, size) => {
                    view.frame = $.NSMakeRect(x, y, size.width, size.height)
                    win.contentView.addSubview(view)
                }
                let right = 320, top = 0
                for (const [words, code] of [[ok, 1000], [cancel, 0]]) {
                    const button = $.NSButton.buttonWithTitleTargetAction(words, watch, "press:"), size = button.fittingSize
                    button.tag = code
                    add(button, right -= size.width, 20, size)
                    right -= 8
                    top = size.height + 36
                }
                for (const [words, font] of [[text, $.NSFont.systemFontOfSize(13)], [title, $.NSFont.boldSystemFontOfSize(15)]]) {
                    const label = $.NSTextField.wrappingLabelWithString(words)
                    label.font = font
                    label.selectable = false
                    const height = label.sizeThatFits($.NSMakeSize(300, 1000)).height
                    add(label, 20, top, $.NSMakeSize(300, height))
                    top += height + 12
                }
                win.setContentSize($.NSMakeSize(340, top + 8))
                win.title = title
                win.titleVisibility = 1
                win.titlebarAppearsTransparent = true
                win.movableByWindowBackground = true
                win.level = 8
                win.hidesOnDeactivate = false
                win.setFrameTopLeftPoint($.NSMakePoint(area.origin.x + area.size.width - 356, area.origin.y + area.size.height - 16))
                win.orderFrontRegardless
                app.activateIgnoringOtherApps(true)
                const timer = $.NSTimer.timerWithTimeIntervalTargetSelectorUserInfoRepeats(0.2, watch, "look:", $(), true)
                $.NSRunLoop.currentRunLoop.addTimerForMode(timer, $.NSModalPanelRunLoopMode)
                return app.runModalForWindow(win) == 1000 ? ok : ""
            }' "$1" "$2" "$3" "${until:-}" "$cancel" 2>/dev/null) || return 2
    else
        # 中文的 Mac 把“取消”当成系统自己的取消，点了只报 -128，不给出按钮的名字。
        # AppleScript 里 yes 和 no 是保留字，变量不能叫这两个名字
        button=$(osascript -e 'on run argv' -e 'set {heading, okName, body, noName} to items 1 thru 4 of argv' -e 'set choices to {noName, okName}' \
            -e 'if (count argv) > 4 then set choices to {noName, item 5 of argv, okName}' -e 'try' \
            -e 'return button returned of (display dialog body with title heading buttons choices default button okName cancel button noName giving up after 86400)' \
            -e 'on error number -128' -e 'return noName' -e 'end try' -e 'end run' "$1" "$2" "$3" "$cancel" ${4+"$4"} 2>/dev/null) || return 2
    fi
    [ "$button" != "$2" ] || return 0
    [ -z "${4:-}" ] || [ "$button" != "$4" ] || return 3
    return 1
}

# 用不显示内容的格子请用户粘贴。点取消返回 1，窗口没能打开返回 2。
hive_ask_secret() {
    local reply rc
    reply=$(osascript -e 'on run argv' -e 'text returned of (display dialog (item 1 of argv) default answer "" with hidden answer buttons {item 2 of argv, item 3 of argv} default button 2 cancel button 1)' \
        -e 'end run' "$1" "$(hive_text 取消 Cancel)" "$(hive_text 好 OK)" 2>&1)
    rc=$?
    [ "$rc" != 0 ] || { printf '%s\n' "$reply"; return 0; }
    if grep -Eq '[(]-128[)]|^-128$' <<<"$reply"; then return 1; fi
    return 2
}

hive_open_url() { open "$1" >/dev/null 2>&1; }
hive_open_folder() { hive_open_url "$1"; }

shell_quote() {
    local escaped
    escaped=${1//\'/\'\\\'\'}
    printf "'%s'" "$escaped"
}

# 没设语言时，pbcopy 遇到中文会存成空的，却照样报成功。指定编码，再读回来核对。
hive_copy() (
    export LC_ALL=en_US.UTF-8
    printf '%s' "$1" | pbcopy 2>/dev/null && [ "$(pbpaste 2>/dev/null)" = "$1" ]
)

# 探测时限制单次外部命令的用时，防止已建立的连接不回话。
hive_before() {
    local deadline=$1 pid delay=0.1
    shift
    (( SECONDS < deadline )) || return 124
    "$@" </dev/null &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        if (( SECONDS >= deadline )); then
            kill -KILL "$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            return 124
        fi
        command sleep "$delay"
        delay=1
    done
    wait "$pid"
}

# 设了 forward，发到本机这个端口的网页请求就转给工蜂上的同一个端口。
hive_ssh_stdin() {
    local deadline=${3:-}
    valid_name "$1" || die "工蜂名不正确。"
    if [ -n "${HIVE_SSH_SHIM:-}" ]; then
        set -- "$HIVE_SSH_SHIM" "$1" "$2"
    else
        ! worker_is_windows "$1" || set -- "$1" "$(hive_windows_command "$2")"
        set -- ssh -E "$(hive_home)/connection.log" -T -F "$(hive_home)/ssh_config" -o BatchMode=yes \
            ${forward:+-o ExitOnForwardFailure=yes -L "127.0.0.1:$forward:127.0.0.1:$forward"} "hive-$1" -- "$2"
    fi
    if [ -n "$deadline" ]; then
        hive_before "$deadline" "$@"
    else
        "$@"
    fi
}

hive_ssh() {
    hive_ssh_stdin "$@" </dev/null
}

# Windows 的 SSH 默认交给 cmd，会拆开引号和中文。整段脚本编码成一行，再交给那边的 Git Bash。
# 标准输入留给要传的文件，不能拿来传脚本。
hive_windows_command() {
    local code
    # 有人给 Git 另设过个人文件夹。Codex 和加入时写的文件都在系统的那个里，要和它们一致
    # shellcheck disable=SC2016 # 到那边再展开
    code=$(printf 'HOME=$(cygpath "$USERPROFILE")\n%s' "$1" | base64 | tr -d '\r\n')
    # cmd 一行最多 8191 个字符
    (( ${#code} < 7900 )) || die "发给工蜂的命令太长。"
    printf '"%%ProgramFiles%%\\Git\\bin\\bash.exe" -c "source <(echo %s|base64 -d)"' "$code"
}

remote_hive() {
    local name=$1 arg cmd=\~'/.hive/bin/hive _worker'
    shift
    for arg in "$@"; do
        cmd="$cmd $(shell_quote "$arg")"
    done
    hive_ssh_stdin "$name" "$cmd"
}

json_get() {
    # 字典返回每行一个键，数组返回元素数。部分系统的 plutil 把错误写到 stdout。
    local value
    value=$(plutil -extract "$2" raw -o - "$1" 2>/dev/null) || return 1
    printf '%s\n' "$value"
}

tailscale_cli() {
    local app=/Applications/Tailscale.app/Contents/MacOS/Tailscale
    command -v tailscale 2>/dev/null && return 0
    [ -x "$app" ] || die "找不到 Tailscale，请先安装并登录。"
    printf '%s\n' "$app"
}

now_iso() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }
