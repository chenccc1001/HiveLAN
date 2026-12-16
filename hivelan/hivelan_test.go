package main

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"
)

func readyInfo(name string) *Info {
	return &Info{Name: name, CPUs: 8, MaxJobs: 2, TrustsYou: true,
		Agents: []AgentInfo{{Name: "codex", Installed: true, LoggedIn: "yes", Allowed: true}, {Name: "claude", Installed: false, Allowed: true}}}
}

func TestPickAutoNeverFallsBackToSelfSilently(t *testing.T) {
	cs := []Computer{
		{ID: "self", Name: "hivelan-main", Self: true, Online: true, Info: readyInfo("hivelan-main")},
		{ID: "n1", Name: "hivelan-old", Online: false},
	}
	if _, _, err := pick(cs, &DispatchRequest{Computer: "auto"}); err == nil {
		t.Fatal("别的电脑都不在线时，auto 不应该选本机")
	}
	c, _, err := pick(cs, &DispatchRequest{Computer: "auto", AllowLocalFallback: true})
	if err != nil || !c.Self {
		t.Fatalf("明确允许兜底时应选本机，得到 %v %v", c.Name, err)
	}
	c, _, err = pick(cs, &DispatchRequest{Computer: "local"})
	if err != nil || !c.Self {
		t.Fatalf("local 应选本机：%v", err)
	}
}

func TestPickPrefersIdleAndSkipsUntrusted(t *testing.T) {
	busy, idle, untrusted := readyInfo("a"), readyInfo("b"), readyInfo("c")
	busy.Load1 = 7
	untrusted.TrustsYou = false
	cs := []Computer{
		{ID: "self", Name: "hivelan-main", Self: true, Online: true, Info: readyInfo("main")},
		{ID: "a", Name: "hivelan-a", Online: true, Info: busy},
		{ID: "b", Name: "hivelan-b", Online: true, Info: idle},
		{ID: "c", Name: "hivelan-c", Online: true, Info: untrusted},
	}
	c, agent, err := pick(cs, &DispatchRequest{Computer: "auto"})
	if err != nil || c.ID != "b" || agent != "codex" {
		t.Fatalf("应选最闲的 b/codex，得到 %s/%s %v", c.ID, agent, err)
	}
	if _, _, err := pick(cs, &DispatchRequest{Computer: "c"}); err == nil || strings.Count(err.Error(), "允许") != 1 {
		t.Fatalf("没被允许的电脑应该只报一次原因，得到 %v", err)
	}
	if _, _, err := pick(cs, &DispatchRequest{Computer: "b", JobRequest: JobRequest{Agent: "claude"}}); err == nil {
		t.Fatal("b 没装 claude，应该报错")
	}
}

func TestPickAmbiguousNames(t *testing.T) {
	cs := []Computer{
		{ID: "x1", Name: "hivelan-mac-x1", Online: true, Info: readyInfo("m")},
		{ID: "x2", Name: "hivelan-mac-x2", Online: true, Info: readyInfo("m")},
	}
	if c, _, err := pick(cs, &DispatchRequest{Computer: "mac-x2"}); err != nil || c.ID != "x2" {
		t.Fatalf("带编号的名字应能区分：%v", err)
	}
	peers := []*PeerView{{ID: "x1", Name: "hivelan-mac"}, {ID: "x2", Name: "hivelan-mac"}}
	if _, err := findPeerIn(peers, "mac"); err == nil {
		t.Fatal("重名时应报歧义")
	}
	if p, err := findPeerIn(peers, "x2"); err != nil || p.ID != "x2" {
		t.Fatal("按编号应能找到")
	}
}

func TestValidate(t *testing.T) {
	bad := []JobRequest{
		{Agent: "codex"},
		{Agent: "codex", Prompt: "x", Repo: "https://a/b", Project: "p"},
		{Agent: "codex", Prompt: "x", Commit: "abcdef1"},
		{Agent: "codex", Prompt: "x", Repo: "file:///etc"},
		{Agent: "codex", Prompt: "x", Repo: "https://a/b", Commit: "not-a-sha"},
		{Agent: "bash", Prompt: "x"},
		{Agent: "codex", Prompt: "x", Mode: "root"},
	}
	for i, r := range bad {
		if err := validate(&r); err == nil {
			t.Errorf("第 %d 个应该被拒绝：%+v", i, r)
		}
	}
	ok := JobRequest{Agent: "Codex", Prompt: "x", Repo: "https://github.com/a/b.git", Commit: "abcdef1"}
	if err := validate(&ok); err != nil || ok.Mode != "task" || ok.Agent != "codex" {
		t.Fatalf("应该通过：%v", err)
	}
}

// 用一个假的 codex（只会睡觉的脚本）测试接活、去重、权限和取消。
func setupRunner(t *testing.T, script string) (*JobRunner, *Config) {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HIVELAN_HOME", filepath.Join(home, "state"))
	bin := filepath.Join(home, "bin")
	os.MkdirAll(bin, 0o755)
	os.WriteFile(filepath.Join(bin, "codex"), []byte("#!/bin/sh\n"+script+"\n"), 0o755)
	t.Setenv("PATH", bin+":/usr/bin:/bin")
	cfg := &Config{Name: "t", Agents: []string{"codex"}, MaxJobs: 2, JobMins: 5, WorkDir: filepath.Join(home, "jobs"), Projects: map[string]string{}}
	return NewJobRunner(cfg), cfg
}

func waitFor(t *testing.T, r *JobRunner, id string, cond func(Job) bool) Job {
	t.Helper()
	for i := 0; i < 200; i++ {
		j, _ := r.Get(id, "", false)
		if cond(j) {
			return j
		}
		time.Sleep(50 * time.Millisecond)
	}
	j, _ := r.Get(id, "", true)
	t.Fatalf("等不到期望的状态，现在是 %s（%s）\n%s", j.Status, j.Error, j.LogTail)
	return j
}

func TestJobLifecycleDedupeOwnerCancel(t *testing.T) {
	// 假 codex：启动一个子进程一起睡，检验取消时整组进程都会停
	r, cfg := setupRunner(t, `sleep 30 & sleep 30; wait`)
	info := *readyInfo("hivelan-t")
	a, b := Caller{ID: "A", Name: "a"}, Caller{ID: "B", Name: "b"}

	j1, err := r.Submit(JobRequest{Agent: "codex", Prompt: "hi", RequestID: "r1"}, a, info)
	if err != nil {
		t.Fatal(err)
	}
	j2, _ := r.Submit(JobRequest{Agent: "codex", Prompt: "hi", RequestID: "r1"}, a, info)
	if j1.ID != j2.ID {
		t.Fatal("同一个 request_id 不应重复接活")
	}
	j3, _ := r.Submit(JobRequest{Agent: "codex", Prompt: "hi", RequestID: "r1"}, b, info)
	if j3.ID == j1.ID {
		t.Fatal("不同电脑的 request_id 互不影响")
	}
	if _, ok := r.Get(j1.ID, "B", false); ok {
		t.Fatal("B 不应看到 A 派的活")
	}
	if len(r.List("B", 10)) != 1 || len(r.List("", 10)) != 2 {
		t.Fatal("列表应按派活方过滤")
	}
	if _, err := r.Submit(JobRequest{Agent: "codex", Prompt: "x", Project: "nope"}, a, info); err == nil {
		t.Fatal("没登记的项目应拒绝")
	}
	waitFor(t, r, j1.ID, func(j Job) bool { return j.Status == "running" })
	t0 := time.Now()
	if !r.Cancel(j1.ID) {
		t.Fatal("取消应返回 true")
	}
	if j, _ := r.Get(j1.ID, "", false); j.Status != "canceling" {
		t.Fatalf("取消后应先是 canceling，得到 %s", j.Status)
	}
	j := waitFor(t, r, j1.ID, func(j Job) bool { return !j.active() })
	if j.Status != "canceled" || time.Since(t0) > 8*time.Second {
		t.Fatalf("应很快变成 canceled，得到 %s，用了 %s", j.Status, time.Since(t0))
	}
	if r.Cancel(j1.ID) {
		t.Fatal("已结束的活再取消应返回 false")
	}
	r.Cancel(j3.ID)
	waitFor(t, r, j3.ID, func(j Job) bool { return !j.active() })
	_ = cfg
}

func TestJobResultAndPaused(t *testing.T) {
	r, _ := setupRunner(t, `echo 42`)
	info := *readyInfo("hivelan-t")
	j, err := r.Submit(JobRequest{Agent: "codex", Prompt: "answer"}, Caller{ID: "A"}, info)
	if err != nil {
		t.Fatal(err)
	}
	j = waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	if j.Status != "done" || !strings.Contains(j.Result, "42") || j.WorkKind != "new" {
		t.Fatalf("结果不对：%+v", j)
	}
	info.Paused = true
	if _, err := r.Submit(JobRequest{Agent: "codex", Prompt: "x"}, Caller{ID: "A"}, info); err == nil {
		t.Fatal("暂停时不应接活")
	}
}

func TestLocalWebAuth(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := &Config{Name: "t", Agents: []string{"codex"}, MaxJobs: 1, JobMins: 1, WorkDir: t.TempDir(), Projects: map[string]string{}}
	d := &Daemon{cfg: cfg, node: NewNode(cfg), jobs: NewJobRunner(cfg), token: "secret-token-1234567890",
		tickets: map[string]time.Time{}, sessions: map[string]time.Time{}, pending: map[string]Caller{}, peerJobs: map[string][]Job{}}
	srv := httptest.NewServer(d.localHandler())
	defer srv.Close()
	get := func(path string, hdr map[string]string, cookie *http.Cookie) *http.Response {
		req, _ := http.NewRequest("GET", srv.URL+path, nil)
		req.Host = "127.0.0.1"
		for k, v := range hdr {
			req.Header.Set(k, v)
		}
		if cookie != nil {
			req.AddCookie(cookie)
		}
		c := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
		resp, err := c.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}
	body := func(r *http.Response) string { b := new(strings.Builder); _, _ = io.Copy(b, r.Body); return b.String() }

	if r := get("/", nil, nil); r.StatusCode != 401 || strings.Contains(body(r), d.token) {
		t.Fatal("没登录的首页不应给出口令")
	}
	if r := get("/api/status", nil, nil); r.StatusCode != 401 {
		t.Fatal("不带口令的接口应拒绝")
	}
	if r := get("/api/status", map[string]string{"X-HiveLAN-Token": d.token}, nil); r.StatusCode != 200 {
		t.Fatalf("带口令应通过：%d", r.StatusCode)
	}
	ticket := d.newTicket()
	r := get("/login?t="+ticket, nil, nil)
	if r.StatusCode != http.StatusSeeOther || len(r.Cookies()) == 0 {
		t.Fatal("票据应换到会话")
	}
	sess := r.Cookies()[0]
	if !sess.HttpOnly || sess.SameSite != http.SameSiteStrictMode {
		t.Fatal("会话 cookie 应是 HttpOnly + SameSite=Strict")
	}
	if r := get("/login?t="+ticket, nil, nil); r.StatusCode != 401 {
		t.Fatal("票据只能用一次")
	}
	if r := get("/", nil, sess); r.StatusCode != 200 || strings.Contains(body(r), d.token) {
		t.Fatal("登录后的首页能打开，但也不应含口令")
	}
	if r := get("/api/status", nil, sess); r.StatusCode != 401 {
		t.Fatal("只有 cookie、没有网页专用请求头时应拒绝（防跨站）")
	}
	if r := get("/api/status", map[string]string{"X-HiveLAN-UI": "1"}, sess); r.StatusCode != 200 {
		t.Fatal("网页带会话和专用请求头应通过")
	}
	req, _ := http.NewRequest("GET", srv.URL+"/", nil)
	req.Host = "evil.example"
	if resp, _ := http.DefaultClient.Do(req); resp.StatusCode != 403 {
		t.Fatal("别的域名（DNS 重绑定）应拒绝")
	}
}

func pidAlive(t *testing.T, path string) bool {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("读不到子进程编号：%v", err)
	}
	pid, _ := strconv.Atoi(strings.TrimSpace(string(b)))
	return pid > 0 && syscall.Kill(pid, 0) == nil
}

func TestNoLeftoverChildren(t *testing.T) {
	// 主进程先退出、子进程还在：活应该马上结束，子进程被清掉
	r, _ := setupRunner(t, `sleep 30 & echo $! > child.pid; echo done`)
	j, err := r.Submit(JobRequest{Agent: "codex", Prompt: "x"}, Caller{ID: "A"}, *readyInfo("hivelan-t"))
	if err != nil {
		t.Fatal(err)
	}
	t0 := time.Now()
	j = waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	if j.Status != "done" || time.Since(t0) > 5*time.Second {
		t.Fatalf("应很快完成，得到 %s，用了 %s", j.Status, time.Since(t0))
	}
	time.Sleep(200 * time.Millisecond)
	if pidAlive(t, filepath.Join(j.WorkDir, "child.pid")) {
		t.Fatal("主进程退出后，子进程不应残留")
	}
	// 取消时整组停下
	r2, _ := setupRunner(t, `sleep 30 & echo $! > child.pid; sleep 30`)
	j2, _ := r2.Submit(JobRequest{Agent: "codex", Prompt: "x"}, Caller{ID: "A"}, *readyInfo("hivelan-t"))
	waitFor(t, r2, j2.ID, func(j Job) bool { return j.Status == "running" && fileExists(filepath.Join(j.WorkDir, "child.pid")) })
	r2.Cancel(j2.ID)
	j2 = waitFor(t, r2, j2.ID, func(j Job) bool { return !j.active() })
	time.Sleep(200 * time.Millisecond)
	if j2.Status != "canceled" || pidAlive(t, filepath.Join(j2.WorkDir, "child.pid")) {
		t.Fatalf("取消后应是 canceled 且无残留，得到 %s", j2.Status)
	}
}

func TestConcurrentDedupeAndConflict(t *testing.T) {
	r, _ := setupRunner(t, `echo ok`)
	info := *readyInfo("hivelan-t")
	info.MaxJobs = 100
	ids := make(chan string, 20)
	var wg sync.WaitGroup
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			j, err := r.Submit(JobRequest{Agent: "codex", Prompt: "same", RequestID: "dup"}, Caller{ID: "A"}, info)
			if err == nil {
				ids <- j.ID
			}
		}()
	}
	wg.Wait()
	close(ids)
	seen := map[string]bool{}
	for id := range ids {
		seen[id] = true
	}
	if len(seen) != 1 || len(r.List("", 100)) != 1 {
		t.Fatalf("20 个相同请求应只产生 1 个活，得到 %d", len(seen))
	}
	if _, err := r.Submit(JobRequest{Agent: "codex", Prompt: "different", RequestID: "dup"}, Caller{ID: "A"}, info); err == nil {
		t.Fatal("同一个 request_id、内容不同，应报冲突")
	}
	for id := range seen {
		waitFor(t, r, id, func(j Job) bool { return !j.active() })
	}
}

func TestConfigRollbackOnSaveFailure(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	cfg := &Config{Name: "t", Projects: map[string]string{}}
	if err := cfg.trust("A", "a"); err != nil {
		t.Fatal(err)
	}
	os.Chmod(dir, 0o500) // 让写盘失败
	defer os.Chmod(dir, 0o700)
	if err := cfg.trust("B", "b"); err == nil {
		t.Skip("这个系统上改不了目录权限，跳过")
	}
	if cfg.isTrusted("B") || !cfg.isTrusted("A") {
		t.Fatal("保存失败时，内存里的允许名单应保持原样")
	}
}

func TestPickRequiresProject(t *testing.T) {
	withP, idle := readyInfo("a"), readyInfo("b")
	withP.Projects = []string{"web"}
	withP.Load1 = 6
	cs := []Computer{
		{ID: "self", Name: "hivelan-main", Self: true, Online: true, Info: readyInfo("main")},
		{ID: "a", Name: "hivelan-a", Online: true, Info: withP},
		{ID: "b", Name: "hivelan-b", Online: true, Info: idle},
	}
	c, _, err := pick(cs, &DispatchRequest{JobRequest: JobRequest{Project: "web"}})
	if err != nil || c.ID != "a" {
		t.Fatalf("指定项目时只能选登记了它的电脑，得到 %s %v", c.ID, err)
	}
}

func TestJobAgentCannotChangeSettings(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := &Config{Name: "t", Agents: []string{"codex"}, MaxJobs: 1, JobMins: 1, WorkDir: t.TempDir(), Projects: map[string]string{}}
	d := &Daemon{cfg: cfg, node: NewNode(cfg), jobs: NewJobRunner(cfg), token: "tok-1234567890",
		tickets: map[string]time.Time{}, sessions: map[string]time.Time{}, pending: map[string]Caller{}, dismissed: map[string]bool{}, peerJobs: map[string][]Job{}, sentTo: map[string]string{}}
	srv := httptest.NewServer(d.localHandler())
	defer srv.Close()
	for _, path := range []string{"/api/trust", "/api/projects", "/api/pause", "/api/dispatch", "/api/ticket", "/api/knock"} {
		req, _ := http.NewRequest("POST", srv.URL+path, strings.NewReader(`{"id":"X","allow":true}`))
		req.Host = "127.0.0.1"
		req.Header.Set("X-HiveLAN-Token", d.token)
		req.Header.Set("X-HiveLAN-Job", "job-1")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		if resp.StatusCode != 403 {
			t.Fatalf("接活中的 agent 调 %s 应被拒绝，得到 %d", path, resp.StatusCode)
		}
	}
	if cfg.isTrusted("X") {
		t.Fatal("不应被加进允许名单")
	}
}

func TestPairCodeAndLANCrypto(t *testing.T) {
	c := newPairCode()
	if len(c) != 9 || c[4] != '-' || !sameCode(strings.ToLower(c), strings.ReplaceAll(c, "-", " ")) {
		t.Fatalf("配对码格式或比较不对：%s", c)
	}
	if sameCode(c, newPairCode()) || sameCode("", "") {
		t.Fatal("不同配对码不应相等，空码不应匹配")
	}
	u := "https://login.tailscale.com/a/abc123"
	pkt, err := sealAuthURL(c, "air", u)
	if err != nil {
		t.Fatal(err)
	}
	kc := &keyCache{m: map[string][]byte{}}
	name, got, err := openAuthURL(c, pkt, kc)
	if err != nil || name != "air" || got != u {
		t.Fatalf("用对的配对码应能解开：%v %s %s", err, name, got)
	}
	if _, _, err := openAuthURL(newPairCode(), pkt, kc); err == nil {
		t.Fatal("配对码不对时不应解开")
	}
	evil, _ := sealAuthURL(c, "air", "https://evil.example/login")
	if _, _, err := openAuthURL(c, evil, kc); err == nil {
		t.Fatal("不是 Tailscale 登录网址的应拒绝")
	}
}

func TestPeerPairAndHelpers(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := &Config{Name: "h", Agents: []string{"codex"}, MaxJobs: 1, JobMins: 1, WorkDir: t.TempDir(), Projects: map[string]string{},
		Role: "helper", PairCode: "ABCD-EFGH"}
	d := &Daemon{cfg: cfg, node: NewNode(cfg), jobs: NewJobRunner(cfg), pending: map[string]Caller{}, dismissed: map[string]bool{}}
	call := func(h http.HandlerFunc, from Caller, body string) int {
		req := httptest.NewRequest("POST", "/", strings.NewReader(body))
		req = req.WithContext(context.WithValue(req.Context(), callerKey{}, from))
		w := httptest.NewRecorder()
		h(w, req)
		return w.Code
	}
	main, other := Caller{ID: "MAIN", Name: "m5"}, Caller{ID: "X", Name: "x"}
	if call(d.peerPair, other, `{"code":"WRONG-CODE"}`) != 403 {
		t.Fatal("配对码不对应拒绝")
	}
	if call(d.peerHelpers, main, `{"helpers":[]}`) != 403 {
		t.Fatal("还没配对时，谁都不能改帮手名单")
	}
	if call(d.peerPair, main, `{"code":"abcd efgh"}`) != 200 || cfg.MainID != "MAIN" || !cfg.isTrusted("MAIN") || cfg.PairCode != "" {
		t.Fatal("配对码对了应成为它的帮手并允许它")
	}
	if call(d.peerPair, other, `{"code":"ABCD-EFGH"}`) != 403 {
		t.Fatal("配对码只能用一次")
	}
	if call(d.peerHelpers, other, `{"helpers":[{"id":"X"}]}`) != 403 {
		t.Fatal("只有指挥电脑能改帮手名单")
	}
	if call(d.peerHelpers, main, `{"helpers":[{"id":"H2","name":"imac"}]}`) != 200 || !cfg.isTrusted("H2") || !cfg.isTrusted("MAIN") {
		t.Fatal("指挥电脑发来的名单：帮手之间互相允许，仍允许指挥电脑")
	}
}

func TestCancelKillsNewSessionChildren(t *testing.T) {
	// 模拟 Codex：把命令放进新的会话/进程组，按进程组杀会漏掉
	r, _ := setupRunner(t, `perl -e 'use POSIX; POSIX::setsid(); open(F,">child.pid"); print F $$; close F; exec "sleep","30"' & sleep 30`)
	j, _ := r.Submit(JobRequest{Agent: "codex", Prompt: "x"}, Caller{ID: "A"}, *readyInfo("hivelan-t"))
	waitFor(t, r, j.ID, func(j Job) bool { return j.Status == "running" && fileExists(filepath.Join(j.WorkDir, "child.pid")) })
	time.Sleep(300 * time.Millisecond)
	if cpu, mem := r.Usage(); mem <= 0 {
		t.Fatalf("应统计到正在跑的活的占用，得到 cpu=%v mem=%v", cpu, mem)
	}
	r.Cancel(j.ID)
	j = waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	time.Sleep(300 * time.Millisecond)
	if pidAlive(t, filepath.Join(j.WorkDir, "child.pid")) {
		t.Fatal("换了会话的子进程也应被停掉")
	}
}
