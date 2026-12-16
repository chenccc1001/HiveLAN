package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestUpgradeLocalCallerID(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	cfg.Group = nil
	// 升级前只保留接单记录，派活明细里已没有这个编号。
	old := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "旧任务", RequestID: "lost-local"}}
	info := *readyInfo("test")
	info.local, info.ID = true, "local"
	first, err := r.Submit(old.JobRequest, Caller{ID: "local"}, info)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, first.ID, func(j Job) bool { return !j.active() })
	// 模拟只有旧索引和任务文件、还没有接单日志的版本。
	for _, path := range []string{r.decisions.path, r.decisions.head, r.decisions.head + ".proof"} {
		if err := os.Remove(path); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(sentToPath(), []byte(`{"other":"local"}`), 0600); err != nil {
		t.Fatal(err)
	}
	d := historyDaemon(cfg)
	if !d.sentTo["other"].Imported || d.jobs.decisions.complete {
		t.Fatal("没有模拟旧版升级")
	}
	got, err := d.dispatch(t.Context(), old)
	if err != nil || got.ID != first.ID {
		t.Fatal("旧任务重复执行", err)
	}
	q := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "新任务", RequestID: issued(t, d, "cli")}}
	body, _ := json.Marshal(q)
	req := httptest.NewRequest("POST", "/api/dispatch", bytes.NewReader(body))
	req.Host = "localhost"
	d.token = randHex(16)
	req.Header.Set("X-HiveLAN-Token", d.token)
	w := httptest.NewRecorder()
	d.localHandler().ServeHTTP(w, req)
	var j Job
	if w.Code != http.StatusOK || json.Unmarshal(w.Body.Bytes(), &j) != nil || j.Req.RequestID != q.RequestID {
		t.Fatalf("升级后首次派活失败 %d %s", w.Code, w.Body)
	}
	waitFor(t, d.jobs, j.ID, func(j Job) bool { return !j.active() })
	d = historyDaemon(cfg)
	retry, err := d.dispatch(t.Context(), q)
	if err != nil || retry.ID != j.ID || len(d.jobs.List("", 10)) != 2 {
		t.Fatal("重启后重复执行", err)
	}
	historyState(t, d, "never-local", "uncertain")
	q.RequestID = "never-local"
	if _, err := historyDaemon(cfg).dispatch(t.Context(), q); err == nil {
		t.Fatal("未知旧编号不能补派")
	}
}

func TestUpgradePeerCallerID(t *testing.T) {
	for _, scenario := range []string{"fixed", "legacy", "fixed-lost", "auto", "lost", "offline", "changed", "ambiguous", "confirm"} {
		t.Run(scenario, func(t *testing.T) {
			t.Setenv("HIVELAN_HOME", t.TempDir())
			cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "s1"}, {ID: "B", SID: "s2"}}})
			if err := os.WriteFile(sentToPath(), []byte(`{"other":{"computer":"A","from":"M"}}`), 0600); err != nil {
				t.Fatal(err)
			}
			if scenario == "legacy" {
				jobs := NewJobRunner(cfg)
				log := []byte("v1 true\n" + `{"id":"other","computer":"A","from":"M"}` + "\n")
				if err := os.WriteFile(filepath.Join(stateDir(), "dispatch.log"), log, 0600); err != nil {
					t.Fatal(err)
				}
				if err := os.WriteFile(filepath.Join(jobs.dir, "dispatch.head"), []byte(logDigest(log)), 0600); err != nil {
					t.Fatal(err)
				}
			}
			d := historyDaemon(cfg)
			if scenario == "legacy" && (d.history.complete || d.sentTo["other"].Computer != "A") {
				t.Fatal("未覆盖旧日志升级")
			}
			d.node.selfID = "M"
			d.node.peers = map[string]*PeerView{}
			for _, id := range []string{"A", "B"} {
				info := readyInfo(id)
				info.RequestGeneration = "gen-" + id
				info.ID, info.YourHelper, info.BoundSID = id, true, sidOf(cfg.Helpers, id)
				if id == "B" {
					info.Paused = true
				}
				d.node.peers[id] = &PeerView{ID: id, Name: id, Addr: "hive-" + id, Online: id == "A" || scenario != "offline", Info: info}
			}
			q := DispatchRequest{Computer: "auto", JobRequest: JobRequest{Agent: "codex", Prompt: "任务", RequestID: "r14test-123"}}
			if scenario == "fixed" || scenario == "fixed-lost" {
				q.Computer = "A"
			}
			fresh := scenario == "auto" || scenario == "fixed" || scenario == "legacy"
			if fresh {
				q.RequestID = issued(t, d, "cli")
			}
			posts := 0
			d.dispatchClient = func(time.Duration) *http.Client {
				return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
					if r.URL.Path == "/peer/info" && fresh {
						data, _ := json.Marshal(d.node.peers["A"].Info)
						return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(data))}, nil
					}
					if !fresh && r.Method == "GET" && r.URL.Path == "/peer/requests/"+q.RequestID {
						if r.Header.Get(generationHeader) != "" {
							t.Fatal("缺凭证不能套用新代次")
						}
						h := http.Header{}
						h.Set(generationHeader, "new")
						body := []byte(`{"never_received":true}`)
						code := 404
						if scenario == "ambiguous" {
							body = []byte(`{"uncertain":true}`)
						}
						if scenario == "fixed-lost" || scenario == "lost" && r.URL.Host == "hive-B" {
							body, _ = json.Marshal(Job{ID: "0101-123456-abcdef01", Req: q.JobRequest, FromID: "M", Status: "done"})
							code = 200
						}
						return &http.Response{StatusCode: code, Header: h, Body: io.NopCloser(bytes.NewReader(body))}, nil
					}
					if !fresh || r.Method != "POST" || r.URL.Path != "/peer/jobs" || r.URL.Host != "hive-A" {
						t.Fatal("未登记不得补派或推断未执行", r.URL)
					}
					posts++
					rec := historyDaemon(cfg).sentTo[q.RequestID]
					if rec.Computer != "A" || rec.Generation != "gen-A" || rec.RequestedComputer != q.Computer || rec.From != "M" || r.Header.Get(generationHeader) != "gen-A" {
						t.Fatal("未先登记目标和代次", rec)
					}
					payload, _ := json.Marshal(Job{ID: "0101-123456-abcdef01", Req: q.JobRequest, FromID: "M", Status: "done"})
					return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(payload))}, nil
				})}
			}
			if scenario == "confirm" {
				historyState(t, d, q.RequestID, "uncertain")
				historyState(t, historyDaemon(cfg), q.RequestID, "uncertain")
				return
			}
			got, err := d.dispatch(t.Context(), q)
			if fresh {
				if err != nil || got.ID == "" || posts != 1 {
					t.Fatal(got.ID, err, posts)
				}
			} else {
				if scenario == "fixed-lost" || scenario == "lost" {
					if err != nil || got.ID == "" || posts != 0 {
						t.Fatal("没有找回已执行的任务", err)
					}
					historyState(t, d, q.RequestID, "sent")
					return
				}
				if !errors.Is(err, errMaybeSent) || posts != 0 {
					t.Fatal("没有证据仍重派", err, posts)
				}
				historyState(t, d, q.RequestID, "uncertain")
			}
		})
	}
}
