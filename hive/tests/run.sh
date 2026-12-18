#!/bin/bash
set -u
cd "$(dirname "$0")" || exit 1
total=0
failed=0
for test_file in *_test.sh; do
    printf '\n运行 %s\n' "$test_file"
    total=$((total + 1))
    if ! /bin/bash "$test_file"; then
        printf '未通过 %s\n' "$test_file" >&2
        failed=$((failed + 1))
    fi
done
printf '\n共 %d 组，%d 组通过，%d 组失败。\n' "$total" "$((total - failed))" "$failed"
[ "$failed" = 0 ]
