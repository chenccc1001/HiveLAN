package main

import "testing"

func TestReviewLegacyOpen(t *testing.T) {
	d, s := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "sa"}, TrustedDevice{ID: "HLPB", SID: "sb"})
	p := d.node.peers["HLPA"]
	p.Info.GrantProto = false
	if err := d.setMesh(true); err != nil {
		t.Fatal(err)
	}
	d.pushGroup(t.Context())
	if len(*s) != 2 {
		t.Fatal("应同时向新旧帮手下发名单")
	}
	for _, q := range *s {
		i := d.node.peers[map[string]string{"sa": "HLPA", "sb": "HLPB"}[q.SID]].Info
		i.GroupVer = q.Ver
		if q.SID == "sa" {
			if q.Mesh || len(q.Helpers) > 0 || q.Grant != "" {
				t.Fatal("旧帮手只能收到关闭名单")
			}
			i.GroupSum = legacyClosedSum()
		} else {
			i.GroupSum = groupSum(q.Helpers, q.Mesh, q.Grant, "HLPB")
			if !q.Mesh || inList(q.Helpers, "HLPA") {
				t.Errorf("新版开启名单不能包含旧帮手")
			}
		}
	}
	st := d.cfg.snapshot()
	if !d.needsUpgrade(st, p) || d.groupPending(st, readBindings()) != 0 {
		t.Error("旧版确认关闭后仍要提示升级才能开启互派")
	}
}

func TestReviewLegacyRestart(t *testing.T) {
	d, s := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "sa"})
	i := d.node.peers["HLPA"].Info
	i.GrantProto = false
	i.GroupSum = ""
	for range 10 {
		d.reconcileHelpers(t.Context(), d.cfg.snapshot())
		i.GroupVer = (*s)[len(*s)-1].Ver
		cfg, err := loadConfig()
		if err != nil {
			t.Fatal(err)
		}
		n := newDaemon(cfg, d.node, NewJobRunner(cfg))
		n.fakePost = d.fakePost
		d = n
	}
	if len(*s) != 10 || d.groupPending(d.cfg.snapshot(), readBindings()) != 1 {
		t.Fatal("无摘要必须同版补发并继续提示尚未核实")
	}
	if i.GroupVer != 8 {
		t.Fatalf("ver=%d", i.GroupVer)
	}
}

func TestMeshCapabilityBoundToSID(t *testing.T) {
	d, _ := meshMain13(t, true, TrustedDevice{ID: "HLPA", SID: "sa"}, TrustedDevice{ID: "HLPB", SID: "sb"})
	d.cfg.Schema = configSchema
	p := d.node.peers["HLPA"]
	p.Info.GrantProto = false
	d.rememberMeshPeers(d.node.Peers())
	st, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	if !d.needsUpgrade(st.snapshot(), &PeerView{ID: "HLPA"}) || inList(groupFor(st.snapshot()), "HLPA") || !inList(groupFor(st.snapshot()), "HLPB") {
		t.Fatal("重启后应保留已核实的能力和升级提醒")
	}
	st.Helpers[1].SID = "new"
	if inList(groupFor(st.snapshot()), "HLPB") {
		t.Fatal("换绑不得继承旧协议能力")
	}
	p.Info.GrantProto = true
	d.rememberMeshPeers(d.node.Peers())
	if n := d.cfg.snapshot(); n.GroupVer <= st.GroupVer || !inList(groupFor(n), "HLPA") || d.needsUpgrade(n, p) {
		t.Fatal("已核实升级后需用更高版本恢复互派名单")
	}
}

func TestMeshDowngradeExcludesFormerMember(t *testing.T) {
	d, sent := meshMain13(t, true, TrustedDevice{ID: "HLPA", SID: "sa"}, TrustedDevice{ID: "HLPB", SID: "sb"})
	d.rememberMeshPeers(d.node.Peers())
	d.node.peers["HLPA"].Info.GrantProto = false
	d.reconcileHelpers(t.Context(), d.cfg.snapshot())
	if len(*sent) != 2 {
		t.Fatal("旧帮手和同伴都应收到更新")
	}
	for _, q := range *sent {
		if q.Ver <= 7 || inList(q.Helpers, "HLPA") || q.Mesh != (q.SID == "sb") {
			t.Fatal("降级后需同步移除该成员并单独向它发送关闭名单")
		}
	}
}
