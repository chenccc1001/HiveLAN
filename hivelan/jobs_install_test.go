package main

import (
	"errors"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestDamagedJobStillReserved(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	req := JobRequest{Agent: "codex", Prompt: "任务", RequestID: "same"}
	from := Caller{ID: "A"}
	info := *readyInfo("test")
	j, err := r.Submit(req, from, info)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	if err := os.WriteFile(filepath.Join(r.dir, j.ID+".json"), []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	r = NewJobRunner(cfg)
	if _, err := r.Submit(req, from, info); err == nil || err.Error() != "这个活的记录坏了，不会重复做" || r.Running() != 0 {
		t.Fatalf("损坏的记录没挡住重试：%v", err)
	}
	other, err := r.Submit(req, Caller{ID: "B"}, info)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, other.ID, func(j Job) bool { return !j.active() })
	if err := os.WriteFile(filepath.Join(r.dir, "requests.idx"), []byte("null"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := NewJobRunner(cfg).Submit(req, from, info); err == nil {
		t.Fatal("索引损坏时不能重做")
	}
}

func TestOldJobIndexAndWarning(t *testing.T) {
	r, cfg := setupRunner(t, "exit 1")
	req := JobRequest{Agent: "antigravity", Prompt: "test", RequestID: "old", Mode: "task"}
	old := Job{ID: "old", FromID: "A", Req: req, Status: "failed", Error: "PRIVATE", Result: "PRIVATE", LogTail: "PRIVATE"}
	if err := r.saveCopy(old); err != nil {
		t.Fatal(err)
	}
	r = NewJobRunner(cfg)
	if _, err := os.Stat(filepath.Join(r.dir, "requests.idx")); err != nil {
		t.Fatal(err)
	}
	j, ok := r.Get("old", "A", true)
	duplicate, err := r.Submit(req, Caller{ID: "A"}, *readyInfo("test"))
	if !ok || err != nil || strings.Contains(formatJob(j)+formatJob(duplicate)+formatJob(r.List("", 1)[0]), "PRIVATE") {
		t.Fatal("旧任务泄露了原始事件或无法去重")
	}
	if !strings.HasPrefix(formatJob(Job{Status: "done", Warning: "有操作没执行"}), "⚠ WARNING") {
		t.Fatal("警告应该先于成功状态")
	}
}

func TestMaintenanceAndRevocation(t *testing.T) {
	r, cfg := setupRunner(t, "sleep 30")
	d := newDaemon(cfg, NewNode(cfg), r)
	d.token = "test"
	h := d.localHandler()
	change := func(token, body string) int {
		req := httptest.NewRequest("POST", "/api/maintenance", strings.NewReader(body))
		req.Host = "localhost"
		req.Header.Set("X-HiveLAN-Token", token)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		return w.Code
	}
	info := *readyInfo("test")
	submit := func() (Job, error) {
		return r.Submit(JobRequest{Agent: "codex", RequestID: "once", Prompt: "test"}, Caller{ID: "A"}, info)
	}
	if change("", "true") == 200 || change(d.token, "true") != 200 {
		t.Fatal("只有命令行可以进入维护")
	}
	if _, err := submit(); !errors.Is(err, errMaintenance) || !errors.Is(cfg.setPaused(true), errMaintenance) {
		t.Fatal("维护中不应接活或更改设置")
	}
	if change(d.token, "false") != 200 {
		t.Fatal("退出维护失败")
	}
	if err := cfg.update(func(c *ConfigData) error { c.MainID = "B"; return nil }); err != nil {
		t.Fatal(err)
	}
	if _, err := submit(); err == nil || len(r.jobs) != 0 || len(r.requests) != 0 || r.Running() != 0 {
		t.Fatal("撤权后仍使用了之前的许可")
	}
	if err := cfg.update(func(c *ConfigData) error { c.MainID = "A"; return nil }); err != nil {
		t.Fatal(err)
	}
	j, err := submit()
	if err != nil {
		t.Fatal(err)
	}
	defer func() { r.Cancel(j.ID); waitFor(t, r, j.ID, func(j Job) bool { return !j.active() }) }()
	if change(d.token, "true") != 409 || cfg.maintaining() {
		t.Fatal("接活后不能进入维护")
	}
}

func TestCancelDuringGitStatus(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	dir := t.TempDir()
	cfg.Projects["test"] = dir
	if err := os.Mkdir(filepath.Join(dir, ".git"), 0700); err != nil {
		t.Fatal(err)
	}
	git := filepath.Join(filepath.Dir(findBin("codex")), "git")
	if err := os.WriteFile(git, []byte(`#!/bin/sh
if [ "$1" = status ]; then
 touch checking
 while [ ! -f resume ]; do sleep 0.05; done
 exit 1
fi
echo abcdef
`), 0755); err != nil {
		t.Fatal(err)
	}
	j, err := r.Submit(JobRequest{Agent: "codex", Prompt: "test", Project: "test"}, Caller{ID: "A"}, *readyInfo("test"))
	if err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for !fileExists(filepath.Join(dir, "checking")) && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if !fileExists(filepath.Join(dir, "checking")) || !r.Cancel(j.ID) {
		t.Fatal("没能在检查改动期间取消")
	}
	if err := os.WriteFile(filepath.Join(dir, "resume"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	j = waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	if j.Status != "canceled" || !strings.Contains(j.Changes, "没能检查改动") || r.Cancel(j.ID) {
		t.Fatalf("取消结果不对：%+v", j)
	}
}

func TestInstallCommandKeepsInviteOutOfHistory(t *testing.T) {
	d := Daemon{cfg: tcfg(ConfigData{})}
	_, cmd := d.installSentence("test-invite")
	if strings.Contains(cmd, "test-invite") || strings.Contains(cmd, "pull") || !strings.Contains(cmd, "mktemp -d") || !strings.Contains(cmd, "--invite-stdin") {
		t.Fatal("备用命令不应复用旧目录或包含邀请")
	}
}
