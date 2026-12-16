#!/bin/bash
# 只测试安装流程。临时家目录、模拟编译器和后台，不调用系统的启动服务。
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
export PATH="$base/bin:/usr/bin:/bin"
mkdir "$base/bin"
cat > "$base/bin/go" <<'GO'
#!/bin/bash
if [ "$1" = env ]; then echo go1.99; exit 0; fi
while [ "$1" != -o ]; do
  case "$1" in *main.build=*) echo "${1##*=}" > "$HOME/build";; esac
  shift
done
cp "$HOME/mock" "$2"
GO
cat > "$base/bin/nc" <<'NC'
#!/bin/bash
test -f "$HOME/live"
NC
cat > "$base/bin/launchctl" <<'LAUNCH'
#!/bin/bash
case "$1" in
  print) test -f "$HOME/live" || exit 113 ;;
  bootstrap) echo old > "$HOME/live" ;;
  *) exit 1 ;;
esac
LAUNCH
chmod +x "$base/bin/"*
for scenario in normal legacy busy bootout init_error stopped interrupted; do
  export scenario HOME="$base/$scenario" HIVELAN_HOME="$base/$scenario/state"
  bin="$HOME/.local/bin"
  plist="$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
  mkdir -p "$bin" "$HIVELAN_HOME" "$(dirname "$plist")"
  cat > "$HOME/mock" <<'MOCK'
#!/bin/bash
echo "$*" >> "$HOME/calls"
case "$1" in
  init)
    case "$*" in *--invite-stdin*) read -r invite; [ "$invite" = sample ] || exit 1;; esac
    case "$*" in *--check*) exit 0;; esac
    echo new > "$HIVELAN_HOME/config.json"
    if [ "$scenario" = init_error ]; then exit 1; fi ;;
  maintenance)
    if [ "$2" = on ] && [ "$scenario" = busy ]; then exit 1; fi ;;
  down)
    rm -f "$HOME/live" "$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
    if [ "$scenario" = bootout ]; then exit 1; fi ;;
  up) cp "$HOME/build" "$HOME/live" ;;
  status)
    build=$(cat "$HOME/live") || exit 1
    if [ "$2" = -build ]; then
      if [ "$scenario" = legacy ] && [ "$build" = old ]; then exit 2; fi
      echo "$build"
    elif [ "$scenario" = legacy ]; then
      echo "{\"build\":\"$build\",\"role\":\"helper\"}"
    else
      echo "{\"build\":\"$build\",\"role\":\"helper\",\"maintenance\":false}"
    fi ;;
esac
MOCK
  chmod +x "$HOME/mock"
  cp "$HOME/mock" "$bin/hivelan"
  echo old > "$HIVELAN_HOME/config.json"
  if [ "$scenario" != stopped ]; then echo old > "$HOME/live"; echo original > "$plist"; fi
  if [ "$scenario" = interrupted ]; then echo stage > "$HIVELAN_HOME/install-stage"; fi
  for i in 1 2 3 4 manual; do
    dir="$HIVELAN_HOME/install-backup-000$i"
    mkdir "$dir"
    if [ "$i" != manual ]; then
      cp "$HOME/mock" "$dir/hivelan"
      touch "$dir/config.json" "$dir/.hivelan-backup-complete"
    fi
  done
  args=()
  if [ "$scenario" = normal ]; then args+=(--invite-stdin); fi
  rc=0
  bash "$ROOT/scripts/install.sh" ${args[@]+"${args[@]}"} <<< sample > "$HOME/output" 2>&1 || rc=$?
  case "$scenario" in
    normal|legacy|stopped)
      test "$rc" = 0
      test "$(find "$HIVELAN_HOME" -name .hivelan-backup-complete | wc -l | tr -d ' ')" = 3
      test -d "$HIVELAN_HOME/install-backup-000manual"
      if [ "$scenario" = stopped ]; then test ! -f "$HOME/live"; else cmp "$HOME/live" "$HOME/build"; fi
      if [ "$scenario" = normal ]; then
        grep -q 'maintenance on' "$HOME/calls"
        grep -q -- '--invite-stdin' "$HOME/calls"
        if grep -q sample "$HOME/calls"; then exit 1; fi
      fi ;;
    interrupted)
      test "$rc" != 0
      grep -q '上次安装还没完成' "$HOME/output"
      test ! -f "$HOME/calls" ;;
    *)
      test "$rc" != 0
      grep -qx old "$HOME/live"
      grep -qx old "$HIVELAN_HOME/config.json"
      grep -qx original "$plist"
      test ! -f "$HIVELAN_HOME/install-stage"
      if [ "$scenario" = busy ]; then
        grep -q 'maintenance off' "$HOME/calls"
        if grep -q down "$HOME/calls"; then exit 1; fi
      fi ;;
  esac
  echo "$scenario 通过"
done
