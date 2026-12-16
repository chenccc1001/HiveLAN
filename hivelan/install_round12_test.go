package main

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

func TestSettingsLockRecovery(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("HIVELAN_HOME", home)
	t.Setenv("HIVELAN_INSTALL", "")
	dir := filepath.Join(home, ".local/bin/.hivelan-install.lock")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	pid := filepath.Join(dir, "pid")
	for _, owner := range []string{"", "0", "-1", "123junk", "9999999999999", strconv.Itoa(os.Getpid())} {
		if owner != "" {
			if err := os.WriteFile(pid, []byte(owner), 0600); err != nil {
				t.Fatal(err)
			}
		}
		if release, err := lockSettings("init"); err == nil {
			release()
			t.Fatalf("误回收 %q", owner)
		} else if !strings.Contains(err.Error(), "--recover") {
			t.Fatal(err)
		}
		if got, _ := os.ReadFile(pid); string(got) != owner {
			t.Fatal("锁被修改")
		}
	}
	for _, command := range []string{"init", "up", "down", "unpair"} {
		if err := os.MkdirAll(dir, 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(pid, []byte("99999999\n"), 0600); err != nil {
			t.Fatal(err)
		}
		release, err := lockSettings(command)
		if err != nil {
			t.Fatal(err)
		}
		got, err := os.ReadFile(pid)
		release()
		if err != nil || string(got) != strconv.Itoa(os.Getpid()) {
			t.Fatal("未取得目录锁")
		}
		if _, err := os.Stat(dir); !os.IsNotExist(err) {
			t.Fatal("未释放目录锁")
		}
	}
}

func TestAtomicRenameFailureCleansUp(t *testing.T) {
	dir := t.TempDir()
	target := filepath.Join(dir, "occupied")
	if err := os.Mkdir(target, 0700); err != nil {
		t.Fatal(err)
	}
	for range 3 {
		if err := writeFileAtomic(target, []byte("sample"), 0600); err == nil {
			t.Fatal("目标是目录")
		}
	}
	if entries, err := os.ReadDir(dir); err != nil || len(entries) != 1 || entries[0].Name() != "occupied" {
		t.Fatal("临时文件残留", entries, err)
	}
}
