#!/bin/bash
# 提交 / 公开前扫一遍可能的私人信息。有输出就逐条检查；没输出不代表一定干净。
# 用法：bash scripts/check-private.sh [额外关键词...]   例：bash scripts/check-private.sh 我的用户名 我的服务器
cd "$(dirname "$0")/.."
PAT='100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+|10\.[0-9]+\.[0-9]+\.[0-9]+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|\.ts\.net|tskey-|sk-[A-Za-z0-9]{16,}|ghp_[A-Za-z0-9]{20,}|BEGIN [A-Z ]*PRIVATE KEY|ssh-(ed25519|rsa) AAAA[A-Za-z0-9+/]{20,}|HL1\.[A-Za-z0-9_-]{4,}\.[0-9a-f]{8}\.[0-9a-f]{32}'
for w in "$@"; do PAT="$PAT|$w"; done
FILES=()
while IFS= read -r -d '' f; do
  case $f in plugins/*/vendor/*|scripts/check-private.sh) continue;; esac
  FILES+=("$f")
done < <(git -c core.quotepath=off ls-files -z -co --exclude-standard)
if ! grep -nIE "$PAT" -- "${FILES[@]}"; then
  echo "没发现可疑内容（共 ${#FILES[@]} 个文件；vendor/ 第三方库未扫描）"
fi
