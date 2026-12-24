# shellcheck shell=bash
# 各测试在独立的 bash 进程里加载。入网测试额外附上模拟终端的输出。
test_log=
fail() {
    printf '失败：%s\n' "$*" >&2
    if [ -f "$test_log" ]; then cat "$test_log" >&2; fi
    exit 1
}

contains() { grep -Fq -- "$2" "$1" || fail "$1 缺少 $2"; }
absent() {
    grep -Fq -- "$2" "$1"
    [ "$?" = 1 ] || fail "$1 无法读取或出现意外内容"
}
mode() { [ "$(stat -f %Lp "$1")" = "$2" ] || fail "权限不对 $1"; }
digest() { shasum -a 256 <"$1" | cut -d' ' -f1; }

no_han() {
    perl -CSDA -ne 'exit 1 if /\p{Han}/' "$1" || fail "出现了中文：$1"
}
