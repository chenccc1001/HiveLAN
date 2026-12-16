package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"strings"
	"testing"
	"time"
)

func (d *Daemon) submitTo(ctx context.Context, computer string, req DispatchRequest) (Job, error) {
	sid, _ := d.cfg.dispatchBinding(computer)
	return d.submitGeneration(ctx, sentRec{Computer: computer, SID: sid, From: d.node.Status().SelfID}, req)
}

func TestRestoredReservationOnlyFindsExistingJob(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	d := newDaemon(c, NewNode(c), r)
	q := DispatchRequest{Computer: "local", JobRequest: JobRequest{RequestID: issued(t, d, "web"), Agent: "codex", Prompt: "演示"}}
	unused := issued(t, d, "cli")
	// 模拟第十五轮只登记了预留的快照，包含校验记录。
	for _, id := range []string{q.RequestID, unused} {
		if err := d.history.add(receipt{id, d.sentTo[id]}); err != nil {
			t.Fatal(err)
		}
	}
	backup := map[string][]byte{}
	for _, path := range []string{d.history.path, d.history.head, d.history.head + ".proof"} {
		b, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		backup[path] = b
	}
	j, err := d.dispatch(t.Context(), q)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	for path, b := range backup {
		if err := os.WriteFile(path, b, 0600); err != nil {
			t.Fatal(err)
		}
	}
	d = historyDaemon(c)
	historyState(t, d, q.RequestID, "sent")
	if got, err := d.dispatch(t.Context(), q); err != nil || got.ID != j.ID {
		t.Fatal(got.ID, err)
	}
	q.RequestID = unused
	if _, err := d.dispatch(t.Context(), q); !errors.Is(err, errMaybeSent) {
		t.Fatal(err)
	}
	historyState(t, d, unused, "uncertain")
	if len(d.jobs.List("", 10)) != 1 {
		t.Fatal("恢复空白凭证后重派")
	}
}

func TestRetryRequiresOriginalBinding(t *testing.T) {
	for _, change := range []string{"只有代次", "缺安装身份", "旧版无绑定", "重新配对", "实时撤权", "代次变化", "设备变化"} {
		t.Run(change, func(t *testing.T) {
			t.Setenv("HIVELAN_HOME", t.TempDir())
			c := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "s1"}}})
			d := historyDaemon(c)
			q := DispatchRequest{Computer: "A", JobRequest: JobRequest{RequestID: "web-demo", Agent: "codex", Prompt: "演示"}}
			rec := sentRec{Install: d.installID, SID: "s1", Computer: "A", From: "M", Generation: "gen", Agent: "codex", Body: bodySum(q.JobRequest), Sum: reqSum(q)}
			switch change {
			case "只有代次":
				rec.Install, rec.SID = "", ""
			case "缺安装身份":
				rec.Install = ""
			case "旧版无绑定":
				rec.SID = ""
			case "重新配对":
				c.Helpers[0].SID = "s2"
			}
			if err := d.rememberSent(q.RequestID, rec); err != nil {
				t.Fatal(err)
			}
			d = historyDaemon(c)
			d.node.selfID = "M"
			cached := Info{ID: "A", YourHelper: true, BoundSID: c.Helpers[0].SID, RequestGeneration: "gen", TrustsYou: true}
			live := cached
			switch change {
			case "实时撤权":
				live.TrustsYou = false
			case "代次变化":
				live.RequestGeneration = "next"
			case "设备变化":
				live.ID = "B"
			}
			d.node.peers = map[string]*PeerView{"A": {ID: "A", Online: true, Addr: "hive-a", Info: &cached}}
			accepted := false
			d.dispatchClient = func(time.Duration) *http.Client {
				return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
					if r.Method != "GET" {
						t.Fatal("不应发正文或作废", r.URL.Path)
					}
					h := http.Header{}
					h.Set(generationHeader, "gen")
					code, body := 404, []byte(`{"never_received":true}`)
					if r.URL.Path == "/peer/info" {
						code = 200
						body, _ = json.Marshal(live)
					} else if accepted {
						code = 200
						body, _ = json.Marshal(Job{ID: "0101-123456-abcdef01", FromID: "M", Req: q.JobRequest})
					}
					return &http.Response{StatusCode: code, Header: h, Body: io.NopCloser(strings.NewReader(string(body)))}, nil
				})}
			}
			if _, err := d.dispatch(t.Context(), q); !errors.Is(err, errMaybeSent) {
				t.Fatal(err)
			}
			historyState(t, d, q.RequestID, "uncertain")
			accepted = true
			historyState(t, d, q.RequestID, "sent")
		})
	}
}

func TestPairRetryAfterLegacyFailure(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "s1"}}, Pair: &PairRecord{SID: "s1", PairedID: "A", TestRequest: "pairtest-old", TestAgent: "codex", TestErr: "正忙", TestAttempt: 1}})
	d := historyDaemon(c)
	for attempt := 1; attempt <= 2; attempt++ {
		var refused dispatchRefused
		if _, err := d.startPairTest(t.Context(), "s1", attempt, "codex"); !errors.As(err, &refused) {
			t.Fatal(err)
		}
		if p := d.currentPair(); p.TestRequest != "" || p.TestUnsure || p.TestAttempt != attempt+1 {
			t.Fatal("拒收后没有清空试跑编号")
		}
		if len(d.sentTo) != attempt {
			t.Fatal("没有重新取号")
		}
		for id, r := range d.sentTo {
			if id == "pairtest-old" || !r.Void {
				t.Fatal("复用了旧号或未作废")
			}
		}
	}
}

func TestPeerRefusalIsFinal(t *testing.T) {
	for _, failSave := range []bool{false, true} {
		t.Run(map[bool]string{true: "作废保存失败", false: "拒收后重放"}[failSave], func(t *testing.T) {
			t.Setenv("HIVELAN_HOME", t.TempDir())
			c := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "s1"}}})
			d := historyDaemon(c)
			old := issued(t, d, "mcp")
			q := DispatchRequest{Computer: "A", JobRequest: JobRequest{RequestID: old, Agent: "codex", Prompt: "演示"}}
			info := readyInfo("hive-a")
			info.ID, info.YourHelper, info.BoundSID, info.RequestGeneration = "A", true, "s1", "gen"
			posts := 0
			connect := func() {
				d.node.selfID = "M"
				d.node.peers = map[string]*PeerView{"A": {ID: "A", Name: "hive-a", Addr: "hive-a", Info: info, Online: true}}
				d.dispatchClient = func(time.Duration) *http.Client {
					return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
						code, body := 200, any(info)
						if r.URL.Path != "/peer/info" {
							if r.URL.Path != "/peer/jobs" {
								t.Fatal(r.URL.Path)
							}
							posts++
							if historyDaemon(c).sentTo[q.RequestID].SID != "s1" {
								t.Fatal("发送前没有持久保存配对编号")
							}
							if posts == 1 {
								if failSave {
									if err := os.Remove(d.history.head + ".proof"); err != nil {
										t.Fatal(err)
									}
								}
								code, body = 409, map[string]string{"error": "正忙"}
							} else {
								if q.RequestID == old {
									t.Fatal("重放已拒收的任务")
								}
								body = Job{ID: "0101-123456-abcdef01", Req: q.JobRequest, FromID: "M"}
							}
						}
						b, _ := json.Marshal(body)
						return &http.Response{StatusCode: code, Body: io.NopCloser(strings.NewReader(string(b)))}, nil
					})}
				}
			}
			connect()
			_, err := d.dispatch(t.Context(), q)
			if failSave {
				if !errors.Is(err, errMaybeSent) || errors.Is(err, errVoided) {
					t.Fatal(err)
				}
				return
			}
			replay := func() {
				t.Helper()
				if _, err := d.dispatch(t.Context(), q); !errors.Is(err, errVoided) {
					t.Fatal(err)
				}
				historyState(t, d, old, "not_sent")
			}
			if !errors.Is(err, errVoided) {
				t.Fatal(err)
			}
			replay()
			d = historyDaemon(c)
			connect()
			replay()
			q.RequestID = issued(t, d, "mcp")
			if _, err := d.dispatch(t.Context(), q); err != nil {
				t.Fatal(err)
			}
			q.RequestID = old
			replay()
			if posts != 2 {
				t.Fatal(posts)
			}
		})
	}
}
