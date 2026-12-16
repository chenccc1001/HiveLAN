package main

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestLoadCustomAgents(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	if err := os.WriteFile(configPath(), []byte(`{"agents":["claude"]}`), 0600); err != nil {
		t.Fatal(err)
	}
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(cfg.Agents, []string{"claude"}) || !slices.Equal(allAgents, []string{"codex", "claude", "antigravity"}) {
		t.Fatalf("允许名单 %v 影响了全局列表 %v", cfg.Agents, allAgents)
	}
}

func TestPickOnlyConfirmedAgents(t *testing.T) {
	i := readyPeer("a")
	i.Agents[0].LoggedIn = "unknown"
	i.Agents = append(i.Agents, AgentInfo{Name: "antigravity", Allowed: true, Installed: true, LoggedIn: "yes"})
	cs := []Computer{{ID: "a", Name: "hivelan-a", Online: true, Member: true, Info: i}}
	for _, a := range []string{"", "auto", "codex"} {
		if _, _, err := pick(cs, &DispatchRequest{JobRequest: JobRequest{Agent: a}}); err == nil {
			t.Fatalf("不该自动选中 %q", a)
		}
	}
	if _, a, err := pick(cs, &DispatchRequest{JobRequest: JobRequest{Agent: "antigravity"}}); err != nil || a != "antigravity" {
		t.Fatalf("明确指定应可用：%s %v", a, err)
	}
	if _, _, err := pick(cs, &DispatchRequest{Computer: "a", JobRequest: JobRequest{Agent: "codex"}}); err != nil {
		t.Fatalf("手动试跑应可用：%v", err)
	}
	cs[0].Self = true
	if _, _, err := pick(cs, &DispatchRequest{AllowLocalFallback: true, JobRequest: JobRequest{Agent: "codex"}}); err == nil {
		t.Fatal("本机兜底也要确认登录")
	}
}

func TestAgyReviewResults(t *testing.T) {
	const good = `{"event":"result","result":{"status":"SUCCESS","response":"` + pairAnswer + `","denied_actions":[{"display_name":"PRIVATE"}]}}`
	for _, tc := range []struct {
		name, events string
		ok           bool
	}{
		{"回答正确但操作被跳过", good, true},
		{"空回答", good + "\n" + `{"event":"result","result":{"status":"SUCCESS","response":" "}}`, false},
		{"最后一行被截断", good + "\n" + `{"event":"result",`, false},
		{"缺少结果", `{"event":"tool","result":"PRIVATE"}`, false},
		{"状态异常", `{"event":"result","result":{"status":"ERROR","response":"PRIVATE","error":"PRIVATE"}}`, false},
		{"缺少状态", good + "\n" + `{"event":"result","result":{"response":"PRIVATE"}}`, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			r, cfg := setupRunner(t, "exit 1")
			cfg.Agents = []string{"antigravity"}
			script := "#!/bin/sh\n" + `case "$*" in *"--mode plan --sandbox"*) ;; *) exit 2;; esac
cat >/dev/null
echo PRIVATE >&2
cat <<'END'
` + tc.events + "\nEND\n"
			if err := os.WriteFile(filepath.Join(filepath.Dir(findBin("codex")), "agy"), []byte(script), 0755); err != nil {
				t.Fatal(err)
			}
			info := readyInfo("a")
			info.Agents[0].Name = "antigravity"
			j, err := r.Submit(JobRequest{Agent: "antigravity", Mode: "review", Prompt: "试跑"}, Caller{ID: "a"}, *info)
			if err != nil {
				t.Fatal(err)
			}
			waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
			j, _ = r.Get(j.ID, "", true)
			if j.ExitCode != 0 || strings.Contains(formatJob(j)+j.Error+j.Warning+j.Result+j.LogTail, "PRIVATE") || j.LogTail != "" {
				t.Fatalf("执行失败或返回了原始内容：%+v", j)
			}
			if tc.ok {
				if testVerdict(j) != "ok" || j.Warning == "" || !strings.Contains(formatJob(j), j.Warning) {
					t.Fatalf("判题或警告异常：%+v", j)
				}
			} else if j.Status != "failed" || j.Error == "" || j.Result != "" || j.Warning != "" {
				t.Fatalf("应明确失败：%+v", j)
			}
		})
	}
}

func TestSubmitProjectAndCapacity(t *testing.T) {
	r, cfg := setupRunner(t, "sleep 30")
	d := t.TempDir()
	alias := filepath.Join(t.TempDir(), "alias")
	if err := os.Symlink(d, alias); err != nil {
		t.Fatal(err)
	}
	cfg.Projects = map[string]string{"a": d, "b": alias}
	info := *readyInfo("a")
	info.MaxJobs = 100
	submit := func(project, mode string) (Job, error) {
		return r.Submit(JobRequest{Agent: "codex", Project: project, Prompt: "试跑", Mode: mode}, Caller{ID: "a"}, info)
	}
	first, err := submit("a", "task")
	if err != nil {
		t.Fatal(err)
	}
	defer func() {
		for _, j := range r.List("", 100) {
			r.Cancel(j.ID)
			waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
		}
	}()
	if _, err := submit("b", "task"); err == nil || err.Error() != "这个项目已经有一个活在改，等它做完再派" {
		t.Fatalf("软链接应识别为同一项目：%v", err)
	}
	var wg sync.WaitGroup
	for range 12 {
		wg.Go(func() {
			if _, err := submit("b", "review"); err != nil && !strings.Contains(err.Error(), "正忙") {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if r.Running() != 2 || len(r.List("", 100)) != 2 {
		t.Fatal("只能再接一个评审")
	}
	r.Cancel(first.ID)
	waitFor(t, r, first.ID, func(j Job) bool { return !j.active() })
	deadline := time.Now().Add(time.Second)
	for r.Running() > 1 && time.Now().Before(deadline) {
		time.Sleep(time.Millisecond)
	}
	if _, err := submit("b", "task"); err != nil {
		t.Fatalf("写入结束后应允许再派：%v", err)
	}
}

func TestAgyResultBounds(t *testing.T) {
	path := filepath.Join(t.TempDir(), "x.out")
	if err := os.WriteFile(path, []byte(strings.Repeat("x", 4<<20)), 0600); err != nil {
		t.Fatal(err)
	}
	if a, w, e := agyResult(context.Background(), path); a != "" || w != "" || e == "" {
		t.Fatal("超过单行限制应停止解析")
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, _, e := agyResult(ctx, path); !strings.Contains(e, "没来得及") {
		t.Fatal(e)
	}
}

func TestAgySkippedDiagnostic(t *testing.T) {
	if !agySkipped("Warning: skipped tool requiring approval") || agySkipped("login succeeded") {
		t.Fatal("应识别操作被跳过的提示")
	}
}

func TestProcessSupervisionAfterDeadline(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	cleanup, expire := context.WithCancel(context.Background())
	defer expire()
	started := make(chan struct{})
	pending, err := runPG(ctx, cleanup, exec.Command("/bin/sleep", "30"), func(int) { close(started); expire() })
	if err != errStuck || pending == nil {
		t.Fatalf("截止后应保留监管：%v", err)
	}
	<-started
	select {
	case <-pending:
		t.Fatal("进程还没退出就结束了监管")
	default:
	}
	cancel()
	select {
	case <-pending:
	case <-time.After(8 * time.Second):
		t.Fatal("没能确认退出")
	}
}
