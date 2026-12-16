package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

var errMaintenance = errors.New("HiveLAN 正在维护，请等安装结束再试")

func (c *Config) maintaining() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.maintenance
}

const maintenanceProto = 2
const recoveryHint = "上次安装还没完成。请把这句话复制给 AI：请重新运行 HiveLAN 仓库的 bash scripts/install.sh 继续恢复上次安装，再用 ~/.local/bin/hivelan doctor 检查。"

func installPhase() string {
	b, err := os.ReadFile(filepath.Join(stateDir(), "install-stage"))
	if os.IsNotExist(err) {
		return ""
	}
	lines := strings.Split(string(b), "\n")
	if err != nil || len(lines) < 11 || lines[0] != "v2" || lines[1] == "" {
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

func checkInstall(command string) error {
	phase := installPhase()
	if phase == "" && !installPending() {
		return nil
	}
	if os.Getenv("HIVELAN_INSTALL") == build {
		if command == "down" && phase == "stopping" || command == "up" && phase == "restarting" {
			return nil
		}
		if command == "up" && phase == "starting" {
			b, err := os.ReadFile(filepath.Join(stateDir(), "install-pending"))
			if err == nil && strings.TrimSpace(string(b)) == build {
				return nil
			}
		}
	}
	return errors.New(recoveryHint)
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
	out, err := exec.Command("/usr/sbin/lsof", "-nP", "-a", "-p", strconv.Itoa(pid), fmt.Sprintf("-iTCP@127.0.0.1:%d", cfg.WebPort), "-sTCP:LISTEN", "-Fp").Output()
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
