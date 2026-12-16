package main

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestReviewInitCrash(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{})
	r := JobRunner{dir: jobsDir()}
	if _, err := r.loadDecisions(); err != nil {
		t.Fatal(err)
	}
	// 模拟接单日志写完，首份编号表还没发布便退出。
	for range 2 {
		next := NewJobRunner(c)
		if _, got, err := next.LookupRequest("A", "new"); got || err != nil {
			t.Fatal("未能恢复首次初始化", err)
		}
	}
	// 正常初始化后的索引丢失即使日志为空，也不是同一类中断。
	if err := os.Remove(filepath.Join(jobsDir(), "requests.idx")); err != nil {
		t.Fatal(err)
	}
	if _, _, err := NewJobRunner(c).VoidRequest("A", "other"); err == nil {
		t.Fatal("没有初始化标记，不能猜测空索引")
	}
}

func TestReviewOldHelperRestore(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	if _, _, err := r.VoidRequest("A", "earlier"); err != nil {
		t.Fatal(err)
	}
	idx, err := os.ReadFile(filepath.Join(r.dir, "requests.idx"))
	if err != nil {
		t.Fatal(err)
	}
	req := JobRequest{Agent: "codex", Prompt: "任务", RequestID: "web-old"}
	from, info := Caller{ID: "A"}, *readyInfo("test")
	j, err := r.Submit(req, from, info)
	if err != nil {
		t.Fatal(err)
	}
	if done := waitFor(t, r, j.ID, func(j Job) bool { return !j.active() }); done.Status != "done" {
		t.Fatal(done.Status)
	}
	// 升级前的早期备份只有合法旧索引，不包含接单日志或后来的任务。
	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := writeFileAtomic(filepath.Join(jobsDir(), "requests.idx"), idx, 0600); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		r = NewJobRunner(cfg)
		if _, _, err := r.LookupRequest("A", "earlier"); !errors.Is(err, errVoided) {
			t.Fatal("旧作废记录没有保留", err)
		}
		if _, _, err := r.VoidRequest("A", req.RequestID); !errors.Is(err, errHistory) {
			t.Fatal("已经执行过的旧编号不能作废", err)
		}
		if _, err := r.Submit(req, from, info); !errors.Is(err, errHistory) {
			t.Fatal("不能重接未知旧编号", err)
		}
		if _, _, err := r.VoidRequestGeneration("A", req.RequestID, "other"); !errors.Is(err, errHistory) {
			t.Fatal("代次不匹配不能作废", err)
		}
	}
	generation := r.decisions.generation
	if _, got, err := r.VoidRequestGeneration("A", "unused", generation); err != nil || got {
		t.Fatal("升级后新编号可以确认作废", err)
	}
	req.RequestID = "web-new"
	j, err = r.SubmitGeneration(req, from, info, generation)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	r = NewJobRunner(cfg)
	if _, _, err := r.LookupRequestGeneration("A", "unused", generation); !errors.Is(err, errVoided) {
		t.Fatal("本代作废未保存", err)
	}
	if found, got, err := r.VoidRequest("A", req.RequestID); !got || err != nil || found.ID != j.ID {
		t.Fatal("不应丢失已执行的任务", err)
	}
}
