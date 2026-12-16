package main

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// 模拟同一台指挥电脑发来了替换邀请，旧配对仍可接活。
func replacementHelper(t *testing.T) *Daemon {
	t.Helper()
	d := helperDaemon(t, &Invite{MainID: "MAIN", SID: "bbbbbbbb", Secret: randHex(16), Expires: time.Now().Add(time.Hour)})
	if err := d.cfg.update(func(c *ConfigData) error {
		c.Schema, c.MainID, c.BoundSID = configSchema, "MAIN", "aaaaaaaa"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	d.token = randHex(24)
	return d
}

func reloadHelper(t *testing.T) *Daemon {
	t.Helper()
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.node.selfID = "HELPER1"
	return d
}

func postBinding(d *Daemon, path, body string) *httptest.ResponseRecorder {
	req := httptest.NewRequest("POST", path, strings.NewReader(body))
	req.Host = "localhost"
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-HiveLAN-Token", d.token)
	w := httptest.NewRecorder()
	d.localHandler().ServeHTTP(w, req)
	return w
}

const (
	currentBinding   = `{"main_id":"MAIN","sid":"aaaaaaaa","invite_main_id":"MAIN","invite_sid":"bbbbbbbb"}`
	candidateBinding = `{"main_id":"MAIN","sid":"bbbbbbbb"}`
)

// 恢复含有旧绑定和候选邀请的备份，不能在后台清理前抢先握手。
func checkRevokedBackup(t *testing.T, old ConfigData) {
	t.Helper()
	if err := saveData(&old); err != nil {
		t.Fatal(err)
	}
	d := reloadHelper(t)
	if d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("恢复旧设置后又能接活")
	}
	if code, _ := callAs(d.peerPairHello, Caller{ID: "MAIN"}, `{"sid":"bbbbbbbb","nm":"`+randHex(16)+`"}`); code == 200 {
		t.Fatal("已取消的候选邀请可以重新握手")
	}
	d.helperTick()
	if s := d.cfg.snapshot(); s.Invite != nil || s.MainID != "" {
		t.Fatal("后台清理后仍留有已作废的配对或邀请")
	}
}

func TestUnpairRequiresExactBinding(t *testing.T) {
	d := replacementHelper(t)
	backup := d.cfg.snapshot()
	for _, body := range []string{
		"", "{}", `{"sid":"aaaaaaaa"}`, `{"main_id":"MAIN"}`, `{"main_id":"","sid":"aaaaaaaa"}`,
		`{"main_id":"MAIN","sid":""}`, `{"main_id":"MAIN","sid":"aaaaaaaa","sid":42}`,
		currentBinding + "{}", `{"main_id":"OTHER","sid":"aaaaaaaa"}`, candidateBinding,
	} {
		w := postBinding(d, "/api/unpair", body)
		if w.Code < 400 || w.Code >= 500 || !d.cfg.canAcceptFrom("MAIN") || d.cfg.snapshot().Invite == nil {
			t.Fatalf("无效或过时的解除请求应被拒绝且保留配对，得到 %d", w.Code)
		}
	}
	if w := postBinding(d, "/api/unpair", currentBinding); w.Code != 200 {
		t.Fatalf("当前配对解除失败，得到 %d", w.Code)
	}
	checkRevokedBackup(t, backup)
}

func TestCancelInviteRequiresUnboundMatch(t *testing.T) {
	d := replacementHelper(t)
	const path = "/api/invite/cancel"
	if w := postBinding(d, path, candidateBinding); w.Code < 400 || !d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("取消候选邀请不能解除已绑定的帮手")
	}
	if err := d.cfg.update(func(c *ConfigData) error {
		c.MainID, c.BoundSID = "", ""
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	backup := d.cfg.snapshot()
	for _, body := range []string{"{}", currentBinding, `{"main_id":"OTHER","sid":"bbbbbbbb"}`} {
		if w := postBinding(d, path, body); w.Code < 400 || d.cfg.snapshot().Invite == nil {
			t.Fatal("不能取消另一份邀请")
		}
	}
	if w := postBinding(d, path, candidateBinding); w.Code != 200 || d.cfg.snapshot().Invite != nil {
		t.Fatalf("未绑定时应能单独取消当前邀请，得到 %d", w.Code)
	}
	checkRevokedBackup(t, backup)
}

// 撤销文件恢复可读后再启动。即使自动清理还没开始，旧绑定和新邀请也都不能生效。
func TestManualUnpairRetryAfterRestart(t *testing.T) {
	d := replacementHelper(t)
	backup := d.cfg.snapshot()
	if err := os.Mkdir(revokedPath(), 0700); err != nil {
		t.Fatal(err)
	}
	if w := postBinding(d, "/api/unpair", currentBinding); w.Code == 200 {
		t.Fatal("没写下撤销记录却报告成功")
	}
	if err := os.Remove(revokedPath()); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	if d.cfg.canAcceptFrom("MAIN") || d.cfg.isMainOf("MAIN") {
		t.Fatal("等待解除时重启，旧权限恢复")
	}
	if code, _ := callAs(d.peerPairHello, Caller{ID: "MAIN"}, `{"sid":"bbbbbbbb","nm":"`+randHex(16)+`"}`); code == 200 {
		t.Fatal("等待解除时不应接受新握手")
	}
	d.helperTick()
	if s := d.cfg.snapshot(); s.MainID != "" || s.Invite != nil {
		t.Fatal("重试主动解除后仍有绑定或邀请")
	}
	checkRevokedBackup(t, backup)
}

func TestUnpairWriteFailureBlocksMaintenance(t *testing.T) {
	d := replacementHelper(t)
	if err := os.Remove(configPath()); err != nil {
		t.Fatal(err)
	}
	for _, p := range []string{configPath(), revokedPath()} {
		if err := os.Mkdir(p, 0700); err != nil {
			t.Fatal(err)
		}
	}
	if w := postBinding(d, "/api/unpair", currentBinding); w.Code == 200 || !strings.Contains(w.Body.String(), "重启") {
		t.Fatal("两处都写不了时应明确告知重启风险")
	}
	for _, p := range []string{configPath(), revokedPath()} {
		if err := os.Remove(p); err != nil {
			t.Fatal(err)
		}
	}
	if d.cfg.canAcceptFrom("MAIN") || d.maintain(context.Background(), true) == nil {
		t.Fatal("解除尚未保存时不能接活或进入维护")
	}
	d.helperTick()
	if err := d.maintain(context.Background(), true); err != nil {
		t.Fatalf("解除完成后应能进入维护：%v", err)
	}
}

func TestLateGroupUnpairRetryKeepsReplacement(t *testing.T) {
	d := replacementHelper(t)
	if err := d.cfg.update(func(c *ConfigData) error {
		c.PairPending, c.PairAt = true, time.Now().Add(-time.Hour)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(revokedPath(), 0700); err != nil {
		t.Fatal(err)
	}
	if code, _ := callAs(d.peerHelpers, Caller{ID: "MAIN"}, `{"sid":"aaaaaaaa","ver":1}`); code == 200 {
		t.Fatal("迟到名单不能确认已超时的配对")
	}
	if err := os.Remove(revokedPath()); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	if s := d.cfg.snapshot(); s.MainID != "MAIN" || s.BoundSID != "aaaaaaaa" {
		t.Fatal("撤销记录未保存时不能清掉旧配对，后台还要重试")
	}
	d.helperTick()
	if s := d.cfg.snapshot(); s.MainID != "" || s.Invite == nil || s.Invite.SID != "bbbbbbbb" || unpairState("MAIN", "aaaaaaaa") != bindRevoked {
		t.Fatal("迟到名单触发的超时解除应重试撤销旧配对并保留新邀请")
	}
}

func TestCLIUnpairUsesLiveBinding(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("HIVELAN_HOME", t.TempDir())
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]any{"role": "helper", "main_id": "MAIN", "bound_sid": "aaaaaaaa"})
	})
	mux.HandleFunc("POST /api/unpair", func(w http.ResponseWriter, r *http.Request) {
		var got map[string]string
		if json.NewDecoder(r.Body).Decode(&got) != nil || got["main_id"] != "MAIN" || got["sid"] != "aaaaaaaa" {
			t.Error("命令行未提交后台当前配对的两个编号")
		}
		writeErr(w, 409, "配对刚刚变了")
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()
	cfg := ConfigData{Role: "helper", Schema: configSchema, MainID: "MAIN", BoundSID: "cccccccc", WebPort: srv.Listener.Addr().(*net.TCPAddr).Port}
	if err := saveData(&cfg); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(stateDir(), "token"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	if err := cmdUnpair(); err == nil || !strings.Contains(err.Error(), "配对刚刚变了") {
		t.Fatalf("服务拒绝迟到的解除请求后不能回退到离线解除，得到 %v", err)
	}
}

func TestOfflineUnpairRevokesReplacement(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	d := replacementHelper(t)
	backup := d.cfg.snapshot()
	if err := cmdUnpair(); err != nil {
		t.Fatal(err)
	}
	if s := reloadHelper(t).cfg.snapshot(); s.MainID != "" || s.Invite != nil {
		t.Fatal("离线主动解除未清空绑定和邀请")
	}
	checkRevokedBackup(t, backup)
}

func TestReplacementWriteFailureRetainsInvite(t *testing.T) {
	d := replacementHelper(t)
	inv := d.cfg.snapshot().Invite
	caller := Caller{ID: inv.MainID}
	nm := randHex(16)
	code, body := callAs(d.peerPairHello, caller, `{"sid":"`+inv.SID+`","nm":"`+nm+`"}`)
	var ch struct{ NH string }
	if code != 200 || json.Unmarshal([]byte(body), &ch) != nil {
		t.Fatal("未能发起替换握手")
	}
	if err := os.WriteFile(revokedPath(), []byte("grant retired\n"), 0400); err != nil {
		t.Fatal(err)
	}
	mac := pairMAC(inv.Secret, "M", inv.SID, inv.MainID, d.node.Status().SelfID, nm, ch.NH)
	code, _ = callAs(d.peerPairConfirm, caller, `{"sid":"`+inv.SID+`","nh":"`+ch.NH+`","mac":"`+mac+`"}`)
	if code == 200 {
		t.Skip("本机可写只读文件")
	}
	if err := os.Chmod(revokedPath(), 0600); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	if d.cfg.canAcceptFrom(inv.MainID) {
		t.Fatal("重启后应暂停旧绑定")
	}
	d.helperTick()
	if st := d.cfg.snapshot(); st.MainID != "" || !awaitingInvite(st) || st.Invite.SID != inv.SID {
		t.Fatal("换绑重试必须保留经验证的新邀请")
	}
}
