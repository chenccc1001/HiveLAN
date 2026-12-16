package main

import (
	"os"
	"testing"
)

func TestReviewRestore(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	d := newDaemon(c, NewNode(c), r)
	historyState(t, d, "unused", "not_sent")
	snapshot := map[string][]byte{}
	for _, path := range []string{d.history.path, d.history.head, sentToPath()} {
		b, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		snapshot[path] = b
	}
	q := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "demo", RequestID: "web-r"}}
	j, err := d.dispatch(t.Context(), q)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	// 旧日志、摘要和明细互相吻合，但接单端仍保存着后来的任务。
	for path, b := range snapshot {
		if err := os.WriteFile(path, b, 0600); err != nil {
			t.Fatal(err)
		}
	}
	for range 2 {
		d = historyDaemon(c)
		got, ok, err := d.jobs.LookupRequest("local", q.RequestID)
		if !ok || err != nil || got.Status != "done" || got.ID != j.ID {
			t.Fatalf("本机完成记录丢失，状态 %s，错误 %v", got.Status, err)
		}
		out, err := d.confirmRequest(t.Context(), q.RequestID)
		found, ok := out["job"].(Job)
		if err != nil || out["state"] != "sent" || !ok || found.ID != j.ID {
			t.Fatalf("应找回本机原任务，得到 %v，错误 %v", out, err)
		}
		// 同一批回滚也可能丢掉跨机记录，仅凭本机查不到不能断定没派出。
		historyState(t, d, "web-unknown", "uncertain")
	}
}

func TestReviewOld(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	_ = newDaemon(c, NewNode(c), r)
	if err := os.WriteFile(sentToPath(), []byte(`{"web-old":{"computer":"local","from":"local","job_id":"demo"}}`), 0600); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		d := historyDaemon(c)
		if rec, ok := d.sentLocked("web-old"); !ok || rec.JobID != "demo" {
			t.Fatal("旧明细中的任务编号丢失")
		}
		historyState(t, d, "web-unknown", "uncertain")
		if _, _, err := d.beginRequest("web-new", "new"); err != nil {
			t.Fatal(err)
		}
		d.endRequest("web-new")
	}
}

func TestReviewLegacyRetry(t *testing.T) {
	for _, tc := range []struct {
		name, self         string
		duplicate, changed bool
	}{
		{name: "旧联网来源", self: "A"},
		{name: "身份变化", self: "B"},
		{name: "两条本机记录", self: "A", duplicate: true},
		{name: "重试内容不同", self: "A", changed: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			r, c := setupRunner(t, "echo ok")
			q := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "demo", RequestID: "old-A"}}
			submit := func(owner string) Job {
				t.Helper()
				i := *readyInfo("demo")
				i.local, i.ID = true, owner
				j, err := r.Submit(q.JobRequest, Caller{ID: owner}, i)
				if err != nil {
					t.Fatal(err)
				}
				return waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
			}
			original := submit("A")
			if tc.duplicate {
				submit("local")
			}
			before := len(r.List("", 10))
			d := historyDaemon(c)
			d.node.selfID = tc.self
			ambiguous := tc.duplicate || tc.self != "A"
			historyState(t, d, q.RequestID, "uncertain")
			if tc.changed {
				q.Prompt = "另一件事"
			}
			got, err := d.dispatch(t.Context(), q)
			if err == nil {
				waitFor(t, d.jobs, got.ID, func(j Job) bool { return !j.active() })
				if ambiguous || tc.changed || got.ID != original.ID {
					t.Fatalf("误接受同号重试，返回任务 %s", got.ID)
				}
			}
			if after := len(d.jobs.List("", 10)); after != before {
				t.Fatalf("重试前有 %d 条任务，重试后有 %d 条", before, after)
			}
		})
	}
}

func TestUnprovenAppendIsolated(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	d := newDaemon(c, NewNode(c), r)
	path := d.history.path
	f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0600)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.WriteString(`{"id":"web-old","computer":"local"}` + "\n"); err != nil {
		t.Fatal(err)
	}
	if err = f.Sync(); err != nil {
		t.Fatal(err)
	}
	if err = f.Close(); err != nil {
		t.Fatal(err)
	}
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	for range 2 {
		d = historyDaemon(c)
		if _, _, err := d.beginRequest("web-new", "new"); err != nil {
			t.Fatal(err)
		}
		d.endRequest("web-new")
		historyState(t, d, "web-old", "uncertain")
		q := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "新活", RequestID: "web-old"}}
		if _, err := d.dispatch(t.Context(), q); err == nil {
			t.Fatal("旧号不能重发")
		}
		epoch, ok := d.statusView()["request_epoch"].(string)
		if !ok || epoch == "" {
			t.Fatal("网页拿不到新编号代次")
		}
		q.RequestID = "web-" + epoch + "-new"
		j, err := d.dispatch(t.Context(), q)
		if err != nil {
			t.Fatal(err)
		}
		waitFor(t, d.jobs, j.ID, func(j Job) bool { return !j.active() })
		historyState(t, historyDaemon(c), q.RequestID, "sent")
		if after, err := os.ReadFile(path); err != nil || string(after) != string(before) {
			t.Fatal("不能重写原件")
		}
	}
}
