package main

import (
	"context"
	"encoding/json"
	"os"
	"testing"
	"time"
)

// 用和 status -json 相同的数据，按 doctor 的字段解码。
func round13ReadStatus(t *testing.T, d *Daemon) statusResp {
	t.Helper()
	b, err := json.Marshal(d.statusView())
	if err != nil {
		t.Fatal(err)
	}
	var s statusResp
	if err := json.Unmarshal(b, &s); err != nil {
		t.Fatal(err)
	}
	return s
}

func TestOfflineVerifyOverridesPassedTrial(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	t.Setenv("HOME", dir)
	t.Setenv("PATH", dir)
	if err := addRevoked("helper HLPA old"); err != nil {
		t.Fatal(err)
	}
	h := TrustedDevice{ID: "HLPA", Name: "帮手 A", SID: "new"}
	cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{h},
		Pair: &PairRecord{SID: h.SID, PairedID: h.ID, PairedName: h.Name, TestID: "trial", TestPassed: true}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	s := round13ReadStatus(t, d)
	found := false
	for _, c := range s.Computers {
		if c.ID == h.ID {
			if found || c.Online || c.Member || c.Bind != "verify" {
				t.Fatal("待核验的离线帮手应只显示一次，且不能派活")
			}
			found = true
		}
	}
	if !found {
		t.Error("没有联网记录时仍应显示名单里的帮手")
	}
	view := d.pairView(context.Background())
	if view["bind"] != "verify" || view["test"] != nil {
		t.Error("当前配对待核验，不能显示旧的试跑成功结果")
	}
}

func TestAwaitingReplacementInvite(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	t.Setenv("HOME", dir)
	t.Setenv("PATH", dir)
	inv := &Invite{MainID: "MAIN", SID: randHex(4), Secret: randHex(16), Expires: time.Now().Add(pairValidFor)}
	cfg := tcfg(ConfigData{Role: "helper", MainID: inv.MainID, BoundSID: "old", Invite: inv})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	s := round13ReadStatus(t, d)
	var i Info
	fillRole(&i, cfg, &Caller{ID: inv.MainID})
	if !s.Awaiting || s.MainID != inv.MainID || !i.Awaiting || i.PairSID != inv.SID || i.BoundSID != "old" {
		t.Fatal("已有旧配对，收到新邀请时双方都应看到正在等待配对")
	}
}

func TestMainExpiresInviteWithoutNetwork(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Role: "main", Schema: configSchema,
		Pair: &PairRecord{SID: randHex(4), Secret: randHex(16), Expires: time.Now().Add(-time.Minute)}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.helperTick() // 只运行本机清理，不调用依赖联网的 pairTick
	if cfg.snapshot().Pair != nil || d.pairView(context.Background())["expired"] != true {
		t.Fatal("离线时也应清掉过期邀请，并保留过期提示")
	}
	b, err := os.ReadFile(configPath())
	if err != nil {
		t.Fatal(err)
	}
	var saved ConfigData
	if err := json.Unmarshal(b, &saved); err != nil || saved.Pair != nil {
		t.Fatal("清理后的设置文件中不应再有过期邀请")
	}
}

func TestRevokedRejectsPartialLastLine(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	const partial = "helper HLPA old\nunpaired MAIN pa"
	if err := os.WriteFile(revokedPath(), []byte(partial), 0600); err != nil {
		t.Fatal(err)
	}
	if err := addRevoked("grant closed"); err == nil {
		t.Error("撤销记录末行不完整时不能继续追加")
	}
	if b, err := os.ReadFile(revokedPath()); err != nil || string(b) != partial {
		t.Fatal("残缺的撤销记录应保留原样")
	}
}

func TestDoctorBindingNotice(t *testing.T) {
	for _, state := range []string{"verify", "revoked", "unknown", "unpairing"} {
		if bindingNotice(state, false) == "" {
			t.Fatalf("未解释当前状态 %s", state)
		}
	}
	if bindingNotice("ok", true) == "" || bindingNotice("ok", false) != "" {
		t.Fatal("只在无法确认旧帮手停止互派时显示升级提示")
	}
}
