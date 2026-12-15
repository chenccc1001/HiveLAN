package main

// 后台：
//   本机接口 127.0.0.1:<web_port>：网页 + 给 MCP 用的接口（要带本机口令）
//   网络接口 hivelan-<名字>:7789：只给同一账号的其他 hivelan 电脑用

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
	"os"
	"os/exec"
	"sort"
	"strings"
	"time"
)

//go:embed web.html
var webHTML string

type Daemon struct {
	cfg   *Config
	node  *Node
	jobs  *JobRunner
	token string
}

func runDaemon(openBrowser bool) error {
	cfg, err := loadConfig()
	if err != nil {
		return fmt.Errorf("读设置失败：%w", err)
	}
	token, err := localToken()
	if err != nil {
		return err
	}
	d := &Daemon{cfg: cfg, node: NewNode(cfg), jobs: NewJobRunner(cfg), token: token}

	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", cfg.WebPort))
	if err != nil {
		return fmt.Errorf("端口 %d 被占用（hivelan 是不是已经在运行？）：%w", cfg.WebPort, err)
	}
	if err := d.node.Start(); err != nil {
		return fmt.Errorf("启动网络失败：%w", err)
	}
	pl, err := d.node.ListenPeers()
	if err != nil {
		return fmt.Errorf("网络监听失败：%w", err)
	}
	go func() { log.Println(http.Serve(pl, d.peerMux())) }()
	go d.loop()

	url := fmt.Sprintf("http://127.0.0.1:%d", cfg.WebPort)
	log.Printf("HiveLAN %s 已启动：本机名字 %s，网页 %s", version, d.node.name, url)
	if openBrowser {
		_ = exec.Command("open", url).Start()
	}
	return http.Serve(ln, d.localMux())
}

func (d *Daemon) loop() {
	shown := ""
	for {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		ok, authURL, _ := d.node.LoginState(ctx)
		if !ok && authURL != "" && authURL != shown {
			shown = authURL
			log.Printf("请登录（打开网页 http://127.0.0.1:%d 点登录，或直接打开）：%s", d.cfg.WebPort, authURL)
		}
		if ok {
			d.node.RefreshPeers(ctx)
		}
		cancel()
		time.Sleep(3 * time.Second)
	}
}

// ---------- 网络接口（给其他电脑） ----------

func (d *Daemon) peerMux() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /peer/info", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, localInfo(d.cfg, d.jobs))
	})
	mux.HandleFunc("POST /peer/jobs", func(w http.ResponseWriter, r *http.Request) {
		var req JobRequest
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req); err != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		req.From = r.Header.Get("X-HiveLAN-From-Verified")
		j, err := d.jobs.Submit(req, localInfo(d.cfg, d.jobs))
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, j)
	})
	mux.HandleFunc("GET /peer/jobs", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.jobs.List(30))
	})
	mux.HandleFunc("GET /peer/jobs/{id}", func(w http.ResponseWriter, r *http.Request) {
		if j := d.jobs.Get(r.PathValue("id"), true); j != nil {
			writeJSON(w, 200, j)
			return
		}
		writeErr(w, 404, "没有这个活")
	})
	mux.HandleFunc("POST /peer/jobs/{id}/cancel", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]bool{"ok": d.jobs.Cancel(r.PathValue("id"))})
	})
	// 每个请求都先核对身份：必须是同一个账号的电脑
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		from, ok := d.node.sameOwner(ctx, r.RemoteAddr)
		cancel()
		if !ok {
			writeErr(w, 403, "只接受同一账号的电脑")
			return
		}
		r.Header.Set("X-HiveLAN-From-Verified", from)
		mux.ServeHTTP(w, r)
	})
}

// ---------- 本机接口（给网页和 MCP） ----------

type Computer struct {
	Name      string `json:"name"`
	Self      bool   `json:"self"`
	Online    bool   `json:"online"`
	Info      *Info  `json:"info,omitempty"`
	Error     string `json:"error,omitempty"`
	LatencyMs int64  `json:"latency_ms"`
}

func (d *Daemon) computers() []Computer {
	self := localInfo(d.cfg, d.jobs)
	out := []Computer{{Name: self.Name, Self: true, Online: true, Info: &self}}
	for _, p := range d.node.Peers() {
		out = append(out, Computer{Name: p.Name, Online: p.Online, Info: p.Info, Error: p.Error, LatencyMs: p.LatencyMs})
	}
	return out
}

type DispatchRequest struct {
	Computer string `json:"computer"` // 名字，或 "auto"
	JobRequest
}

// pick：computer=auto 时，挑能用这个 agent、最闲的那台；优先别的电脑，没有才用本机。
func (d *Daemon) pick(req *DispatchRequest) (string, error) {
	cs := d.computers()
	name := strings.ToLower(strings.TrimSpace(req.Computer))
	if req.Agent == "" || req.Agent == "auto" {
		req.Agent = ""
	}
	agents := []string{req.Agent}
	if req.Agent == "" {
		agents = []string{"codex", "claude"}
	}
	type cand struct {
		name, agent string
		score       float64
		self        bool
	}
	var cands []cand
	var reasons []string
	for _, c := range cs {
		if name != "" && name != "auto" && c.Name != name && c.Name != hostPrefix+name {
			continue
		}
		if !c.Online || c.Info == nil {
			reasons = append(reasons, c.Name+"：不在线")
			continue
		}
		for _, a := range agents {
			if ok, why := c.Info.usable(a); ok {
				cands = append(cands, cand{c.Name, a, busyScore(c.Info), c.Self})
				break
			} else {
				reasons = append(reasons, c.Name+"："+why)
			}
		}
	}
	if len(cands) == 0 {
		if name != "" && name != "auto" && len(reasons) == 0 {
			return "", fmt.Errorf("找不到电脑 %s（用 hivelan_computers 看有哪些）", req.Computer)
		}
		return "", errors.New("没有能接这个活的电脑：" + strings.Join(reasons, "；"))
	}
	sort.Slice(cands, func(i, j int) bool {
		if cands[i].self != cands[j].self {
			return !cands[i].self
		}
		return cands[i].score < cands[j].score
	})
	req.Agent = cands[0].agent
	return cands[0].name, nil
}

func (d *Daemon) dispatch(ctx context.Context, req DispatchRequest) (*Job, error) {
	target, err := d.pick(&req)
	if err != nil {
		return nil, err
	}
	if target == d.node.name {
		req.JobRequest.From = d.node.name + "（本机）"
		return d.jobs.Submit(req.JobRequest, localInfo(d.cfg, d.jobs))
	}
	p := d.node.Peer(target)
	if p == nil {
		return nil, errors.New("找不到电脑 " + target)
	}
	body, _ := json.Marshal(req.JobRequest)
	hreq, _ := http.NewRequestWithContext(ctx, "POST", "http://"+p.Addr+"/peer/jobs", bytes.NewReader(body))
	hreq.Header.Set("Content-Type", "application/json")
	resp, err := d.node.PeerClient(20 * time.Second).Do(hreq)
	if err != nil {
		return nil, errors.New("连不上 " + target + "：" + shortErr(err))
	}
	defer resp.Body.Close()
	return decodeJob(resp)
}

func decodeJob(resp *http.Response) (*Job, error) {
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if resp.StatusCode != 200 {
		var e struct{ Error string }
		_ = json.Unmarshal(b, &e)
		if e.Error == "" {
			e.Error = resp.Status
		}
		return nil, errors.New(e.Error)
	}
	var j Job
	return &j, json.Unmarshal(b, &j)
}

func (d *Daemon) job(ctx context.Context, computer, id string) (*Job, error) {
	if computer == "" || computer == d.node.name || hostPrefix+computer == d.node.name {
		if j := d.jobs.Get(id, true); j != nil {
			return j, nil
		}
		return nil, errors.New("本机没有这个活")
	}
	p := d.node.Peer(computer)
	if p == nil {
		return nil, errors.New("找不到电脑 " + computer)
	}
	var j Job
	if err := getJSON(ctx, d.node.PeerClient(15*time.Second), "http://"+p.Addr+"/peer/jobs/"+id, &j); err != nil {
		return nil, err
	}
	return &j, nil
}

func (d *Daemon) allJobs(ctx context.Context) []*Job {
	all := d.jobs.List(20)
	for _, p := range d.node.Peers() {
		if !p.Online {
			continue
		}
		var js []*Job
		if getJSON(ctx, d.node.PeerClient(5*time.Second), "http://"+p.Addr+"/peer/jobs", &js) == nil {
			all = append(all, js...)
		}
	}
	sort.Slice(all, func(i, j int) bool { return all[i].Created.After(all[j].Created) })
	if len(all) > 40 {
		all = all[:40]
	}
	return all
}

func (d *Daemon) localMux() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		io.WriteString(w, strings.Replace(webHTML, "__TOKEN__", d.token, 1))
	})
	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) {
		ok, authURL, login := d.node.LoginState(r.Context())
		writeJSON(w, 200, map[string]any{"logged_in": ok, "auth_url": authURL, "account": login,
			"name": d.node.name, "version": version, "computers": d.computers()})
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
		if c == d.node.name {
			writeJSON(w, 200, map[string]bool{"ok": d.jobs.Cancel(id)})
			return
		}
		p := d.node.Peer(c)
		if p == nil {
			writeErr(w, 404, "找不到电脑")
			return
		}
		req, _ := http.NewRequestWithContext(r.Context(), "POST", "http://"+p.Addr+"/peer/jobs/"+id+"/cancel", nil)
		resp, err := d.node.PeerClient(10 * time.Second).Do(req)
		if err != nil {
			writeErr(w, 502, shortErr(err))
			return
		}
		resp.Body.Close()
		writeJSON(w, 200, map[string]bool{"ok": resp.StatusCode == 200})
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// 防 DNS 重绑定：只认 127.0.0.1 / localhost
		host := r.Host
		if h, _, err := net.SplitHostPort(host); err == nil {
			host = h
		}
		if host != "127.0.0.1" && host != "localhost" {
			writeErr(w, 403, "只能从本机访问")
			return
		}
		// 接口要带本机口令（网页里自带；MCP 从 ~/.hivelan/token 读），防止别的网站冒充你发请求
		if strings.HasPrefix(r.URL.Path, "/api/") && r.Header.Get("X-HiveLAN-Token") != d.token {
			writeErr(w, 401, "缺少本机口令")
			return
		}
		mux.ServeHTTP(w, r)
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

// ---------- 命令行和 MCP 用的本机客户端 ----------

type localClient struct {
	base, token string
	hc          *http.Client
}

func newLocalClient() (*localClient, error) {
	cfg, err := loadConfig()
	if err != nil {
		return nil, err
	}
	b, err := os.ReadFile(stateDir() + "/token")
	if err != nil {
		return nil, errors.New("hivelan 还没运行过：先运行 hivelan up")
	}
	return &localClient{base: fmt.Sprintf("http://127.0.0.1:%d", cfg.WebPort), token: strings.TrimSpace(string(b)),
		hc: &http.Client{Timeout: 30 * time.Second}}, nil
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
	resp, err := c.hc.Do(req)
	if err != nil {
		return errors.New("连不上本机的 hivelan 后台（运行 hivelan up 了吗？）")
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if resp.StatusCode != 200 {
		var e struct{ Error string }
		_ = json.Unmarshal(b, &e)
		if e.Error == "" {
			e.Error = resp.Status
		}
		return errors.New(e.Error)
	}
	return json.Unmarshal(b, out)
}
