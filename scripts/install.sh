#!/bin/bash
# HiveLAN 安装（macOS）。一般不用手动运行：把那句话发给你的 Codex / Claude Code，它会照 SKILL.md 来装。
#   只恢复上次安装：bash scripts/install.sh --recover
#   指挥电脑：bash scripts/install.sh
#   帮手电脑：bash scripts/install.sh --invite-stdin   （邀请从指挥电脑的网页上复制）
#
# 重装、升级都用它。开始停机后出错：停掉新的、把原来的程序和设置放回去、恢复原来的运行状态。
# 原来的程序和设置会先备份到 ~/.hivelan/install-backup-时间/；尝试恢复后会说明结果，恢复失败时备份还在那里。
set -uo pipefail

say() { printf '%s\n' "$*"; }
die() { say "出错了：$*"; exit 1; }

INVITE=""
RECOVER=0
KEEP_CURRENT=0
NEED_INVITE="这台要装成帮手，请回到指挥电脑复制新邀请，再让 AI 使用 bash scripts/install.sh --invite-stdin 安装。"
if [ "${1:-}" = --recover ]; then
  if [ "$#" = 2 ] && [ "$2" = --keep-current ]; then KEEP_CURRENT=1; shift; fi
  [ "$#" = 1 ] || die "--recover 只恢复上次安装，不能同时指定邀请"
  RECOVER=1
  shift
fi
while [ $# -gt 0 ]; do
  case "$1" in
    --invite-stdin)
      if [ -t 0 ]; then
        say "请粘贴指挥电脑上复制的整句邀请，然后按回车（输入时不会显示）："
      fi
      IFS= read -rs INVITE || [ -n "$INVITE" ] || die "$NEED_INVITE"
      [ -n "$INVITE" ] || die "$NEED_INVITE"
      shift ;;
    --invite|--pair)
      if [ $# -lt 2 ] || [ -z "${2}" ] || [ "${2#--}" != "${2}" ]; then
        say "出错了：${1} 后面要跟邀请。$NEED_INVITE"; exit 2
      fi
      INVITE="${2}"; shift 2 ;;
    *) say "出错了：不认识的参数 ${1}"; exit 2 ;;
  esac
done
[ "$(uname -s)" = "Darwin" ] || { say "出错了：HiveLAN 目前只支持 macOS"; exit 2; }
[ -z "${HIVELAN_JOB:-}" ] || { say "出错了：这是别的电脑派来的活，不能在活里安装或重装 HiveLAN"; exit 2; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)" || die "找不到安装文件夹"
BIN="$HOME/.local/bin"
HV="$BIN/hivelan"
STATE="${HIVELAN_HOME:-$HOME/.hivelan}"
GOVER=1.27.5 # 需要下载时用这个版本（不低于 go.mod 里要求的）
mkdir -p "$STATE" "$BIN" || die "建不了文件夹 $STATE"
chmod 700 "$STATE" 2>/dev/null || say "（提醒：没能把设置文件夹设成只有你能看，里面有配对密钥）"
HELPER="$STATE/install-helper"
STAGE="$STATE/install-stage"
PENDING="$STATE/install-pending"
TARGET="gui/$(id -u)/dev.hivelan.agent"
TMP="$(mktemp -d)" || die "建不了临时文件夹"

# 同一时间只能有一个安装在跑（按要替换的程序加锁：用不同设置文件夹的两个安装也不会同时替换它）
LOCK="$BIN/.hivelan-install.lock"
trap 'rm -rf "$TMP"' EXIT
# 文件永不删除。系统把锁绑定到这个打开的文件，进程被强制结束也会释放。
# 先持有系统锁，才允许检查、回收旧目录锁；保留目录锁兼容旧安装器。
exec 9>>"$BIN/.hivelan-install.flock" || die "无法打开安装锁"
/usr/bin/perl -e 'open my $lock, ">&=9" or die; flock($lock, 6) or exit 1' ||
  die "另一个 HiveLAN 安装可能正在进行。等它结束再试。"
# 在同一文件系统备好 PID。回收和释放也整目录移走，避免中断后留下空锁。
LOCK_TMP=$(mktemp -d "$BIN/.hivelan-install.tmp.XXXXXX") || die "无法暂存安装锁"
trap 'rm -rf "$TMP" "$LOCK_TMP"' EXIT
mkdir "$LOCK_TMP/new" &&
  /usr/bin/perl -e 'print "$ARGV[0]\n" and close STDOUT or exit 1' "$$" > "$LOCK_TMP/new/pid" &&
  [ "$(cat "$LOCK_TMP/new/pid")" = "$$" ] || die "无法记录安装进程，请检查磁盘空间后重试。"

# 只回收仅含合法 PID 且进程已退出的锁。退出时只释放自己的锁。
retire_lock() {
  /usr/bin/perl -MErrno=ESRCH -e '
    my ($dir,$dest,$mine)=@ARGV;
    exit 1 if -l $dir || !-d $dir;
    opendir my $dh,$dir or exit 1;
    my @files=grep { $_ ne "." && $_ ne ".." } readdir $dh;
    exit 1 unless @files == 1 && $files[0] eq "pid";
    my $path="$dir/pid";
    exit 1 if -l $path || !-f $path;
    open my $fh,"<",$path or exit 1;
    my $n=read $fh,my $data,12;
    exit 1 unless defined $n && $data =~ /\A([1-9][0-9]{0,9})\n?\z/ && $1 <= 2147483647;
    my $pid=$1;
    if ($mine) { exit 1 unless $pid eq $mine }
    else { exit 1 if kill(0,$pid) || $! != ESRCH }
    open my $again,"<",$path or exit 1;
    my $check;
    exit 1 unless read($again,$check,12) == $n && $check eq $data;
    rename $dir,$dest or exit 1
  ' "$LOCK" "$LOCK_TMP/$1" "$2"
}
if [ -e "$LOCK" ] || [ -L "$LOCK" ]; then
  retire_lock old 0 || die "旧安装器可能正在运行，无法确认锁的归属。请等它结束再试；若仍提示，请让 AI 检查 ~/.local/bin/.hivelan-install.lock 和安装进程。"
fi
# macOS 的 RENAME_EXCL（4）连空目录也不会覆盖，兼容只用 mkdir 加锁的早期安装器。
/usr/bin/osascript -l JavaScript -e '
  ObjC.bindFunction("renamex_np", ["int", ["char *", "char *", "unsigned int"]])
  function run(argv) {
    if ($.renamex_np(argv[0], argv[1], 4) !== 0) throw Error("无法独占安装锁")
  }
' "$LOCK_TMP/new" "$LOCK" || die "无法取得安装锁，请等其他安装结束后再试。"
cleanup() {
  retire_lock released "$$" || say "无法释放安装锁，请让 AI 检查安装进程和安装锁。"
  rm -rf "$TMP" "$LOCK_TMP"
}
trap cleanup EXIT

# 备用安装退出时会删掉整份源码。只保留正在执行的脚本，恢复无需源码或编译器。
RECOVERY_SCRIPT="$(cd "$STATE" && pwd)/recover-install.sh" || die "找不到设置目录"
[ ! -L "$RECOVERY_SCRIPT" ] && [ ! -d "$RECOVERY_SCRIPT" ] || die "恢复脚本路径异常"
printf -v RECOVERY_CMD 'bash %q --recover' "$RECOVERY_SCRIPT"
if [ ! "$0" -ef "$RECOVERY_SCRIPT" ]; then
  copy=$(mktemp "$STATE/.install.XXXXXX") &&
    cat "$0" > "$copy" && cmp -s "$0" "$copy" &&
    mv -f "$copy" "$RECOVERY_SCRIPT" || die "无法保存恢复脚本，请检查磁盘空间"
fi
RECOVERY_NEXT="$RECOVERY_CMD"

init_install() {
  local exe="$1"
  shift
  if [ -n "$INVITE" ]; then
    printf '%s\n' "$INVITE" | "$exe" init "$@" --invite-stdin ${ARGS[@]+"${ARGS[@]}"}
  else
    "$exe" init "$@" ${ARGS[@]+"${ARGS[@]}"}
  fi
}
PLIST="$HOME/Library/LaunchAgents/dev.hivelan.agent.plist"
PORT=$(sed -n 's/.*"web_port": *\([0-9][0-9]*\).*/\1/p' "$STATE/config.json" 2>/dev/null | head -1)
PORT=${PORT:-7788}
# 每一阶段共享单调时钟截止时间。超时连同子进程一起停，避免管道一直等不到 EOF。
deadline() {
  /usr/bin/perl -MTime::HiRes=clock_gettime,CLOCK_MONOTONIC -e 'print clock_gettime(CLOCK_MONOTONIC)+shift' "$1"
}
bounded() {
  /usr/bin/perl -MTime::HiRes=clock_gettime,CLOCK_MONOTONIC,alarm -e '
    my ($end,$limit)=(shift,shift);
    my $left=$end ? $end-clock_gettime(CLOCK_MONOTONIC) : $limit;
    exit 124 if $left <= 0;
    my $pid=fork(); die unless defined $pid;
    if (!$pid) { setpgrp(0,0) or die; exec @ARGV; exit 127 }
    $SIG{ALRM}=sub { kill 9,-$pid; kill 9,$pid; exit 124 };
    alarm($left<$limit ? $left : $limit);
    waitpid($pid,0);
    alarm(0);
    exit(($? & 127) ? 125 : ($? >> 8))
  ' "${END_TIME:-0}" "$@"
}
launch_query() { bounded 3 launchctl "$@"; }
port_busy() {
  bounded 2 nc -z 127.0.0.1 "$PORT" >/dev/null 2>&1
  [ "$?" != 1 ] # 查询超时或出错不能视为空闲
}
wait_port_free() {
  local END_TIME="${END_TIME:-$(deadline 20)}"
  [ -n "$END_TIME" ] || return 1
  while port_busy; do bounded 1 sleep 0.5 || return 1; done
}
status_field() { bounded 2 plutil -extract "$1" raw -o - - 2>/dev/null; }
service_status() {
  if [ -x "$BK/recovery" ]; then
    HIVELAN_PROBE=1 bounded 8 "$CLIENT" status -json -service 2>/dev/null
  else
    bounded 8 "$CLIENT" status -json 2>/dev/null
  fi
}
running_build() {
  local status
  status=$(service_status) || return 1
  printf '%s' "$status" | status_field build
}
unknown_state() { die "暂时确认不了 HiveLAN 是否在运行。没有替换程序，请稍等片刻再试，或先运行 ~/.local/bin/hivelan doctor 检查。"; }
# 先在独立目录生成预期设置，再写入正式位置。不能事后把其他命令的修改当成自己的。
config_digest() {
  [ ! -L "$1" ] || return 1
  if [ ! -e "$1" ]; then echo absent; return; fi
  [ -f "$1" ] && shasum -a 256 < "$1" | cut -d' ' -f1
}
# v2 没有新设置摘要。只接受合法对象，且仅忽略字符串外的四种 JSON 空白。
# 不重新编码，避免大整数舍入、重复键合并或改变字段次序掩盖差异。
same_v2_config() {
  /usr/bin/perl -MJSON::PP -MDigest::SHA=sha256_hex -e '
    sub compact {
      my ($path,$digest)=@_;
      open my $fh,"<:raw",$path or exit 1;
      local $/;
      my $raw=<$fh>;
      exit 1 unless defined $raw && sha256_hex($raw) eq $digest;
      exit 1 unless ref(eval { decode_json($raw) }) eq "HASH";
      $raw =~ s/("(?:[^"\\]|\\.)*")|[ \t\r\n]+/defined $1 ? $1 : ""/ge;
      return $raw;
    }
    exit(compact(@ARGV[0,1]) eq compact(@ARGV[2,3]) ? 0 : 1)
  ' "$STATE/config.json" "$1" "$BK/config.json" "$2"
}
own_pending() {
  [ -f "$PENDING" ] && [ ! -L "$PENDING" ] && [ "$(cat "$PENDING")" = "$BUILD" ]
}
config_conflict() {
  case "$PHASE" in
    verified) if own_pending; then RECOVERY_NEXT="$RECOVERY_CMD --keep-current"; fi ;;
    stopping|replacing|restarting|installed) RECOVERY_NEXT="$RECOVERY_CMD --keep-current" ;;
  esac
  say "设置有变化或无法核实，已暂停恢复。请复制给 AI 核对最新设置和解绑决定。"
  return 1
}
check_config() {
  local current backup
  current=$(config_digest "$STATE/config.json") && backup=$(config_digest "$BK/config.json") || { config_conflict; return 1; }
  if [ "$FORMAT" = v2 ] && [ "$HAD_CFG" = 1 ] && [ "$current" != "$backup" ] &&
     { [ "$BEFORE" = - ] || [ "$BEFORE" = "$backup" ]; } && same_v2_config "$current" "$backup"; then
    BEFORE=$backup
    return 0
  fi
  if [ "$FORMAT" = v2 ] && [ "$BEFORE" = - ]; then BEFORE=$backup; fi
  if [ "$backup" != "$BEFORE" ] || { [ "$current" != "$BEFORE" ] && [ "$current" != "$1" ]; }; then
    config_conflict
    return 1
  fi
}

# 旧 CLI 不认安装锁。先移走实际被替换的文件再验摘要，空位只能用 link 独占填入。
# 如果旧 CLI 抢先写回，保留它写的设置。中断后也不能用备份覆盖这个位置。
publish_config() {
  /usr/bin/perl -e 'link($ARGV[0],$ARGV[1]) or exit 1' "$1" "$STATE/config.json"
}
save_displaced() {
  local file="$1" expected="$2" actual
  [ ! -e "$file" ] && [ ! -L "$file" ] && mv "$STATE/config.json" "$file" || return 1
  if ! actual=$(config_digest "$file") || [ "$actual" != "$expected" ]; then
    publish_config "$file" || true
    config_conflict
    return 1
  fi
}
restore_config() {
  local cfg="$STATE/config.json" saved="$BK/config.json.new-from-failed-install" current
  current=$(config_digest "$cfg") || return 1
  if [ "$FORMAT" = v2 ] && [ "$HAD_CFG" = 1 ]; then
    # 相同则原样保留。旧 CLI 仍可能并发解绑，绝不拿备份写回。
    check_config -
    return
  fi
  if [ "$FORMAT" = v2 ] && [ "$HAD_CFG" = 0 ]; then
    # 上一版首次安装没记新设置摘要。只封存，不能用它启动，也不丢弃。
    if [ "$current" != absent ]; then
      save_displaced "$saved" "$current" || return 1
      say "首次安装还没完成，设置已保存在备份里，可以重新安装。"
    fi
    check_config -
    return
  fi
  if [ "$current" = absent ] && [ -f "$saved" ]; then
    # 回滚移走设置后中断。必须先核实当时移走的文件，不能跳过并发解绑。
    if [ "$(config_digest "$saved")" != "$PLANNED" ]; then
      publish_config "$saved" || true
      config_conflict
      return 1
    fi
  elif [ "$current" = absent ] && [ "$HAD_CFG" = 1 ] && [ -f "$BK/config.before-replace" ]; then
    # 正向替换移走设置后中断。
    publish_config "$BK/config.before-replace" && check_config -
    return
  else
    check_config "$PLANNED" || return 1
    if [ "$current" = "$BEFORE" ]; then check_config -; return; fi
    save_displaced "$saved" "$PLANNED" || return 1
  fi
  if [ "$HAD_CFG" = 1 ]; then
    cp -p "$BK/config.json" "$BK/.config.restore" &&
      [ "$(config_digest "$BK/.config.restore")" = "$BEFORE" ] &&
      publish_config "$BK/.config.restore" && rm "$BK/.config.restore" || return 1
  fi
  check_config -
}

# 每次写入完整快照。只按行读取，不把阶段文件当作命令执行。
stage() {
  local fields=("$FORMAT" "$1" "$BK" "$WAS_RUNNING" "$OLD_ROLE" "$OLD_BUILD" "$HAD_OLD" "$HAD_CFG" "$MAINT" "$BUILD" "$EXPECTED")
  if [ "$FORMAT" = v3 ]; then fields+=("$BEFORE" "$PLANNED"); fi
  printf '%s\n' "${fields[@]}" > "$STAGE.tmp" &&
    mv -f "$STAGE.tmp" "$STAGE" || return 1
  PHASE="$1"
}

# 只卸载本次安装启动、尚未解除维护的实例。没有匹配的证据就原地保留。
own_service() {
  local details="$1" program
  program=$(printf '%s\n' "$details" | sed -n 's/^[[:space:]]*program = //p')
  [ -n "$program" ] && [ "$program" -ef "$HV" ] || return 1
  # 目录可能是软链接。解析两端的物理路径，仍要求构建标记完全相同。
  bounded 2 /usr/bin/perl -MCwd=abs_path -e '
    my ($a,$b)=map { abs_path($_) } @ARGV;
    exit !(defined $a && defined $b && $a eq $b)
  ' "$program" "$HV" &&
    printf '%s\n' "$details" | sed 's/^[[:space:]]*//' | grep -Fxq -- "--install=$BUILD"
}

stop_pending() {
  local details rc pid
  [ "$(cat "$PENDING")" = "$BUILD" ] || return 1
  details=$(launch_query print "$TARGET" 2>/dev/null)
  rc=$?
  if [ "$rc" = 0 ]; then
    own_service "$details" || return 1
    pid=$(printf '%s\n' "$details" | awk '$1=="pid" && $2=="=" {print $3; exit}')
    [ -z "$pid" ] || [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
    launch_query bootout "$TARGET" || return 1
    while true; do
      launch_query print "$TARGET" >/dev/null 2>&1
      rc=$?
      if [ "$rc" = 113 ] && { [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; }; then break; fi
      bounded 1 sleep 0.5 || return 1
    done
    [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null || return 1
  fi
  [ "$rc" = 113 ] && wait_port_free || return 1
  if [ -f "$PLIST" ]; then
    grep -Fq -- "<string>--install=$BUILD</string>" "$PLIST" || return 1
    rm -f "$PLIST" || return 1
  fi
}

verify_new() {
  local status details pid ready sid END_TIME="${END_TIME:-$(deadline 12)}"
  [ -n "$END_TIME" ] || return 1
  details=$(launch_query print "$TARGET" 2>/dev/null) && own_service "$details" || return 1
  status=$(service_status) || return 1
  if [ ! -x "$BK/recovery" ]; then
    # 上个安装器没有保留客户端，旧版状态也没有实例字段。
    pid=$(printf '%s\n' "$details" | awk '$1=="pid" && $2=="=" {print $3; exit}')
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] &&
      bounded 2 /usr/sbin/lsof -nP -a -p "$pid" "-iTCP@127.0.0.1:$PORT" -sTCP:LISTEN -Fp | grep -qx "p$pid" || return 1
  fi
  [ "$(printf '%s' "$status" | status_field build)" = "$BUILD" ] &&
    [ "$(printf '%s' "$status" | status_field role)" = "$EXPECTED" ] &&
    [ "$(printf '%s' "$status" | status_field maintenance)" = "$1" ] || return 1
  # 维护中设置尚未交给后台修改。核对启动时实际载入的邀请，解除维护后可能已经配好。
  if [ "$1" = true ] && [ -f "$PENDING" ] && sid=$(status_field invite.sid < "$STATE/config.json"); then
    [ "$(printf '%s' "$status" | status_field invite_sid)" = "$sid" ] || return 1
  fi
  # 已验收的旧版可能没有这个字段，不能卡住清理。
  if ready=$(printf '%s' "$status" | status_field records_ready); then
    [ "$ready" = true ]
  else
    [ "$PHASE" = verified ]
  fi
}

wait_old() {
  local status
  while true; do
    if status=$(service_status); then
      [ "$(printf '%s' "$status" | status_field build)" = "$OLD_BUILD" ] &&
        [ "$(printf '%s' "$status" | status_field role)" = "$OLD_ROLE" ] || return 1
      say "已恢复原来的版本，电脑的角色也和原来一样，照常运行。"
      return 0
    fi
    bounded 1 sleep 0.5 || return 1
  done
}

restart_old() {
  local rc
  if [ -f "$BK/agent.plist" ]; then
    bounded 3 cp -p "$BK/agent.plist" "$PLIST" || return 1
    # 停机命令可能在卸载启动项之前或之后失败。只在尚未注册时恢复启动项。
    launch_query print "$TARGET" >/dev/null 2>&1
    rc=$?
    [ "$rc" = 0 ] || [ "$rc" = 113 ] || return 1
    if [ "$rc" = 113 ]; then
      launch_query bootstrap "gui/$(id -u)" "$PLIST" >/dev/null 2>&1 || return 1
    fi
  else
    # 没有启动项备份时，旧 CLI 只允许在 restarting 阶段执行 up。
    if [ "$PHASE" = stopping ] && [ "$MAINT" = 1 ] && [ ! -f "$BK/resume-legacy" ]; then
      check_config - && stage restarting || return 1
    fi
    HIVELAN_INSTALL="$OLD_BUILD" bounded 20 "$HV" up >/dev/null 2>&1 || return 1
  fi
  wait_old
}

restore() {
  say "安装没完成，正在恢复原来的 HiveLAN…"
  # down 停稳后先撤掉启动项，再恢复暂停开关。此时中断或遇到解绑，禁止自动重启。
  if [ "$PHASE" = stopping ] && [ -f "$BK/resume-legacy" ] && [ ! -e "$PLIST" ]; then
    config_conflict
    return 1
  fi
  if [ "$PHASE" = starting ]; then
    stop_pending || return 1
    stage replacing || return 1
  fi
  if [ "$PHASE" = replacing ]; then
    launch_query print "$TARGET" >/dev/null 2>&1
    [ "$?" = 113 ] && wait_port_free || return 1
    restore_config || return 1
    if [ "$HAD_OLD" = 1 ]; then
      cp -p "$BK/hivelan" "$BIN/.hivelan.restore" && mv "$BIN/.hivelan.restore" "$HV" || return 1
    else
      rm -f "$HV" || return 1
    fi
    # 旧程序只识别 v2，否则重启后会一直处于维护状态。此后不会再覆盖设置。
    FORMAT=v2
    stage restarting || return 1
  fi
  if [ "$PHASE" = restarting ]; then
    # 已撤掉维护标记且旧后台已注册，可能已清理过期邀请。只核对启动实例、版本和角色。
    if [ "$WAS_RUNNING" = 1 ] && [ -x "$BK/recovery" ] && [ ! -e "$PENDING" ] &&
       launch_query print "$TARGET" >/dev/null 2>&1; then
      wait_old || return 1
      if [ "$MAINT" = 1 ]; then bounded 8 "$CLIENT" maintenance off || return 1; fi
      return 0
    fi
    check_config - || return 1
    rm -f "$PENDING" || return 1
  fi
  if [ "$WAS_RUNNING" = 1 ]; then
    case "$PHASE" in
      stopping|restarting) restart_old || return 1 ;;
    esac
    if [ "$MAINT" = 1 ]; then
      [ "$(running_build)" = "$OLD_BUILD" ] && bounded 8 "$CLIENT" maintenance off || return 1
    fi
    if [ "$PHASE" = stopping ] && [ -f "$BK/resume-legacy" ]; then
      [ "$(running_build)" = "$OLD_BUILD" ] && bounded 8 "$CLIENT" maintenance resume-legacy || return 1
    fi
  else
    say "已恢复到安装前的停止状态。"
  fi
}

# 写下 verified 后才允许解除维护。此后可能已经接活，不能再按未验收实例回滚。
complete_stage() {
  local END_TIME
  END_TIME=$(deadline 20) || return 1
  if [ "$PHASE" = installed ]; then
    if [ "$FORMAT" = v3 ]; then check_config "$PLANNED" || return 1; fi
    rm -f "$PENDING" || return 1
  elif [ "$PHASE" = verified ]; then
    if [ -f "$PENDING" ]; then
      own_pending || return 1
      if [ "$FORMAT" = v3 ]; then check_config "$PLANNED" || return 1; fi
      if [ "${1:-}" = resume ] && ! verify_new true; then
        stage starting || return 1
        restore || return 1
        rm -f "$STAGE" "$STAGE.tmp" || return 1
        rm -f "$BK/recovery"
        return 0
      fi
      rm "$PENDING" || return 1
    fi
    if ! verify_new false; then
      if verify_new true; then
        bounded 8 "$CLIENT" maintenance off && verify_new false || return 1
      else
        # 验收后用户已经正常停机，不能再次启动或回滚已经接过活的版本。
        launch_query print "$TARGET" >/dev/null 2>&1
        [ "$?" = 113 ] && [ ! -e "$PLIST" ] && command -v nc >/dev/null && ! port_busy &&
          [ "$("$HV" version -build | awk '{print $NF}')" = "$BUILD" ] &&
          [ "$(status_field role < "$STATE/config.json")" = "$EXPECTED" ] &&
          "$CLIENT" init --check || return 1
      fi
    fi
  else
    restore || return 1
  fi
  rm -f "$STAGE" "$STAGE.tmp" || return 1
  rm -f "$BK/recovery"
  rmdir "$BK" 2>/dev/null || true
}

# 仅处理尚未启动新版或已停稳的安装。保留现场和当前程序，绝不重启。
# 先把阶段记录硬链接到备份。清理中断时，普通恢复也必须续办停机。
keep_current() {
  local archive="$BK/install-stage.kept"
  [ "$HAD_CFG" = 1 ] || { [ "$FORMAT" = v3 ] && { [ "$PHASE" = replacing ] || [ "$PHASE" = verified ]; } && [ "$BEFORE" = absent ]; } || return 1
  case "$PHASE" in
    stopping) [ -f "$BK/resume-legacy" ] || return 1 ;;
    # 只有本次维护尚未解除，或已归档、只差清理阶段记录时才可继续。
    verified) own_pending || [ "$archive" -ef "$STAGE" ] || return 1 ;;
    installed) [ "$WAS_RUNNING" = 0 ] || return 1 ;;
    replacing|restarting) ;;
    *) return 1 ;;
  esac
  [ -f "$STATE/config.json" ] && [ ! -L "$STATE/config.json" ] &&
    [ ! -L "$BK/config.json" ] && [ ! -L "$STAGE" ] && [ ! -L "$PENDING" ] &&
    [ ! -e "$PLIST" ] && [ ! -L "$PLIST" ] || return 1
  if [ -e "$PENDING" ]; then
    own_pending || return 1
  fi
  launch_query print "$TARGET" >/dev/null 2>&1
  [ "$?" = 113 ] && wait_port_free || return 1
  if [ "$FORMAT" = v3 ]; then
    [ "$(config_digest "$BK/config.json")" = "$BEFORE" ] &&
      [[ "$(status_field role < "$STATE/config.json")" =~ ^(main|helper)$ ]] || return 1
  fi
  [ ! -L "$archive" ] || return 1
  if [ ! -e "$archive" ]; then
    cp -p "$STATE/config.json" "$BK/config.kept.tmp" && mv -f "$BK/config.kept.tmp" "$BK/config.kept" || return 1
    /usr/bin/perl -e 'link($ARGV[0],$ARGV[1]) or exit 1' "$STAGE" "$archive" || return 1
  fi
  if [ "$PHASE" = stopping ] && [ -e "$STATE/config.before-resume" ]; then
    mv "$STATE/config.before-resume" "$BK/config.before-resume" || return 1
  fi
  [ "$archive" -ef "$STAGE" ] && rm -f "$BK/.hivelan-backup-complete" "$PENDING" &&
    rm "$STAGE" || return 1
  say "已保留当前设置和原备份，HiveLAN 仍然停着。请让 AI 核对配对和解绑记录后再重新安装。"
}

resume_install() {
  local FORMAT BEFORE=- PLANNED=- CLIENT BUILD EXPECTED BK PHASE WAS_RUNNING OLD_ROLE OLD_BUILD HAD_OLD HAD_CFG MAINT
  {
    IFS= read -r FORMAT && IFS= read -r PHASE && IFS= read -r BK && IFS= read -r WAS_RUNNING &&
    IFS= read -r OLD_ROLE && IFS= read -r OLD_BUILD && IFS= read -r HAD_OLD && IFS= read -r HAD_CFG &&
    IFS= read -r MAINT && IFS= read -r BUILD && IFS= read -r EXPECTED &&
    { [ "$FORMAT" = v2 ] || { [ "$FORMAT" = v3 ] && IFS= read -r BEFORE && IFS= read -r PLANNED; }; }
  } < "$STAGE" || return 1
  [ "$(dirname "$BK")" = "$STATE" ] && [ -d "$BK" ] && [ ! -L "$BK" ] &&
    [[ "$(basename "$BK")" =~ ^install-backup-[0-9-]+[.][a-zA-Z0-9]+$ ]] &&
    [[ "$WAS_RUNNING$HAD_OLD$HAD_CFG$MAINT" =~ ^[01]{4}$ ]] &&
    [[ "$BUILD" =~ ^[a-zA-Z0-9-]+$ ]] && [[ "$EXPECTED" =~ ^(main|helper)$ ]] || return 1
  if [ "$WAS_RUNNING" = 1 ]; then
    [ "$HAD_OLD$HAD_CFG" = 11 ] && [ -n "$OLD_BUILD" ] || return 1
  fi
  case "$PHASE" in
    stopping|replacing|starting|restarting)
      if [ "$HAD_OLD" = 1 ]; then [ -x "$BK/hivelan" ] || return 1; else [ ! -e "$BK/hivelan" ] || return 1; fi
      if [ "$HAD_CFG" = 1 ]; then [ -f "$BK/config.json" ] || return 1; else [ ! -e "$BK/config.json" ] || return 1; fi ;;
  esac
  if [ "$KEEP_CURRENT" = 1 ] || [ -e "$BK/install-stage.kept" ] || [ -L "$BK/install-stage.kept" ]; then
    keep_current || return 1
    RECOVER=1
    return 0
  fi
  CLIENT="$BK/recovery"
  if [ ! -x "$CLIENT" ]; then CLIENT="$HV"; fi # 兼容没有保留恢复客户端的上个版本
  export HIVELAN_INSTALL="$BUILD"
  # 这些阶段尚未替换设置，旧后台要读懂记录才能退出维护。
  case "$PHASE" in
    checking|backup|stopping)
      [ ! -e "$PENDING" ] && [ ! -L "$PENDING" ] || return 1
      if [ "$FORMAT" = v3 ]; then
        [ "$BEFORE" = - ] && [ "$PLANNED" = - ] || return 1
        # 旧后台在 v3 记录存在时重启，会自行进入维护，即使安装器还没发出维护命令。
        if [ "$WAS_RUNNING$MAINT" = 10 ] && [ "$PHASE" = checking ]; then
          local status
          status=$(service_status) && [ "$(printf '%s' "$status" | status_field build)" = "$OLD_BUILD" ] || return 1
          if [ "$(printf '%s' "$status" | status_field maintenance)" = true ]; then MAINT=1; fi
        fi
        FORMAT=v2
        stage "$PHASE" || return 1
      fi ;;
  esac
  if [ "$EXPECTED" = helper ] && [ "$HAD_CFG" = 0 ]; then touch "$HELPER" || return 1; fi
  case "$PHASE" in
    checking|backup|stopping|replacing|starting|restarting|verified|installed) complete_stage resume ;;
    *) return 1 ;;
  esac
}

# 停机移走配置后断电，只能补回实际移走的文件。原位置已有内容时绝不覆盖。
saved="$STATE/config.before-resume"
if [ -e "$saved" ] || [ -L "$saved" ]; then
  [ -f "$saved" ] && [ ! -L "$saved" ] || die "停机记录异常，请保留现场"
  if [ ! -e "$STATE/config.json" ]; then publish_config "$saved" || die "无法恢复停机时的设置"; fi
  if [ ! -e "$STAGE" ]; then
    [ -f "$STATE/config.json" ] && [ ! -L "$STATE/config.json" ] && rm "$saved" || die "请核对停机时的设置"
    say "已保留最新设置，HiveLAN 仍然停着。请核对后再启动。"
    exit 0
  fi
fi
if [ -e "$STAGE" ]; then
  [ -f "$STAGE" ] || die "安装记录异常"
  say "发现上次安装还没完成，正在核对进度…"
  resume_install || die "无法安全恢复，请保留安装记录和备份，让 AI 检查后运行：$RECOVERY_NEXT"
fi
[ ! -e "$PENDING" ] || die "发现没有安装记录的维护标记，请让 AI 帮你检查 HiveLAN。"
if [ -e "$HELPER" ] && [ ! -f "$STATE/config.json" ] && [ -z "$INVITE" ]; then
  say "$NEED_INVITE"
  if [ "$RECOVER" = 1 ]; then exit 0; fi
  exit 1
fi
if [ "$RECOVER" = 1 ]; then
  say "恢复检查完成，没有开始新安装。"
  exit 0
fi
# ---------- 1. 找一个够新的 Go（编译用） ----------
NEED=$(sed -n 's/^go \([0-9.]*\).*/\1/p' "$ROOT/hivelan/go.mod" | head -1)
[ -n "$NEED" ] || die "读不到 go.mod 要求的 Go 版本"
ver_ge() { # $1 >= $2 ?（只比数字段）
  awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".");
    for (i = 1; i <= 3; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 } exit 0 }'
}
go_ok() {
  [ -x "$1" ] || return 1
  local v
  v=$("$1" env GOVERSION 2>/dev/null) || return 1
  v=${v#go}; v=${v%%[!0-9.]*}
  [ -n "$v" ] && ver_ge "$v" "$NEED"
}
GO=""
for cand in "$(command -v go || true)" "$HOME/.local/go/bin/go" "$STATE/go/bin/go"; do
  if [ -n "$cand" ] && go_ok "$cand"; then GO="$cand"; break; fi
done
if [ -z "$GO" ]; then
  # 没有合适的 Go：下载官方 Go 放进 ~/.hivelan/go（只给编译用，不改你的系统），并核对官方校验值
  ARCH=$(uname -m); [ "$ARCH" = "x86_64" ] && ARCH=amd64
  PKG="go${GOVER}.darwin-${ARCH}.tar.gz"
  say "正在下载编译工具（Go ${GOVER}，约 70MB，只需一次）…"
  if ! curl -fsSL "https://dl.google.com/go/${PKG}.sha256" -o "$TMP/go.sha256" ||
     ! curl -fL --progress-bar "https://dl.google.com/go/${PKG}" -o "$TMP/go.tgz"; then
    die "下载失败。如果你在用代理软件，打开它的「系统代理」再试一次。"
  fi
  WANT=$(tr -d ' \n' < "$TMP/go.sha256")
  GOT=$(shasum -a 256 "$TMP/go.tgz" | cut -d' ' -f1)
  [ -n "$WANT" ] && [ "$WANT" = "$GOT" ] || die "下载的文件校验不对（可能被网络篡改），没有安装。"
  mkdir -p "$TMP/goroot" || die "建不了临时文件夹"
  tar -xzf "$TMP/go.tgz" -C "$TMP/goroot" || die "解压编译工具失败"
  go_ok "$TMP/goroot/go/bin/go" || die "下载的编译工具运行不了"
  rm -rf "$STATE/go.prev"
  if [ -d "$STATE/go" ]; then mv "$STATE/go" "$STATE/go.prev" || die "换不了旧的编译工具"; fi
  if ! mv "$TMP/goroot/go" "$STATE/go"; then
    [ -d "$STATE/go.prev" ] && mv "$STATE/go.prev" "$STATE/go"
    die "放不下编译工具"
  fi
  rm -rf "$STATE/go.prev"
  GO="$STATE/go/bin/go"
fi

# ---------- 2. 编译到临时位置，先检查（这时还没动原来的） ----------
say "正在编译（第一次要下载依赖，可能要几分钟）…"
REV=$(git -C "$ROOT" rev-parse --short=12 HEAD 2>/dev/null || echo nogit)
[ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ] || REV="${REV}-dirty"
BUILD="${REV}-$(date +%Y%m%d%H%M%S)-$RANDOM"
(cd "$ROOT/hivelan" && "$GO" build -trimpath -ldflags "-s -w -X main.build=${BUILD}" -o "$TMP/hivelan" .) || die "编译失败（上面有原因）。原来的 HiveLAN 没有动。"
REPO=$(git -C "$ROOT" remote get-url origin 2>/dev/null || true)
ARGS=()
[ -n "$REPO" ] && ARGS+=(--repo "$REPO")
# ---------- 3. 预检 → 暂停接活 → 备份 → 停机 → 换程序 → 确认 ----------
CLIENT="$TMP/hivelan"
export HIVELAN_INSTALL="$BUILD"
init_install "$CLIENT" --check || die "检查没通过（原因见上）。原来的 HiveLAN 没有动。"

if [ -n "$INVITE" ] && [ ! -f "$STATE/config.json" ]; then touch "$HELPER" || die "无法记下帮手角色"; fi
FORMAT=v2
BEFORE=-
PLANNED=-
HAD_OLD=0
HAD_CFG=0
[ -x "$HV" ] && HAD_OLD=1
[ -f "$STATE/config.json" ] && HAD_CFG=1
WAS_RUNNING=0
OLD_BUILD=""
OLD_ROLE=""
HAS_MAINT=0
if [ "$HAD_CFG" = 1 ] || [ "$HAD_OLD" = 1 ]; then
  if STATUS=$(HIVELAN_PROBE=1 bounded 8 "$CLIENT" status -json -service 2>/dev/null); then
    [ "$HAD_OLD" = 1 ] && [ "$HAD_CFG" = 1 ] || unknown_state
    OLD_ROLE=$(printf '%s' "$STATUS" | status_field role) || unknown_state
    OLD_BUILD=$(printf '%s' "$STATUS" | status_field build) && [ -n "$OLD_BUILD" ] || unknown_state
    PROTO=$(printf '%s' "$STATUS" | status_field maintenance_proto || true)
    if [[ "$PROTO" =~ ^[0-9]+$ ]] && [ "$PROTO" -ge 2 ]; then HAS_MAINT=1; fi
    WAS_RUNNING=1
  else
    command -v nc >/dev/null || unknown_state
    port_busy && unknown_state
    launch_query print "gui/$(id -u)/dev.hivelan.agent" >/dev/null 2>&1
    [ "$?" = 113 ] && [ ! -e "$PLIST" ] || unknown_state
    say "HiveLAN 目前已停止。"
  fi
fi
SHOULD_RUN=$WAS_RUNNING
if [ "$HAD_CFG" = 0 ] || [ -n "$INVITE" ]; then SHOULD_RUN=1; fi
BK=$(mktemp -d "$STATE/install-backup-$(date +%Y%m%d-%H%M%S).XXXXXX") || die "建不了备份文件夹"
if [ "$WAS_RUNNING" = 0 ]; then
  if [ "$HAD_CFG" = 1 ]; then OLD_ROLE=$(status_field role < "$STATE/config.json" || true); fi
  if [ "$HAD_OLD" = 1 ]; then OLD_BUILD=$("$HV" version -build | awk '{print $NF}'); fi
fi
EXPECTED=${OLD_ROLE:-main}
if [ -n "$INVITE" ]; then EXPECTED=helper; fi
MAINT=0
PHASE=""
finish_install() {
  trap '' HUP INT TERM
  if [ -n "$PHASE" ] && ! complete_stage; then
    say "没能确认恢复成功。备份保存在 ${BK/#$HOME/~}/。请运行："
    say "$RECOVERY_NEXT"
  fi
  cleanup
}
trap finish_install EXIT
trap 'exit 1' HUP INT TERM

cp "$CLIENT" "$BK/recovery" || die "无法保留恢复程序"
stage checking || die "记不下安装进度"
if [ "$WAS_RUNNING" = 1 ]; then
  if [ "$HAS_MAINT" = 1 ]; then
    MAINT=1
    stage checking || die "记不下维护进度"
    "$CLIENT" maintenance on || die "暂时不能维护，请等活都结束再试。"
  else
    if [ "$(printf '%s' "$STATUS" | status_field paused)" = false ]; then
      touch "$BK/resume-legacy" || die "记不下旧版接活状态"
    fi
  fi
  init_install "$CLIENT" --check || die "设置或接活情况有变化，已暂停安装。"
fi

stage backup || die "记不下备份进度"
if [ "$HAD_OLD" = 1 ]; then cp -p "$HV" "$BK/hivelan" || die "备份原来的程序失败"; fi
if [ "$HAD_CFG" = 1 ]; then cp -p "$STATE/config.json" "$BK/config.json" || die "备份原来的设置失败"; fi
if [ -f "$PLIST" ]; then cp -p "$PLIST" "$BK/agent.plist" || die "备份开机启动设置失败"; fi
if [ "$HAD_OLD" = 1 ] && [ "$HAD_CFG" = 1 ]; then
  touch "$BK/.hivelan-backup-complete" || die "没能记下备份完成"
fi
if [ "$WAS_RUNNING" = 1 ]; then
  # 旧协议由 down 暂停后尝试维护，记录中断时需要解除的开关。
  if [ "$HAS_MAINT" = 0 ] && printf '%s' "$STATUS" | status_field maintenance >/dev/null; then MAINT=1; fi
  stage stopping || die "记不下停机进度"
  bounded 60 "$CLIENT" down || die "没能确认旧版已停止。"
  if [ "$HAD_CFG" = 1 ]; then
    # down 已确认进程退出并还原暂停开关。保留最初备份，同时原子更新回滚用的设置。
    cp -p "$BK/config.json" "$BK/config.before-stop" &&
      cp -p "$STATE/config.json" "$BK/.config.final" &&
      mv -f "$BK/.config.final" "$BK/config.json" || die "没能保存停机后的最终设置"
  fi
  MAINT=0
fi
wait_port_free || die "网页端口还被占着，不能替换程序。"
FORMAT=v3
BEFORE=$(config_digest "$BK/config.json") || die "读不了停机后的设置"
stage replacing || die "记不下替换进度"
check_config - || exit 1
printf '%s\n' "$BUILD" > "$PENDING.tmp" && mv "$PENDING.tmp" "$PENDING" || die "无法让新版在维护状态下启动"
PREP="$BK/prepare"
mkdir -m 700 "$PREP" || die "建不了设置暂存目录"
if [ "$HAD_CFG" = 1 ]; then cp -p "$BK/config.json" "$PREP/config.json" || die "暂存设置失败"; fi
# init 只改暂存设置，撤销与重置记录和正式启动读同一份。
ln -s ../../revoked "$PREP/revoked" && ln -s ../../mesh-revoked "$PREP/mesh-revoked" || die "无法核对撤销记录"
HIVELAN_HOME="$PREP" init_install "$CLIENT" || die "生成设置失败"
PLANNED=$(config_digest "$PREP/config.json") && [ "$PLANNED" != absent ] || die "读不了新设置"
stage replacing || die "记不下新设置摘要"
cp "$CLIENT" "$BIN/.hivelan.new" && mv "$BIN/.hivelan.new" "$HV" || die "替换程序失败"
say "已安装到 ~/.local/bin/hivelan（$("$HV" version)）"
check_config - || exit 1
if [ "$HAD_CFG" = 1 ]; then save_displaced "$BK/config.before-replace" "$BEFORE" || exit 1; fi
publish_config "$PREP/config.json" && rm "$PREP/config.json" || die "保存设置失败"
[ "$(config_digest "$STATE/config.json")" = "$PLANNED" ] || { config_conflict; exit 1; }
rm "$PREP/revoked" "$PREP/mesh-revoked" && rmdir "$PREP" || die "清理暂存目录失败"
if [ "$SHOULD_RUN" = 1 ]; then
  stage starting || die "记不下启动进度"
  "$HV" up || die "启动新版失败"
  verify_new true || die "没能确认新版的启动项、版本、角色、任务记录和维护状态"
  stage verified || die "记不下检查结果"
else
  stage installed || die "记不下安装结果"
  say "升级完成，HiveLAN 仍然停着，也没有设置开机启动。想用时请运行 ~/.local/bin/hivelan up。"
fi
complete_stage || die "安装还没完成，正在检查恢复进度。"
PHASE=""
rm -f "$HELPER" || die "无法清理帮手安装标记"
if [ "$SHOULD_RUN" = 1 ]; then "$HV" open || say "请运行 ~/.local/bin/hivelan open 打开网页"; fi
# 只统计安装器已完成的备份。保留手动备份、残缺备份和旧版没有标记的目录。
backups=()
for old in "$STATE"/install-backup-*; do
  if [ -d "$old" ] && [ ! -L "$old" ] && [ -f "$old/.hivelan-backup-complete" ] &&
     [ -x "$old/hivelan" ] && [ -f "$old/config.json" ]; then
    backups+=("$old")
  fi
done
for ((i=0; i<${#backups[@]}-3; i++)); do rm -rf "${backups[i]}"; done

# ---------- 4. 让这台电脑上的 AI 以后自己会派活：放一份说明书（skill；失败不影响使用） ----------
skill_hash() { shasum -a 256 < "$1" | cut -d' ' -f1; }
known_skill() {
  local file="$1/hivelan/SKILL.md" saved="$1/.hivelan-skill.sha256" hash
  [ -f "$file" ] && [ ! -L "$file" ] && [ ! -L "$1/hivelan" ] || return 1
  cmp -s "$ROOT/SKILL.md" "$file" && return 0
  hash=$(skill_hash "$file") && [ -n "$hash" ] || return 1
  if [ -f "$saved" ]; then
    [ "$hash" = "$(cat "$saved")" ]
    return
  fi
  # 早期安装没记哈希，只认仓库中这几版原样的说明书。
  case "$hash" in
    26dc5a8ac6dddbd2c9d7b7afd42590a43f3f7adee5e929b7f519910e613f9723) return 0 ;; # 上一版
    6ba22132d032d5238b0af00f329f9d668450ae4bac6b7028d1f0334bd554e8d7) return 0 ;; # 3bc7825
    283a006a4912b84fd1f9fa2a0d5d739a05debd3afa7cda2f1889c29f113e9124) return 0 ;; # 56a40bf
    1dc7062658650d2641ded904b842b600be099a0e0a590f0484d7b5f020ec2923) return 0 ;; # 7aa9d71
    d25ac3cf4f6efed9e4018b52f1f5da3ee323f925b0ae8e01bf13af12ef018fd8) return 0 ;; # ec005a3
    7f4da6235fa315b56684f66eb1972a2eb858f453c0c8a85a47c7e911c7bd0f14) return 0 ;; # 67c4f40
    4b422e2e18f92330ab5ffa6d3dc83bb6b752ab0d13699966236fcbd0ff6a1235) return 0 ;; # 8924038
    *) return 1 ;;
  esac
}
put_skill() {
  local file="$1/hivelan/SKILL.md" tmp saved
  mkdir -p "$1/hivelan" || return 1
  tmp=$(mktemp "$1/hivelan-new.XXXXXX") || return 1
  if ! cp "$ROOT/SKILL.md" "$tmp" || ! cmp -s "$ROOT/SKILL.md" "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  if { [ -e "$file" ] || [ -L "$file" ] || [ -L "$1/hivelan" ]; } && ! known_skill "$1"; then
    mv "$tmp" "$tmp.md" || return 1
    say "原来的说明书可能改过，已保留。新版放在 ${tmp/#$HOME/~}.md，可对照后自行更新。"
    return 0
  fi
  mv "$tmp" "$file" || return 1
  saved=$(mktemp "$1/.hivelan-hash.XXXXXX") || return 1
  skill_hash "$ROOT/SKILL.md" > "$saved" && mv "$saved" "$1/.hivelan-skill.sha256" || return 1
  say "已放好说明书：${1/#$HOME/~}/hivelan"
}
if [ -d "$HOME/.claude" ]; then put_skill "$HOME/.claude/skills" || say "（Claude 的说明书没放上，不影响使用）"; fi
if [ -d "$HOME/.codex" ] || [ -d "$HOME/.agents" ] || [ -d "$HOME/.gemini" ]; then # Codex 和 Antigravity 都读 ~/.agents/skills
  # 老版本还放过一份在 ~/.codex/skills：Codex 会读到两份。新的放好、核对无误后，才把旧的那份移到废纸篓
  OLDSK="$HOME/.codex/skills/hivelan"
  if ! put_skill "$HOME/.agents/skills"; then
    say "（Codex 的说明书没放上，不影响使用）"
  elif [ -f "$OLDSK/SKILL.md" ] && cmp -s "$ROOT/SKILL.md" "$HOME/.agents/skills/hivelan/SKILL.md"; then
    if known_skill "$HOME/.codex/skills" && [ -z "$(find "$OLDSK" -mindepth 1 ! -name SKILL.md -print)" ]; then
      mv "$OLDSK" "$HOME/.Trash/hivelan-skill-$(date +%Y%m%d%H%M%S)" 2>/dev/null && say "已移走旧位置的说明书（在废纸篓里）"
    else
      say "旧位置的说明书可能改过，已保留在 ~/.codex/skills/hivelan。新说明书在 ~/.agents/skills/hivelan。"
    fi
  fi
fi
say "装好了。（说明书没放上的话，不影响使用：你的 AI 可以直接读仓库里的 SKILL.md）"
