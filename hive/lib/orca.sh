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

# 聊天里给了 Orca 命令的位置就用那个，没给就用应用自带的。
_orca() {
    local cli=${ORCA_CLI_COMMAND:-}
    [ -n "$cli" ] || cli=$(orca_resources)/bin/orca || return 1
    MSYS2_ARG_CONV_EXCL='*' "$cli" "$@" 2>>"$(hive_home)/connection.log"
}

_orca_unavailable() {
    die 'Orca 没有回应。请在主力电脑上打开 Orca，再告诉我“重试”。已经开着却反复这样，请更新 Orca 后再试。'
}

# Orca 会自己读 ~/.ssh/config，把里面的电脑列在设置里。只在最上面加一行，别的原样留着。
_orca_include() {
    local file="$HOME/.ssh/config" line old
    line="Include \"$(_enroll_base)/ssh_config\""
    mkdir -p "$HOME/.ssh" || return 1
    old=''
    if [ -e "$file" ] || [ -L "$file" ]; then
        [ -f "$file" ] || return 1
        ! grep -Fxq -e "$line" -e "$line"$'\r' "$file" || return 0
        [ -w "$file" ] && old=$(cat "$file" && echo .) || return 1
        [ ! -s "$file" ] || cp "$file" "$file.hive-bak-$(date '+%Y%m%d-%H%M%S')" || return 1
    fi
    # Windows 的记事本会在开头留个标记，只有在文件最前面才认得
    old=${old#$'\357\273\277'}
    printf '%s\n\n%s' "$line" "${old%.}" >"$file"
}

# 在 Orca 里找这台工蜂。H 是那一行的编号，L 是名称，S 是连接状态，E 是 Orca 在工蜂上准备好以后的编号。
# 0.4 版带着手工加的那一行叫“工蜂 a”，接着用。
_orca_look() {
    local file=$2 i count label alias
    alias=$(_orca_alias "$1")
    H='' L='' S='' E=''
    _orca host list --json >"$file" && count=$(json_get "$file" result.hosts) || return 1
    for ((i=0; i<count; i++)); do
        label=$(json_get "$file" "result.hosts.$i.name")
        [ "$label" = "$alias" ] || [ "$label" = "hive-$1" ] || [ "$label" = "工蜂 $1" ] || continue
        [ "$(json_get "$file" "result.hosts.$i.kind")" = ssh ] && [ "$S" != connected ] || continue
        L=$label
        H=$(json_get "$file" "result.hosts.$i.id")
        S=$(json_get "$file" "result.hosts.$i.connectionStatus")
    done
    [ -n "$H" ] || return 0
    _orca environment list --json >"$file" && count=$(json_get "$file" result.environments) || return 1
    for ((i=0; i<count; i++)); do
        [ "$(json_get "$file" "result.environments.$i.orcadDeployment.sshTargetId")" != "$H" ] ||
            E=$(json_get "$file" "result.environments.$i.id")
    done
}

_orca_ready() {
    [ -n "$E" ] && [ "$(_orca status --environment "$E" --json | json_get - result.runtime.reachable)" = true ]
}

# 小窗口在后台等着，这边一直看 Orca 连上没有。放下 done 这个文件，窗口就自己关掉。
_orca_ask() {
    local text
    # shellcheck disable=SC2034 # hive_dialog 看到它们就把窗口放在旁边，不接键盘，到时自己关掉
    local beside=yes until="$2/done"
    # shellcheck disable=SC2059 # 两种语言都是固定格式
    printf -v text "$(hive_text '1. 点 Orca 左下角的齿轮，有菜单就再点“设置”。\n\n2. 点左边的“远程主机”。\n\n3. 往下找到“%s”那一行，把鼠标移上去，点右边的“连接”。\n\n没有这一行，就点它上面的“同步 ~/.ssh/config”。小窗口自己关掉后，点左上角的“返回应用”，回聊天看结果。' \
        '1. Click the gear at the bottom left of Orca. If a menu opens, choose Settings.\n\n2. Click Remote hosts on the left.\n\n3. Find %s and move your pointer over it. Click Connect on the right.\n\nIf the row is missing, click Sync ~/.ssh/config above the list. When this window closes, click Back to app and check your chat.')" "$1"
    hive_dialog "$(hive_text '最后一步：在 Orca 里点“连接”' 'Last step: Click Connect in Orca')" \
        "$(hive_text "还是没有 $1" "Still missing $1")" "${3:+$3$'\n\n'}$text"
    echo "$?" >"$2/answer"
}

_orca_done() {
    : >"$1/done"
    wait
    rm -rf "$1"
}

# 把工蜂接到 Orca，备好两边的练习文件夹。已经接好的，查一遍就过。
cmd_attach() (
    [ "$#" = 1 ] || die "请告诉我要把哪台工蜂接到 Orca。"
    local name=$1 home tmp label note='' was H L S E asked=no next deadline patience quiet lost='' tried=''
    worker_conf "$name"
    _enroll_name "$name"
    # 那台睡着了的话，Orca 也连不上，别让本人白点
    hive_ssh "$name" true || _enroll_unreachable "$name"
    home=$(hive_home)
    tmp=$(mktemp -d "$home/attach.XXXXXXXX") || die "创建临时文件夹失败。"
    hive_on_exit _orca_done "$tmp"
    _enroll_ssh_config "$home/ssh_config" include || die '没能写入 ~/.ssh/config，请看看它是不是锁住了，再告诉我“重试”。'
    _orca_look "$name" "$tmp/list" || _orca_unavailable
    deadline=$((SECONDS + 1800)) next=$((SECONDS + 30)) patience=$((SECONDS + 60)) was=$S
    until _orca_ready; do
        if [ -e "$tmp/done" ]; then
            :
        elif [ "$S" = connected ]; then
            : >"$tmp/done"
            say "Orca 连上工蜂 $name 了，正在那边做准备，要几分钟。现在可以点左上角的‘$(hive_text 返回应用 "Back to app")’，回到聊天。"
            deadline=$((SECONDS + 900)) next=$((SECONDS + 30))
        elif [[ $S = connecting || $S = deploying-relay || $S = reconnecting ]] && (( SECONDS < patience )); then
            : # Orca 正在自己连，先等一分钟
        elif [ "$asked" = no ]; then
            asked=yes label=${L:-$(_orca_alias "$name")}
            rm -f "$tmp/answer"
            _orca_ask "$label" "$tmp" "$note" &
            say "请照右上角的小窗口做：点 Orca 左下角的齿轮，打开‘$(hive_text 设置 Settings) → $(hive_text 远程主机 "Remote hosts")’，把鼠标移到‘${label}’那一行，点‘$(hive_text 连接 "Connect")’。"
        elif [ -s "$tmp/answer" ]; then
            case $(cat "$tmp/answer") in
                0) asked=no
                   # 同一台电脑，Orca 只收一行。已经有了还换名字，就再也等不到
                   if [ -n "$H" ]; then
                       note=$(hive_text '“'"$label"'”已经在“远程主机”那一页里了，再往下找找。' "$label is already on the Remote hosts page. Scroll down to find it.")
                   else
                       note=$(hive_text '以前自己把这台电脑加进过 Orca 的话，它不会再加一行。请先点那一行右边的“…”，选“移除…”。' \
                           "If you added this computer to Orca yourself before, Orca won't list it again. Click the … button on that row and choose Remove… first.")
                       _orca_retire "$name" && _enroll_ssh_config "$home/ssh_config" || die "换名字没有成功，请重试。"
                   fi ;;
                1) die '还没接到 Orca。想接着接，请告诉我“继续”。' ;;
                *) say "小窗口没能打开，照上面这句做就行，我会一直等。"
                   : >"$tmp/answer" ;;
            esac
        fi
        case $S in
            connecting|deploying-relay|reconnecting) was=''; [ "$asked" = no ] || tried=$SECONDS ;;
            error|auth-failed|reconnection-failed) [ "$S" = "$was" ] || die "Orca 没能连上工蜂 ${name}。" ;;
            # 头一次就没连上的话，Orca 只在那一行写红字，这里什么状态也没有
            ''|disconnected) [[ -z $tried || -e "$tmp/done" ]] || (( SECONDS - tried < 10 )) || die "Orca 没能连上工蜂 ${name}。" ;;
        esac
        # 连上过又断了，Orca 会自己接着连，网一通几秒就回来。一分半还没回来，多半是那台睡着了
        if [[ ! -e "$tmp/done" || $S = connected || $S = deploying-relay ]]; then
            lost=''
        else
            (( SECONDS - ${lost:=$SECONDS} < 90 )) ||
                die "Orca 和工蜂 $name 断开了。请看看那台电脑是不是睡着了，或者断网了。好了告诉我‘继续’。"
        fi
        if (( SECONDS >= deadline )); then
            [ ! -e "$tmp/done" ] || die "Orca 在工蜂 $name 上一直没准备好。请打开‘$(hive_text 设置 Settings) → $(hive_text 远程主机 "Remote hosts")’，把‘${L}’那一行写的字告诉我。"
            die '还没等到你点“'"$(hive_text 连接 "Connect")"'”，我先停下。想接着接，请告诉我“继续”。'
        fi
        if (( SECONDS >= next )); then
            if [ -e "$tmp/done" ]; then say "Orca 还在工蜂 $name 上做准备。"
            elif [ "$S" = connecting ]; then say "Orca 还在连工蜂 ${name}。"
            else say "还在等你在 Orca 里点‘$(hive_text 连接 "Connect")’。"; fi
            next=$((SECONDS + 30))
        fi
        # Orca 更新时会重开，一两次没回应不算，连着二十多秒都这样才停
        quiet=0
        until sleep 2 && _orca_look "$name" "$tmp/list"; do
            (( ++quiet < 10 )) || _orca_unavailable
        done
    done
    : >"$tmp/done"
    _orca_folders "$name" "$H" "$E" || exit 1
    say "工蜂 $name 接好了。"
)

# 练习目录分属两台电脑，都记在蜂王这边，换会话重试或新增工蜂时接着用。备好就在 Orca 里登记。
_orca_folders() (
    local name=$1 host_id=$2 env_id=$3 home q='' tries=0 record old_h old_e w card file kept=no
    local card_re='^(示例卡|card)-[a-zA-Z0-9]{6}$'
    home=$(hive_home)
    # 同时接两台时，两边会一起准备。排好队，免得各建一个文件夹
    until hive_lock "$home/practice.lock"; do
        (( ++tries < 50 )) || die "练习文件夹正在准备，请稍后重试。"
        sleep 0.2
    done
    hive_on_exit hive_unlock "$home/practice.lock"
    IFS= read -r q 2>/dev/null <"$home/practice-path"
    # 用户可能把文件夹删了，那就重新准备。
    if ! hive_absolute "$q" || [ ! -d "$q" ]; then
        q=$(mktemp -d "$HOME/$(hive_text 蜂群练习 Hive-practice).XXXXXX") && q=$(hive_native_path "$q") && cp "$home/MAIN.md" "$q/入门指引.md" &&
            printf '%s\n' "$q" >"$home/practice-path" || die "没能准备蜂王的练习文件夹。"
    fi
    # 只删了教程时，在原处补回，保留其他工蜂的记录和 Orca 已登记的路径。
    [ -f "$q/入门指引.md" ] || { [ ! -e "$q/入门指引.md" ] && cp "$home/MAIN.md" "$q/入门指引.md"; } ||
        die "没能补回蜂王的入门指引。"
    # 在这个文件夹里新开的 Codex 聊天会自动读它。main-蜂王 关掉了，或者聊太久忘了，也能接着派活。
    # Windows 上开头要有标记，旧版 PowerShell 才不会读成乱码。
    [ -e "$q/AGENTS.md" ] || {
        ! hive_on_windows || printf '\357\273\277'
        printf '%s\n' "这个文件夹里的 Codex 就是 $(_orca_main)，"'替本人把活派给其他电脑上的工蜂。除了闲聊和几句话能答的，都先读这里的《入门指引.md》，照着做。本人不懂电脑，从第一句话起就只说要替本人做什么，别说用什么工具、照什么指引，也别提技能、派单、只读、终端这些词。用本人说的那种语言回话。'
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
        file='d=$(mktemp -d "$HOME/'$(hive_text 工蜂练习 Worker-practice)'.XXXXXX") && f=$(mktemp "$d/'$(hive_text 示例卡 card)'-XXXXXX") && '
        # shellcheck disable=SC2016
        if worker_is_windows "$name"; then file="$file"'printf "%s/%s\n" "$(cygpath -w "$d")" "${f##*/}"'; else file="$file"'echo "$f"'; fi
        file=$(hive_ssh "$name" "$file") || die "没能准备工蜂的练习文件夹。"
        w=${file%/*}
        card=${file##*/}
        hive_absolute "$w" && [[ $w != *[[:cntrl:]]* && $card =~ $card_re ]] ||
            die "没能准备工蜂的练习文件夹。"
        printf '%s\n' "$host_id" "$env_id" "$w" "$card" >"$record" || die "没能保存练习资料。"
    fi
    _orca repo add --environment "$env_id" --path "$w" --kind folder --json >/dev/null &&
        _orca repo add --environment local --path "$q" --kind folder --json >/dev/null ||
        die "没能在 Orca 里登记练习文件夹，请稍后重试。"
)

# 派活的聊天叫什么。看英文界面的人认不出“蜂王”两个字
_orca_main() { hive_text main-蜂王 main-queen; }

_orca_rename() {
    [ -n "$1" ] && [ "$(_orca chat rename --environment local --session "$1" --name "$(_orca_main)" --json | json_get - result.applied)" = true ]
}

# 打开 main-蜂王，请它派一次练习。已经开着就不再开。
cmd_practice() (
    [ "$#" = 1 ] || [ "$#" = 2 ] || die "请告诉我想用哪台工蜂练习。"
    local name=$1 home q w list count sid prompt i title chat
    cmd_attach "$name" || exit 1
    home=$(hive_home) chat=$(_orca_main)
    q=$(cat "$home/practice-path") && w=$(sed -n 3p "$q/.hive-orca-$name.txt") && [ -n "$w" ] || die "找不到练习资料，请重试。"
    # 助手靠这份说明派活。本人装过就不动它
    [ -s "$HOME/.agents/skills/orchestration/SKILL.md" ] ||
        _orca skills install --skill orchestration --agent codex >/dev/null || die "没能装上 Orca 的派活说明，请重试。"
    list=$(_orca agent list --environment local --worktree "path:$q" --json) && count=$(json_get - result.agents <<<"$list") ||
        _orca_unavailable
    if [ "$count" != 0 ]; then
        # 同一个文件夹能开多个聊天。只有一个、上次来不及改名时才补上。
        for ((i=0; i<count; i++)); do
            title=$(json_get - "result.agents.$i.title" <<<"$list")
            # 换过系统语言，或者从 0.5 版升级上来，名字会是另一个
            case $title in main-蜂王|main-queen) chat=$title; break ;; esac
        done
        if [ "$i" = "$count" ]; then
            [ "$count" = 1 ] || die "${q##*[\\/]} 里有多个聊天，请到想用的那个聊天里说‘请工蜂 $name 练习一次’。"
            _orca_rename "$(json_get - result.agents.0.orcaSessionId <<<"$list")" ||
                die "${q##*[\\/]} 的聊天已经开着了，只是没能改名。请到那里说‘请工蜂 $name 练习一次’。"
        fi
        say "$chat 已经开着了。请到那个聊天里说‘请工蜂 $name 练习一次’。"
        return 0
    fi
    # 旧调用没传聊天语言时，才沿用系统语言。
    local language=${2:-$(hive_text 中文 English)}
    if [ "$language" = 中文 ]; then
        printf -v prompt '本人已要求一次只读练习。工蜂 %s，练习目录「%s」，用 Codex。请按《入门指引.md》直接派一次，核对文件名后教我分工。用中文回复。' "$name" "${w##*[\\/]}"
    else
        printf -v prompt 'I asked for a practice task that only reads files. Use Codex on worker computer %s in folder "%s". Follow the setup guide referenced in AGENTS.md and send the task once. Check the filenames, then show me how to assign work. Reply in %s.' "$name" "${w##*[\\/]}" "$language"
    fi
    sid=$(_orca agent launch --environment local --agent codex --worktree "path:$q" --surface chat --focus --prompt "$prompt" --json |
        json_get - result.outcome.sessionId) && [ -n "$sid" ] || die "没能打开 ${chat}，请重试。"
    if ! _orca_rename "$sid"; then
        say "练习已交给刚打开的聊天，只是没能改名叫 ${chat}。请在那个聊天里看结果。"
        return 0
    fi
    say "$chat 打开了，练习也交给它了。请在那个聊天里等工蜂 $name 报回文件名。"
)

# 移除工蜂前，先让 Orca 从那台电脑退出，再删掉它那一行。那台电脑不在了，就只在这边忘掉它。
_orca_drop() (
    local name=$1 stop=${2:-stop} home tmp handles count i H L S E gone='' retire=no
    home=$(hive_home)
    tmp=$(mktemp -d "$home/drop.XXXXXXXX") || return 1
    hive_on_exit rm -rf "$tmp"
    # “还是没有”点早了，Orca 里会留下新旧两行，都要删
    for _ in 1 2; do
        _orca_look "$name" "$tmp/list" || return 1
        [[ -n $H && $H != "$gone" ]] || break
        if [ -n "$E" ]; then
            # 还有终端开着，Orca 不肯退出
            if [ "$stop" = stop ] && _orca terminal list --environment "$E" --json >"$tmp/list"; then
                count=$(json_get "$tmp/list" result.terminals) || count=0
                handles=$(for ((i=0; i<count; i++)); do json_get "$tmp/list" "result.terminals.$i.handle"; done)
                for i in $handles; do _orca terminal close --environment "$E" --terminal "$i" --json >/dev/null; done
            fi
            _orca environment "$stop" --environment "$E" --yes --json >/dev/null || return 1
        fi
        _orca host rm --host "ssh:$H" --json >/dev/null || return 1
        gone=$H
        [ "$L" = "工蜂 $name" ] || retire=yes
    done
    [ "$retire" = no ] || _orca_retire "$name"
)
