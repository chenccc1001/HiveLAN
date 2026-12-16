package main

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

func TestJournalInitRecovery(t *testing.T) {
	for _, stage := range []string{"仅见证", "已写日志", "已写摘要"} {
		t.Run(stage, func(t *testing.T) {
			dir := t.TempDir()
			l := requestLog{path: filepath.Join(dir, "requests.log"), head: filepath.Join(dir, "requests.head")}
			gen := randHex(16)
			b := fmt.Appendf(nil, "v2 true false %s\n", gen)
			if err := l.prepare(logWrite{"", logDigest(b), true, b}); err != nil {
				t.Fatal(err)
			}
			if stage != "仅见证" {
				if err := publishLogFile(l.path, b); err != nil {
					t.Fatal(err)
				}
			}
			if stage == "已写摘要" {
				if err := publishLogFile(l.head, []byte(logDigest(b))); err != nil {
					t.Fatal(err)
				}
			}
			for range 2 {
				if err := l.open(l.path, l.head, false, nil, nil); err != nil || l.generation != gen || !l.complete || l.check() != nil {
					t.Fatalf("初始化恢复失败 %v", err)
				}
			}
		})
	}
}

func TestReviewHeadCrash(t *testing.T) {
	for _, cut := range []string{"待写", "半行", "未更新摘要", "未清理事务", "裸追加", "不符的尾部"} {
		t.Run(cut, func(t *testing.T) {
			dir := t.TempDir()
			path, head := filepath.Join(dir, "dispatch.log"), filepath.Join(dir, "dispatch.head")
			var l requestLog
			if err := l.open(path, head, true, nil, nil); err != nil {
				t.Fatal(err)
			}
			b, err := l.read()
			if err != nil {
				t.Fatal(err)
			}
			line := []byte(`{"id":"web-old","computer":"local"}` + "\n")
			w := logWrite{l.digest, logDigest(append(b, line...)), false, line}
			if cut != "裸追加" {
				if err := l.prepare(w); err != nil {
					t.Fatal(err)
				}
			}
			tail := line
			switch cut {
			case "待写":
				tail = nil
			case "半行":
				tail = line[:5]
			case "不符的尾部":
				tail = []byte("[]\n")
			case "未清理事务":
				if err := publishLogFile(head, []byte(w.After)); err != nil {
					t.Fatal(err)
				}
			}
			f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0600)
			if err != nil {
				t.Fatal(err)
			}
			if _, err = f.Write(tail); err != nil {
				t.Fatal(err)
			}
			if err = f.Sync(); err != nil {
				t.Fatal(err)
			}
			if err = f.Close(); err != nil {
				t.Fatal(err)
			}
			for range 2 {
				var next requestLog
				var replayed string
				err = next.open(path, head, false, nil, func(b []byte) error { replayed += string(b) + "\n"; return nil })
				if cut == "裸追加" || cut == "不符的尾部" {
					if err == nil || next.check() == nil {
						t.Fatal("无可靠事务，不能续写")
					}
				} else if err != nil || replayed != string(line) || next.generation != l.generation || next.check() != nil {
					t.Fatalf("未恢复唯一一条记录 %q %v", replayed, err)
				}
			}
		})
	}
}

func TestJournalLegacyAndWitness(t *testing.T) {
	dir := t.TempDir()
	path, head := filepath.Join(dir, "dispatch.log"), filepath.Join(dir, "dispatch.head")
	legacy := []byte("v1 true\n")
	for p, b := range map[string][]byte{path: legacy, head: []byte(logDigest(legacy))} {
		if err := os.WriteFile(p, b, 0600); err != nil {
			t.Fatal(err)
		}
	}
	var l requestLog
	for range 2 {
		if err := l.open(path, head, true, nil, nil); err != nil || !l.legacy || l.complete {
			t.Fatalf("旧账不能证明完整 %v", err)
		}
	}
	b, err := l.read()
	if err != nil {
		t.Fatal(err)
	}
	if err := l.add("new"); err != nil {
		t.Fatal(err)
	}
	for p, data := range map[string][]byte{path: b, head: []byte(logDigest(b))} {
		if err := os.WriteFile(p, data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	if l.open(path, head, true, nil, nil) == nil {
		t.Fatal("日志和摘要一起回滚仍须暂停")
	}
	if err := os.Remove(head + ".proof"); err != nil {
		t.Fatal(err)
	}
	if l.open(path, head, true, nil, nil) == nil {
		t.Fatal("丢失见证不能当成旧版本升级")
	}
}
