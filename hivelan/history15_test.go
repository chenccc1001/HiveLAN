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
	"strings"
	"testing"
	"time"
)

func issued(t *testing.T, d *Daemon, prefix string) string {
	t.Helper()
	id, err := d.issueRequest(prefix)
	if err != nil {
		t.Fatal(err)
	}
	return id
}

func TestHistoryInstallRestartAndReinstall(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Role: "main"})
	d := historyDaemon(cfg)
	post := func(path string, in any) map[string]any {
		t.Helper()
		d.token = randHex(8)
		body, _ := json.Marshal(in)
		r := httptest.NewRequest("POST", path, bytes.NewReader(body))
		r.Host = "localhost"
		r.Header.Set("X-HiveLAN-Token", d.token)
		w := httptest.NewRecorder()
		d.localHandler().ServeHTTP(w, r)
		var out map[string]any
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &out) != nil {
			t.Fatal(w.Code, w.Body)
		}
		return out
	}
	issue := post("/api/requests/new", map[string]string{"prefix": "web"})
	id := issue["request_id"].(string)
	old := d.installID
	gen := d.history.generation
	d = historyDaemon(cfg)
	if old == "" || d.installID != old || issue["install_id"] != old || gen != d.history.generation || d.sentTo[id].Reserved {
		t.Fatal("重启应保留安装和日志身份，空白编号不能继续派活")
	}
	confirm := "/api/requests/" + id + "/confirm"
	for _, install := range []string{"", "other"} {
		if post(confirm, map[string]string{"install_id": install})["state"] != "uncertain" || d.sentTo[id].Void {
			t.Fatal("跨安装作废")
		}
	}
	if post(confirm, issue)["state"] != "uncertain" {
		t.Fatal("重启后的空白编号不能证明从未派出")
	}
	historyState(t, historyDaemon(cfg), id, "uncertain")
	t.Setenv("HIVELAN_HOME", t.TempDir())
	d = historyDaemon(cfg)
	if d.installID == old || post(confirm, issue)["state"] != "uncertain" || len(d.sentTo) != 0 {
		t.Fatal("重装后错误作废")
	}
	historyState(t, d, id, "uncertain")
}

func TestHistoryJSONOnlyUpgrade(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	req := JobRequest{RequestID: "old", Prompt: "演示", Agent: "codex"}
	j, err := r.Submit(req, Caller{ID: "A"}, *readyInfo("demo"))
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := writeFileAtomic(filepath.Join(jobsDir(), j.ID+".json"), mustJobFile(t, r, j.ID), 0600); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		d := historyDaemon(c)
		if d.jobs.decisions.complete || d.statusView()["records_ready"] != true || absent(filepath.Join(jobsDir(), "requests.idx")) {
			t.Fatal("旧任务没有迁移", d.jobs.indexErr)
		}
		if old, got, err := d.jobs.LookupRequest("A", "old"); err != nil || !got || old.ID != j.ID {
			t.Fatal(old, err)
		}
		if _, _, err := d.jobs.VoidRequest("A", "lost"); !errors.Is(err, errHistory) {
			t.Fatal("误判旧号未执行", err)
		}
	}
	d := historyDaemon(c)
	fresh, err := d.dispatch(t.Context(), DispatchRequest{Computer: "local", JobRequest: JobRequest{Prompt: "新任务", Agent: "codex"}})
	if err != nil || fresh.Req.RequestID == "" {
		t.Fatal(err)
	}
	waitFor(t, d.jobs, fresh.ID, func(j Job) bool { return !j.active() })
	historyState(t, historyDaemon(c), fresh.Req.RequestID, "sent")
}
func mustJobFile(t *testing.T, r *JobRunner, id string) []byte {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(r.dir, id+".json"))
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestHistoryFallbackKeepsOriginal(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	d := newDaemon(c, NewNode(c), r)
	q := DispatchRequest{Computer: "auto", AllowLocalFallback: true, JobRequest: JobRequest{RequestID: "lost", Prompt: "演示", Agent: "codex"}}
	if _, err := d.dispatch(t.Context(), q); !errors.Is(err, errMaybeSent) || len(r.jobs) != 0 {
		t.Fatal("未知旧号不能兜底", err)
	}
	loginCache.Lock()
	old := loginCache.m["codex"]
	ready := old
	ready.v, ready.t = "yes", time.Now()
	loginCache.m["codex"] = ready
	loginCache.Unlock()
	t.Cleanup(func() { loginCache.Lock(); loginCache.m["codex"] = old; loginCache.Unlock() })
	q.RequestID = issued(t, d, "cli")
	j, err := d.dispatch(t.Context(), q)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	rec := historyDaemon(c).sentTo[q.RequestID]
	if rec.RequestedComputer != "auto" || rec.Computer != "local" || !rec.AllowLocalFallback || rec.Sum != reqSum(q) {
		t.Fatal(rec)
	}
}

func TestHistoryRemovedOrRenamedPeer(t *testing.T) {
	for _, where := range []string{"auto", "same-name"} {
		t.Run(where, func(t *testing.T) {
			t.Setenv("HIVELAN_HOME", t.TempDir())
			c := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "B", SID: "pair"}}})
			// 旧版淘汰了 A 的全部明细，B 使用同名，升级后才产生新接单代次。
			if err := os.WriteFile(sentToPath(), []byte(`{"other":{"computer":"B","from":"M"}}`), 0600); err != nil {
				t.Fatal(err)
			}
			d := historyDaemon(c)
			d.node.selfID = "M"
			info := readyInfo("same-name")
			info.RequestGeneration = "new"
			d.node.peers = map[string]*PeerView{"B": {ID: "B", Name: "same-name", Addr: "hive-b", Online: true, Info: info}}
			d.dispatchClient = func(time.Duration) *http.Client {
				return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
					if r.Method != "GET" || r.Header.Get(generationHeader) != "" {
						t.Fatal("误用新身份补派或作废")
					}
					h := http.Header{}
					h.Set(generationHeader, "new")
					return &http.Response{StatusCode: 404, Header: h, Body: io.NopCloser(strings.NewReader(`{"never_received":true}`))}, nil
				})}
			}
			q := DispatchRequest{Computer: where, JobRequest: JobRequest{RequestID: "lost", Agent: "codex", Prompt: "旧任务"}}
			if _, err := d.dispatch(t.Context(), q); !errors.Is(err, errMaybeSent) {
				t.Fatal(err)
			}
			historyState(t, d, "lost", "uncertain")
			if _, ok := d.sentTo["lost"]; ok {
				t.Fatal("缺凭证不能写决定")
			}
		})
	}
}

func TestHistoryMixedVersionsAndBrokenLocalIndex(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "A", SID: "pair"}}})
	if err := writeFileAtomic(filepath.Join(jobsDir(), "requests.idx"), []byte("null"), 0600); err != nil {
		t.Fatal(err)
	}
	d := historyDaemon(c)
	if d.recordsReady() {
		t.Fatal("安装验收漏报")
	}
	d.node.selfID = "M"
	info := readyInfo("A")
	info.ID, info.YourHelper, info.BoundSID = "A", true, "pair"
	d.node.peers = map[string]*PeerView{"A": {ID: "A", Name: "A", Addr: "hive-a", Online: true, Info: info}}
	q := DispatchRequest{Computer: "A", JobRequest: JobRequest{RequestID: issued(t, d, "cli"), Prompt: "演示", Agent: "codex"}}
	if err := checkSender(q.JobRequest, ""); err == nil || !strings.Contains(err.Error(), "请先升级指挥电脑") {
		t.Fatal(err)
	}
	if _, err := d.dispatch(t.Context(), q); err == nil || !strings.Contains(err.Error(), "请升级这台帮手") {
		t.Fatal(err)
	}
	info.RequestGeneration = "new"
	old := q.RequestID
	if _, err := d.dispatch(t.Context(), q); !errors.Is(err, errVoided) {
		t.Fatal(err)
	}
	q.RequestID = issued(t, d, "cli")
	d.dispatchClient = func(time.Duration) *http.Client {
		return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/peer/info" {
				b, _ := json.Marshal(info)
				return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(b))}, nil
			}
			b, _ := json.Marshal(Job{ID: "0101-123456-abcdef01", FromID: "M", Req: q.JobRequest})
			return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(b))}, nil
		})}
	}
	if j, err := d.dispatch(t.Context(), q); err != nil || j.ComputerID != "A" {
		t.Fatal(j, err)
	}
	q.RequestID = old
	for _, daemon := range []*Daemon{d, historyDaemon(c)} {
		if _, err := daemon.dispatch(t.Context(), q); !errors.Is(err, errVoided) {
			t.Fatal(err)
		}
	}
}

func TestHistoryPendingAliasRestart(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{Role: "main"})
	d := historyDaemon(c)
	a, b := issued(t, d, "web"), issued(t, d, "web")
	if _, _, err := d.beginRequest(a, "sum"); err != nil {
		t.Fatal(err)
	}
	if _, _, err := d.beginRequest(b, "sum"); err != pendingRequest(a) {
		t.Fatal(err)
	}
	d.endRequest(a)
	d = historyDaemon(c)
	if d.sentTo[b].Alias != a {
		t.Fatal("409 丢失时也要关联原编号")
	}
	historyState(t, d, b, "uncertain")
	if d.sentTo[a].Void {
		t.Fatal("不能把失去目标的原编号作废")
	}
}

// 日常路径只追加。禁止读旧账和旧快照后仍可完成整笔派活，重启时再全量验账。
func TestHistoryAppendWithoutRereading(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	d := newDaemon(c, NewNode(c), r)
	paths := []string{d.history.path, r.decisions.path, filepath.Join(r.dir, "requests.idx")}
	for _, path := range paths {
		if err := os.Chmod(path, 0200); err != nil {
			t.Fatal(err)
		}
	}
	req := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "演示", RequestID: issued(t, d, "cli")}}
	j, err := d.dispatch(t.Context(), req)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	for _, path := range paths {
		if err := os.Chmod(path, 0600); err != nil {
			t.Fatal(err)
		}
	}
	historyState(t, historyDaemon(c), req.RequestID, "sent")
}

func TestHistoryOldEmptyInstall(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := os.WriteFile(filepath.Join(stateDir(), "token"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	c := tcfg(ConfigData{Role: "main"})
	d := historyDaemon(c)
	if d.history.complete || d.jobs.decisions.complete {
		t.Fatal("旧安装不能认作全新安装")
	}
	historyState(t, d, "web-"+d.history.generation+"-new", "uncertain")
	id := issued(t, d, "web")
	historyState(t, historyDaemon(c), id, "uncertain")
}
