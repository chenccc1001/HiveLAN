package main

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"
)

// 网页测试与截图只提供设备和引导进度。和真实 /api/status 一样交给 Go 选择下一步。
func TestHomeFixtures(t *testing.T) {
	raw := os.Getenv("HIVELAN_HOME_SCENES")
	if raw == "" {
		return
	}
	var scenes map[string]struct {
		Status struct {
			statusResp
			Unconfirmed []string
		}
		Pair struct {
			Active, Hidden, Expired bool
			Paired                  struct{ ID, Name string }
			Test                    struct{ Status string }
		}
	}
	if err := json.Unmarshal([]byte(raw), &scenes); err != nil {
		t.Fatal(err)
	}
	out := map[string]any{}
	for key, d := range scenes {
		s, p := d.Status, d.Pair
		st := ConfigData{Role: s.Role, Helpers: s.Helpers, MainID: s.MainID, Paused: s.Paused, PairPending: s.PairPending}
		if p.Active {
			st.Pair = &PairRecord{PairedID: p.Paired.ID, PairedName: p.Paired.Name, Hidden: p.Hidden, TestPassed: p.Test.Status == "ok", Expires: time.Now().Add(time.Hour)}
		}
		for i := range s.Computers {
			s.Computers[i].Capability = s.Computers[i].capability()
		}
		out[key] = map[string]any{"computers": s.Computers, "next_action": homeAction(st, s.Net, s.Computers, s.Unconfirmed, p.Expired, s.Bind, s.Awaiting)}
	}
	b, err := json.Marshal(out)
	if err != nil {
		t.Fatal(err)
	}
	fmt.Println("HOME_JSON", string(b))
}

func TestHomeCapability(t *testing.T) {
	c := Computer{ID: "A", Name: "hive-a", Info: readyPeer("A"), Member: true, Online: true}
	st := ConfigData{Role: "main", Pair: &PairRecord{PairedID: c.ID, TestPassed: true}}
	check := func(mode, kind, reason string) {
		t.Helper()
		cs := []Computer{c}
		a := homeAction(st, NetStatus{State: "running"}, cs, nil, false, "", false)
		cap := c.capability()
		if a.Kind != kind || cap.Mode != mode || !strings.Contains(cap.Reason, reason) {
			t.Fatal(a, cap)
		}
		for _, rid := range []string{"", "web-demo"} {
			if _, _, err := pick(cs, &DispatchRequest{JobRequest: JobRequest{RequestID: rid}}); err == nil || !strings.Contains(err.Error(), reason) {
				t.Fatal(err)
			}
		}
	}
	c.Info.GrantProto = true
	c.Info.RequestGeneration = ""
	check("unavailable", "upgrade", "升级")
	c.Info.RequestGeneration = "demo"
	c.Info.RecordsReady = new(bool)
	check("unavailable", "checkPair", "任务记录异常")
	*c.Info.RecordsReady = true
	c.Info.Agents[0].Name = "antigravity"
	check("explicit", "dispatch", "antigravity")
	if _, a, err := pick([]Computer{c}, &DispatchRequest{Computer: "A", JobRequest: JobRequest{Agent: "antigravity"}}); err != nil || a != "antigravity" {
		t.Fatal(a, err)
	}
}

func TestHomeLoginBeforeConfirmOrInvite(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	n := NetStatus{State: "needs_login", AuthURL: "demo"}
	st := ConfigData{Role: "main"}
	if a := homeAction(st, n, nil, []string{"web-demo"}, false, "", false); a.Kind != "network" {
		t.Fatal(a)
	}
	st = ConfigData{Role: "helper", MainID: "MAIN", Invite: &Invite{MainID: "MAIN", SID: randHex(4), Secret: randHex(16), Expires: time.Now().Add(pairValidFor)}}
	if !relayInviteLogin(st, n) || homeAction(st, n, nil, nil, false, "verify", true).Kind != "network" {
		t.Fatal("新邀请应转发登录链接")
	}
	s := statusResp{Role: "helper", MainID: "MAIN", Bind: "verify", Awaiting: true, Net: n}
	if !strings.Contains(s.localBindingNotice(), "登录") {
		t.Fatal(s.localBindingNotice())
	}
	s.Net.State = "running"
	if !strings.Contains(s.localBindingNotice(), "新邀请") {
		t.Fatal(s.localBindingNotice())
	}
}

func TestHomeOtherInstall(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Role: "main"})
	d := historyDaemon(cfg)
	id := issued(t, d, "web")
	if err := d.rememberSent(id, sentRec{Install: d.installID, Computer: "A", Sum: "demo", At: time.Now()}); err != nil {
		t.Fatal(err)
	}
	if len(d.unconfirmed()) != 1 {
		t.Fatal("当前安装提醒丢失")
	}
	if err := os.Remove(stateDir() + "/install_id"); err != nil {
		t.Fatal(err)
	}
	fresh := historyDaemon(cfg)
	if len(fresh.unconfirmed()) != 0 || fresh.webPending["demo"] != "" {
		t.Fatal("旧安装占用新安装确认入口")
	}
}
