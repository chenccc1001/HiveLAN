package main

import (
	"os"
	"testing"
	"time"
)

func confirmTestMesh(t *testing.T, cfg *Config) {
	t.Helper()
	if err := saveMeshRecord(cfg.snapshot()); err != nil {
		t.Fatal(err)
	}
}

func TestRemovedPeerRestore(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	b := ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa", GroupVer: 7, Mesh: true, MeshGrant: "g1", MeshSeen: time.Now(), Group: []TrustedDevice{{ID: "HLPB"}}}
	cfg := tcfg(b)
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	confirmTestMesh(t, cfg)
	if !cfg.canAcceptFrom("HLPB") || !cfg.canDispatchTo("HLPB") {
		t.Fatal("移除前应能互派")
	}
	if code, _ := callAs(d.peerHelpers, Caller{ID: "MAIN"}, `{"ver":8,"sid":"sa","mesh":true,"grant":"g1"}`); code != 200 || d.cfg.canAcceptFrom("HLPB") {
		t.Fatal(code)
	}
	if e := saveData(&b); e != nil {
		t.Fatal(e)
	}
	c, e := loadConfig()
	if e != nil {
		t.Fatal(e)
	}
	if c.canAcceptFrom("HLPB") || c.canDispatchTo("HLPB") {
		t.Fatal("旧成员恢复互派")
	}
	if err := os.Remove(meshRecordPath(b)); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	if code, _ := callAs(d.peerHelpers, Caller{ID: "MAIN"}, `{"ver":7,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPB"}]}`); code == 200 || d.cfg.canDispatchTo("HLPB") {
		t.Fatal("丢失记录后迟到的旧名单不应重新授权")
	}
}

func TestReviewCloseAfterRestore(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	before := ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa", GroupVer: 6}
	cfg := tcfg(before)
	h := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	main := Caller{ID: "MAIN"}
	if code, _ := callAs(h.peerHelpers, main, `{"ver":7,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPB"}]}`); code != 200 {
		t.Fatal(code)
	}
	open := cfg.snapshot()
	if !cfg.canAcceptFrom("HLPB") {
		t.Fatal("初次开启失败")
	}
	if err := saveData(&before); err != nil {
		t.Fatal(err)
	}
	h = reloadHelper(t)
	if code, _ := callAs(h.peerHelpers, main, `{"ver":8,"sid":"sa","mesh":false}`); code != 200 {
		t.Fatal(code)
	}
	if err := saveData(&open); err != nil {
		t.Fatal(err)
	}
	h = reloadHelper(t)
	if h.cfg.canAcceptFrom("HLPB") || h.cfg.canDispatchTo("HLPB") {
		t.Fatal("旧授权复活")
	}
	if code, _ := callAs(h.peerHelpers, main, `{"ver":9,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPB"}]}`); code != 409 {
		t.Fatal("中间开启的旧授权不能靠抬高版本恢复", code)
	}
}

func TestMeshRecordConflictAndRepair(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa"})
	d := newDaemon(c, NewNode(c), NewJobRunner(c))
	main := Caller{ID: "MAIN"}
	const good = `{"ver":8,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPC"}]}`
	send := func(q string, want int) {
		t.Helper()
		if code, body := callAs(d.peerHelpers, main, q); code != want {
			t.Fatal(code, body)
		}
	}
	send(good, 200)
	st := c.snapshot()
	st.Group[0].ID = "HLPB"
	if err := saveData(&st); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	if d.cfg.canAcceptFrom("HLPB") || d.cfg.canDispatchTo("HLPB") || !d.cfg.canAcceptFrom("MAIN") || d.statusView()["mesh_paused"] != true {
		t.Fatal("同版本不同名单只应暂停互派")
	}
	var i Info
	fillRole(&i, d.cfg, &main)
	if !i.Pending || i.GroupVer != 8 || i.GroupSum != groupSum([]TrustedDevice{{ID: "HLPC"}}, true, "g1", "") {
		t.Fatal("应按独立记录请求重新同步")
	}
	send(`{"ver":8,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPB"}]}`, 409)
	send(`{"ver":7,"sid":"sa","mesh":true,"grant":"g1"}`, 409)
	send(good, 200)
	if !d.cfg.canDispatchTo("HLPC") || d.cfg.canAcceptFrom("HLPB") {
		t.Fatal("补发后只允许确认的成员")
	}
	if err := os.Remove(meshRecordPath(st)); err != nil {
		t.Fatal(err)
	}
	if d.cfg.canAcceptFrom("HLPC") {
		t.Fatal("缺少独立记录时等待确认")
	}
	send(good, 500) // 已有记录的绑定不能拿旧消息重新初始化
	if err := os.WriteFile(meshRecordPath(st), []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	send(good, 500)
	if d.cfg.canDispatchTo("HLPC") {
		t.Fatal("独立记录损坏仍在互派")
	}
}

func TestMeshRecordBeforeConfig(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa"})
	d := newDaemon(c, NewNode(c), NewJobRunner(c))
	main := Caller{ID: "MAIN"}
	const old = `{"ver":7,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPB"}]}`
	const next = `{"ver":8,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPC"}]}`
	if code, _ := callAs(d.peerHelpers, main, old); code != 200 || !c.canAcceptFrom("HLPB") {
		t.Fatal(code)
	}
	if err := os.Remove(configPath()); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(configPath(), 0700); err != nil {
		t.Fatal(err)
	}
	if code, _ := callAs(d.peerHelpers, main, next); code != 500 || c.canAcceptFrom("HLPB") || c.canAcceptFrom("HLPC") {
		t.Fatal("写入设置失败，必须停权并等待补发", code)
	}
	if err := os.Remove(configPath()); err != nil {
		t.Fatal(err)
	}
	if code, _ := callAs(d.peerHelpers, main, old); code != 409 {
		t.Fatal("旧版不能续期", code)
	}
	if code, _ := callAs(d.peerHelpers, main, next); code != 200 || !c.canAcceptFrom("HLPC") {
		t.Fatal("同版补发未恢复", code)
	}
}

// 独立名单已写好，但首次使用标记保存失败，旧设置与新名单即使完全一致也要先停权。
func TestMeshRecordWriteFailurePausesAcrossRestart(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	st := ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa", GroupVer: 7, Mesh: true, MeshGrant: "g1", MeshSeen: time.Now(), Group: []TrustedDevice{{ID: "HLPB"}}}
	cfg := tcfg(st)
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	if err := os.WriteFile(revokedPath(), []byte("grant retired\n"), 0400); err != nil {
		t.Fatal(err)
	}
	const q = `{"ver":7,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPB"}]}`
	main := Caller{ID: "MAIN"}
	if code, _ := callAs(d.peerHelpers, main, q); code == 200 {
		t.Skip("本机可写只读文件")
	} else if code != 500 {
		t.Fatal(code)
	}
	if err := os.Chmod(revokedPath(), 0600); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	if d.cfg.canAcceptFrom("HLPB") || d.cfg.canDispatchTo("HLPB") || !d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("保存失败后重启只能接受指挥电脑的活")
	}
	if code, _ := callAs(d.peerHelpers, main, q); code != 200 || !d.cfg.canDispatchTo("HLPB") {
		t.Fatal("重新同步后未恢复", code)
	}
}
