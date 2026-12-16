package main

import (
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

// 旧版帮手恢复了已经撤销的配对，仍说信任主控，且不认识互派授权。
func TestRestoredHelperCannotReceivePrompt(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := addRevoked("helper HLPA s1\npaired HLPA s2"); err != nil {
		t.Fatal(err)
	}
	cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "HLPA", SID: "s2"}}})
	d := historyDaemon(cfg)
	d.node.selfID = "MAIN"
	i := readyInfo("hive-a")
	i.ID, i.Role, i.YourHelper, i.BoundSID = "HLPA", "helper", true, "s1"
	d.node.peers = map[string]*PeerView{"HLPA": {ID: i.ID, Name: i.Name, Addr: i.Name, Online: true, Info: i}}
	req := DispatchRequest{Computer: "HLPA", JobRequest: JobRequest{Agent: "codex", Prompt: "演示任务", RequestID: "web-restore"}}
	cs := d.computers()
	if len(cs) != 2 || cs[1].Member || cs[1].Bind != "verify" {
		t.Fatal("应暂停并提示重连", cs)
	}
	for _, where := range []string{"auto", "HLPA"} {
		q := req
		q.Computer = where
		if _, _, err := pick(cs, &q); err == nil || !strings.Contains(err.Error(), "重新连接") {
			t.Fatal(where, err)
		}
	}
	d.dispatchClient = func(time.Duration) *http.Client {
		return &http.Client{Transport: receiptTransport(func(r *http.Request) (*http.Response, error) {
			h := http.Header{}
			h.Set(generationHeader, "current")
			switch r.Method + " " + r.URL.Path {
			case "GET /peer/info":
				return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(`{"id":"HLPA","your_helper":true,"trusts_you":true,"bound_sid":"s1"}`))}, nil
			case "GET /peer/requests/web-restore":
				return &http.Response{StatusCode: 404, Header: h, Body: io.NopCloser(strings.NewReader(`{"never_received":true}`))}, nil
			default:
				t.Fatal("配对不符时不能派活或作废", r.Method, r.URL.Path)
				return nil, nil
			}
		})}
	}
	// 选机时缓存尚未变化，发送前对方已恢复了旧绑定。
	i.BoundSID = "s2"
	if _, err := d.submitTo(t.Context(), i.ID, req); !errors.Is(err, errBindingChanged) {
		t.Fatal(err)
	}
	rec := sentRec{Install: d.installID, SID: "s2", Generation: "current", Computer: i.ID, From: "MAIN", Sum: reqSum(req), Body: bodySum(req.JobRequest), Agent: req.Agent, At: time.Now()}
	if err := d.rememberSent(req.RequestID, rec); err != nil {
		t.Fatal(err)
	}
	if _, err := d.dispatch(t.Context(), req); !errors.Is(err, errMaybeSent) || !strings.Contains(err.Error(), "重新连接") {
		t.Fatal("旧编号仍须核对", err)
	}
}

// 取到帮手状态后发生换绑，接活占位必须按当前配对核验。
func TestAcceptChecksExpectedSID(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	q := JobRequest{Prompt: "演示任务", Agent: "codex"}
	i := *readyInfo("hive-a")
	i.BoundSID = "s1"
	if err := c.update(func(st *ConfigData) error { st.BoundSID = "s2"; return nil }); err != nil {
		t.Fatal(err)
	}
	for sid, want := range map[string]string{"": "升级指挥电脑", "s1": "重新连接"} {
		if _, err := r.Submit(q, Caller{ID: "A", expectedSID: &sid}, i); err == nil || !strings.Contains(err.Error(), want) {
			t.Fatal(err)
		}
	}
	if len(r.List("", 10)) != 0 {
		t.Fatal("错误配对仍接活")
	}
	sid := "s2"
	j, err := r.Submit(q, Caller{ID: "A", expectedSID: &sid}, i)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
}
