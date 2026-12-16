package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"
)

var errMaintenance = errors.New("HiveLAN 正在维护，请等安装结束再试")

func (c *Config) maintaining() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.maintenance
}

const maintenanceProto = 2

func recoveryHint() string {
	cmd := "在 HiveLAN 仓库运行 bash scripts/install.sh --recover"
	if dir, err := filepath.Abs(stateDir()); err == nil {
		if f, err := os.Lstat(filepath.Join(dir, "recover-install.sh")); err == nil && f.Mode().IsRegular() {
			cmd = "运行 bash '" + strings.ReplaceAll(dir, "'", "'\\''") + "'/recover-install.sh --recover"
		}
	}
	return "上次安装还没完成。请把这句话复制给 AI：请" + cmd + " 继续恢复上次安装，若程序仍在，再用 ~/.local/bin/hivelan doctor 检查。"
}

func installPhase() string {
	b, err := os.ReadFile(filepath.Join(stateDir(), "install-stage"))
	if os.IsNotExist(err) {
		// 独立 down 在移走设置时中断，不能把缺少配置当作全新安装。
		if _, err := os.Lstat(filepath.Join(stateDir(), "config.before-resume")); !os.IsNotExist(err) {
			return "unknown"
		}
		return ""
	}
	lines := strings.Split(string(b), "\n")
	if err != nil || len(lines) < 11 || (lines[0] != "v2" && lines[0] != "v3") || lines[1] == "" {
		return "unknown"
	}
	return lines[1]
}

// verified 后只有安装器移走标记才能放行。兼容旧安装器漏写标记的窗口。
func installPending() bool {
	_, err := os.Lstat(filepath.Join(stateDir(), "install-pending"))
	if !os.IsNotExist(err) {
		return true
	}
	switch installPhase() {
	case "", "checking", "backup", "stopping", "restarting", "verified", "installed":
		return false
	}
	return true
}

const lockHint = "另一个 HiveLAN 安装或命令可能正在进行。请等它结束再试。若仍提示，请复制给 AI：请在 HiveLAN 仓库运行 bash scripts/install.sh --recover，若无法确认锁的归属，请检查安装进程和 ~/.local/bin/.hivelan-install.lock，先不要删锁。"

// 只在持有系统锁、确认旧进程不存在且 PID 没变时，才回收旧目录锁。
func retireSettingsDir(dir, dest string, mine bool) error {
	unknown := errors.New(lockHint)
	info, err := os.Lstat(dir)
	if err != nil || !info.IsDir() {
		return unknown
	}
	entries, err := os.ReadDir(dir)
	if err != nil || len(entries) != 1 || entries[0].Name() != "pid" {
		return unknown
	}
	path := filepath.Join(dir, "pid")
	info, err = os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() {
		return unknown
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return unknown
	}
	raw := strings.TrimSuffix(string(data), "\n")
	pid, err := strconv.ParseInt(raw, 10, 32)
	if err != nil || pid <= 0 || strconv.FormatInt(pid, 10) != raw {
		return unknown
	}
	if mine && int(pid) != os.Getpid() || !mine && syscall.Kill(int(pid), 0) != syscall.ESRCH {
		return unknown
	}
	if again, err := os.ReadFile(path); err != nil || string(again) != string(data) {
		return unknown
	}
	return os.Rename(dir, dest)
}

// 与安装脚本相同，先写完整 PID，再排他发布整个目录，兼容仍用 mkdir 的旧安装器。
func publishSettingsDir(dir, tmp string) error {
	next := filepath.Join(tmp, "new")
	if err := os.Mkdir(next, 0700); err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(next, "pid"), []byte(strconv.Itoa(os.Getpid())), 0600); err != nil {
		return err
	}
	if _, err := os.Lstat(dir); !os.IsNotExist(err) {
		if err := retireSettingsDir(dir, filepath.Join(tmp, "old"), false); err != nil {
			return err
		}
	}
	if runtime.GOOS != "darwin" {
		return os.Rename(next, dir)
	}
	return exec.Command("/usr/bin/osascript", "-l", "JavaScript", "-e", `
		ObjC.bindFunction("renamex_np", ["int", ["char *", "char *", "unsigned int"]])
		function run(argv) {
			if ($.renamex_np(argv[0], argv[1], 4) !== 0) throw Error("无法独占安装锁")
		}`, next, dir).Run()
}

// 安装器把持锁的文件描述符 9 传给子命令。只认同一个文件和对应的安装阶段，
// 不能仅凭环境变量绕过锁。独立运行的命令也占用旧安装器认识的目录锁。
func lockSettings(command string) (func(), error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return nil, err
	}
	bin := filepath.Join(home, ".local", "bin")
	path := filepath.Join(bin, ".hivelan-install.flock")
	if os.Getenv("HIVELAN_INSTALL") == build && command != "unpair" {
		if fd, err := syscall.Dup(9); err == nil {
			f := os.NewFile(uintptr(fd), path)
			defer f.Close()
			a, e1 := f.Stat()
			b, e2 := os.Stat(path)
			if e1 == nil && e2 == nil && os.SameFile(a, b) && syscall.Flock(fd, syscall.LOCK_EX|syscall.LOCK_NB) == nil {
				if err := checkInstall(command); err != nil {
					return nil, err
				}
				return func() {}, nil
			}
		}
	}
	if installPhase() != "" || installPending() {
		return nil, errors.New(recoveryHint())
	}
	if err := os.MkdirAll(bin, 0755); err != nil {
		return nil, err
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600)
	if err != nil {
		return nil, err
	}
	dir := filepath.Join(bin, ".hivelan-install.lock")
	if syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
		f.Close()
		return nil, errors.New(lockHint)
	}
	tmp, err := os.MkdirTemp(bin, ".hivelan-install.tmp.")
	if err != nil {
		f.Close()
		return nil, err
	}
	if err := publishSettingsDir(dir, tmp); err != nil {
		os.RemoveAll(tmp)
		f.Close()
		return nil, errors.New(lockHint)
	}
	release := func() {
		_ = retireSettingsDir(dir, filepath.Join(tmp, "released"), true)
		os.RemoveAll(tmp)
		f.Close()
	}
	if installPhase() != "" || installPending() {
		release()
		return nil, errors.New(recoveryHint())
	}
	return release, nil
}

func checkInstall(command string) error {
	phase := installPhase()
	if phase == "" && !installPending() {
		return nil
	}
	if os.Getenv("HIVELAN_INSTALL") == build {
		if command == "down" && phase == "stopping" || command == "up" && phase == "restarting" {
			return nil
		}
		if command == "up" && phase == "starting" || command == "init" && phase == "replacing" {
			b, err := os.ReadFile(filepath.Join(stateDir(), "install-pending"))
			if err == nil && strings.TrimSpace(string(b)) == build {
				return nil
			}
		}
	}
	return errors.New(recoveryHint())
}

// 旧 CLI 不认维护锁。核对实际移走的文件，只用 link 填空位，绝不覆盖后来写入的解绑。
func restoreLegacyPause(before, next []byte) error {
	path := configPath()
	saved := filepath.Join(stateDir(), "config.before-resume")
	if _, err := os.Lstat(saved); !os.IsNotExist(err) {
		return errors.New("上次停机未完成，请先核对接活设置")
	}
	tmp := filepath.Join(stateDir(), ".config.resume")
	if err := writeFileAtomic(tmp, next, 0600); err != nil {
		return err
	}
	defer os.Remove(tmp)
	if err := os.Rename(path, saved); err != nil {
		return err
	}
	actual, err := os.ReadFile(saved)
	if err != nil || !bytes.Equal(actual, before) || os.Link(tmp, path) != nil {
		if err := os.Link(saved, path); err == nil || os.IsExist(err) {
			os.Remove(saved)
		}
		return errors.New("接活设置有变化或无法恢复，已停止自动启动，请核对最新设置")
	}
	return os.Remove(saved)
}

func instanceID() string {
	for _, arg := range os.Args[1:] {
		if id, ok := strings.CutPrefix(arg, "--instance="); ok {
			return id
		}
	}
	return "foreground"
}

// 没有身份字段的旧版，用系统查监听该端口的进程。
func matchService(s *statusResp, pid int, instance string) bool {
	if pid <= 0 {
		return false
	}
	if s.PID != 0 || s.Instance != "" || s.MaintenanceProto >= maintenanceProto {
		return s.PID == pid && instance != "" && s.Instance == instance
	}
	cfg, err := loadConfigOpt(false)
	if err != nil {
		return false
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "/usr/sbin/lsof", "-nP", "-a", "-p", strconv.Itoa(pid), fmt.Sprintf("-iTCP@127.0.0.1:%d", cfg.WebPort), "-sTCP:LISTEN", "-Fp").Output()
	first, _, _ := strings.Cut(string(out), "\n")
	return err == nil && first == "p"+strconv.Itoa(pid)
}

func pauseLegacy(paused bool) error {
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	var result struct{ OK bool }
	if err = c.call("POST", "/api/pause", map[string]bool{"paused": paused}, &result); err != nil {
		return err
	}
	if !result.OK {
		return errors.New("没能确认旧版的暂停状态")
	}
	return nil
}

// 开始维护前先挡住新的写操作，等已经开始的外派、配对和对账结束。
func (d *Daemon) beginOperation() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.draining || d.cfg.maintaining() {
		return false
	}
	d.operations++
	return true
}

func (d *Daemon) endOperation() {
	d.mu.Lock()
	d.operations--
	d.mu.Unlock()
}

func (d *Daemon) maintain(ctx context.Context, on bool) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.draining {
		return errors.New("正在等待派活和配对完成，请稍后再试")
	}
	if !on {
		if installPending() {
			return errors.New("新版还在检查中，请等安装完成")
		}
		return d.jobs.maintain(false)
	}
	d.draining = true
	defer func() { d.draining = false }()
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	for d.operations > 0 || len(d.sending) > 0 {
		d.mu.Unlock()
		select {
		case <-ctx.Done():
			d.mu.Lock()
			return errors.New("还有派活或配对没完成，请稍后再试")
		case <-time.After(50 * time.Millisecond):
			d.mu.Lock()
		}
	}
	d.loginMu.Lock()
	defer d.loginMu.Unlock()
	if l := d.login; l != nil {
		l.mu.Lock()
		busy := !l.done && l.url != ""
		l.mu.Unlock()
		if busy {
			return errors.New("请等登录完成再试")
		}
	}
	return d.jobs.maintain(true)
}

// 锁的顺序和接活一致。即使任务已报告失败，也要等所有子进程都退出。
func (r *JobRunner) maintain(on bool) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.cfg.mu.Lock()
	defer r.cfg.mu.Unlock()
	if on && r.cfg.Unpairing != "" {
		return errUnpairUnsaved
	}
	if on && r.unsaved > 0 {
		return fmt.Errorf("还有 %d 个活的结果尚未保存，正在重试，请稍后再维护", r.unsaved)
	}
	if on && len(r.cancel) > 0 {
		return fmt.Errorf("这台电脑还有 %d 个活没完全停下，请等它们结束再试", len(r.cancel))
	}
	r.cfg.maintenance = on
	return nil
}

func (d *Daemon) maintenanceHandler(w http.ResponseWriter, r *http.Request) {
	if d.token == "" || r.Header.Get("X-HiveLAN-Token") != d.token {
		writeErr(w, 403, "只有本机命令行可以切换维护状态")
		return
	}
	var on *bool
	if json.NewDecoder(io.LimitReader(r.Body, 128)).Decode(&on) != nil || on == nil {
		writeErr(w, 400, "请指定开启或结束维护")
		return
	}
	if err := d.maintain(r.Context(), *on); err != nil {
		writeErr(w, 409, err.Error())
		return
	}
	writeJSON(w, 200, *on)
}

func setMaintenance(on bool) error {
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	var actual *bool
	if err = c.call("POST", "/api/maintenance", on, &actual); err != nil {
		return err
	}
	if actual == nil || *actual != on {
		return errors.New("没能确认维护状态")
	}
	return nil
}

func cmdMaintenance(args []string) error {
	if len(args) == 1 && args[0] == "resume-legacy" && installPhase() == "stopping" && os.Getenv("HIVELAN_INSTALL") == build {
		return pauseLegacy(false)
	}
	if len(args) != 1 || (args[0] != "on" && args[0] != "off") {
		return errors.New("请用 maintenance on 开始维护，或 maintenance off 结束维护")
	}
	return setMaintenance(args[0] == "on")
}
