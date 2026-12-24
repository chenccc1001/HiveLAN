#!/bin/bash
set -u
cd "$(dirname "$0")/.." || exit 1
# 入网脚本单独下载。检查代码中的中文提示后面仍有同一行的英文。
perl -CSDA -ne '
    next if /^\s*(?:\x{FEFF})?#/ || !/\p{Han}/;
    if ($ARGV eq "join.sh") {
        next if /^\s*local (?:incomplete|save_error)=/;
        next if /phase_status .*["][A-Za-z]/;
        next if /(?:say|die|join_text) (["\x27])(?:(?!\1).)*\p{Han}.*?\1\s+"[A-Za-z]/;
        next if /join_text \x27[^\x27]+\x27 \x27[A-Za-z]/;
    } else {
        next if /(?:Hive-Text|Stop-Hive) (["\x27])(?:(?!\1).)*\p{Han}.*?\1\s+["\x27](?:[A-Za-z\$]|`n)/;
    }
    warn "$ARGV:$.: $_";
    $failed = 1;
    END { exit($failed || 0); }
' join.sh join.ps1 || exit 1
echo '通过：入网脚本的中文提示都有英文'
