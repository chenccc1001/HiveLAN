# 蜂王只读 Orca 自带的清单，不执行其中的脚本。字段供 depot.sh 的 asset 使用。
orca_app() {
    local app=/Applications/Orca.app
    [ -d "$app" ] || app="$HOME/Applications/Orca.app"
    [ -d "$app" ] || {
        warn "请把 Orca 拖到主力机的“应用程序”里，保留原名，从那里打开后在本机聊天里继续。"
        return 1
    }
    printf '%s\n' "$app"
}

orca_node_asset() {
    local app cpu dir record marker suffix
    case $1 in arm64) cpu=arm64 ;; x86_64|x64) cpu=x64 ;; *) return 1 ;; esac
    app=$(orca_app) || return 2
    dir="$app/Contents/Resources/orcad-template/targets/darwin-$cpu"
    # .runtime-node 只含可执行文件摘要。只取同一条目标记录，拒绝歧义。
    marker=$(cat "$dir/.runtime-node" 2>/dev/null) && [[ $marker =~ ^[0-9a-f]{64}$ ]] || return 1
    record=$(LC_ALL=C grep -Eo "\"darwin-$cpu\":\\{[^{}]+\\}" "$dir/orcad.js" 2>/dev/null) &&
        [[ $record != *$'\n'* ]] || return 1
    local pattern='archive:"node-v([0-9]+\.[0-9]+\.[0-9]+)-darwin-(arm64|x64)\.tar\.gz",archiveSha256:"([0-9a-f]{64})",executableSha256:"([0-9a-f]{64})"'
    [[ $record =~ $pattern ]] && [ "${BASH_REMATCH[2]}" = "$cpu" ] &&
        [ "${BASH_REMATCH[4]}" = "$marker" ] || return 1
    version=${BASH_REMATCH[1]}
    sha=${BASH_REMATCH[3]}
    node_sha=$marker
    archive="node-v$version-darwin-$cpu.tar.gz"
    suffix="v$version/$archive"
    urls="https://npmmirror.com/mirrors/node/$suffix https://nodejs.org/dist/$suffix"
}

orca_preflight() {
    orca_node_asset "$1" && return 0
    [ "$?" != 2 ] || return 1
    warn "这个版本的 Orca 暂不支持自动准备，请联系我们"
    return 1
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
    local opt="$(hive_home)/opt/node"
    mkdir -p "$opt/$version/bin" "$dir/bin" && tmp=$(mktemp "$dir/bin/node.XXXXXXXX") || return 1
    trap "rm -f $(shell_quote "$tmp")" EXIT
    tar -xOzf "$2" "node-v$version-darwin-$cpu/bin/node" >"$tmp" &&
        digest=$(shasum -a 256 <"$tmp") && [ "${digest%% *}" = "$node_sha" ] &&
        chmod 755 "$tmp" && [ "$("$tmp" --version)" = "v$version" ] &&
        install -m 755 "$tmp" "$opt/$version/bin/node" && ln -sfn "$version" "$opt/current" &&
        rm -f "$dir/.verified" && mv -f "$tmp" "$dir/bin/node" &&
        : >"$dir/.verified" && worker_orca_node_ready "$1"
)

orca_hint() (
    local HOST USER OS ARCH ADDED
    worker_conf "$1"
    printf '名称：工蜂 %s\n电脑地址：%s@%s\n钥匙文件位置：%s/keys/queen_ed25519\n' "$1" "$USER" "$HOST" "$(hive_home)"
)
