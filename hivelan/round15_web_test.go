package main

import (
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestPairConfirmOnly(t *testing.T) {
	for _, state := range []string{"sent", "not_sent", "uncertain"} {
		t.Run(state, func(t *testing.T) {
			t.Setenv("HIVELAN_HOME", t.TempDir())
			const rid = "pairtest-demo"
			cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "demo"}},
				Pair: &PairRecord{SID: "demo", PairedID: "A", TestAttempt: 1, TestRequest: rid, TestAgent: "codex", TestUnsure: true, TestErr: "回执中断"}})
			d := historyDaemon(cfg)
			d.node.selfID = "M"
			info := readyInfo("工人机 A")
			info.ID, info.YourHelper = "A", true
			info.Paused, info.RequestGeneration, info.BoundSID = true, "demo", "demo"
			d.node.peers = map[string]*PeerView{"A": {ID: "A", Name: "hive-a", Addr: "hive-a", Online: true, Info: info}}
			req := DispatchRequest{Computer: "A", JobRequest: JobRequest{RequestID: rid, Agent: "codex", Prompt: pairPrompt}}
			rec := sentRec{Install: d.installID, SID: "demo", Computer: "A", From: "M", Generation: "demo", Sum: reqSum(req), Body: bodySum(req.JobRequest), Agent: "codex", At: time.Now()}
			if err := d.rememberSent(rid, rec); err != nil {
				t.Fatal(err)
			}
			job := Job{ID: "0101-123456-abcdef01", Req: req.JobRequest, FromID: "M", Status: "done"}
			calls := 0
			d.dispatchClient = func(time.Duration) *http.Client {
				return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
					if r.URL.Path == "/peer/info" {
						b, _ := json.Marshal(info)
						return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(string(b)))}, nil
					}
					calls++
					if r.Method != "POST" || r.URL.Path != "/peer/requests/"+rid+"/void" {
						t.Fatalf("确认时不允许补派 %s %s", r.Method, r.URL.Path)
					}
					h := http.Header{}
					h.Set(generationHeader, "demo")
					code, body := 200, `{"voided":true}`
					switch state {
					case "sent":
						b, _ := json.Marshal(job)
						body = string(b)
					case "uncertain":
						code, body = 503, `{"uncertain":true}`
					}
					return &http.Response{Header: h, StatusCode: code, Body: io.NopCloser(strings.NewReader(body))}, nil
				})}
			}
			j, err := d.startPairTest(t.Context(), "demo", 1, "codex")
			if err != nil || calls != 1 {
				t.Fatal(err, calls)
			}
			p := d.currentPair()
			switch state {
			case "sent":
				if j.ID != job.ID || p.TestID != job.ID || p.TestUnsure || p.TestErr != "" || p.TestRequest != rid {
					t.Fatal("没有认领原任务")
				}
			case "uncertain":
				if !p.TestUnsure || p.TestRequest != rid || p.TestErr == "" {
					t.Fatal("丢失原编号")
				}
				if _, err := d.startPairTest(t.Context(), "demo", p.TestAttempt, "claude"); err == nil {
					t.Fatal("不确定时不应换 AI")
				}
			case "not_sent":
				if p.TestUnsure || p.TestRequest != "" || p.TestErr == "" {
					t.Fatal("作废后仍卡在旧编号")
				}
				if _, err := d.startPairTest(t.Context(), "demo", 1, "codex"); err == nil || d.currentPair().TestRequest != "" {
					t.Fatal("旧页面确认触发了重派")
				}
				info.Paused = false
				d.dispatchClient = func(time.Duration) *http.Client {
					return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
						if r.URL.Path == "/peer/info" {
							b, _ := json.Marshal(info)
							return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(string(b)))}, nil
						}
						if r.URL.Path != "/peer/jobs" || json.NewDecoder(r.Body).Decode(&job.Req) != nil || job.Req.RequestID == rid {
							t.Fatal("恢复接活后应使用新编号")
						}
						job.ID = "0101-123456-abcdef02"
						b, _ := json.Marshal(job)
						return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(string(b)))}, nil
					})}
				}
				if next, err := d.startPairTest(t.Context(), "demo", p.TestAttempt, "codex"); err != nil || next.ID != job.ID {
					t.Fatal("恢复接活后试跑失败", err)
				}
				if next := d.currentPair().TestRequest; next == rid || !strings.HasPrefix(next, "pairtest-") {
					t.Fatal("作废后未重新取号")
				}
			}
		})
	}
}

func TestWebAbandonState(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	d := historyDaemon(tcfg(ConfigData{Role: "main"}))
	d.token = randHex(16)
	for state, rec := range map[string]sentRec{"sent": {JobID: "demo"}, "not_sent": {Install: d.installID, Void: true}, "abandoned": {Computer: "A"}} {
		id := "web-" + state
		if err := d.rememberSent(id, rec); err != nil {
			t.Fatal(err)
		}
		body, _ := json.Marshal(map[string]string{"install_id": d.installID})
		w := postBinding(d, "/api/requests/"+id+"/abandon", string(body))
		var out map[string]any
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &out) != nil || out["state"] != state {
			t.Fatalf("%s: %d %s", state, w.Code, w.Body)
		}
	}
}
