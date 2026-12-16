package main

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

type receiptTransport func(*http.Request) (*http.Response, error)

func (f receiptTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestPendingPeerRetry(t *testing.T) {
	for _, result := range []string{"voided", "accepted", "unknown", "void"} {
		t.Run(result, func(t *testing.T) {
			t.Setenv("HIVELAN_HOME", t.TempDir())
			cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "s1"}}})
			d := historyDaemon(cfg)
			d.node.selfID = "M"
			d.node.peers = map[string]*PeerView{"A": {ID: "A", Addr: "hive-a", Online: true, Info: &Info{RequestGeneration: "current", YourHelper: true, BoundSID: "s1"}}}
			req := DispatchRequest{Computer: "A", JobRequest: JobRequest{Agent: "codex", Prompt: "任务", RequestID: "web-retry"}}
			rec := sentRec{Install: d.installID, SID: "s1", Generation: "current", Computer: "A", From: "M", Sum: reqSum(req), Body: bodySum(req.JobRequest), Agent: req.Agent, At: time.Now()}
			if err := d.rememberSent(req.RequestID, rec); err != nil {
				t.Fatal(err)
			}
			job := Job{ID: "0101-123456-abcdef01", Req: req.JobRequest, FromID: "M", Status: "done"}
			calls := []string{}
			transport := receiptTransport(func(r *http.Request) (*http.Response, error) {
				call := r.Method + " " + r.URL.Path
				if call == "GET /peer/info" {
					return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(`{"id":"A","trusts_you":true,"request_generation":"current","your_helper":true,"bound_sid":"s1"}`))}, nil
				}
				calls = append(calls, call)
				code, body := 404, `{"never_received":true}`
				switch call {
				case "GET /peer/requests/web-retry":
					if result == "voided" {
						body = `{"never_received":true,"voided":true}`
					}
				case "POST /peer/jobs":
					if r.Header.Get(bindingHeader) != "s1" {
						t.Fatal("重发没带配对编号")
					}
					code, body = 409, `{"error":"拒绝"}`
				case "POST /peer/requests/web-retry/void":
					switch result {
					case "accepted":
						b, _ := json.Marshal(job)
						code, body = 200, string(b)
					case "unknown":
						code, body = 503, `{"uncertain":true}`
					case "void":
						code, body = 200, `{"voided":true}`
					}
				default:
					t.Fatal(call)
				}
				if r.Header.Get(generationHeader) != "current" {
					t.Fatal("未发送接单代次")
				}
				h := http.Header{}
				h.Set(generationHeader, "current")
				return &http.Response{Header: h, StatusCode: code, Body: io.NopCloser(strings.NewReader(body))}, nil
			})
			d.dispatchClient = func(time.Duration) *http.Client { return &http.Client{Transport: transport} }
			got, err := d.dispatch(t.Context(), req)
			want := "GET /peer/requests/web-retry"
			if result != "voided" {
				want += " POST /peer/jobs POST /peer/requests/web-retry/void"
			}
			if strings.Join(calls, " ") != want {
				t.Fatal(calls)
			}
			saved, _ := historyDaemon(cfg).sentLocked(req.RequestID)
			switch result {
			case "accepted":
				if err != nil || got.ID != job.ID || saved.JobID != job.ID {
					t.Fatal("遗漏了第一次接单", err)
				}
			case "unknown":
				if !errors.Is(err, errMaybeSent) || !saved.pending() {
					t.Fatal("重试被拒不能证明从未执行", err)
				}
			default:
				if !errors.Is(err, errVoided) || !saved.Void {
					t.Fatal("作废结果未保存", err)
				}
			}
		})
	}
}

func TestPeerNegativeRequiresOriginalGeneration(t *testing.T) {
	for _, tc := range []struct{ saved, reply string }{{"", "new"}, {"old", "new"}, {"old", ""}} {
		t.Run(tc.saved+"-"+tc.reply, func(t *testing.T) {
			t.Setenv("HIVELAN_HOME", t.TempDir())
			cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "s1"}}})
			d := historyDaemon(cfg)
			d.node.selfID = "M"
			d.node.peers = map[string]*PeerView{"A": {ID: "A", Addr: "hive-a", Online: true}}
			q := DispatchRequest{Computer: "A", JobRequest: JobRequest{Agent: "codex", Prompt: "任务", RequestID: "web-old"}}
			rec := sentRec{Install: d.installID, SID: "s1", Computer: "A", Generation: tc.saved, From: "M", Sum: reqSum(q), Body: bodySum(q.JobRequest), Agent: q.Agent}
			if err := d.rememberSent(q.RequestID, rec); err != nil {
				t.Fatal(err)
			}
			d.dispatchClient = func(time.Duration) *http.Client {
				return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
					if r.URL.Path == "/peer/jobs" || tc.saved == "" && r.Method != "GET" {
						t.Fatal("不应重发或给未知代次补作废")
					}
					h := http.Header{}
					h.Set(generationHeader, tc.reply)
					code := 404
					if r.Method == "POST" {
						code = 200
					}
					return &http.Response{Header: h, StatusCode: code, Body: io.NopCloser(strings.NewReader(`{"never_received":true,"voided":true}`))}, nil
				})}
			}
			historyState(t, d, q.RequestID, "uncertain")
			if _, err := d.dispatch(t.Context(), q); !errors.Is(err, errMaybeSent) {
				t.Fatal(err)
			}
			if r, _ := historyDaemon(cfg).sentLocked(q.RequestID); r.Void {
				t.Fatal("不可信的作废被保存")
			}
		})
	}
}
