package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestReplacementStillCloses(t *testing.T) {
	for _, action := range []string{"off", "remove", "reconcile"} {
		t.Run(action, func(t *testing.T) {
			d, sent := meshMain13(t, true, TrustedDevice{ID: "HLPA", SID: "sa"}, TrustedDevice{ID: "HLPB", SID: "sb"})
			d.rememberMeshPeers(d.node.Peers())
			d.cfg.Pair = &PairRecord{TargetID: "HLPA", SID: "new", Expires: time.Now().Add(time.Hour)}
			switch action {
			case "off":
				if err := d.setMesh(false); err != nil {
					t.Fatal(err)
				}
				d.pushGroup(t.Context())
			case "remove":
				if err := d.removeHelper(t.Context(), "HLPB", false); err != nil {
					t.Fatal(err)
				}
			case "reconcile":
				d.reconcileHelpers(t.Context(), d.cfg.snapshot())
			}
			closed := false
			for _, q := range *sent {
				if inList(q.Helpers, "HLPA") {
					t.Fatal("换绑中仍发放权限")
				}
				if q.SID == "sa" {
					closed = !q.Mesh && q.Grant == "" && len(q.Helpers) == 0 && q.Ver > 7
				}
			}
			if !closed {
				t.Fatal("旧绑定没有收到关闭名单")
			}
		})
	}
}

func TestCloseIsNotPairConfirmation(t *testing.T) {
	d, _ := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "old"})
	p := d.node.peers["HLPA"]
	p.Info.BoundSID, p.Info.Pending = "new", true
	rec := &PairRecord{SID: "new", CandidateID: p.ID, Expires: time.Now().Add(time.Hour)}
	d.cfg.Pair = rec
	if err := d.cancelPair(rec.SID); err != nil {
		t.Fatal(err)
	}
	var body []byte
	d.fakePost = func(_ string, in any) error { body, _ = json.Marshal(in); return nil }
	d.reconcileHelpers(t.Context(), d.cfg.snapshot())
	home := stateDir()
	t.Setenv("HIVELAN_HOME", t.TempDir())
	helperHome := stateDir()
	c := tcfg(ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "new", PairPending: true, PairAt: time.Now()})
	h := newDaemon(c, NewNode(c), NewJobRunner(c))
	deliver := func() {
		t.Helper()
		if code, msg := callAs(h.peerHelpers, Caller{ID: "MAIN"}, string(body)); code != 200 {
			t.Fatal(code, msg)
		}
		h = reloadHelper(t)
		fillRole(p.Info, h.cfg, &Caller{ID: "MAIN"})
	}
	deliver()
	if !p.Info.Pending || h.cfg.canAcceptFrom("MAIN") {
		t.Fatal("关闭误确认了未登记的配对")
	}
	t.Setenv("HIVELAN_HOME", home)
	body = nil
	clear(d.syncAt)
	d.reconcileHelpers(t.Context(), d.cfg.snapshot())
	if body != nil || d.groupPending(d.cfg.snapshot(), readBindings()) != 0 || d.computers()[1].Bind != "verify" {
		t.Fatal("关闭已同步，应该只提示重连")
	}
	d.cfg.Pair = rec
	d.finishPair(t.Context(), rec, p)
	t.Setenv("HIVELAN_HOME", helperHome)
	deliver()
	if p.Info.Pending || !h.cfg.canAcceptFrom("MAIN") {
		t.Fatal("主控登记同一编号后没有确认")
	}
}

func TestRenewExpiredReplacement(t *testing.T) {
	d, _ := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "old"})
	d.cfg.Schema = configSchema
	d.cfg.Pair = &PairRecord{TargetID: "HLPA", SID: "oldinvite", Secret: randHex(16), Expires: time.Now().Add(-time.Minute)}
	d.helperTick()
	d = reloadHelper(t)
	d.node.selfID = "MAIN"
	d.lanOnce.Do(func() {})
	if p := d.cfg.snapshot().Pair; p == nil || p.Secret != "" || p.TargetID != "HLPA" {
		t.Fatal("重启后丢失目标或未清密钥")
	}
	if view := d.pairView(t.Context()); view["expired"] != true || view["target_id"] != "HLPA" {
		t.Fatal("过期提示未保留重连目标")
	}
	if rec, err := d.newPair("", ""); err != nil || rec.accepts("HLPB") || !rec.accepts("HLPA") {
		t.Fatal("续邀变成了通用邀请", err)
	}
	d.cfg.Pair.Expires = time.Now().Add(-time.Minute)
	d.cfg.Helpers = nil
	if _, err := d.newPair("", ""); !errors.Is(err, errStalePage) {
		t.Fatal("已移除的目标仍能续邀")
	}
	d.helperTick()
	if d.cfg.snapshot().Pair != nil {
		t.Fatal("重连没有结束")
	}
}

func TestEmptyRevocationNeedsRecovery(t *testing.T) {
	for _, data := range []string{"", "\n\n"} {
		d := replacementHelper(t)
		if !d.cfg.canAcceptFrom("MAIN") || d.resetPairings() == nil {
			t.Fatal("首次使用误判损坏")
		}
		if err := os.WriteFile(revokedPath(), []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
		if d.cfg.canAcceptFrom("MAIN") || helperState("HLPA", "old") != bindUnknown || !errors.Is(addRevoked("grant new"), errDamagedRevoked) {
			t.Fatal("空文件没有暂停授权")
		}
		if err := d.resetPairings(); err != nil {
			t.Fatal(err)
		}
		files, _ := filepath.Glob(revokedPath() + ".damaged-*")
		if len(files) != 1 {
			t.Fatal("缺少归档")
		}
		if b, err := os.ReadFile(files[0]); err != nil || string(b) != data || d.cfg.canAcceptFrom("MAIN") {
			t.Fatal("恢复异常")
		}
	}
}

func groupFor(st ConfigData) []TrustedDevice { return readBindings().groupFor(st) }

func TestBindingSnapshotIsPerRound(t *testing.T) {
	d, _ := meshMain13(t, true, TrustedDevice{ID: "HLPA", SID: "sa"}, TrustedDevice{ID: "HLPB", SID: "sb"})
	d.rememberMeshPeers(d.node.Peers())
	st, r := d.cfg.snapshot(), readBindings()
	if err := addRevoked("helper HLPA sa"); err != nil {
		t.Fatal(err)
	}
	if len(r.groupFor(st)) != 2 || d.groupPending(st, r) != 0 {
		t.Fatal("同一轮内重新读取了撤销记录")
	}
	for _, c := range d.computersWith(st, r) {
		if c.ID == "HLPA" && !c.Member {
			t.Fatal("状态与名单没有使用同一个快照")
		}
	}
	if d.cfg.canDispatchTo("HLPA") || d.groupPending(st, readBindings()) == 0 {
		t.Fatal("新一轮或真正发活沿用了上一轮快照")
	}
}

func TestUnconfirmedCloseStillExpires(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	at := time.Now().Add(-pendingFor / 2)
	c := tcfg(ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "new", PairPending: true, PairAt: at})
	h := newDaemon(c, NewNode(c), NewJobRunner(c))
	if code, _ := callAs(h.peerHelpers, Caller{ID: "MAIN"}, `{"sid":"new","ver":2,"mesh":false}`); code != 200 {
		t.Fatal(code)
	}
	h = reloadHelper(t)
	if !h.cfg.PairAt.Equal(at) {
		t.Fatal("关闭名单重置了确认计时")
	}
	h.cfg.PairAt = at.Add(-pendingFor)
	h.helperTick()
	if reloadHelper(t).cfg.MainID != "" {
		t.Fatal("关闭名单取消了未确认配对的自动解除")
	}
}

func TestRemovedReplacementRejectsStaleTarget(t *testing.T) {
	d, _ := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "old"})
	d.node.selfID = "MAIN"
	d.lanOnce.Do(func() {})
	d.cfg.Pair = &PairRecord{TargetID: "HLPA", SID: "new", Secret: randHex(16), Expires: time.Now().Add(-time.Minute)}
	d.helperTick()
	if err := d.removeHelper(t.Context(), "HLPA", false); err != nil {
		t.Fatal(err)
	}
	if d.pairView(t.Context())["expired"] == true {
		t.Fatal("目标移除后还提示续邀")
	}
	if w := postBinding(d, "/api/pair/new", `{"target_id":"HLPA"}`); w.Code != 409 || d.cfg.snapshot().Pair != nil {
		t.Fatal("旧页面发起了通用邀请")
	}
}
