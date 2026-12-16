package main

import (
	"context"
	"os"
	"testing"
	"time"
)

// round12 P1-1：老版本移除过、又重新加回来（没有握手记录）：暂停，不自动删。
func TestLegacyReaddedHelperPausedNotRemoved(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	os.WriteFile(revokedPath(), []byte("helper HLPA s1\nhelper HLPA *\n"), 0o600)
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}, Helpers: []TrustedDevice{{ID: "HLPA", SID: "s2"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.fakePost = func(string, any) error { return nil }
	if helperState("HLPA", "s2") != bindVerify || cfg.canDispatchTo("HLPA") {
		t.Fatal("应暂停、等用户重新连接")
	}
	d.node.peers = map[string]*PeerView{"HLPA": {ID: "HLPA", Online: true, Info: &Info{Role: "helper", PairProto: pairProto, YourHelper: true, BoundSID: "s2", GrantProto: true}}}
	d.reconcileHelpers(context.Background(), cfg.snapshot())
	if !inList(cfg.snapshot().Helpers, "HLPA") {
		t.Fatal("不能自动删掉")
	}
}

// round12 P1-2：帮手的撤销记录暂时读不了：只暂停接活，不永久解除。
func TestHelperUnreadableRecordOnlyPauses(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	os.Mkdir(revokedPath(), 0o700) // 读不了
	cfg := tcfg(ConfigData{Name: "h", Role: "helper", MainID: "MAIN", BoundSID: "s1", Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	if cfg.canAcceptFrom("MAIN") {
		t.Fatal("说不准时不接活")
	}
	d.helperTick()
	if cfg.snapshot().MainID != "MAIN" {
		t.Fatal("不能因为读不了就解除配对")
	}
}

// round12 P0-4A：解除配对的记录存不上：不算成功、先停止接活，设置不动。
func TestUnpairUnsavedStopsAccepting(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	os.WriteFile(revokedPath(), []byte("grant retired\n"), 0o400) // 可读、不可写
	defer os.Chmod(revokedPath(), 0o600)
	cfg := tcfg(ConfigData{Name: "h", Role: "helper", MainID: "MAIN", BoundSID: "s1", Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	err := d.unpairSelf("")
	if err == nil {
		t.Skip("改不了文件权限，跳过")
	}
	if cfg.canAcceptFrom("MAIN") {
		t.Fatal("记录没存上时也要先停止接活")
	}
	os.Chmod(revokedPath(), 0o600)
	d.helperTick()
	if st := cfg.snapshot(); st.MainID != "" || !unpairedBefore("MAIN", "s1") {
		t.Fatal("修好后后台应完成解除并记下")
	}
}

// round12 P0-1：设置里已经关了，但有帮手拿着更高版本的开启名单：抬高关闭版本补发。
func TestMeshOffHelperHigherVersion(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	os.Mkdir(revokedPath(), 0o700) // 撤销记录读不了：走"说不准"分支
	cfg := tcfg(ConfigData{Name: "m", Role: "main", GroupVer: 7, Projects: map[string]string{}, Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	var sent []map[string]any
	d.fakePost = func(path string, in any) error {
		if m, ok := in.(map[string]any); ok && path == "/peer/helpers" {
			sent = append(sent, m)
		}
		return nil
	}
	d.node.peers = map[string]*PeerView{"HLPA": {ID: "HLPA", Online: true, Info: &Info{Role: "helper", PairProto: pairProto, YourHelper: true, BoundSID: "s1",
		GrantProto: true, GroupVer: 8, GroupSum: groupSum([]TrustedDevice{{ID: "HLPA"}}, true, "g", "")}}}
	d.reconcileHelpers(context.Background(), cfg.snapshot())
	if len(sent) != 1 || sent[0]["mesh"] != false || sent[0]["ver"].(int64) <= 8 {
		t.Fatalf("应补发版本高于 8 的关闭名单：%v", sent)
	}
	// 帮手收下以后：不再抬高
	d.node.peers["HLPA"].Info.GroupVer, d.node.peers["HLPA"].Info.GroupSum = sent[0]["ver"].(int64), groupSum(nil, false, "", "HLPA")
	before := d.closeVer.Load()
	for i := 0; i < 5; i++ {
		d.syncAt = map[string]time.Time{}
		d.reconcileHelpers(context.Background(), cfg.snapshot())
	}
	if d.closeVer.Load() != before || len(sent) != 1 {
		t.Fatalf("帮手已经关了：不该再抬版本或重发（%d→%d，发了 %d 次）", before, d.closeVer.Load(), len(sent))
	}
}

// round12 P0-3：本机确认：没接过的编号请接活方记下作废，迟到的同编号请求被拒绝。
func TestVoidBlocksLateSubmit(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	d := newDaemon(cfg, NewNode(cfg), r)
	self := d.selfCaller()
	rec := sentRec{Install: d.installID, SID: "local", Generation: r.decisions.generation, Computer: "local", Agent: "codex", Sum: "x", Body: "y", At: time.Now(), From: "local"}
	d.keepSent("web-v1", rec)
	if out, _ := d.confirmRequest(context.Background(), "web-v1"); out["state"] != "not_sent" {
		t.Fatalf("没接过：%v", out)
	}
	info := *readyInfo("test")
	info.local, info.ID = true, self.ID
	if _, err := r.Submit(JobRequest{Agent: "codex", Prompt: "迟到", RequestID: "web-v1"}, self, info); err == nil {
		t.Fatal("作废过的编号，迟到的请求不能再接")
	}
	if len(d.unconfirmed()) != 0 {
		t.Fatal("确认过的不再提醒")
	}
}
