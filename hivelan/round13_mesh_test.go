package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"sync"
	"testing"
	"time"
)

// 捕获下发的内容，再由测试模拟帮手下一次上线所报告的版本和摘要。
type meshPush13 struct {
	Ver     int64
	Mesh    bool
	Helpers []TrustedDevice
	SID     string
	Grant   string
}

func meshMain13(t *testing.T, on bool, helpers ...TrustedDevice) (*Daemon, *[]meshPush13) {
	t.Helper()
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Role: "main", GroupVer: 7, Mesh: on, Helpers: helpers})
	if on {
		cfg.MeshGrant = "g1"
	}
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.node.peers = map[string]*PeerView{}
	for _, h := range helpers {
		d.node.peers[h.ID] = &PeerView{ID: h.ID, Name: h.ID, Online: true, Info: &Info{
			Role: "helper", PairProto: pairProto, GrantProto: true, YourHelper: true, BoundSID: h.SID,
			GroupVer: 7, GroupSum: groupSum(helpers, true, "g1", h.ID), MeshSeen: time.Now(),
		}}
	}
	var mu sync.Mutex
	var sent []meshPush13
	d.fakePost = func(path string, in any) error {
		if path != "/peer/helpers" {
			t.Errorf("不应请求 %s", path)
			return nil
		}
		b, err := json.Marshal(in)
		var q meshPush13
		if err != nil || json.Unmarshal(b, &q) != nil {
			t.Error("名单格式不对")
			return err
		}
		mu.Lock()
		sent = append(sent, q)
		mu.Unlock()
		return nil
	}
	return d, &sent
}

// P0-3A：正常帮手先出现时也要更新名单，不能继续信任待核验的同伴。
func TestMeshSuspendedHelperGetsClose(t *testing.T) {
	for _, reason := range []string{"verify", "unknown"} {
		t.Run(reason, func(t *testing.T) {
			d, sent := meshMain13(t, true, TrustedDevice{ID: "HLPA", SID: "sa"}, TrustedDevice{ID: "HLPB", SID: "sb"}, TrustedDevice{ID: "HLPC", SID: "sc"})
			d.rememberMeshPeers(d.node.Peers()) // 离线前已核实这次配对支持互派
			delete(d.node.peers, "HLPC")
			if reason == "verify" {
				if err := addRevoked("helper HLPB old"); err != nil {
					t.Fatal(err)
				}
			} else if err := os.Mkdir(revokedPath(), 0700); err != nil {
				t.Fatal(err)
			}
			d.reconcileHelpers(context.Background(), d.cfg.snapshot())
			got := map[string]meshPush13{}
			for _, q := range *sent {
				if q.Ver <= 7 || inList(q.Helpers, "HLPB") {
					t.Fatal("需要更高版本且剔除待核验帮手")
				}
				got[q.SID] = q
			}
			b, ok := got["sb"]
			if !ok || b.Mesh || b.Grant != "" || len(b.Helpers) != 0 {
				t.Fatal("待核验帮手未收到明确的关闭名单")
			}
			a, ok := got["sa"]
			if !ok || (reason == "verify" && (!a.Mesh || !inList(a.Helpers, "HLPC"))) || (reason == "unknown" && a.Mesh) {
				t.Fatal("其余帮手未收到正确的新名单")
			}
			if !inList(d.cfg.snapshot().Helpers, "HLPB") {
				t.Fatal("不应移除待核验帮手")
			}
			if reason == "verify" {
				// 被暂停的帮手会报告自己的授权已撤销，不能因此关闭其余帮手的互派。
				for _, p := range d.node.peers {
					q := got[p.Info.BoundSID]
					p.Info.GroupVer, p.Info.GroupSum = q.Ver, groupSum(q.Helpers, q.Mesh, q.Grant, p.ID)
					if !q.Mesh {
						p.Info.MeshRevoked = []string{"g1"}
					}
				}
				d.syncAt = map[string]time.Time{}
				d.reconcileHelpers(context.Background(), d.cfg.snapshot())
				if !d.meshOn(d.cfg.snapshot()) {
					t.Fatal("待核验帮手的关闭回执不应关闭正常帮手的互派")
				}
			}
		})
	}
}

// P0-3B：设置回退时，授权编号仍然在独立记录中。
func TestMeshHelperRestoreCannotReviveGrant(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	backup := ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa", GroupVer: 7,
		Mesh: true, MeshGrant: "g1", MeshSeen: time.Now(), Group: []TrustedDevice{{ID: "HLPB"}}}
	cfg := tcfg(backup)
	confirmTestMesh(t, cfg)
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	main := Caller{ID: "MAIN"}
	if !cfg.canAcceptFrom("HLPB") || !cfg.canDispatchTo("HLPB") {
		t.Fatal("初始互派应有效")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":8,"sid":"sa","mesh":false}`); code != 200 {
		t.Fatalf("关闭失败 %d", code)
	}
	if err := saveData(&backup); err != nil {
		t.Fatal(err)
	}
	restored, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	if restored.canAcceptFrom("HLPB") || restored.canDispatchTo("HLPB") || !restored.canAcceptFrom("MAIN") {
		t.Fatal("恢复旧设置后只应接受指挥电脑的活")
	}
	d = newDaemon(restored, NewNode(restored), NewJobRunner(restored))
	if code, _ := callAs(d.peerHelpers, main, `{"ver":9,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPB"}]}`); code != 409 {
		t.Fatalf("旧授权不能续期 %d", code)
	}
}

// P0-3C：旧协议的摘要少一个授权编号字段。
func TestMeshLegacyCloseRequiresOldDigest(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("PATH", t.TempDir())
	d, sent := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "sa"})
	i := d.node.peers["HLPA"].Info
	i.GrantProto = false
	oldSum := func(content string) string { sum := sha256.Sum256([]byte(content)); return hex.EncodeToString(sum[:8]) }
	i.GroupSum = oldSum("true|HLPB")
	d.reconcileHelpers(context.Background(), d.cfg.snapshot())
	if len(*sent) == 0 || (*sent)[0].Ver <= 7 || (*sent)[0].Mesh || len((*sent)[0].Helpers) != 0 {
		t.Fatal("旧帮手未收到更高版本的关闭名单")
	}
	i.GroupVer = (*sent)[0].Ver
	for _, sum := range []string{"", groupSum(nil, false, "", "")} {
		i.GroupSum = sum
		if d.groupPending(d.cfg.snapshot(), readBindings()) != 1 {
			t.Fatal("缺少旧协议关闭摘要不能视为同步完成")
		}
		if cs := d.computers(); len(cs) != 2 || !cs[1].NeedsUpgrade {
			t.Fatal("需要提示升级无法核实关闭的旧帮手")
		}
	}
	i.GroupSum = oldSum("false|")
	if d.groupPending(d.cfg.snapshot(), readBindings()) != 0 {
		t.Fatal("旧版关闭摘要应可核实")
	}
}

// P1-4：配置路径无法替换，撤销文件仍可写。用真正的帮手处理下发内容。
func TestMeshCloseConvergesWithoutConfigWrites(t *testing.T) {
	for _, tc := range []struct {
		name string
		on   bool
	}{{"blocked", true}, {"already_off", false}} {
		t.Run(tc.name, func(t *testing.T) {
			d, sent := meshMain13(t, tc.on, TrustedDevice{ID: "HLPA", SID: "sa"})
			if err := os.Mkdir(configPath(), 0700); err != nil {
				t.Fatal(err)
			}
			p := d.node.peers["HLPA"]
			p.Info.GroupVer = 8
			if tc.on && d.setMesh(false) == nil {
				t.Fatal("应报告关闭设置未保存")
			}
			d.reconcileHelpers(context.Background(), d.cfg.snapshot())
			if len(*sent) == 0 || (*sent)[0].Ver <= 8 || (*sent)[0].Mesh {
				t.Fatal("未补发能覆盖帮手现有版本的关闭名单")
			}
			t.Run("apply", func(t *testing.T) {
				t.Setenv("HIVELAN_HOME", t.TempDir())
				cfg := tcfg(ConfigData{Role: "helper", MainID: "MAIN", BoundSID: "sa", Mesh: true, MeshGrant: "g1", MeshSeen: time.Now(), GroupVer: 8})
				h := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
				main := Caller{ID: "MAIN"}
				b, err := json.Marshal((*sent)[0])
				if err != nil {
					t.Fatal(err)
				}
				if code, _ := callAs(h.peerHelpers, main, string(b)); code != 200 {
					t.Fatalf("实际关闭失败 %d", code)
				}
				p.Info = &Info{}
				fillRole(p.Info, cfg, &main)
			})
			readLog := func() string {
				b, err := os.ReadFile(revokedPath())
				if err != nil && !os.IsNotExist(err) {
					t.Fatal(err)
				}
				return string(b)
			}
			before, n := readLog(), len(*sent)
			if tc.on && before == "" {
				t.Fatal("关闭授权未独立记录")
			}
			for k := 1; k <= 10; k++ {
				d.syncAt = map[string]time.Time{}
				d.reconcileHelpers(context.Background(), d.cfg.snapshot())
				st := d.cfg.snapshot()
				if d.effVer(st) != p.Info.GroupVer || len(*sent) != n || readLog() != before || d.groupPending(st, readBindings()) != 0 {
					t.Fatalf("第 %d 次对账没有收敛，版本 %d，待同步 %d，重复下发 %d 次", k, d.effVer(st), d.groupPending(st, readBindings()), len(*sent)-n)
				}
			}
		})
	}
}

func TestMeshStaleRevocationCannotBlockNewState(t *testing.T) {
	for _, change := range []string{"grant", "version"} {
		t.Run(change, func(t *testing.T) {
			d, sent := meshMain13(t, true, TrustedDevice{ID: "HLPA", SID: "sa"})
			p := d.node.peers["HLPA"]
			old := d.cfg.snapshot()
			p.Info.MeshRevoked = []string{old.MeshGrant}
			if err := d.cfg.update(func(c *ConfigData) error {
				if change == "grant" {
					c.MeshGrant = "g2"
				} else {
					c.GroupVer++
				}
				return nil
			}); err != nil {
				t.Fatal(err)
			}
			d.closeRevokedGrant(old, p.Info.GroupVer)
			if !d.meshOn(d.cfg.snapshot()) || d.closeVer.Load() != 0 || len(*sent) != 0 {
				t.Fatal("旧快照不应挡住当前授权或抬高关闭版本")
			}
		})
	}
}

func TestLegacyMissingDigestStaysPending(t *testing.T) {
	d, sent := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "sa"})
	p := d.node.peers["HLPA"]
	p.Info.GrantProto = false
	p.Info.GroupSum = ""
	d.reconcileHelpers(context.Background(), d.cfg.snapshot())
	if len(*sent) != 1 || (*sent)[0].Ver <= 7 {
		t.Fatal("首次应明确补发更高版本的关闭名单")
	}
	p.Info.GroupVer = (*sent)[0].Ver
	for range 10 {
		d.syncAt = map[string]time.Time{}
		d.reconcileHelpers(context.Background(), d.cfg.snapshot())
		st := d.cfg.snapshot()
		if d.effVer(st) != p.Info.GroupVer || d.groupPending(st, readBindings()) != 1 || !d.needsUpgrade(st, p) {
			t.Fatal("无摘要应保持待升级，不反复升版")
		}
	}
}

func TestGrantReadOnlyStopsMeshBeforeRetry(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := os.WriteFile(revokedPath(), []byte("grant retired\n"), 0400); err != nil {
		t.Fatal(err)
	}
	cfg := tcfg(ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa", Mesh: true, MeshGrant: "g", MeshSeen: time.Now(), Group: []TrustedDevice{{ID: "HLPB"}}, GroupVer: 7})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	main := Caller{ID: "MAIN"}
	const closeList = `{"ver":8,"sid":"sa","mesh":false}`
	if code, _ := callAs(d.peerHelpers, main, closeList); code == 200 {
		t.Skip("本机可写只读文件")
	}
	if err := os.Chmod(revokedPath(), 0600); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	if d.cfg.canAcceptFrom("HLPB") || d.cfg.canDispatchTo("HLPB") {
		t.Fatal("撤销文件只读时重启仍应停止互派")
	}
	d.helperTick()
	m, err := revoked()
	if err != nil || !m["grant g"] {
		t.Fatal("恢复后应独立保存撤销记录")
	}
	if code, _ := callAs(d.peerHelpers, main, closeList); code != 200 {
		t.Fatalf("恢复后未收到关闭确认 %d", code)
	}
}

func TestUnknownGrantIsNotRevocationProof(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := os.Mkdir(revokedPath(), 0700); err != nil {
		t.Fatal(err)
	}
	cfg := tcfg(ConfigData{Role: "helper", MainID: "MAIN", BoundSID: "sa", Mesh: true, MeshGrant: "g", MeshSeen: time.Now()})
	var i Info
	fillRole(&i, cfg, &Caller{ID: "MAIN"})
	if cfg.meshLive() || len(i.MeshRevoked) != 0 {
		t.Fatal("暂时读不了，只暂停本机，不能告诉其他人授权已被撤销")
	}
}
