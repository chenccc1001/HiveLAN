# shellcheck shell=bash
# 蜂王只读 Orca 自带的清单，不执行其中的脚本。字段供 depot.sh 的 asset 使用。
orca_resources() {
    local app=/Applications/Orca.app
    [ -d "$app" ] || app="$HOME/Applications/Orca.app"
    [ -d "$app" ] || {
        warn '请把 Orca 拖到主力电脑的“应用程序”里，保留原名，从那里打开后在本机聊天里继续。'
        return 1
    }
    printf '%s/Contents/Resources\n' "$app"
}

orca_node_asset() {
    local cpu dir record marker suffix
    case $1 in arm64) cpu=arm64 ;; x86_64) cpu=x64 ;; *) return 1 ;; esac
    dir=$(orca_resources)/orcad-template || return 1
    # .runtime-node 按芯片分目录，只含可执行文件摘要。各芯片的记录都在上一级的
    # 同一个 orcad.js 里，只取本芯片那条，拒绝歧义。scripts/check-orca.sh 用真的 Orca 核对。
    marker=$(cat "$dir/targets/darwin-$cpu/.runtime-node" 2>/dev/null) && [[ $marker =~ ^[0-9a-f]{64}$ ]] || return 1
    record=$(LC_ALL=C grep -Eo "\"darwin-$cpu\":\\{[^{}]+\\}" "$dir/orcad.js" 2>/dev/null) &&
        [[ $record != *$'\n'* ]] || return 1
    local pattern='archive:"node-v([0-9]+\.[0-9]+\.[0-9]+)-darwin-(arm64|x64)\.tar\.gz",archiveSha256:"([0-9a-f]{64})",executableSha256:"([0-9a-f]{64})"'
    [[ $record =~ $pattern ]] && [ "${BASH_REMATCH[2]}" = "$cpu" ] &&
        [ "${BASH_REMATCH[4]}" = "$marker" ] || return 1
    version=${BASH_REMATCH[1]}
    node_sha=$marker
    archive="node-v$version-darwin-$cpu.tar.gz"
    suffix="v$version/$archive"
    # 摘要和来源列表由 depot.sh 在调用后使用。
    # shellcheck disable=SC2034
    sha=${BASH_REMATCH[3]} urls="https://npmmirror.com/mirrors/node/$suffix https://nodejs.org/dist/$suffix"
}

# 工蜂使用蜂王传来的 version、node_sha，绝不要求工蜂也安装桌面版。
worker_orca_node_ready() (
    local dir="$HOME/.orca-remote/runtimes/node-$node_sha" digest
    [ -f "$dir/.verified" ] && [ ! -s "$dir/.verified" ] && [ -x "$dir/bin/node" ] &&
        digest=$(shasum -a 256 <"$dir/bin/node") && [ "${digest%% *}" = "$node_sha" ] &&
        [ "$("$dir/bin/node" --version)" = "v$version" ]
)

worker_orca_node_install() (
    local dir="$HOME/.orca-remote/runtimes/node-$node_sha" tmp digest cpu
    case $1 in node-arm64) cpu=arm64 ;; node-x86_64) cpu=x64 ;; *) return 1 ;; esac
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $node_sha =~ ^[0-9a-f]{64}$ ]] || return 1
    local opt
    opt="$(hive_home)/opt/node"
    mkdir -p "$opt/$version/bin" "$dir/bin" && tmp=$(mktemp "$dir/bin/node.XXXXXXXX") || return 1
    hive_on_exit rm -f "$tmp"
    tar -xOzf "$2" "node-v$version-darwin-$cpu/bin/node" >"$tmp" &&
        digest=$(shasum -a 256 <"$tmp") && [ "${digest%% *}" = "$node_sha" ] &&
        chmod 755 "$tmp" && [ "$("$tmp" --version)" = "v$version" ] &&
        install -m 755 "$tmp" "$opt/$version/bin/node" && ln -sfn "$version" "$opt/current" &&
        rm -f "$dir/.verified" && mv -f "$tmp" "$dir/bin/node" &&
        : >"$dir/.verified" && worker_orca_node_ready "$1"
)

orca_hint() (
    local HOST USER
    worker_conf "$1"
    printf '名称：工蜂 %s\n电脑地址：%s@%s\n钥匙文件位置：%s\n' "$1" "$USER" "$HOST" "$(hive_native_path "$(hive_home)/keys/queen_ed25519")"
)

# 手填时 Orca 的表格会盖住聊天。每一步都写在浮在最上面的小窗口里，要贴的内容先替用户复制好。
cmd_fill() (
    [ "$#" = 1 ] || die "请告诉我要填哪台工蜂。"
    local HOST USER text
    worker_conf "$1"
    _fill_step 打开了 '点 Orca 左下角的齿轮或头像，有菜单就选“设置”（Settings）。点左边的“远程主机”（Remote hosts），左边没有目录就先点左上角的“浏览设置”（Browse settings）图标。往下找到“SSH 远程主机”（SSH hosts），点“添加主机”（Add host）。上面那个“添加服务器”不用点。

表格打开后，点这里的“打开了”。这个小窗口一直在最上面，挡住了就拖到旁边。'
    _fill_paste '第一行左边的“标签”（Label）' "工蜂 $1"
    _fill_paste '第一行右边的“主机或别名”（Host or alias）' "$USER@$HOST" '点到别处后，@ 前面的会自己挪到“用户名”那一格，不用管。'
    _fill_paste '第三行的“身份文件”（Identity file）' "$(hive_native_path "$(hive_home)/keys/queen_ed25519")" '看不到这一格，就往下滚动表格。'
    printf -v text '点表格下面的“添加主机”（Add host）保存。把鼠标移到“工蜂 %s”那一行，点“连接”（Connect）。最后点左上角的“返回应用”（Back to app），回到聊天。

连接要等几分钟，结果看聊天。' "$1"
    _fill_step 已点连接 "$text"
    say "工蜂 $1 的连接资料填完了，正在等 Orca 连上。"
)

_fill_paste() {
    local text note=${3:-}
    [ -z "$note" ] || note=$'\n\n'$note
    hive_copy "$2" || die "没能复制连接资料，请重试。"
    printf -v text '点表格%s，按 %s 粘贴。格子里应该出现：\n\n%s%s' "$1" "$(hive_paste_key)" "$2" "$note"
    _fill_step 贴好了 "$text"
}

_fill_step() {
    # shellcheck disable=SC2034 # windows.sh 看到它就把窗口挪到旁边
    local beside=yes
    hive_dialog "填 Orca 的表格" "$1" "$2" && return 0
    [ "$?" = 1 ] || die "没能打开填写窗口。请回到聊天，让我列出三项连接资料，照着填。"
    die "已停止填写。想接着填，请告诉我‘继续填’。"
}

# 练习目录分属两台电脑，都记在蜂王这边，换会话重试或新增工蜂时接着用。
cmd_practice() (
    local name=${1:-} host_id=${2:-} env_id=${3:-} home q='' tries=0 record old_h old_e w card file kept=no
    local card_re='^示例卡-[a-zA-Z0-9]{6}$'
    home=$(hive_home)
    [[ $# -eq 3 && -n $host_id && -n $env_id && $host_id$env_id != *[[:cntrl:]]* ]] && valid_name "$name" ||
        die "练习资料不完整，请重新核对工蜂和文件夹。"
    worker_conf "$name"
    # 同时接两台时，两边会一起准备。排好队，免得各建一个文件夹
    until hive_lock "$home/practice.lock"; do
        (( ++tries < 50 )) || die "练习文件夹正在准备，请稍后重试。"
        sleep 0.2
    done
    hive_on_exit hive_unlock "$home/practice.lock"
    IFS= read -r q 2>/dev/null <"$home/practice-path"
    # 用户可能把文件夹删了，那就重新准备。
    if ! hive_absolute "$q" || [ ! -d "$q" ]; then
        q=$(mktemp -d "$HOME/蜂群练习.XXXXXX") && q=$(hive_native_path "$q") && cp "$home/MAIN.md" "$q/入门指引.md" &&
            printf '%s\n' "$q" >"$home/practice-path" || die "没能准备蜂王的练习文件夹。"
    fi
    # 只删了教程时，在原处补回，保留其他工蜂的记录和 Orca 已登记的路径。
    [ -f "$q/入门指引.md" ] || { [ ! -e "$q/入门指引.md" ] && cp "$home/MAIN.md" "$q/入门指引.md"; } ||
        die "没能补回蜂王的入门指引。"
    # 在这个文件夹里新开的 Codex 聊天会自动读它。main-蜂王 关掉了，或者聊太久忘了，也能接着派活。
    # Windows 上开头要有标记，旧版 PowerShell 才不会读成乱码。
    [ -e "$q/AGENTS.md" ] || {
        ! hive_on_windows || printf '\357\273\277'
        printf '%s\n' '这个文件夹里的 Codex 就是 main-蜂王，替本人把活派给其他电脑上的工蜂。除了闲聊和几句话能答的，都先读这里的《入门指引.md》，照着做。本人不懂电脑，从第一句话起就只说要替本人做什么，别说用什么工具、照什么指引，也别提技能、派单、只读、终端这些词。用本人说的那种语言回话。'
    } >"$q/AGENTS.md" || die "没能准备蜂王的练习文件夹。"
    hive_unlock "$home/practice.lock"
    _enroll_auto_update "$name" || exit 1
    record="$q/.hive-orca-$name.txt"
    # 编号没变，卡片也还在工蜂上，才接着用。在 Orca 里删掉重加过、换了 Mac 或删了文件夹，就另备一份。
    if { IFS= read -r old_h && IFS= read -r old_e && IFS= read -r w && IFS= read -r card; } 2>/dev/null <"$record" &&
        [[ $old_h = "$host_id" && $old_e = "$env_id" && $card =~ $card_re ]] && hive_absolute "$w"; then
        kept=$(hive_ssh "$name" "if [ -f $(shell_quote "$w/$card") ]; then echo yes; else echo no; fi") ||
            die "暂时连不上工蜂 ${name}，请稍后重试。"
    fi
    if [ "$kept" != yes ]; then
        # 只给新目录放一张空卡。工蜂只回传路径，答案留在蜂王的交接记录里。
        file='d=$(mktemp -d "$HOME/工蜂练习.XXXXXX") && f=$(mktemp "$d/示例卡-XXXXXX") && '
        # shellcheck disable=SC2016
        if worker_is_windows "$name"; then file="$file"'printf "%s/%s\n" "$(cygpath -w "$d")" "${f##*/}"'; else file="$file"'echo "$f"'; fi
        file=$(hive_ssh "$name" "$file") || die "没能准备工蜂的练习文件夹。"
        w=${file%/*}
        card=${file##*/}
        hive_absolute "$w" && [[ $w != *[[:cntrl:]]* && $card =~ $card_re ]] ||
            die "没能准备工蜂的练习文件夹。"
        printf '%s\n' "$host_id" "$env_id" "$w" "$card" >"$record" || die "没能保存练习资料。"
    fi
    printf '%s\n' "$q" "$w"
)
