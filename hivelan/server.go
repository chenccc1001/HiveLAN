package main

// 后台：
//   本机接口 127.0.0.1:<web_port>：网页（一次性票据换会话）+ 命令行/MCP（口令文件，权限 600）
//   网络接口 hivelan-<名字>:7789：只给同一账号、并且被本机允许的 hivelan 电脑用

import (
	"bytes"
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
)

//go:embed web.html
var webHTML string

//go:embed app.js
var appJS string

type Daemon struct {
	cfg   *Config
	node  *Node
	jobs  *JobRunner
	token string

	mu        sync.Mutex
	tickets   map[string]time.Time // 一次性登录票据 → 过期时间
	sessions  map[string]time.Time // 网页会话 → 过期时间
	pending   map[string]Caller    // 想来派活、但还没被允许的电脑
	dismissed map[string]bool      // 主人点过「先不」的电脑（本次运行内不再问）
	peerJobs  map[string][]Job     // 各台电脑上"我派的活"的最后一次列表（掉线时显示）
	pair      *PairSession         // 指挥电脑：正在进行的"加一台电脑"
	pairFails int                  // 帮手：配对码错了几次
	sentTo    map[string]string    // request_id → 第一次选中的电脑编号：重试时固定发往同一台，避免两台各干一遍
}

func runDaemon() error {
	cfg, err := loadConfig()
	if err != nil {
		return err
	}
	// 先占住端口：它同时是"只能运行一个"的锁。占不到就直接退出，不碰口令文件和任务记录。
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", cfg.WebPort))
	if err != nil {
		return fmt.Errorf("端口 %d 被占用（HiveLAN 是不是已经在运行？）：%w", cfg.WebPort, err)
	}
	token, err := newLocalToken()
	if err != nil {
		return err
	}
	d := &Daemon{cfg: cfg, node: NewNode(cfg), jobs: NewJobRunner(cfg), token: token,
		tickets: map[string]time.Time{}, sessions: map[string]time.Time{}, pending: map[string]Caller{}, dismissed: map[string]bool{}, peerJobs: map[string][]Job{}, sentTo: map[string]string{}}

	log.Printf("HiveLAN %s 已启动：本机名字 %s，网页 http://127.0.0.1:%d", version, d.node.name, cfg.WebPort)
	go func() {
		// 网页先跑起来；连网放到后台，卡住时网页照样能打开、能看到原因
		go d.announceLAN() // 还没登录时也要能在局域网里被指挥电脑发现
		d.node.Start()
		if d.node.client() == nil {
			return
		}
		pl, err := d.node.ListenPeers()
		if err != nil {
			d.node.setErr("网络监听失败：" + err.Error())
			return
		}
		go d.loop()
		log.Println(http.Serve(pl, d.peerHandler()))
	}()
	srv := &http.Server{Handler: d.localHandler(), ReadHeaderTimeout: 10 * time.Second}
	return srv.Serve(ln)
}

func (d *Daemon) loop() {
	wasLoggedIn := false
	for {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		d.node.poll(ctx)
		st := d.node.Status()
		if st.State == "needs_login" && wasLoggedIn {
			log.Print("登录失效了，需要重新登录（打开网页）")
		}
		if st.State == "running" {
			if !wasLoggedIn {
				log.Printf("已登录：%s", st.Account)
			}
			d.node.RefreshPeers(ctx)
			d.pairTick(ctx)
		}
		wasLoggedIn = st.State == "running"
		cancel()
		time.Sleep(3 * time.Second)
	}
}

// addPending 记下"想来派活"的电脑；最多记 20 台，防止被刷。
func (d *Daemon) addPending(c Caller) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.dismissed[c.ID] {
		return
	}
	if _, ok := d.pending[c.ID]; !ok && len(d.pending) >= 20 {
		return
	}
	d.pending[c.ID] = c
}

// knock 请对方电脑把"我想来派活"显示给它的主人。返回对方是否已经允许。
func (d *Daemon) knock(ctx context.Context, key string) (bool, error) {
	p, err := d.node.FindPeer(key)
	if err != nil {
		return false, err
	}
	req, _ := http.NewRequestWithContext(ctx, "POST", "http://"+p.Addr+"/peer/knock", strings.NewReader("{}"))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-HiveLAN-Peer", "1")
	resp, err := d.node.PeerClient(10 * time.Second).Do(req)
	if err != nil {
		return false, errors.New("连不上 " + p.Name + "：" + shortErr(err))
	}
	var out struct {
		Trusted bool `json:"trusted"`
	}
	return out.Trusted, readJSON(resp, &out)
}

// knockUntrusted 派活失败时，替用户向"在线但还没允许我"的电脑敲门，返回敲过的电脑名。
func (d *Daemon) knockUntrusted(ctx context.Context, where string) []string {
	where = strings.ToLower(strings.TrimSpace(where))
	var names []string
	for _, c := range d.computers() {
		if c.Self || !c.Online || c.Info == nil || c.Info.TrustsYou {
			continue
		}
		short := strings.TrimPrefix(c.Name, hostPrefix)
		if where != "" && where != "auto" && where != strings.ToLower(short) && where != strings.ToLower(c.Name) && where != strings.ToLower(c.ID) {
			continue
		}
		if _, err := d.knock(ctx, c.ID); err == nil {
			names = append(names, short)
		}
	}
	return names
}

func (d *Daemon) selfCaller() Caller {
	id := d.node.Status().SelfID
	if id == "" {
		id = "local"
	}
	return Caller{ID: id, Name: d.node.name}
}

// ================= 网络接口（给别的电脑） =================

func (d *Daemon) peerHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /peer/info", func(w http.ResponseWriter, r *http.Request) {
		c := callerOf(r)
		// 没设角色（老用法）时：新电脑第一次出现就自动问主人"允许吗"。
		// 指挥电脑不接活、帮手的名单由指挥电脑管，都不弹这个提示。
		if !d.cfg.isTrusted(c.ID) {
			if role, _, _, _ := d.cfg.roleInfo(); role == "" {
				d.addPending(c)
			}
			// 还没被允许：只告诉对方名字和"还没允许"，不透露机器情况和项目名
			role, mainID, code, _ := d.cfg.roleInfo()
			writeJSON(w, 200, Info{ID: d.node.Status().SelfID, Name: d.node.name, Version: version, OS: osName(), TrustsYou: false,
				Role: role, Awaiting: role == "helper" && mainID == "" && code != "", Time: time.Now()})
			return
		}
		writeJSON(w, 200, localInfo(d.cfg, d.jobs, d.node.Status().SelfID, &c))
	})
	mux.HandleFunc("POST /peer/jobs", func(w http.ResponseWriter, r *http.Request) {
		c := callerOf(r)
		if !d.cfg.isTrusted(c.ID) {
			d.addPending(c)
			writeErr(w, 403, "这台电脑还没允许你派活：请在它的 HiveLAN 网页上点「允许」")
			return
		}
		var req JobRequest
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req); err != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		j, err := d.jobs.Submit(req, c, localInfo(d.cfg, d.jobs, d.node.Status().SelfID, &c))
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, j)
	})
	// 敲门：还没被允许的电脑请求"让我来派活"，主人在网页/命令行上看到提示后点允许。
	mux.HandleFunc("POST /peer/knock", func(w http.ResponseWriter, r *http.Request) {
		c := callerOf(r)
		if d.cfg.isTrusted(c.ID) {
			writeJSON(w, 200, map[string]any{"ok": true, "trusted": true})
			return
		}
		d.mu.Lock()
		delete(d.dismissed, c.ID)
		d.mu.Unlock()
		d.addPending(c)
		writeJSON(w, 200, map[string]any{"ok": true, "trusted": false})
	})
	mux.HandleFunc("POST /peer/pair", d.peerPair)
	mux.HandleFunc("POST /peer/helpers", d.peerHelpers)
	mux.HandleFunc("POST /peer/agent-login", d.peerAgentLogin)
	mux.HandleFunc("GET /peer/jobs", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.jobs.List(callerOf(r).ID, 30))
	})
	mux.HandleFunc("GET /peer/jobs/{id}", func(w http.ResponseWriter, r *http.Request) {
		if j, ok := d.jobs.Get(r.PathValue("id"), callerOf(r).ID, true); ok {
			writeJSON(w, 200, j)
			return
		}
		writeErr(w, 404, "没有这个活（或者不是你派的）")
	})
	mux.HandleFunc("POST /peer/jobs/{id}/cancel", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		if _, ok := d.jobs.Get(id, callerOf(r).ID, false); !ok {
			writeErr(w, 404, "没有这个活（或者不是你派的）")
			return
		}
		ok := d.jobs.Cancel(id)
		writeJSON(w, 200, map[string]any{"ok": ok, "message": map[bool]string{true: "正在停止", false: "这个活已经结束了"}[ok]})
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// 只认 HiveLAN 自己的请求：带专用请求头、不带浏览器的 Origin、写操作必须是 JSON
		if r.Header.Get("X-HiveLAN-Peer") != "1" || r.Header.Get("Origin") != "" {
			writeErr(w, 403, "不是 HiveLAN 的请求")
			return
		}
		if r.Method == "POST" && !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
			writeErr(w, 415, "只接受 JSON")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		c, err := d.node.identify(ctx, r.RemoteAddr)
		cancel()
		if err != nil {
			writeErr(w, 403, err.Error())
			return
		}
		// /peer/info 对同账号开放（用来显示卡片和"需要允许"），其余要先被允许
		open := r.URL.Path == "/peer/info" || r.URL.Path == "/peer/pair" || r.URL.Path == "/peer/knock" || (r.Method == "POST" && r.URL.Path == "/peer/jobs")
		if !open && !d.cfg.isTrusted(c.ID) {
			writeErr(w, 403, "这台电脑还没允许你派活")
			return
		}
		mux.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), callerKey{}, c)))
	})
}

type callerKey struct{}

func callerOf(r *http.Request) Caller { c, _ := r.Context().Value(callerKey{}).(Caller); return c }

// ================= 选电脑、派活 =================

type Computer struct {
	ID        string    `json:"id"`
	Name      string    `json:"name"`
	Self      bool      `json:"self"`
	Online    bool      `json:"online"`
	Stale     bool      `json:"stale"`
	Info      *Info     `json:"info,omitempty"`
	Error     string    `json:"error,omitempty"`
	LatencyMs int64     `json:"latency_ms"`
	Trusted   bool      `json:"trusted"` // 本机是否允许它来派活
	Updated   time.Time `json:"updated"`
}

func (d *Daemon) computers() []Computer {
	self := localInfo(d.cfg, d.jobs, d.node.Status().SelfID, nil)
	out := []Computer{{ID: self.ID, Name: self.Name, Self: true, Online: true, Info: &self, Updated: time.Now()}}
	for _, p := range d.node.Peers() {
		out = append(out, Computer{ID: p.ID, Name: p.Name, Online: p.Online, Stale: p.Stale, Info: p.Info, Error: p.Error,
			LatencyMs: p.LatencyMs, Trusted: d.cfg.isTrusted(p.ID), Updated: p.Updated})
	}
	return out
}

type DispatchRequest struct {
	Computer           string `json:"computer"`                       // auto（默认，只挑别的电脑）/ local / 电脑名或编号
	AllowLocalFallback bool   `json:"allow_local_fallback,omitempty"` // auto 时别的电脑都不行，是否允许用本机
	JobRequest
}

// pick 按顺序判断：要求的位置 → 能不能用（允许、在线、agent、容量）→ 最后才比忙闲。
func pick(cs []Computer, req *DispatchRequest) (Computer, string, error) {
	where := strings.ToLower(strings.TrimSpace(req.Computer))
	if where == "" {
		where = "auto"
	}
	agents := []string{strings.ToLower(req.Agent)}
	if req.Agent == "" || strings.EqualFold(req.Agent, "auto") {
		agents = []string{"codex", "claude"}
	}
	var pool []Computer
	switch where {
	case "auto":
		for _, c := range cs {
			if !c.Self {
				pool = append(pool, c)
			}
		}
	case "local", "self", "this":
		for _, c := range cs {
			if c.Self {
				pool = append(pool, c)
			}
		}
	default:
		var peers []*PeerView
		for i := range cs {
			peers = append(peers, &PeerView{ID: cs[i].ID, Name: cs[i].Name})
		}
		p, err := findPeerIn(peers, where)
		if err != nil {
			return Computer{}, "", err
		}
		for _, c := range cs {
			if c.ID == p.ID && c.Name == p.Name {
				pool = append(pool, c)
			}
		}
	}
	type cand struct {
		c     Computer
		agent string
		score float64
	}
	var cands []cand
	var why []string
	for _, c := range pool {
		short := strings.TrimPrefix(c.Name, hostPrefix)
		if !c.Online || c.Info == nil {
			why = append(why, short+"：不在线")
			continue
		}
		if !c.Info.TrustsYou {
			why = append(why, short+"：还没允许你派活")
			continue
		}
		if req.Project != "" && !slices.Contains(c.Info.Projects, req.Project) {
			why = append(why, short+"：没有登记项目 "+req.Project)
			continue
		}
		for _, a := range agents {
			if ok, reason := c.Info.usable(a); ok {
				cands = append(cands, cand{c, a, busyScore(c.Info)})
				break
			} else if len(agents) == 1 || a == agents[len(agents)-1] {
				why = append(why, short+"："+reason)
			}
		}
	}
	if len(cands) == 0 {
		if where == "auto" && req.AllowLocalFallback {
			req.Computer, req.AllowLocalFallback = "local", false
			return pick(cs, req)
		}
		if len(pool) == 0 && where == "auto" {
			return Computer{}, "", errors.New("还没有别的电脑：在另一台电脑上装 HiveLAN，登录同一个账号")
		}
		return Computer{}, "", errors.New("暂时没有能接这个活的电脑。" + strings.Join(why, "；"))
	}
	sort.SliceStable(cands, func(i, j int) bool { return cands[i].score < cands[j].score })
	return cands[0].c, cands[0].agent, nil
}

func (d *Daemon) dispatch(ctx context.Context, req DispatchRequest) (Job, error) {
	if req.RequestID != "" {
		d.mu.Lock()
		if id, ok := d.sentTo[req.RequestID]; ok {
			req.Computer, req.AllowLocalFallback = id, false
		}
		d.mu.Unlock()
	}
	target, agent, err := pick(d.computers(), &req)
	if err != nil {
		if where := strings.ToLower(req.Computer); where != "local" && where != "self" && where != "this" {
			if names := d.knockUntrusted(ctx, req.Computer); len(names) > 0 {
				err = errors.New(err.Error() + "。已经替你向 " + strings.Join(names, "、") + " 发了请求：到那台电脑的 HiveLAN 网页上点「允许」，或在那台电脑上运行 hivelan allow " + strings.TrimPrefix(d.node.name, hostPrefix))
			}
		}
		return Job{}, err
	}
	req.Agent = agent
	if req.RequestID != "" {
		d.mu.Lock()
		if len(d.sentTo) > 2000 {
			clear(d.sentTo)
		}
		d.sentTo[req.RequestID] = map[bool]string{true: "local", false: target.ID}[target.Self]
		d.mu.Unlock()
	}
	if target.Self {
		self := d.selfCaller()
		j, err := d.jobs.Submit(req.JobRequest, self, localInfo(d.cfg, d.jobs, self.ID, nil))
		j.ComputerID = "local"
		return j, err
	}
	p, err := d.node.FindPeer(target.ID)
	if err != nil {
		return Job{}, err
	}
	body, _ := json.Marshal(req.JobRequest)
	hreq, _ := http.NewRequestWithContext(ctx, "POST", "http://"+p.Addr+"/peer/jobs", bytes.NewReader(body))
	hreq.Header.Set("Content-Type", "application/json")
	hreq.Header.Set("X-HiveLAN-Peer", "1")
	resp, err := d.node.PeerClient(20 * time.Second).Do(hreq)
	if err != nil {
		return Job{}, errors.New("连不上 " + p.Name + "：" + shortErr(err) + "。这个活可能没派出去，也可能已经派出去了；用同一个 request_id 重试会发往同一台电脑，不会重复干。")
	}
	var j Job
	err = readJSON(resp, &j)
	j.ComputerID, j.Computer = p.ID, p.Name // 以后查进度、取消都用这台电脑的稳定编号
	return j, err
}

// isSelf：任务里的 computer_id 是 "local" 或本机稳定编号时就是本机。电脑名只在没有别的电脑重名时才算。
func (d *Daemon) isSelf(key string) bool {
	k := strings.ToLower(key)
	if k == "" || k == "local" || (d.node.Status().SelfID != "" && strings.EqualFold(key, d.node.Status().SelfID)) {
		return true
	}
	if k != d.node.name && hostPrefix+k != d.node.name {
		return false
	}
	for _, p := range d.node.Peers() {
		if p.Name == d.node.name || strings.HasPrefix(p.Name, d.node.name+"-") {
			return false // 有别的电脑也叫这个名字：必须用编号
		}
	}
	return true
}

func (d *Daemon) job(ctx context.Context, computer, id string) (Job, error) {
	if d.isSelf(computer) {
		if j, ok := d.jobs.Get(id, "", true); ok {
			j.ComputerID = "local"
			return j, nil
		}
		return Job{}, errors.New("这台电脑上没有这个活")
	}
	p, err := d.node.FindPeer(computer)
	if err != nil {
		return Job{}, err
	}
	var j Job
	if err := getJSON(ctx, d.node.PeerClient(15*time.Second), "http://"+p.Addr+"/peer/jobs/"+url.PathEscape(id), &j); err != nil {
		return Job{}, fmt.Errorf("查不到（%s）：%s", p.Name, shortErr(err))
	}
	j.ComputerID, j.Computer = p.ID, p.Name
	return j, nil
}

type JobView struct {
	Job
	Direction string `json:"direction"` // out：我派出去的 / in：别的电脑派给我的 / local：本机
	Stale     bool   `json:"stale"`     // 那台电脑现在连不上，状态可能已经变了
}

func (d *Daemon) allJobs(ctx context.Context) []JobView {
	selfID := d.selfCaller().ID
	var all []JobView
	for _, j := range d.jobs.List("", 30) {
		j.ComputerID = "local"
		dir := "in"
		if j.FromID == selfID || j.FromID == "local" {
			dir = "local"
		}
		all = append(all, JobView{Job: j, Direction: dir})
	}
	for _, p := range d.node.Peers() {
		var js []Job
		stale := true
		if p.Online && d.peerTrustsMe(p) {
			if getJSON(ctx, d.node.PeerClient(5*time.Second), "http://"+p.Addr+"/peer/jobs", &js) == nil {
				stale = false
				d.mu.Lock()
				d.peerJobs[p.ID] = js
				d.mu.Unlock()
			}
		}
		if stale {
			d.mu.Lock()
			js = d.peerJobs[p.ID]
			d.mu.Unlock()
		}
		for _, j := range js {
			j.ComputerID, j.Computer = p.ID, p.Name
			all = append(all, JobView{Job: j, Direction: "out", Stale: stale && j.active()})
		}
	}
	sort.Slice(all, func(i, j int) bool { return all[i].Created.After(all[j].Created) })
	if all == nil {
		all = []JobView{} // 网页要的是 []，不是 null
	}
	if len(all) > 40 {
		all = all[:40]
	}
	return all
}

func (d *Daemon) peerTrustsMe(p *PeerView) bool { return p.Info != nil && p.Info.TrustsYou }

// ================= 本机接口（给网页、命令行、MCP） =================

const sessionCookie = "hivelan_session"

func (d *Daemon) newTicket() string {
	t := randHex(16)
	d.mu.Lock()
	d.tickets[t] = time.Now().Add(60 * time.Second)
	d.mu.Unlock()
	return t
}

func (d *Daemon) redeemTicket(t string) (string, bool) {
	d.mu.Lock()
	defer d.mu.Unlock()
	exp, ok := d.tickets[t]
	delete(d.tickets, t) // 一次性
	if !ok || time.Now().After(exp) {
		return "", false
	}
	s := randHex(24)
	d.sessions[s] = time.Now().Add(7 * 24 * time.Hour)
	return s, true
}

func (d *Daemon) validSession(r *http.Request) bool {
	c, err := r.Cookie(sessionCookie)
	if err != nil {
		return false
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	exp, ok := d.sessions[c.Value]
	return ok && time.Now().Before(exp)
}

func (d *Daemon) localHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		if !d.validSession(r) {
			w.WriteHeader(401)
			io.WriteString(w, `<!doctype html><meta charset="utf-8"><title>HiveLAN</title><body style="font:16px -apple-system,sans-serif;max-width:560px;margin:60px auto;line-height:1.7">
<h2>🐝 请从 HiveLAN 打开这个页面</h2><p>为了安全，这个页面要通过 HiveLAN 打开。在终端里运行：</p><pre style="background:#f3f4f6;padding:12px;border-radius:8px">hivelan open</pre><p>会自动打开浏览器并登录到这个页面。</p></body>`)
			return
		}
		io.WriteString(w, webHTML)
	})
	mux.HandleFunc("GET /app.js", func(w http.ResponseWriter, r *http.Request) {
		if !d.validSession(r) {
			http.Error(w, "unauthorized", 401)
			return
		}
		w.Header().Set("Content-Type", "text/javascript; charset=utf-8")
		io.WriteString(w, appJS)
	})
	mux.HandleFunc("GET /login", func(w http.ResponseWriter, r *http.Request) {
		s, ok := d.redeemTicket(r.URL.Query().Get("t"))
		if !ok {
			http.Error(w, "这个链接已经用过或过期了，请重新运行 hivelan open", 401)
			return
		}
		http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: s, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: 7 * 24 * 3600})
		http.Redirect(w, r, "/", http.StatusSeeOther)
	})
	mux.HandleFunc("POST /api/ticket", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-HiveLAN-Token") != d.token { // 只有命令行（能读口令文件的本人）能要票据
			writeErr(w, 401, "缺少本机口令")
			return
		}
		writeJSON(w, 200, map[string]string{"ticket": d.newTicket()})
	})
	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) {
		d.mu.Lock()
		var pending []Caller
		for _, c := range d.pending {
			if !d.cfg.isTrusted(c.ID) {
				pending = append(pending, c)
			}
		}
		d.mu.Unlock()
		d.cfg.mu.Lock()
		trusted := append([]TrustedDevice(nil), d.cfg.Trusted...)
		projects := map[string]string{}
		for k, v := range d.cfg.Projects {
			projects[k] = v
		}
		d.cfg.mu.Unlock()
		role, mainID, _, helpers := d.cfg.roleInfo()
		writeJSON(w, 200, map[string]any{"net": d.node.Status(), "name": d.node.name, "version": version,
			"computers": d.computers(), "pending": pending, "trusted": trusted, "projects": projects, "paused": d.cfg.isPaused(),
			"role": role, "main_id": mainID, "helpers": helpers})
	})
	mux.HandleFunc("GET /api/pair", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.pairView(r.Context()))
	})
	mux.HandleFunc("POST /api/pair/new", func(w http.ResponseWriter, r *http.Request) {
		if _, err := d.newPair(); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, d.pairView(r.Context()))
	})
	mux.HandleFunc("POST /api/pair/cancel", func(w http.ResponseWriter, r *http.Request) {
		d.mu.Lock()
		d.pair = nil
		d.mu.Unlock()
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("POST /api/pair/test", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			Retry bool `json:"retry"`
		}
		_ = json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q)
		s := d.pairSnapshot()
		if s == nil || s.PairedID == "" {
			writeErr(w, 409, "还没配对好")
			return
		}
		if s.TestID != "" && !q.Retry { // 网页刷新、重复点：不重复派
			writeJSON(w, 200, d.pairView(r.Context()))
			return
		}
		j, err := d.dispatch(r.Context(), DispatchRequest{Computer: s.PairedID, JobRequest: JobRequest{Agent: "auto",
			Prompt: "用 python 计算 2 的 100 次方，只回复这个数字。", RequestID: "pairtest-" + normCode(s.Code) + "-" + randHex(3)}})
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		d.mu.Lock()
		if d.pair != nil && d.pair.Code == s.Code {
			d.pair.TestID = j.ID
		}
		d.mu.Unlock()
		writeJSON(w, 200, d.pairView(r.Context()))
	})
	mux.HandleFunc("POST /api/pair/agent-login", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			Agent string `json:"agent"`
		}
		_ = json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q)
		s := d.pairSnapshot()
		if s == nil || s.PairedID == "" {
			writeErr(w, 409, "还没配对好")
			return
		}
		p, err := d.node.FindPeer(s.PairedID)
		if err != nil {
			writeErr(w, 404, err.Error())
			return
		}
		body, _ := json.Marshal(q)
		req, _ := http.NewRequestWithContext(r.Context(), "POST", "http://"+p.Addr+"/peer/agent-login", bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-HiveLAN-Peer", "1")
		resp, err := d.node.PeerClient(30 * time.Second).Do(req)
		if err != nil {
			writeErr(w, 502, "连不上 "+p.Name+"："+shortErr(err))
			return
		}
		var out struct {
			URL  string `json:"url"`
			Code string `json:"code"`
		}
		if err := readJSON(resp, &out); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		if !strings.HasPrefix(out.URL, "https://") {
			writeErr(w, 502, "那台电脑给的登录网址不对")
			return
		}
		writeJSON(w, 200, out)
	})
	mux.HandleFunc("GET /api/jobs", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.allJobs(r.Context()))
	})
	mux.HandleFunc("GET /api/jobs/{computer}/{id}", func(w http.ResponseWriter, r *http.Request) {
		j, err := d.job(r.Context(), r.PathValue("computer"), r.PathValue("id"))
		if err != nil {
			writeErr(w, 404, err.Error())
			return
		}
		writeJSON(w, 200, j)
	})
	mux.HandleFunc("POST /api/dispatch", func(w http.ResponseWriter, r *http.Request) {
		var req DispatchRequest
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req); err != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		j, err := d.dispatch(r.Context(), req)
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, j)
	})
	mux.HandleFunc("POST /api/jobs/{computer}/{id}/cancel", func(w http.ResponseWriter, r *http.Request) {
		c, id := r.PathValue("computer"), r.PathValue("id")
		if d.isSelf(c) {
			ok := d.jobs.Cancel(id)
			writeJSON(w, 200, map[string]any{"ok": ok, "message": map[bool]string{true: "正在停止", false: "这个活已经结束了"}[ok]})
			return
		}
		p, err := d.node.FindPeer(c)
		if err != nil {
			writeErr(w, 404, err.Error())
			return
		}
		req, _ := http.NewRequestWithContext(r.Context(), "POST", "http://"+p.Addr+"/peer/jobs/"+url.PathEscape(id)+"/cancel", strings.NewReader("{}"))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-HiveLAN-Peer", "1")
		resp, err := d.node.PeerClient(10 * time.Second).Do(req)
		if err != nil {
			writeErr(w, 502, "连不上 "+p.Name+"，没能取消："+shortErr(err))
			return
		}
		var out map[string]any
		if err := readJSON(resp, &out); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, out)
	})
	mux.HandleFunc("POST /api/trust", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			ID    string `json:"id"`
			Allow bool   `json:"allow"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q) != nil || q.ID == "" {
			writeErr(w, 400, "请求格式不对")
			return
		}
		name := q.ID
		for _, c := range d.computers() {
			if c.ID == q.ID {
				name = c.Name
			}
		}
		d.mu.Lock()
		if c, ok := d.pending[q.ID]; ok {
			name = c.Name
		}
		delete(d.pending, q.ID)
		if q.Allow {
			delete(d.dismissed, q.ID)
		} else {
			d.dismissed[q.ID] = true
		}
		d.mu.Unlock()
		var err error
		if q.Allow {
			err = d.cfg.trust(q.ID, name)
		} else {
			err = d.cfg.untrust(q.ID)
		}
		if err != nil {
			writeErr(w, 500, "保存设置失败："+err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("POST /api/knock", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			ID string `json:"id"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q) != nil || q.ID == "" {
			writeErr(w, 400, "请求格式不对")
			return
		}
		trusted, err := d.knock(r.Context(), q.ID)
		if err != nil {
			writeErr(w, 502, err.Error())
			return
		}
		writeJSON(w, 200, map[string]any{"ok": true, "trusted": trusted})
	})
	mux.HandleFunc("POST /api/pause", func(w http.ResponseWriter, r *http.Request) {
		var q struct{ Paused bool }
		if json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&q) != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		if err := d.cfg.setPaused(q.Paused); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("POST /api/projects", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			Name   string `json:"name"`
			Dir    string `json:"dir"`
			Remove bool   `json:"remove"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q) != nil || !projectRe.MatchString(q.Name) {
			writeErr(w, 400, "项目名只能用字母、数字、汉字和 ._-")
			return
		}
		if err := d.setProject(q.Name, q.Dir, q.Remove); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("POST /api/recheck", func(w http.ResponseWriter, r *http.Request) {
		forgetLoginStatus()
		writeJSON(w, 200, map[string]bool{"ok": true})
	})

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
		h.Set("X-Frame-Options", "DENY")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Cache-Control", "no-store")
		// 防 DNS 重绑定：只认 127.0.0.1 / localhost
		host := r.Host
		if hh, _, err := net.SplitHostPort(host); err == nil {
			host = hh
		}
		if host != "127.0.0.1" && host != "localhost" {
			writeErr(w, 403, "只能从本机访问")
			return
		}
		if strings.HasPrefix(r.URL.Path, "/api/") && r.URL.Path != "/api/ticket" {
			byToken := r.Header.Get("X-HiveLAN-Token") == d.token
			// 网页：会话 cookie（SameSite=Strict）+ 专用请求头（别的网站发不出来）
			byWeb := d.validSession(r) && r.Header.Get("X-HiveLAN-UI") == "1"
			if !byToken && !byWeb {
				writeErr(w, 401, "请从 HiveLAN 打开（hivelan open）")
				return
			}
		}
		// 正在接活的 agent 只能查看，不能派活、改允许名单、登记项目、暂停或开网页
		if r.Header.Get("X-HiveLAN-Job") != "" && (r.Method != "GET" || r.URL.Path == "/api/ticket") {
			writeErr(w, 403, "正在接活的 agent 只能查看，不能派活或改设置")
			return
		}
		mux.ServeHTTP(w, r)
	})
}

// pairView：网页"加一台电脑"需要的全部状态，网页据此自动打勾。
func (d *Daemon) pairView(ctx context.Context) map[string]any {
	out := map[string]any{"active": false}
	s := d.pairSnapshot()
	if s == nil {
		return out
	}
	say, cmd := d.installSentence(s.Code)
	out["active"], out["code"], out["say"], out["cmd"], out["expires"] = true, s.Code, say, cmd, s.Expires
	if s.Found != nil {
		out["found"] = s.Found
	}
	if s.PairedID != "" {
		out["paired"] = map[string]string{"id": s.PairedID, "name": s.PairedName}
		for _, c := range d.computers() {
			if c.ID == s.PairedID {
				out["computer"] = c
			}
		}
	}
	if s.TestID != "" {
		if j, err := d.job(ctx, s.PairedID, s.TestID); err == nil {
			out["test"] = map[string]any{"status": j.Status, "result": j.Result, "error": j.Error, "agent": j.Req.Agent}
		}
	}
	return out
}

func (d *Daemon) setProject(name, dir string, remove bool) error {
	if !remove {
		if strings.HasPrefix(dir, "~/") {
			home, _ := os.UserHomeDir()
			dir = home + dir[1:]
		}
		st, err := os.Stat(dir)
		if err != nil || !st.IsDir() {
			return errors.New("这台电脑上没有这个文件夹：" + dir)
		}
	}
	return d.cfg.update(func(c *Config) error {
		if remove {
			delete(c.Projects, name)
		} else {
			c.Projects[name] = dir
		}
		return nil
	})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}

// ================= 命令行和 MCP 用的本机客户端 =================

type localClient struct {
	base, token string
	hc          *http.Client
	extra       map[string]string
}

func newLocalClient() (*localClient, error) {
	cfg, err := loadConfig()
	if err != nil {
		return nil, err
	}
	b, err := os.ReadFile(stateDir() + "/token")
	if err != nil {
		return nil, errors.New("HiveLAN 还没运行过：先运行 hivelan up")
	}
	return &localClient{base: fmt.Sprintf("http://127.0.0.1:%d", cfg.WebPort), token: strings.TrimSpace(string(b)),
		hc: &http.Client{Timeout: 45 * time.Second}, extra: jobMarker()}, nil
}

// jobMarker：在"接活"环境里运行的命令行和 MCP，都带上标记，后台据此拒绝再往外派活。
func jobMarker() map[string]string {
	m := map[string]string{}
	if j := os.Getenv("HIVELAN_JOB"); j != "" {
		m["X-HiveLAN-Job"] = j
	} else if insideJob() {
		m["X-HiveLAN-Job"] = "cwd"
	}
	return m
}

func (c *localClient) call(method, path string, in, out any) error {
	var body io.Reader
	if in != nil {
		b, _ := json.Marshal(in)
		body = bytes.NewReader(b)
	}
	req, _ := http.NewRequest(method, c.base+path, body)
	req.Header.Set("X-HiveLAN-Token", c.token)
	req.Header.Set("Content-Type", "application/json")
	for k, v := range c.extra {
		req.Header.Set(k, v)
	}
	resp, err := c.hc.Do(req)
	if err != nil {
		return errors.New("连不上本机的 HiveLAN 后台（运行 hivelan up 了吗？）")
	}
	return readJSON(resp, out)
}
