package main

import (
	"context"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
)

// round11 P0-1：设置写不进去、第一次关闭通知又漏了：帮手上线后对账要补发关闭名单（版本比它手里的高），之后不再整组重复推。
func TestMeshOffRetriedAfterMissedPush(t *testing.T) {
	for _, hv := range []int64{4, 5, 8} { // 帮手版本低于、等于、高于这里
		dir := t.TempDir()
		t.Setenv("HIVELAN_HOME", dir)
		cfg := tcfg(ConfigData{Name: "m", Role: "main", Mesh: true, MeshGrant: "g1", GroupVer: 5, Projects: map[string]string{},
			Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}, {ID: "HLPB", SID: "s2"}}})
		d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
		var mu sync.Mutex
		var sent []map[string]any
		d.fakePost = func(path string, in any) error {
			if m, ok := in.(map[string]any); ok && path == "/peer/helpers" {
				mu.Lock()
				sent = append(sent, m)
				mu.Unlock()
			}
			return nil
		}
		os.Chmod(dir, 0o500)
		if err := d.setMesh(false); err == nil {
			os.Chmod(dir, 0o700)
			t.Skip("改不了目录权限，跳过")
		}
		// 关的时候两台都不在线（第一次推送漏了）；现在上线，手里还是开着的名单
		info := func(sid string) *Info {
			return &Info{Role: "helper", PairProto: pairProto, YourHelper: true, BoundSID: sid, GrantProto: true, GroupVer: hv,
				GroupSum: groupSum(cfg.snapshot().Helpers, true, "g1", "")}
		}
		d.node.peers = map[string]*PeerView{"HLPA": {ID: "HLPA", Online: true, Info: info("s1")}, "HLPB": {ID: "HLPB", Online: true, Info: info("s2")}}
		d.reconcileHelpers(context.Background(), cfg.snapshot())
		os.Chmod(dir, 0o700)
		if len(sent) != 2 {
			t.Fatalf("帮手版本 %d：两台各补发一次关闭名单，得到 %d 次", hv, len(sent))
		}
		for _, m := range sent {
			if m["mesh"] != false || m["ver"].(int64) <= hv {
				t.Fatalf("帮手版本 %d：关闭名单不对：%v", hv, m)
			}
		}
		if d.meshOn(cfg.snapshot()) {
			t.Fatal("网页上应显示已关闭")
		}
	}
}

// round11 P0-2：上一版（236e1a0）留下的撤销记录只有新配对 + 通配：恢复含更早配对 S1 的备份也不能复活。
func TestLegacyWildcardBlocksOlderSID(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	os.WriteFile(revokedPath(), []byte("helper HLPA s2\nhelper HLPA *\n"), 0o600)
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Mesh: true, MeshGrant: "g", Projects: map[string]string{},
		Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}, {ID: "HLPB", SID: "s9"}}})
	if cfg.canDispatchTo("HLPA") {
		t.Fatal("移除过的帮手，恢复更早的配对也不能派活")
	}
	for _, h := range groupFor(cfg.snapshot()) {
		if h.ID == "HLPA" {
			t.Fatal("也不能写进名单")
		}
	}
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	if want := d.wantSum(cfg.snapshot(), &PeerView{ID: "HLPA", Info: &Info{GrantProto: true}}, groupFor(cfg.snapshot())); want != groupSum(nil, false, "", "HLPA") {
		t.Fatal("也不能收到开着的名单")
	}
	addRevoked("paired HLPA s3") // 移除之后用新邀请重新握手
	_ = cfg.update(func(c *ConfigData) error { c.Helpers[0].SID = "s3"; return nil })
	if !cfg.canDispatchTo("HLPA") {
		t.Fatal("移除之后重新握手的新配对应能派活")
	}
}

// round11/12 P0-3：查不到时先请对方记下作废，确认过才说"没派出去"；那台连不上就说不准；冲突是终态。
func TestConfirmNeverGuesses(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}, Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	rec := sentRec{Computer: "HLPA", Agent: "codex", Sum: "x", Body: "y", At: time.Now().Add(-time.Hour), From: d.node.Status().SelfID}
	d.keepSent("R", rec)
	if out, _ := d.confirmRequest(context.Background(), "R"); out["state"] != "uncertain" {
		t.Fatalf("那台不在线：应说不准：%v", out)
	}
	rec.Conflict = true
	d.keepSent("R", rec)
	if out, _ := d.confirmRequest(context.Background(), "R"); out["state"] != "conflict" {
		t.Fatalf("冲突是终态：%v", out)
	}
	d.keepSent("R2", sentRec{Computer: "HLPA", Agent: "codex", Sum: "x", At: time.Now().Add(-time.Hour)})
	if out, _ := d.confirmRequest(context.Background(), "R2"); out["state"] != "uncertain" {
		t.Fatalf("老记录（没有身份）应说不准：%v", out)
	}
	// 已有登记但还没派出，先持久作废，迟到的同编号请求被拒绝
	late := issued(t, d, "web")
	if out, _ := d.confirmRequest(context.Background(), late); out["state"] != "not_sent" {
		t.Fatalf("没有记录：%v", out)
	}
	if _, err := d.dispatch(context.Background(), DispatchRequest{Computer: "HLPA", JobRequest: JobRequest{Agent: "codex", Prompt: "p", RequestID: late}}); err == nil || !strings.Contains(err.Error(), "作废") {
		t.Fatalf("确认过没派出去的编号，迟到的请求要拒绝：%v", err)
	}
}

// round11 P0-4：解除过的配对，恢复更早的设置后也不接活，并会自动再解除（同一指挥电脑的新邀请留着）。
func TestUnpairedSurvivesRestore(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "h", Role: "helper", MainID: "MAIN", BoundSID: "s1", Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	backup := cfg.snapshot()
	if err := d.unpairSelf(""); err != nil {
		t.Fatal(err)
	}
	inv := &Invite{MainID: "MAIN", SID: "0badc0de", Secret: randHex(16), Expires: time.Now().Add(time.Hour)}
	_ = cfg.update(func(c *ConfigData) error { *c = backup; c.Invite = inv; return nil }) // 安装恢复把旧设置盖了回来
	if cfg.canAcceptFrom("MAIN") {
		t.Fatal("解除过的配对不能再接活")
	}
	d.helperTick()
	if st := cfg.snapshot(); st.MainID != "" || st.Invite == nil {
		t.Fatalf("应再次解除、留着新邀请：%q %v", st.MainID, st.Invite)
	}
}
