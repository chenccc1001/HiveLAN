package main

import (
	"strings"
	"testing"
)

func TestUnpairRejectsChangedInvite(t *testing.T) {
	for _, sid := range []string{"", "aaaaaaaa"} {
		t.Run("old-"+sid, func(t *testing.T) {
			d := replacementHelper(t)
			path := "/api/unpair"
			if sid == "" {
				path += "/legacy"
				if err := d.cfg.update(func(c *ConfigData) error { c.BoundSID = ""; return nil }); err != nil {
					t.Fatal(err)
				}
			}
			seen := strings.Replace(currentBinding, "aaaaaaaa", sid, 1)
			for _, body := range []string{
				`{"main_id":"MAIN","sid":"` + sid + `"}`,
				strings.Replace(seen, "bbbbbbbb", "cccccccc", 1),
				strings.Replace(seen, `"invite_main_id":"MAIN"`, `"invite_main_id":"OTHER"`, 1),
			} {
				if w := postBinding(d, path, body); w.Code != 409 {
					t.Fatalf("旧页清理应要求刷新，得到 %d", w.Code)
				}
				if st := reloadHelper(t).cfg.snapshot(); !awaitingInvite(st) || st.MainID != "MAIN" || st.BoundSID != sid {
					t.Fatal("旧页清理误撤销当前配对或新邀请")
				}
			}
			if w := postBinding(d, path, seen); w.Code != 200 {
				t.Fatalf("同时核对配对和邀请后应能解除，得到 %d", w.Code)
			}
		})
	}
}

func TestReconnectOnlyInvitesTarget(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Role: "main", Schema: configSchema, Helpers: []TrustedDevice{{ID: "HLPA", SID: "old"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.node.selfID = "MAIN"
	d.lanOnce.Do(func() {}) // 不启动局域网监听
	const path = "/api/pair/new"
	if w := postBinding(d, path, `{"target_id":"MISSING"}`); w.Code != 409 {
		t.Fatal("目标已不在名单，不能发出通用邀请")
	}
	if w := postBinding(d, path, `{"target_id":"HLPA"}`); w.Code != 200 {
		t.Fatalf("定向邀请失败，得到 %d", w.Code)
	}
	if w := postBinding(d, path, `{}`); w.Code != 409 {
		t.Fatal("另一页通用邀请不应复用定向邀请")
	}
	st, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	rec := st.snapshot().Pair
	if rec == nil || rec.TargetID != "HLPA" || rec.CandidateID != "" {
		t.Fatal("应持久保存目标，但目标还未证明自己")
	}
	hello := 0
	d.fakePost = func(path string, _ any) error {
		if path == "/peer/pair/hello" {
			hello++
		}
		return nil
	}
	d.node.peers = map[string]*PeerView{"HLPB": {ID: "HLPB", Online: true, Info: &Info{Awaiting: true, PairSID: rec.SID}}}
	d.pairTick(t.Context())
	if hello != 0 {
		t.Fatal("误把别的电脑当成重连目标")
	}
	d.node.peers["HLPA"] = &PeerView{ID: "HLPA", Online: true, Info: &Info{YourHelper: true, BoundSID: "old", Awaiting: true, PairSID: rec.SID}}
	d.pairTick(t.Context())
	if hello != 1 {
		t.Fatal("重连目标仍需握手")
	}
	if w := postBinding(d, path, `{"sid":"`+rec.SID+`"}`); w.Code != 200 || cfg.snapshot().Pair.TargetID != "" {
		t.Fatal("普通添加应生成通用邀请")
	}
	if w := postBinding(d, path, `{"target_id":"HLPA"}`); w.Code != 409 {
		t.Fatal("定向重连不能复用其他页面的通用邀请")
	}
}
