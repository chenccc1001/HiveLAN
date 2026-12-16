package main

// 配对：指挥电脑生成一次性配对码 → 帮手安装时带上 → 两边在网络里对上后，帮手只认这台为指挥电脑。
// 同一 Wi-Fi 时，还没登录的帮手会在局域网里广播"我在等配对"，登录链接用配对码加密，
// 只有拿着配对码的指挥电脑解得开，于是用户可以在指挥电脑上点开授权页。

import (
	"bufio"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os/exec"
	"regexp"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/scrypt"
)

const (
	lanPort      = 7790
	pairValidFor = 30 * time.Minute
	defaultRepo  = "https://github.com/chenccc1001/HiveLAN"
)

// 去掉容易看错的 0/O、1/I/L
const codeAlphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"

func newPairCode() string {
	b := make([]byte, 8)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	out := make([]byte, 0, 9)
	for i, x := range b {
		if i == 4 {
			out = append(out, '-')
		}
		out = append(out, codeAlphabet[int(x)%len(codeAlphabet)])
	}
	return string(out)
}

// normCode：大小写、空格、横线都不讲究。
func normCode(c string) string {
	c = strings.ToUpper(strings.TrimSpace(c))
	c = strings.NewReplacer("-", "", " ", "").Replace(c)
	return c
}

func sameCode(a, b string) bool {
	a, b = normCode(a), normCode(b)
	return a != "" && len(a) == len(b) && subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1
}

// ---------- 指挥电脑这边的"加一台电脑"会话 ----------

type PairSession struct {
	Code       string    `json:"code"`
	Created    time.Time `json:"created"`
	Expires    time.Time `json:"expires"`
	Found      *LANFound `json:"found,omitempty"` // 局域网里发现的、还没登录的帮手
	PairedID   string    `json:"paired_id,omitempty"`
	PairedName string    `json:"paired_name,omitempty"`
	TestID     string    `json:"test_id,omitempty"` // 第 4 步试跑的活
	LoginURL   string    `json:"login_url,omitempty"`
	LoginCode  string    `json:"login_code,omitempty"`
	LoginAgent string    `json:"login_agent,omitempty"`
	LoginErr   string    `json:"login_err,omitempty"`
}

type LANFound struct {
	Name    string    `json:"name"`
	AuthURL string    `json:"auth_url"`
	At      time.Time `json:"at"`
}

func (d *Daemon) pairSnapshot() *PairSession {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.pair == nil {
		return nil
	}
	if time.Now().After(d.pair.Expires) && d.pair.PairedID == "" {
		d.pair = nil
		return nil
	}
	c := *d.pair
	if c.Found != nil {
		f := *c.Found
		c.Found = &f
	}
	return &c
}

// newPair 开始"加一台电脑"：这台电脑从此是指挥电脑。
func (d *Daemon) newPair() (*PairSession, error) {
	if err := d.cfg.update(func(c *Config) error {
		if c.Role == "helper" && c.MainID != "" {
			return errors.New("这台电脑已经是别的电脑的帮手了；请在指挥电脑上加电脑")
		}
		c.Role, c.PairCode = "main", ""
		return nil
	}); err != nil {
		return nil, err
	}
	s := &PairSession{Code: newPairCode(), Created: time.Now(), Expires: time.Now().Add(pairValidFor)}
	d.mu.Lock()
	d.pair = s
	d.mu.Unlock()
	go d.listenLAN(s.Code)
	return d.pairSnapshot(), nil
}

func (d *Daemon) repoURL() string {
	d.cfg.mu.Lock()
	u := d.cfg.RepoURL
	d.cfg.mu.Unlock()
	if strings.HasPrefix(u, "https://") {
		return strings.TrimSuffix(u, ".git")
	}
	return defaultRepo
}

// installSentence：用户复制给那台电脑的 agent 的一句话，和没有 agent 时的一行命令。
func (d *Daemon) installSentence(code string) (string, string) {
	repo := d.repoURL()
	say := fmt.Sprintf("帮我安装 HiveLAN，配对码 %s：%s （照仓库里 SKILL.md 的说明做）", code, repo)
	cmd := fmt.Sprintf("git clone %s ~/HiveLAN-src && bash ~/HiveLAN-src/scripts/install.sh --pair %s", repo, code)
	return say, cmd
}

// pairTick 由主循环调用：有正在等配对的帮手，就带配对码去认领。
func (d *Daemon) pairTick(ctx context.Context) {
	s := d.pairSnapshot()
	if s == nil {
		return
	}
	if s.PairedID != "" {
		d.autoTest(ctx, s) // 第 4 步由后台自动做：网页关着也能完成
		return
	}
	for _, p := range d.node.Peers() {
		if !p.Online || p.Info == nil || !p.Info.Awaiting {
			continue
		}
		body, _ := json.Marshal(map[string]string{"code": s.Code})
		req, _ := http.NewRequestWithContext(ctx, "POST", "http://"+p.Addr+"/peer/pair", strings.NewReader(string(body)))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-HiveLAN-Peer", "1")
		resp, err := d.node.PeerClient(8 * time.Second).Do(req)
		if err != nil {
			continue
		}
		var out map[string]any
		if readJSON(resp, &out) != nil {
			continue // 配对码不对：那是别的会话的帮手
		}
		log.Printf("已和帮手 %s 配对", p.Name)
		_ = d.cfg.update(func(c *Config) error {
			for _, h := range c.Helpers {
				if h.ID == p.ID {
					return nil
				}
			}
			c.Helpers = append(c.Helpers, TrustedDevice{ID: p.ID, Name: p.Name, Added: time.Now()})
			return nil
		})
		d.mu.Lock()
		if d.pair != nil && d.pair.Code == s.Code {
			d.pair.PairedID, d.pair.PairedName = p.ID, p.Name
		}
		d.mu.Unlock()
		d.pushHelpers(ctx)
		return
	}
}

// pushHelpers 把帮手名单发给每个帮手，让帮手之间互相允许。
func (d *Daemon) pushHelpers(ctx context.Context) {
	_, _, _, helpers := d.cfg.roleInfo()
	body, _ := json.Marshal(map[string]any{"helpers": helpers})
	for _, h := range helpers {
		p, err := d.node.FindPeer(h.ID)
		if err != nil || !p.Online {
			continue
		}
		req, _ := http.NewRequestWithContext(ctx, "POST", "http://"+p.Addr+"/peer/helpers", strings.NewReader(string(body)))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-HiveLAN-Peer", "1")
		if resp, err := d.node.PeerClient(8 * time.Second).Do(req); err == nil {
			resp.Body.Close()
		}
	}
}

// ---------- 帮手这边 ----------

func (d *Daemon) peerPair(w http.ResponseWriter, r *http.Request) {
	c := callerOf(r)
	var q struct {
		Code string `json:"code"`
	}
	if json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q) != nil {
		writeErr(w, 400, "请求格式不对")
		return
	}
	d.mu.Lock()
	if d.pairFails >= 30 {
		d.mu.Unlock()
		writeErr(w, 429, "配对码错误次数太多，请重新安装")
		return
	}
	d.mu.Unlock()
	role, mainID, code, _ := d.cfg.roleInfo()
	if role != "helper" || mainID != "" || !sameCode(q.Code, code) {
		d.mu.Lock()
		d.pairFails++
		d.mu.Unlock()
		writeErr(w, 403, "配对码不对")
		return
	}
	err := d.cfg.update(func(cf *Config) error {
		cf.MainID, cf.PairCode = c.ID, ""
		cf.Trusted = []TrustedDevice{{ID: c.ID, Name: c.Name, Added: time.Now()}}
		return nil
	})
	if err != nil {
		writeErr(w, 500, "保存设置失败："+err.Error())
		return
	}
	log.Printf("已成为 %s 的帮手", c.Name)
	writeJSON(w, 200, map[string]bool{"ok": true})
}

// peerHelpers：只接受自己指挥电脑发来的帮手名单。允许名单 = 指挥电脑 + 其他帮手。
func (d *Daemon) peerHelpers(w http.ResponseWriter, r *http.Request) {
	c := callerOf(r)
	_, mainID, _, _ := d.cfg.roleInfo()
	if mainID == "" || c.ID != mainID {
		writeErr(w, 403, "只有指挥电脑能改帮手名单")
		return
	}
	var q struct {
		Helpers []TrustedDevice `json:"helpers"`
	}
	if json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&q) != nil {
		writeErr(w, 400, "请求格式不对")
		return
	}
	self := d.node.Status().SelfID
	err := d.cfg.update(func(cf *Config) error {
		list := []TrustedDevice{{ID: mainID, Name: c.Name, Added: time.Now()}}
		for _, h := range q.Helpers {
			if h.ID != "" && h.ID != self && h.ID != mainID {
				list = append(list, TrustedDevice{ID: h.ID, Name: h.Name, Added: time.Now()})
			}
		}
		cf.Trusted = list
		return nil
	})
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]bool{"ok": true})
}

// peerAgentLogin：指挥电脑请帮手开始登录某个 agent，把网址和验证码带回去，在指挥电脑上完成授权。
var (
	urlRe  = regexp.MustCompile(`https://[^\s"'<>]+`)
	userRe = regexp.MustCompile(`\b[A-Z0-9]{4,}-[A-Z0-9]{4,}\b`)
)

func (d *Daemon) peerAgentLogin(w http.ResponseWriter, r *http.Request) {
	c := callerOf(r)
	_, mainID, _, _ := d.cfg.roleInfo()
	if mainID == "" || c.ID != mainID {
		writeErr(w, 403, "只有指挥电脑能做这件事")
		return
	}
	var q struct {
		Agent string `json:"agent"`
	}
	_ = json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q)
	if q.Agent != "codex" {
		writeErr(w, 400, "Claude 需要在那台电脑上登录一次：在那台电脑的终端里运行 claude，按提示登录")
		return
	}
	bin := findBin("codex")
	if bin == "" {
		writeErr(w, 404, "那台电脑上没装 Codex")
		return
	}
	u, code, err := startDeviceLogin(bin)
	if err != nil {
		writeErr(w, 502, err.Error())
		return
	}
	writeJSON(w, 200, map[string]string{"url": u, "code": code})
}

// startDeviceLogin 跑 codex login --device-auth，读到网址和验证码就返回；进程留着等用户授权（最多 15 分钟）。
func startDeviceLogin(bin string) (string, string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Minute)
	cmd := exec.CommandContext(ctx, bin, "login", "--device-auth")
	cmd.Env = cleanEnv()
	pr, pw := io.Pipe()
	cmd.Stdout, cmd.Stderr = pw, pw
	if err := cmd.Start(); err != nil {
		cancel()
		return "", "", errors.New("启动 Codex 登录失败：" + err.Error())
	}
	go func() { _ = cmd.Wait(); pw.Close(); cancel(); forgetLoginStatus() }()
	type res struct{ u, c string }
	got := make(chan res, 1)
	go func() {
		var u, c string
		sc := bufio.NewScanner(pr)
		for sc.Scan() {
			line := sc.Text()
			if u == "" {
				u = urlRe.FindString(line)
			}
			if c == "" {
				c = userRe.FindString(line)
			}
			if u != "" && c != "" {
				got <- res{u, c}
				break
			}
		}
		_, _ = io.Copy(io.Discard, pr)
	}()
	select {
	case x := <-got:
		return x.u, x.c, nil
	case <-time.After(20 * time.Second):
		return "", "", errors.New("Codex 没给出登录网址；请在那台电脑上运行 codex 登录一次")
	}
}

// ---------- 局域网发现 ----------

type lanPacket struct {
	V     int    `json:"hivelan"`
	Name  string `json:"name"`
	Salt  []byte `json:"salt"`
	Nonce []byte `json:"nonce"`
	CT    []byte `json:"ct"`
}

func codeKey(code string, salt []byte) ([]byte, error) {
	return scrypt.Key([]byte(normCode(code)), salt, 1<<15, 8, 1, 32)
}

func sealAuthURL(code, name, authURL string) ([]byte, error) {
	salt := make([]byte, 16)
	nonce := make([]byte, 12)
	_, _ = rand.Read(salt)
	_, _ = rand.Read(nonce)
	key, err := codeKey(code, salt)
	if err != nil {
		return nil, err
	}
	blk, _ := aes.NewCipher(key)
	g, _ := cipher.NewGCM(blk)
	ct := g.Seal(nil, nonce, []byte(authURL), []byte(name))
	return json.Marshal(lanPacket{V: 1, Name: name, Salt: salt, Nonce: nonce, CT: ct})
}

type keyCache struct {
	mu sync.Mutex
	m  map[string][]byte
}

func (k *keyCache) get(code string, salt []byte) ([]byte, error) {
	k.mu.Lock()
	defer k.mu.Unlock()
	ck := normCode(code) + "|" + string(salt)
	if v, ok := k.m[ck]; ok {
		return v, nil
	}
	if len(k.m) > 64 {
		k.m = map[string][]byte{}
	}
	v, err := codeKey(code, salt)
	if err == nil {
		k.m[ck] = v
	}
	return v, err
}

func openAuthURL(code string, pkt []byte, kc *keyCache) (string, string, error) {
	var p lanPacket
	if json.Unmarshal(pkt, &p) != nil || p.V != 1 || len(p.Salt) != 16 || len(p.Nonce) != 12 {
		return "", "", errors.New("不是 HiveLAN 的包")
	}
	key, err := kc.get(code, p.Salt)
	if err != nil {
		return "", "", err
	}
	blk, _ := aes.NewCipher(key)
	g, _ := cipher.NewGCM(blk)
	pt, err := g.Open(nil, p.Nonce, p.CT, []byte(p.Name))
	if err != nil {
		return "", "", errors.New("配对码不对")
	}
	u := string(pt)
	if !strings.HasPrefix(u, "https://login.tailscale.com/") && !strings.HasPrefix(u, "https://controlplane.tailscale.com/") {
		return "", "", errors.New("不是登录网址")
	}
	return p.Name, u, nil
}

// listenLAN：指挥电脑在配对会话有效期内听局域网广播。
func (d *Daemon) listenLAN(code string) {
	pc, err := net.ListenPacket("udp4", fmt.Sprintf(":%d", lanPort))
	if err != nil {
		log.Printf("局域网发现没开起来（%v），只能用登录链接", err)
		return
	}
	defer pc.Close()
	kc := &keyCache{m: map[string][]byte{}}
	buf := make([]byte, 4096)
	for {
		s := d.pairSnapshot()
		if s == nil || s.Code != code || s.PairedID != "" {
			return
		}
		_ = pc.SetReadDeadline(time.Now().Add(2 * time.Second))
		n, _, err := pc.ReadFrom(buf)
		if err != nil {
			continue
		}
		name, u, err := openAuthURL(code, buf[:n], kc)
		if err != nil {
			continue
		}
		d.mu.Lock()
		if d.pair != nil && d.pair.Code == code {
			d.pair.Found = &LANFound{Name: name, AuthURL: u, At: time.Now()}
		}
		d.mu.Unlock()
	}
}

// announceLAN：帮手还没登录、手里有配对码时，每 2 秒在局域网里喊一次。
func (d *Daemon) announceLAN() {
	var conn *net.UDPConn
	var pkt []byte
	var lastURL string
	for {
		time.Sleep(2 * time.Second)
		role, mainID, code, _ := d.cfg.roleInfo()
		st := d.node.Status()
		if role != "helper" || mainID != "" || code == "" || st.State != "needs_login" || st.AuthURL == "" {
			continue
		}
		if st.AuthURL != lastURL {
			var err error
			name := displayName()
			if name == "" {
				name = strings.TrimPrefix(d.node.name, hostPrefix)
			}
			if pkt, err = sealAuthURL(code, name, st.AuthURL); err != nil {
				continue
			}
			lastURL = st.AuthURL
		}
		if conn == nil {
			c, err := net.ListenUDP("udp4", nil)
			if err != nil {
				continue
			}
			conn = c
		}
		for _, dst := range broadcastAddrs() {
			_, _ = conn.WriteToUDP(pkt, &net.UDPAddr{IP: dst, Port: lanPort})
		}
	}
}

func broadcastAddrs() []net.IP {
	out := []net.IP{net.IPv4bcast}
	ifs, _ := net.Interfaces()
	for _, ifc := range ifs {
		if ifc.Flags&net.FlagUp == 0 || ifc.Flags&net.FlagBroadcast == 0 || ifc.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := ifc.Addrs()
		for _, a := range addrs {
			n, ok := a.(*net.IPNet)
			if !ok || n.IP.To4() == nil {
				continue
			}
			ip, m := n.IP.To4(), n.Mask
			if len(m) == 16 {
				m = m[12:]
			}
			if len(m) != 4 {
				continue
			}
			b := make(net.IP, 4)
			for i := range 4 {
				b[i] = ip[i] | ^m[i]
			}
			out = append(out, b)
		}
	}
	return out
}

// autoTest：帮手已允许这台、有一个 AI 登录好了，就自动派一个算术小活确认全通。
func (d *Daemon) autoTest(ctx context.Context, s *PairSession) {
	if s.TestID != "" {
		return
	}
	for _, c := range d.computers() {
		if c.ID != s.PairedID || !c.Online || c.Info == nil || !c.Info.TrustsYou {
			continue
		}
		for _, a := range c.Info.Agents {
			if a.Installed && a.Allowed && a.LoggedIn != "no" {
				_, _ = d.startPairTest(ctx, s)
				return
			}
		}
	}
}

func (d *Daemon) startPairTest(ctx context.Context, s *PairSession) (Job, error) {
	j, err := d.dispatch(ctx, DispatchRequest{Computer: s.PairedID, JobRequest: JobRequest{Agent: "auto",
		Prompt: "用 python 计算 2 的 100 次方，只回复这个数字。", RequestID: "pairtest-" + normCode(s.Code) + "-" + randHex(3)}})
	if err != nil {
		return j, err
	}
	d.mu.Lock()
	if d.pair != nil && d.pair.Code == s.Code {
		d.pair.TestID = j.ID
	}
	d.mu.Unlock()
	return j, nil
}
