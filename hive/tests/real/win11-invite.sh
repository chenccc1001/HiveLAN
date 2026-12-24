#!/bin/bash
# 仅在卸载预装的 Git 之前使用。由 HiveLAN 生成邀请，在本机替换组网 API 和复制弹窗。
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=${here%/hive/tests/real}
# shellcheck source=hive/tests/real/pair-network.sh
source "$here/pair-network.sh"

case $1 in
    config) headscale_config http://127.0.0.1:8080 win11 ;;
    invite)
        export HOME=$PWD/queen
        export HIVE_HOME=$HOME/.hive
        export HIVE_RAW_BASE="https://raw.githubusercontent.com/$GITHUB_REPOSITORY/$GITHUB_SHA"
        # shellcheck source=hive/lib/common.sh
        source "$repo/hive/lib/common.sh"
        # shellcheck source=hive/lib/enroll.sh
        source "$repo/hive/lib/enroll.sh"
        # shellcheck source=hive/lib/windows.sh
        source "$repo/hive/lib/windows.sh"
        curl() {
            case ${!#} in
                https://api.tailscale.com/*/devices) cat >/dev/null; printf '{"devices":[]}\n200\n' ;;
                https://api.tailscale.com/*/keys) cat >/dev/null; headscale_invite_reply "$PWD/auth" ;;
                *) return 1 ;;
            esac
        }
        orca_resources() { return 0; }
        hive_dialog() { return 2; }
        cmd_init >/dev/null
        printf '%s\n' test-token >"$HIVE_HOME/secrets/tailscale_api_token"
        sha=$(sha256sum "$repo/hive/join.ps1")
        printf 'HIVE_JOIN_PS1_SHA256=%s\n' "${sha%% *}" >>"$HIVE_HOME/config"
        cmd_invite a --windows >invite.log
        sed -n '2p' "$HIVE_HOME/secrets/invite-a-windows" >invite
        [ -s invite ]
        ;;
    *) exit 2 ;;
esac
