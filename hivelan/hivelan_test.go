package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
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

func readyPeer(name string) *Info { i := readyInfo(name); i.RequestGeneration = "demo"; return i }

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
	busy, idle, untrusted := readyPeer("a"), readyPeer("b"), readyPeer("c")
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
		{ID: "x1", Name: "hivelan-mac-x1", Online: true, Info: readyPeer("m"), Member: true},
		{ID: "x2", Name: "hivelan-mac-x2", Online: true, Info: readyPeer("m"), Member: true},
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
	cfg := tcfg(ConfigData{
		Name: "t", Role: "helper", MainID: "A", BoundSID: "s1",
		Mesh: true, MeshGrant: "test", MeshSeen: time.Now(), Group: []TrustedDevice{{ID: "a"}, {ID: "B"}},
		Agents: []string{"codex"}, MaxJobs: 2, JobMins: 5, WorkDir: filepath.Join(home, "jobs"), Projects: map[string]string{}})
	confirmTestMesh(t, cfg)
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
	// 同一个浏览器再开一个标签页：新口令能用，旧标签页的口令也还能用
	r2 := get("/login?t="+d.newTicket(), nil, sess)
	k2 := r2.Header.Get("Location")[4:]
	if len(r2.Cookies()) != 0 && r2.Cookies()[0].Value != sess.Value {
		t.Fatal("已经有会话时应沿用它")
	}
	if k2 == k || get("/api/status", map[string]string{"X-HiveLAN-UI": k2}, sess).StatusCode != 200 ||
		get("/api/status", map[string]string{"X-HiveLAN-UI": k}, sess).StatusCode != 200 {
		t.Fatal("多个标签页应各有口令、互不顶掉")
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
		return cfg.update(func(c *ConfigData) error {
			c.Helpers = append(c.Helpers, TrustedDevice{ID: id, SID: "s" + id})
			c.GroupVer++
			return nil
		})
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
	withP, idle := readyPeer("a"), readyPeer("b")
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
	resp, err := http.DefaultClient.Do(req)
	if err != nil || resp.StatusCode != 200 {
		t.Fatal("接活中的 agent 应能查看电脑情况")
	}
	b, _ := io.ReadAll(resp.Body)
	if strings.Contains(string(b), `"projects":{"`) || strings.Contains(string(b), "auth_url\":\"http") {
		t.Fatalf("接活中的 agent 不应看到项目路径和登录链接：%s", b)
	}
	for _, u := range []string{"/api/jobs", "/api/jobs/x/y/z"} {
		req, _ := http.NewRequest("GET", srv.URL+u, nil)
		req.Host = "127.0.0.1"
		req.Header.Set("X-HiveLAN-Token", d.token)
		req.Header.Set("X-HiveLAN-Job", "job-1")
		if resp, err := http.DefaultClient.Do(req); err != nil || resp.StatusCode != 403 {
			t.Fatalf("接活中的 agent 不应列出所有活（%s）", u)
		}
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
	if d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("握手完成、指挥电脑还没确认记下这台时，不应接活（避免单边配对）")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":1,"sid":"ffffffff","helpers":[]}`); code != 409 || d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("上一轮配对的迟到消息不算数")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":1,"sid":"0badc0de","confirm":true,"helpers":[]}`); code != 200 {
		t.Fatal("指挥电脑应能明确确认同一次配对")
	}
	if !d.cfg.canAcceptFrom("MAIN") || d.cfg.canAcceptFrom("X") || d.cfg.canDispatchTo("MAIN") {
		t.Fatal("配对后：接指挥电脑的活，不接别人的，也不能往指挥电脑派")
	}
	fillRole(&i, d.cfg, &main)
	if !i.YourHelper || i.BoundSID != inv.SID {
		t.Fatal("应告诉指挥电脑：我是你的帮手")
	}

	// 帮手名单：只认指挥电脑、不认旧版本
	if code, _ := callAs(d.peerHelpers, other, `{"ver":5,"sid":"0badc0de","helpers":[{"id":"X"}]}`); code != 403 {
		t.Fatal("只有指挥电脑能改帮手名单")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":2,"helpers":[{"id":"HLP2"}]}`); code != 400 {
		t.Fatal("不带配对编号的名单不收")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":2,"sid":"0badc0de","helpers":[{"id":"HELPER1"},{"id":"HLP2","name":"imac"}]}`); code != 200 {
		t.Fatal("指挥电脑发来的名单应接受")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":2,"sid":"0badc0de","helpers":[{"id":"HLP3"}]}`); code != 409 {
		t.Fatal("同一个版本号不能换内容")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":3,"sid":"0badc0de","mesh":true,"helpers":[{"id":"HLP2"}]}`); code != 409 || d.cfg.canAcceptFrom("HLP2") {
		t.Fatal("没有授权编号的互派不认")
	}
	if d.cfg.canAcceptFrom("HLP2") || d.cfg.canDispatchTo("HLP2") {
		t.Fatal("默认（没开高级设置）帮手之间不能互相派活")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":3,"sid":"0badc0de","mesh":true,"grant":"g1","helpers":[{"id":"HELPER1"},{"id":"HLP2","name":"imac"}]}`); code != 200 {
		t.Fatal("指挥电脑发来的名单应接受")
	}
	if !d.cfg.canAcceptFrom("HLP2") || !d.cfg.canDispatchTo("HLP2") || d.cfg.canDispatchTo("HELPER1") {
		t.Fatal("开了互相派活后，同组帮手之间应能互相派活（不包括自己）")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":1,"sid":"0badc0de","mesh":true,"grant":"g1","helpers":[]}`); code != 409 || !d.cfg.canAcceptFrom("HLP2") {
		t.Fatal("晚到的旧名单不应覆盖新的")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":4,"sid":"0badc0de","mesh":false,"helpers":[{"id":"HLP2"}]}`); code != 200 || d.cfg.canAcceptFrom("HLP2") {
		t.Fatal("关掉互相派活后应立即失效")
	}
	// 指挥电脑恢复了旧备份（同一个授权编号、更大的版本号）：关掉过的授权不能复活
	if code, _ := callAs(d.peerHelpers, main, `{"ver":9,"sid":"0badc0de","mesh":true,"grant":"g1","helpers":[{"id":"HLP2"}]}`); code != 409 || d.cfg.canAcceptFrom("HLP2") {
		t.Fatal("关掉过的授权编号不能再打开")
	}
	fillRole(&i, d.cfg, &main)
	if !slices.Contains(i.MeshRevoked, "g1") {
		t.Fatal("应告诉指挥电脑：这个授权关掉过")
	}
	if code, _ := callAs(d.peerHelpers, main, `{"ver":9,"sid":"0badc0de","mesh":true,"grant":"g2","helpers":[{"id":"HLP2"}]}`); code != 200 || !d.cfg.canAcceptFrom("HLP2") {
		t.Fatal("用户重新打开（新编号）应生效")
	}
	// 解除配对：只有指挥电脑能远程解除，而且要带这一次的配对编号
	if code, _ := callAs(d.peerUnpair, other, `{"sid":"0badc0de"}`); code != 403 || !d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("别人不能解除配对")
	}
	if code, _ := callAs(d.peerUnpair, main, `{}`); code != 400 || !d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("不带配对编号的解除请求不算数")
	}
	if code, _ := callAs(d.peerUnpair, main, `{"sid":"ffffffff"}`); code != 409 || !d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("上一次配对的解除请求不算数")
	}
	if code, _ := callAs(d.peerUnpair, main, `{"sid":"0badc0de"}`); code != 200 || d.cfg.canAcceptFrom("MAIN") {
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
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Helpers: []TrustedDevice{{ID: "OLDH", SID: "s1"}}, Projects: map[string]string{}})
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
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Role: "main", Helpers: []TrustedDevice{{ID: "H1", SID: "s1"}}})
	if cfg.canAcceptFrom("H1") || !cfg.canDispatchTo("H1") || cfg.canDispatchTo("H2") {
		t.Fatal("指挥电脑只往自己的帮手派活，不接任何活")
	}
	if tcfg(ConfigData{}).canAcceptFrom("A") || tcfg(ConfigData{}).canDispatchTo("A") {
		t.Fatal("没有角色的电脑不接活也不派活")
	}
}

// 旧版本的设置文件：旧的"允许名单"和旧的组名单都不能在升级、解除、重启后复活。
func TestMigrationDoesNotReviveAccess(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	old := `{"name":"h","role":"helper","main_id":"MAIN","bound_sid":"0badc0de","trusted":[{"id":"MAIN"},{"id":"EVIL1"}],` +
		`"group":[{"id":"HLP2"}],"group_ver":7,"pair_code":"ABCD-EFGH","projects":{}}`
	os.WriteFile(filepath.Join(dir, "config.json"), []byte(old), 0o600)
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	if !cfg.canAcceptFrom("MAIN") || cfg.canAcceptFrom("EVIL1") || cfg.canAcceptFrom("HLP2") || cfg.canDispatchTo("HLP2") {
		t.Fatal("升级后只认指挥电脑：旧允许名单、旧组名单都不算数")
	}
	b, _ := os.ReadFile(filepath.Join(dir, "config.json"))
	if strings.Contains(string(b), "EVIL1") || strings.Contains(string(b), "ABCD-EFGH") || !strings.Contains(string(b), fmt.Sprintf(`"schema": %d`, configSchema)) {
		t.Fatalf("升级后应把旧字段从文件里去掉：%s", b)
	}
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	if err := d.unpairSelf("MAIN"); err != nil {
		t.Fatal(err)
	}
	again, _ := loadConfig()
	if again.canAcceptFrom("MAIN") || again.canAcceptFrom("EVIL1") {
		t.Fatal("解除配对、重启后不应恢复任何接活权限")
	}
	empty := t.TempDir()
	t.Setenv("HIVELAN_HOME", empty)
	if _, err := loadConfigOpt(false); err != nil {
		t.Fatal(err)
	}
	if fileExists(filepath.Join(empty, "config.json")) {
		t.Fatal("只检查（init --check）时不应新建设置文件")
	}
}

// 邀请：没有先证明自己有密钥的电脑，光说"我已经是你的帮手"不能混进名单。
func TestPairRecoveryNeedsCandidate(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	sid := "0badc0de"
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{},
		Pair: &PairRecord{SID: sid, Secret: randHex(16), Created: time.Now(), Expires: time.Now().Add(time.Hour)}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	var posts []string
	d.fakePost = func(path string, in any) error { posts = append(posts, path); return nil }
	d.node.peers = map[string]*PeerView{"EVIL1": {ID: "EVIL1", Name: "hivelan-evil", Online: true,
		Info: &Info{Role: "helper", PairProto: pairProto, YourHelper: true, BoundSID: sid}}}
	d.pairTick(context.Background())
	if st := cfg.snapshot(); len(st.Helpers) != 0 || st.Pair.PairedID != "" {
		t.Fatal("没握过手的电脑不应被加进名单")
	}
	cfg.update(func(c *ConfigData) error { c.Pair.CandidateID = "OTHER1"; return nil })
	d.pairTick(context.Background())
	if len(cfg.snapshot().Helpers) != 0 {
		t.Fatal("候选是别的电脑时也不应加进来")
	}
	cfg.update(func(c *ConfigData) error { c.Pair.CandidateID = "EVIL1"; return nil })
	d.pairTick(context.Background())
	if st := cfg.snapshot(); len(st.Helpers) != 1 || st.Pair.PairedID != "EVIL1" || st.Pair.Secret != "" {
		t.Fatal("握过手（候选）且回执丢了的那台，应能补上；补上后密钥作废")
	}
}

// 关掉"互相派活"时下发空名单：老版本帮手只看名单授权，空名单才能让它们也停。
func TestMeshOffSendsEmptyGroup(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Mesh: true, GroupVer: 3, Projects: map[string]string{},
		Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}, {ID: "HLPB", SID: "s2"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	var sent []map[string]any
	d.fakePost = func(path string, in any) error { sent = append(sent, in.(map[string]any)); return nil }
	d.node.peers = map[string]*PeerView{"HLPA": {ID: "HLPA", Online: true, Info: &Info{Role: "helper", PairProto: pairProto, YourHelper: true, BoundSID: "s1"}}}
	if err := d.setMesh(false); err != nil {
		t.Fatal(err)
	}
	d.pushGroup(context.Background())
	if len(sent) != 1 || sent[0]["mesh"] != false || len(sent[0]["helpers"].([]TrustedDevice)) != 0 || sent[0]["ver"].(int64) <= 3 {
		t.Fatalf("关掉后应马上下发空名单和新版本：%v", sent)
	}
	if n := d.groupPending(cfg.snapshot(), readBindings()); n != 2 {
		t.Fatalf("两台都还没确认：%d", n)
	}
	// 帮手报的版本比这里新（这里恢复了旧备份）：版本号应跳到它前面
	d.node.peers["HLPA"].Info.GroupVer = 9
	d.reconcileHelpers(context.Background(), cfg.snapshot())
	if st := cfg.snapshot(); st.GroupVer != 10 || st.Mesh {
		t.Fatalf("应跳到 10 并关掉互相派活，得到 %d %v", st.GroupVer, st.Mesh)
	}
}

// round7 的反例：开着互派时做了备份 → 用户关掉 → 帮手离线 → 恢复旧备份 → 加一台、删一台（版本号超过帮手）→ 帮手上线。
// 没有用户重新打开，互派不能恢复。
func TestRestoredBackupCannotReviveMesh(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}, GroupVer: 7,
		Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.fakePost = func(string, any) error { return nil }
	if err := d.setMesh(true); err != nil {
		t.Fatal(err)
	}
	backup := cfg.snapshot() // 开着互派时的备份
	if err := d.setMesh(false); err != nil {
		t.Fatal(err)
	}
	// 恢复旧备份，然后加一台再删掉：版本号超过了帮手手里的
	_ = cfg.update(func(c *ConfigData) error { *c = backup; c.GroupVer += 2; return nil })
	d.meshCheckRevoked(readBindings())
	if cfg.snapshot().Mesh {
		t.Fatal("这台自己记得关掉过这个授权：恢复备份后应自动关掉")
	}
	// 就算这台的记录也丢了：帮手记得这个授权关掉过，一上线也会让这里关掉
	_ = cfg.update(func(c *ConfigData) error { *c = backup; c.GroupVer += 2; return nil })
	os.Remove(revokedPath())
	d.node.peers = map[string]*PeerView{"HLPA": {ID: "HLPA", Online: true, Info: &Info{Role: "helper", PairProto: pairProto,
		YourHelper: true, GrantProto: true, BoundSID: "s1", GroupVer: 8, MeshRevoked: []string{backup.MeshGrant}}}}
	d.reconcileHelpers(context.Background(), cfg.snapshot())
	if st := cfg.snapshot(); st.Mesh || st.GroupVer <= 9 {
		t.Fatalf("帮手说这个授权关掉过：应关掉并升版本，得到 %v %d", st.Mesh, st.GroupVer)
	}
}

// 合盖睡眠：授权按墙上时间算；时间往未来跳的记录也不认。
func TestMeshLeaseWallClock(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := &Config{ConfigData: ConfigData{Mesh: true, MeshGrant: "g", MeshSeen: time.Now().UTC().Add(-25 * time.Hour)}}
	confirmTestMesh(t, c)
	if c.meshLive() {
		t.Fatal("超过 24 小时应失效")
	}
	c.MeshSeen = time.Now().UTC().Add(time.Hour)
	if c.meshLive() {
		t.Fatal("记录的时间在未来：按失效处理")
	}
	c.MeshSeen = time.Now().UTC()
	if !c.meshLive() {
		t.Fatal("刚续过应有效")
	}
}

// 等确认超过 30 分钟：再收到名单也不能激活，而是作废这次配对。
func TestPendingExpiredListRejected(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "h", Role: "helper", MainID: "MAIN", BoundSID: "s1", PairPending: true,
		PairAt: time.Now().UTC().Add(-31 * time.Minute), Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	if code, _ := callAs(d.peerHelpers, Caller{ID: "MAIN"}, `{"ver":1,"sid":"s1","helpers":[]}`); code != 410 {
		t.Fatalf("应作废：%d", code)
	}
	if st := cfg.snapshot(); st.MainID != "" || st.PairPending {
		t.Fatal("作废后应回到没配对")
	}
}

// 派活只按稳定编号找电脑：原来那台不在了，名字对得上的别的电脑也不能收到。
func TestDispatchOnlyByStableID(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}, Helpers: []TrustedDevice{{ID: "nGONE1"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.node.peers = map[string]*PeerView{"nEVIL1": {ID: "nEVIL1", Name: "ngone1", Online: true, Info: readyInfo("x")}}
	if _, err := d.node.FindPeer("nGONE1"); err != nil {
		t.Skip("名字查找没碰上，换个名字构造")
	}
	if _, err := d.submitTo(context.Background(), "nGONE1", DispatchRequest{JobRequest: JobRequest{Agent: "codex", Prompt: "secret"}}); err == nil {
		t.Fatal("原来那台不在了，不应发给名字对得上的别的电脑")
	}
}

// 试跑没派出去：要显示原因和"再试一次"，不能一直"正在派"；再试沿用同一个编号。
func TestPairTestFailureIsVisible(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{},
		Helpers: []TrustedDevice{{ID: "HLPA"}},
		Pair:    &PairRecord{SID: "0badc0de", PairedID: "HLPA", Expires: time.Now().Add(time.Hour)}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	if _, err := d.startPairTest(context.Background(), "0badc0de", 0, "codex"); err == nil {
		t.Fatal("帮手不在线，应派不出去")
	}
	v := d.pairView(context.Background())
	tv, _ := v["test"].(map[string]any)
	if tv == nil || tv["status"] != "failed" || !strings.Contains(tv["error"].(string), "试跑没成功") {
		t.Fatalf("应显示失败原因：%v", v["test"])
	}
	d.startPairTest(context.Background(), "0badc0de", 1, "codex")
	if a := cfg.snapshot().Pair.TestAttempt; a != 1 {
		t.Fatalf("上一次没派出去，再试应沿用同一个编号，得到第 %d 次", a)
	}
	d.startPairTest(context.Background(), "0badc0de", 1, "claude")
	if a := cfg.snapshot().Pair.TestAttempt; a != 2 {
		t.Fatalf("换了 AI 应开新的一次，得到第 %d 次", a)
	}
}

func TestLegacySentRecordsAndRepoCreds(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	os.WriteFile(filepath.Join(dir, "sent.json"), []byte(`{"r9":"HLPA"}`), 0o600)
	if m := loadSentTo(); m["r9"].Computer != "HLPA" {
		t.Fatalf("老版本的派活记录应转过来：%v", m)
	}
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}, Helpers: []TrustedDevice{{ID: "HLPA"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	var posts int
	d.fakePost = func(string, any) error { posts++; return nil }
	if _, err := d.dispatch(context.Background(), DispatchRequest{JobRequest: JobRequest{Agent: "codex", Prompt: "新内容", RequestID: "r9"}}); err == nil || posts != 0 {
		t.Fatal("老版本留下的记录确认不了内容，不应把新内容发出去")
	}
	r := JobRequest{Agent: "codex", Prompt: "x", Repo: "https://" + "me:pw" + "@github.com/a/b"}
	if err := validate(&r); err == nil {
		t.Fatal("带口令的仓库地址应拒绝")
	}
}

func TestMeshLeaseExpires(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{Role: "helper", MainID: "MAIN", BoundSID: "s1", Mesh: true, MeshGrant: "g", MeshSeen: time.Now().UTC(), Group: []TrustedDevice{{ID: "HLP2"}}})
	confirmTestMesh(t, c)
	if !c.canAcceptFrom("HLP2") || !c.canDispatchTo("HLP2") {
		t.Fatal("刚收到名单时应能互派")
	}
	c.MeshSeen = time.Now().Add(-25 * time.Hour)
	if c.canAcceptFrom("HLP2") || c.canDispatchTo("HLP2") || !c.canAcceptFrom("MAIN") {
		t.Fatal("太久没联系上指挥电脑：帮手之间停止互派，指挥电脑的活照接")
	}
	at := "@"
	if !repoHasCreds("ssh://me:pw"+at+"host/x") || repoHasCreds("ssh://git"+at+"host/x") || repoHasCreds("git"+at+"github.com:a/b") {
		t.Fatal("ssh 地址里的口令应拒绝，普通用户名不算")
	}
}

func TestDispatchRetryMustMatch(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	first := DispatchRequest{Computer: "auto", JobRequest: JobRequest{Agent: "auto", Prompt: "算 2^100", RequestID: "r1"}}
	d.sentTo["r1"] = sentRec{Computer: "HLP2", Agent: "codex", Sum: reqSum(first), At: time.Now()}
	changed := first
	changed.Prompt = "删掉所有文件"
	if _, err := d.dispatch(context.Background(), changed); err == nil || !strings.Contains(err.Error(), "request_id") {
		t.Fatalf("同一个编号换了内容应拒绝，得到 %v", err)
	}
	other := first
	other.Computer = "imac"
	if _, err := d.dispatch(context.Background(), other); err == nil || !strings.Contains(err.Error(), "request_id") {
		t.Fatalf("同一个编号换了目标电脑应拒绝，得到 %v", err)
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
	for res, want := range map[string]string{
		"1,267,650,600,228,229,401,496,703,205,376": "ok", "`1267650600228229401496703205376`。": "ok",
		"42": "wrong", "12676506002282294014967032053760": "wrong", "-1267650600228229401496703205376": "wrong",
		"答案是 1267650600228229401496703205376": "wrong",
	} {
		if got := testVerdict(Job{Status: "done", Result: res}); got != want {
			t.Errorf("试跑结果 %q 应判为 %s，得到 %s", res, want, got)
		}
	}
	if testVerdict(Job{Status: "failed"}) != "failed" || testVerdict(Job{Status: "running"}) != "running" {
		t.Fatal("试跑状态判断不对")
	}
	cred := "https://" + "someone:pw" + "@github.com/a/b.git?x=1#frag"
	if got := cleanRepoURL(cred); got != "https://github.com/a/b" {
		t.Fatalf("仓库地址应去掉账号口令、问号和井号后面的部分，得到 %q", got)
	}
	if cleanRepoURL("git"+"@github.com:a/b") != "" || cleanRepoURL("https://x.com/a;rm -rf") != "" || cleanRepoURL("http://x.com/a") != "" ||
		cleanRepoURL("https://x.com") != "" {
		t.Fatal("只接受 https 的仓库地址，拒绝奇怪字符")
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

func TestAntigravityResultAndMigration(t *testing.T) {
	dir := t.TempDir()
	out := filepath.Join(dir, "x.out")
	os.WriteFile(out, []byte(`{"event":"init","conversation_id":"c"}
{"event":"result","result":{"status":"SUCCESS","response":"1267650600228229401496703205376\n","denied_actions":[{"action":"command","display_name":"Bash"}]}}
`), 0o600)
	res, warning, e := agyResult(context.Background(), out)
	if e != "" || res != pairAnswer || !strings.HasPrefix(warning, "已返回结果，但部分操作没有执行：") || testVerdict(Job{Status: "done", Result: res, Warning: warning}) != "ok" {
		t.Fatalf("试跑应答对并单独提醒：%q %q %q", res, warning, e)
	}
	c := tcfg(ConfigData{Schema: 5, Agents: []string{"codex", "claude"}})
	c.migrate()
	if !c.agentAllowed("antigravity") || c.Schema != configSchema {
		t.Fatal("老的默认设置升级后应打开 Antigravity")
	}
	c2 := tcfg(ConfigData{Schema: 5, Agents: []string{"codex"}})
	c2.migrate()
	if c2.agentAllowed("antigravity") {
		t.Fatal("用户自己改过的允许列表不应被动")
	}
	r := JobRequest{Agent: "antigravity", Prompt: "x"}
	if err := validate(&r); err != nil {
		t.Fatal(err)
	}
}

func TestOrcaProjectDoesNotTakeOverFolders(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	if err := os.Mkdir(filepath.Join(home, "HiveLAN-指挥"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := orcaMakeProject(context.Background()); err == nil || !strings.Contains(err.Error(), "不是 HiveLAN 建的") {
		t.Fatalf("用户自己的同名文件夹不能接管：%v", err)
	}
}

// round8 P0-1：v0.6.3 的旧备份（开着互派、没有授权编号）升级上来一律关掉，不能变成一次新的授权。
func TestOldBackupMeshMigratesOff(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	os.WriteFile(filepath.Join(dir, "config.json"), []byte(`{"schema":6,"role":"main","mesh":true,"group_ver":7,"helpers":[{"id":"HLPA"}]}`), 0o600)
	cfg, err := loadConfig()
	if err != nil {
		t.Fatal(err)
	}
	if st := cfg.snapshot(); st.Mesh || st.MeshGrant != "" || st.GroupVer <= 7 {
		t.Fatalf("旧备份里的互派应关掉：%v %q %d", st.Mesh, st.MeshGrant, st.GroupVer)
	}
}

// round8 P0-2：离线移除的帮手，恢复旧设置后也不能再收到活。
func TestRemovedHelperStaysRemovedAfterRestore(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}, Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.fakePost = func(string, any) error { return nil }
	backup := cfg.snapshot()
	if err := d.removeHelper(context.Background(), "HLPA", false); err != nil {
		t.Fatal(err)
	}
	_ = cfg.update(func(c *ConfigData) error { *c = backup; return nil }) // 恢复旧设置
	if cfg.canDispatchTo("HLPA") {
		t.Fatal("移除过的这次配对不能再派活")
	}
	_ = addRevoked("paired HLPA s2")                                                  // 用新邀请重新握手（finishPair 会先记下）
	_ = cfg.update(func(c *ConfigData) error { c.Helpers[0].SID = "s2"; return nil }) // 用新邀请重新加回来
	if !cfg.canDispatchTo("HLPA") {
		t.Fatal("重新配对（新的配对编号）后应能派活")
	}
}

// round9 P0-1：上一个测试版只把撤销记录写在 mesh-revoked 里，新文件还不存在时也要认。
func TestLegacyRevokedFileStillCounts(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	os.WriteFile(filepath.Join(dir, "mesh-revoked"), []byte("g-old\n"), 0o600)
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Mesh: true, MeshGrant: "g-old", GroupVer: 9, Projects: map[string]string{}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.meshCheckRevoked(readBindings())
	if cfg.snapshot().Mesh {
		t.Fatal("旧文件里记着关掉过的授权：应关掉")
	}
}

// round9 P0-2：恢复没有配对编号的更早备份，移除过的帮手不能派活，也不写进下发的名单。
func TestRemovedHelperWithoutSIDAndGroup(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}, Mesh: true, MeshGrant: "g",
		Helpers: []TrustedDevice{{ID: "HLPA", SID: "s2"}, {ID: "HLPB", SID: "s9"}}})
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.fakePost = func(string, any) error { return nil }
	if err := d.removeHelper(context.Background(), "HLPA", false); err != nil {
		t.Fatal(err)
	}
	_ = cfg.update(func(c *ConfigData) error { // 恢复更早、还没有配对编号的备份
		c.Helpers = []TrustedDevice{{ID: "HLPA"}, {ID: "HLPB", SID: "s9"}}
		return nil
	})
	if cfg.canDispatchTo("HLPA") {
		t.Fatal("没有配对编号的旧绑定：移除过就不能再派")
	}
	for _, h := range groupFor(cfg.snapshot()) {
		if h.ID == "HLPA" {
			t.Fatal("移除过的帮手不能写进下发给别的帮手的名单")
		}
	}
	// 旧网页不能删掉重新配对后的新绑定
	if err := d.removeHelper(context.Background(), "HLPB", false, "s-old"); !errors.Is(err, errStalePage) || !cfg.canDispatchTo("HLPB") {
		t.Fatalf("旧网页的移除应被拒绝：%v", err)
	}
}

// round9 P1-1：撤销记录读不了时，不派活，但也不删配对。
func TestRevokedUnreadableDoesNotUnpair(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("HIVELAN_HOME", dir)
	os.Mkdir(filepath.Join(dir, "revoked"), 0o700) // 是个文件夹：读不了
	cfg := tcfg(ConfigData{Name: "m", Role: "main", Projects: map[string]string{}, Helpers: []TrustedDevice{{ID: "HLPA", SID: "s1"}}})
	if cfg.canDispatchTo("HLPA") {
		t.Fatal("说不准时不派活")
	}
	if helperState("HLPA", "s1") != bindUnknown {
		t.Fatal("应是暂时说不准，不是已移除")
	}
}
