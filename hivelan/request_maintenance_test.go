package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestLookupRequestProtection(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	req := JobRequest{Agent: "codex", Prompt: "test", RequestID: "once"}
	j, err := r.Submit(req, Caller{ID: "A"}, *readyInfo("test"))
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	d := newDaemon(cfg, NewNode(cfg), r)
	if err := d.maintain(t.Context(), true); err != nil {
		t.Fatal(err)
	}
	check := func(owner string, code int, want string) {
		t.Helper()
		q := httptest.NewRequest("GET", "/peer/requests/once", nil)
		q.SetPathValue("rid", "once")
		q.Header.Set(generationHeader, r.decisions.generation)
		w := httptest.NewRecorder()
		d.requestHandler(w, q.WithContext(context.WithValue(q.Context(), callerKey{}, Caller{ID: owner})))
		if w.Code != code || !strings.Contains(w.Body.String(), want) {
			t.Fatalf("%d %s", w.Code, w.Body)
		}
	}
	check("A", 200, j.ID)
	check("B", 404, `"never_received":true`)
	wrong, _ := json.Marshal(map[string]string{requestKey("A", "other"): j.ID})
	if err := os.WriteFile(filepath.Join(r.dir, "requests.idx"), wrong, 0600); err != nil {
		t.Fatal(err)
	}
	check("A", 503, `"uncertain":true`)
	if err := d.maintain(t.Context(), false); err != nil {
		t.Fatal(err)
	}
	r = NewJobRunner(cfg)
	for _, rid := range []string{"once", "other"} {
		if _, _, err := r.LookupRequest("A", rid); err == nil {
			t.Fatal("索引冲突仍能查单")
		}
		req.RequestID = rid
		if _, err := r.Submit(req, Caller{ID: "A"}, *readyInfo("test")); err == nil {
			t.Fatal("索引冲突仍能接单")
		}
	}
}

func TestReservationRollback(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	dir := filepath.Join(r.dir, "blocked.json")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	j := Job{ID: "blocked", FromID: "A", Req: JobRequest{RequestID: "retry", Agent: "codex", Prompt: "test"}}
	if err := r.reserveAndSaveLocked(j); err == nil {
		t.Fatal("应当写入失败")
	}
	if err := os.Remove(dir); err != nil {
		t.Fatal(err)
	}
	for _, runner := range []*JobRunner{r, NewJobRunner(cfg)} {
		if _, found, err := runner.LookupRequest("A", "retry"); err != nil || found {
			t.Fatalf("预留未撤回 %v", err)
		}
	}
	got, err := r.Submit(j.Req, Caller{ID: "A"}, *readyInfo("test"))
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, got.ID, func(j Job) bool { return !j.active() })
}

func TestDrainSending(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	d := newDaemon(cfg, NewNode(cfg), r)
	d.sending["pending"] = true
	ctx, cancel := context.WithTimeout(t.Context(), time.Second)
	defer cancel()
	done := make(chan error, 1)
	go func() { done <- d.maintain(ctx, true) }()
	select {
	case err := <-done:
		t.Fatalf("没等派活完成 %v", err)
	case <-time.After(80 * time.Millisecond):
	}
	d.mu.Lock()
	delete(d.sending, "pending")
	d.mu.Unlock()
	if err := <-done; err != nil || d.beginOperation() {
		t.Fatalf("维护期间仍能写入 %v", err)
	}
	path := filepath.Join(stateDir(), "install-pending")
	if err := writeFileAtomic(path, []byte(build), 0600); err != nil {
		t.Fatal(err)
	}
	if !installPending() || d.maintain(ctx, false) == nil {
		t.Fatal("核验前不能解除维护")
	}
}

func TestUncertainDispatchClients(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/requests/new" {
			var in struct{ Prefix string }
			json.NewDecoder(r.Body).Decode(&in)
			writeJSON(w, 200, map[string]string{"request_id": in.Prefix + "-original"})
			return
		}
		var q DispatchRequest
		json.NewDecoder(r.Body).Decode(&q)
		switch q.Prompt {
		case "忙":
			writeJSON(w, 409, map[string]any{"state": "not_sent", "error": "正忙", "request_id": q.RequestID})
			return
		case "新任务":
			writeJSON(w, 503, map[string]any{"uncertain": true, "unknown_request_id": true, "error": errUnknownRequest.Error(), "request_id": q.RequestID})
			return
		}
		writeJSON(w, 503, map[string]any{"error": "回执不明", "uncertain": true, "request_id": "original", "picked_computer": "A", "picked_agent": "codex"})
	}))
	defer srv.Close()
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	for name, data := range map[string]string{"config.json": fmt.Sprintf(`{"web_port":%d}`, port), "token": "test"} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
	}
	verify := func(raw string) {
		t.Helper()
		var e dispatchError
		if json.Unmarshal([]byte(raw), &e) != nil || e["uncertain"] != true || e["request_id"] != "original" || e["computer"] != "auto" || e["picked_computer"] != "A" || !strings.Contains(fmt.Sprint(e["hint"]), "同一个 request_id") {
			t.Fatal(raw)
		}
	}
	old := os.Stdout
	reader, writer, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	os.Stdout = writer
	err = cmdDispatch([]string{"-json", "test"})
	os.Stdout = old
	writer.Close()
	if err == nil {
		t.Fatal("不应报告成功")
	}
	b, _ := io.ReadAll(reader)
	verify(string(b))
	verify(err.Error())
	res, rpcErr := mcpHandle(rpcReq{Method: "tools/call", Params: json.RawMessage(`{"name":"hivelan_dispatch","arguments":{"prompt":"test"}}`)})
	if rpcErr != nil {
		t.Fatal(rpcErr)
	}
	b, _ = json.Marshal(res.(map[string]any)["structuredContent"])
	verify(string(b))

	for _, tc := range []struct{ prompt, want, field string }{
		{"忙", "这个编号没有派出，新任务直接重新运行即可", "state"},
		{"新任务", "新任务不要带 -request-id", "retry_without_request_id_for_new_task"},
	} {
		args := []string{tc.prompt}
		if tc.prompt == "新任务" {
			args = []string{"-request-id", "ai-old-demo", tc.prompt}
		}
		if err := cmdDispatch(args); err == nil || !strings.Contains(err.Error(), tc.want) || strings.Contains(err.Error(), "重试时用同一个") {
			t.Fatal(err)
		}
		params, _ := json.Marshal(map[string]any{"name": "hivelan_dispatch", "arguments": map[string]string{"prompt": tc.prompt, "request_id": "ai-old-demo"}})
		res, rpcErr := mcpHandle(rpcReq{Method: "tools/call", Params: params})
		if rpcErr != nil {
			t.Fatal(rpcErr)
		}
		e, ok := res.(map[string]any)["structuredContent"].(dispatchError)
		if !ok || e[tc.field] == nil || !strings.Contains(e.Error(), tc.want) {
			t.Fatal(res)
		}
	}
}

func TestUnknownDaemonDoesNotRestart(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HOME", dir)
	t.Setenv("HIVELAN_HOME", dir)
	t.Setenv("PATH", dir)
	if err := os.WriteFile(filepath.Join(dir, "launchctl"), []byte("#!/bin/sh\nif [ \"$1\" = print ]; then echo 'pid = 123'; else echo bad > \"$HOME/changed\"; fi\n"), 0700); err != nil {
		t.Fatal(err)
	}
	if cmdUp() == nil || cmdDown() == nil {
		t.Fatal("状态不明时不能启停")
	}
	if _, err := os.Stat(filepath.Join(dir, "changed")); !os.IsNotExist(err) {
		t.Fatal("不应改启动项")
	}
}

func TestInterruptedReservation(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	r.requests[requestKey("A", "before")] = reservedPrefix + "pending"
	r.requests[requestKey("A", "after")] = "accepted"
	if err := r.saveIndex(); err != nil {
		t.Fatal(err)
	}
	r = NewJobRunner(cfg)
	if _, found, err := r.LookupRequest("A", "before"); err != nil || found {
		t.Fatalf("预留被当成已接单 %v", err)
	}
	if _, _, err := r.LookupRequest("A", "after"); err == nil {
		t.Fatal("已接单但文件丢失，不能当作没接过")
	}
}
