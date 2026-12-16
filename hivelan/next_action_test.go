package main

import (
	"strings"
	"testing"
)

func TestHomeAction(t *testing.T) {
	a := Computer{ID: "HLPA", Name: "工人机 A", Member: true, Online: true, Info: readyPeer("A")}
	b := Computer{ID: "HLPB", Name: "工人机 B", Member: true, Online: true, Info: readyPeer("B")}
	off := a
	off.Online, off.Info = false, nil
	old := off
	old.NeedsUpgrade = true
	paused, refused, full, login := a, a, a, a
	paused.Info, refused.Info, full.Info, login.Info = readyPeer("A"), readyPeer("A"), readyPeer("A"), readyPeer("A")
	paused.Info.Paused = true
	refused.Info.TrustsYou = false
	full.Info.Running = full.Info.MaxJobs
	login.Info.Agents[0].LoggedIn = "no"
	verify := b
	verify.Bind, verify.Member = "verify", false
	revoked, unknown := verify, verify
	revoked.Bind, unknown.Bind = "revoked", "unknown"
	passed := &PairRecord{PairedID: a.ID, TestPassed: true}
	hidden := &PairRecord{PairedID: a.ID, PairedName: a.Name, Hidden: true}
	for _, tc := range []struct {
		name                       string
		cs                         []Computer
		pair                       *PairRecord
		pending                    []string
		kind, button, target, hint string
	}{
		{"首次", nil, nil, nil, "start", "添加第一台帮手电脑", "", "另一台电脑"},
		{"正常", []Computer{a}, nil, nil, "dispatch", "派一个活", "", "可以接活"},
		{"唯一帮手离线", []Computer{off}, nil, nil, "offline", "打开帮手电脑，等待连接", a.ID, "暂时不在线"},
		{"唯一帮手暂停", []Computer{paused}, nil, nil, "paused", "重新检查", a.ID, "暂停接活"},
		{"收起引导不挡其他帮手", []Computer{login, b}, hidden, nil, "dispatch", "派一个活", "", "可以接活"},
		{"引导收起", []Computer{login}, hidden, nil, "resume", "继续设置", a.ID, "还没设置完"},
		{"旧版离线不挡其他帮手", []Computer{old, b}, passed, nil, "dispatch", "派一个活", "", "可以接活"},
		{"多个待确认优先于重连", []Computer{verify}, nil, []string{"web-first", "web-next"}, "confirm", "帮我确认", "web-first", "避免重复派活"},
		{"试跑成功后拒绝", []Computer{refused}, passed, nil, "checkPair", "重新检查", a.ID, "已暂停派活"},
		{"试跑成功后暂停", []Computer{paused}, passed, nil, "paused", "重新检查", a.ID, "暂停接活"},
		{"试跑成功后离线", []Computer{off}, passed, nil, "offline", "打开帮手电脑，等待连接", a.ID, "暂时不在线"},
		{"重连不挡派活", []Computer{a, verify}, nil, nil, "dispatch", "派一个活", "", "可以接活"},
		{"旧绑定已撤销", []Computer{revoked}, passed, nil, "reconnect", "重新连接工人机 B", b.ID, "需要重新连接"},
		{"无法核对配对", []Computer{unknown}, passed, nil, "checkPair", "重新检查", b.ID, "暂时核对不了"},
		{"没有空位", []Computer{full}, nil, nil, "checkPair", "重新检查", a.ID, "正忙"},
		{"没有可自动选的 AI", []Computer{login}, nil, nil, "recheck", "重新检测", a.ID, "登录"},
		{"通过且可用", []Computer{a}, passed, nil, "done", "复制派活说法", a.ID, "已加入蜂巢"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			st := ConfigData{Role: "main", Pair: tc.pair}
			for _, c := range tc.cs {
				st.Helpers = append(st.Helpers, TrustedDevice{ID: c.ID, Name: c.Name})
			}
			got := homeAction(st, NetStatus{State: "running"}, tc.cs, tc.pending, false, "", false)
			if got.Kind != tc.kind || got.Target != tc.target || got.Button != tc.button || !strings.Contains(got.Title, tc.hint) {
				t.Fatalf("%+v", got)
			}
		})
	}
}

func TestStatusNextAction(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	t.Setenv("HOME", dir)
	t.Setenv("PATH", dir)
	cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "HLPA", Name: "工人机 A", SID: "demo"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.node.state = "running"
	if got := d.statusView()["next_action"].(nextAction); got.Kind != "offline" || got.Target != "HLPA" {
		t.Fatalf("%+v", got)
	}
}
