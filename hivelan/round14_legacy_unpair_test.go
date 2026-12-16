package main

import (
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const legacyBinding = `{"main_id":"MAIN","sid":""}`

func noSIDHelper(t *testing.T) *Daemon {
	t.Helper()
	d := replacementHelper(t)
	if err := d.cfg.update(func(c *ConfigData) error {
		c.BoundSID, c.Invite = "", nil
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	return d
}

func TestNoSIDUnpair(t *testing.T) {
	d := noSIDHelper(t)
	const path = "/api/unpair/legacy"
	if w := postBinding(d, "/api/unpair", legacyBinding); w.Code != 400 {
		t.Fatal("普通解除不能放宽编号要求")
	}
	for _, body := range []string{"{}", `{"main_id":"MAIN"}`, `{"main_id":"MAIN","sid":null}`,
		`{"main_id":"OTHER","sid":""}`, currentBinding} {
		if w := postBinding(d, path, body); w.Code < 400 || w.Code >= 500 || d.cfg.snapshot().MainID != "MAIN" {
			t.Fatalf("旧配对核对未通过时不应清理，得到 %d", w.Code)
		}
	}
	if w := postBinding(d, path, legacyBinding); w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	if reloadHelper(t).cfg.snapshot().MainID != "" || unpairState("MAIN", "") != bindRevoked {
		t.Fatal("旧配对未持久解除")
	}
	if err := d.cfg.update(func(c *ConfigData) error {
		c.MainID, c.BoundSID = "MAIN", "new"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if w := postBinding(d, path, legacyBinding); w.Code != 409 || !d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("旧页面不应清掉同一指挥电脑的新配对")
	}
}

func TestCLIUnpairLegacyBinding(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	d := noSIDHelper(t)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, statusResp{Role: "helper", MainID: "MAIN", Bind: "verify"})
	})
	mux.Handle("POST /api/unpair/legacy", d.localHandler())
	srv := httptest.NewServer(mux)
	defer srv.Close()
	if err := d.cfg.update(func(c *ConfigData) error {
		c.WebPort = srv.Listener.Addr().(*net.TCPAddr).Port
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	d.token = ""
	if err := os.WriteFile(filepath.Join(stateDir(), "token"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	if err := cmdUnpair(); err != nil || d.cfg.snapshot().MainID != "" {
		t.Fatalf("在线命令行未清理旧配对，得到 %v", err)
	}
}

func TestLocalBindingNotice(t *testing.T) {
	if note := (statusResp{Role: "helper", MainID: "MAIN", PairPending: true}).localBindingNotice(); note != "" {
		t.Fatal("旧后台握手中不应提示清理", note)
	}
	s := statusResp{Role: "helper", MainID: "MAIN", Bind: "verify"}
	if !strings.Contains(s.localBindingNotice(), "hivelan unpair") {
		t.Fatal("缺少旧配对清理入口")
	}
	s.BoundSID, s.Bind, s.MeshPaused = "new", "ok", true
	if !strings.Contains(s.localBindingNotice(), "上线同步名单") {
		t.Fatal("缺少互派恢复提示")
	}
	s.Unpairing = true
	if !strings.Contains(s.localBindingNotice(), "磁盘空间") {
		t.Fatal("未优先显示解除暂停原因")
	}
}
