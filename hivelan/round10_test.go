package main

import (
	"context"
	"errors"
	"os"
	"strings"
	"testing"
	"time"
)

// round10 P0-2：没有配对编号的老绑定一律不认（不管撤销记录是哪一版写的），也不写进名单。
func TestSIDlessBindingNeverTrusted(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	// 上一版只记了精确的配对编号
	os.WriteFile(revokedPath(), []byte("helper HLPA s1\n"), 0o600)
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Mesh: true, MeshGrant: "g", Projects: map[string]string{},
		Helpers: []TrustedDevice{{ID: "HLPA"}, {ID: "HLPB", SID: "s9"}}})
	if cfg.canDispatchTo("HLPA") {
		t.Fatal("没有配对编号的老绑定不能派活")
	}
	for _, h := range groupFor(cfg.snapshot()) {
		if h.ID == "HLPA" {
			t.Fatal("没有配对编号的老绑定不能写进名单")
		}
	}
	if !cfg.canDispatchTo("HLPB") {
		t.Fatal("正常的帮手不受影响")
	}
}

// round10 P0-2：同一台从 S1 换到 S2，再移除；恢复含 S1 的旧备份也不能复活。
func TestReplacedSIDStaysRevoked(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{},
		Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}},
		Pair:    &PairRecord{SID: "s2", CandidateID: "HLPA", Created: time.Now(), Expires: time.Now().Add(time.Hour)}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.fakePost = func(string, any) error { return nil }
	d.finishPair(context.Background(), cfg.snapshot().Pair, &PeerView{ID: "HLPA", Name: "a", Online: true, Info: &Info{GrantProto: true}})
	if sidOf(cfg.snapshot().Helpers, "HLPA") != "s2" {
		t.Fatal("应换成新的配对编号")
	}
	if err := d.removeHelper(context.Background(), "HLPA", false, "s2"); err != nil {
		t.Fatal(err)
	}
	_ = cfg.update(func(c *ConfigData) error { c.Helpers = []TrustedDevice{{ID: "HLPA", SID: "s1"}}; return nil })
	if cfg.canDispatchTo("HLPA") {
		t.Fatal("恢复含旧配对 s1 的备份后不能再派活")
	}
}

// round10 P0-1：关互派时设置和撤销记录都写不进去：这次运行里马上停止下发"开着"，用更高版本发关闭名单。
func TestMeshOffWhenNothingSaves(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Mesh: true, MeshGrant: "g1", GroupVer: 5, Projects: map[string]string{},
		Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	var sent []map[string]any
	d.fakePost = func(path string, in any) error {
		if m, ok := in.(map[string]any); ok && path == "/peer/helpers" {
			sent = append(sent, m)
		}
		return nil
	}
	d.node.peers = map[string]*PeerView{"HLPA": {ID: "HLPA", Online: true, Info: &Info{Role: "helper", PairProto: pairProto, YourHelper: true,
		BoundSID: "s1", GrantProto: true, GroupVer: 5}}}
	os.Chmod(dir, 0o500)
	defer os.Chmod(dir, 0o700)
	err := d.setMesh(false)
	if err == nil {
		t.Skip("这个系统上改不了目录权限，跳过")
	}
	if !strings.Contains(err.Error(), "已经停止") {
		t.Fatalf("要说清楚哪一步没完成：%v", err)
	}
	d.pushGroup(context.Background())
	d.reconcileHelpers(context.Background(), cfg.snapshot())
	if len(sent) == 0 {
		t.Fatal("应马上通知在线的帮手")
	}
	for _, m := range sent {
		if m["mesh"] != false || m["grant"] != "" {
			t.Fatalf("不能再下发开着：%v", m)
		}
	}
	if v := sent[0]["ver"].(int64); v <= 5 {
		t.Fatalf("关闭名单的版本要比帮手手里的高，帮手才会收下：%d", v)
	}
}

// round10 P1-1：那台电脑上同一个编号对应的是别的活：连续重试都拒绝，绝不把别的活当成这次的结果。
func TestLookupConflictNeverReturnsOtherJob(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	d := newDaemon(cfg, NewNode(cfg), r)
	self := d.selfCaller()
	info := *readyInfo("test")
	info.local, info.ID = true, self.ID
	a, err := r.Submit(JobRequest{Agent: "codex", Prompt: "甲", RequestID: "R"}, self, info)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, a.ID, func(j Job) bool { return !j.active() })
	b := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "乙", RequestID: "R"}}
	d.keepSent("R", sentRec{Computer: "local", Agent: "codex", Sum: reqSum(b), Body: bodySum(b.JobRequest), At: time.Now(), From: d.node.Status().SelfID})
	for i := 0; i < 3; i++ {
		j, err := d.dispatch(context.Background(), b)
		if err == nil || j.ID == a.ID || errors.Is(err, errMaybeSent) {
			t.Fatalf("第 %d 次：应明确拒绝，得到 %v %v", i+1, j.ID, err)
		}
	}
	out, _ := d.confirmRequest(context.Background(), "R")
	if out["state"] == "sent" {
		t.Fatal("「帮我确认」也不能把别的活当成这次的")
	}
}

// round10：网页「帮我确认」——这里没有记录的编号就是没派出去；本机派过的能查到。
func TestConfirmRequest(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	d := newDaemon(cfg, NewNode(cfg), r)
	if out, _ := d.confirmRequest(context.Background(), "nope"); out["state"] != "not_sent" {
		t.Fatalf("没有记录：%v", out)
	}
	req := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "丙", RequestID: "R2"}}
	j, err := d.submitTo(context.Background(), "local", req)
	if err != nil {
		t.Fatal(err)
	}
	d.keepSent("R2", sentRec{Computer: "local", Agent: "codex", Sum: reqSum(req), Body: bodySum(req.JobRequest), At: time.Now(), From: d.node.Status().SelfID})
	out, _ := d.confirmRequest(context.Background(), "R2")
	if jj, _ := out["job"].(Job); out["state"] != "sent" || jj.ID != j.ID {
		t.Fatalf("回执丢了但本机收到过：应确认派出去了，得到 %v", out)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
}

// round10 P1-3：离线移除后直接用新邀请重装：解除旧配对时，同一台指挥电脑的新邀请留着。
func TestUnpairKeepsNewerInvite(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	inv := &Invite{MainID: "MAIN", SID: "0badc0de", Secret: randHex(16), Expires: time.Now().Add(time.Hour)}
	cfg := tcfg(ConfigData{Name: "h", Role: "helper", MainID: "MAIN", BoundSID: "11111111", Invite: inv, Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	if code, body := callAs(d.peerUnpair, Caller{ID: "MAIN"}, `{"sid":"11111111"}`); code != 200 {
		t.Fatal(code, body)
	}
	st := cfg.snapshot()
	if st.MainID != "" || st.Invite == nil || st.Invite.SID != "0badc0de" {
		t.Fatalf("旧配对应解除、新邀请应留着：%+v", st.Invite)
	}
}
