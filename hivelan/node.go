package main

// 内嵌网络：用 tsnet 把 Tailscale 嵌进程序。用户只需要"登录账号"，不用装 Tailscale App、不用管理员权限。
// 只有登录同一个账号的 hivelan 电脑才能互相访问（见 sameOwner）。

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"tailscale.com/client/local"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
)

const (
	hostPrefix = "hivelan-"
	peerPort   = 7789
)

type Node struct {
	ts   *tsnet.Server
	lc   *local.Client
	name string // 本机在网络里的名字：hivelan-<电脑名>
	Proxy string // 自动启用的本机代理（中国网络环境），没有则为空

	mu       sync.Mutex
	peers    map[string]*PeerView // key: 网络名
	selfUser tailcfg.UserID
}

// PeerView 是从别的电脑拿到的最新情况。
type PeerView struct {
	Name     string    `json:"name"`
	Addr     string    `json:"-"`
	Online   bool      `json:"online"`
	Info     *Info     `json:"info,omitempty"`
	Error    string    `json:"error,omitempty"`
	LatencyMs int64    `json:"latency_ms"`
	Updated  time.Time `json:"updated"`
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
	n = strings.TrimSuffix(n, ".local")
	n = strings.ToLower(n)
	var b strings.Builder
	for _, r := range n {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
		default:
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
	ts := &tsnet.Server{
		Dir:      filepath.Join(stateDir(), "net"),
		Hostname: name,
		Logf:     func(string, ...any) {}, // 网络库的日志太多，默认不打印
	}
	if os.Getenv("HIVELAN_DEBUG") != "" {
		ts.Logf = log.Printf
	}
	return &Node{ts: ts, name: name, peers: map[string]*PeerView{}}
}

func (n *Node) Start() error {
	n.Proxy = autoProxy()
	if err := n.ts.Start(); err != nil {
		return err
	}
	lc, err := n.ts.LocalClient()
	if err != nil {
		return err
	}
	n.lc = lc
	return nil
}

// LoginState 返回：是否已登录、需要打开的登录网址、登录的账号名。
func (n *Node) LoginState(ctx context.Context) (bool, string, string) {
	st, err := n.lc.StatusWithoutPeers(ctx)
	if err != nil {
		return false, "", ""
	}
	if st.BackendState == "Running" && st.Self != nil {
		n.mu.Lock()
		n.selfUser = st.Self.UserID
		n.mu.Unlock()
		login := ""
		if u, ok := st.User[st.Self.UserID]; ok {
			login = u.LoginName
		}
		return true, "", login
	}
	return false, st.AuthURL, ""
}

// sameOwner：对方必须和本机登录的是同一个账号。
func (n *Node) sameOwner(ctx context.Context, remoteAddr string) (string, bool) {
	who, err := n.lc.WhoIs(ctx, remoteAddr)
	if err != nil || who == nil || who.Node == nil {
		return "", false
	}
	n.mu.Lock()
	self := n.selfUser
	n.mu.Unlock()
	if self == 0 || who.Node.User != self || who.Node.IsTagged() {
		return "", false
	}
	return strings.Split(who.Node.ComputedName, ".")[0], true
}

func (n *Node) ListenPeers() (net.Listener, error) {
	return n.ts.Listen("tcp", fmt.Sprintf(":%d", peerPort))
}

// RefreshPeers 找出网络里所有同账号的 hivelan 电脑，并向每台要最新情况。
func (n *Node) RefreshPeers(ctx context.Context) {
	st, err := n.lc.Status(ctx)
	if err != nil || st.Self == nil {
		return
	}
	var found []*ipnstate.PeerStatus
	for _, p := range st.Peer {
		if !strings.HasPrefix(strings.ToLower(p.HostName), hostPrefix) || p.UserID != st.Self.UserID {
			continue
		}
		if len(p.TailscaleIPs) == 0 {
			continue
		}
		found = append(found, p)
	}
	client := n.ts.HTTPClient()
	client.Timeout = 6 * time.Second
	var wg sync.WaitGroup
	seen := map[string]bool{}
	for _, p := range found {
		name := strings.ToLower(p.HostName)
		seen[name] = true
		addr := fmt.Sprintf("%s:%d", p.TailscaleIPs[0], peerPort)
		online := p.Online
		wg.Add(1)
		go func() {
			defer wg.Done()
			v := &PeerView{Name: name, Addr: addr, Online: online, Updated: time.Now()}
			if online {
				t0 := time.Now()
				var info Info
				if err := getJSON(ctx, client, "http://"+addr+"/peer/info", &info); err != nil {
					v.Error = "连不上：" + shortErr(err)
					v.Online = false
				} else {
					v.Info = &info
					v.LatencyMs = time.Since(t0).Milliseconds()
				}
			}
			n.mu.Lock()
			old := n.peers[name]
			if v.Info == nil && old != nil && old.Info != nil {
				v.Info = old.Info // 掉线时保留最后一次的情况
			}
			n.peers[name] = v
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

func (n *Node) Peer(name string) *PeerView {
	n.mu.Lock()
	defer n.mu.Unlock()
	name = strings.ToLower(name)
	if !strings.HasPrefix(name, hostPrefix) {
		name = hostPrefix + name
	}
	if p, ok := n.peers[name]; ok {
		c := *p
		return &c
	}
	return nil
}

func (n *Node) PeerClient(timeout time.Duration) *http.Client {
	c := n.ts.HTTPClient()
	c.Timeout = timeout
	return c
}

func getJSON(ctx context.Context, c *http.Client, url string, out any) error {
	req, _ := http.NewRequestWithContext(ctx, "GET", url, nil)
	resp, err := c.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if resp.StatusCode != 200 {
		return fmt.Errorf("%s: %s", resp.Status, strings.TrimSpace(string(body)))
	}
	return json.Unmarshal(body, out)
}

func shortErr(err error) string {
	s := err.Error()
	if strings.Contains(s, "deadline") || strings.Contains(s, "timeout") {
		return "超时"
	}
	if len(s) > 120 {
		s = s[:120]
	}
	return s
}
