package main

// 内嵌网络：用 tsnet 把 Tailscale 嵌进程序。用户只需要"登录账号"，不用装 Tailscale App、不用管理员权限。
// 内部一律用设备的稳定编号（StableNodeID）区分电脑，名字只用来显示。

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"tailscale.com/client/local"
	"tailscale.com/tsnet"
)

const (
	hostPrefix = "hivelan-"
	peerPort   = 7789
)

type Node struct {
	ts   *tsnet.Server
	name string // 本机在网络里的名字：hivelan-<电脑名>

	mu       sync.Mutex
	lc       *local.Client
	state    string // starting / needs_login / running / error
	stateErr string
	authURL  string
	account  string
	selfUser int64
	selfID   string
	proxy    string               // 自动启用的本机代理（中国网络环境）
	peers    map[string]*PeerView // key: 稳定编号
	fails    int                  // 连续查不到本机状态的次数
}

// PeerView 是从别的电脑拿到的最新情况。
type PeerView struct {
	ID        string    `json:"id"`
	Name      string    `json:"name"` // 显示名（重名时会加编号后缀）
	Addr      string    `json:"-"`
	Online    bool      `json:"online"`
	Info      *Info     `json:"info,omitempty"`
	Error     string    `json:"error,omitempty"`
	LatencyMs int64     `json:"latency_ms"`
	Updated   time.Time `json:"updated"`
	Stale     bool      `json:"stale"` // 现在连不上，显示的是最后一次的情况
}

func stateDir() string {
	if d := os.Getenv("HIVELAN_HOME"); d != "" {
		return d
	}
	h, _ := os.UserHomeDir()
	return filepath.Join(h, ".hivelan")
}

func machineName() string {
	n, _ := os.Hostname()
	n = strings.ToLower(strings.TrimSuffix(n, ".local"))
	var b strings.Builder
	for _, r := range n {
		if r >= 'a' && r <= 'z' || r >= '0' && r <= '9' {
			b.WriteRune(r)
		} else {
			b.WriteRune('-')
		}
	}
	s := strings.Trim(b.String(), "-")
	for strings.Contains(s, "--") {
		s = strings.ReplaceAll(s, "--", "-")
	}
	if s == "" {
		s = "computer"
	}
	if len(s) > 40 {
		s = s[:40]
	}
	return s
}

func NewNode(cfg *Config) *Node {
	name := hostPrefix + cfg.Name
	// 包大小：有的网络（实测：5G 路由器 + IPv6）大于约 1200 字节的包会被丢，表现为"小数据正常、大数据卡死"。
	// 网络库默认 1280，这里默认调小到 1200（用户自己设了 TS_DEBUG_MTU 就不动）。
	if os.Getenv("TS_DEBUG_MTU") == "" {
		os.Setenv("TS_DEBUG_MTU", strconv.Itoa(cfg.MTU))
	}
	quiet := func(string, ...any) {}
	ts := &tsnet.Server{
		Dir:      filepath.Join(stateDir(), "net"),
		Hostname: name,
		Logf:     quiet, // 网络库日志太多；登录网址等也不写进日志（UserLogf）
		UserLogf: quiet,
	}
	if os.Getenv("HIVELAN_DEBUG") != "" {
		ts.Logf, ts.UserLogf = log.Printf, log.Printf
	}
	return &Node{ts: ts, name: name, state: "starting", peers: map[string]*PeerView{}}
}

// Start 连网（在后台 goroutine 里调用，不阻塞网页）。
func (n *Node) Start() {
	p := autoProxy()
	n.mu.Lock()
	n.proxy = p
	n.mu.Unlock()
	if err := n.ts.Start(); err != nil {
		n.setErr("启动网络失败：" + err.Error())
		return
	}
	lc, err := n.ts.LocalClient()
	if err != nil {
		n.setErr(err.Error())
		return
	}
	n.mu.Lock()
	n.lc = lc
	n.mu.Unlock()
}

func (n *Node) setErr(msg string) {
	n.mu.Lock()
	n.state, n.stateErr = "error", msg
	n.mu.Unlock()
	log.Print(msg)
}

func (n *Node) client() *local.Client {
	n.mu.Lock()
	defer n.mu.Unlock()
	return n.lc
}

// NetStatus 给网页和 doctor 看。
type NetStatus struct {
	State   string `json:"state"`
	Error   string `json:"error,omitempty"`
	AuthURL string `json:"auth_url,omitempty"`
	Account string `json:"account,omitempty"`
	Proxy   string `json:"proxy,omitempty"`
	SelfID  string `json:"self_id,omitempty"`
}

func (n *Node) Status() NetStatus {
	n.mu.Lock()
	defer n.mu.Unlock()
	return NetStatus{State: n.state, Error: n.stateErr, AuthURL: n.authURL, Account: n.account, Proxy: n.proxy, SelfID: n.selfID}
}

func (n *Node) LoggedIn() bool { return n.Status().State == "running" }

// poll 更新登录状态。登录丢失或本机变成"标签设备"时清空身份，派活立即失效。
func (n *Node) poll(ctx context.Context) {
	lc := n.client()
	if lc == nil {
		return
	}
	st, err := lc.StatusWithoutPeers(ctx)
	n.mu.Lock()
	defer n.mu.Unlock()
	if err != nil {
		// 连续 3 次查不到就当作没登录：不再接别的电脑的活，免得用过期的身份判断
		if n.fails++; n.fails >= 3 {
			n.selfUser, n.selfID, n.account = 0, "", ""
			n.peers = map[string]*PeerView{}
			n.state, n.stateErr = "error", "查不到本机的网络状态（网络组件没响应），正在重试"
		}
		return
	}
	n.fails = 0
	tagged := st.Self != nil && st.Self.Tags != nil && st.Self.Tags.Len() > 0
	if st.BackendState == "Running" && st.Self != nil && !tagged {
		n.state, n.stateErr, n.authURL = "running", "", ""
		n.selfUser = int64(st.Self.UserID)
		n.selfID = string(st.Self.ID)
		if u, ok := st.User[st.Self.UserID]; ok {
			n.account = u.LoginName
		}
		return
	}
	n.selfUser, n.selfID, n.account = 0, "", ""
	n.peers = map[string]*PeerView{} // 退出登录或换账号：旧账号的电脑列表作废
	if tagged {
		n.state, n.stateErr = "error", "这台电脑在网络里被设成了标签设备，HiveLAN 不支持，请用普通账号登录"
		return
	}
	n.state, n.authURL = "needs_login", st.AuthURL
}

// Caller 是经过核验的请求方。
type Caller struct {
	ID          string // 稳定编号
	Name        string
	expectedSID *string // 网络接活时必填，空字符串表示发送方没有带配对编号
}

// identify：对方必须和本机是同一个账号的普通设备（不是标签设备、不是别人共享进来的设备）。
func (n *Node) identify(ctx context.Context, remoteAddr string) (Caller, error) {
	lc := n.client()
	n.mu.Lock()
	self := n.selfUser
	n.mu.Unlock()
	if lc == nil || self == 0 {
		return Caller{}, errors.New("这台电脑还没登录")
	}
	who, err := lc.WhoIs(ctx, remoteAddr)
	if err != nil || who == nil || who.Node == nil {
		return Caller{}, errors.New("认不出对方")
	}
	nd := who.Node
	if nd.IsTagged() || int64(nd.User) != self || nd.Sharer != 0 || nd.StableID == "" {
		return Caller{}, errors.New("只接受同一个账号的电脑")
	}
	return Caller{ID: string(nd.StableID), Name: strings.Split(nd.ComputedName, ".")[0]}, nil
}

func (n *Node) ListenPeers() (net.Listener, error) {
	return n.ts.Listen("tcp", fmt.Sprintf(":%d", peerPort))
}

// RefreshPeers 找出网络里所有同账号的 hivelan 电脑，并向每台要最新情况。
func (n *Node) RefreshPeers(ctx context.Context) bool {
	lc := n.client()
	if lc == nil || !n.LoggedIn() {
		return false
	}
	st, err := lc.Status(ctx)
	if err != nil || st.Self == nil {
		return false
	}
	type found struct {
		id, host, addr string
		online         bool
	}
	var fs []found
	count := map[string]int{n.name: 1} // 和本机重名也要区分
	for _, p := range st.Peer {
		host := strings.ToLower(p.HostName)
		if !strings.HasPrefix(host, hostPrefix) || p.UserID != st.Self.UserID || len(p.TailscaleIPs) == 0 {
			continue
		}
		if (p.Tags != nil && p.Tags.Len() > 0) || p.ShareeNode || p.ID == "" { // 标签设备、别人共享进来的设备不算
			continue
		}
		fs = append(fs, found{string(p.ID), host, net.JoinHostPort(p.TailscaleIPs[0].String(), strconv.Itoa(peerPort)), p.Online})
		count[host]++
	}
	hc := n.PeerClient(6 * time.Second)
	var wg sync.WaitGroup
	seen := map[string]bool{}
	for _, f := range fs {
		f := f
		seen[f.id] = true
		name := f.host
		if count[f.host] > 1 {
			name = f.host + "-" + shortID(f.id)
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			v := &PeerView{ID: f.id, Name: name, Addr: f.addr, Online: f.online, Updated: time.Now()}
			if f.online {
				t0 := time.Now()
				var info Info
				if err := getJSON(ctx, hc, "http://"+f.addr+"/peer/info", &info); err != nil {
					v.Error, v.Online = "连不上："+shortErr(err), false
				} else {
					v.Info, v.LatencyMs = &info, time.Since(t0).Milliseconds()
				}
			} else {
				v.Error = "不在线（关机了，或者没运行 HiveLAN）"
			}
			n.mu.Lock()
			if old := n.peers[f.id]; v.Info == nil && old != nil && old.Info != nil {
				v.Info, v.Stale, v.Updated = old.Info, true, old.Updated // 掉线时保留最后一次的情况
			}
			n.peers[f.id] = v
			n.mu.Unlock()
		}()
	}
	wg.Wait()
	n.mu.Lock()
	for k := range n.peers {
		if !seen[k] {
			delete(n.peers, k)
		}
	}
	n.mu.Unlock()
	return ctx.Err() == nil
}

func shortID(id string) string {
	if len(id) > 4 {
		id = id[len(id)-4:]
	}
	return strings.ToLower(id)
}

func (n *Node) Peers() []*PeerView {
	n.mu.Lock()
	defer n.mu.Unlock()
	out := make([]*PeerView, 0, len(n.peers))
	for _, p := range n.peers {
		c := *p
		out = append(out, &c)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

// FindPeer 按稳定编号或显示名找电脑；名字有歧义时报错。
func (n *Node) FindPeer(key string) (*PeerView, error) {
	return findPeerIn(n.Peers(), key)
}

// looksLikeID：Tailscale 的稳定编号（n…CNTRL）。用户给的是编号时只按编号找。
func looksLikeID(s string) bool {
	s = strings.TrimSpace(s)
	return len(s) > 6 && strings.HasPrefix(s, "n") && strings.HasSuffix(s, "CNTRL")
}

// PeerByID 只按稳定编号找（派活、查询、取消、登录、解除都用它）：原来那台不在了就报错，绝不按名字找到别的电脑。
func (n *Node) PeerByID(id string) (*PeerView, error) {
	for _, p := range n.Peers() {
		if id != "" && p.ID == id {
			return p, nil
		}
	}
	return nil, fmt.Errorf("现在找不到那台电脑（编号 %s）：它可能关机或断网了", id)
}

func findPeerIn(peers []*PeerView, key string) (*PeerView, error) {
	k := strings.ToLower(strings.TrimSpace(key))
	var hits []*PeerView
	for _, p := range peers {
		if strings.EqualFold(p.ID, k) || p.Name == k || p.Name == hostPrefix+k {
			hits = append(hits, p)
		}
	}
	switch len(hits) {
	case 0:
		return nil, fmt.Errorf("找不到电脑 %q", key)
	case 1:
		return hits[0], nil
	}
	return nil, fmt.Errorf("有好几台电脑都叫 %q，请用带编号的名字", key)
}

// PeerClient 访问别的电脑：不跟随重定向，避免被引到别处。
func (n *Node) PeerClient(timeout time.Duration) *http.Client {
	c := n.ts.HTTPClient()
	c.Timeout = timeout
	c.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	return c
}

func getJSON(ctx context.Context, c *http.Client, url string, out any) error {
	req, _ := http.NewRequestWithContext(ctx, "GET", url, nil)
	req.Header.Set("X-HiveLAN-Peer", "1")
	resp, err := c.Do(req)
	if err != nil {
		return err
	}
	return readJSON(resp, out)
}

func readJSON(resp *http.Response, out any) error {
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if resp.StatusCode != 200 {
		var e struct{ Error string }
		if json.Unmarshal(body, &e) == nil && e.Error != "" {
			return errors.New(e.Error)
		}
		return fmt.Errorf("%s", resp.Status)
	}
	if out == nil {
		return nil
	}
	return json.Unmarshal(body, out)
}

func shortErr(err error) string {
	s := err.Error()
	if strings.Contains(s, "deadline") || strings.Contains(s, "timeout") || strings.Contains(s, "Timeout") {
		return "超时"
	}
	if len(s) > 120 {
		s = s[:120]
	}
	return s
}
