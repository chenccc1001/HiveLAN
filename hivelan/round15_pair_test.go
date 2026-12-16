package main

import (
	"context"
	"encoding/json"
	"os"
	"testing"
	"time"
)

// 帮手已经接受 S2，确认回包尚未交给主控。这时从另一个页面移除，再交付回包。
func TestRemovalBeatsDelayedConfirmation(t *testing.T) {
	h := replacementHelper(t)
	helperHome := stateDir()
	inv := h.cfg.snapshot().Invite
	nm, nh := randHex(16), randHex(16)
	h.chal[inv.SID] = pairChal{mainID: "MAIN", nm: nm, nh: nh, at: time.Now()}
	mac := pairMAC(inv.Secret, "M", inv.SID, "MAIN", "HELPER1", nm, nh)
	if code, _ := callAs(h.peerPairConfirm, Caller{ID: "MAIN"}, `{"sid":"bbbbbbbb","nh":"`+nh+`","mac":"`+mac+`"}`); code != 200 || !h.cfg.snapshot().PairPending {
		t.Fatal("换绑确认失败")
	}
	mainHome := t.TempDir()
	t.Setenv("HIVELAN_HOME", mainHome)
	rec := &PairRecord{SID: inv.SID, CandidateID: "HELPER1", Expires: inv.Expires}
	c := tcfg(ConfigData{Schema: configSchema, Role: "main", Pair: rec, Helpers: []TrustedDevice{{ID: "HELPER1", SID: "aaaaaaaa"}}})
	d := newDaemon(c, NewNode(c), NewJobRunner(c))
	p := &PeerView{ID: "HELPER1", Online: true, Info: &Info{GrantProto: true}}
	d.node.peers[p.ID] = p
	d.fakePost = func(path string, in any) error {
		if path != "/peer/unpair" {
			t.Fatal("移除后仍在授权")
		}
		t.Setenv("HIVELAN_HOME", helperHome)
		body, _ := json.Marshal(in)
		callAs(h.peerUnpair, Caller{ID: "MAIN"}, string(body))
		t.Setenv("HIVELAN_HOME", mainHome)
		return nil
	}
	const path = "/api/helpers/remove"
	if w := postBinding(d, path, `{"id":"HELPER1","sid":"aaaaaaaa"}`); w.Code != 409 {
		t.Fatal("旧页面应要求刷新", w.Code)
	}
	if w := postBinding(d, path, `{"id":"HELPER1","sid":"aaaaaaaa","candidate_sid":"bbbbbbbb"}`); w.Code != 200 {
		t.Fatal(w.Code)
	}
	d.finishPair(t.Context(), rec, p)
	d = reloadHelper(t)
	if st := d.cfg.snapshot(); len(st.Helpers) != 0 || st.Pair != nil || helperState("HELPER1", "bbbbbbbb") != bindRevoked {
		t.Fatal("主控重启后配对复活")
	}
	// 即使从旧设置恢复未完成的通用邀请，移除前发出的邀请也不能再授权。
	rec.SID = "cccccccc"
	if err := d.cfg.update(func(c *ConfigData) error { c.Pair = rec; return nil }); err != nil {
		t.Fatal(err)
	}
	d.finishPair(t.Context(), rec, p)
	if len(d.cfg.snapshot().Helpers) != 0 {
		t.Fatal("恢复旧邀请再次授权")
	}
	t.Setenv("HIVELAN_HOME", helperHome)
	if st := reloadHelper(t).cfg.snapshot(); st.MainID != "" || st.PairPending {
		t.Fatal("帮手重启后仍然绑定")
	}
}

func TestInvalidPairDoesNotWriteAuthorization(t *testing.T) {
	d, _ := meshMain13(t, true, TrustedDevice{ID: "HLPA", SID: "old"})
	p := d.node.peers["HLPA"]
	rec := &PairRecord{CandidateID: p.ID, SID: "new", Expires: time.Now().Add(-time.Second)}
	d.cfg.Pair = rec
	d.finishPair(t.Context(), rec, p)
	d.cfg.Pair = nil
	d.finishPair(t.Context(), rec, p)
	if _, err := os.Stat(revokedPath()); !os.IsNotExist(err) || !d.cfg.canDispatchTo(p.ID) {
		t.Fatal("取消、过期的邀请改变了授权")
	}
}

func TestRefreshFailurePreservesNewBinding(t *testing.T) {
	d, _ := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "s1"})
	p := d.node.peers["HLPA"]
	p.Info.YourHelper, p.Info.Awaiting = false, true
	before := d.cfg.snapshot()
	d.cfg.Helpers[0].SID = "s2"
	if d.node.RefreshPeers(t.Context()) {
		t.Fatal("离线刷新不应成功")
	}
	d.pairTick(t.Context())
	if !d.cfg.canDispatchTo(p.ID) {
		t.Fatal("使用握手前的缓存移除了帮手")
	}
	p.Info.Awaiting = false
	d.reconcileHelpers(t.Context(), before)
	if !d.cfg.canDispatchTo(p.ID) {
		t.Fatal("刷新期间换绑，旧结果移除了新绑定")
	}
	d.reconcileHelpers(t.Context(), d.cfg.snapshot())
	if inList(d.cfg.snapshot().Helpers, p.ID) {
		t.Fatal("新一轮明确退出应移除")
	}
}

func TestVerifyCloseAndReauthorize(t *testing.T) {
	d, sent := meshMain13(t, true, TrustedDevice{ID: "HLPA", SID: "a"}, TrustedDevice{ID: "HLPB", SID: "old"})
	d.rememberMeshPeers(d.node.Peers())
	b := d.node.peers["HLPB"]
	b.Info.BoundSID = "current"
	if err := addRevoked("helper HLPB earlier"); err != nil {
		t.Fatal(err)
	}
	d.reconcileHelpers(t.Context(), d.cfg.snapshot())
	found := false
	for _, q := range *sent {
		if q.SID == "current" {
			found = true
			if q.Mesh || q.Grant != "" || len(q.Helpers) > 0 {
				t.Fatal("只能向实际绑定发关闭")
			}
		}
		if q.SID == "a" && (!q.Mesh || inList(q.Helpers, b.ID)) {
			t.Fatal("正常帮手名单不对")
		}
	}
	if !found {
		t.Fatal("未向实际绑定发送关闭")
	}
	b.Info.MeshRevoked = []string{"g1"}
	rec := &PairRecord{SID: "new", CandidateID: b.ID, Expires: time.Now().Add(time.Hour)}
	d.cfg.Pair = rec
	*sent = nil
	d.pushGroup(t.Context())
	for _, q := range *sent {
		if q.SID != "a" && (q.Mesh || q.Grant != "" || len(q.Helpers) != 0) {
			t.Fatal("换绑期间只能下发关闭名单")
		}
	}
	d.finishPair(t.Context(), rec, b)
	st := d.cfg.snapshot()
	if !d.meshOn(st) || st.MeshGrant == "" || st.MeshGrant == "g1" || !grantRevoked(st, "g1") {
		t.Fatal("应保留旧撤销并轮换互派授权")
	}
	b.Info.BoundSID = "new"
	*sent = nil
	d.reconcileHelpers(t.Context(), st)
	if len(*sent) != 2 {
		t.Fatal("应同步两台帮手")
	}
	for _, q := range *sent {
		if !q.Mesh || q.Grant != st.MeshGrant {
			t.Fatal("重新配对后仍使用已撤销授权或关闭整组")
		}
	}
}

func TestReconcileIndependentAttempts(t *testing.T) {
	d, _ := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "a"}, TrustedDevice{ID: "HLPB", SID: "b"}, TrustedDevice{ID: "HLPC", SID: "c"})
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	d.syncHelper(ctx, d.node.peers["HLPA"], d.cfg.snapshot(), nil, false)
	if len(d.syncAt) != 0 {
		t.Fatal("未尝试就记了节流")
	}
	others := make(chan string, 2)
	d.fakePost = func(_ string, in any) error {
		sid := in.(map[string]any)["sid"].(string)
		if sid != "a" {
			others <- sid
			return nil
		}
		for range 2 {
			select {
			case <-others:
			case <-time.After(2 * time.Second):
				t.Error("其他帮手被第一台阻塞")
				return context.DeadlineExceeded
			}
		}
		return context.DeadlineExceeded
	}
	d.reconcileHelpers(t.Context(), d.cfg.snapshot())
	if len(others) != 0 || d.syncAt["group-HLPA-a-8"].IsZero() || d.syncAt["group-HLPB-b-8"].IsZero() || d.syncAt["group-HLPC-c-8"].IsZero() {
		t.Fatal("未独立尝试每台帮手", d.syncAt)
	}
}

// 单台暂停在帮手本地永久拒绝旧授权，不把它作为整组被撤销的证据。
func TestSinglePauseIsNotGroupRevocation(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{Role: "helper", MainID: "MAIN", BoundSID: "new", Mesh: true, MeshGrant: "g1", GroupVer: 7})
	d := newDaemon(c, NewNode(c), NewJobRunner(c))
	main := Caller{ID: "MAIN"}
	if code, _ := callAs(d.peerHelpers, main, `{"sid":"new","ver":8,"mesh":false,"pause":true}`); code != 200 {
		t.Fatal(code)
	}
	var info Info
	fillRole(&info, c, &main)
	if len(info.MeshRevoked) > 0 || !grantRevoked(c.snapshot(), "g1") {
		t.Fatal("暂停范围不对")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"sid":"new","ver":9,"mesh":true,"grant":"g1"}`); code != 409 {
		t.Fatal("复用旧授权", code)
	}
	if code, _ := callAs(d.peerHelpers, main, `{"sid":"new","ver":9,"mesh":true,"grant":"g2"}`); code != 200 {
		t.Fatal("新授权失败", code)
	}
}
