#!/bin/bash
# 提交 / 公开前扫一遍可能的私人信息。有发现就逐条列出并返回 1，CI 也会跑。没发现不代表一定干净。
# 用法：bash scripts/check-private.sh [额外关键词...]   例：bash scripts/check-private.sh 我的用户名 我的服务器
cd "$(dirname "$0")/.." || exit 2
PAT='100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+|10\.[0-9]+\.[0-9]+\.[0-9]+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|\.ts\.net|tskey-|sk-[A-Za-z0-9]{16,}|ghp_[A-Za-z0-9]{20,}|BEGIN [A-Z ]*PRIVATE KEY|ssh-(ed25519|rsa) AAAA[A-Za-z0-9+/]{20,}|HL1\.[A-Za-z0-9_-]{4,}\.[0-9a-f]{8}\.[0-9a-f]{32}'
# 真实的个人文件夹。前面还有别的目录名（测试用的假目录）不算。
PAT="$PAT|(^|[^A-Za-z0-9_}/.])/(Users|home)/[A-Za-z0-9]"
for w in "$@"; do PAT="$PAT|$w"; done
FILES=()
while IFS= read -r -d '' f; do
  case $f in scripts/check-private.sh) continue;; esac
  FILES+=("$f")
done < <(git -c core.quotepath=off ls-files -z -co --exclude-standard)
grep -nIE "$PAT" -- "${FILES[@]}"
case $? in
  0) echo '上面这些可能是私人信息，请逐条检查。' >&2; exit 1 ;;
  1) echo "没发现可疑内容（共 ${#FILES[@]} 个文件）" ;;
  *) echo '没扫完，请看上面的报错。' >&2; exit 2 ;;
esac
