# shellcheck shell=bash
# 在当前目录写控制服务器配置，参数为入口地址和各组账号。
headscale_config() {
    local url=$1 net=100.64 u # Tailscale 用的公共网段
    shift
    cat >config.yaml <<YAML || return
server_url: $url
listen_addr: 127.0.0.1:8080
grpc_listen_addr: 127.0.0.1:50443
noise: { private_key_path: noise.key }
prefixes: { v4: $net.0.0/10, v6: fd7a:115c:a1e0::/48 }
derp: { urls: [https://controlplane.tailscale.com/derpmap/default] }
database: { type: sqlite, sqlite: { path: db.sqlite } }
dns: { magic_dns: false, override_local_dns: false }
policy: { mode: file, path: policy.json }
unix_socket: hs.sock
disable_check_updates: true
YAML
    # 各组只看得到同组的设备。
    printf '{"acls":[%s]}' "$(for u in "$@"; do printf '{"action":"accept","src":["%s@"],"dst":["%s@:*"]},' "$u" "$u"; done | sed 's/,$//')" >policy.json
}

headscale_invite_reply() {
    local key
    IFS= read -r key <"$1" && printf '{"key":"%s"}\n200\n' "${key%$'\r'}"
}
