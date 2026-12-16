package main

import (
	"os"
	"strings"
	"testing"
	"time"
)

// 第十三轮审查的旧版断点：只撤了候选就退出，旧绑定不能趁后台尚未清理接活。
func TestUnpairCut(t *testing.T) {
	d := replacementHelper(t)
	i := d.cfg.snapshot().Invite
	if err := recordUnpaired(i.MainID, i.SID); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	if d.cfg.canAcceptFrom("MAIN") || d.cfg.snapshot().Unpairing != manualUnpair {
		t.Fatal("后台清理前旧配对仍有效")
	}
	d.helperTick()
	if d.cfg.canAcceptFrom("MAIN") || !unpairedBefore("MAIN", "aaaaaaaa") || d.cfg.snapshot().MainID != "" {
		t.Fatal("候选撤销后没有补办旧配对的解除")
	}
}

// 让真实解除路径跑完，再把记录截到每个同步点，恢复解除前的设置。
func TestUnpairIntentRestart(t *testing.T) {
	for _, reason := range []string{manualUnpair, autoUnpair} {
		t.Run(reason, func(t *testing.T) {
			d := replacementHelper(t)
			backup := d.cfg.snapshot()
			if err := d.unpairIf(func(*ConfigData) bool { return true }, reason); err != nil {
				t.Fatal(err)
			}
			b, err := os.ReadFile(revokedPath())
			if err != nil {
				t.Fatal(err)
			}
			lines := strings.SplitAfter(string(b), "\n")
			want := 2
			if reason == manualUnpair {
				want++
			}
			if len(lines) != want+1 || !strings.HasPrefix(lines[0], "leave ") || strings.Contains(string(b), backup.Invite.Secret) {
				t.Fatal("必须先完整记录解除意图，再记逐项撤销，不能写邀请密钥")
			}
			for cut := 1; cut <= want; cut++ {
				if err := os.WriteFile(revokedPath(), []byte(strings.Join(lines[:cut], "")), 0600); err != nil {
					t.Fatal(err)
				}
				if err := saveData(&backup); err != nil {
					t.Fatal(err)
				}
				d = reloadHelper(t)
				if d.cfg.canAcceptFrom("MAIN") || d.cfg.isMainOf("MAIN") || unpairedBefore("MAIN", "bbbbbbbb") != (reason == manualUnpair) {
					t.Fatalf("断点 %d 意图没有立即生效", cut)
				}
				d.helperTick()
				st := reloadHelper(t).cfg.snapshot()
				if st.Unpairing != "" || st.MainID != "" || awaitingInvite(st) != (reason == autoUnpair) {
					t.Fatalf("断点 %d 重启后没有按原意完成", cut)
				}
				if got, err := os.ReadFile(revokedPath()); err != nil || string(got) != string(b) {
					t.Fatalf("断点 %d 未完整补齐逐项记录", cut)
				}
			}
		})
	}
}

// 旧版断点遇到记录暂不可读，过期邀请也是判断解除意图的证据。
func TestUnpairCutUnreadable(t *testing.T) {
	d := replacementHelper(t)
	if err := d.cfg.update(func(c *ConfigData) error {
		c.Invite.Expires = c.Invite.Expires.Add(-2 * time.Hour)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(revokedPath(), 0700); err != nil {
		t.Fatal(err)
	}
	d = reloadHelper(t)
	d.helperTick()
	if d.cfg.snapshot().Invite == nil || d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("记录读不了时必须停权并保留候选")
	}
	if err := os.Remove(revokedPath()); err != nil {
		t.Fatal(err)
	}
	if err := recordUnpaired("MAIN", "bbbbbbbb"); err != nil {
		t.Fatal(err)
	}
	if d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("恢复可读到后台重试之间不能短暂放行")
	}
	d.helperTick()
	if d.cfg.snapshot().MainID != "" || !unpairedBefore("MAIN", "aaaaaaaa") {
		t.Fatal("有候选撤销证据必须完成手动解除")
	}
}
