package main

import (
	"encoding/json"
	"os"
	"testing"
	"time"
)

// 模拟检查登录期间发生解除，撤销保存失败，旧编号还在。不能启动、复用或返回验证码。
func TestLoginDuringUnpair(t *testing.T) {
	for _, stage := range []string{"status", "code"} {
		t.Run(stage, func(t *testing.T) {
			r, c := setupRunner(t, `
stage=code
[ "$2" = status ] && stage=status
if [ "$stage" = `+stage+` ]; then
  touch "$0.started"
  while [ ! -f "$0.release" ]; do sleep .02; done
fi
if [ "$stage" = status ]; then echo "not logged in"; exit 1; fi
touch "$0.launched"
echo "`+codexAuthPrefix+`demo DEMO-TEST"
exec sleep 8`)
			d := newDaemon(c, NewNode(c), r)
			defer d.stopLogin()
			bin := findBin("codex")
			done := make(chan int, 1)
			go func() {
				code, _ := callAs(d.peerAgentLogin, Caller{ID: "A"}, `{"agent":"codex","sid":"s1"}`)
				done <- code
			}()
			for end := time.Now().Add(4 * time.Second); !fileExists(bin + ".started"); time.Sleep(10 * time.Millisecond) {
				if time.Now().After(end) {
					t.Fatal("未进入登录流程")
				}
			}
			// 用相同的配对编号模拟解除保存失败后还留在内存里的状态。
			c.mu.Lock()
			c.Unpairing = manualUnpair
			c.mu.Unlock()
			if err := os.WriteFile(bin+".release", nil, 0600); err != nil {
				t.Fatal(err)
			}
			if <-done == 200 || stage == "status" && fileExists(bin+".launched") {
				t.Fatal("解除中仍启动或返回验证码")
			}
		})
	}
}

func TestLoginRenewalKeepsDeadline(t *testing.T) {
	r, c := setupRunner(t, `
if [ -f "$0.used" ]; then code=DEMO-NEXT; else code=DEMO-TEST; fi
touch "$0.used"
echo "`+codexAuthPrefix+`demo $code"
exec sleep 8`)
	d := newDaemon(c, NewNode(c), r)
	defer d.stopLogin()
	bin := findBin("codex")
	q := loginRequest{SID: "s1", Agent: "codex"}
	if _, err := d.deviceLogin(bin, "A", q); err != nil {
		t.Fatal(err)
	}
	// 只剩最后一分钟，普通重试不能续期。
	d.login.expires = time.Now().Add(time.Minute)
	old, err := d.deviceLogin(bin, "A", q)
	if err != nil || old.Code != "DEMO-TEST" || old.Expires != d.login.expires {
		t.Fatal("复用改变了验证码或有效期", err)
	}
	q.Renew = true
	fresh, err := d.deviceLogin(bin, "A", q)
	if err != nil || fresh.Code == old.Code || !fresh.Expires.After(old.Expires) {
		t.Fatal("重新授权仍给旧码或旧期限", err)
	}
	c.mu.Lock()
	c.Unpairing = manualUnpair
	c.mu.Unlock()
	q.Renew = false
	if out, err := d.deviceLogin(bin, "A", q); err == nil || out.Code != "" {
		t.Fatal("解除中复用了验证码")
	}
}

func TestLoginRelayRenewal(t *testing.T) {
	d, _ := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "sa"})
	d.token = randHex(24)
	d.cfg.Pair = &PairRecord{PairedID: "HLPA", SID: "sa"}
	d.relay = &relayLogin{PairedID: "HLPA", SID: "sa", Agent: "codex", loginReply: loginReply{Expires: time.Now().Add(time.Minute)}}
	if d.pairView(t.Context())["login"] == nil {
		t.Fatal("过早隐藏验证码")
	}
	d.relay.Expires = time.Now().Add(-time.Minute)
	if d.pairView(t.Context())["login"] != nil {
		t.Fatal("仍在展示已过期的验证码")
	}
	d.relay.Expires = time.Now().Add(time.Minute)
	renewed := false
	d.fakePost = func(path string, in any) error {
		b, _ := json.Marshal(in)
		var q loginRequest
		if json.Unmarshal(b, &q) == nil && path == "/peer/agent-login" {
			renewed = q.Renew
		}
		return nil
	}
	postBinding(d, "/api/pair/agent-login", `{"agent":"codex","sid":"sa"}`)
	if !renewed || d.relay != nil {
		t.Fatal("重新授权没有作废旧码")
	}
}
