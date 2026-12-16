package main

// 后台：
//   本机接口 127.0.0.1:<web_port>：网页（一次性票据换会话）+ 命令行/MCP（口令文件，权限 600）
//   网络接口 hivelan-<名字>:7789：只给同一账号、并且被本机允许的 hivelan 电脑用

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/subtle"
	_ "embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

//go:embed web.html
var webHTML string

//go:embed app.js
var appJS string

type Daemon struct {
	dispatchClient func(time.Duration) *http.Client

	cfg   *Config
	node  *Node
	jobs  *JobRunner
	token string

	draining   bool
	operations int

	mu          sync.Mutex
	tickets     map[string]time.Time            // 一次性登录票据 → 过期时间
	sessions    map[string]webSession           // 网页会话
	peerJobs    map[string][]Job                // 各台电脑上"我派的活"的最后一次列表（掉线时显示）
	found       *LANFound                       // 指挥电脑：局域网里发现的、还没登录的新电脑
	expiredAt   time.Time                       // 指挥电脑：上一个邀请过期作废的时间（网页据此说明"邀请过期了"）
	testMu      sync.Mutex                      // 试跑一次只处理一个请求
	meshBlocked atomic.Bool                     // 用户关了互派（或发现旧授权）：这次运行里不再下发"开着"，存没存上都一样
	meshMu      sync.Mutex                      // 开关互派、自动关闭、重试保存：一次只做一件
	closeVer    atomic.Int64                    // 关闭名单用的版本号（比这里和已知帮手的都高）：设置存不上时也能让帮手收下
	chal        map[string]pairChal             // 帮手：配对握手进行到一半的
	pairFails   map[string]int                  // 帮手：每台电脑配对校验错了几次
	legacyClose map[string]int64                // 旧帮手最后一次被要求关闭的版本，按配对区分
	syncAt      map[string]time.Time            // 指挥电脑：上次给这台帮手推名单的时间
	sentTo      map[string]sentRec              // request_id → 派到哪台、用哪个 AI、内容摘要：重试时原样发往同一台，避免两台各干一遍
	relay       *relayLogin                     // 指挥电脑：正在替帮手登录 Codex（刷新网页也还在）
	fakePost    func(path string, in any) error // 只给测试用：代替真的网络请求
	sending     map[string]bool                 // 正在派的 request_id：同时来两次，第二次等第一次的结果

	installID         string
	historyIncomplete bool
	isolated          bool

	history    requestLog        // 长期凭证及其校验摘要
	webPending map[string]string // 网页待确认摘要 → 原编号
	webSending map[string]string // 正在派的网页摘要 → 编号
	lanOnce    sync.Once
	loginMu    sync.Mutex
	login      *loginProc
}

func newDaemon(cfg *Config, node *Node, jobs *JobRunner) *Daemon {
	d := &Daemon{dispatchClient: node.PeerClient, cfg: cfg, node: node, jobs: jobs, tickets: map[string]time.Time{}, sessions: map[string]webSession{},
		peerJobs: map[string][]Job{}, chal: map[string]pairChal{}, pairFails: map[string]int{}, syncAt: map[string]time.Time{},
		webSending: map[string]string{}, sending: map[string]bool{}}
	d.installID = installIdentity()
	d.webPending = map[string]string{}
	d.loadReceipts()
	return d
}

func runDaemon() error {
	cfg, err := loadConfig()
	if err != nil {
		return err
	}
	cfg.maintenance = installPending()
	// 先占住端口：它同时是"只能运行一个"的锁。占不到就直接退出，不碰口令文件和任务记录。
	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", cfg.WebPort))
	if err != nil {
		return fmt.Errorf("端口 %d 被占用（HiveLAN 是不是已经在运行？）：%w", cfg.WebPort, err)
	}
	jobs := NewJobRunner(cfg)
	token, err := newLocalToken()
	if err != nil {
		return err
	}
	d := newDaemon(cfg, NewNode(cfg), jobs)
	d.token = token
	if cfg.Role == "main" {
		d.startLAN()
	}

	log.Printf("HiveLAN %s 已启动：本机名字 %s，网页 http://127.0.0.1:%d", version, d.node.name, cfg.WebPort)
	go func() { // 本机的过期清理不依赖联网：网络起不来时，过期的邀请、超时的配对照样清掉
		for {
			if d.beginOperation() {
				d.helperTick()
				d.endOperation()
			}
			time.Sleep(5 * time.Second)
		}
	}()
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
			before := d.cfg.snapshot()
			if d.node.RefreshPeers(ctx) && d.beginOperation() {
				// 刷新和补发不共享超时，每台帮手从实际发起请求时计时。
				if before.Role == "main" {
					d.reconcileHelpers(context.Background(), before)
				}
				d.pairTick(context.Background())
				d.endOperation()
			}
		}
		wasLoggedIn = st.State == "running"
		cancel()
		time.Sleep(3 * time.Second)
	}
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
		if !d.cfg.canAcceptFrom(c.ID) {
			// 不接它的活：只告诉对方名字和角色，不透露机器情况和项目名
			i := Info{ID: d.node.Status().SelfID, Name: d.node.name, Display: displayName(), Version: version, OS: osName(), Time: time.Now()}
			fillRole(&i, d.cfg, &c)
			writeJSON(w, 200, i)
			return
		}
		writeJSON(w, 200, localInfo(d.cfg, d.jobs, d.node.Status().SelfID, &c))
	})
	mux.HandleFunc("POST /peer/jobs", func(w http.ResponseWriter, r *http.Request) {
		c := callerOf(r)
		if !d.cfg.canAcceptFrom(c.ID) {
			if d.cfg.snapshot().Role == "main" {
				writeErr(w, 403, "这台是指挥电脑，只派活、不接活")
			} else {
				writeErr(w, 403, "这台电脑和你不在一个组里（还没配对）")
			}
			return
		}
		var req JobRequest
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req); err != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		if err := checkSender(req, r.Header.Get(generationHeader)); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		sid := r.Header.Get(bindingHeader)
		c.expectedSID = &sid
		j, err := d.jobs.SubmitGeneration(req, c, localInfo(d.cfg, d.jobs, d.node.Status().SelfID, &c), r.Header.Get(generationHeader))
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, j)
	})
	mux.HandleFunc("POST /peer/pair/hello", d.peerPairHello)
	mux.HandleFunc("POST /peer/pair/confirm", d.peerPairConfirm)
	mux.HandleFunc("POST /peer/helpers", d.peerHelpers)
	mux.HandleFunc("POST /peer/unpair", d.peerUnpair)
	mux.HandleFunc("POST /peer/agent-login", d.peerAgentLogin)
	mux.HandleFunc("POST /peer/recheck", func(w http.ResponseWriter, r *http.Request) { // 指挥电脑请这台马上重新查 AI 登录没有
		forgetLoginStatus()
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("GET /peer/jobs", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.jobs.List(callerOf(r).ID, 30))
	})
	mux.HandleFunc("GET /peer/requests/{rid}", d.requestHandler)
	mux.HandleFunc("POST /peer/requests/{rid}/void", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set(generationHeader, d.jobs.decisions.generation)
		if r.Header.Get(generationHeader) == "" {
			// 旧主控只能查到已执行的任务，不能给未知编号补作废。
			d.requestHandler(w, r)
			return
		}
		j, got, err := d.jobs.VoidRequestGeneration(callerOf(r).ID, r.PathValue("rid"), r.Header.Get(generationHeader))
		switch {
		case err != nil:
			writeJSON(w, 503, map[string]any{"uncertain": true, "error": err.Error()})
		case got:
			writeJSON(w, 200, j)
		default:
			writeJSON(w, 200, map[string]bool{"voided": true})
		}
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
		// 这几个对同账号开放，由各自的处理函数检查身份；其余（查活、取消）只给"能往这台派活"的电脑
		open := r.URL.Path == "/peer/info" || (r.Method == "POST" && (r.URL.Path == "/peer/jobs" || strings.HasPrefix(r.URL.Path, "/peer/pair/") ||
			r.URL.Path == "/peer/helpers" || r.URL.Path == "/peer/unpair" || r.URL.Path == "/peer/agent-login"))
		if !open && !d.cfg.canAcceptFrom(c.ID) {
			writeErr(w, 403, "这台电脑和你不在一个组里")
			return
		}
		if r.Method == "POST" {
			if !d.beginOperation() {
				writeErr(w, 409, errMaintenance.Error())
				return
			}
			defer d.endOperation()
		}
		mux.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), callerKey{}, c)))
	})
}

func (d *Daemon) requestHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set(generationHeader, d.jobs.decisions.generation)
	j, ok, err := d.jobs.LookupRequestGeneration(callerOf(r).ID, r.PathValue("rid"), r.Header.Get(generationHeader))
	switch {
	case !ok && r.Header.Get(generationHeader) == "":
		writeJSON(w, 503, map[string]any{"uncertain": true, "error": "请先升级指挥电脑"})
	case errors.Is(err, errVoided):
		writeJSON(w, 404, map[string]bool{"never_received": true, "voided": true})
	case err != nil:
		writeJSON(w, 503, map[string]any{"uncertain": true, "error": err.Error()})
	case !ok:
		writeJSON(w, 404, map[string]bool{"never_received": true})
	default:
		writeJSON(w, 200, j)
	}
}

type callerKey struct{}

func callerOf(r *http.Request) Caller { c, _ := r.Context().Value(callerKey{}).(Caller); return c }

// ================= 选电脑、派活 =================

type Computer struct {
	ID           string    `json:"id"`
	Name         string    `json:"name"`
	Self         bool      `json:"self"`
	Online       bool      `json:"online"`
	Stale        bool      `json:"stale"`
	Info         *Info     `json:"info,omitempty"`
	Error        string    `json:"error,omitempty"`
	LatencyMs    int64     `json:"latency_ms"`
	Candidate    string    `json:"candidate_sid,omitempty"`
	Member       bool      `json:"member"` // 本机能不能往它派活（指挥电脑：它是我的帮手；帮手：它是同组帮手）
	NeedsUpgrade bool      `json:"needs_upgrade,omitempty"`
	Bind         string    `json:"bind,omitempty"` // 指挥电脑：名单里的帮手 ok / revoked（旧配对失效，要重新加）/ unknown（暂时核对不了，不用重装）
	Updated      time.Time `json:"updated"`
}

func bindName(state int) string {
	return [...]string{bindOK: "ok", bindRevoked: "revoked", bindUnknown: "unknown", bindVerify: "verify"}[state]
}

func (d *Daemon) computers() []Computer {
	return d.computersWith(d.cfg.snapshot(), readBindings())
}

func (d *Daemon) computersWith(st ConfigData, r revocations) []Computer {
	self := localInfo(d.cfg, d.jobs, d.node.Status().SelfID, nil)
	out := []Computer{{ID: self.ID, Name: self.Name, Self: true, Online: true, Info: &self, Updated: time.Now()}}
	seen := map[string]bool{}
	for _, p := range d.node.Peers() {
		seen[p.ID] = true
		c := Computer{ID: p.ID, Name: p.Name, Online: p.Online, Stale: p.Stale, Info: p.Info, Error: p.Error,
			LatencyMs: p.LatencyMs, Updated: p.Updated}
		if st.Role != "main" {
			c.Member = d.cfg.canDispatchTo(p.ID)
		} else if inList(st.Helpers, p.ID) {
			sid := sidOf(st.Helpers, p.ID)
			state := r.helperState(p.ID, sid)
			if state == bindOK && p.Online && !p.Stale && !matchesBinding(sid, p.Info) {
				state = bindVerify
			}
			c.Bind = bindName(state)
			c.Member = state == bindOK
			c.NeedsUpgrade = d.needsUpgrade(st, p)
			c.Candidate = replacementSID(st, p.ID)
		}
		out = append(out, c)
	}
	if st.Role == "main" {
		for _, h := range st.Helpers {
			if !seen[h.ID] {
				state := r.helperState(h.ID, h.SID)
				out = append(out, Computer{ID: h.ID, Name: h.Name, Candidate: replacementSID(st, h.ID), Member: state == bindOK, Bind: bindName(state), NeedsUpgrade: d.needsUpgrade(st, &PeerView{ID: h.ID}), Error: "暂时不在线"})
			}
		}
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
	autoAgent := req.Agent == "" || strings.EqualFold(req.Agent, "auto")
	if autoAgent {
		agents = []string{"codex", "claude"} // Antigravity 尚在试用，只在明确指定时使用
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
		if looksLikeID(req.Computer) { // 给的是稳定编号：只按编号找，那台不在就报错，绝不按名字找到别的电脑
			peers = peers[:0:0]
			for i := range cs {
				if cs[i].ID == strings.TrimSpace(req.Computer) {
					peers = append(peers, &PeerView{ID: cs[i].ID, Name: cs[i].Name})
				}
			}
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
		if !c.Online || c.Stale || c.Info == nil {
			why = append(why, short+"：不在线")
			continue
		}
		if c.Info.Role == "main" {
			why = append(why, short+"：是指挥电脑，只派活、不接活")
			continue
		}
		if c.Bind == "verify" {
			why = append(why, short+"："+errBindingChanged.Error())
			continue
		}
		if !c.Self && !c.Member {
			why = append(why, short+"：和这台不在一个组里（没配对）")
			continue
		}
		if !c.Self && req.RequestID != "" && c.Info.RequestGeneration == "" {
			why = append(why, short+"：请升级这台帮手")
			continue
		}
		if !c.Info.TrustsYou {
			why = append(why, short+"：它还不认这台电脑（等几秒，名单同步后再试）")
			continue
		}
		if req.Project != "" && !slices.Contains(c.Info.Projects, req.Project) {
			why = append(why, short+"：没有登记项目 "+req.Project)
			continue
		}
		check := c.Info.usable
		if where == "auto" || autoAgent || req.AllowLocalFallback && c.Self {
			check = c.Info.ready
		}
		for _, a := range agents {
			if ok, reason := check(a); ok {
				cands = append(cands, cand{c, a, busyScore(c.Info)})
				break
			} else if len(agents) == 1 || a == agents[len(agents)-1] {
				why = append(why, short+"："+reason)
			}
		}
	}
	if len(cands) == 0 {
		if where == "auto" && req.AllowLocalFallback {
			fallback := *req
			fallback.Computer = "local"
			return pick(cs, &fallback)
		}
		if len(pool) == 0 && where == "auto" {
			return Computer{}, "", errors.New("还没有别的电脑：在指挥电脑的 HiveLAN 网页上点「加一台电脑」")
		}
		return Computer{}, "", errors.New("暂时没有能接这个活的电脑。" + strings.Join(why, "；"))
	}
	sort.SliceStable(cands, func(i, j int) bool { return cands[i].score < cands[j].score })
	return cands[0].c, cands[0].agent, nil
}

type relayLogin struct {
	PairedID string `json:"paired_id"`
	SID      string `json:"sid"`
	Agent    string `json:"agent"`
	loginReply
}

var errBindingChanged = errors.New("配对编号对不上，已暂停派活，请重新连接这台帮手")

const bindingHeader = "X-HiveLAN-Bound-SID"
const generationHeader = "X-HiveLAN-Request-Generation"

// sentRec：一个 request_id 第一次派出去的样子。
type sentRec struct {
	Reserved           bool      `json:"reserved,omitempty"`
	Install            string    `json:"install_id,omitempty"`
	Alias              string    `json:"alias,omitempty"`
	RequestedComputer  string    `json:"requested_computer,omitempty"`
	RequestedAgent     string    `json:"requested_agent,omitempty"`
	AllowLocalFallback bool      `json:"allow_local_fallback,omitempty"`
	Generation         string    `json:"generation,omitempty"`
	Imported           bool      `json:"imported,omitempty"`
	Verified           bool      `json:"verified,omitempty"`
	LegacyVoid         bool      `json:"legacy_void,omitempty"` // 旧版本可能误作废，只阻止再派
	Computer           string    `json:"computer"`              // 稳定编号，或 "local"
	Agent              string    `json:"agent"`
	Sum                string    `json:"sum"` // 请求内容（含指定的电脑）的摘要：同一个编号换了内容就拒绝
	JobID              string    `json:"job_id,omitempty"`
	At                 time.Time `json:"at"`
	From               string    `json:"from,omitempty"`     // 派出时本机的稳定编号：身份换过就不能按新身份去问"收到过没有"
	Body               string    `json:"body,omitempty"`     // 真正发出去的内容摘要（不含目标）：查单时核对那台电脑上的活是不是这一个
	Conflict           bool      `json:"conflict,omitempty"` // 那台电脑上这个编号对应的是别的活：以后同编号一律拒绝
	Void               bool      `json:"void,omitempty"`     // 确认过没派出去，而且那台也记下了作废：这个编号以后不能再用
	Gone               bool      `json:"gone,omitempty"`     // 网页上点了"不等了"：不再提醒确认（活如果其实派出去了，照样做完）
}

// computerKey：摘要里的目标。没写和 auto 是一回事（MCP 省略时为空，CLI 和网页写 auto）。
func computerKey(c string) string {
	if c = strings.ToLower(strings.TrimSpace(c)); c == "" {
		return "auto"
	}
	return c
}

// bodySum：活本身（AI、模式、仓库、版本、项目、正文）的摘要，按接活电脑的规则规范化之后算。
func bodySum(r JobRequest) string {
	_ = validate(&r)
	b, _ := json.Marshal([]string{r.Agent, r.Mode, r.Repo, r.Commit, r.Project, r.Prompt})
	h := sha256.Sum256(b)
	return hex.EncodeToString(h[:12])
}

// reqSumV1：v0.6 的摘要（没有"允许本机兜底"这一项），升级后的重试也认得出。
// reqSumOld：c3018dc 之前的摘要（目标原样，不把空当成 auto）。
func reqSumOld(req DispatchRequest) string {
	b, _ := json.Marshal([]string{strings.ToLower(strings.TrimSpace(req.Computer)), req.Agent, req.Mode, req.Repo, req.Commit, req.Project, req.Prompt,
		fmt.Sprint(req.AllowLocalFallback)})
	h := sha256.Sum256(b)
	return hex.EncodeToString(h[:12])
}

func reqSumV1(req DispatchRequest) string {
	b, _ := json.Marshal([]string{strings.ToLower(strings.TrimSpace(req.Computer)), req.Agent, req.Mode, req.Repo, req.Commit, req.Project, req.Prompt})
	h := sha256.Sum256(b)
	return hex.EncodeToString(h[:12])
}

func reqSum(req DispatchRequest) string {
	b, _ := json.Marshal([]string{computerKey(req.Computer), req.Agent, req.Mode, req.Repo, req.Commit, req.Project, req.Prompt,
		fmt.Sprint(req.AllowLocalFallback)})
	h := sha256.Sum256(b)
	return hex.EncodeToString(h[:12])
}

var jobIDRe = regexp.MustCompile(`^[0-9]{4}-[0-9]{6}-[0-9a-f]{8}$`)

var errUnknownRequest = fmt.Errorf("新任务不要带 -request-id，去掉它重新运行即可。只有重试上一次结果不确定的活才沿用原编号，查不到凭证时请先核对「最近的活」%w", errMaybeSent)

// 只标记首次派活明确被拒，不能从一般的 409（例如编号冲突）推断没执行。
type dispatchRefused struct{ error }

func (e dispatchRefused) Unwrap() error { return e.error }

func (d *Daemon) dispatch(ctx context.Context, req DispatchRequest) (Job, error) {
	if req.RequestID == "" {
		id, err := d.issueRequest("cli")
		if err != nil {
			return Job{}, err
		}
		req.RequestID = id
	}
	sum := reqSum(req)
	rec, known, err := d.beginRequest(req.RequestID, sum)
	if err != nil {
		return Job{}, err
	}
	defer d.endRequest(req.RequestID)
	if !known {
		if j, got := d.findPrevious(ctx, req.RequestID, &req); got {
			return j, nil
		}
		return Job{}, errUnknownRequest
	}
	if rec.Reserved && (rec.Imported || rec.Install == "") || rec.Install != "" && rec.Install != d.installID {
		return Job{}, fmt.Errorf("编号来自其他安装，请核对「最近的活」%w", errMaybeSent)
	}
	retry := !rec.Reserved
	if req.Repo != "" && (repoHasCreds(req.Repo) || !repoRe.MatchString(req.Repo)) { // 发出去之前就拦住，口令不会进任何记录
		return Job{}, errors.New("repo 地址不对，或者里面带了账号口令：用不带口令的 https:// 或 git@ 地址")
	}
	if retry {
		// 重试：先查原来那个活，有就直接给回去；内容不一样就拒绝；否则原样发往同一台、同一个 AI（不重新挑）
		if rec.Conflict {
			return Job{}, errors.New("这个 request_id 在那台电脑上对应的是另一个活：换一个新的编号再派")
		}
		if rec.LegacyVoid {
			return Job{}, fmt.Errorf("旧版作废记录无法核实，请核对最近的活%w", errMaybeSent)
		}
		if rec.Void {
			if rec.Computer == "local" && d.localContradiction(req.RequestID) {
				return Job{}, fmt.Errorf("作废记录与本机记录不一致，请核对最近的活%w", errMaybeSent)
			}
			return Job{}, errVoided
		}
		if rec.Sum == "" && rec.JobID == "" { // 老版本留下的记录：确认不了内容，不能把新内容发出去
			return Job{}, fmt.Errorf("旧编号缺少任务摘要，请在「最近的活」里核对%w", errMaybeSent)
		}
		alt := req
		if computerKey(req.Computer) == "auto" { // 上一版的摘要把"没写"和 auto 当成两样：两种都认
			alt.Computer = map[bool]string{true: "auto", false: ""}[strings.TrimSpace(req.Computer) == ""]
		}
		if rec.Sum != "" && rec.Sum != sum && rec.Sum != reqSumV1(req) && rec.Sum != reqSumOld(req) && rec.Sum != reqSumOld(alt) && rec.Sum != reqSumV1(alt) { // v0.6 的摘要少一项，也认
			return Job{}, errors.New("这个 request_id 已经用在内容或目标不同的活上了：换一个新的编号")
		}
		if rec.JobID != "" { // 已经派出去了：只查，不重发（查不到也不重发，免得那台丢了记录后再干一遍）
			j, err := d.receiptJob(ctx, rec)
			if err != nil {
				return Job{}, fmt.Errorf("这个活已经派出去了（编号 %s），现在查不到：%v。稍后用 ~/.local/bin/hivelan job 再查%w", rec.JobID, err, errMaybeSent)
			}
			if rec.Computer == "local" && rec.From != "" && rec.From != j.FromID {
				return Job{}, fmt.Errorf("任务来源对不上，请先核对原编号%w", errMaybeSent)
			}
			want := rec.Body
			if want == "" { // 老记录没存内容摘要：拿这次的请求核对
				r2 := req.JobRequest
				r2.Agent = rec.Agent
				want = bodySum(r2)
			}
			if bodySum(j.Req) != want || j.Req.RequestID != req.RequestID {
				rec.Conflict = true
				if e := d.rememberSent(req.RequestID, rec); e != nil {
					d.keepSent(req.RequestID, rec)
				}
				return Job{}, errors.New("这个 request_id 记着的活和这次的内容不一样：换一个新的编号再派")
			}
			return j, nil
		}
		req.Agent = rec.Agent
		j, got, err := d.checkSent(ctx, req.RequestID, rec)
		switch {
		case err != nil:
			return Job{}, err
		case got:
			return j, nil
		}
	} else {
		target, agent, err := pick(d.computers(), &req)
		if err != nil {
			return Job{}, dispatchRefused{err}
		}
		originalAgent := req.Agent
		req.Agent = agent
		rec = sentRec{
			Install: d.installID, At: time.Now(), Sum: sum, Body: bodySum(req.JobRequest),
			RequestedComputer: req.Computer, RequestedAgent: originalAgent, AllowLocalFallback: req.AllowLocalFallback,
			From: d.node.Status().SelfID, Computer: target.ID, Agent: agent, Generation: target.Info.RequestGeneration,
		}
		if target.Self {
			rec.Computer, rec.From = "local", "local"
		} else if rec.From == "" {
			return Job{}, errors.New("请先连接指挥电脑")
		}
		if err := d.rememberSent(req.RequestID, rec); err != nil { // 先记下来再发：断电重启后重试也不会换电脑
			return Job{}, errors.New("记不下派活记录（磁盘满了？）：" + err.Error())
		}
	}
	if rec.Computer != "local" && (rec.From == "" || rec.From != d.node.Status().SelfID) {
		return Job{}, fmt.Errorf("派活身份已变化，请核对「最近的活」%w", errMaybeSent)
	}
	j, err := d.submitGeneration(ctx, rec.Computer, req, rec.Generation)
	if retry && errors.Is(err, errBindingChanged) {
		return Job{}, fmt.Errorf("%v%w", err, errMaybeSent)
	}
	if retry && err != nil && !errors.Is(err, errMaybeSent) {
		// 本次被拒绝不能证明上一次没有接单。仍占着这个编号，直接走查单作废协议。
		out, _ := d.confirmKnown(ctx, req.RequestID, rec)
		switch out["state"] {
		case "sent":
			return out["job"].(Job), nil
		case "not_sent":
			return Job{}, errVoided
		case "conflict":
			return Job{}, errors.New("同一编号对应另一个活，请核对最近的活")
		default:
			return Job{}, fmt.Errorf("这次重试被拒绝，上一次还说不准，请先确认原编号%w", errMaybeSent)
		}
	}
	if err != nil && !errors.Is(err, errMaybeSent) {
		if strings.HasPrefix(req.RequestID, "web-") {
			rec.Gone = true // 网页派的、被明确拒绝：没派出去，不用再提醒确认
			if e := d.rememberSent(req.RequestID, rec); e != nil {
				d.keepSent(req.RequestID, rec)
			}
		}
		return Job{}, dispatchRefused{err}
	}
	if err == nil {
		rec.JobID = j.ID
		if e := d.rememberSent(req.RequestID, rec); e != nil {
			d.keepSent(req.RequestID, rec) // 至少这次运行里记得：重试直接查这个活
			log.Printf("记不下活的编号 %s（重试时会按 request_id 再问那台电脑，不会重复干）：%v", j.ID, e)
		}
	}
	return j, err
}

func (d *Daemon) keepSent(rid string, rec sentRec) {
	d.mu.Lock()
	d.sentTo[rid] = d.mergeLocked(rid, rec)
	d.indexPending(rid, d.sentTo[rid])
	d.mu.Unlock()
}

// checkSent：上次没拿到回执的活，问那台"收到过这个编号没有"。
// 收到过且内容一样：返回那个活；确定没收到：got=false、err=nil（调用方可以重发）；其余一律说不准或明确拒绝，不重发。
func (d *Daemon) checkSent(ctx context.Context, rid string, rec sentRec) (Job, bool, error) {
	if rec.Computer == "" || rec.Computer != "local" && (rec.From == "" || rec.From != d.node.Status().SelfID) {
		// 身份换过（或者老记录没记身份）：那台按现在的身份查不到，也不能说明没收到
		return Job{}, false, fmt.Errorf("这条派活记录核对不了身份（这台电脑的联网身份换过，或者是老版本的记录）：请在那台电脑的「最近的活」里核对，确实没有再当新活派%w", errMaybeSent)
	}
	j, got, err := d.queryReceipt(ctx, rid, rec, false)
	switch {
	case errors.Is(err, errVoided):
		rec.Void = true
		if e := d.rememberSent(rid, rec); e != nil {
			d.keepSent(rid, rec)
		}
		return Job{}, false, errVoided
	case errors.Is(err, errHistory) || err != nil && rec.Generation == "":
		return Job{}, false, fmt.Errorf("缺少原接单记录，请在「最近的活」里核对%w", errMaybeSent)
	case err != nil:
		return Job{}, false, fmt.Errorf("还确认不了上次派出去没有（%v）。过一会儿用同一个 request_id 再确认%w", err, errMaybeSent)
	case !got && rec.Body == "":
		return Job{}, false, fmt.Errorf("这是老版本留下的记录，核对不了内容：请在那台电脑的「最近的活」里核对，确实没有再当新活派%w", errMaybeSent)
	case !got:
		return Job{}, false, nil
	case rec.Body == "":
		return Job{}, false, fmt.Errorf("那台电脑收到过这个编号，但这里的老记录核对不了内容：请在「最近的活」里看编号 %s%w", j.ID, errMaybeSent)
	case bodySum(j.Req) != rec.Body:
		d.markConflict(rid, rec)
		return Job{}, false, errors.New("这个 request_id 在那台电脑上对应的是另一个活：换一个新的编号再派")
	}
	rec.JobID = j.ID
	if e := d.rememberSent(rid, rec); e != nil {
		d.keepSent(rid, rec)
		log.Printf("记不下活的编号 %s：%v", j.ID, e)
	}
	return j, true, nil
}

// confirmRequest（网页「帮我确认」）：只凭编号确认上一次派活，不需要再输一遍原文。
// state：sent（派出去了，附上那个活）/ not_sent（确定没派出去：两边都记下了作废，迟到的请求也不会再被接）/
// conflict（这个编号对应的是别的活）/ uncertain（还说不准，保留编号，过一会儿再确认）。
func (d *Daemon) confirmRequest(ctx context.Context, rid string) (map[string]any, error) {
	rec, ok, err := d.beginRequest(rid, "")
	if err != nil && errors.Is(err, errMaybeSent) {
		d.mu.Lock()
		_, known := d.sentLocked(rid)
		busy := d.sending[rid]
		d.mu.Unlock()
		if !known && !busy {
			if j, got, _ := d.recoverLocal(rid); got && j.FromID == "local" {
				return map[string]any{"state": "sent", "job": j}, nil
			}
		}
	}
	if err != nil {
		return unsure(strings.TrimSuffix(err.Error(), errMaybeSent.Error()))
	}
	defer d.endRequest(rid)
	if !ok {
		if j, got := d.findPrevious(ctx, rid, nil); got {
			return map[string]any{"state": "sent", "job": j}, nil
		}
		return unsure("查不到原派活凭证，请在「最近的活」里核对")
	}
	if rec.Install != "" && rec.Install != d.installID {
		return unsure("编号来自其他安装，请核对「最近的活」")
	}
	if rec.Alias != "" {
		out, err := d.confirmRequest(ctx, rec.Alias)
		out["pending_request_id"] = rec.Alias
		return out, err
	}
	if rec.Reserved {
		// 已登记但尚未绑定目标。持有同号占位，先持久作废再回答，迟到的投递会被拒绝。
		if rec.Install == "" || rec.Imported {
			return unsure("查不到原派活凭证，请核对「最近的活」")
		}
		if err := d.rememberSent(rid, sentRec{Install: d.installID, At: time.Now(), Void: true}); err != nil {
			return unsure(err.Error())
		}
		return map[string]any{"state": "not_sent"}, nil
	}
	return d.confirmKnown(ctx, rid, rec)
}

func unsure(msg string) (map[string]any, error) {
	return map[string]any{"state": "uncertain", "error": msg}, nil
}

// 调用者持有编号占位，重试被拒和网页确认走同一条路径。
func (d *Daemon) confirmKnown(ctx context.Context, rid string, rec sentRec) (map[string]any, error) {
	switch {
	case rec.Conflict:
		return map[string]any{"state": "conflict", "error": "这个编号在那台电脑上对应的是另一个活：上一个活没有用这个编号派出去"}, nil
	case rec.LegacyVoid:
		return unsure("旧版作废记录无法核实，请核对最近的活")
	case rec.Void:
		if rec.Computer == "local" && d.localContradiction(rid) {
			return unsure("作废记录与本机记录不一致，请核对最近的活")
		}
		return map[string]any{"state": "not_sent"}, nil
	case rec.JobID != "":
		j, err := d.receiptJob(ctx, rec)
		if err != nil {
			return unsure("已经派出去了（编号 " + rec.JobID + "），现在查不到进度：" + err.Error())
		}
		return d.sentOrConflict(rid, rec, j)
	case rec.Computer == "" || rec.Computer != "local" && (rec.From == "" || rec.From != d.node.Status().SelfID):
		return unsure("这条派活记录核对不了身份（这台电脑的联网身份换过，或者是老版本的记录）：请在那台电脑的「最近的活」里核对")
	}
	// 问那台：收到了就给回那个活；没收到就请它记下作废（和接单在同一把锁里），以后同编号一律不接
	j, got, err := d.queryReceipt(ctx, rid, rec, true)
	switch {
	case errors.Is(err, errHistory) || err != nil && rec.Generation == "":
		return unsure("缺少原接单记录，请在「最近的活」里核对")
	case err != nil:
		return unsure("还确认不了上次派出去没有（" + err.Error() + "）：过一会儿再点「帮我确认」")
	case got:
		return d.sentOrConflict(rid, rec, j)
	}
	rec.Void = true
	if e := d.rememberSent(rid, rec); e != nil {
		d.keepSent(rid, rec) // 那台已经记下作废：这里没存上也不会派两遍（同编号再发会被那台拒绝）
	}
	return map[string]any{"state": "not_sent"}, nil
}

// sentOrConflict：查到的活和这次派的是不是同一个（老记录没存内容摘要时说不准）。
func (d *Daemon) sentOrConflict(rid string, rec sentRec, j Job) (map[string]any, error) {
	switch {
	case rec.Computer == "local" && rec.From != "" && rec.From != j.FromID:
		return unsure("任务来源对不上，请先核对原编号")
	case rec.Body == "":
		return map[string]any{"state": "uncertain", "error": "这是老版本留下的记录（编号 " + j.ID + "），核对不了内容：请在「最近的活」里看看是不是这个活"}, nil
	case bodySum(j.Req) != rec.Body || j.Req.RequestID != rid:
		d.markConflict(rid, rec)
		return map[string]any{"state": "conflict", "error": "这个编号在那台电脑上对应的是另一个活：上一个活没有用这个编号派出去"}, nil
	}
	if rec.JobID != j.ID {
		rec.JobID = j.ID
		if e := d.rememberSent(rid, rec); e != nil {
			d.keepSent(rid, rec)
		}
	}
	return map[string]any{"state": "sent", "job": j}, nil
}

func (d *Daemon) markConflict(rid string, rec sentRec) {
	rec.Conflict = true
	if e := d.rememberSent(rid, rec); e != nil {
		d.keepSent(rid, rec)
	}
}

// 放弃只移除提醒。返回已查实的终态，避免较晚到达的放弃覆盖另一页的成功。
func (d *Daemon) abandonState(rid string) (string, error) {
	if err := d.abandonRequest(rid); err != nil {
		return "", err
	}
	d.mu.Lock()
	rec, _ := d.sentLocked(rid)
	if rec.Alias != "" {
		rid = rec.Alias
		rec, _ = d.sentLocked(rid)
	}
	d.mu.Unlock()
	switch {
	case rec.Conflict || rec.LegacyVoid || rec.Install != "" && rec.Install != d.installID:
		return "abandoned", nil
	case rec.JobID != "":
		return "sent", nil
	case rec.Void && !d.localContradiction(rid):
		return "not_sent", nil
	}
	return "abandoned", nil
}

// abandonRequest（网页「不等了」）：不再提醒确认这个编号。
func (d *Daemon) abandonRequest(rid string) error {
	rec, ok, err := d.beginRequest(rid, "")
	if err != nil {
		return err
	}
	defer d.endRequest(rid)
	if !ok {
		return nil
	}
	if rec.Install != "" && rec.Install != d.installID {
		return errHistory
	}
	if rec.Alias != "" {
		return d.abandonRequest(rec.Alias)
	}
	if rec.Reserved {
		rec.Reserved = false
		rec.Void = true
	}
	rec.Gone = true
	return d.rememberSent(rid, rec)
}

// unconfirmed：网页派的、还没确认派出去没有的活（网页据此显示「帮我确认」，多开几个网页、关掉再开都一样）。
func (d *Daemon) unconfirmed() []string {
	d.mu.Lock()
	defer d.mu.Unlock()
	type it struct {
		id string
		at time.Time
	}
	var xs []it
	for _, k := range d.webPending {
		v := d.sentTo[k]
		if !d.sending[k] {
			xs = append(xs, it{k, v.At})
		}
	}
	sort.Slice(xs, func(i, j int) bool { return xs[i].at.Before(xs[j].at) })
	out := []string{}
	for i, x := range xs {
		if i >= 20 {
			break
		}
		out = append(out, x.id)
	}
	return out
}

// 重试和确认使用同一份证据。只有原接单代次能回答未接单，本机目标还要核对旧来源。
func (d *Daemon) queryReceipt(ctx context.Context, rid string, rec sentRec, void bool) (Job, bool, error) {
	var j Job
	var got bool
	var err error
	if rec.Computer == "local" {
		j, got, err = d.localAsk(rec.From, rid, void, rec.Generation)
	} else {
		j, got, err = d.askPeer(ctx, rec.Computer, rid, void, rec.Generation)
	}
	if !got && (err == nil || errors.Is(err, errVoided)) && (rec.Generation == "" || rec.Imported || rec.Computer == "local" && d.localContradiction(rid)) {
		return Job{}, false, errHistory
	}
	return j, got, err
}

func (d *Daemon) localContradiction(rid string) bool {
	_, got, err := d.recoverLocal(rid)
	return got || err != nil && !errors.Is(err, errVoided)
}

// 旧记录只按原来源查。过去离线时来源为空，实际接单键是 local，查不到仍说不准。
func (d *Daemon) localAsk(from, rid string, void bool, generation string) (Job, bool, error) {
	owner := from
	if owner == "" {
		owner = "local"
	}
	var j Job
	var got bool
	var err error
	if from == "local" && void && generation != "" {
		j, got, err = d.jobs.VoidRequestGeneration(owner, rid, generation)
	} else {
		j, got, err = d.jobs.LookupRequestGeneration(owner, rid, generation)
	}
	if got {
		j.ComputerID = "local"
	} else if from != "local" || generation == "" {
		err = errHistory
	}
	return j, got, err
}

// askPeer：问那台电脑"你收到过我这个 request_id 没有"。void=true 时没收到就请它记下作废（以后同编号不接）。
// 收到过：返回那个活；确定没收到过（void 时：已经作废）：got=false、err=nil；问不清楚（连不上、记录有问题、老版本不支持）：err。
// peerRequest：发给别的 HiveLAN 的请求。对方的门卫要求带专用请求头，写操作（POST）还必须是 JSON。
func peerRequest(ctx context.Context, method, u string) *http.Request {
	var body io.Reader
	if method == "POST" {
		body = strings.NewReader("{}")
	}
	req, _ := http.NewRequestWithContext(ctx, method, u, body)
	req.Header.Set("X-HiveLAN-Peer", "1")
	if method == "POST" {
		req.Header.Set("Content-Type", "application/json")
	}
	return req
}

func (d *Daemon) askPeer(ctx context.Context, computer, rid string, void bool, generation string) (Job, bool, error) {
	if !d.cfg.canDispatchTo(computer) {
		return Job{}, false, errHistory
	}
	p, err := d.node.PeerByID(computer)
	if err != nil || p.ID != computer || !p.Online {
		return Job{}, false, errors.New("现在找不到那台电脑")
	}
	method, path := "GET", "/peer/requests/"+url.PathEscape(rid)
	if void && generation != "" && (p.Info == nil || p.Info.RequestGeneration == generation) {
		method, path = "POST", path+"/void"
	}
	req := peerRequest(ctx, method, "http://"+p.Addr+path)
	req.Header.Set(generationHeader, generation)
	resp, err := d.dispatchClient(15 * time.Second).Do(req)
	if err != nil {
		return Job{}, false, errors.New("连不上 " + p.Name + "：" + shortErr(err))
	}
	defer resp.Body.Close()
	body, rerr := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	var v struct {
		Job
		NeverReceived bool `json:"never_received"`
		Uncertain     bool `json:"uncertain"`
		Voided        bool `json:"voided"`
	}
	if rerr != nil || json.Unmarshal(body, &v) != nil {
		return Job{}, false, errors.New(p.Name + " 的回答没收完整，说不清楚")
	}
	switch {
	case v.Voided && v.ID != "":
		return Job{}, false, errHistory
	case resp.StatusCode == 200 && jobIDRe.MatchString(v.ID) && v.Req.RequestID == rid && v.FromID == d.node.Status().SelfID:
		v.Job.ComputerID, v.Job.Computer = p.ID, p.Name
		return v.Job, true, nil
	case generation == "" || resp.Header.Get(generationHeader) != generation || void && method != "POST" || v.Uncertain || v.Error != "" || v.ID != "":
		return Job{}, false, errHistory
	case void && (resp.StatusCode == 200 || resp.StatusCode == 404) && v.Voided:
		return Job{}, false, nil
	case !void && resp.StatusCode == 404 && v.Voided:
		return Job{}, false, errVoided
	case !void && resp.StatusCode == 404 && v.NeverReceived:
		return Job{}, false, nil
	}
	return Job{}, false, errors.New(p.Name + " 说不清楚（可能是老版本，或者它的记录有问题）")
}

// 发送正文前重新问一次，防止帮手在上轮轮询后恢复成旧版本和旧配对。
// 网络往返不占设置锁，回来后再核实本机仍允许派给这次配对。
func (d *Daemon) dispatchSID(ctx context.Context, p *PeerView) (string, error) {
	sid, ok := d.cfg.dispatchBinding(p.ID)
	if !ok {
		return "", errors.New("那台电脑已经不在你的组里了")
	}
	if sid == "" {
		return "", nil // 帮手之间互派
	}
	if !matchesBinding(sid, p.Info) {
		return "", errBindingChanged
	}
	var live Info
	if err := getJSON(ctx, d.dispatchClient(6*time.Second), "http://"+p.Addr+"/peer/info", &live); err != nil {
		return "", errors.New("暂时核对不了帮手的配对，请等它上线后重试")
	}
	current, ok := d.cfg.dispatchBinding(p.ID)
	if !ok || current != sid || !matchesBinding(sid, &live) || live.ID != p.ID {
		return "", errBindingChanged
	}
	return sid, nil
}

// submitTo：把活交给指定的电脑（"local" 是本机）。
func (d *Daemon) submitTo(ctx context.Context, computer string, req DispatchRequest) (Job, error) {
	return d.submitGeneration(ctx, computer, req, "")
}
func (d *Daemon) submitGeneration(ctx context.Context, computer string, req DispatchRequest, generation string) (Job, error) {
	if computer == "local" {
		self := Caller{ID: "local", Name: d.node.name}
		j, err := d.jobs.SubmitGeneration(req.JobRequest, self, localInfo(d.cfg, d.jobs, self.ID, nil), generation)
		j.ComputerID = "local"
		return j, err
	}
	p, err := d.node.PeerByID(computer) // 只按稳定编号：原来那台不在了就报错，不会发给名字相同的别的电脑
	if err != nil || p.ID != computer || !p.Online || p.Stale {
		return Job{}, errors.New("现在找不到那台电脑，请等它上线后再试")
	}
	sid, err := d.dispatchSID(ctx, p)
	if err != nil {
		return Job{}, err
	}
	body, _ := json.Marshal(req.JobRequest)
	hreq, _ := http.NewRequestWithContext(ctx, "POST", "http://"+p.Addr+"/peer/jobs", bytes.NewReader(body))
	if sid != "" {
		hreq.Header.Set(bindingHeader, sid)
	}
	hreq.Header.Set(generationHeader, generation)
	hreq.Header.Set("Content-Type", "application/json")
	hreq.Header.Set("X-HiveLAN-Peer", "1")
	resp, err := d.dispatchClient(20 * time.Second).Do(hreq)
	if err != nil {
		return Job{}, fmt.Errorf("连不上 %s：%s。这个活可能没派出去，也可能已经派出去了；先用同一个 request_id 重试或查询，不要换编号重新派。%w", p.Name, shortErr(err), errMaybeSent)
	}
	var j Job
	if resp.StatusCode != http.StatusOK {
		defer resp.Body.Close()
		var refusal struct {
			Error     string
			Uncertain bool
		}
		body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		switch resp.StatusCode {
		case 400, 403, 409:
			if err == nil && json.Unmarshal(body, &refusal) == nil && !refusal.Uncertain && strings.TrimSpace(refusal.Error) != "" {
				return Job{}, errors.New(refusal.Error)
			}
		}
		return Job{}, fmt.Errorf("%s 的回执不明确，请先确认原编号%w", p.Name, errMaybeSent)
	}
	if err := readJSON(resp, &j); err != nil {
		return Job{}, fmt.Errorf("%s 的回执没收完整，这个活可能已经派出去了；用同一个 request_id 再查%w", p.Name, errMaybeSent)
	}
	if !jobIDRe.MatchString(j.ID) || j.Req.RequestID != req.RequestID {
		return Job{}, fmt.Errorf("%s 的回执对不上，说不准派出去没有；用同一个 request_id 再查%w", p.Name, errMaybeSent)
	}
	j.ComputerID, j.Computer = p.ID, p.Name // 以后查进度、取消都用这台电脑的稳定编号
	return j, nil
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

// resolvePeer：查询、取消时找那台电脑。先按稳定编号；用户手打的名字只在唯一时才认；必须仍是本机能派活的电脑。
func (d *Daemon) resolvePeer(key string) (*PeerView, error) {
	p, err := d.node.PeerByID(key)
	if err != nil {
		if looksLikeID(key) {
			return nil, err // 给的是编号就只认编号
		}
		if p, err = d.node.FindPeer(key); err != nil {
			return nil, err
		}
	}
	if !d.cfg.canDispatchTo(p.ID) {
		return nil, errors.New(p.Name + " 已经不在你的组里了")
	}
	return p, nil
}

// 凭证只认稳定编号。普通查进度支持按名字查找，不能用来认领旧任务。
func (d *Daemon) receiptJob(ctx context.Context, rec sentRec) (Job, error) {
	if rec.Computer == "local" {
		return d.job(ctx, "local", rec.JobID)
	}
	if rec.From == "" || rec.From != d.node.Status().SelfID || !d.cfg.canDispatchTo(rec.Computer) {
		return Job{}, errHistory
	}
	p, err := d.node.PeerByID(rec.Computer)
	if err != nil {
		return Job{}, err
	}
	j, err := d.peerJob(ctx, p, rec.JobID)
	if err == nil && j.FromID != rec.From {
		return Job{}, errHistory
	}
	return j, err
}

func (d *Daemon) job(ctx context.Context, computer, id string) (Job, error) {
	self := computer == "local" || computer == d.node.Status().SelfID || (!looksLikeID(computer) && d.isSelf(computer))
	if self {
		if j, ok := d.jobs.Get(id, "", true); ok {
			j.ComputerID = "local"
			return j, nil
		}
		return Job{}, errors.New("这台电脑上没有这个活")
	}
	p, err := d.resolvePeer(computer)
	if err != nil {
		return Job{}, err
	}
	return d.peerJob(ctx, p, id)
}

func (d *Daemon) peerJob(ctx context.Context, p *PeerView, id string) (Job, error) {
	var j Job
	if err := getJSON(ctx, d.node.PeerClient(15*time.Second), "http://"+p.Addr+"/peer/jobs/"+url.PathEscape(id), &j); err != nil {
		return Job{}, fmt.Errorf("查不到（%s）：%s", p.Name, shortErr(err))
	}
	if j.ID != id {
		return Job{}, fmt.Errorf("%s 给回来的活对不上（要 %s，给的是 %s）", p.Name, id, j.ID)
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
		if !d.cfg.canDispatchTo(p.ID) {
			continue // 只显示本机确实能往那派活的电脑；被移除的电脑的旧列表也不再显示
		}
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
	// 还在跑的永远排在最前、不算进条数限制：长任务不会被后来的短任务挤掉，用户总能找到"取消"
	sort.Slice(all, func(i, j int) bool {
		if a, b := all[i].active(), all[j].active(); a != b {
			return a
		}
		return all[i].Created.After(all[j].Created)
	})
	if all == nil {
		all = []JobView{} // 网页要的是 []，不是 null
	}
	n := 0
	for n < len(all) && all[n].active() {
		n++
	}
	if len(all) > n+40 {
		all = all[:n+40]
	}
	return all
}

func (d *Daemon) peerTrustsMe(p *PeerView) bool { return p.Info != nil && p.Info.TrustsYou }

// sent.json 只用于导入旧版明细。新记录全部追加到 dispatch.log。
func sentToPath() string { return filepath.Join(stateDir(), "sent.json") }

func loadSentTo() map[string]sentRec {
	m := map[string]sentRec{}
	b, err := os.ReadFile(sentToPath())
	switch {
	case errors.Is(err, os.ErrNotExist):
	case err != nil:
		markSentDamaged("派活记录读不了：" + err.Error())
	case json.Unmarshal(b, &m) != nil: // 老版本存的是 编号 → 电脑：转过来（没有内容摘要，重试时不比对内容）
		m = map[string]sentRec{}
		var old map[string]string
		if json.Unmarshal(b, &old) == nil {
			for k, v := range old {
				m[k] = sentRec{Computer: v, At: time.Now()}
			}
		} else {
			bad := sentToPath() + ".corrupt-" + time.Now().Format("20060102-150405")
			if e := os.Rename(sentToPath(), bad); e != nil {
				log.Printf("派活记录坏了，也改不了名：%v", e)
			}
			markSentDamaged("派活记录坏了，已改名保留为 " + bad)
		}
	}
	if m == nil { // 文件内容是 null：记录丢了，按坏过处理
		if err == nil {
			markSentDamaged("派活记录是空的（null）")
		}
		m = map[string]sentRec{}
	}
	return m
}

// 派活记录坏过时，不再根据时间推断旧编号可以重发。
func sentDamagedPath() string { return sentToPath() + ".damaged" }

func markSentDamaged(why string) {
	log.Printf("%s。请在「最近的活」里核对旧任务", why)
	if err := writeFileAtomic(sentDamagedPath(), []byte(time.Now().UTC().Format(time.RFC3339)+"\n"), 0o600); err != nil {
		log.Printf("记录损坏标记保存失败：%v", err)
	}
}

func (d *Daemon) rememberSent(reqID string, rec sentRec) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.saveReceiptLocked(reqID, d.mergeLocked(reqID, rec))
}
func (d *Daemon) saveReceiptLocked(reqID string, rec sentRec) error {
	if rec.Void && !rec.LegacyVoid {
		rec.Verified = true
	}
	if err := d.history.add(receipt{reqID, rec}); err != nil {
		return err
	}
	d.sentTo[reqID] = rec
	d.indexPending(reqID, rec)
	return nil
}

// ================= 本机接口（给网页、命令行、MCP） =================

const sessionCookie = "hivelan_session"

func (d *Daemon) newTicket() string {
	t := randHex(16)
	d.mu.Lock()
	d.tickets[t] = time.Now().Add(60 * time.Second)
	d.mu.Unlock()
	return t
}

// webSession：网页会话。cookie 只证明"是这个浏览器"；每个会话还有一个页面口令（放在网址 # 后面交给页面，
// 页面存在本标签页里，每个请求带上），别的端口上的本机网页拿不到它，发不出有效请求。
// 同一个浏览器多次打开（多个标签页）共用一个会话，每个标签页有自己的页面口令，互不影响。
type webSession struct {
	exp  time.Time
	keys []string
}

func (ws webSession) hasKey(k string) bool {
	for _, x := range ws.keys {
		if len(k) == 32 && subtle.ConstantTimeCompare([]byte(k), []byte(x)) == 1 {
			return true
		}
	}
	return false
}

// redeemTicket：票据换页面口令。浏览器已经有会话就在它上面加一个口令，否则新开一个会话。
func (d *Daemon) redeemTicket(t, existing string) (string, string, bool) {
	d.mu.Lock()
	defer d.mu.Unlock()
	exp, ok := d.tickets[t]
	delete(d.tickets, t) // 一次性
	if !ok || time.Now().After(exp) {
		return "", "", false
	}
	k := randHex(16)
	if ws, ok := d.sessions[existing]; ok && time.Now().Before(ws.exp) {
		ws.keys = append(ws.keys, k)
		if len(ws.keys) > 20 {
			ws.keys = ws.keys[len(ws.keys)-20:]
		}
		d.sessions[existing] = ws
		return existing, k, true
	}
	s := randHex(24)
	d.sessions[s] = webSession{time.Now().Add(7 * 24 * time.Hour), []string{k}}
	return s, k, true
}

// session 返回当前请求的会话（没有或过期时 ok=false）。
func (d *Daemon) session(r *http.Request) (webSession, bool) {
	c, err := r.Cookie(sessionCookie)
	if err != nil {
		return webSession{}, false
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	ws, ok := d.sessions[c.Value]
	return ws, ok && time.Now().Before(ws.exp)
}

func (d *Daemon) validSession(r *http.Request) bool { _, ok := d.session(r); return ok }

func (d *Daemon) localHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		if !d.validSession(r) {
			w.WriteHeader(401)
			io.WriteString(w, `<!doctype html><meta charset="utf-8"><title>HiveLAN</title><body style="font:16px -apple-system,sans-serif;max-width:560px;margin:60px auto;line-height:1.7">
<h2>🐝 请从 HiveLAN 打开这个页面</h2><p>为了安全，这个页面要通过 HiveLAN 打开。在终端里运行：</p><pre style="background:#f3f4f6;padding:12px;border-radius:8px">~/.local/bin/hivelan open</pre><p>会自动打开浏览器并登录到这个页面。</p></body>`)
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
		existing := ""
		if c, err := r.Cookie(sessionCookie); err == nil {
			existing = c.Value
		}
		s, k, ok := d.redeemTicket(r.URL.Query().Get("t"), existing)
		if !ok {
			http.Error(w, "这个链接已经用过或过期了，请重新运行 ~/.local/bin/hivelan open", 401)
			return
		}
		http.SetCookie(w, &http.Cookie{Name: sessionCookie, Value: s, Path: "/", HttpOnly: true, SameSite: http.SameSiteStrictMode, MaxAge: 7 * 24 * 3600})
		http.Redirect(w, r, "/#k="+k, http.StatusSeeOther)
	})
	mux.HandleFunc("POST /api/maintenance", d.maintenanceHandler)
	mux.HandleFunc("POST /api/reset-pairings", func(w http.ResponseWriter, r *http.Request) {
		if d.token == "" || r.Header.Get("X-HiveLAN-Token") != d.token {
			writeErr(w, 403, "只有本机命令行可以重置配对")
			return
		}
		if err := d.resetPairings(); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		d.stopLogin()
		writeJSON(w, 200, true)
	})
	mux.HandleFunc("POST /api/ticket", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-HiveLAN-Token") != d.token { // 只有命令行（能读口令文件的本人）能要票据
			writeErr(w, 401, "缺少本机口令")
			return
		}
		writeJSON(w, 200, map[string]string{"ticket": d.newTicket()})
	})
	mux.HandleFunc("GET /api/health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]any{"pid": os.Getpid(), "instance": instanceID(), "build": build})
	})
	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) {
		v := d.statusView()
		if r.Header.Get("X-HiveLAN-Job") != "" { // 接活中的 agent：不给登录链接、账号和项目路径
			net := d.node.Status()
			net.AuthURL, net.Account = "", ""
			v["net"], v["projects"] = net, map[string]string{}
		}
		writeJSON(w, 200, v)
	})
	mux.HandleFunc("GET /api/pair", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.pairView(r.Context()))
	})
	mux.HandleFunc("POST /api/pair/new", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			SID      string `json:"sid"` // 网页看到的邀请（没有就是空）
			TargetID string `json:"target_id"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&q) != nil {
			writeErr(w, 400, "请刷新网页，核对邀请目标")
			return
		}
		rec, err := d.newPair(q.SID, q.TargetID)
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		view := d.pairView(r.Context())
		if view["sid"] != rec.SID {
			writeErr(w, 409, errStalePage.Error())
			return
		}
		writeJSON(w, 200, view)
	})
	mux.HandleFunc("POST /api/pair/cancel", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			SID string `json:"sid"`
		}
		_ = json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&q)
		if err := d.cancelPair(q.SID); errors.Is(err, errStalePage) {
			writeErr(w, 409, err.Error())
			return
		} else if err != nil {
			writeErr(w, 500, "保存设置失败："+err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("POST /api/pair/resume", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			SID string `json:"sid"`
		}
		_ = json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&q)
		if err := d.resumePair(q.SID); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, d.pairView(r.Context()))
	})
	mux.HandleFunc("POST /api/pair/test", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			After int    `json:"after"` // 网页看到的尝试次数：防止两个网页同时点"再试"派两遍
			Agent string `json:"agent"`
			SID   string `json:"sid"` // 网页看到的是哪一次加电脑：旧标签页的操作不会作用到新的邀请上
		}
		_ = json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q)
		if rec := d.currentPair(); rec == nil || rec.SID != q.SID {
			writeErr(w, 409, "这个页面过期了：刷新一下再点")
			return
		}
		if _, err := d.startPairTest(r.Context(), q.SID, q.After, q.Agent); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, d.pairView(r.Context()))
	})
	mux.HandleFunc("POST /api/mesh", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			On bool `json:"on"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&q) != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		err := d.setMesh(q.On)
		if err != nil && q.On {
			writeErr(w, 409, err.Error())
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
		defer cancel()
		d.pushGroup(ctx) // 马上推给在线的帮手（关的时候设置存不上也推：收回权限总是安全的）；不在线的等它上线对账
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, map[string]any{"ok": true, "pending": d.groupPending(d.cfg.snapshot(), readBindings())})
	})
	mux.HandleFunc("POST /api/pair/agent-login", func(w http.ResponseWriter, r *http.Request) {
		var q loginRequest
		_ = json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q)
		rec := d.currentPair()
		if rec == nil || rec.PairedID == "" {
			writeErr(w, 409, "还没配对好")
			return
		}
		if q.SID != rec.SID {
			writeErr(w, 409, "这个页面过期了：刷新一下再点")
			return
		}
		if !d.cfg.canDispatchTo(rec.PairedID) {
			writeErr(w, 409, "那台电脑已经不在你的帮手名单里（或者暂时核对不了）")
			return
		}
		p, err := d.node.PeerByID(rec.PairedID)
		if err != nil {
			writeErr(w, 404, err.Error())
			return
		}
		// 已经给网页显示过这次配对的验证码，再点就是明确要求重新授权。
		d.mu.Lock()
		if l := d.relay; l != nil && l.PairedID == rec.PairedID && l.SID == rec.SID {
			q.Renew = true
			d.relay = nil
		}
		d.mu.Unlock()
		var out loginReply
		ctx, cancel := context.WithTimeout(r.Context(), loginStartWait+15*time.Second)
		defer cancel()
		if err := d.peerPost(ctx, p, "/peer/agent-login", q, &out, loginStartWait+10*time.Second); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		if !strings.HasPrefix(out.URL, codexAuthPrefix) || !userCodeRe.MatchString(out.Code) {
			writeErr(w, 502, "那台电脑给的登录网址不对")
			return
		}
		if out.Expires.IsZero() {
			writeErr(w, 409, "请先升级那台帮手，再重新授权")
			return
		}
		if !time.Now().Before(out.Expires) {
			writeErr(w, 409, "验证码已过期，请重新授权")
			return
		}
		d.mu.Lock()
		d.relay = &relayLogin{PairedID: rec.PairedID, SID: rec.SID, Agent: q.Agent, loginReply: out}
		d.mu.Unlock()
		writeJSON(w, 200, out)
	})
	mux.HandleFunc("POST /api/helpers/remove", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			Candidate string `json:"candidate_sid"`
			ID        string `json:"id"`
			SID       string `json:"sid"` // 网页看到的那次配对：它重新配过对的话，旧网页删不掉新的
		}
		if json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q) != nil || q.ID == "" {
			writeErr(w, 400, "请求格式不对")
			return
		}
		if err := d.removeHelper(r.Context(), q.ID, true, q.SID, q.Candidate); errors.Is(err, errStalePage) {
			writeErr(w, 409, "这台电脑的配对正在变化，请刷新页面再看")
			return
		} else if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	for _, path := range []string{"/api/unpair", "/api/invite/cancel", "/api/unpair/legacy"} {
		mux.HandleFunc("POST "+path, func(w http.ResponseWriter, r *http.Request) {
			legacy := path == "/api/unpair/legacy"
			var q leaveRequest
			b, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1024))
			if err != nil || json.Unmarshal(b, &q) != nil || q.MainID == "" || q.SID == nil || (*q.SID == "") != legacy {
				writeErr(w, 400, "请刷新网页，核对当前配对或邀请")
				return
			}
			err = d.leave(q, path == "/api/invite/cancel")
			if errors.Is(err, errNotMain) {
				err = errors.New("配对刚刚变了：刷新网页再看看")
			}
			if err != nil {
				writeErr(w, 409, err.Error())
				return
			}
			writeJSON(w, 200, map[string]bool{"ok": true})
		})
	}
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
	mux.HandleFunc("POST /api/requests/new", func(w http.ResponseWriter, r *http.Request) {
		var in struct {
			Prefix string `json:"prefix"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&in) != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		id, err := d.issueRequest(in.Prefix)
		if err != nil {
			writeErr(w, 503, err.Error())
			return
		}
		writeJSON(w, 200, map[string]string{"request_id": id, "install_id": d.installID})
	})
	mux.HandleFunc("POST /api/dispatch", func(w http.ResponseWriter, r *http.Request) {
		var req DispatchRequest
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req); err != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		if req.RequestID == "" {
			writeErr(w, 400, "请先登记新任务编号")
			return
		}
		j, err := d.dispatch(r.Context(), req)
		var pending pendingRequest
		if errors.As(err, &pending) {
			writeJSON(w, 409, map[string]any{"error": pending.Error(), "pending_request_id": string(pending)})
			return
		}
		if errors.Is(err, errMaybeSent) {
			// 说不准对方收没收到：网页要保留同一个编号，用"确认上一次派活"再查，不能换编号重派
			out := map[string]any{"error": strings.TrimSuffix(err.Error(), errMaybeSent.Error()), "uncertain": true, "request_id": req.RequestID}
			if errors.Is(err, errUnknownRequest) {
				out["unknown_request_id"] = true
			}
			d.mu.Lock()
			if rec, ok := d.sentTo[req.RequestID]; ok && req.RequestID != "" { // 自动挑电脑时告诉 AI 实际挑了哪台；重试仍用原来的参数
				out["picked_computer"], out["picked_agent"] = rec.Computer, rec.Agent
			}
			d.mu.Unlock()
			writeJSON(w, 503, out)
			return
		}
		var refused dispatchRefused
		if errors.As(err, &refused) || errors.Is(err, errVoided) {
			writeJSON(w, 409, map[string]any{"error": err.Error(), "state": "not_sent", "request_id": req.RequestID})
			return
		}
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, j)
	})
	mux.HandleFunc("POST /api/requests/{rid}/abandon", func(w http.ResponseWriter, r *http.Request) {
		var in struct {
			Install string `json:"install_id"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&in) != nil || in.Install == "" || in.Install != d.installID {
			writeErr(w, 409, "请刷新页面后核对「最近的活」")
			return
		}
		state, err := d.abandonState(r.PathValue("rid"))
		if err != nil {
			writeErr(w, 500, "记不下："+err.Error())
			return
		}
		writeJSON(w, 200, map[string]any{"ok": true, "state": state})
	})
	mux.HandleFunc("POST /api/requests/{rid}/confirm", func(w http.ResponseWriter, r *http.Request) { // POST：会写派活记录，维护时一起挡住
		ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
		defer cancel()
		var in struct {
			Install string `json:"install_id"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&in) != nil || in.Install == "" || in.Install != d.installID {
			out, _ := unsure("这个编号来自旧安装，请核对「最近的活」")
			writeJSON(w, 200, out)
			return
		}
		out, _ := d.confirmRequest(ctx, r.PathValue("rid"))
		writeJSON(w, 200, out)
	})
	mux.HandleFunc("POST /api/jobs/{computer}/{id}/cancel", func(w http.ResponseWriter, r *http.Request) {
		c, id := r.PathValue("computer"), r.PathValue("id")
		if d.isSelf(c) {
			ok := d.jobs.Cancel(id)
			writeJSON(w, 200, map[string]any{"ok": ok, "message": map[bool]string{true: "正在停止", false: "这个活已经结束了"}[ok]})
			return
		}
		p, err := d.resolvePeer(c)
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
		var q struct {
			ID string `json:"id"` // 要重新查的帮手；不填 = 正在加的那台
		}
		_ = json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&q)
		if q.ID == "" {
			if rec := d.currentPair(); rec != nil {
				q.ID = rec.PairedID
			}
		}
		if q.ID == "" {
			writeJSON(w, 200, map[string]any{"ok": true, "at": time.Now()})
			return
		}
		if !d.cfg.canDispatchTo(q.ID) {
			writeErr(w, 404, "那台电脑不在你的帮手名单里")
			return
		}
		p, err := d.node.PeerByID(q.ID)
		if err != nil || !p.Online {
			writeErr(w, 503, "那台电脑现在不在线：打开它、确认没有睡眠，再点重新检测")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		if err := d.peerPost(ctx, p, "/peer/recheck", map[string]string{}, nil, 5*time.Second); err != nil {
			writeErr(w, 502, "请那台电脑重新检测没成功："+err.Error())
			return
		}
		writeJSON(w, 200, map[string]any{"ok": true, "at": time.Now()})
	})

	d.orcaRoutes(mux)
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
			// 网页：会话 cookie（SameSite=Strict）+ 这个会话的页面口令（别的网页拿不到）
			ws, ok := d.session(r)
			k := r.Header.Get("X-HiveLAN-UI")
			byWeb := ok && ws.hasKey(k)
			if !byToken && !byWeb {
				writeErr(w, 401, "请从 HiveLAN 打开（~/.local/bin/hivelan open）")
				return
			}
		}
		// 正在接活的 agent 只能看电脑和活的情况，不能派活、改配对、登记项目、暂停、开网页，也看不到邀请
		if m := r.Header.Get("X-HiveLAN-Job"); m != "" && !(r.Method == "GET" && (r.URL.Path == "/api/status" ||
			(strings.HasPrefix(r.URL.Path, "/api/jobs/") && strings.HasSuffix(r.URL.Path, "/"+m)))) {
			writeErr(w, 403, "正在接活的 agent 只能查看，不能派活或改设置")
			return
		}
		// 查询配对进度也可能写入试跑结果。
		if (r.Method == "POST" && r.URL.Path != "/api/maintenance") || r.URL.Path == "/api/pair" {
			if !d.beginOperation() {
				writeErr(w, 409, errMaintenance.Error())
				return
			}
			defer d.endOperation()
		}
		mux.ServeHTTP(w, r)
	})
}

// statusView：网页和命令行看的整体情况。
func (d *Daemon) statusView() map[string]any {
	st := d.cfg.snapshot()
	projects := st.Projects
	if projects == nil {
		projects = map[string]string{}
	}
	bind, inviteMain, inviteSID := "", "", ""
	mesh := d.meshOn(st)
	if st.Role == "helper" {
		st.recoverUnpair()
		mesh = false
		if st.Invite != nil {
			inviteMain, inviteSID = st.Invite.MainID, st.Invite.SID
		}
		switch {
		case st.Unpairing != "":
			bind = "unpairing"
		case st.MainID == "":
			bind = "unbound"
		case st.BoundSID == "":
			bind = "verify"
		default:
			bind = bindName(unpairState(st.MainID, st.BoundSID))
			mesh = bind == "ok" && !st.PairPending && st.meshLive()
		}
	}
	r := readBindings()
	computers := d.computersWith(st, r)
	upgrades := 0
	for _, computer := range computers {
		if computer.NeedsUpgrade {
			upgrades++
		}
	}
	meshPaused := bind == "ok" && !st.PairPending && !mesh && (st.Mesh || meshOutOfSync(st))
	net, pending := d.node.Status(), d.unconfirmed()
	awaiting := awaitingInvite(st)
	return map[string]any{"next_action": homeAction(st, net, computers, pending, d.recentExpiry(), bind, awaiting), "net": net, "name": d.node.name, "display": displayName(), "version": version, "build": build,
		"install_id": d.installID, "request_generation": d.history.generation, "records_ready": d.recordsReady(), "pid": os.Getpid(), "instance": instanceID(), "maintenance_proto": maintenanceProto,
		"maintenance": d.cfg.maintaining(), "computers": computers, "mesh_upgrade": upgrades, "mesh_paused": meshPaused, "projects": projects, "paused": st.Paused,
		"role": st.Role, "main_id": st.MainID, "bound_sid": st.BoundSID, "helpers": st.Helpers, "group": st.Group, "mesh": mesh, "unconfirmed": pending, "group_pending": d.groupPending(st, r), "pair_pending": st.PairPending,
		"bind": bind, "unpairing": st.Unpairing != "", "invite_main_id": inviteMain, "invite_sid": inviteSID, "awaiting": awaiting}
}

// pairView：网页"加一台电脑"需要的全部状态，网页据此自动打勾。
func (d *Daemon) pairView(ctx context.Context) map[string]any {
	out := map[string]any{"active": false}
	rec := d.currentPair()
	if rec == nil {
		st := d.cfg.snapshot()
		if d.recentExpiry() || (st.Role == "main" && st.Pair != nil && st.Pair.PairedID == "") { // 邀请过期了：告诉网页，别悄悄回到首页
			out["expired"] = true
			if st.Pair != nil && st.Pair.TargetID != "" {
				out["target_id"] = st.Pair.TargetID
			}
		}
		return out
	}
	out["active"], out["sid"], out["expires"], out["created"], out["hidden"] = true, rec.SID, rec.Expires, rec.Created, rec.Hidden
	if rec.Secret != "" && rec.PairedID == "" { // 配好以后密钥已经清掉，也不再需要那句话
		say, cmd := d.installSentence(formatInvite(d.node.Status().SelfID, rec.SID, rec.Secret, rec.Expires))
		out["say"], out["cmd"] = say, cmd
	}
	d.mu.Lock()
	if d.found != nil && d.found.SID == rec.SID && time.Since(d.found.At) < 2*time.Minute {
		f := *d.found
		out["found"] = &f
	}
	d.mu.Unlock()
	if rec.PairedID != "" {
		out["paired"] = map[string]string{"id": rec.PairedID, "name": rec.PairedName}
		out["bind"] = "revoked"
		for _, c := range d.computers() {
			if c.ID == rec.PairedID {
				out["computer"] = c
				out["bind"], out["needs_upgrade"] = c.Bind, c.NeedsUpgrade
				if rec.TestErr == "" && (c.Bind != "ok" || (c.Info != nil && (c.Info.Pending || c.Info.Awaiting))) {
					return out
				}
			}
		}
		if out["computer"] == nil {
			return out
		}
	}
	out["attempt"] = rec.TestAttempt
	switch {
	case rec.TestID != "":
		if j, err := d.job(ctx, rec.PairedID, rec.TestID); err == nil {
			v := testVerdict(j)
			out["test"] = map[string]any{"status": v, "result": truncate(j.Result, 200), "error": j.Error, "agent": j.Req.Agent, "warning": j.Warning,
				"save_warning": j.SaveWarning, "execution_status": j.ExecutionStatus}
			if v == "ok" && !rec.TestPassed { // 记下"试跑通过了"：以后那台关机了也不会又显示没完成
				_ = d.cfg.update(func(c *ConfigData) error {
					if c.Pair != nil && c.Pair.SID == rec.SID && c.Pair.TestID == rec.TestID {
						c.Pair.TestPassed, c.Pair.TestWarn, c.Pair.TestResult = true, truncate(j.Warning, 300), truncate(j.Result, 200)
					}
					return nil
				})
			}
		} else if rec.TestPassed {
			out["test"] = map[string]any{"status": "ok", "agent": rec.TestAgent, "warning": rec.TestWarn, "result": rec.TestResult}
		} else {
			out["test"] = map[string]any{"status": "unknown", "error": err.Error(), "agent": rec.TestAgent}
		}
	case rec.TestErr != "":
		out["test"] = map[string]any{"status": "failed", "error": "试跑没成功：" + rec.TestErr, "agent": rec.TestAgent, "unsure": rec.TestUnsure}
	case rec.TestAttempt > 0 && rec.TestAgent == "" && time.Since(rec.TestAt) > time.Minute: // 老版本留下的、没派完的试跑
		out["test"] = map[string]any{"status": "failed", "error": "上一次试跑没有完成，点「再试一次」"}
	case rec.TestAttempt > 0:
		out["test"] = map[string]any{"status": "queued", "agent": rec.TestAgent}
	}
	d.mu.Lock()
	if l := d.relay; l != nil && l.PairedID == rec.PairedID && l.SID == rec.SID && time.Now().Before(l.Expires) {
		out["login"] = *l
	}
	d.mu.Unlock()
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
	return d.cfg.update(func(c *ConfigData) error {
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
	cfg, err := loadConfigOpt(false) // 只读：不新建、不迁移设置文件
	if err != nil {
		return nil, err
	}
	b, err := os.ReadFile(stateDir() + "/token")
	if err != nil {
		return nil, errors.New("HiveLAN 还没运行过：先运行 ~/.local/bin/hivelan up")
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
		return errors.New("连不上本机的 HiveLAN 后台（运行 ~/.local/bin/hivelan up 了吗？）")
	}
	return readJSON(resp, out)
}
