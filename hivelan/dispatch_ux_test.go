package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestDispatchRefusalAndUnknownID(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	d := historyDaemon(tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "demo"}}}))
	d.node.selfID = "M"
	info := readyInfo("工人机 A")
	info.ID, info.YourHelper, info.RequestGeneration, info.BoundSID = "A", true, "demo", "demo"
	d.node.peers = map[string]*PeerView{"A": {ID: "A", Name: "hive-a", Addr: "hive-a", Online: true, Info: info}}
	d.token = randHex(16)
	srv := httptest.NewServer(d.localHandler())
	defer srv.Close()
	c := localClient{base: srv.URL, token: d.token, hc: srv.Client()}
	code, body, posts := 409, "", 0
	d.dispatchClient = func(time.Duration) *http.Client {
		return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/peer/info" {
				b, _ := json.Marshal(info)
				return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(string(b)))}, nil
			}
			if r.URL.Path != "/peer/jobs" {
				t.Errorf("意外请求 %s", r.URL.Path)
			}
			posts++
			return &http.Response{StatusCode: code, Body: io.NopCloser(strings.NewReader(body))}, nil
		})}
	}
	q := DispatchRequest{Computer: "local", JobRequest: JobRequest{Prompt: "检查", Agent: "codex", RequestID: "ai-old-demo"}}
	check := func() dispatchError {
		t.Helper()
		err := c.dispatch(q, &Job{})
		e, ok := err.(dispatchError)
		if !ok || e["request_id"] != q.RequestID {
			t.Fatalf("缺少结构化回执 %v", err)
		}
		return e
	}
	if e := check(); e["uncertain"] != true || e["retry_without_request_id_for_new_task"] != true || !strings.Contains(e.Error(), "新任务不要带 -request-id") || len(d.jobs.List("", 10)) != 0 {
		t.Fatal(e)
	}
	q.RequestID = issued(t, d, "cli")
	historyState(t, d, q.RequestID, "not_sent")
	if e := check(); e["state"] != "not_sent" || !strings.Contains(e.Error(), "新任务直接重新运行即可") {
		t.Fatal(e)
	}
	q.Computer = "A"
	for _, reason := range []string{"正忙（已有 2 个活）", "暂停接活中", "codex 没登录"} {
		q.RequestID = issued(t, d, "web")
		body = `{"error":"` + reason + `"}`
		e := check()
		if e["state"] != "not_sent" || e["error"] != reason || e["hint"] != "这个编号没有派出，新任务直接重新运行即可" {
			t.Fatal(e)
		}
		d.mu.Lock()
		pending := d.webPending[reqSum(q)]
		d.mu.Unlock()
		if pending != "" {
			t.Fatal("明确拒收仍占用网页编号")
		}
	}
	if posts != 3 {
		t.Fatal(posts)
	}
	for _, tc := range []struct {
		status int
		reply  string
	}{{409, `{"error":`}, {503, `{"error":"正忙"}`}, {409, `{"error":"正忙","uncertain":true}`}} {
		code, body = tc.status, tc.reply
		q.RequestID = issued(t, d, "cli")
		if e := check(); e["uncertain"] != true || e["state"] != nil || e["retry_without_request_id_for_new_task"] != nil {
			t.Fatal(e)
		}
	}
}
