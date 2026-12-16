package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"net/http/httptest"
	"os"
	"testing"
	"time"
)

func historyDaemon(cfg *Config) *Daemon {
	return newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
}

func historyState(t *testing.T, d *Daemon, rid, want string) {
	t.Helper()
	out, err := d.confirmRequest(t.Context(), rid)
	if err != nil || out["state"] != want {
		t.Fatalf("%s 应为 %s，得到 %v %v", rid, want, out, err)
	}
}

func TestReceiptSurvivesEviction(t *testing.T) {
	r, cfg := setupRunner(t, "exit 0")
	j := Job{ID: "old", Status: "done", FromID: "local", Req: JobRequest{Agent: "codex", Prompt: "旧任务", RequestID: "web-old"}}
	if err := r.saveCopy(j); err != nil {
		t.Fatal(err)
	}
	// 批量导入旧版明细，只有已完成的 web-old 符合淘汰条件。
	m := map[string]sentRec{"web-old": {Computer: "local", From: "local", At: time.Now().Add(-8 * 24 * time.Hour), JobID: j.ID, Body: bodySum(j.Req)}}
	for i := range 1999 {
		m[fmt.Sprintf("r%d", i)] = sentRec{Computer: "local", From: "local", At: time.Now()}
	}
	b, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(sentToPath(), b, 0600); err != nil {
		t.Fatal(err)
	}
	d := historyDaemon(cfg)
	if err := d.rememberSent("new", sentRec{Computer: "local", At: time.Now()}); err != nil {
		t.Fatal(err)
	}
	// 明细只作迁移输入，模拟旧程序已淘汰该行。
	delete(m, "web-old")
	b, _ = json.Marshal(m)
	if err := os.WriteFile(sentToPath(), b, 0600); err != nil {
		t.Fatal(err)
	}
	historyState(t, d, "web-old", "sent")
	historyState(t, historyDaemon(cfg), "web-old", "sent")
	// 旧版可能在升级前就已淘汰别的编号。
	historyState(t, historyDaemon(cfg), "unknown", "uncertain")
}

func TestDispatchHistoryRollback(t *testing.T) {
	for _, fault := range []string{"旧明细", "明细丢失", "旧账本", "旧摘要", "半行", "账本丢失", "摘要丢失", "全部丢失"} {
		t.Run(fault, func(t *testing.T) {
			t.Setenv("HIVELAN_HOME", t.TempDir())
			cfg := tcfg(ConfigData{Name: "m", Role: "main"})
			d := historyDaemon(cfg)
			historyState(t, d, issued(t, d, "web"), "not_sent")
			if err := os.WriteFile(sentToPath(), []byte("{}"), 0600); err != nil {
				t.Fatal(err)
			}
			read := func(path string) []byte {
				b, err := os.ReadFile(path)
				if err != nil {
					t.Fatal(err)
				}
				return b
			}
			path, head := d.history.path, d.history.head
			detail, log, digest := read(sentToPath()), read(path), read(head)
			// 已有任务编号，但任务文件本身查不到，也不能变成“没派出”。
			if err := d.rememberSent("web-old", sentRec{Computer: "local", From: "local", At: time.Now(), JobID: "done"}); err != nil {
				t.Fatal(err)
			}
			var err error
			switch fault {
			case "旧明细":
				err = os.WriteFile(sentToPath(), detail, 0600)
			case "明细丢失":
				err = os.Remove(sentToPath())
			case "旧账本":
				err = os.WriteFile(path, log, 0600)
			case "旧摘要":
				err = os.WriteFile(head, digest, 0600)
			case "半行":
				err = os.WriteFile(path, append(read(path), '{'), 0600)
			case "账本丢失":
				err = os.Remove(path)
			case "摘要丢失":
				err = os.Remove(head)
			case "全部丢失":
				err = errors.Join(os.Remove(path), os.Remove(head), os.Remove(sentToPath()))
			}
			if err != nil {
				t.Fatal(err)
			}
			if fault != "旧明细" && fault != "明细丢失" {
				historyState(t, d, "missing", "uncertain")
			}
			d = historyDaemon(cfg)
			historyState(t, d, "web-old", "uncertain")
			if fault == "旧明细" || fault == "明细丢失" {
				if v, ok := d.sentLocked("web-old"); !ok || v.JobID != "done" {
					t.Fatal("应从凭证恢复任务编号")
				}
			} else {
				_ = d.abandonRequest("missing")
				historyState(t, d, "missing", "uncertain")
				historyState(t, historyDaemon(cfg), "missing", "uncertain")
			}
		})
	}
}

func TestOldDamageAndLegacyAbandonStayUncertain(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main"})
	old := time.Now().Add(-8 * 24 * time.Hour).UTC().Format(time.RFC3339)
	if err := os.WriteFile(sentDamagedPath(), []byte(old), 0600); err != nil {
		t.Fatal(err)
	}
	d := historyDaemon(cfg)
	historyState(t, d, "missing", "uncertain")
	_ = d.abandonRequest("missing")
	historyState(t, historyDaemon(cfg), "missing", "uncertain")

	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := os.WriteFile(sentToPath(), []byte(`{"old":{"gone":true,"void":true}}`), 0600); err != nil {
		t.Fatal(err)
	}
	historyState(t, historyDaemon(cfg), "old", "uncertain")
	historyState(t, historyDaemon(cfg), "old", "uncertain")
}

func TestAbandonPreservesDispatchOutcome(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main"})
	d := historyDaemon(cfg)
	for id, rec := range map[string]sentRec{
		"sent":     {JobID: "done", Computer: "local", From: "local"},
		"conflict": {Conflict: true}, "void": {Void: true},
	} {
		// 固定交错顺序，在派活占位与登记目标之间确认、放弃。
		if _, _, err := d.beginRequest(id, "sum"); err != nil {
			t.Fatal(err)
		}
		historyState(t, d, id, "uncertain")
		if err := d.abandonRequest(id); err == nil {
			t.Fatal("正在派活时不能抢先放弃")
		}
		if err := d.rememberSent(id, rec); err != nil {
			t.Fatal(err)
		}
		d.endRequest(id)
		if err := d.abandonRequest(id); err != nil {
			t.Fatal(err)
		}
		// 旧快照也不能覆盖已登记的终态或把 Gone 清掉。
		if err := d.rememberSent(id, sentRec{}); err != nil {
			t.Fatal(err)
		}
		got, ok := historyDaemon(cfg).sentLocked(id)
		if !ok || !got.Gone || got.JobID != rec.JobID || got.Void != rec.Void || got.Conflict != rec.Conflict || got.Computer != rec.Computer || got.From != rec.From {
			t.Fatalf("%s 放弃后记录不对：%+v", id, got)
		}
	}
	if err := d.abandonRequest("unknown"); err != nil {
		t.Fatal(err)
	}
	if rec, _ := d.sentLocked("unknown"); rec.Void {
		t.Fatal("放弃不能凭空作废")
	}
}

func TestWebPendingDispatchReturnsOriginalID(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main"})
	d := historyDaemon(cfg)
	first := issued(t, d, "web")
	q := DispatchRequest{Computer: "auto", JobRequest: JobRequest{RequestID: issued(t, d, "web"), Prompt: "任务", Agent: "codex"}}
	check := func() {
		t.Helper()
		d.token = randHex(16)
		body, _ := json.Marshal(q)
		req := httptest.NewRequest("POST", "/api/dispatch", bytes.NewReader(body))
		req.Host = "localhost"
		req.Header.Set("X-HiveLAN-Token", d.token)
		w := httptest.NewRecorder()
		d.localHandler().ServeHTTP(w, req)
		var out map[string]any
		if w.Code != 409 || json.Unmarshal(w.Body.Bytes(), &out) != nil || out["pending_request_id"] != first {
			t.Fatalf("应要求确认原编号，得到 %d %s", w.Code, w.Body)
		}
		if rec, ok := d.sentLocked(q.RequestID); !ok || rec.Alias != first || rec.Computer != "" {
			t.Fatal("第二个编号只能关联原任务")
		}
	}
	if _, _, err := d.beginRequest(first, reqSum(q)); err != nil {
		t.Fatal(err)
	}
	check() // 正在挑电脑
	if err := d.rememberSent(first, sentRec{Sum: reqSum(q), Computer: "local", From: "local", At: time.Now()}); err != nil {
		t.Fatal(err)
	}
	d.endRequest(first)
	d = historyDaemon(cfg)
	q.RequestID = issued(t, d, "web")
	check() // 已重启，回执仍不明
	if err := d.abandonRequest(first); err != nil {
		t.Fatal(err)
	}
	q.RequestID = issued(t, d, "web")
	if _, _, err := d.beginRequest(q.RequestID, reqSum(q)); err != nil {
		t.Fatalf("放弃后应允许新编号：%v", err)
	}
	d.endRequest(q.RequestID)
}

func TestReceiptRollbackCannotEraseJobID(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Role: "main"})
	d := historyDaemon(cfg)
	rec := sentRec{From: "local", Computer: "local", At: time.Now()}
	if err := d.rememberSent("web-a", rec); err != nil {
		t.Fatal(err)
	}
	backups := map[string][]byte{}
	for _, path := range []string{d.history.path, d.history.head} {
		b, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		backups[path] = b
	}
	rec.JobID = "done"
	if err := d.rememberSent("web-a", rec); err != nil {
		t.Fatal(err)
	}
	for path, b := range backups {
		if err := os.WriteFile(path, b, 0600); err != nil {
			t.Fatal(err)
		}
	}
	historyState(t, historyDaemon(cfg), "web-a", "uncertain")
}

func TestConcurrentDispatchAndAbandon(t *testing.T) {
	r, cfg := setupRunner(t, "exit 0")
	d := newDaemon(cfg, NewNode(cfg), r)
	req := DispatchRequest{Computer: "local", JobRequest: JobRequest{RequestID: "web-first", Agent: "codex", Prompt: "任务"}}
	rec := sentRec{Computer: "local", From: "local", Sum: reqSum(req), Body: bodySum(req.JobRequest), At: time.Now(), Agent: req.Agent}
	if err := d.rememberSent(req.RequestID, rec); err != nil {
		t.Fatal(err)
	}
	j, err := d.submitTo(t.Context(), "local", req)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	start := make(chan struct{})
	done := make(chan string, 3)
	go func() { <-start; _, _ = d.dispatch(t.Context(), req); done <- "" }()
	go func() { <-start; _ = d.abandonRequest(req.RequestID); done <- "" }()
	go func() { <-start; out, _ := d.confirmRequest(t.Context(), req.RequestID); done <- out["state"].(string) }()
	close(start)
	for range 3 {
		if state := <-done; state == "not_sent" {
			t.Error("已执行过的活不能误报没派出")
		}
	}
	historyState(t, historyDaemon(cfg), req.RequestID, "sent")
}
