package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSavingCountsAndExecutionResult(t *testing.T) {
	r, cfg := setupRunner(t, "exit 0")
	want := map[string]string{}
	for i := range 21 {
		j := &Job{ID: fmt.Sprintf("task%d", i), Status: []string{"done", "failed", "canceled"}[i%3], Warning: "执行提示"}
		want[j.ID] = j.Status
		if err := os.Mkdir(filepath.Join(r.dir, j.ID+".json"), 0700); err != nil {
			t.Fatal(err)
		}
		r.mu.Lock()
		r.jobs[j.ID] = j
		r.saveFinalLocked(j)
		r.mu.Unlock()
	}
	r.mu.Lock()
	r.cancel["task0"] = func() {}
	r.mu.Unlock()
	if n := localInfo(cfg, r, "local", nil).Running; n != 21 {
		t.Fatalf("活跃任务应为 21，得到 %d", n)
	}
	list := r.List("", 20)
	if len(list) != 21 {
		t.Fatal(len(list))
	}
	for _, j := range list {
		if j.ExecutionStatus != want[j.ID] || j.Status != "saving" || j.SaveWarning == "" || j.Warning != "执行提示" || !strings.Contains(formatJob(j), j.ExecutionStatus) {
			t.Fatal(j.ID)
		}
		if err := os.Remove(filepath.Join(r.dir, j.ID+".json")); err != nil {
			t.Fatal(err)
		}
	}
	r.mu.Lock()
	delete(r.cancel, "task0")
	r.mu.Unlock()
	for i := range 21 {
		j := waitFor(t, r, fmt.Sprintf("task%d", i), func(j Job) bool { return !j.active() })
		if j.ExecutionStatus != "" || j.SaveWarning != "" || j.Status != []string{"done", "failed", "canceled"}[i%3] {
			t.Fatal(j.ID)
		}
	}
	if r.Running() != 0 {
		t.Fatal("保存完成后仍算活跃")
	}
}
