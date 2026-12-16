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
			d.node.peers = map[string]*PeerView{"A": {ID: "A", Addr: "hive-a", Online: true}}
			req := DispatchRequest{Computer: "A", JobRequest: JobRequest{Agent: "codex", Prompt: "任务", RequestID: "web-retry"}}
			rec := sentRec{Computer: "A", From: "M", Sum: reqSum(req), Body: bodySum(req.JobRequest), Agent: req.Agent, At: time.Now()}
			if err := d.rememberSent(req.RequestID, rec); err != nil {
				t.Fatal(err)
			}
			job := Job{ID: "0101-123456-abcdef01", Req: req.JobRequest, FromID: "M", Status: "done"}
			calls := []string{}
			transport := receiptTransport(func(r *http.Request) (*http.Response, error) {
				call := r.Method + " " + r.URL.Path
				calls = append(calls, call)
				code, body := 404, `{"never_received":true}`
				switch call {
				case "GET /peer/requests/web-retry":
					if result == "voided" {
						body = `{"never_received":true,"voided":true}`
					}
				case "POST /peer/jobs":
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
				return &http.Response{StatusCode: code, Body: io.NopCloser(strings.NewReader(body))}, nil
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
