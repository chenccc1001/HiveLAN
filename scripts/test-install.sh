#!/bin/bash
# 只测试安装流程。临时家目录、模拟编译器和后台，不调用系统的启动服务。
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
if ! real_go=$(command -v go); then
  for candidate in "$HOME/.local/go/bin/go" "$HOME/.hivelan/go/bin/go" /opt/homebrew/bin/go /usr/local/go/bin/go /usr/local/bin/go; do
    if [ -f "$candidate" ] && [ -x "$candidate" ]; then
      real_go=$candidate
      break
    fi
  done
  if [ -z "$real_go" ]; then
    echo "找不到 Go 编译器，请安装 Go 并将 go 加入 PATH 后再运行安装测试。" >&2
    exit 1
  fi
fi
(cd "$ROOT/hivelan" && "$real_go" build -o "$base/client" .)
# 从历史提交编译原版 CLI，确保离线解绑确实绕过新版安装锁。
for rev in c3018dc 236e1a0 3bc7825 00e0908; do
  mkdir "$base/$rev"
  git -C "$ROOT" archive "$rev" hivelan | tar -xf - -C "$base/$rev"
  (cd "$base/$rev/hivelan" && "$real_go" build -o "$base/client-$rev" .)
done
cp "$base/client-c3018dc" "$base/old-client"

# 精确插在 down 读设置之后、恢复暂停之前。真实旧版只接触临时家目录。
cp -R "$ROOT/hivelan" "$base/current"
# 只给临时源码插入同步点，两个旧版可执行文件保持原样。
sed -i '' -e '/if err := os.Rename(path, old);/i\
        legacyBarrier("移走前")
' -e '/if !configUnchanged(old, expected)/i\
        legacyBarrier("发布前")
' "$base/current/config.go"
cat > "$base/current/down_race_test.go" <<'TEST'
package main

import (
	"bytes"
	"os"
	"os/exec"
	"syscall"
	"testing"
)

func TestDownLegacyUnpair(t *testing.T) {
	for _, rev := range []string{"236e1a0", "3bc7825", "00e0908"} {
		t.Run(rev, func(t *testing.T) {
			home := t.TempDir()
			t.Setenv("HOME", home)
			t.Setenv("HIVELAN_HOME", home)
			before := []byte(`{"role":"helper","main_id":"main","bound_sid":"first","web_port":0,"paused":true}`)
			next := bytes.Replace(before, []byte("true"), []byte("false"), 1)
			if err := os.WriteFile(configPath(), before, 0600); err != nil {
				t.Fatal(err)
			}
			release, err := lockSettings("down")
			if err != nil {
				t.Fatal(err)
			}
			defer release()
			out, unpair := exec.Command("../client-"+rev, "unpair").CombinedOutput()
			after, err := os.ReadFile(configPath())
			if err != nil {
				t.Fatal(err)
			}
			resume := restoreLegacyPause(before, next)
			got, err := os.ReadFile(configPath())
			if err != nil {
				t.Fatal(err)
			}
			if rev == "00e0908" {
				if unpair == nil || !bytes.Contains(out, []byte("安装")) || resume != nil || !bytes.Equal(got, next) {
					t.Fatal("新版未按锁互斥或暂停开关没恢复")
				}
			} else if unpair != nil || bytes.Contains(after, []byte("main_id")) || resume == nil || !bytes.Equal(got, after) {
				t.Fatal("旧版解绑没有保留或未报告冲突", unpair, resume)
			}
		})
	}
}

// 旧版依次读取任务环境、本机客户端设置、停机检查、解绑副本。最后一次读到完整内容后
// 暂不给 EOF，等新版验收并退出维护才让原版 CLI 继续执行 Save。
var legacyBarrier = func(string) {}

func TestLateLegacyUnpair(t *testing.T) {
	for _, point := range []string{"保存前", "移走前", "发布前"} {
		t.Run(point, func(t *testing.T) {
			testLateLegacyUnpair(t, point)
		})
	}
}

func testLateLegacyUnpair(t *testing.T, point string) {
	for _, rev := range []string{"236e1a0", "3bc7825"} {
		t.Run(rev, func(t *testing.T) {
			home := t.TempDir()
			t.Setenv("HOME", home)
			t.Setenv("HIVELAN_HOME", home)
			before := []byte(`{"schema":7,"role":"helper","main_id":"main","bound_sid":"first","web_port":0}`)
			path := configPath()
			must := func(err error) {
				t.Helper()
				if err != nil {
					t.Fatal(err)
				}
			}
			must(syscall.Mkfifo(path, 0600))
			cmd := exec.Command("../client-"+rev, "unpair")
			must(cmd.Start())
			defer cmd.Process.Kill()
			for i := 0; i < 4; i++ {
				pipe, err := os.OpenFile(path, os.O_WRONLY, 0)
				must(err)
				_, err = pipe.Write(before)
				must(err)
				must(os.Remove(path))
				if i < 3 {
					must(syscall.Mkfifo(path, 0600))
					must(pipe.Close())
					continue
				}
				must(os.WriteFile(path, before, 0600))
				cfg, err := loadConfig()
				must(err)
				runner := NewJobRunner(cfg)
				must(runner.maintain(true))
				if !cfg.canAcceptFrom("main") {
					t.Fatal("验收前绑定无效")
				}
				must(runner.maintain(false))
				var after []byte
				legacyBarrier = func(at string) {
					if at != point {
						return
					}
					legacyBarrier = func(string) {}
					must(pipe.Close())
					must(cmd.Wait())
					after, err = os.ReadFile(path)
					must(err)
					if bytes.Contains(after, []byte("main_id")) {
						t.Fatal("旧版没有解除")
					}
				}
				defer func() { legacyBarrier = func(string) {} }()
				legacyBarrier("保存前")
				if point != "保存前" || rev == "236e1a0" {
					if cfg.setPaused(true) != errConfigChanged || after == nil {
						t.Fatal("未在指定位置发现解绑冲突")
					}
				}
				_, err = runner.Submit(JobRequest{Agent: "codex", Prompt: "demo"}, Caller{ID: "main"}, Info{})
				if err == nil || cfg.canAcceptFrom("main") || cfg.snapshot().MainID != "" {
					t.Fatal("迟写后仍保留授权")
				}
				got, err := os.ReadFile(path)
				must(err)
				if !bytes.Equal(got, after) {
					t.Fatal("旧绑定被写回")
				}
				must(cfg.setPaused(true))
				again, err := loadConfig()
				must(err)
				if again.MainID != "" || !again.Paused {
					t.Fatal("重启未保留解绑")
				}
				must(os.WriteFile(path, before, 0600))
				again, err = loadConfig()
				must(err)
				if again.canAcceptFrom("main") || !unpairedBefore("main", "first") {
					t.Fatal("恢复旧设置后绑定复活")
				}
			}
		})
	}
}
TEST
(cd "$base/current" && "$real_go" test -count=1 -v -timeout 45s -run '^Test(Down|Late)LegacyUnpair$' .)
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
    program="$HOME/.local/bin/hivelan"
    if [ "$scenario" = mismatch ]; then program="$(cd "$HOME/.local/bin" && pwd -P)/hivelan"; fi
    printf '\tprogram = %s\n\tpid = 99999999\n\t\t--instance=test\n\t\t--install=%s\n' "$program" "$(cat "$HOME/live")" ;;
  bootout) test -f "$HIVELAN_HOME/install-pending" || exit 1
    echo bootout >> "$HOME/calls"
    rm -f "$HOME/live" "$HOME/maint" ;;
  bootstrap) echo old > "$HOME/live"
    if [ "$scenario" = restart_cleanup ]; then
      echo '{"role":"helper","paused":false}' > "$HIVELAN_HOME/config.json"
      kill -KILL "$(ps -o ppid= -p "$PPID" | tr -d ' ')"
    fi ;;
  *) exit 1 ;;
esac
LAUNCH
cat > "$base/bin/mv" <<'MOVE'
#!/bin/bash
case "$scenario:$2" in
  forward_unpair:*/config.before-replace|during_unpair:*/config.json.new-from-failed-install|cut_unpair:*/config.json.new-from-failed-install)
    # 已通过安装器最后一次检查。模拟仍在运行的旧 CLI，此刻才写入解绑决定。
    "$HOME/old-cli" unpair > "$HOME/unpaired" || exit 1
    cp "$1" "$HOME/after" || exit 1 ;;
esac
case "$scenario:$2" in
  cut_forward:*/config.before-replace|cut_rollback:*/config.json.new-from-failed-install|cut_unpair:*/config.json.new-from-failed-install)
    /bin/mv "$@" || exit 1
    kill -KILL "$PPID"; exit 1 ;;
esac
case "$scenario:$1" in
  early_backup:-f|early_stopping:-f|early_installed:-f|early_verified:-f|no_plist:-f)
    phase=${scenario#early_}
    if [ "$scenario" = no_plist ]; then phase=stopping; fi
    if [ "$3" = "$HIVELAN_HOME/install-stage" ] && [ "$(sed -n '2p' "$2")" = "$phase" ] && [ ! -e "$HOME/interrupted" ]; then
      touch "$HOME/interrupted"
      /bin/mv "$@" || exit 1
      kill -KILL "$PPID"; exit 1
    fi ;;
  old_unpair:*/.hivelan.new) kill -KILL "$PPID"; exit 1 ;;
  rollback_unpair:*/.hivelan.restore)
    /bin/mv "$@" || exit 1
    kill -KILL "$PPID"; exit 1 ;;
esac
exec /bin/mv "$@"
MOVE
chmod +x "$base/bin/"*
# 旧 v2 已有设置，替换中断。仅 JSON 空白不同可继续，保留当前文件。
for scenario in v2_whitespace v2_string v2_unpair v2_invalid v2_cut_keep; do
  export scenario HOME="$base/$scenario" HIVELAN_HOME="$base/$scenario/state"
  bk="$HIVELAN_HOME/install-backup-1.test"
  cfg="$HIVELAN_HOME/config.json"
  stage="$HIVELAN_HOME/install-stage"
  pending="$HIVELAN_HOME/install-pending"
  mkdir -p "$bk" "$HOME/.local/bin" "$HOME/Library/LaunchAgents"
  cp "$base/old-client" "$bk/hivelan"
  cp "$base/client" "$HOME/.local/bin/hivelan"
  touch "$bk/.hivelan-backup-complete"
  echo '{"role":"helper"}' > "$bk/config.json"
  echo '{ "role": "helper" }' > "$cfg"
  running=1
  case "$scenario" in
    v2_whitespace) running=0 ;;
    v2_string) echo '{"role":"hel per"}' > "$cfg" ;;
    v2_unpair|v2_cut_keep) echo '{"role":"helper","main_id":"main"}' > "$bk/config.json" ;;
    v2_invalid) echo '{"role":helper}' > "$bk/config.json"; echo '{"role": helper}' > "$cfg" ;;
  esac
  cp "$cfg" "$HOME/current"
  cp "$bk/config.json" "$HOME/original"
  printf '%s\n' v2 replacing "$bk" "$running" helper old 1 1 0 dev helper > "$stage"
  echo dev > "$pending"
  if [ "$scenario" = v2_whitespace ]; then
    bash "$ROOT/scripts/install.sh" --recover > "$HOME/output"
    bash "$ROOT/scripts/install.sh" --recover >> "$HOME/output"
    cmp "$bk/hivelan" "$HOME/.local/bin/hivelan"
  else
    for attempt in 1 2; do
      if bash "$ROOT/scripts/install.sh" --recover > "$HOME/output"; then exit 1; fi
      grep -q -- '--keep-current' "$HOME/output"
      test -f "$stage" && test -f "$pending"
      cmp "$cfg" "$HOME/current"
    done
    echo foreign > "$pending"
    if bash "$ROOT/scripts/install.sh" --recover --keep-current >/dev/null; then exit 1; fi
    grep -qx foreign "$pending"
    echo dev > "$pending"
    if [ "$scenario" = v2_cut_keep ]; then
      ln "$stage" "$bk/install-stage.kept"
      rm "$pending"
      bash "$ROOT/scripts/install.sh" --recover > "$HOME/output"
    else
      bash "$ROOT/scripts/install.sh" --recover --keep-current > "$HOME/output"
    fi
    test -f "$bk/install-stage.kept"
    test ! -e "$bk/.hivelan-backup-complete"
    cmp "$base/client" "$HOME/.local/bin/hivelan"
  fi
  test ! -e "$HOME/live"
  test ! -e "$stage"
  test ! -e "$pending"
  cmp "$cfg" "$HOME/current"
  cmp "$bk/config.json" "$HOME/original"
  echo "$scenario 通过"
done

# lock_write_failure：PID 落盘中断后没有发布空锁，下一次恢复无需手工删锁。
(
  export HOME="$base/lock-failure" HIVELAN_HOME="$base/lock-failure/state"
  bin="$HOME/.local/bin"
  lock="$bin/.hivelan-install.lock"
  if (ulimit -f 0; bash "$ROOT/scripts/install.sh" --recover) >/dev/null 2>&1; then exit 1; fi
  test ! -e "$lock"
  test -z "$(find "$bin" -name '.hivelan-install.tmp.*')"
  bash "$ROOT/scripts/install.sh" --recover >/dev/null
  test ! -e "$lock"
  echo '{"role":"helper","web_port":0}' > "$HIVELAN_HOME/config.json"
  if (ulimit -f 0; "$base/client" init) >/dev/null 2>&1; then exit 1; fi
  test ! -e "$lock"
  "$base/client" init >/dev/null
  test ! -e "$lock"
  # 无法核实的旧锁原样留给持有者，空 PID、夹有其他文件的目录都不能回收。
  mkdir "$lock"
  touch "$lock/pid"
  if bash "$ROOT/scripts/install.sh" --recover >/dev/null; then exit 1; fi
  test -f "$lock/pid" && test ! -s "$lock/pid"
  echo 99999999 > "$lock/pid"
  touch "$lock/unknown"
  if bash "$ROOT/scripts/install.sh" --recover >/dev/null; then exit 1; fi
  test -f "$lock/unknown"
  grep -qx 99999999 "$lock/pid"
)
echo "安装锁写入失败后恢复、保留归属不明的旧锁，通过"

(
  export scenario=down_cut HOME="$base/down cut" HIVELAN_HOME="$base/down cut/state"
  mkdir -p "$HIVELAN_HOME"
  cfg="$HIVELAN_HOME/config.json"
  saved="$HIVELAN_HOME/config.before-resume"
  echo '{"role":"helper","main_id":"main","web_port":0}' > "$saved"
  if "$base/client" init >/dev/null 2>&1; then exit 1; fi
  test ! -e "$cfg"
  bash "$ROOT/scripts/install.sh" --recover >/dev/null
  grep -q main_id "$cfg"
  mv "$cfg" "$saved"
  echo '{"role":"helper","web_port":0}' > "$cfg"
  bash "$HIVELAN_HOME/recover-install.sh" --recover >/dev/null
  if grep -q main_id "$cfg"; then exit 1; fi
  test ! -e "$saved"
  echo "down_cut 独立停机中断只补空位，通过"

  bk="$HIVELAN_HOME/install-backup-1.test"
  mkdir "$bk"
  printf '%s\n' v3 replacing "$bk" 0 '' '' 0 0 0 dev helper absent - > "$HIVELAN_HOME/install-stage"
  if bash "$ROOT/scripts/install.sh" --recover >/dev/null; then exit 1; fi
  bash "$HIVELAN_HOME/recover-install.sh" --recover --keep-current >/dev/null
  cmp "$cfg" "$bk/config.kept"
  test ! -e "$HIVELAN_HOME/install-stage"
  echo "fresh_conflict 首次安装冲突后保留当前设置，通过"
)

for scenario in early_verified early_installed reset_invite wrong_sid restart_cleanup records_error legacy_conflict early_checking early_backup early_stopping no_plist fresh_v2 cut_forward cut_rollback \
  forward_unpair during_unpair cut_unpair old_unpair rollback_unpair invalid normal legacy legacy_change \
  race empty fresh replaced accepted busy bootout init_error stopped interrupted hung mismatch restart foreign; do
  export scenario HOME="$base/$scenario" HIVELAN_HOME="$base/$scenario/state"
  bin="$HOME/.local/bin"
  plist="$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
  mkdir -p "$bin" "$HIVELAN_HOME" "$(dirname "$plist")"
  if [ "$scenario" = mismatch ]; then mv "$bin" "$HOME/physical"; ln -s "$HOME/physical" "$bin"; fi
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
    if [[ "$scenario" = reset_invite || "$scenario" = wrong_sid ]]; then HIVELAN_INSTALL=dev exec "$HOME/../client" "$@"; fi
    case "$*" in *--invite-stdin*) read -r invite; [ "$invite" = sample ] || exit 1;; esac
    case "$*" in *--check*) exit 0;; esac
    echo '{"role":"helper"}' > "$HIVELAN_HOME/config.json"
    if [[ "$scenario" = *_unpair ]] || [ "$scenario" = cut_rollback ]; then
      echo '{"role":"helper","main_id":"main","bound_sid":"first","web_port":0,"paused":true}' > "$HIVELAN_HOME/config.json"
    fi
    if [ "$scenario" = init_error ]; then exit 1; fi ;;
  maintenance)
    if [ "$2" = on ] && [ "$scenario" = busy ]; then exit 1; fi
    if [ "$2" = on ]; then
      touch "$HOME/maint"
      if [ "$scenario" = early_checking ]; then kill -KILL "$PPID"; exit 1; fi
    else
      if [ "$(cat "$HOME/live")" = old ]; then
        # 旧后台只认 v2，未知阶段也拒绝结束维护。
        [ "$(head -1 "$HIVELAN_HOME/install-stage")" = v2 ] || exit 1
        case "$(sed -n '2p' "$HIVELAN_HOME/install-stage")" in
          checking|backup|stopping|restarting|verified|installed) ;;
          *) exit 1 ;;
        esac
      fi
      test ! -f "$HIVELAN_HOME/install-pending" || exit 1
      rm -f "$HOME/maint"
      if [ "$scenario" = accepted ] && [ ! -f "$HOME/interrupted" ]; then
        touch "$HOME/interrupted"
        # maintenance 经限时包装器执行，模拟安装器本身被强制结束。
        kill -KILL "$(ps -o ppid= -p "$PPID" | tr -d ' ')"
        exit 1
      fi
    fi ;;
  down)
    rm -f "$HOME/live" "$HOME/maint" "$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
    if [ "$scenario" = legacy_conflict ]; then
      echo '{"role":"helper","paused":true}' > "$HIVELAN_HOME/config.json"
      exit 1
    fi
    if [ "$scenario" = legacy_change ]; then
      echo '{"role":"helper","paused":false,"mesh":false}' > "$HIVELAN_HOME/config.json"
    fi
    if [ "$scenario" = bootout ]; then exit 1; fi ;;
  up)
    if [ "$scenario" = no_plist ]; then
      [ "$(sed -n '2p' "$HIVELAN_HOME/install-stage")" = restarting ] || exit 1
      echo old > "$HOME/live"
      exit 0
    fi
    if [ "$scenario" = fresh ]; then kill -KILL "$PPID"; exit 1; fi
    if [[ "$scenario" = *_unpair ]] || [ "$scenario" = cut_rollback ]; then exit 1; fi
    cmp "$HOME/build" "$HIVELAN_HOME/install-pending" || exit 1
    cp "$HOME/build" "$HOME/live"
    touch "$HOME/maint"
    echo "<string>--install=$(cat "$HOME/build")</string>" > "$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
    if [[ "$scenario" = fresh_v2 || "$scenario" = restart ]] && [ ! -f "$HOME/interrupted" ]; then
      touch "$HOME/interrupted"
      kill -KILL "$PPID"
      exit 1
    fi
    if [[ "$scenario" = hung || "$scenario" = legacy_change || "$scenario" = restart_cleanup ]]; then exit 1; fi ;;
  status)
    build=$(cat "$HOME/live") || exit 1
    if [ "$scenario" = busy ] && [ -f "$HIVELAN_HOME/install-stage" ]; then sleep 2.7; fi
    if [ "$2" = -build ]; then
      if [ "$scenario" = legacy ] && [ "$build" = old ]; then exit 2; fi
      echo "$build"
    elif [[ "$scenario" = legacy* ]] && [ "$build" = old ]; then
      echo "{\"build\":\"$build\",\"role\":\"helper\",\"paused\":false}"
    else
      maintenance=false
      test ! -f "$HOME/maint" || maintenance=true
      role=helper
      if [ "$build" != old ]; then
        if [ "$scenario" = mismatch ]; then role=main; fi
        if [ "$scenario" = hung ]; then exit 1; fi
      fi
      sid=""
      if [ "$scenario" = reset_invite ]; then sid=1234abcd; fi
      ready=true
      if [ "$scenario" = records_error ]; then ready=false; fi
      echo "{\"build\":\"$build\",\"role\":\"$role\",\"invite_sid\":\"$sid\",\"pid\":99999999,\"instance\":\"test\",\"maintenance_proto\":2,\"records_ready\":$ready,\"maintenance\":$maintenance}"
    fi ;;
esac
MOCK
  chmod +x "$HOME/mock"
  if [ "$scenario" = invalid ]; then
    if printf '%s\n' invalid | bash "$ROOT/scripts/install.sh" --invite-stdin > "$HOME/output"; then exit 1; fi
    grep -q '检查没通过' "$HOME/output"
    test ! -e "$HIVELAN_HOME/install-helper"
    test ! -e "$HIVELAN_HOME/config.json"
    echo "无效邀请未写帮手标记，通过"
    continue
  fi
  if [[ "$scenario" != fresh* ]]; then
    cp "$HOME/mock" "$bin/hivelan"
    echo old > "$HIVELAN_HOME/config.json"
    if [[ "$scenario" != stopped && "$scenario" != early_installed ]]; then echo old > "$HOME/live"; echo original > "$plist"; fi
  fi
  if [[ "$scenario" = *_unpair ]]; then
    cp "$base/old-client" "$bin/hivelan"
    cp "$base/old-client" "$HOME/old-cli"
    echo '{"role":"helper","main_id":"main","bound_sid":"first","web_port":0}' > "$HIVELAN_HOME/config.json"
  fi
  if [ "$scenario" = no_plist ]; then rm "$plist"; fi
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
    if [ "$scenario" = empty ]; then
      # 早期安装器只有空目录锁，直到收到结束信号才释放。
      ( mkdir "$bin/.hivelan-install.lock" && touch "$HOME/ready"
        for _ in $(seq 1 200); do [ ! -e "$HOME/stop" ] || break; sleep 0.05; done
        rmdir "$bin/.hivelan-install.lock" ) &
      other=$!
      for _ in $(seq 1 100); do [ ! -e "$HOME/ready" ] || break; sleep 0.05; done
      test -e "$HOME/ready"
    else
      mkdir "$bin/.hivelan-install.lock"
      echo 99999999 > "$bin/.hivelan-install.lock/pid"
      bash "$ROOT/scripts/install.sh" > "$HOME/other" 2>&1 &
      other=$!
    fi
  fi
  args=()
  if [ "$scenario" = normal ] || [[ "$scenario" = fresh* ]]; then args+=(--invite-stdin); fi
  input=sample
  if [[ "$scenario" = reset_invite || "$scenario" = wrong_sid ]]; then
    echo '{"role":"helper","main_id":"oldmain","bound_sid":"first","web_port":0}' > "$HIVELAN_HOME/config.json"
    printf 'reset %032d\n' 1 > "$HIVELAN_HOME/revoked"
    args+=(--invite-stdin)
    input=$(/usr/bin/perl -e 'my $t=time+1200; my $s=""; while ($t) { $s=substr("0123456789abcdefghijklmnopqrstuvwxyz",$t%36,1).$s; $t=int($t/36) } printf "HL1.main.1234abcd.%032d.%s",1,$s')
  fi
  rc=0
  bash "$ROOT/scripts/install.sh" ${args[@]+"${args[@]}"} <<< "$input" > "$HOME/output" 2>&1 || rc=$?
  stage="$HIVELAN_HOME/install-stage"
  case "$scenario" in
    early_installed|early_verified)
      test "$rc" = 137
      test "$(sed -n '2p' "$stage")" = "${scenario#early_}"
      echo '{"role":"helper","paused":true}' > "$HOME/current"
      cp "$HOME/current" "$HIVELAN_HOME/config.json"
      if bash "$ROOT/scripts/install.sh" --recover > "$HOME/output"; then exit 1; fi
      grep -q -- '--keep-current' "$HOME/output"
      pending="$HIVELAN_HOME/install-pending"
      if [ "$scenario" = early_verified ]; then
        cmp "$HOME/build" "$pending"
        rm "$plist"
      else
        echo old > "$HOME/live"
      fi
      if bash "$ROOT/scripts/install.sh" --recover --keep-current >/dev/null; then exit 1; fi
      rm "$HOME/live"
      if [ "$scenario" = early_verified ]; then
        echo foreign > "$pending"
        if bash "$ROOT/scripts/install.sh" --recover --keep-current >/dev/null; then exit 1; fi
        grep -qx foreign "$pending"
        cp "$HOME/build" "$pending"
      fi
      bash "$ROOT/scripts/install.sh" --recover --keep-current >/dev/null
      cmp "$HOME/current" "$HIVELAN_HOME/config.json"
      cmp "$HOME/current" "$HIVELAN_HOME"/install-backup-*/config.kept
      test ! -e "$stage" && test ! -e "$HOME/live" || exit 1
      echo "$scenario 通过"
      continue ;;
    reset_invite|wrong_sid)
      if [ "$scenario" = wrong_sid ]; then
        test "$rc" != 0
        grep -qx bootout "$HOME/calls"
        grep -q oldmain "$HIVELAN_HOME/config.json"
      else
        test "$rc" = 0 || { cat "$HOME/output"; exit 1; }
        test "$(plutil -extract invite.sid raw -o - "$HIVELAN_HOME/config.json")" = 1234abcd
        test "$(plutil -extract pair_reset raw -o - "$HIVELAN_HOME/config.json")" = "$(printf '%032d' 1)"
      fi
      echo "$scenario 通过"
      continue ;;
    restart_cleanup)
      test "$rc" = 137
      test "$(sed -n '2p' "$stage")" = restarting
      grep -qx old "$HOME/live"
      cp "$HIVELAN_HOME/config.json" "$HOME/cleaned"
      echo foreign > "$HOME/live"
      if bash "$ROOT/scripts/install.sh" --recover >/dev/null; then exit 1; fi
      test -f "$stage"
      echo old > "$HOME/live"
      bash "$ROOT/scripts/install.sh" --recover > "$HOME/recover"
      test ! -e "$stage"
      grep -qx old "$HOME/live"
      cmp "$HIVELAN_HOME/config.json" "$HOME/cleaned"
      echo "$scenario 拒绝错误实例，保留已接管旧后台的设置，通过"
      continue ;;
    legacy_conflict)
      test "$rc" != 0
      test ! -e "$HOME/live"
      test ! -e "$plist"
      grep -q -- '--keep-current' "$HOME/output"
      bash "$ROOT/scripts/install.sh" --recover --keep-current >/dev/null
      test ! -e "$stage"
      test ! -e "$HOME/live"
      grep -q '"paused":true' "$HIVELAN_HOME/config.json"
      echo "$scenario 停机冲突后保持停机，通过"
      continue ;;
    early_*|no_plist)
      test "$rc" = 137
      test -f "$HOME/maint"
      test "$(head -1 "$stage")" = v2
      test "$(wc -l < "$stage")" -eq 11
      if [ "$scenario" = no_plist ]; then
        rm "$HOME/live"
      else
        test "$(sed -n '2p' "$stage")" = "${scenario#early_}"
      fi
      # 上一轮安装器留下的同阶段记录也必须能恢复。
      sed '1s/v2/v3/' "$stage" > "$stage.old"
      printf '%s\n' - - >> "$stage.old"
      if [ "$scenario" = early_checking ]; then
        # 旧后台在安装器请求维护之前就已重启，看到 v3 自行进入维护。
        sed -i '' '9s/1/0/' "$stage.old"
      fi
      /bin/mv "$stage.old" "$stage"
      bash "$ROOT/scripts/install.sh" --recover > "$HOME/recover"
      grep -qx 'maintenance off' "$HOME/calls"
      test ! -e "$HOME/maint"
      test ! -e "$stage"
      grep -qx old "$HOME/live"
      echo "$scenario 兼容旧后台，通过"
      continue ;;
    fresh_v2)
      test "$rc" = 137
      bk=$(sed -n '3p' "$stage")
      sed -n '1,11p' "$stage" | sed '1s/v3/v2/' > "$stage.old"
      /bin/mv "$stage.old" "$stage"
      cp "$HIVELAN_HOME/config.json" "$HOME/before"
      bash "$ROOT/scripts/install.sh" --recover > "$HOME/recover"
      grep -qx bootout "$HOME/calls"
      grep -q '指挥电脑复制新邀请' "$HOME/recover"
      test ! -e "$HOME/live"
      test ! -e "$stage"
      test ! -e "$HIVELAN_HOME/install-pending"
      test ! -e "$bin/hivelan"
      test ! -e "$HIVELAN_HOME/config.json"
      cmp "$HOME/before" "$bk/config.json.new-from-failed-install"
      if bash "$ROOT/scripts/install.sh" > "$HOME/output"; then exit 1; fi
      bash "$ROOT/scripts/install.sh" --invite-stdin <<< sample > "$HOME/output"
      cmp "$HOME/live" "$HOME/build"
      cmp "$HOME/before" "$bk/config.json.new-from-failed-install"
      echo "$scenario 首次安装保留设置并重新邀请，通过"
      continue ;;
    cut_forward|cut_rollback)
      test "$rc" = 137
      test ! -e "$HIVELAN_HOME/config.json"
      bash "$ROOT/scripts/install.sh" --recover > "$HOME/recover"
      grep -qx old "$HIVELAN_HOME/config.json"
      grep -qx old "$HOME/live"
      test ! -e "$stage"
      echo "$scenario 移走设置后中断，通过"
      continue ;;
  esac
  if [[ "$scenario" = *_unpair ]]; then
    test "$rc" != 0
    test "$(sed -n '2p' "$stage")" = replacing
    if [ "$scenario" = old_unpair ] || [ "$scenario" = rollback_unpair ]; then
      cmp "$base/old-client" "$bin/hivelan"
      grep -q '"main_id":"main"' "$HIVELAN_HOME/config.json"
      if [ "$scenario" = rollback_unpair ]; then
        # 旧程序重新出现时，配置已经回滚完毕。
        if grep -q '"paused":true' "$HIVELAN_HOME/config.json"; then exit 1; fi
      fi
      "$bin/hivelan" unpair > "$HOME/unpaired"
      cp "$HIVELAN_HOME/config.json" "$HOME/after"
    else
      cmp "$HOME/mock" "$bin/hivelan"
    fi
    grep -q '已解除配对' "$HOME/unpaired"
    if grep -q main_id "$HOME/after"; then exit 1; fi
    test ! -e "$HIVELAN_HOME/revoked"
    if bash "$ROOT/scripts/install.sh" --recover > "$HOME/recover"; then exit 1; fi
    grep -q '请复制给 AI' "$HOME/recover"
    cmp "$HOME/after" "$HIVELAN_HOME/config.json"
    test -f "$HIVELAN_HOME/install-stage"
    test -f "$HIVELAN_HOME/install-pending"
    test ! -e "$HOME/live"
    echo "$scenario 旧版解绑保留，暂停恢复，通过"
    bk=$(sed -n '3p' "$stage")
    grep -q -- '--keep-current' "$HOME/recover"
    echo foreign > "$HOME/live"
    if bash "$ROOT/scripts/install.sh" --recover --keep-current >/dev/null; then exit 1; fi
    rm "$HOME/live"
    bash "$ROOT/scripts/install.sh" --recover --keep-current > "$HOME/recover"
    test ! -e "$stage"
    test ! -e "$HIVELAN_HOME/install-pending"
    test ! -e "$HOME/live"
    test ! -e "$plist"
    test -f "$bk/install-stage.kept"
    cmp "$HOME/after" "$bk/config.kept"
    cmp "$HOME/after" "$HIVELAN_HOME/config.json"
    scenario=stopped bash "$ROOT/scripts/install.sh" > "$HOME/reinstall"
    test ! -e "$HOME/live"
    test ! -e "$stage"
    if grep -q main_id "$HIVELAN_HOME/config.json"; then exit 1; fi
    echo "$scenario 归档后重新安装，仍保留解绑，通过"
    continue
  fi
  if [ "$scenario" = race ]; then
    other_rc=0
    wait "$other" || other_rc=$?
    test "$((rc + other_rc))" = 1
    grep -q '另一个 HiveLAN' "$HOME/output" "$HOME/other"
    test "$(grep -cx down "$HOME/calls")" = 1
    rc=0
  fi
  if [ "$scenario" = fresh ]; then
    test "$rc" != 0
    test -f "$HIVELAN_HOME/install-stage"
    grep -q helper "$HIVELAN_HOME/config.json"
    "$base/client" doctor | grep -q -- 'install.sh --recover'
    touch "$HOME/no-build"
    bash "$ROOT/scripts/install.sh" --recover > "$HOME/recover"
    grep -q '指挥电脑复制新邀请' "$HOME/recover"
    test ! -e "$HIVELAN_HOME/install-stage"
    test ! -e "$bin/hivelan"
    if bash "$ROOT/scripts/install.sh" > "$HOME/output"; then exit 1; fi
    grep -q '指挥电脑复制新邀请' "$HOME/output"
    if "$base/client" init > "$HOME/error" 2>&1; then exit 1; fi
    grep -q '指挥电脑复制新邀请' "$HOME/error"
    test ! -e "$HIVELAN_HOME/config.json"
    echo "全新帮手中断后仅恢复、保留角色，通过"
    continue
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
      for action in up down init unpair run; do
        if "$base/client" "$action" > "$HOME/error" 2>&1; then exit 1; fi
        grep -q '继续恢复' "$HOME/error"
      done
    else
      test ! -f "$HIVELAN_HOME/install-pending"
      rm "$HOME/live" "$plist"
      if bash "$ROOT/scripts/install.sh" --recover --keep-current >/dev/null; then exit 1; fi
      test -f "$stage"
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
    empty)
      test "$rc" != 0
      grep -q '旧安装器' "$HOME/output"
      test ! -e "$HOME/build"
      test -d "$bin/.hivelan-install.lock"
      touch "$HOME/stop"
      wait "$other" ;;
    legacy_change)
      test "$rc" != 0
      grep -qx old "$HOME/live"
      grep -q '"paused":false,"mesh":false' "$HIVELAN_HOME/config.json"
      grep -qx old "$HIVELAN_HOME"/install-backup-*/config.before-stop
      test ! -e "$HIVELAN_HOME/install-stage" ;;
    normal|race|legacy|stopped|restart)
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
      if grep -qx bootout "$HOME/calls"; then exit 1; fi
      printf -v recover 'bash %q --recover' "$HIVELAN_HOME/recover-install.sh"
      grep -Fxq "$recover" "$HOME/output"
      cmp "$ROOT/scripts/install.sh" "$HIVELAN_HOME/recover-install.sh"
      (cd "$HOME" && scenario=hung bash -c "$recover" > "$HOME/recover")
      test ! -e "$stage"
      grep -qx old "$HOME/live" ;;
    interrupted)
      test "$rc" != 0
      grep -q '上次安装还没完成' "$HOME/output"
      test ! -f "$HOME/calls" ;;
    *)
      test "$rc" != 0
      if [[ "$scenario" = hung || "$scenario" = mismatch || "$scenario" = records_error ]]; then grep -qx bootout "$HOME/calls"; fi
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

# 独立 init 在等输入时被结束。下个命令只回收已退出进程的锁。
(
  export HOME="$base/cli" HIVELAN_HOME="$base/cli/state"
  lock="$HOME/.local/bin/.hivelan-install.lock"
  mkdir -p "$HIVELAN_HOME" "$lock"
  echo '{"role":"helper","web_port":0}' > "$HIVELAN_HOME/config.json"
  "$base/client" doctor > "$HOME/doctor"
  grep -q -- '--recover' "$HOME/doctor"
  if grep -q 'hivelan up' "$HOME/doctor"; then exit 1; fi
  rmdir "$lock"
  mkfifo "$HOME/input"
  exec 8<>"$HOME/input"
  "$base/client" init --invite-stdin <&8 &
  child=$!
  for _ in $(seq 1 100); do [ ! -s "$lock/pid" ] || break; sleep 0.05; done
  kill -KILL "$child"
  wait "$child" 2>/dev/null || true
  test "$(cat "$lock/pid")" = "$child"
  "$base/client" init
  test ! -e "$lock"
)
echo "独立命令中断后回收目录锁，通过"

# 用真实客户端检查安装器传下来的系统锁。单独伪造环境变量不能放行。
(
  export HOME="$base/locked" HIVELAN_HOME="$base/locked/state" HIVELAN_INSTALL=dev
  mkdir -p "$HOME/.local/bin/.hivelan-install.lock" "$HIVELAN_HOME"
  echo '{"role":"helper","web_port":0}' > "$HIVELAN_HOME/config.json"
  printf '%s\n' v2 replacing backup 0 helper old 1 1 0 dev helper > "$HIVELAN_HOME/install-stage"
  echo dev > "$HIVELAN_HOME/install-pending"
  exec 9>>"$HOME/.local/bin/.hivelan-install.flock"
  /usr/bin/perl -e 'open my $lock, ">&=9" or die; flock($lock, 6) or die'
  if "$base/client" init 9>&- > "$HOME/error" 2>&1; then exit 1; fi
  grep -q -- '--recover' "$HOME/error"
  "$base/client" init
  grep -q '"schema"' "$HIVELAN_HOME/config.json"
)
echo "真实客户端共用安装锁，通过"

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
    my $response=qq({"build":"old","paused":$paused,"role":"helper","main_id":"main","pair_pending":true,"computers":[{"self":true,"info":{"running":0,"agents":[{"name":"codex","allowed":true,"installed":true,"logged_in":"yes"}]}}]});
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
"$base/client" doctor > "$HOME/doctor"
grep -q '等指挥电脑确认' "$HOME/doctor"
if grep -q '可以接活' "$HOME/doctor"; then exit 1; fi
if listener=$$ "$base/client" down > "$HOME/output" 2>&1; then exit 1; fi
test ! -e "$HOME/events"
if "$base/client" down > "$HOME/output" 2>&1; then exit 1; fi
test "$(grep -c '旧版无法确认外派是否结束' "$HOME/output")" = 1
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
  alarm 70;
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

# 用同一不响应端口模拟恢复到 restarting 阶段。保留阶段记录，以便下次继续。
cat > "$base/bin/launchctl" <<'LAUNCH'
#!/bin/bash
printf 'pid = %s\n--instance=test\n' "$listener"
LAUNCH
export listener
bk="$HIVELAN_HOME/install-backup-0000.abcdef"
mkdir "$bk"
cp "$base/client" "$bk/recovery"
cp "$base/client" "$bk/hivelan"
cp "$HIVELAN_HOME/config.json" "$bk/config.json"
touch "$bk/agent.plist"
printf '%s\n' v2 restarting "$bk" 1 helper old 1 1 0 dev helper > "$HIVELAN_HOME/install-stage"
: > "$HOME/requests"
start=$SECONDS
rc=0
/usr/bin/perl -e 'alarm 28; exec @ARGV' bash "$ROOT/scripts/install.sh" --recover > "$HOME/output" 2>&1 || rc=$?
elapsed=$((SECONDS-start))
test "$rc" = 1 && test "$elapsed" -ge 18 && test "$elapsed" -le 25 || { cat "$HOME/output"; exit 1; }
test "$(grep -c '^GET /api/health ' "$HOME/requests")" -gt 2
test -f "$HIVELAN_HOME/install-stage"
echo "回滚端口不响应，${elapsed} 秒停止等待，保留恢复记录，通过"
