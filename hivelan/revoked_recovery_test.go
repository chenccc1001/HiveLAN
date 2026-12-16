package main

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestRevocationAtomicBatch(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := addRevoked("grant old"); err != nil {
		t.Fatal(err)
	}
	before := revokedPath() + ".before"
	if err := os.Link(revokedPath(), before); err != nil {
		t.Fatal(err)
	}
	if err := addRevoked("helper HLPA old\nhelper HLPA *"); err != nil {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(before); err != nil || string(b) != "grant old\n" {
		t.Fatal("写入时修改了原件", err)
	}
	if b, err := os.ReadFile(revokedPath()); err != nil || string(b) != "grant old\nhelper HLPA old\nhelper HLPA *\n" {
		t.Fatal("没有一次发布完整撤销记录", err)
	}
}

func TestDamagedRevocationRecovery(t *testing.T) {
	d := replacementHelper(t)
	backup := d.cfg.snapshot()
	const path = "/api/reset-pairings"
	if w := postBinding(d, path, ""); w.Code != 409 || !d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("正常文件不能重置")
	}
	const broken = "grant old\npaired HLPA s1\nleave {"
	if err := os.WriteFile(revokedPath(), []byte(broken), 0600); err != nil {
		t.Fatal(err)
	}
	if d.cfg.canAcceptFrom("MAIN") || !errors.Is(addRevoked("grant new"), errDamagedRevoked) {
		t.Fatal("损坏时仍在授权或继续写入")
	}
	if w := postBinding(d, path, ""); w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	files, err := filepath.Glob(revokedPath() + ".damaged-*")
	if err != nil || len(files) != 1 {
		t.Fatal("未保留损坏原件", err)
	}
	if b, err := os.ReadFile(files[0]); err != nil || string(b) != broken {
		t.Fatal("归档内容发生变化", err)
	}
	if d.cfg.canAcceptFrom("MAIN") || !grantRevoked(d.cfg.snapshot(), "old") || !unpairedBefore("MAIN", "bbbbbbbb") {
		t.Fatal("恢复时没有撤销旧授权")
	}
	if err := addRevoked("grant new"); err != nil {
		t.Fatal("恢复后不能写入", err)
	}
	checkRevokedBackup(t, backup)
	// 恢复另一份未出现在撤销记录里的旧设置，也不能绕过重置。
	backup.MainID = "MAIN2"
	backup.BoundSID = "other"
	backup.Invite = nil
	if err := saveData(&backup); err != nil {
		t.Fatal(err)
	}
	if reloadHelper(t).cfg.canAcceptFrom("MAIN2") {
		t.Fatal("其它旧配对复活")
	}
	backup = ConfigData{Role: "main", Schema: configSchema, Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}}, Pair: &PairRecord{SID: "s2", CandidateID: "HLPA"}, Mesh: true, MeshGrant: "older"}
	if err := saveData(&backup); err != nil {
		t.Fatal(err)
	}
	c, err := loadConfig()
	if err != nil || c.canDispatchTo("HLPA") || c.Mesh || c.Pair != nil {
		t.Fatal("恢复旧指挥电脑设置后授权复活", err)
	}
	if err := addRevoked("paired HLPA s3"); err != nil || helperState("HLPA", "s3") != bindOK {
		t.Fatal("重置后不能重新配对", err)
	}
}

func TestRevocationRecoveryRefusesIOFailure(t *testing.T) {
	d := replacementHelper(t)
	if err := os.Mkdir(revokedPath(), 0700); err != nil {
		t.Fatal(err)
	}
	if d.resetPairings() == nil || d.cfg.snapshot().MainID == "" {
		t.Fatal("读取失败不能清空配对")
	}
}
