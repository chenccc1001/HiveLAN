package main

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestOfflineSettingsDuringRecovery(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("HIVELAN_HOME", home)
	t.Setenv("HIVELAN_INSTALL", "")
	cfg := &Config{ConfigData: ConfigData{Schema: configSchema, Role: "helper", MainID: "main", BoundSID: "first", WebPort: 0}}
	if err := cfg.Save(); err != nil {
		t.Fatal(err)
	}
	stage := filepath.Join(home, "install-stage")
	for _, phase := range []string{"replacing", "starting", "restarting"} {
		if err := os.WriteFile(stage, []byte("v2\n"+phase+"\nbackup\n1\nhelper\nold\n1\n1\n0\nnew\nhelper\n"), 0600); err != nil {
			t.Fatal(err)
		}
		for _, err := range []error{cmdUnpair(), cmdInit(nil)} {
			if err == nil || !strings.Contains(err.Error(), "install.sh --recover") {
				t.Fatalf("%s 未阻止设置修改 %v", phase, err)
			}
		}
	}
	if err := os.Remove(stage); err != nil {
		t.Fatal(err)
	}
	release, err := lockSettings("init")
	if err != nil {
		t.Fatal(err)
	}
	if err = os.Remove(filepath.Join(home, ".local/bin/.hivelan-install.lock/pid")); err != nil {
		t.Fatal(err)
	}
	if err = os.Remove(filepath.Join(home, ".local/bin/.hivelan-install.lock")); err != nil {
		t.Fatal(err)
	}
	if cmdUnpair() == nil || cmdInit(nil) == nil {
		t.Fatal("未持有目录锁时系统锁仍应生效")
	}
	release()
	if err = os.Mkdir(revokedPath(), 0700); err != nil {
		t.Fatal(err)
	}
	if err = cmdUnpair(); err == nil || !strings.Contains(err.Error(), "解除配对记录") {
		t.Fatalf("未报告撤销写入失败 %v", err)
	}
	if err = os.Remove(revokedPath()); err != nil {
		t.Fatal(err)
	}
	before, err := loadConfigOpt(false)
	if err != nil || before.MainID != "main" {
		t.Fatalf("撤销记录失败时不应清除绑定 %v", err)
	}
	if err = cmdUnpair(); err != nil {
		t.Fatal(err)
	}
	if err = cfg.Save(); err != nil {
		t.Fatal(err)
	}
	if !unpairedBefore(cfg.MainID, cfg.BoundSID) || unpairedBefore(cfg.MainID, "other") {
		t.Fatal("还原旧配置后应只撤销原绑定")
	}
}

func TestUnsavedResultBlocksMaintenance(t *testing.T) {
	r, cfg := setupRunner(t, "exit 0")
	j := &Job{ID: "example", Status: "done", Result: "ok", Warning: "原有提示"}
	path := filepath.Join(r.dir, j.ID+".json")
	if err := os.MkdirAll(path, 0700); err != nil {
		t.Fatal(err)
	}
	r.mu.Lock()
	r.jobs[j.ID] = j
	r.saveFinalLocked(j)
	r.mu.Unlock()
	got, ok := r.Get(j.ID, "", false)
	if !ok || got.Status != "saving" || !strings.Contains(formatJob(got), "结果尚未保存") || !strings.Contains(got.Warning, "原有提示") {
		t.Fatalf("结果状态错误 %+v", got)
	}
	if err := r.maintain(true); err == nil || !strings.Contains(err.Error(), "尚未保存") {
		t.Fatalf("未阻止维护 %v", err)
	}
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return j.Status == "done" })
	if err := r.maintain(true); err != nil {
		t.Fatal(err)
	}
	saved, ok := NewJobRunner(cfg).Get(j.ID, "", false)
	if !ok || saved.Status != "done" || saved.Result != "ok" || saved.Warning != "原有提示" {
		t.Fatalf("重试未完整保存结果 %+v", saved)
	}
}
