#!/bin/bash
# 只测试安装流程。临时家目录、模拟编译器和后台，不调用系统的启动服务。
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
real_go=$(command -v go || echo "$HOME/.hivelan/go/bin/go")
(cd "$ROOT/hivelan" && "$real_go" build -o "$base/client" .)
export PATH="$base/bin:/usr/bin:/bin"
mkdir "$base/bin"
cat > "$base/bin/go" <<'GO'
#!/bin/bash
if [ "$1" = env ]; then echo go1.99; exit 0; fi
if [ -f "$HOME/no-build" ]; then exit 1; fi
if [ "$scenario" = race ]; then sleep 1; fi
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
  print) test -f "$HOME/live" || exit 113
    if [ "$scenario" = foreign ] && [ "$(cat "$HOME/live")" != old ]; then echo other; exit 0; fi
    printf '\tprogram = %s\n\tpid = 99999999\n\t\t--instance=test\n\t\t--install=%s\n' "$HOME/.local/bin/hivelan" "$(cat "$HOME/live")" ;;
  bootout) test -f "$HIVELAN_HOME/install-pending" || exit 1
    echo bootout >> "$HOME/calls"
    rm -f "$HOME/live" "$HOME/maint" ;;
  bootstrap) echo old > "$HOME/live" ;;
  *) exit 1 ;;
esac
LAUNCH
chmod +x "$base/bin/"*
for scenario in normal legacy race empty replaced accepted busy bootout init_error stopped interrupted hung mismatch restart foreign; do
  export scenario HOME="$base/$scenario" HIVELAN_HOME="$base/$scenario/state"
  bin="$HOME/.local/bin"
  plist="$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
  mkdir -p "$bin" "$HIVELAN_HOME" "$(dirname "$plist")"
  cat > "$HOME/mock" <<'MOCK'
#!/bin/bash
echo "$*" >> "$HOME/calls"
case "$1" in
  version)
    if [ "$scenario" = replaced ] && [ ! -f "$HOME/interrupted" ]; then
      touch "$HOME/interrupted"
      kill -KILL "$PPID"
      exit 1
    fi
    echo "hivelan test $(cat "$HOME/build")" ;;
  init)
    case "$*" in *--invite-stdin*) read -r invite; [ "$invite" = sample ] || exit 1;; esac
    case "$*" in *--check*) exit 0;; esac
    echo '{"role":"helper"}' > "$HIVELAN_HOME/config.json"
    if [ "$scenario" = init_error ]; then exit 1; fi ;;
  maintenance)
    if [ "$2" = on ] && [ "$scenario" = busy ]; then exit 1; fi
    if [ "$2" = on ]; then touch "$HOME/maint"; else
      test ! -f "$HIVELAN_HOME/install-pending" || exit 1
      rm -f "$HOME/maint"
      if [ "$scenario" = accepted ] && [ ! -f "$HOME/interrupted" ]; then
        touch "$HOME/interrupted"
        kill -KILL "$PPID"
        exit 1
      fi
    fi ;;
  down)
    rm -f "$HOME/live" "$HOME/maint" "$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
    if [ "$scenario" = bootout ]; then exit 1; fi ;;
  up) cmp "$HOME/build" "$HIVELAN_HOME/install-pending" || exit 1
    cp "$HOME/build" "$HOME/live"
    touch "$HOME/maint"
    echo "<string>--install=$(cat "$HOME/build")</string>" > "$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
    if [ "$scenario" = restart ] && [ ! -f "$HOME/interrupted" ]; then
      touch "$HOME/interrupted"
      kill -KILL "$PPID"
      exit 1
    fi
    if [ "$scenario" = hung ]; then exit 1; fi ;;
  status)
    build=$(cat "$HOME/live") || exit 1
    if [ "$2" = -build ]; then
      if [ "$scenario" = legacy ] && [ "$build" = old ]; then exit 2; fi
      echo "$build"
    elif [ "$scenario" = legacy ] && [ "$build" = old ]; then
      echo "{\"build\":\"$build\",\"role\":\"helper\"}"
    else
      maintenance=false
      test ! -f "$HOME/maint" || maintenance=true
      role=helper
      if [ "$build" != old ]; then
        if [ "$scenario" = mismatch ]; then role=main; fi
        if [ "$scenario" = hung ]; then exit 1; fi
      fi
      echo "{\"build\":\"$build\",\"role\":\"$role\",\"pid\":99999999,\"instance\":\"test\",\"maintenance_proto\":2,\"maintenance\":$maintenance}"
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
  if [ "$scenario" = race ] || [ "$scenario" = empty ]; then
    mkdir "$bin/.hivelan-install.lock"
    if [ "$scenario" = race ]; then
      echo 99999999 > "$bin/.hivelan-install.lock/pid"
      bash "$ROOT/scripts/install.sh" > "$HOME/other" 2>&1 &
      other=$!
    fi
  fi
  args=()
  if [ "$scenario" = normal ]; then args+=(--invite-stdin); fi
  rc=0
  bash "$ROOT/scripts/install.sh" ${args[@]+"${args[@]}"} <<< sample > "$HOME/output" 2>&1 || rc=$?
  if [ "$scenario" = race ]; then
    other_rc=0
    wait "$other" || other_rc=$?
    test "$((rc + other_rc))" = 1
    grep -q '另一个 HiveLAN' "$HOME/output" "$HOME/other"
    test "$(grep -cx down "$HOME/calls")" = 1
    rc=0
  fi
  if [ "$scenario" = replaced ] || [ "$scenario" = accepted ]; then
    test "$rc" != 0
    test -f "$HIVELAN_HOME/install-stage"
    if [ "$scenario" = replaced ]; then
      cmp "$HOME/build" "$HIVELAN_HOME/install-pending"
      rm "$HIVELAN_HOME/install-pending" # 兼容上版漏写标记
      "$base/client" doctor > "$HOME/doctor"
      grep -q '~/.local/bin/hivelan doctor' "$HOME/doctor"
      if grep -q 'hivelan up' "$HOME/doctor"; then exit 1; fi
      for action in up down; do
        if "$base/client" "$action" > "$HOME/error" 2>&1; then exit 1; fi
        grep -q '继续恢复' "$HOME/error"
      done
    else
      test ! -f "$HIVELAN_HOME/install-pending"
      rm "$HOME/live" "$plist"
    fi
    touch "$HOME/no-build"
    if bash "$ROOT/scripts/install.sh" >> "$HOME/output" 2>&1; then exit 1; fi
    grep -q '编译失败' "$HOME/output" || { cat "$HOME/output"; exit 1; }
    test ! -f "$HIVELAN_HOME/install-stage"
    if [ "$scenario" = accepted ]; then
      test ! -f "$HOME/live"
      grep -q helper "$HIVELAN_HOME/config.json"
      echo "$scenario 通过"
      continue
    fi
  fi
  if [ "$scenario" = restart ]; then
    test -f "$HIVELAN_HOME/install-stage"
    test -f "$HOME/maint"
    rc=0
    bash "$ROOT/scripts/install.sh" >> "$HOME/output" 2>&1 || rc=$?
    grep -q '已恢复原来的版本' "$HOME/output" || { cat "$HOME/output";exit 1; }
  fi
  case "$scenario" in
    normal|race|empty|legacy|stopped|restart)
      test "$rc" = 0 || { cat "$HOME/output";exit 1; }
      test ! -f "$HOME/maint"
      test ! -f "$HIVELAN_HOME/install-pending"
      test "$(find "$HIVELAN_HOME" -name .hivelan-backup-complete | wc -l | tr -d ' ')" = 3
      test -d "$HIVELAN_HOME/install-backup-000manual"
      if [ "$scenario" = stopped ]; then test ! -f "$HOME/live"; else cmp "$HOME/live" "$HOME/build"; fi
      if [ "$scenario" = normal ]; then
        grep -q 'maintenance on' "$HOME/calls"
        grep -q -- '--invite-stdin' "$HOME/calls"
        if grep -q sample "$HOME/calls"; then exit 1; fi
      fi ;;
    foreign)
      test "$rc" != 0
      test -f "$HIVELAN_HOME/install-stage"
      test -f "$HIVELAN_HOME/install-pending"
      if grep -qx bootout "$HOME/calls"; then exit 1; fi ;;
    interrupted)
      test "$rc" != 0
      grep -q '上次安装还没完成' "$HOME/output"
      test ! -f "$HOME/calls" ;;
    *)
      test "$rc" != 0
      if [ "$scenario" = hung ] || [ "$scenario" = mismatch ]; then grep -qx bootout "$HOME/calls"; fi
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

# 旧版没有 PID 和实例字段。用真实监听进程检查归属，模拟停机失败后还要恢复接活。
export HOME="$base/legacy-http" HIVELAN_HOME="$base/legacy-http/state"
mkdir -p "$HIVELAN_HOME"
touch "$HIVELAN_HOME/token"
cat > "$base/bin/launchctl" <<'LAUNCH'
#!/bin/bash
case "$1" in
  print) echo "pid = $listener" ;;
  bootout) echo bootout >> "$HOME/events"; exit 1 ;;
  *) exit 1 ;;
esac
LAUNCH
/usr/bin/perl -MIO::Socket::INET -e '
  $SIG{TERM}=sub{exit 0};
  alarm 20;
  my $s=IO::Socket::INET->new(LocalAddr=>"127.0.0.1",LocalPort=>0,Proto=>"tcp",Listen=>10) or die;
  open my $cfg, ">", "$ENV{HIVELAN_HOME}/config.json" or die;
  print $cfg qq({"web_port":), $s->sockport(), "}";
  close $cfg;
  my $paused="false";
  while (my $c=$s->accept()) {
    my $req=<$c> or next;
    my $n=0;
    while (<$c>) { last if /^\r?\n$/; $n=$1 if /^Content-Length: (\d+)/i }
    my $body="";
    read($c,$body,$n) if $n;
    my $response=qq({"build":"old","paused":$paused,"computers":[{"self":true,"info":{"running":0}}]});
    if ($req =~ m{^POST /api/pause }) {
      $paused=$body =~ /true/ ? "true" : "false";
      open my $log, ">>", "$ENV{HOME}/events" or die;
      print $log "$paused\n";
      close $log;
      $response=qq({"ok":true});
    }
    print $c "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: ".length($response)."\r\n\r\n$response";
    close $c;
  }
' &
export listener=$!
trap 'kill "$listener" 2>/dev/null || true; rm -rf "$base"' EXIT
for _ in $(seq 1 100); do
  if [ -s "$HIVELAN_HOME/config.json" ]; then break; fi
  sleep 0.05
done
test -s "$HIVELAN_HOME/config.json"
if listener=$$ "$base/client" down > "$HOME/output" 2>&1; then exit 1; fi
test ! -e "$HOME/events"
if "$base/client" down > "$HOME/output" 2>&1; then exit 1; fi
printf '%s\n' true bootout false | cmp - "$HOME/events" || { cat "$HOME/output"; exit 1; }
kill "$listener"
wait "$listener" || true
trap 'rm -rf "$base"' EXIT
echo "旧版进程核对、暂停、停机失败后恢复接活，通过"

# 真实客户端和 TCP 监听器，模拟启动项。先占用随机端口，bootstrap 时才开始监听。
export HOME="$base/silent" HIVELAN_HOME="$base/silent/state"
mkdir -p "$HIVELAN_HOME"
touch "$HIVELAN_HOME/token" # 空文件，不使用真实凭据
cat > "$base/bin/launchctl" <<'LAUNCH'
#!/bin/bash
case "$1" in
  print) exit 113 ;;
  bootstrap) touch "$HOME/start" ;;
  *) exit 1 ;;
esac
LAUNCH
/usr/bin/perl -MIO::Socket::INET -e '
  $SIG{TERM}=sub{exit 0};
  alarm 45;
  my $s = IO::Socket::INET->new(LocalAddr=>"127.0.0.1",LocalPort=>0,Proto=>"tcp") or die;
  open my $cfg, ">", "$ENV{HIVELAN_HOME}/config.json" or die;
  print $cfg qq({"web_port":), $s->sockport(), "}";
  close $cfg;
  until (-e "$ENV{HOME}/start") { select undef,undef,undef,0.02 }
  $s->listen(32) or die;
  my @clients;
  while (my $client=$s->accept()) {
    push @clients,$client;
    my $line=<$client>;
    open my $log, ">>", "$ENV{HOME}/requests" or die;
    print $log $line;
    close $log;
  }
' &
listener=$!
trap 'kill "$listener" 2>/dev/null || true; rm -rf "$base"' EXIT
for _ in $(seq 1 100); do
  if [ -s "$HIVELAN_HOME/config.json" ]; then break; fi
  sleep 0.05
done
test -s "$HIVELAN_HOME/config.json"
start=$SECONDS
rc=0
/usr/bin/perl -e 'alarm 38; exec @ARGV' "$base/client" up > "$HOME/output" 2>&1 || rc=$?
elapsed=$((SECONDS-start))
test "$rc" = 1 && test "$elapsed" -ge 28 && test "$elapsed" -le 35 || { cat "$HOME/output"; exit 1; }
test "$(grep -c '^GET /api/health ' "$HOME/requests")" -gt 2
grep -q '没启动起来' "$HOME/output"
echo "端口接收连接但不返回 HTTP，${elapsed} 秒结束核验，通过"
