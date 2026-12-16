package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
)

var errMaintenance = errors.New("HiveLAN 正在维护，请等安装结束再试")

func (c *Config) maintaining() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.maintenance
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
	if err := d.jobs.maintain(*on); err != nil {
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
	if len(args) != 1 || (args[0] != "on" && args[0] != "off") {
		return errors.New("请用 maintenance on 开始维护，或 maintenance off 结束维护")
	}
	return setMaintenance(args[0] == "on")
}
