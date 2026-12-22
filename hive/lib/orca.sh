# shellcheck shell=bash
# 蜂王只读 Orca 自带的清单，不执行其中的脚本。字段供 depot.sh 的 asset 使用。
orca_app() {
    local app=/Applications/Orca.app
    [ -d "$app" ] || app="$HOME/Applications/Orca.app"
    [ -d "$app" ] || {
        warn '请把 Orca 拖到主力电脑的“应用程序”里，保留原名，从那里打开后在本机聊天里继续。'
        return 1
    }
    printf '%s\n' "$app"
}

orca_node_asset() {
    local app cpu dir record marker suffix
    case $1 in arm64) cpu=arm64 ;; x86_64|x64) cpu=x64 ;; *) return 1 ;; esac
    app=$(orca_app) || return 1
    dir="$app/Contents/Resources/orcad-template"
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
    case $1 in node-arm64) cpu=arm64 ;; node-x86_64|node-x64) cpu=x64 ;; *) return 1 ;; esac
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
    printf '名称：工蜂 %s\n电脑地址：%s@%s\n钥匙文件位置：%s/keys/queen_ed25519\n' "$1" "$USER" "$HOST" "$(hive_home)"
)

# 手填时 Orca 的表格会盖住聊天。每一步都写在浮在最上面的小窗口里，要贴的内容先替用户复制好。
cmd_fill() (
    [ "$#" = 1 ] || die "请告诉我要填哪台工蜂。"
    local HOST USER text
    worker_conf "$1"
    _fill_step 打开了 '点 Orca 左下角的齿轮，再点“设置”。点左边的“远程主机”（Remote hosts），往下找到“SSH 远程主机”（SSH hosts），点“添加主机”（Add host）。上面那个“添加服务器”不用点。

表格打开后，点这里的“打开了”。这个小窗口一直在最上面，挡住了就拖到旁边。'
    _fill_paste '标签（Label）' "工蜂 $1"
    _fill_paste '主机或别名（Host or alias）' "$USER@$HOST" '点到别处后，@ 前面的会自己挪到“用户名”那一格，不用管。'
    _fill_paste '身份文件（Identity file）' "$(hive_home)/keys/queen_ed25519"
    printf -v text '点表格下面的“添加主机”（Add host）保存。再找到“工蜂 %s”那一行，点“连接”（Connect）。' "$1"
    _fill_step 连接了 "$text"
    say "工蜂 $1 的连接资料填完了。"
)

_fill_paste() {
    local text note=${3:-}
    [ -z "$note" ] || note=$'\n\n'$note
    hive_copy "$2" || die "没能复制连接资料，请重试。"
    printf -v text '点表格里的“%s”那一格，按 ⌘V 粘贴。格子里应该出现：\n\n%s%s' "$1" "$2" "$note"
    _fill_step 贴好了 "$text"
}

_fill_step() {
    osascript -e 'on run argv' -e 'display dialog (item 2 of argv) with title "填 Orca 的表格" buttons {"取消", item 1 of argv} default button 2 cancel button 1' \
        -e 'end run' "$@" >/dev/null 2>&1 || die "已停止填写。想接着填，请告诉我‘继续填’。"
}

# 练习目录分属两台电脑。保存蜂王路径，便于换会话重试或新增工蜂。
cmd_practice() (
    local name=${1:-} host_id=${2:-} env_id=${3:-} q=${4:-} w home record old_h old_e old_w extra saved
    local file card old_card card_re='^示例卡-[a-zA-Z0-9]{6}$'
    home=$(hive_home)
    [[ $# -eq 3 || ( $# -eq 4 && $q = /* ) ]] && valid_name "$name" &&
        [[ -n $host_id && -n $env_id && $host_id$env_id$q != *[[:cntrl:]]* ]] ||
        die "练习资料不完整，请重新核对工蜂和文件夹。"
    worker_conf "$name"
    if [ -f "$home/practice-path" ]; then
        IFS= read -r saved <"$home/practice-path" && [[ -z $q || $q = "$saved" ]] ||
            die "蜂王的练习文件夹不一致，请先核对。"
        q=$saved
    elif [ -z "$q" ]; then
        q=$(mktemp -d "$HOME/蜂群练习.XXXXXX") &&
            cp "$home/MAIN.md" "$q/入门指引.md" || die "没能准备蜂王的练习文件夹。"
    fi
    [[ $q = /* && -f $q/入门指引.md ]] || die "找不到蜂王的练习文件夹。"
    if [ ! -f "$home/practice-path" ]; then
        printf '%s\n' "$q" >"$home/practice-path" || die "没能记住蜂王的练习文件夹。"
    fi
    _enroll_auto_update "$name" || exit 1
    record="$q/.hive-orca-$name.txt"
    if [ ! -e "$record" ]; then
        # 只给新目录放一张空卡。工蜂只回传路径，答案留在蜂王的交接记录里。
        file=$(hive_ssh "$name" 'd=$(mktemp -d "$HOME/工蜂练习.XXXXXX") && mktemp "$d/示例卡-XXXXXX"') ||
            die "没能准备工蜂的练习文件夹。"
        w=${file%/*}
        card=${file##*/}
        [[ $w = /* && $w != *[[:cntrl:]]* && $card =~ $card_re ]] ||
            die "没能准备工蜂的练习文件夹。"
        printf '%s\n' "$host_id" "$env_id" "$w" "$card" >"$record" || die "没能保存练习资料。"
    fi
    # 旧版只有三行。复用原目录，不改动其中的文件，也不把它当成有卡片的新练习。
    {
        IFS= read -r old_h && IFS= read -r old_e && IFS= read -r old_w &&
        if IFS= read -r old_card; then
            [[ $old_card =~ $card_re ]] && ! IFS= read -r extra && [ -z "$extra" ]
        else
            [ -z "$old_card" ]
        fi
    } <"$record" && [[ $old_h = "$host_id" && $old_e = "$env_id" &&
        $old_w = /* && $old_w != *[[:cntrl:]]* && $old_w = "${w:-$old_w}" &&
        $old_card = "${card:-$old_card}" ]] ||
        die "练习资料和这台工蜂对不上，请先核对。"
    printf '%s\n' "$q" "$old_w"
)
