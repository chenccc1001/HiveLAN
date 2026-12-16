package main

import (
	"bufio"
	"context"
	"encoding/json"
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

func tcfg(d ConfigData) *Config { return &Config{ConfigData: d} }

func readyInfo(name string) *Info {
	return &Info{Name: name, CPUs: 8, MaxJobs: 2, TrustsYou: true,
		Agents: []AgentInfo{{Name: "codex", Installed: true, LoggedIn: "yes", Allowed: true}, {Name: "claude", Installed: false, Allowed: true}}}
}

func TestPickAutoNeverFallsBackToSelfSilently(t *testing.T) {
	cs := []Computer{
		{ID: "self", Name: "hivelan-main", Self: true, Online: true, Info: readyInfo("hivelan-main")},
		{ID: "n1", Name: "hivelan-old", Online: false, Member: true},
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
		{ID: "a", Name: "hivelan-a", Online: true, Info: busy, Member: true},
		{ID: "b", Name: "hivelan-b", Online: true, Info: idle, Member: true},
		{ID: "c", Name: "hivelan-c", Online: true, Info: untrusted},
	}
	c, agent, err := pick(cs, &DispatchRequest{Computer: "auto"})
	if err != nil || c.ID != "b" || agent != "codex" {
		t.Fatalf("应选最闲的 b/codex，得到 %s/%s %v", c.ID, agent, err)
	}
	if _, _, err := pick(cs, &DispatchRequest{Computer: "c"}); err == nil || strings.Count(err.Error(), "不在一个组") != 1 {
		t.Fatalf("不在组里的电脑应该只报一次原因，得到 %v", err)
	}
	if _, _, err := pick(cs, &DispatchRequest{Computer: "b", JobRequest: JobRequest{Agent: "claude"}}); err == nil {
		t.Fatal("b 没装 claude，应该报错")
	}
}

func TestPickAmbiguousNames(t *testing.T) {
	cs := []Computer{
		{ID: "x1", Name: "hivelan-mac-x1", Online: true, Info: readyInfo("m"), Member: true},
		{ID: "x2", Name: "hivelan-mac-x2", Online: true, Info: readyInfo("m"), Member: true},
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
	cfg := tcfg(ConfigData{Name: "t", Agents: []string{"codex"}, MaxJobs: 2, JobMins: 5, WorkDir: filepath.Join(home, "jobs"), Projects: map[string]string{}})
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
	cfg := tcfg(ConfigData{Name: "t", Agents: []string{"codex"}, MaxJobs: 1, JobMins: 1, WorkDir: t.TempDir(), Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.token = "secret-token-1234567890"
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
	loc := r.Header.Get("Location")
	if !strings.HasPrefix(loc, "/#k=") || len(loc) != 4+32 {
		t.Fatalf("登录后应把页面口令放在 # 后面交给页面，得到 %q", loc)
	}
	k := loc[4:]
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
	if r := get("/api/status", map[string]string{"X-HiveLAN-UI": "1"}, sess); r.StatusCode != 401 {
		t.Fatal("只带 cookie 和固定请求头（别的本机网页也能做到）应拒绝")
	}
	if r := get("/api/status", map[string]string{"X-HiveLAN-UI": k}, sess); r.StatusCode != 200 {
		t.Fatal("网页带会话和页面口令应通过")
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
	cfg := tcfg(ConfigData{Name: "t", Role: "main", Projects: map[string]string{}})
	add := func(id string) error {
		return cfg.update(func(c *Config) error { c.Helpers = append(c.Helpers, TrustedDevice{ID: id}); c.GroupVer++; return nil })
	}
	if err := add("A"); err != nil {
		t.Fatal(err)
	}
	os.Chmod(dir, 0o500) // 让写盘失败
	defer os.Chmod(dir, 0o700)
	if err := add("B"); err == nil {
		t.Skip("这个系统上改不了目录权限，跳过")
	}
	if cfg.canDispatchTo("B") || !cfg.canDispatchTo("A") || cfg.GroupVer != 1 {
		t.Fatal("保存失败时，内存里的帮手名单应保持原样")
	}
}

func TestPickRequiresProject(t *testing.T) {
	withP, idle := readyInfo("a"), readyInfo("b")
	withP.Projects = []string{"web"}
	withP.Load1 = 6
	cs := []Computer{
		{ID: "self", Name: "hivelan-main", Self: true, Online: true, Info: readyInfo("main")},
		{ID: "a", Name: "hivelan-a", Online: true, Info: withP, Member: true},
		{ID: "b", Name: "hivelan-b", Online: true, Info: idle, Member: true},
	}
	c, _, err := pick(cs, &DispatchRequest{JobRequest: JobRequest{Project: "web"}})
	if err != nil || c.ID != "a" {
		t.Fatalf("指定项目时只能选登记了它的电脑，得到 %s %v", c.ID, err)
	}
}

func TestJobAgentCannotChangeSettings(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "t", Agents: []string{"codex"}, MaxJobs: 1, JobMins: 1, WorkDir: t.TempDir(), Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.token = "tok-1234567890"
	srv := httptest.NewServer(d.localHandler())
	defer srv.Close()
	for _, path := range []string{"GET /api/pair", "POST /api/pair/new", "POST /api/unpair", "POST /api/helpers/remove", "POST /api/projects",
		"POST /api/pause", "POST /api/dispatch", "POST /api/ticket", "POST /api/recheck"} {
		m, u, _ := strings.Cut(path, " ")
		req, _ := http.NewRequest(m, srv.URL+u, strings.NewReader(`{"id":"X"}`))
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
	req, _ := http.NewRequest("GET", srv.URL+"/api/status", nil)
	req.Host = "127.0.0.1"
	req.Header.Set("X-HiveLAN-Token", d.token)
	req.Header.Set("X-HiveLAN-Job", "job-1")
	if resp, err := http.DefaultClient.Do(req); err != nil || resp.StatusCode != 200 {
		t.Fatal("接活中的 agent 应能查看电脑情况")
	}
}

func TestInviteAndLAN(t *testing.T) {
	exp := time.Now().Add(10 * time.Minute)
	s := formatInvite("nMain123CNTRL", "a1b2c3d4", strings.Repeat("ab", 16), exp)
	inv, err := parseInvite("帮我安装 HiveLAN，邀请码 " + s + " ，仓库 https://x")
	if err != nil || inv.MainID != "nMain123CNTRL" || inv.SID != "a1b2c3d4" || !validInvite(inv) {
		t.Fatalf("应能从整句话里认出邀请：%v %+v", err, inv)
	}
	if _, err := parseInvite(formatInvite("nMain123CNTRL", "a1b2c3d4", strings.Repeat("ab", 16), time.Now().Add(-time.Minute))); err == nil {
		t.Fatal("过期的邀请应拒绝")
	}
	if _, err := parseInvite("ABCD-EFGH"); err == nil {
		t.Fatal("旧的 8 位配对码不应再被接受")
	}
	rec := &PairRecord{SID: inv.SID, Secret: inv.Secret}
	u := "https://login.tailscale.com/a/abc123"
	now := time.Now()
	pkt, err := sealLAN(inv, "小王的 Air", u, now)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(pkt), "Air") || strings.Contains(string(pkt), "abc123") {
		t.Fatal("局域网广播里不应出现明文的名字和网址")
	}
	if f, err := openLAN(rec, pkt, now); err != nil || f.Name != "小王的 Air" || f.AuthURL != u {
		t.Fatalf("拿着同一个邀请应能解开：%v", err)
	}
	if _, err := openLAN(&PairRecord{SID: inv.SID, Secret: strings.Repeat("cd", 16)}, pkt, now); err == nil {
		t.Fatal("密钥不对时不应解开")
	}
	if _, err := openLAN(rec, pkt, now.Add(5*time.Minute)); err == nil {
		t.Fatal("太旧的包（重放）应拒绝")
	}
	evil, _ := sealLAN(inv, "x", "https://evil.example/login", now)
	if _, err := openLAN(rec, evil, now); err == nil {
		t.Fatal("不是 Tailscale 登录网址的应拒绝")
	}
}

// helperDaemon：一台装好、拿着邀请、还没配对的帮手。
func helperDaemon(t *testing.T, inv *Invite) *Daemon {
	t.Helper()
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "h", Agents: []string{"codex"}, MaxJobs: 1, JobMins: 1, WorkDir: t.TempDir(), Projects: map[string]string{},
		Role: "helper", Invite: inv})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.node.selfID = "HELPER1"
	return d
}

func callAs(h http.HandlerFunc, from Caller, body string) (int, string) {
	req := httptest.NewRequest("POST", "/", strings.NewReader(body))
	req = req.WithContext(context.WithValue(req.Context(), callerKey{}, from))
	w := httptest.NewRecorder()
	h(w, req)
	return w.Code, w.Body.String()
}

func TestPairHandshake(t *testing.T) {
	secret := randHex(16)
	inv := &Invite{MainID: "MAIN", SID: "0badc0de", Secret: secret, Expires: time.Now().Add(time.Hour)}
	d := helperDaemon(t, inv)
	main, other := Caller{ID: "MAIN", Name: "m5"}, Caller{ID: "X", Name: "x"}

	// 别的电脑看不到"在等配对"；邀请里的指挥电脑才看得到会话编号（但看不到密钥）
	var i Info
	fillRole(&i, d.cfg, &other)
	if i.Awaiting || i.PairSID != "" {
		t.Fatal("不应向别的电脑透露在等配对")
	}
	fillRole(&i, d.cfg, &main)
	if !i.Awaiting || i.PairSID != inv.SID {
		t.Fatal("应向邀请里的指挥电脑说明在等它")
	}
	// 帮手没配对时谁的活都不接
	if d.cfg.canAcceptFrom("MAIN") || d.cfg.canAcceptFrom("X") {
		t.Fatal("没配对的帮手不应接任何活")
	}

	nm := randHex(16)
	if code, _ := callAs(d.peerPairHello, other, `{"sid":"0badc0de","nm":"`+nm+`"}`); code != 403 {
		t.Fatal("不是邀请里的指挥电脑，应拒绝")
	}
	code, body := callAs(d.peerPairHello, main, `{"sid":"0badc0de","nm":"`+nm+`"}`)
	if code != 200 || strings.Contains(body, secret) {
		t.Fatalf("握手第一步应成功且不含密钥：%d %s", code, body)
	}
	var hello struct{ NH, MAC string }
	_ = json.Unmarshal([]byte(body), &hello)
	if !sameMAC(hello.MAC, pairMAC(secret, "H", inv.SID, "MAIN", "HELPER1", nm, hello.NH)) {
		t.Fatal("帮手应证明自己有密钥")
	}
	bad := pairMAC(randHex(16), "M", inv.SID, "MAIN", "HELPER1", nm, hello.NH)
	if code, _ := callAs(d.peerPairConfirm, main, `{"sid":"0badc0de","nh":"`+hello.NH+`","mac":"`+bad+`"}`); code != 403 || d.cfg.MainID != "" {
		t.Fatal("指挥电脑的校验值不对时不应配对")
	}
	good := pairMAC(secret, "M", inv.SID, "MAIN", "HELPER1", nm, hello.NH)
	if code, _ := callAs(d.peerPairConfirm, main, `{"sid":"0badc0de","nh":"`+hello.NH+`","mac":"`+good+`"}`); code != 200 {
		t.Fatal("校验值对了应配对成功")
	}
	st := d.cfg.snapshot()
	if st.MainID != "MAIN" || st.BoundSID != inv.SID || st.Invite != nil {
		t.Fatalf("配对后应记下指挥电脑、作废邀请：%+v", st)
	}
	if code, _ := callAs(d.peerPairConfirm, main, `{"sid":"0badc0de","nh":"x","mac":"y"}`); code != 200 {
		t.Fatal("回执丢了重发确认，应当照样成功（幂等）")
	}
	if code, _ := callAs(d.peerPairHello, main, `{"sid":"0badc0de","nm":"`+nm+`"}`); code != 403 {
		t.Fatal("邀请只能用一次")
	}
	if !d.cfg.canAcceptFrom("MAIN") || d.cfg.canAcceptFrom("X") || d.cfg.canDispatchTo("MAIN") {
		t.Fatal("配对后：接指挥电脑的活，不接别人的，也不能往指挥电脑派")
	}
	fillRole(&i, d.cfg, &main)
	if !i.YourHelper || i.BoundSID != inv.SID {
		t.Fatal("应告诉指挥电脑：我是你的帮手")
	}

	// 帮手名单：只认指挥电脑、不认旧版本
	if code, _ := callAs(d.peerHelpers, other, `{"ver":5,"helpers":[{"id":"X"}]}`); code != 403 {
		t.Fatal("只有指挥电脑能改帮手名单")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":2,"helpers":[{"id":"HELPER1"},{"id":"HLP2","name":"imac"}]}`); code != 200 {
		t.Fatal("指挥电脑发来的名单应接受")
	}
	if !d.cfg.canAcceptFrom("HLP2") || !d.cfg.canDispatchTo("HLP2") || d.cfg.canDispatchTo("HELPER1") {
		t.Fatal("同组帮手之间应能互相派活（不包括自己）")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":1,"helpers":[]}`); code != 409 || !d.cfg.canAcceptFrom("HLP2") {
		t.Fatal("比手里旧的名单不应覆盖")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":3,"helpers":[{"id":"HELPER1"}]}`); code != 200 || d.cfg.canAcceptFrom("HLP2") {
		t.Fatal("移出名单的帮手应立即失效")
	}
	// 解除配对：只有指挥电脑能远程解除
	if code, _ := callAs(d.peerUnpair, other, `{}`); code != 403 || !d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("别人不能解除配对")
	}
	if code, _ := callAs(d.peerUnpair, main, `{}`); code != 200 || d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("指挥电脑解除配对后，不应再接它的活")
	}
}

func TestPairRateLimit(t *testing.T) {
	inv := &Invite{MainID: "MAIN", SID: "0badc0de", Secret: randHex(16), Expires: time.Now().Add(time.Hour)}
	d := helperDaemon(t, inv)
	x := Caller{ID: "X"}
	for range 10 {
		callAs(d.peerPairHello, x, `{"sid":"0badc0de","nm":"`+randHex(16)+`"}`)
	}
	if code, _ := callAs(d.peerPairHello, x, `{"sid":"0badc0de","nm":"`+randHex(16)+`"}`); code != 429 {
		t.Fatal("错太多次应被挡住")
	}
	if code, _ := callAs(d.peerPairHello, Caller{ID: "MAIN"}, `{"sid":"0badc0de","nm":"`+randHex(16)+`"}`); code != 200 {
		t.Fatal("别人乱试不应挡住真正的指挥电脑")
	}
}

func TestReconcileSkipsOldVersions(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Helpers: []TrustedDevice{{ID: "OLDH"}}, Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.node.peers = map[string]*PeerView{"OLDH": {ID: "OLDH", Name: "hivelan-old", Online: true, Info: &Info{Role: "helper"}}}
	d.reconcileHelpers(context.Background(), cfg.snapshot())
	if !cfg.canDispatchTo("OLDH") {
		t.Fatal("老版本的帮手没报配对状态，不应被当成已解除")
	}
	d.node.peers["OLDH"].Info = &Info{Role: "helper", PairProto: pairProto}
	d.reconcileHelpers(context.Background(), cfg.snapshot())
	if cfg.canDispatchTo("OLDH") {
		t.Fatal("新版本明确说不是我的帮手了，应从名单里去掉")
	}
}

func TestMainNeverAccepts(t *testing.T) {
	cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "H1"}}, Trusted: []TrustedDevice{{ID: "H1"}}})
	if cfg.canAcceptFrom("H1") || !cfg.canDispatchTo("H1") || cfg.canDispatchTo("H2") {
		t.Fatal("指挥电脑只往自己的帮手派活，不接任何活（旧的允许名单不算数）")
	}
	legacy := tcfg(ConfigData{Trusted: []TrustedDevice{{ID: "A"}}})
	if legacy.canAcceptFrom("A") || legacy.canDispatchTo("A") {
		t.Fatal("没有角色的电脑不接活也不派活")
	}
	old := tcfg(ConfigData{Role: "helper", MainID: "M", Trusted: []TrustedDevice{{ID: "M"}, {ID: "H2"}}})
	old.migrate()
	if !old.canAcceptFrom("M") || !old.canAcceptFrom("H2") {
		t.Fatal("旧版本配好的帮手升级后应保持原样")
	}
}

func TestParseDeviceAuth(t *testing.T) {
	out := "\x1b[1mWelcome\x1b[0m\nOpen \x1b[94mhttps://auth.openai.com/codex/device\x1b[0m in your browser\nEnter code: \x1b[94mABCD-12345\x1b[0m\n"
	u, c := parseDeviceAuth(bufio.NewScanner(strings.NewReader(out)), nil)
	if u != "https://auth.openai.com/codex/device" || c != "ABCD-12345" {
		t.Fatalf("应去掉颜色控制符认出网址和验证码，得到 %q %q", u, c)
	}
	u, _ = parseDeviceAuth(bufio.NewScanner(strings.NewReader("go to https://evil.example/x code ABCD-EFGH\n")), nil)
	if u != "" {
		t.Fatal("不是 OpenAI 授权页的网址不应采用")
	}
}

func TestVerdictAndRepoURL(t *testing.T) {
	if testVerdict(Job{Status: "done", Result: "1,267,650,600,228,229,401,496,703,205,376"}) != "ok" ||
		testVerdict(Job{Status: "done", Result: "42"}) != "wrong" || testVerdict(Job{Status: "failed"}) != "failed" ||
		testVerdict(Job{Status: "running"}) != "running" {
		t.Fatal("试跑结果判断不对")
	}
	if cleanRepoURL("https://user:tok@github.com/a/b.git") != "https://github.com/a/b" || cleanRepoURL("git@github.com:a/b") != "" ||
		cleanRepoURL("https://x.com/a;rm -rf") != "" {
		t.Fatal("仓库地址应去掉账号口令、拒绝奇怪字符")
	}
}

func TestProcSetIgnoresReusedPID(t *testing.T) {
	t1 := parseProcTable("  100 1 100 0.0 10 Mon Dec 15 10:00:00 2026\n  101 100 100 1.0 20 Mon Dec 15 10:00:01 2026\n")
	s := procSet{}
	s.add(t1, 100)
	if len(s) != 2 || s[101] != "Mon Dec 15 10:00:01 2026" {
		t.Fatalf("应记下进程和启动时间：%v", s)
	}
	// 100 退出后编号被别的程序用了：不应再把它和它的组当成我们的
	t2 := parseProcTable("  100 1 100 0.0 10 Tue Dec 16 09:00:00 2026\n  300 100 100 0.0 10 Tue Dec 16 09:00:01 2026\n")
	s.add(t2, 100)
	if _, ok := s[300]; ok {
		t.Fatal("编号被复用后，新进程的子进程不应被记进来")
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
