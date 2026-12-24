# shellcheck shell=bash
# 蜂王按工蜂的机型准备软件。节点间只传文件和校验信息，不在工蜂上下载。
asset() {
    local cpu path platform=darwin
    version=0.180.0 n=0 node_sha=- label=Codex
    # target 随归档信息一起返回，由 worker.sh 读取。
    # shellcheck disable=SC2034
    case $1 in
        codex-arm64) cpu=arm64 target=aarch64-apple-darwin n=147801584 sha=d1aceda1320d5ef95be559d97745e5d3c9034989377f0840efa3bd6b3c5c0e94 ;;
        codex-x86_64) cpu=x64 target=x86_64-apple-darwin n=159255419 sha=d02fed5ece3dce52df303440474dc1a747327a5c7e490541ed13a5652902daa7 ;;
        codex-win-x86_64) platform=win32 cpu=x64 target=x86_64-pc-windows-msvc n=173135347 sha=a268036769577a16341c3adfa83671ad659d18e955f8293ef803ef8ada7774ed ;;
        codex-win-arm64) platform=win32 cpu=arm64 target=aarch64-pc-windows-msvc n=160998024 sha=5447ce51ce4c8609e9f662850a57fa13b692d265857ff82937a1d46d490068c7 ;;
        node-arm64|node-x86_64) label="Orca 组件"; orca_node_asset "${1#node-}" || return 1 ;;
        *) return 1 ;;
    esac
    if [ "$node_sha" = - ]; then
        path="@openai/codex/-/codex-$version-$platform-$cpu.tgz"
        urls="https://registry.npmmirror.com/$path https://registry.npmjs.org/$path"
    fi
}

progress() {
    local dir tmp
    # 即使正在用命令替换取文件名，也只往 add 保留的通道写进度。
    if [ "${add_stream:-}" = yes ]; then
        printf '%s\n' "$2${3:+，$3%。}" >&3
        return
    fi
    dir="$(hive_home)/progress"
    valid_name "$1" && mkdir -p "$dir" && tmp=$(mktemp "$dir/.progress.XXXXXXXX") &&
        printf '%s\n' "$2${3:+，$3%。}" >"$tmp" && mv -f "$tmp" "$dir/$1"
}

# 退出码 2 表示已经说明原因，外层不再让用户去检查网络。
_disk_full() {
    printf '出错了：%s存不下文件，多半是磁盘满了。请清出 1 GB 以上的空间，再告诉我“重试”。\n' "$1" >&2
    exit 2
}

cmd_progress() {
    [ "$#" = 1 ] && valid_name "$1" || die "请告诉我要查看哪台电脑。"
    cat "$(hive_home)/progress/$1" 2>/dev/null || die "还没有工蜂 $1 的添加记录。"
}

# 按 Ctrl-C 停不掉后台的 curl。先停它再放锁，免得重试时两个下载往同一个文件里写。
_depot_cleanup() {
    [ -z "${2:-}" ] || { kill "$2" && wait "$2"; } 2>/dev/null
    rm -f "$1.headers"
    hive_unlock "$1.lock"
}

depot_get() (
    local url try file part candidate hash pid size total rc key index order='' fresh=''
    local -a sources parts
    # 沿用 push_asset 问断点前读到的版本和摘要，途中 Orca 可能自动更新。
    file="$(hive_home)/cache/$sha"
    mkdir -p "${file%/*}" || return 1
    # 同时接两台时，另一边可能正在下载同一份，等它下完接着用，最多等半小时。
    for ((try=0; try<600; try++)); do
        hive_lock "$file.lock" && break
        [ -d "$file.lock" ] || return 1
        progress "$1" "正在等另一台工蜂要用的同一份 ${label} 下完。"
        sleep 3
    done
    (( try < 600 )) || die "主力电脑正在准备这份文件，请稍后再试。"
    hive_on_exit _depot_cleanup "$file"
    for candidate in "$file" "$file.part" "$file".*.part; do
        if [ -f "$candidate" ] && hash=$(shasum -a 256 <"$candidate") && [ "${hash%% *}" = "$sha" ]; then
            [ "$candidate" = "$file" ] || mv -f "$candidate" "$file" || return 1
            echo "$file"; return 0
        fi
    done
    # 每个下载地址单独留断点，重试先接着下载已有的分片。
    index=0
    for url in $urls; do
        key=$(printf '%s' "$url" | shasum -a 256) || return 1
        sources[index]=$url
        parts[index]="$file.${key%% *}.part"
        if [ -s "${parts[index]}" ]; then order="$order $index"
        else fresh="$fresh $index"; fi
        index=$((index+1))
    done
    for index in $order $fresh; do
        url=${sources[index]}
        part=${parts[index]}
        for ((try=1; try<=2; try++)); do
            progress "$1" "正在下载工蜂要用的 ${label}。"
            curl -qfsSL --ssl-no-revoke --proto '=https' --http1.1 --connect-timeout 15 --speed-time 20 --speed-limit 8192 \
                -C - -D "$file.headers" -o "$part" "$url" 2>>"$(hive_home)/download.log" &
            pid=$!
            hive_on_exit _depot_cleanup "$file" "$pid"
            while kill -0 "$pid" 2>/dev/null; do
                sleep 1
                size=$(hive_size "$part" 2>/dev/null) || continue
                total=$n
                if [ "$total" = 0 ] && [ -f "$file.headers" ]; then
                    total=$(awk 'tolower($1)=="content-length:"{n=$2} tolower($1)=="content-range:"{sub(/^.*\//,"",$3); n=$3} END{print n+0}' "$file.headers")
                fi
                [[ $total =~ ^[1-9][0-9]{0,10}$ ]] && (( size <= total )) && progress "$1" "正在下载工蜂要用的 ${label}" "$((size*100/total))"
            done
            wait "$pid"; rc=$?
            hive_on_exit _depot_cleanup "$file"
            (( rc != 23 )) || _disk_full 主力电脑
            if [ -f "$part" ] && hash=$(shasum -a 256 <"$part") && [ "${hash%% *}" = "$sha" ]; then
                mv -f "$part" "$file" && rm -f "${parts[@]}" && echo "$file"; return
            fi
            # 完整但校验失败就换源。不支持续传或范围越界时从头重试。
            if (( rc == 0 )); then
                rm -f "$part" || return 1
                break
            elif (( rc == 33 )) || { (( rc == 22 )) && grep -Eq '^HTTP/[^ ]+ 416 ' "$file.headers" 2>/dev/null; }; then
                rm -f "$part" || return 1
            elif (( rc == 6 || rc == 7 || rc == 22 || rc == 28 )); then
                # 连不上、服务器拒绝或超时，保留断点，下一个来源先试。
                break
            fi
        done
    done
    die "没能下载好工蜂要用的 ${label}，请检查主力电脑的网络后重试。"
)

push_asset() (
    set -o pipefail
    local off file reply done=no
    asset "$2" || return 1
    off=$(remote_hive "$1" offset "$2" "$version" "$sha" "$node_sha" </dev/null) || return
    [ "$off" != READY ] || return 0
    [[ $off =~ ^(0|[1-9][0-9]{0,10})$ ]] || return 1
    file=$(depot_get "$1") || return
    n=$(hive_size "$file") && (( n > 0 )) || return 1
    if (( off > n )); then
        off=$(remote_hive "$1" offset "$2" "$version" "$sha" "$node_sha" "$n" </dev/null) || return 1
        [ "$off" = 0 ] || return 1
    fi
    progress "$1" "正在给工蜂 $1 传 ${label}" "$((off*100/n))"
    tail -c "+$((off+1))" "$file" | remote_hive "$1" receive "$2" "$version" "$sha" "$node_sha" "$off" "$n" | (
        while IFS= read -r reply; do
            [ "$done" = no ] || exit 1
            if [ "$reply" = OK ]; then done=yes; continue; fi
            [[ $reply =~ ^[0-9]{1,11}$ ]] && (( 10#$reply <= n )) || exit 1
            if (( 10#$reply == n )); then progress "$1" "文件已传完，正在检查。"
            else progress "$1" "正在给工蜂 $1 传 ${label}" "$((10#$reply*100/n))"; fi
        done
        [ "$done" = yes ]
    ) || return "$((PIPESTATUS[1] == 2 ? 2 : 1))"
)

# offset 与 receive 共用：键、版本、包摘要、程序摘要。核实超长时附总长度，接收时附起点和总长度。
worker_asset() (
    local version=$2 sha=$3 node_sha=$4 off=${5:-} n=${6:-0} kind size pid hash rc
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $sha =~ ^[0-9a-f]{64}$ ]] || return 1
    case "$1" in
        codex-*) kind=codex; asset "$1" && [ "$sha" = "$3" ] && [ "$version" = "$2" ] || return 1 ;;
        node-arm64|node-x86_64) kind=orca_node; [[ $node_sha =~ ^[0-9a-f]{64}$ ]] || return 1 ;;
        *) return 1 ;;
    esac
    part="$(hive_home)/cache/$sha.part"
    mkdir -p "${part%/*}" || return 1
    size=0
    if [ -f "$part" ]; then size=$(hive_size "$part") || return 1; fi
    if [ "$#" = 5 ]; then
        [[ $5 =~ ^[1-9][0-9]{0,10}$ ]] || return 1
        if (( size > $5 )); then
            rm -f "$part" || return 1
            size=0
        fi
    fi
    if [ "$#" -le 5 ]; then
        if "worker_${kind}_ready" "$1" >&2; then echo READY; return 0; fi
        # 传之前就查，免得传完一百多 MB 才说装不了。
        [ "$kind" != codex ] || worker_codex_own || return
        echo "$size"
        return 0
    fi
    [[ $size = "$off" && $n = "$6" && $n =~ ^[1-9][0-9]{0,10}$ ]] && (( size <= n )) || return 1
    ( while sleep 1 && kill -0 $$ 2>/dev/null; do hive_size "$part" || exit; done ) &
    pid=$!
    cat >>"$part"; rc=$?
    kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
    (( rc == 0 )) || _disk_full 工蜂
    size=$(hive_size "$part") && echo "$size" || return 1
    (( size >= n )) || return 1
    if (( size != n )) || ! hash=$(shasum -a 256 <"$part") || [ "${hash%% *}" != "$sha" ]; then
        rm -f "$part"; die "收到的文件不完整，请重试。"
    fi
    "worker_${kind}_install" "$1" "$part" >&2 && rm -f "$part" && echo OK
)
