package main

// 配对："加一台电脑"。
//
// 1. 指挥电脑生成一个邀请：HL1.<指挥电脑编号>.<会话编号>.<密钥>.<过期时间>，用户把含邀请的一句话复制给那台电脑的 agent。
// 2. 帮手安装时记下邀请。帮手登录网络后，只向"邀请里写的那台指挥电脑"透露会话编号（不透露密钥）。
// 3. 指挥电脑发起握手：双方各出一个随机数，各自用密钥算校验值给对方核对（HMAC），密钥本身从不在网络上传。
//    帮手在一次写盘里核对并绑定；指挥电脑确认后把它加进帮手名单。任何一步丢了回执，下一轮会从对方的状态里补上。
// 4. 同一个 Wi-Fi 时，还没登录的帮手在局域网里广播"我的登录链接"（用邀请密钥派生的钥匙加密），
//    指挥电脑解开后，用户直接在指挥电脑上点开授权页。

import (
	"bufio"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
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
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	lanPort      = 7790
	pairValidFor = 30 * time.Minute
	defaultRepo  = "https://github.com/chenccc1001/HiveLAN"
	pairAnswer   = "1267650600228229401496703205376" // 2 的 100 次方：第 4 步试跑的标准答案
	pairPrompt   = "用 python 计算 2 的 100 次方，只回复这个数字。"
	pairProto    = 1 // 配对协议版本
)

// ---------- 邀请 ----------

var (
	idRe     = regexp.MustCompile(`^[A-Za-z0-9]{4,64}$`)
	hexRe    = regexp.MustCompile(`^[0-9a-f]+$`)
	inviteRe = regexp.MustCompile(`HL1\.[A-Za-z0-9]{4,64}\.[0-9a-f]{8}\.[0-9a-f]{32}\.[0-9a-z]{1,10}`)
)

func formatInvite(mainID, sid, secret string, exp time.Time) string {
	return "HL1." + mainID + "." + sid + "." + secret + "." + strconv.FormatInt(exp.Unix(), 36)
}

// parseInvite 从一段文字里找出邀请（用户可能把整句话都贴进来）。
func parseInvite(s string) (*Invite, error) {
	m := inviteRe.FindString(strings.TrimSpace(s))
	if m == "" {
		return nil, errors.New("邀请码不对：应该像 HL1.xxxx.xxxx…，请回到指挥电脑的网页上重新复制")
	}
	f := strings.Split(m, ".")
	sec, err := strconv.ParseInt(f[4], 36, 64)
	if err != nil {
		return nil, errors.New("邀请码不完整，请重新复制")
	}
	inv := &Invite{MainID: f[1], SID: f[2], Secret: f[3], Expires: time.Unix(sec, 0)}
	if time.Now().After(inv.Expires) {
		return nil, errors.New("邀请已经过期了：回到指挥电脑的网页上点「重新生成」")
	}
	if inv.Expires.After(time.Now().Add(maxInviteAge)) {
		return nil, errors.New("邀请的有效期不对（两台电脑的时间差太多？）")
	}
	return inv, nil
}

const maxInviteAge = 2 * time.Hour // 邀请 30 分钟有效；再留出两台电脑时钟不准的余量

func validInvite(inv *Invite) bool {
	return inv != nil && time.Now().Before(inv.Expires) && inv.Expires.Before(time.Now().Add(maxInviteAge)) && idRe.MatchString(inv.MainID) &&
		len(inv.SID) == 8 && len(inv.Secret) == 32 && hexRe.MatchString(inv.SID+inv.Secret)
}

func expiredOrRevoked(inv *Invite) bool {
	return inv != nil && (!validInvite(inv) || unpairState(inv.MainID, inv.SID) == bindRevoked)
}

func awaitingInvite(st ConfigData) bool {
	inv := st.Invite
	return st.Role == "helper" && st.Unpairing == "" && validInvite(inv) && (st.MainID == "" || st.MainID == inv.MainID) && unpairState(inv.MainID, inv.SID) == bindOK
}

// pairMAC：握手用的校验值。who 是 "H"（帮手出的）或 "M"（指挥电脑出的），双方的编号和随机数都算进去，换哪个都对不上。
func pairMAC(secret, who, sid, mainID, helperID, nm, nh string) string {
	h := hmac.New(sha256.New, []byte("hivelan-pair-v1|"+secret))
	h.Write([]byte(strings.Join([]string{who, sid, mainID, helperID, nm, nh}, "|")))
	return hex.EncodeToString(h.Sum(nil))
}

func sameMAC(a, b string) bool { return len(a) == 64 && hmac.Equal([]byte(a), []byte(b)) }

// ---------- 指挥电脑：加一台电脑 ----------

type LANFound struct {
	sent    int64     // 发送时间：只接受比上一个更新的包，旧包不能覆盖新链接
	SID     string    `json:"-"`
	Name    string    `json:"name"`
	AuthURL string    `json:"auth_url"`
	At      time.Time `json:"at"`
}

// currentPair：正在进行的"加一台电脑"（过期且没配上的算没有）。
func (d *Daemon) currentPair() *PairRecord {
	st := d.cfg.snapshot()
	p := st.Pair
	if st.Role != "main" || p == nil || (p.PairedID == "" && time.Now().After(p.Expires)) {
		return nil
	}
	return p
}

// newPair 开始"加一台电脑"：这台电脑从此是指挥电脑。
// seen 是网页看到的邀请编号。另一页刚创建的有效邀请，只能在目标相同时复用。
var errJustMade = errors.New("刚生成过邀请")

func (rec *PairRecord) accepts(id string) bool {
	return (rec.TargetID == "" || rec.TargetID == id) && (rec.CandidateID == "" || rec.CandidateID == id)
}

func (d *Daemon) newPair(seen, target string) (*PairRecord, error) {
	if d.node.Status().SelfID == "" {
		return nil, errors.New("这台电脑还没连上网络：先完成登录，才能加电脑")
	}
	rec := &PairRecord{TargetID: target, SID: randHex(4), Secret: randHex(16), Created: time.Now(), Expires: time.Now().Add(pairValidFor)}
	if err := d.cfg.update(func(c *ConfigData) error {
		if c.Role == "helper" && c.MainID != "" {
			return errors.New("这台电脑是别的指挥电脑的帮手。要让它当指挥电脑，先运行 ~/.local/bin/hivelan unpair")
		}
		if p := c.Pair; p != nil && p.PairedID == "" && target == "" && !time.Now().Before(p.Expires) {
			rec.TargetID = p.TargetID
		}
		if rec.TargetID != "" && !inList(c.Helpers, rec.TargetID) {
			return errStalePage
		}
		if p := c.Pair; p != nil && p.PairedID == "" && p.SID != seen && time.Now().Before(p.Expires) {
			if p.TargetID != target {
				return errStalePage
			}
			rec = p
			return errJustMade
		}
		_, at, err := revokedOrdered()
		if err != nil {
			return err
		}
		for _, line := range at {
			rec.RemovalFloor = max(rec.RemovalFloor, line)
		}
		c.Role, c.Invite, c.Pair = "main", nil, rec
		return nil
	}); err != nil {
		if errors.Is(err, errJustMade) {
			return rec, nil
		}
		return nil, err
	}
	d.mu.Lock()
	d.found, d.expiredAt = nil, time.Time{}
	d.mu.Unlock()
	d.startLAN()
	return rec, nil
}

// cancelPair：sid 为空 = 只关掉"邀请过期了"的提示（不动任何进行中的邀请）。
// 还没配上的邀请：作废；已经配上、只是没设置完：收起引导，首页留"继续设置"，以后还能接着做。
func (d *Daemon) cancelPair(sid string) error {
	d.mu.Lock()
	d.expiredAt = time.Time{}
	d.mu.Unlock()
	dropFound := false
	err := d.cfg.update(func(c *ConfigData) error {
		p := c.Pair
		switch {
		case p == nil:
		case sid == "":
			if p.PairedID == "" && time.Now().After(p.Expires) {
				c.Pair = nil
			}
		case p.SID != sid:
			return errStalePage
		case p.PairedID != "":
			p.Hidden = true
		default:
			c.Pair = nil
			dropFound = true // 核对过是这一次邀请，才清掉"发现了"的记录
		}
		return nil
	})
	if err == nil && dropFound {
		d.mu.Lock()
		d.found = nil
		d.mu.Unlock()
	}
	return err
}

var errStalePage = errors.New("这个页面过期了：刷新一下再点")

// resumePair：首页点"继续设置"，把收起的引导打开。
func (d *Daemon) resumePair(sid string) error {
	return d.cfg.update(func(c *ConfigData) error {
		if c.Pair == nil || c.Pair.SID != sid {
			return errStalePage
		}
		c.Pair.Hidden = false
		return nil
	})
}

func (d *Daemon) repoURL() string {
	if u := cleanRepoURL(d.cfg.snapshot().RepoURL); u != "" {
		return u
	}
	return defaultRepo
}

// cleanRepoURL：只用 https 地址，去掉里面可能带的账号口令。
func cleanRepoURL(u string) string {
	if strings.ContainsAny(u, " \t\n\"'`$;&|<>\\") {
		return ""
	}
	p, err := url.Parse(u)
	if err != nil || p.Scheme != "https" || p.Host == "" || p.Opaque != "" || p.Path == "" || p.Path == "/" {
		return ""
	}
	p.User, p.RawQuery, p.ForceQuery, p.Fragment, p.RawFragment = nil, "", false, "", ""
	return strings.TrimSuffix(strings.TrimSuffix(p.String(), "/"), ".git")
}

// installSentence：用户复制给那台电脑的 agent 的一句话，和没有 agent 时的一行命令。
func (d *Daemon) installSentence(invite string) (string, string) {
	repo := d.repoURL()
	say := fmt.Sprintf("帮我安装 HiveLAN，邀请码 %s ，仓库 %s （照仓库里 SKILL.md 的说明做）", invite, repo)
	// 先下载到全新的文件夹，等终端提示后再粘贴整句邀请，不把密钥留在命令历史里。
	cmd := fmt.Sprintf(`(src=$(mktemp -d) && trap 'rm -rf "$src"' EXIT && git clone --branch main --single-branch -- '%s' "$src" && bash "$src/scripts/install.sh" --invite-stdin)`, repo)
	return say, cmd
}

// pairTick 只在本轮刷新成功后推进配对。
func (d *Daemon) pairTick(ctx context.Context) {
	rec := d.currentPair()
	if rec == nil {
		return
	}
	if rec.PairedID != "" {
		d.autoTest(ctx, rec) // 第 4 步由后台自动做：网页关着也能完成
		if rec.TestID != "" && !rec.TestPassed {
			d.throttled("test-"+rec.TestID, func() { d.recordTest(ctx, rec) })
		}
		return
	}
	self := d.node.Status().SelfID
	for _, p := range d.node.Peers() {
		if !p.Online || p.Stale || p.Info == nil {
			continue
		}
		if !rec.accepts(p.ID) {
			continue // 一个邀请只认第一台证明了自己的电脑
		}
		if p.ID == rec.CandidateID && p.Info.YourHelper && p.Info.BoundSID == rec.SID { // 握手已过、但确认的回执丢了
			d.finishPair(ctx, rec, p)
			return
		}
		if !p.Info.Awaiting || p.Info.PairSID != rec.SID {
			continue
		}
		if err := d.handshake(ctx, rec, self, p); err != nil {
			log.Printf("和 %s 配对没成功：%v", p.Name, err)
			continue
		}
		d.finishPair(ctx, rec, p)
		return
	}
}

// helperTick（独立于联网的五秒清理循环，指挥电脑也清理过期邀请）：握手完成但 30 分钟都没等到指挥电脑确认，就自己解除（不留单边的配对）；过期的邀请连密钥一起清掉。
func (d *Daemon) helperTick() {
	st := d.cfg.snapshot()
	if st.Role == "main" {
		p := st.Pair
		if p == nil || p.PairedID != "" || time.Now().Before(p.Expires) {
			return
		}
		if p.Secret != "" || !inList(st.Helpers, p.TargetID) {
			err := d.cfg.update(func(c *ConfigData) error {
				if c.Pair == nil || c.Pair.SID != p.SID || c.Pair.PairedID != "" {
					return errStalePage
				}
				if inList(c.Helpers, p.TargetID) {
					c.Pair.Secret = ""
				} else {
					c.Pair = nil
				}
				return nil
			})
			if err == nil && p.TargetID == "" {
				d.mu.Lock()
				d.expiredAt = time.Now()
				d.mu.Unlock()
			}
		}
		return
	}
	if st.Role != "helper" {
		return
	}
	if len(st.MeshRevoked) > 0 {
		d.throttled("grant-save", func() {
			if err := persistGrants(st.MeshRevoked); err != nil {
				log.Print("互派撤销记录还没存好，稍后重试")
			}
		})
	}
	if !st.recoverUnpair() {
		return // 等撤销记录可读再清过期邀请，保留旧版中断证据
	}
	if st.Unpairing != "" {
		d.retryUnpair(st)
		return
	}
	if st.PairPending && pendingExpired(st) {
		// 在写盘的同一把锁里再核对一次：刚好这时收到了确认，就不能把刚配好的解除
		if d.unpairIf(func(c *ConfigData) bool {
			return c.MainID == st.MainID && c.PairPending && c.BoundSID == st.BoundSID && pendingExpired(*c)
		}, autoUnpair) == nil {
			log.Print("指挥电脑一直没确认这次配对，已自动解除。需要的话在指挥电脑上重新加这台")
		}
	}
	if expiredOrRevoked(st.Invite) {
		_ = d.cfg.update(func(c *ConfigData) error {
			if expiredOrRevoked(c.Invite) {
				c.Invite = nil
			}
			return nil
		})
	}
}

const pendingFor = 30 * time.Minute

func pendingExpired(c ConfigData) bool {
	return c.PairPending && time.Now().UTC().Sub(c.PairAt.UTC()) > pendingFor
}

// handshake：先让对方证明有密钥（记下它是这个邀请唯一的候选），再证明自己，请它绑定。
func (d *Daemon) handshake(ctx context.Context, rec *PairRecord, self string, p *PeerView) error {
	nm := randHex(16)
	var hello struct {
		NH  string `json:"nh"`
		MAC string `json:"mac"`
	}
	if err := d.peerPost(ctx, p, "/peer/pair/hello", map[string]string{"sid": rec.SID, "nm": nm}, &hello, 10*time.Second); err != nil {
		return err
	}
	if len(hello.NH) != 32 || !sameMAC(hello.MAC, pairMAC(rec.Secret, "H", rec.SID, self, p.ID, nm, hello.NH)) {
		return errors.New("对方没有这个邀请的密钥")
	}
	if err := d.cfg.update(func(c *ConfigData) error {
		if c.Pair == nil || c.Pair.SID != rec.SID || c.Pair.PairedID != "" || !time.Now().Before(c.Pair.Expires) {
			return errors.New("这次加电脑已经结束了")
		}
		if !c.Pair.accepts(p.ID) {
			return errors.New("这个邀请已经给了另一台电脑")
		}
		_, at, err := revokedOrdered()
		if err != nil {
			return err
		}
		if at[helperKey(p.ID, "*")] > c.Pair.RemovalFloor {
			return errStalePage
		}
		c.Pair.CandidateID = p.ID
		return nil
	}); err != nil {
		return err
	}
	var ok struct {
		OK bool `json:"ok"`
	}
	mac := pairMAC(rec.Secret, "M", rec.SID, self, p.ID, nm, hello.NH)
	if err := d.peerPost(ctx, p, "/peer/pair/confirm", map[string]string{"sid": rec.SID, "nh": hello.NH, "mac": mac}, &ok, 10*time.Second); err != nil {
		return err
	}
	if !ok.OK {
		return errors.New("对方没有确认")
	}
	return nil
}

func peerName(p *PeerView) string {
	if p.Info != nil && p.Info.Display != "" {
		return p.Info.Display
	}
	return strings.TrimPrefix(p.Name, hostPrefix)
}

// finishPair：把帮手加进名单（写盘失败就下一轮再来，帮手那边已经绑定，不会丢）。
func (d *Daemon) finishPair(ctx context.Context, rec *PairRecord, p *PeerView) {
	err := d.cfg.update(func(c *ConfigData) error {
		cur := c.Pair
		if c.Role != "main" || cur == nil || cur.SID != rec.SID || cur.PairedID != "" || cur.CandidateID != p.ID ||
			(cur.TargetID != "" && cur.TargetID != p.ID) || !time.Now().Before(cur.Expires) {
			return errStalePage
		}
		m, at, err := revokedOrdered()
		if err != nil {
			return err
		}
		if m[helperKey(p.ID, cur.SID)] || at[helperKey(p.ID, "*")] > cur.RemovalFloor {
			return errStalePage
		}
		// 旧绑定作废和新握手一起发布。重新授权不能让暂停过的帮手再次使用旧的互派编号。
		old := sidOf(c.Helpers, p.ID)
		var records []string
		if old != "" && old != cur.SID {
			records = append(records, helperKey(p.ID, old))
		}
		if d.meshOn(*c) && (old != "" || m[helperKey(p.ID, "*")] || p.Info != nil && slices.Contains(p.Info.MeshRevoked, c.MeshGrant)) {
			if m["grant "+c.MeshGrant] {
				return errRevoked
			}
			records = append(records, "grant "+c.MeshGrant)
			c.MeshGrant = randHex(8)
		}
		records = append(records, "paired "+p.ID+" "+cur.SID)
		if err := addRevoked(strings.Join(records, "\n")); err != nil {
			return err
		}
		if !inList(c.Helpers, p.ID) {
			c.Helpers = append(c.Helpers, TrustedDevice{ID: p.ID, Name: peerName(p), Added: time.Now(), SID: rec.SID})
			c.GroupVer = d.effVer(*c) + 1
		} else {
			for i := range c.Helpers { // 已经在名单里的又配了一次：记新的配对编号
				if c.Helpers[i].ID == p.ID && c.Helpers[i].SID != rec.SID {
					c.Helpers[i].SID = rec.SID
					c.GroupVer = d.effVer(*c) + 1
				}
			}
		}
		c.setMeshPeer(p.ID, meshPeer{SID: rec.SID, Grant: p.Info != nil && p.Info.GrantProto})
		c.Pair.PairedID, c.Pair.PairedName, c.Pair.Secret = p.ID, peerName(p), "" // 配好了：密钥不再需要
		return nil
	})
	if err != nil {
		log.Printf("记下帮手 %s 失败（下一轮重试）：%v", p.Name, err)
		return
	}
	log.Printf("已和帮手 %s 配对", p.Name)
	if p.Info != nil && p.Info.GrantProto {
		// 此时缓存还可能是握手前的状态，确认回包已经证明新绑定。
		confirmed, info := *p, *p.Info
		info.BoundSID, info.YourHelper = rec.SID, true
		confirmed.Info = &info
		st := d.cfg.snapshot()
		if sidOf(st.Helpers, p.ID) == rec.SID {
			r := readBindings()
			d.syncHelper(ctx, &confirmed, st, r.groupFor(st), true)
		}
	}
}

// groupSum：帮手名单 + 是否互通 + 授权编号 的摘要。版本号一样但内容不同（比如指挥电脑恢复了旧备份）也能发现。
func groupSum(helpers []TrustedDevice, mesh bool, grant, exclude string) string {
	var ids []string
	for _, h := range helpers {
		if h.ID != exclude {
			ids = append(ids, h.ID)
		}
	}
	sort.Strings(ids)
	if !mesh {
		grant = ""
	}
	h := sha256.Sum256([]byte(fmt.Sprintf("%v|%s|%s", mesh, grant, strings.Join(ids, ","))))
	return hex.EncodeToString(h[:8])
}

// reconcileHelpers：让每个帮手手里的名单和这里一致；帮手自己解除了配对，就从名单里去掉；
// 已经被移出名单、但还认这台为指挥电脑的帮手，通知它解除。
func (d *Daemon) reconcileHelpers(ctx context.Context, before ConfigData) {
	if ctx.Err() != nil {
		return
	}
	r := readBindings()
	d.meshCheckRevoked(r)
	peers := d.node.Peers()
	// 只有刷新开始时就存在的同一次绑定，才能按本轮明确的退出信号移除。
	for _, p := range peers {
		i := p.Info
		if !p.Online || p.Stale || i == nil || i.PairProto < pairProto || !inList(before.Helpers, p.ID) {
			continue
		}
		sid := sidOf(before.Helpers, p.ID)
		state := r.helperState(p.ID, sid)
		if state == bindRevoked || state == bindOK && i.Role == "helper" && !i.YourHelper && !i.Awaiting {
			if _, _, err := d.dropHelper(p.ID, sid); err != nil && !errors.Is(err, errStalePage) {
				log.Print(err)
			}
		}
	}
	d.rememberMeshPeers(peers)
	d.prepareGroup(peers, r)
	st := d.cfg.snapshot()
	group := r.groupFor(st)
	parallelPeers(ctx, peers, func(ctx context.Context, p *PeerView) {
		i := p.Info
		if !p.Online || p.Stale || i == nil {
			return
		}
		if inList(st.Helpers, p.ID) {
			if d.groupDue(st, p, group, 6*time.Hour) {
				d.syncHelper(ctx, p, st, group, false)
			}
		} else if i.PairProto >= pairProto && i.YourHelper && i.BoundSID != "" && replacementSID(st, p.ID) == "" {
			d.throttled("leave-"+p.ID+"-"+i.BoundSID, func() {
				_ = d.peerPost(ctx, p, "/peer/unpair", map[string]string{"sid": i.BoundSID}, nil, 10*time.Second)
			})
		}
	})
}

func parallelPeers(ctx context.Context, peers []*PeerView, send func(context.Context, *PeerView)) {
	var wg sync.WaitGroup
	slots := make(chan struct{}, 4)
	for _, p := range peers {
		if ctx.Err() != nil {
			break
		}
		slots <- struct{}{}
		wg.Go(func() {
			defer func() { <-slots }()
			if ctx.Err() != nil {
				return
			}
			attempt, cancel := context.WithTimeout(ctx, 10*time.Second)
			defer cancel()
			send(attempt, p)
		})
	}
	wg.Wait()
}

// prepareGroup 只在实际内容冲突时抬版本。已证实关闭的高版本直接采用，不再加一。
func (d *Daemon) prepareGroup(peers []*PeerView, r revocations) {
	st := d.cfg.snapshot()
	ver := d.effVer(st)
	floor := ver
	group := r.groupFor(st)
	filtered := d.meshOn(st) && len(group) < len(st.Helpers)
	for _, p := range peers {
		i := p.Info
		if !p.Online || p.Stale || i == nil || !inList(st.Helpers, p.ID) {
			continue
		}
		open := d.targetOpen(st, p, group)
		if open && slices.Contains(i.MeshRevoked, st.MeshGrant) {
			d.closeRevokedGrant(st, i.GroupVer)
			return
		}
		if i.GroupVer < ver {
			continue
		}
		same := i.GroupSum == d.wantSum(st, p, group)
		// 只有确实等于过滤前完整名单的旧摘要，才可归因于待核验设备。
		knownChange := filtered && i.GroupSum == groupSum(st.Helpers, true, st.MeshGrant, p.ID)
		if open && (i.GroupVer > ver || (!same && !knownChange)) {
			// 正常授权的版本倒退或同版冲突，不能用旧备份续期。
			d.closeRevokedGrant(st, i.GroupVer)
			return
		}
		floor = max(floor, i.GroupVer)
		if !same && (i.GrantProto || i.GroupVer > ver || !d.triedLegacyClose(st, p)) {
			floor = max(floor, i.GroupVer+1)
		}
	}
	d.meshMu.Lock()
	cur := d.cfg.snapshot()
	if sameMesh(cur, st) && floor > d.effVer(cur) {
		d.raiseClose(floor - 1)
	}
	dirty := cur.GroupVer < d.effVer(cur) || (cur.Mesh && d.meshBlocked.Load())
	d.meshMu.Unlock()
	if dirty {
		d.throttled("mesh-save", d.saveMeshVersion)
	}
}

func sameMesh(a, b ConfigData) bool {
	return a.Mesh == b.Mesh && a.MeshGrant == b.MeshGrant && a.GroupVer == b.GroupVer
}

func (d *Daemon) closeRevokedGrant(st ConfigData, seen int64) {
	d.meshMu.Lock()
	defer d.meshMu.Unlock()
	cur := d.cfg.snapshot()
	if !sameMesh(cur, st) || !d.meshOn(cur) {
		return
	}
	d.blockMesh(cur, seen)
	d.saveMeshLocked()
}

// blockMesh：从现在起不再下发"开着"；关闭名单的版本号比这里和已知帮手手里的都高（帮手才会收下）。
func (d *Daemon) blockMesh(st ConfigData, seen int64) {
	v := max(d.effVer(st), seen)
	for _, p := range d.node.Peers() {
		if p.Info != nil && inList(st.Helpers, p.ID) {
			v = max(v, p.Info.GroupVer)
		}
	}
	d.raiseClose(v)
	d.meshBlocked.Store(true)
}

// raiseClose：关闭名单的版本号至少是 v+1（只升不降）。
func (d *Daemon) raiseClose(v int64) {
	for {
		old := d.closeVer.Load()
		if old > v || d.closeVer.CompareAndSwap(old, v+1) {
			return
		}
	}
}

// meshOn：这次运行里实际还允许互派吗（设置开着、而且没被挡住）。网页、下发、对账都按这个。
func (d *Daemon) meshOn(st ConfigData) bool { return st.Mesh && !d.meshBlocked.Load() }

// 设置暂时写不进时，仍按内存中已下发的版本对账。
func (d *Daemon) effVer(st ConfigData) int64 {
	return max(st.GroupVer, d.closeVer.Load())
}

func (d *Daemon) saveMeshVersion() {
	d.meshMu.Lock()
	defer d.meshMu.Unlock()
	d.saveMeshLocked()
}

func (d *Daemon) saveMeshLocked() {
	if err := d.cfg.update(func(c *ConfigData) error {
		if c.Mesh && d.meshBlocked.Load() {
			revokeMesh(c, d.closeVer.Load())
		} else {
			c.GroupVer = d.effVer(*c)
		}
		return nil
	}); err != nil {
		log.Printf("名单设置尚未保存，继续通知帮手并重试：%v", err)
	}
}

// 只有主控已登记且核验通过的同一次配对能收到确认。关闭名单可发给实际绑定。
func canConfirm(group []TrustedDevice, p *PeerView) bool {
	return !p.Stale && matchesBinding(sidOf(group, p.ID), p.Info) && p.Info.GrantProto
}

func (d *Daemon) targetOpen(st ConfigData, p *PeerView, group []TrustedDevice) bool {
	return d.meshOn(st) && canConfirm(group, p)
}

// 旧协议没有授权编号，空名单只对 false 和一个分隔符求摘要。
func legacyClosedSum() string {
	h := sha256.Sum256([]byte("false|"))
	return hex.EncodeToString(h[:8])
}

func (d *Daemon) wantSum(st ConfigData, p *PeerView, group []TrustedDevice) string {
	if p.Info != nil && !p.Info.GrantProto {
		return legacyClosedSum()
	}
	if !d.targetOpen(st, p, group) {
		return groupSum(nil, false, "", p.ID)
	}
	return groupSum(group, true, st.MeshGrant, p.ID)
}

// 旧帮手即使应用了关闭也可能从不报告可识别的摘要。按绑定和版本重发，不能无限抬高版本。
func closeKey(st ConfigData, p *PeerView) string { return "close-" + p.ID + "-" + helperSID(st, p) }
func (d *Daemon) triedLegacyClose(st ConfigData, p *PeerView) bool {
	if m := st.MeshPeers[p.ID]; m.SID == helperSID(st, p) && m.CloseVer > 0 && m.CloseVer == p.Info.GroupVer {
		return true
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.legacyClose[closeKey(st, p)] == p.Info.GroupVer && p.Info.GroupVer > 0
}

func (d *Daemon) needsUpgrade(st ConfigData, p *PeerView) bool {
	m, ok := st.MeshPeers[p.ID]
	legacy := ok && m.SID == helperSID(st, p) && !m.Grant
	if p.Online && !p.Stale && p.Info != nil {
		legacy = !p.Info.GrantProto
	}
	return legacy
}

func (d *Daemon) groupDue(st ConfigData, p *PeerView, group []TrustedDevice, renewAfter time.Duration) bool {
	i := p.Info
	return i == nil || p.Stale || i.GroupVer != d.effVer(st) || i.GroupSum != d.wantSum(st, p, group) ||
		i.Pending && canConfirm(group, p) ||
		(d.targetOpen(st, p, group) && time.Now().UTC().Sub(i.MeshSeen.UTC()) > renewAfter)
}

func (d *Daemon) throttled(id string, fn func()) {
	d.mu.Lock()
	if time.Since(d.syncAt[id]) < 10*time.Second {
		d.mu.Unlock()
		return
	}
	d.syncAt[id] = time.Now()
	d.mu.Unlock()
	fn()
}

// helperSID：和这台帮手配对时用的邀请编号（老记录没存，就用它自己报的）。
func helperSID(st ConfigData, p *PeerView) string {
	if sid := sidOf(st.Helpers, p.ID); sid != "" {
		return sid
	}
	if p.Info != nil {
		return p.Info.BoundSID
	}
	return ""
}

// 核验过的绑定既可确认配对，也可在互派开启时进入名单。关闭时始终下发空名单。
func (r revocations) groupFor(st ConfigData) []TrustedDevice {
	var out []TrustedDevice // 移除过的、说不准的、没有配对编号的老绑定，都不写进名单（它离线时也一样）
	for _, h := range st.Helpers {
		if replacementSID(st, h.ID) == "" && meshCapable(st, h.ID, h.SID) && r.helperState(h.ID, h.SID) == bindOK {
			out = append(out, h)
		}
	}
	return out
}

func (d *Daemon) syncHelper(ctx context.Context, p *PeerView, st ConfigData, group []TrustedDevice, now bool) {
	d.meshMu.Lock()
	cur := d.cfg.snapshot()
	if !sameMesh(st, cur) {
		d.meshMu.Unlock()
		return
	}
	confirm := canConfirm(group, p) && replacementSID(cur, p.ID) == ""
	mesh, ver := confirm && d.meshOn(st), d.effVer(st)
	pause := !mesh && d.meshOn(st)
	d.meshMu.Unlock()
	grant, sid := "", helperSID(st, p)
	if mesh {
		grant = st.MeshGrant
	} else {
		group = nil
		if p.Online && !p.Stale && p.Info != nil && p.Info.YourHelper && p.Info.BoundSID != "" {
			// 只给仍认本机的实际绑定发送关闭，不能借此授予它权限。
			sid = p.Info.BoundSID
		}
	}
	if sid == "" || ctx.Err() != nil {
		return
	}
	send := func() {
		_ = d.peerPost(ctx, p, "/peer/helpers", map[string]any{"confirm": confirm, "ver": ver, "mesh": mesh, "pause": pause, "grant": grant, "helpers": group, "sid": sid}, nil, 10*time.Second)
		if !mesh && p.Info != nil && !p.Info.GrantProto {
			d.rememberLegacyClose(st, p, ver)
		}
	}
	if now {
		send()
		return
	}
	d.throttled(fmt.Sprintf("group-%s-%s-%d", p.ID, sid, ver), send)
}

func replacementSID(st ConfigData, id string) string {
	p := st.Pair
	if p != nil && p.PairedID == "" && (p.CandidateID == id || p.TargetID == id) && time.Now().Before(p.Expires) {
		return p.SID
	}
	return ""
}

// removeHelper（指挥电脑）：把帮手移出名单，并请它解除配对（它不在线时，等它上线再通知）。
// wantSID 不为空时：只有它现在的配对编号还是这个才移除（旧网页不能删掉重新配对后的新绑定）。
// 先可靠地记下"这次配对已移除"（放在设置备份之外），再改设置：记不下就不移除，告诉用户再试。
func (d *Daemon) removeHelper(ctx context.Context, id string, notify bool, wantSID ...string) error {
	sid, candidate, err := d.dropHelper(id, wantSID...)
	if err != nil {
		return err
	}
	d.pushGroup(ctx) // 其余帮手马上拿到新名单（开着互相派活时，被移除的那台立刻失去同伴的信任）
	if !notify {
		return nil
	}
	if p, e := d.node.PeerByID(id); e == nil && p.Online {
		for _, binding := range []string{candidate, sid} {
			if binding != "" {
				_ = d.peerPost(ctx, p, "/peer/unpair", map[string]string{"sid": binding}, nil, 10*time.Second)
			}
		}
	}
	return nil
}

func (d *Daemon) dropHelper(id string, wantSID ...string) (string, string, error) {
	var sid, candidate string
	err := d.cfg.update(func(c *ConfigData) error {
		if !inList(c.Helpers, id) {
			return nil
		}
		sid = sidOf(c.Helpers, id)
		candidate = replacementSID(*c, id)
		if len(wantSID) > 0 && (wantSID[0] != sid || candidate != "" && (len(wantSID) < 2 || wantSID[1] != candidate)) {
			return errStalePage
		}
		records := []string{helperKey(id, sid), helperKey(id, "*")}
		if candidate != "" {
			records = append(records, helperKey(id, candidate))
		}
		if err := addRevoked(strings.Join(records, "\n")); err != nil {
			return errors.New("记不下移除记录（" + err.Error() + "），这次没有移除，请再点一次")
		}
		c.Helpers = slices.DeleteFunc(c.Helpers, func(h TrustedDevice) bool { return h.ID == id })
		delete(c.MeshPeers, id)
		c.GroupVer = d.effVer(*c) + 1
		if c.Pair != nil && (c.Pair.PairedID == id || c.Pair.CandidateID == id || c.Pair.TargetID == id) {
			c.Pair = nil
		}
		return nil
	})
	return sid, candidate, err
}

func sidOf(list []TrustedDevice, id string) string {
	for _, h := range list {
		if h.ID == id {
			return h.SID
		}
	}
	return ""
}

// pushGroup：把名单马上推给所有在线的帮手（每台单独超时；不在线的等它上线时对账补上）。
func (d *Daemon) pushGroup(ctx context.Context) {
	r := readBindings()
	peers := d.node.Peers()
	d.rememberMeshPeers(peers)
	st := d.cfg.snapshot()
	group := r.groupFor(st)
	parallelPeers(ctx, peers, func(ctx context.Context, p *PeerView) {
		if inList(st.Helpers, p.ID) && p.Online && (!d.meshOn(st) || !p.Stale && p.Info != nil) {
			d.syncHelper(ctx, p, st, group, true)
		}
	})
}

// groupPending：还有几台帮手手里的名单和这里不一致（网页上显示"还有 N 台等同步"）。
func (d *Daemon) groupPending(st ConfigData, r revocations) int {
	group := r.groupFor(st)
	n := 0
	for _, h := range st.Helpers {
		p, err := d.node.PeerByID(h.ID)
		if err != nil || d.groupDue(st, p, group, meshLeaseFor) {
			n++
		}
	}
	return n
}

// setMesh（指挥电脑，高级设置）：帮手之间能不能互相派活。改完由调用方马上推给所有帮手。
func (d *Daemon) setMesh(on bool) error {
	d.meshMu.Lock()
	defer d.meshMu.Unlock()
	if cur := d.cfg.snapshot(); !on && d.meshOn(cur) {
		d.blockMesh(cur, 0) // 用户要关：先停止下发"开着"，不管后面存不存得上
	}
	if on {
		if _, err := revoked(); err != nil {
			return errors.New("记不了授权记录（" + err.Error() + "），为了安全暂时不能打开")
		}
	}
	var recErr error
	err := d.cfg.update(func(c *ConfigData) error {
		if c.Role != "main" {
			return errors.New("只有指挥电脑能改这个设置")
		}
		if c.Mesh == on && (!on || !d.meshBlocked.Load()) {
			c.GroupVer = d.effVer(*c)
			return nil
		}
		if on {
			c.MeshGrant = randHex(8) // 每次打开都是新的授权编号（之前没存上的关闭也算关过）
			c.Mesh = true
			c.GroupVer = max(c.GroupVer, d.closeVer.Load()) + 1
			return nil
		}
		if err := revokeMesh(c, d.closeVer.Load()); err != nil {
			recErr = err
		}
		return nil
	})
	if err == nil {
		d.meshBlocked.Store(false) // 正式配置已反映当前决定
		d.closeVer.Store(0)
	}
	if !on && err != nil {
		return errors.New("这次运行里已经停止帮手互派，正在通知在线的帮手；但设置没保存成功（" + err.Error() + "），重启后可能又显示开着。检查 ~/.hivelan 的权限后再关一次")
	}
	if err == nil && recErr != nil {
		return errors.New("已经关掉了，但撤销记录没保存成功（" + recErr.Error() + "）：恢复旧备份时可能认不出。检查 ~/.hivelan 的权限")
	}
	return err
}

// revokeMesh（调用方在写设置的锁里）：关掉互派。手动关、发现旧备份、帮手报告已撤销，都走这一个：
// 先把授权编号记进撤销记录，再关；版本号至少为 atLeast。
func revokeMesh(c *ConfigData, atLeast int64) error {
	var werr error
	if c.MeshGrant != "" {
		if werr = addRevoked("grant " + c.MeshGrant); werr != nil {
			log.Printf("记不下关掉的互派授权（照样关掉）：%v", werr)
		}
	}
	c.Mesh, c.MeshGrant = false, ""
	c.GroupVer = max(c.GroupVer+1, atLeast)
	return werr
}

// 撤销记录另存一个文件（不跟着设置文件备份/恢复）：恢复旧备份后也认得出"这次授权早就关掉了""这台帮手早就移除了"。
// 每行一条：grant <授权编号> / helper <设备编号> <配对编号>
func revokedPath() string { return filepath.Join(stateDir(), "revoked") }

var revokedMu sync.Mutex

func addRevoked(line string) error {
	revokedMu.Lock()
	defer revokedMu.Unlock()
	b, err := readRevokedFile()
	if err != nil {
		return err
	}
	m, at, err := parseRevoked(b)
	if err != nil {
		return err
	}
	// 意图已足以停权，仍要补齐旧版本能识别的逐项记录。
	if (m[line] && strings.HasPrefix(line, "grant ")) || (at[line] != 0 && (strings.HasPrefix(line, "unpaired ") || strings.HasPrefix(line, "leave ") || strings.HasPrefix(line, "mesh-record "))) {
		return nil
	}
	// 原子替换不会检查原文件的写权限，不能绕过只读保护。
	if err := writableRevoked(); err != nil {
		return err
	}
	return writeFileDurable(revokedPath(), append(b, line+"\n"...), 0600)
}

// revoked：全部撤销记录。读不了（不是"还没有"）就报错：调用方按"不安全"处理。
func revoked() (map[string]bool, error) {
	m, _, err := revokedOrdered()
	return m, err
}

// revokedOrdered：同 revoked，另外给出每条记录最后出现在第几行（判断"移除之后又重新配过"）。
func revokedOrdered() (map[string]bool, map[string]int, error) {
	revokedMu.Lock()
	defer revokedMu.Unlock()
	b, err := readRevokedFile()
	if err != nil {
		return nil, nil, err
	}
	return parseRevoked(b)
}

func readRevokedFile() ([]byte, error) {
	b, err := os.ReadFile(revokedPath())
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	return b, err
}

func parseRevoked(b []byte) (map[string]bool, map[string]int, error) {
	m, at := map[string]bool{}, map[string]int{}
	if len(b) > 0 && b[len(b)-1] != '\n' {
		return nil, nil, errDamagedRevoked
	}
	for i, l := range strings.Split(string(b), "\n") {
		if l == "" {
			continue
		}
		if !readRevocation(l, m) {
			return nil, nil, errDamagedRevoked
		}
		at[l] = i + 1
	}
	// 只有文件从未创建时才允许没有记录。旧授权文件不能掩盖截断。
	if b != nil && len(at) == 0 {
		return nil, nil, errDamagedRevoked
	}
	// 上一个测试版（634e4a9）只记授权编号、存在另一个文件里：新文件还没有时也要读它（两个都读、合在一起）
	old, err := os.ReadFile(filepath.Join(stateDir(), "mesh-revoked"))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, nil, err
	}
	for _, g := range strings.Fields(string(old)) {
		m["grant "+g] = true
	}
	return m, at, nil
}

func helperKey(id, sid string) string {
	if sid == "" {
		sid = "-"
	}
	return "helper " + id + " " + sid
}

// 一次配对的状态：正常 / 已经移除过 / 记录读不了、暂时说不准（不派活、不续期，但也不删配对）。
const (
	bindOK = iota
	bindRevoked
	bindUnknown
	bindVerify // 以前移除过这台，又证明不了现在这次配对是移除之后新握手的（老版本没留记录）：暂停，请用户重新连接，不自动删
)

// 单轮只读快照，不跨请求缓存。发活时仍重新核验。
type revocations struct {
	m  map[string]bool
	at map[string]int
}

func readBindings() revocations {
	m, at, _ := revokedOrdered() // 读取失败两张表均为 nil
	return revocations{m, at}
}

func helperState(id, sid string) int { return readBindings().helperState(id, sid) }

func (r revocations) helperState(id, sid string) int {
	m, at := r.m, r.at
	switch {
	case m == nil:
		return bindUnknown
	case m[helperKey(id, sid)] || m["reset"] && at["paired "+id+" "+sid] == 0:
		return bindRevoked
	case sid == "":
		return bindRevoked // 没有配对编号的老绑定（更早的备份）：一律不认，请用户重新加
	}
	last := 0 // 这台最后一次被移除（任何一次配对）在第几行
	for k, n := range at {
		if strings.HasPrefix(k, "helper "+id+" ") && n > last {
			last = n
		}
	}
	switch p := at["paired "+id+" "+sid]; {
	case last == 0 || p > last:
		return bindOK
	case p > 0:
		return bindRevoked // 这次配对是在移除之前握手的（恢复了更早的备份）：不认
	}
	return bindVerify // 老版本重新加回来时没留握手记录：说不准，暂停并请用户重新连接
}

// meshCheckRevoked（指挥电脑）：设置里开着互派、但这个授权编号以前被关掉过（恢复了旧备份），或者撤销记录读不了：关掉。
func (d *Daemon) meshCheckRevoked(r revocations) {
	st := d.cfg.snapshot()
	if st.Role == "main" && d.meshOn(st) && r.grantRevoked(st, st.MeshGrant) {
		d.closeRevokedGrant(st, 0)
	}
}

const (
	manualUnpair = "manual"
	autoUnpair   = "auto"
)

// recordUnpaired（帮手）：记下"和这台指挥电脑的这次配对已经解除"，放在设置备份之外（撤销记录文件里）。
// 之后恢复了更早的设置（比如安装中断后恢复），也不会重新接这次配对的活。
func recordUnpaired(mainID, sid string) error {
	if mainID == "" {
		return nil
	}
	return addRevoked(unpairRequest{mainID, sid}.key())
}

// unpairState：这次配对以前解除过吗？bindOK / bindRevoked（解除过）/ bindUnknown（记录读不了：先不接活，但不动设置）。
func unpairState(mainID, sid string) int {
	m, err := revoked()
	switch {
	case err != nil:
		return bindUnknown
	case m[unpairRequest{mainID, sid}.key()]:
		return bindRevoked
	}
	return bindOK
}

type unpairRequest struct {
	MainID string `json:"main_id"`
	SID    string `json:"sid"`
}

// 手动解除会一并撤销待用邀请，必须在设置锁内核对用户看到的两份编号。
type leaveRequest struct {
	MainID       string  `json:"main_id"`
	SID          *string `json:"sid"` // 旧配对也要明确传空串，漏传或 null 不算核对过
	InviteMainID string  `json:"invite_main_id,omitempty"`
	InviteSID    string  `json:"invite_sid,omitempty"`
}

func (d *Daemon) leave(q leaveRequest, cancel bool) error {
	return d.unpairIf(func(c *ConfigData) bool {
		if cancel {
			return c.MainID == "" && c.Invite != nil && c.Invite.MainID == q.MainID && c.Invite.SID == *q.SID
		}
		if c.MainID != q.MainID || c.BoundSID != *q.SID {
			return false
		}
		if c.Invite == nil {
			return q.InviteMainID == "" && q.InviteSID == ""
		}
		return c.Invite.MainID == q.InviteMainID && c.Invite.SID == q.InviteSID
	}, manualUnpair)
}

// unpairSelf（帮手）：不再当任何电脑的帮手。from 不为空时，只有它是当前的指挥电脑才算数（在写盘的同一把锁里核对）。
func (d *Daemon) unpairSelf(from string) error {
	return d.unpairIf(func(c *ConfigData) bool { return from == "" || c.MainID == from }, manualUnpair)
}

func (d *Daemon) retryUnpair(st ConfigData) {
	err := d.unpairIf(func(c *ConfigData) bool {
		return c.MainID == st.MainID && c.BoundSID == st.BoundSID &&
			(c.Invite == nil && st.Invite == nil || c.Invite != nil && st.Invite != nil && c.Invite.MainID == st.Invite.MainID && c.Invite.SID == st.Invite.SID)
	}, or(st.Unpairing, autoUnpair))
	if err != nil && !errors.Is(err, errNotMain) {
		d.throttled("unpair-save", func() { log.Print(err) })
	}
}

func (cfg *Config) pendingUnpairLocked() error {
	if saveData(&cfg.ConfigData) != nil {
		return errUnpairRestart
	}
	return errUnpairUnsaved
}

// 完整意图单独一行同步落盘，不记录邀请密钥。重启即使只读到这一行也能拒绝旧权限。
type unpairIntent struct {
	Reason    string        `json:"reason"`
	Current   unpairRequest `json:"current"`
	Candidate unpairRequest `json:"candidate"`
}

func (q unpairRequest) key() string {
	return "unpaired " + q.MainID + " " + or(q.SID, "-")
}

func recordUnpairIntent(c ConfigData) error {
	i := unpairIntent{Reason: c.Unpairing, Current: unpairRequest{c.MainID, c.BoundSID}}
	if c.Invite != nil {
		i.Candidate = unpairRequest{c.Invite.MainID, c.Invite.SID}
	}
	b, err := json.Marshal(i)
	if err != nil {
		return err
	}
	return addRevoked("leave " + string(b))
}

// 旧版手动解除可能只写下候选撤销就退出。载入时先停权，不能先清掉唯一的证据。
// 如果只有当前编号被撤销，仍允许自动解除后接着用另一份新邀请。
// 在副本上或持设置锁调用。两项查同一份记录，读不了时返回 false。
func (cfg *ConfigData) recoverUnpair() bool {
	if cfg.Role != "helper" || cfg.Unpairing != "" || (cfg.MainID == "" && cfg.Invite == nil) {
		return true
	}
	m, err := revoked()
	if err != nil {
		return false
	}
	if m["reset"] && !m["reset "+cfg.PairReset] {
		cfg.Unpairing = manualUnpair
	} else if inv := cfg.Invite; inv != nil && m[unpairRequest{inv.MainID, inv.SID}.key()] {
		cfg.Unpairing = manualUnpair
	} else if cfg.MainID != "" && m[unpairRequest{cfg.MainID, cfg.BoundSID}.key()] {
		cfg.Unpairing = autoUnpair
	}
	return true
}

// 全程持设置锁。先记完整意图，再补齐每个编号的撤销记录。
// 写不进撤销文件时把原意存进设置，连设置也写不进时仍在内存里停权。
func (d *Daemon) unpairIf(ok func(*ConfigData) bool, reason string) error {
	cfg := d.cfg
	cfg.mu.Lock()
	stop := false
	defer func() {
		cfg.mu.Unlock()
		if stop {
			d.stopLogin()
		}
	}()
	if cfg.maintenance {
		return errMaintenance
	}
	if cfg.Role != "helper" {
		return errors.New("这台不是帮手")
	}
	if !ok(&cfg.ConfigData) {
		return errNotMain
	}
	stop = true
	if reason == manualUnpair || cfg.Unpairing == "" {
		cfg.Unpairing = reason
	}
	manual := cfg.Unpairing == manualUnpair
	inv := cfg.Invite
	err := recordUnpairIntent(cfg.ConfigData)
	if err == nil && manual && inv != nil {
		err = recordUnpaired(inv.MainID, inv.SID)
	}
	if err == nil {
		err = recordUnpaired(cfg.MainID, cfg.BoundSID)
	}
	if err != nil {
		return cfg.pendingUnpairLocked()
	}
	n := cfg.ConfigData
	resetHelper(&n)
	if !manual && inv != nil && inv.MainID == cfg.MainID && inv.SID != cfg.BoundSID && !expiredOrRevoked(inv) {
		n.Invite = inv
	}
	if err = saveData(&n); err != nil {
		return errUnpairUnsaved
	}
	resetHelper(&cfg.ConfigData)
	cfg.Invite = n.Invite
	return nil
}

var (
	errUnpairRestart = errors.New("解除配对记录和设置都未保存，当前已停接活，重启可能恢复旧权限。请勿重启或升级，检查磁盘空间和权限后重试")
	errUnpairUnsaved = errors.New("已停止接活，解除配对记录尚未全部保存，请检查磁盘空间和权限。后台运行时会重试，修好前请勿恢复旧设置")
	errNotMain       = errors.New("只有指挥电脑能做这件事")
	errOldList       = errors.New("名单版本旧")
	errRevoked       = errors.New("授权已撤销")
	// 派活时网络断了：对方可能收到了也可能没收到（错误文字末尾带这个标记，显示前去掉）
	errMaybeSent = errors.New("")
)

// peerPost：向另一台 HiveLAN 发一个请求。
func (d *Daemon) peerPost(ctx context.Context, p *PeerView, path string, in, out any, timeout time.Duration) error {
	if d.fakePost != nil {
		return d.fakePost(path, in)
	}
	body, _ := json.Marshal(in)
	req, _ := http.NewRequestWithContext(ctx, "POST", "http://"+p.Addr+path, strings.NewReader(string(body)))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-HiveLAN-Peer", "1")
	resp, err := d.node.PeerClient(timeout).Do(req)
	if err != nil {
		return errors.New("连不上 " + p.Name + "：" + shortErr(err))
	}
	return readJSON(resp, out)
}

// ---------- 帮手这边 ----------

type pairChal struct {
	mainID, nm, nh string
	at             time.Time
}

// pairAllowed：每台电脑最多错 10 次（防止乱试）。
func (d *Daemon) pairAllowed(id string) bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.pairFails[id] < 10
}

func (d *Daemon) pairFailed(id string) {
	d.mu.Lock()
	d.pairFails[id]++
	d.mu.Unlock()
}

func (d *Daemon) peerPairHello(w http.ResponseWriter, r *http.Request) {
	c := callerOf(r)
	if !d.pairAllowed(c.ID) {
		writeErr(w, 429, "错误次数太多")
		return
	}
	var q struct {
		SID string `json:"sid"`
		NM  string `json:"nm"`
	}
	if json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q) != nil || len(q.NM) != 32 || !hexRe.MatchString(q.NM) {
		writeErr(w, 400, "请求格式不对")
		return
	}
	st := d.cfg.snapshot()
	self := d.node.Status().SelfID
	inv := st.Invite
	if !awaitingInvite(st) || inv.MainID != c.ID || inv.SID != q.SID || self == "" {
		d.pairFailed(c.ID)
		writeErr(w, 403, "这台电脑没有在等你的邀请")
		return
	}
	nh := randHex(16)
	d.mu.Lock()
	d.chal[q.SID] = pairChal{mainID: c.ID, nm: q.NM, nh: nh, at: time.Now()}
	d.mu.Unlock()
	writeJSON(w, 200, map[string]string{"nh": nh, "mac": pairMAC(inv.Secret, "H", inv.SID, inv.MainID, self, q.NM, nh)})
}

var errBadMAC = errors.New("校验没通过")

func (d *Daemon) peerPairConfirm(w http.ResponseWriter, r *http.Request) {
	c := callerOf(r)
	if !d.pairAllowed(c.ID) {
		writeErr(w, 429, "错误次数太多")
		return
	}
	var q struct {
		SID string `json:"sid"`
		NH  string `json:"nh"`
		MAC string `json:"mac"`
	}
	if json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q) != nil {
		writeErr(w, 400, "请求格式不对")
		return
	}
	self := d.node.Status().SelfID
	d.mu.Lock()
	ch, ok := d.chal[q.SID]
	d.mu.Unlock()
	rebound := false
	err := d.cfg.update(func(cf *ConfigData) error {
		if cf.Unpairing != "" || unpairState(c.ID, q.SID) != bindOK {
			return errBadMAC
		}
		if cf.Role == "helper" && cf.MainID == c.ID && cf.BoundSID == q.SID {
			return nil // 已经配对好了（上次的回执丢了）
		}
		rebound = true
		inv := cf.Invite
		if !ok || ch.mainID != c.ID || ch.nh != q.NH || time.Since(ch.at) > 2*time.Minute ||
			cf.Role != "helper" || !validInvite(inv) || (cf.MainID != "" && cf.MainID != inv.MainID) || inv.SID != q.SID || inv.MainID != c.ID {
			return errBadMAC
		}
		if !sameMAC(q.MAC, pairMAC(inv.Secret, "M", inv.SID, inv.MainID, self, ch.nm, ch.nh)) {
			return errBadMAC
		}
		if cf.MainID != "" && cf.BoundSID != "" && cf.BoundSID != inv.SID {
			// 换成新的配对：旧的那次记成已解除（放在设置备份之外），恢复含旧配对的设置也不会再接活
			if err := recordUnpaired(cf.MainID, cf.BoundSID); err != nil {
				d.cfg.Unpairing = autoUnpair
				return d.cfg.pendingUnpairLocked()
			}
		}
		cf.MainID, cf.BoundSID, cf.Invite, cf.Group, cf.GroupVer = c.ID, inv.SID, nil, nil, 0
		cf.PairPending, cf.PairAt, cf.Mesh = true, time.Now().UTC(), false // 等指挥电脑确认记下了，才开始接活
		cf.MeshGrant, cf.MeshSeen = "", time.Time{}
		return nil
	})
	if errors.Is(err, errUnpairRestart) || errors.Is(err, errUnpairUnsaved) {
		d.stopLogin()
	}
	if errors.Is(err, errBadMAC) {
		d.pairFailed(c.ID)
		writeErr(w, 403, "配对校验没通过")
		return
	}
	if err != nil {
		writeErr(w, 500, "保存设置失败："+err.Error())
		return
	}
	d.mu.Lock()
	delete(d.chal, q.SID)
	d.mu.Unlock()
	if rebound {
		d.stopLogin() // 上一次配对留下的 Codex 登录不再有效
	}
	log.Printf("已成为 %s 的帮手", c.Name)
	writeJSON(w, 200, map[string]bool{"ok": true})
}

func grantRevoked(st ConfigData, grant string) bool {
	return readBindings().grantRevoked(st, grant)
}

func (r revocations) grantRevoked(st ConfigData, grant string) bool {
	return r.m == nil || r.m["grant "+grant] || slices.Contains(st.MeshRevoked, grant)
}

// 兼容早期只写入设置的授权记录。新撤销先写独立文件，再确认名单。
func persistGrants(grants []string) error {
	if len(grants) == 0 {
		return nil
	}
	m, err := revoked()
	if err != nil {
		return err
	}
	for _, g := range grants {
		if g != "" && !m["grant "+g] {
			if err := addRevoked("grant " + g); err != nil {
				return err
			}
		}
	}
	return nil
}

// peerHelpers：只接受自己指挥电脑发来的名单（在写盘的同一把锁里核对身份）。
// 先核对独立记录。设置回退时只允许补发已确认的同版名单或更新版本。
func (d *Daemon) peerHelpers(w http.ResponseWriter, r *http.Request) {
	c := callerOf(r)
	var q struct {
		Ver     int64           `json:"ver"`
		Confirm bool            `json:"confirm"`
		Pause   bool            `json:"pause"`
		Mesh    bool            `json:"mesh"`
		Grant   string          `json:"grant"`
		Helpers []TrustedDevice `json:"helpers"`
		SID     string          `json:"sid"`
	}
	if json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&q) != nil || len(q.Helpers) > 200 || q.SID == "" {
		writeErr(w, 400, "请求格式不对")
		return
	}
	self := d.node.Status().SelfID
	gone := false
	err := d.cfg.update(func(cf *ConfigData) error {
		if cf.Role != "helper" || cf.MainID == "" || cf.MainID != c.ID {
			return errNotMain
		}
		if q.SID != cf.BoundSID {
			return errOldList // 上一轮配对时发出、现在才到的消息
		}
		if pendingExpired(*cf) {
			gone = true
			return errOldList
		}
		if !cf.recoverUnpair() || cf.Unpairing != "" {
			return errNotMain
		}
		if q.Ver < cf.GroupVer {
			return errOldList // 晚到的旧消息不能把已经关掉的权限再打开
		}
		if q.Mesh && (q.Grant == "" || strings.ContainsAny(q.Grant, " \t\r\n") || grantRevoked(*cf, q.Grant)) {
			return errRevoked // 这次授权已经被关掉过（或者没有授权编号）：只有用户重新打开才算
		}
		var list []TrustedDevice
		for _, h := range q.Helpers {
			if idRe.MatchString(h.ID) && h.ID != self && h.ID != cf.MainID && !inList(list, h.ID) {
				list = append(list, TrustedDevice{ID: h.ID, Name: truncate(h.Name, 60), Added: h.Added})
			}
		}
		last, err := readMeshRecord(*cf)
		if err != nil {
			return err
		}
		sum := groupSum(list, q.Mesh, q.Grant, "")
		if last.Sum != "" && (q.Ver < last.Version || q.Ver == last.Version && sum != last.Sum) {
			return errOldList
		}
		if q.Ver == cf.GroupVer && cf.GroupVer != 0 && cf.GroupVer > last.Version && sum != currentMeshRecord(*cf).Sum {
			return errOldList
		}
		for _, grant := range slices.Compact([]string{last.Grant, cf.MeshGrant}) {
			if grant == "" || q.Mesh && grant == q.Grant {
				continue
			}
			// 单台暂停也在本机永久拒绝旧授权，但不向主控报告整组已经关闭。
			err := addRevoked("grant " + grant)
			if (err != nil || !q.Pause || q.Mesh) && !slices.Contains(cf.MeshRevoked, grant) {
				cf.MeshRevoked = append(cf.MeshRevoked, grant)
			}
			if err != nil {
				// 文件只读时也先停权，保留原版本和摘要，指挥电脑会继续补发。设置副本可在重启后重试。
				d.cfg.MeshRevoked = cf.MeshRevoked
				if saveData(&d.cfg.ConfigData) != nil {
					return errors.New("本次运行已停互派，但记录和设置均未保存，重启可能恢复旧权限")
				}
				return errors.New("互派已暂停，撤销记录没保存成功，请检查磁盘空间和权限")
			}
			if len(cf.MeshRevoked) > 500 {
				cf.MeshRevoked = cf.MeshRevoked[len(cf.MeshRevoked)-500:]
			}
		}
		if !q.Mesh {
			q.Grant = ""
		}
		cf.Group, cf.GroupVer, cf.Mesh, cf.MeshGrant = list, q.Ver, q.Mesh, q.Grant
		cf.MeshSeen = time.Now().UTC()
		if q.Confirm {
			cf.PairPending = false
		}
		// 先发布独立记录。设置写失败也不能继续用旧名单，重发同一版可补齐设置。
		if err := saveMeshRecord(*cf); err != nil {
			d.cfg.MeshSeen = time.Time{}
			if saveData(&d.cfg.ConfigData) != nil {
				return errors.New("本次运行已停互派，名单和设置均未保存，请检查磁盘空间和权限，暂勿重启")
			}
			return errors.New("互派名单未保存，已暂停互派，请检查磁盘空间和权限")
		}
		return nil
	})
	if errors.Is(err, errNotMain) {
		writeErr(w, 403, "只有指挥电脑能改帮手名单")
		return
	}
	if gone {
		err = d.unpairIf(func(cf *ConfigData) bool { return cf.MainID == c.ID && cf.BoundSID == q.SID && pendingExpired(*cf) }, autoUnpair)
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeErr(w, 410, "等确认等太久，这次配对已经作废：请在指挥电脑上重新加这台")
		return
	}
	if errors.Is(err, errOldList) {
		writeErr(w, 409, "这份名单比手里的旧")
		return
	}
	if errors.Is(err, errRevoked) {
		writeErr(w, 409, "这次帮手互派的授权已经关掉过，不能再打开")
		return
	}
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]bool{"ok": true})
}

func (d *Daemon) peerUnpair(w http.ResponseWriter, r *http.Request) {
	var q struct {
		SID string `json:"sid"`
	}
	if json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&q) != nil || q.SID == "" {
		writeErr(w, 400, "请求格式不对")
		return
	}
	from := callerOf(r).ID
	stale := false
	err := d.unpairIf(func(c *ConfigData) bool {
		if c.MainID != from {
			return false
		}
		if c.BoundSID != q.SID {
			stale = true
			return false
		}
		return true
	}, autoUnpair)
	if stale {
		writeErr(w, 409, "这是上一次配对的解除请求，不算数")
		return
	}
	if errors.Is(err, errNotMain) || (err != nil && err.Error() == "这台不是帮手") {
		writeErr(w, 403, "只有指挥电脑能解除配对")
		return
	}
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	log.Print("指挥电脑解除了配对")
	writeJSON(w, 200, map[string]bool{"ok": true})
}

// ---------- 在指挥电脑上替帮手登录 Codex ----------

var (
	ansiRe     = regexp.MustCompile(`\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07]*\x07`)
	urlRe      = regexp.MustCompile(`https://[^\s"'<>]+`)
	userCodeRe = regexp.MustCompile(`\b[A-Z0-9]{4,}-[A-Z0-9]{4,}\b`)
)

const (
	codexAuthPrefix = "https://auth.openai.com/"
	loginStartWait  = 20 * time.Second // 等 codex 给出网址；指挥电脑那边的请求要等得比这更久
)

type loginRequest struct {
	Agent string `json:"agent"`
	SID   string `json:"sid"`
	Renew bool   `json:"renew,omitempty"`
}

type loginReply struct {
	URL     string    `json:"url"`
	Code    string    `json:"code"`
	Expires time.Time `json:"expires"`
}

type loginProc struct {
	mu             sync.Mutex
	done           bool
	url, code, sid string
	expires        time.Time
	cancel         context.CancelFunc
}

func (d *Daemon) peerAgentLogin(w http.ResponseWriter, r *http.Request) {
	if !d.cfg.isMainOf(callerOf(r).ID) {
		writeErr(w, 403, "只有指挥电脑能做这件事")
		return
	}
	var q loginRequest
	_ = json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q)
	if st := d.cfg.snapshot(); q.SID == "" || q.SID != st.BoundSID {
		writeErr(w, 409, "这是上一次配对的请求，不算数")
		return
	}
	if q.Agent != "codex" {
		writeErr(w, 400, "这个 AI 需要在那台电脑上登录一次：在那台电脑的终端里运行它（claude 或 agy），按提示登录")
		return
	}
	if !d.cfg.agentAllowed("codex") {
		writeErr(w, 403, "那台电脑没开放 Codex 给别的电脑用")
		return
	}
	bin := findBin("codex")
	if bin == "" {
		writeErr(w, 404, "那台电脑上没装 Codex")
		return
	}
	if checkLogin("codex", bin) == "yes" {
		forgetLoginStatus()
		writeErr(w, 409, "那台电脑的 Codex 已经登录好了，等几秒这里会自动打勾")
		return
	}
	out, err := d.deviceLogin(bin, callerOf(r).ID, q)
	if err != nil {
		writeErr(w, 502, err.Error())
		return
	}
	writeJSON(w, 200, out)
}

// 登录状态检查和等待验证码都可能耗时。启动、复用和返回都要在锁内核对配对。
func (d *Daemon) deviceLogin(bin, mainID string, q loginRequest) (loginReply, error) {
	d.loginMu.Lock()
	defer d.loginMu.Unlock()
	cfg := d.cfg
	live := func() bool { return cfg.MainID == mainID && cfg.BoundSID == q.SID && cfg.bindLiveLocked() }
	changed := errors.New("这台电脑的配对已经变了，请在指挥电脑上重新加它")
	cfg.mu.Lock()
	if !live() {
		cfg.mu.Unlock()
		return loginReply{}, changed
	}
	if l := d.login; l != nil {
		l.mu.Lock()
		reuse := !q.Renew && !l.done && l.url != "" && l.sid == q.SID && time.Now().Before(l.expires)
		l.mu.Unlock()
		if reuse {
			cfg.mu.Unlock()
			return loginReply{l.url, l.code, l.expires}, nil
		}
		l.cancel()
		d.login = nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Minute)
	cmd := exec.CommandContext(ctx, bin, "login", "--device-auth")
	cmd.Env = append(cleanEnv(), "NO_COLOR=1", "TERM=dumb")
	pr, pw := io.Pipe()
	cmd.Stdout, cmd.Stderr = pw, pw
	if err := cmd.Start(); err != nil {
		cfg.mu.Unlock()
		cancel()
		return loginReply{}, errors.New("启动 Codex 登录失败：" + err.Error())
	}
	l := &loginProc{sid: q.SID, cancel: cancel}
	l.expires, _ = ctx.Deadline()
	d.login = l
	cfg.mu.Unlock()

	u, code, err := l.readDeviceLogin(cmd, pr, pw)
	cfg.mu.Lock()
	defer cfg.mu.Unlock()
	if !live() {
		cancel()
		return loginReply{}, changed
	}
	if err != nil {
		cancel()
		return loginReply{}, err
	}
	l.url, l.code = u, code
	return loginReply{u, code, l.expires}, nil
}

func (d *Daemon) stopLogin() {
	d.loginMu.Lock()
	defer d.loginMu.Unlock()
	if d.login != nil {
		d.login.cancel()
		d.login = nil
	}
}

func (l *loginProc) readDeviceLogin(cmd *exec.Cmd, pr *io.PipeReader, pw *io.PipeWriter) (string, string, error) {
	exited := make(chan struct{})
	go func() {
		_ = cmd.Wait()
		pw.Close()
		l.cancel()
		l.mu.Lock()
		l.done = true
		l.mu.Unlock()
		forgetLoginStatus()
		close(exited)
	}()
	type res struct{ u, c string }
	got := make(chan res, 1)
	var tail []string
	var tailMu sync.Mutex
	go func() {
		u, c := parseDeviceAuth(bufio.NewScanner(pr), func(line string) {
			tailMu.Lock()
			if tail = append(tail, line); len(tail) > 5 {
				tail = tail[1:]
			}
			tailMu.Unlock()
		})
		if u != "" && c != "" {
			got <- res{u, c}
		}
		_, _ = io.Copy(io.Discard, pr)
	}()
	select {
	case x := <-got:
		return x.u, x.c, nil
	case <-exited:
		select { // 进程退出前已经给出网址的，照样算成功
		case x := <-got:
			return x.u, x.c, nil
		default:
		}
		tailMu.Lock()
		defer tailMu.Unlock()
		return "", "", errors.New("Codex 登录提前结束了：" + truncate(strings.Join(tail, " / "), 300))
	case <-time.After(loginStartWait):
		l.cancel()
		return "", "", errors.New("Codex 没给出登录网址；请在那台电脑上运行 codex 登录一次")
	}
}

// parseDeviceAuth 从 codex 的输出里找登录网址和验证码（先去掉颜色控制符；网址必须是 OpenAI 的授权页）。
func parseDeviceAuth(sc *bufio.Scanner, onLine func(string)) (string, string) {
	var u, c string
	for sc.Scan() {
		line := ansiRe.ReplaceAllString(sc.Text(), "")
		if onLine != nil {
			onLine(line)
		}
		if u == "" {
			if m := urlRe.FindString(line); strings.HasPrefix(m, codexAuthPrefix) {
				u = strings.TrimRight(m, ".,)")
			}
		}
		if c == "" {
			c = userCodeRe.FindString(line)
		}
		if u != "" && c != "" {
			return u, c
		}
	}
	return "", ""
}

// ---------- 局域网发现 ----------

type lanPacket struct {
	V     int    `json:"hivelan"`
	SID   string `json:"sid"`
	Nonce []byte `json:"nonce"`
	CT    []byte `json:"ct"`
}

type lanBody struct {
	Name string `json:"name"`
	URL  string `json:"url"`
	TS   int64  `json:"ts"`
}

func lanKey(secret string) []byte {
	h := hmac.New(sha256.New, []byte(secret))
	h.Write([]byte("hivelan-lan-v2"))
	return h.Sum(nil)
}

func sealLAN(inv *Invite, name, authURL string, now time.Time) ([]byte, error) {
	nonce := make([]byte, 12)
	if _, err := rand.Read(nonce); err != nil {
		return nil, err
	}
	blk, _ := aes.NewCipher(lanKey(inv.Secret))
	g, _ := cipher.NewGCM(blk)
	pt, _ := json.Marshal(lanBody{Name: name, URL: authURL, TS: now.Unix()})
	ct := g.Seal(nil, nonce, pt, []byte("hivelan-lan-v2|"+inv.SID))
	return json.Marshal(lanPacket{V: 2, SID: inv.SID, Nonce: nonce, CT: ct})
}

// openLAN：只有拿着同一个邀请密钥才解得开；太旧的包（2 分钟前）不认，防止重放。
func openLAN(rec *PairRecord, pkt []byte, now time.Time) (*LANFound, error) {
	var p lanPacket
	if len(pkt) > 2048 || json.Unmarshal(pkt, &p) != nil || p.V != 2 || len(p.Nonce) != 12 {
		return nil, errors.New("不是 HiveLAN 的包")
	}
	if p.SID != rec.SID {
		return nil, errors.New("不是这次的邀请")
	}
	blk, _ := aes.NewCipher(lanKey(rec.Secret))
	g, _ := cipher.NewGCM(blk)
	pt, err := g.Open(nil, p.Nonce, p.CT, []byte("hivelan-lan-v2|"+p.SID))
	if err != nil {
		return nil, errors.New("解不开")
	}
	var b lanBody
	if json.Unmarshal(pt, &b) != nil {
		return nil, errors.New("内容不对")
	}
	if d := now.Sub(time.Unix(b.TS, 0)); d > 2*time.Minute || d < -2*time.Minute {
		return nil, errors.New("太旧了")
	}
	if !strings.HasPrefix(b.URL, "https://login.tailscale.com/") && !strings.HasPrefix(b.URL, "https://controlplane.tailscale.com/") {
		return nil, errors.New("不是登录网址")
	}
	return &LANFound{SID: p.SID, Name: truncate(b.Name, 60), AuthURL: b.URL, At: now, sent: b.TS}, nil
}

// startLAN：指挥电脑开一个一直在的局域网监听（只开一次；端口被占就隔一会儿再试）。
func (d *Daemon) startLAN() {
	d.lanOnce.Do(func() {
		go func() {
			for wait := 5 * time.Second; ; wait = min(wait*2, 5*time.Minute) {
				if err := d.listenLAN(); err != nil {
					log.Printf("局域网发现没开起来（%v），%v 后再试；在这期间可以用登录链接", err, wait)
				}
				time.Sleep(wait)
			}
		}()
	})
}

func (d *Daemon) listenLAN() error {
	pc, err := net.ListenPacket("udp4", fmt.Sprintf(":%d", lanPort))
	if err != nil {
		return err
	}
	defer pc.Close()
	buf := make([]byte, 4096)
	for {
		n, _, err := pc.ReadFrom(buf)
		if err != nil {
			time.Sleep(time.Second)
			continue
		}
		rec := d.currentPair()
		if rec == nil || rec.PairedID != "" {
			continue
		}
		f, err := openLAN(rec, buf[:n], time.Now())
		if err != nil {
			continue
		}
		d.mu.Lock()
		if d.found == nil || d.found.SID != f.SID || f.sent > d.found.sent {
			d.found = f
		}
		d.mu.Unlock()
	}
}

func relayInviteLogin(cfg ConfigData, st NetStatus) bool {
	return st.State == "needs_login" && st.AuthURL != "" && awaitingInvite(cfg)
}

// announceLAN：帮手还没登录、手里有邀请时，每 2 秒在局域网里喊一次。
func (d *Daemon) announceLAN() {
	var conn *net.UDPConn
	for {
		time.Sleep(2 * time.Second)
		cfg := d.cfg.snapshot()
		st := d.node.Status()
		if !relayInviteLogin(cfg, st) {
			continue
		}
		name := displayName()
		if name == "" {
			name = strings.TrimPrefix(d.node.name, hostPrefix)
		}
		pkt, err := sealLAN(cfg.Invite, name, st.AuthURL, time.Now())
		if err != nil {
			continue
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

// ---------- 第 4 步：试跑 ----------

// autoTest：配好了、对方有一个确实登录好的 AI，就用它自动派一个算术小活确认全通。
// 登录状态查不出来（unknown）时不自动派，由用户在网页上点「用它试跑看看」。
func (d *Daemon) autoTest(ctx context.Context, rec *PairRecord) {
	if rec.TestAttempt != 0 {
		// 派到一半后台重启了（没有活的编号、也没有失败原因）：过一分钟确认原编号
		if rec.TestID == "" && rec.TestErr == "" && time.Since(rec.TestAt) > time.Minute && rec.TestAgent != "" {
			if _, err := d.startPairTest(ctx, rec.SID, rec.TestAttempt, rec.TestAgent); err != nil {
				log.Printf("确认试跑没成功：%v", err)
			}
		}
		return // 已经试过（成功、失败都由网页上的按钮决定要不要再试）
	}
	for _, c := range d.computers() {
		if c.ID != rec.PairedID || !c.Online || !c.Member || c.Info == nil || !c.Info.TrustsYou {
			continue
		}
		for _, a := range c.Info.Agents {
			if a.Installed && a.Allowed && a.LoggedIn == "yes" && a.Name != "antigravity" { // 实验支持的 Antigravity 不自动试跑：和平时自动派活同一套规则
				if _, err := d.startPairTest(ctx, rec.SID, 0, a.Name); err != nil {
					log.Printf("试跑没派出去（下一轮重试）：%v", err)
				}
				return
			}
		}
	}
}

// startPairTest：after 是调用方看到的尝试次数——只有和现在一致、并且上一次已经结束（或还没开始）时才开始新的一次，
// 两个网页同时点"再试"只会派一个。同一次尝试用同一个请求编号，网络重试不会让那台电脑干两遍。
// sid 是调用方看到的那一次"加电脑"，在锁里再核对：旧标签页的操作不会作用到新的邀请上。
func (d *Daemon) startPairTest(ctx context.Context, sid string, after int, agent string) (Job, error) {
	d.testMu.Lock() // 同一时间只处理一个"试跑"请求：两个网页、自动补派同时来也只派一个
	defer d.testMu.Unlock()
	if !knownAgent(agent) {
		return Job{}, errors.New("要指定用哪个 AI 试跑")
	}
	cur := d.currentPair()
	if cur == nil || cur.PairedID == "" || cur.SID != sid {
		return Job{}, errors.New("还没配对好（或者页面过期了：刷新一下）")
	}
	if cur.TestAttempt != after {
		return Job{}, errors.New("试跑进度已更新，请刷新页面")
	}
	if cur.TestUnsure && cur.TestID == "" {
		if cur.TestAgent != agent {
			return Job{}, errors.New("请先确认上次试跑")
		}
		return d.confirmPairTest(ctx, cur)
	}
	if cur.TestID != "" {
		j, err := d.job(ctx, cur.PairedID, cur.TestID)
		if err != nil {
			return Job{}, fmt.Errorf("查不到上一次试跑（%v），等一会儿再试", err) // 查不到不等于结束了：不开新的一次
		}
		if j.active() {
			return j, nil // 上一次还在跑
		}
	}
	rec := *cur
	if rec.TestRequest == "" || rec.TestID != "" || rec.TestAgent != agent {
		id, err := d.issueRequest("pairtest")
		if err != nil {
			return Job{}, err
		}
		rec.TestRequest = id
		rec.TestAttempt++
	}
	err := d.cfg.update(func(c *ConfigData) error {
		p := c.Pair
		if p == nil || p.PairedID != cur.PairedID || p.SID != sid || p.TestAttempt != after {
			return errors.New("试跑进度已更新，请刷新页面")
		}
		p.TestRequest, p.TestAttempt = rec.TestRequest, rec.TestAttempt
		p.TestID, p.TestPassed, p.TestWarn, p.TestResult = "", false, "", ""
		// 派出前先保存编号，重启后只确认这一次。
		p.TestAgent, p.TestErr, p.TestAt, p.TestUnsure = agent, "", time.Now(), true
		rec = *p
		return nil
	})
	if err != nil {
		return Job{}, err
	}
	j, err := d.dispatch(ctx, DispatchRequest{Computer: rec.PairedID, JobRequest: JobRequest{Agent: rec.TestAgent,
		Prompt: pairPrompt, RequestID: rec.TestRequest}})
	if err != nil {
		_ = d.cfg.update(func(c *ConfigData) error { // 记下原因：网页显示出来，并给"再试一次"
			if c.Pair != nil && c.Pair.SID == rec.SID && c.Pair.TestAttempt == rec.TestAttempt && c.Pair.TestID == "" {
				c.Pair.TestErr = truncate(strings.TrimSuffix(err.Error(), errMaybeSent.Error()), 300)
				c.Pair.TestUnsure = errors.Is(err, errMaybeSent)
				if errors.Is(err, errVoided) {
					c.Pair.TestRequest = ""
				}
			}
			return nil
		})
		return j, err
	}
	err = d.cfg.update(func(c *ConfigData) error {
		if c.Pair != nil && c.Pair.SID == rec.SID && c.Pair.TestAttempt == rec.TestAttempt {
			c.Pair.TestID, c.Pair.TestUnsure = j.ID, false
		}
		return nil
	})
	return j, err
}

// 确认只查原编号。确认结果写回前再核对邀请，不能影响刚配对的新电脑。
func (d *Daemon) confirmPairTest(ctx context.Context, cur *PairRecord) (Job, error) {
	id := cur.TestRequest
	if id == "" { // 早期版本按邀请编号和次数生成
		id = fmt.Sprintf("pairtest-%s-%d", cur.SID, cur.TestAttempt)
	}
	out, err := d.confirmRequest(ctx, id)
	if err != nil {
		return Job{}, err
	}
	j, _ := out["job"].(Job)
	err = d.cfg.update(func(c *ConfigData) error {
		p := c.Pair
		if p == nil || p.SID != cur.SID || p.PairedID != cur.PairedID || p.TestAttempt != cur.TestAttempt || !p.TestUnsure {
			return errors.New("试跑进度已更新，请刷新页面")
		}
		switch {
		case out["state"] == "sent" && j.ID != "":
			p.TestID, p.TestErr = j.ID, ""
		case out["state"] == "not_sent":
			p.TestRequest, p.TestErr = "", "上次没有派出去，可以重新试跑。"
		default:
			p.TestErr, _ = out["error"].(string)
			if p.TestErr == "" {
				p.TestErr = "暂时查不到，请核对「最近的活」。"
			}
			return nil
		}
		p.TestUnsure = false
		p.TestAttempt++ // 旧页面再次点「确认」不能变成新派活
		return nil
	})
	return j, err
}

// recordTest：后台自己去查试跑结果，通过了就记下来（网页关着也一样；之后那台关机也不会又显示没完成）。
func (d *Daemon) recordTest(ctx context.Context, rec *PairRecord) {
	j, err := d.job(ctx, rec.PairedID, rec.TestID)
	if err != nil || testVerdict(j) != "ok" {
		return
	}
	_ = d.cfg.update(func(c *ConfigData) error {
		if c.Pair != nil && c.Pair.SID == rec.SID && c.Pair.TestID == rec.TestID {
			c.Pair.TestPassed, c.Pair.TestWarn, c.Pair.TestResult = true, truncate(j.Warning, 300), truncate(j.Result, 200)
		}
		return nil
	})
}

// testVerdict：试跑结果是不是标准答案（去掉空白、千分位、句号、代码符号后必须完全相等）。
func testVerdict(j Job) string {
	switch {
	case j.active():
		return j.Status
	case j.Status != "done":
		return "failed"
	}
	got := strings.NewReplacer(",", "", " ", "", "_", "", "`", "", "\n", "", "\t", "", "\r", "").Replace(j.Result)
	if strings.TrimRight(got, "。.") == pairAnswer {
		return "ok"
	}
	return "wrong"
}

// unpairedBefore：这次配对不能再用（解除过，或者记录读不了）。
func unpairedBefore(mainID, sid string) bool { return unpairState(mainID, sid) != bindOK }
