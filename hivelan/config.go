package main

// 本机设置：~/.hivelan/config.json。新手不用手改：允许哪台电脑派活、登记项目，都可以在网页上点。

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"
)

type TrustedDevice struct {
	ID    string    `json:"id"`   // 设备的稳定编号（不会因改名而变）
	Name  string    `json:"name"` // 允许时的名字，仅用于显示
	Added time.Time `json:"added"`
	SID   string    `json:"sid,omitempty"` // 配对时用的邀请编号：发给它的名单、解除请求都带上，上一轮配对的迟到消息认得出来
}

// Invite：帮手安装时拿到的邀请（还没用掉）。Secret 只用来做双向校验和加密局域网广播，从不在网络上发送。
type Invite struct {
	MainID  string    `json:"main_id"`
	SID     string    `json:"sid"`
	Secret  string    `json:"secret"`
	Expires time.Time `json:"expires"`
}

// PairRecord：指挥电脑上正在进行的"加一台电脑"。写在设置文件里，后台重启也不丢。
type PairRecord struct {
	TargetID     string    `json:"target_id,omitempty"`
	RemovalFloor int       `json:"removal_floor,omitempty"` // 发邀请时撤销文件的最后一行，防止恢复移除之前的邀请
	SID          string    `json:"sid"`
	Secret       string    `json:"secret"`
	Created      time.Time `json:"created"`
	Expires      time.Time `json:"expires"`
	CandidateID  string    `json:"candidate_id,omitempty"` // 已经证明自己有邀请密钥的那台（一个邀请只认一台）
	PairedID     string    `json:"paired_id,omitempty"`
	PairedName   string    `json:"paired_name,omitempty"`
	TestRequest  string    `json:"test_request,omitempty"`
	TestAttempt  int       `json:"test_attempt,omitempty"`
	TestID       string    `json:"test_id,omitempty"`
	TestAgent    string    `json:"test_agent,omitempty"`  // 这次试跑用哪个 AI
	TestErr      string    `json:"test_err,omitempty"`    // 这次试跑没派出去的原因（网页据此给"再试一次"）
	TestAt       time.Time `json:"test_at,omitempty"`     // 这次试跑开始派的时间（派到一半后台重启了，过一会儿自动用同一个编号补派）
	TestUnsure   bool      `json:"test_unsure,omitempty"` // 试跑派出去了但没收到回执：对方可能已经在跑，只能用同一个编号追认，不能换 AI 再派
	TestPassed   bool      `json:"test_passed,omitempty"` // 试跑已经通过（记下来：那台关机后也不会又显示没完成）
	TestWarn     string    `json:"test_warn,omitempty"`   // 试跑通过时带回来的警告（比如有操作被跳过）
	TestResult   string    `json:"test_result,omitempty"` // 试跑通过时的回答
	Hidden       bool      `json:"hidden,omitempty"`      // 用户在第 3/4 步点了"以后再继续"：引导先收起，首页留一个"继续设置"
}

// ConfigData 是写进设置文件的全部内容。
type ConfigData struct {
	disk     *[32]byte         // 同一份设置的写入副本共享上次读写的摘要，普通快照不带它。
	Name     string            `json:"name"`        // 电脑在网络里的名字（自动取电脑名）
	Agents   []string          `json:"agents"`      // 允许别的电脑使用的 agent，默认 ["codex","claude","antigravity"]
	MaxJobs  int               `json:"max_jobs"`    // 同时最多接几个活
	JobMins  int               `json:"job_minutes"` // 单个活最长多少分钟
	WebPort  int               `json:"web_port"`
	WorkDir  string            `json:"work_dir"` // 活的工作文件夹，默认 ~/HiveLAN/jobs
	Projects map[string]string `json:"projects"` // 登记的项目：名字 → 文件夹。别的电脑只能在这些文件夹里干活
	Paused   bool              `json:"paused"`   // 暂停接活
	MTU      int               `json:"mtu"`      // 内嵌网络的包大小。默认 1200：有些 5G / 运营商网络大包会丢，小一点更稳

	Role     string          `json:"role,omitempty"`      // main（指挥电脑）/ helper（帮手）/ 空（还没决定）
	MainID   string          `json:"main_id,omitempty"`   // 帮手：自己的指挥电脑的稳定编号（空 = 还没配对）
	BoundSID string          `json:"bound_sid,omitempty"` // 帮手：配对时用的邀请编号
	Invite   *Invite         `json:"invite,omitempty"`    // 帮手：还没用掉的邀请
	Group    []TrustedDevice `json:"group,omitempty"`     // 帮手：同一个指挥电脑下的其他帮手（只在开启"帮手互相派活"时有用）
	Mesh     bool            `json:"mesh,omitempty"`
	// 互相派活的授权编号：指挥电脑每次由用户打开互派时新生成一个。帮手见过被关掉的编号就记进 MeshRevoked，
	// 以后再收到同一个编号（比如指挥电脑恢复了旧备份）一律不认——只有用户重新打开（新编号）才算数
	MeshGrant   string              `json:"mesh_grant,omitempty"`
	MeshRevoked []string            `json:"mesh_revoked,omitempty"`
	MeshSeen    time.Time           `json:"mesh_seen,omitempty"`    // 帮手：最近一次收到指挥电脑名单的时间。互相派活的授权只在这之后 24 小时内有效
	Unpairing   string              `json:"unpairing,omitempty"`    // manual 同时撤销候选邀请，auto 保留有效的新邀请
	PairPending bool                `json:"pair_pending,omitempty"` // 握手完成，等待指挥电脑明确确认。30 分钟没确认就自己解除
	PairAt      time.Time           `json:"pair_at,omitempty"`
	GroupVer    int64               `json:"group_ver,omitempty"`  // 名单版本：指挥电脑每改一次加一
	MeshPeers   map[string]meshPeer `json:"mesh_peers,omitempty"` // 指挥电脑按配对记住互派协议能力和关闭尝试
	Helpers     []TrustedDevice     `json:"helpers,omitempty"`    // 指挥电脑：已配对的帮手
	Pair        *PairRecord         `json:"pair,omitempty"`       // 指挥电脑：正在加的电脑
	RepoURL     string              `json:"repo_url,omitempty"`   // 安装来源（用来生成"帮我装"那句话）

	PairReset string `json:"pair_reset,omitempty"` // 仅在撤销文件损坏并主动重置后使用
	Schema    int    `json:"schema,omitempty"`     // 设置文件格式版本
}

type Config struct {
	ConfigData
	mu          sync.Mutex
	maintenance bool // 只在本次后台运行期间生效
}

func (d ConfigData) clone() (ConfigData, error) {
	var n ConfigData
	b, err := json.Marshal(d)
	if err == nil {
		err = json.Unmarshal(b, &n)
	}
	return n, err
}

const configSchema = 7

func configPath() string { return filepath.Join(stateDir(), "config.json") }

func loadConfig() (*Config, error) { return loadConfigOpt(true) }

// loadConfigOpt：create=false 时，没有设置文件也不新建、旧格式也不改写（安装前的检查用）。
func loadConfigOpt(create bool) (*Config, error) {
	cfg := &Config{ConfigData: ConfigData{Name: machineName(), Agents: slices.Clone(allAgents), MaxJobs: 2, JobMins: 60, WebPort: 7788}}
	home, _ := os.UserHomeDir()
	cfg.WorkDir = filepath.Join(home, "HiveLAN", "jobs")
	b, err := os.ReadFile(configPath())
	switch {
	case err == nil:
		sum := sha256.Sum256(b)
		cfg.disk = &sum
		if err := json.Unmarshal(b, &cfg.ConfigData); err != nil {
			return nil, errors.New("设置文件 " + configPath() + " 格式不对：" + err.Error())
		}
		if cfg.migrate() && create {
			if err := cfg.Save(); err != nil {
				return nil, err
			}
		}
	case errors.Is(err, os.ErrNotExist): // 只有"确实还没有"才新建；读不了（权限等）就报错，不覆盖
		cfg.Schema = configSchema
		if !create {
			break
		}
		if err := os.MkdirAll(stateDir(), 0o700); err != nil {
			return nil, err
		}
		cfg.disk = new([32]byte)
		if err := cfg.Save(); err != nil {
			return nil, err
		}
	default:
		return nil, errors.New("读不了设置文件 " + configPath() + "：" + err.Error())
	}

	if cfg.MaxJobs < 1 {
		cfg.MaxJobs = 1
	}
	if cfg.JobMins < 1 {
		cfg.JobMins = 60
	}
	if cfg.MTU < 576 || cfg.MTU > 1500 {
		cfg.MTU = 1200
	}
	if cfg.Projects == nil {
		cfg.Projects = map[string]string{}
	}
	// 恢复重置前的设置时不沿用其中任何配对、候选邀请或互派授权。
	if m, err := revoked(); err == nil && m["reset"] && !m["reset "+cfg.PairReset] {
		for key := range m {
			if id, ok := strings.CutPrefix(key, "reset "); ok {
				cfg.resetPairings(id)
			}
		}
	}
	cfg.recoverUnpair()
	return cfg, nil
}

// Save 先写完临时文件再发布。只在启动时（还没有并发）直接调用。
func (c *Config) Save() error { return saveData(&c.ConfigData) }

func saveData(d *ConfigData) error {
	b, err := json.MarshalIndent(d, "", "  ")
	if err != nil {
		return errors.New("设置写不出来：" + err.Error()) // 编码失败绝不替换原文件
	}
	durable := d.Unpairing != "" || (d.Role == "helper" && d.Mesh && d.MeshSeen.IsZero())
	b = append(b, '\n')
	if err := replaceFile(configPath(), b, 0600, durable, d.disk); err != nil {
		return err
	}
	if d.disk != nil {
		*d.disk = sha256.Sum256(b)
	}
	return nil
}

var errConfigChanged = errors.New("设置已变化，已暂停本次操作。请刷新网页核对配对，若仍提示请重启 HiveLAN")

func configUnchanged(path string, sum *[32]byte) bool {
	if sum == nil {
		return true
	}
	b, err := os.ReadFile(path)
	return err == nil && sha256.Sum256(b) == *sum
}

// 极早版离线解绑不认安装锁。重新按启动规则核对撤销记录，发现变化这一轮不放行。
// 启动参数不能在线换，或本机还有未保存的解除决定时，继续停权。
func (c *Config) refreshLocked() error {
	if configUnchanged(configPath(), c.disk) {
		return nil
	}
	n, err := loadConfigOpt(false)
	// 极早版只清空绑定。先补记原配对，即使启动参数变化、不能热加载也不能让备份复活。
	if err != nil || n.disk == nil {
		return errConfigChanged
	}
	if c.Role == "helper" && c.MainID != "" && c.BoundSID != "" &&
		n.Role == "helper" && n.MainID == "" && n.BoundSID == "" {
		if addRevoked(unpairRequest{c.MainID, c.BoundSID}.key()) != nil {
			return errConfigChanged
		}
	}
	if c.Unpairing == "" && c.Name == n.Name && slices.Equal(c.Agents, n.Agents) &&
		c.MaxJobs == n.MaxJobs && c.JobMins == n.JobMins && c.WorkDir == n.WorkDir && c.WebPort == n.WebPort && c.MTU == n.MTU {
		c.apply(n.ConfigData)
	}
	return errConfigChanged
}

// update 是运行中改设置的常规入口（解除和撤权写盘失败时还要在锁内先暂停权限）：在一份副本上修改、写盘，成功后才换上去；
// 失败时内存和文件都保持原样。启动后就不变的字段（名字、并发数、工作目录等）别的地方不加锁读，这里也不去碰它们。
func (c *Config) update(fn func(c *ConfigData) error) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.maintenance {
		return errMaintenance
	}
	if err := c.refreshLocked(); err != nil {
		return err
	}
	n, err := c.ConfigData.clone()
	if err != nil {
		return err
	}
	n.disk = c.disk
	if err := fn(&n); err != nil {
		return err
	}
	if err := saveData(&n); err != nil {
		if errors.Is(err, errConfigChanged) {
			_ = c.refreshLocked()
		}
		return err
	}
	c.apply(n)
	return nil
}

func (c *Config) apply(n ConfigData) {
	c.disk, c.PairReset = n.disk, n.PairReset
	c.Projects, c.Paused, c.RepoURL = n.Projects, n.Paused, n.RepoURL
	c.Role, c.MainID, c.BoundSID, c.Invite = n.Role, n.MainID, n.BoundSID, n.Invite
	c.Group, c.GroupVer, c.Mesh, c.Helpers, c.Pair, c.Schema = n.Group, n.GroupVer, n.Mesh, n.Helpers, n.Pair, n.Schema
	c.MeshSeen, c.PairPending, c.PairAt = n.MeshSeen, n.PairPending, n.PairAt
	c.MeshPeers = n.MeshPeers
	c.Unpairing = n.Unpairing
	c.MeshGrant, c.MeshRevoked = n.MeshGrant, n.MeshRevoked
}

// migrate：旧版本升级上来，返回是否改了。旧的 8 位配对码、旧的"允许名单"都直接作废（旧名单会让撤销过的权限复活）；
// 已经配对好的帮手保留它的指挥电脑，同组名单等指挥电脑重新下发。
func (c *Config) migrate() bool {
	if c.Schema >= configSchema {
		return false
	}
	if c.Schema < 5 {
		if c.Role == "helper" && c.MainID != "" {
			c.Group, c.GroupVer = nil, 0
		}
		if c.Role != "main" {
			c.Pair, c.Helpers = nil, nil
		}
	}
	if c.Schema < 6 {
		if len(c.Agents) == 2 && c.Agents[0] == "codex" && c.Agents[1] == "claude" { // 还是老的默认值：把新支持的 Antigravity 也打开
			c.Agents = slices.Clone(allAgents)
		}
	}
	if c.Schema < 7 && c.Mesh {
		// 旧版本的"开着"没有授权编号，可能来自恢复的旧备份：一律关掉，要用的话用户重新打开（生成新编号）
		c.Mesh, c.MeshGrant = false, ""
		c.GroupVer++
	}
	if c.Pair != nil && c.Pair.PairedID != "" {
		c.Pair.Secret = "" // 老版本配好后没清掉的密钥
	}
	c.Schema = configSchema
	return true
}

// 支持的 AI（自动挑选时按这个顺序）和它们的命令名。
var (
	allAgents = []string{"codex", "claude", "antigravity"}
	agentCmd  = map[string]string{"codex": "codex", "claude": "claude", "antigravity": "agy"}
)

func knownAgent(name string) bool { _, ok := agentCmd[name]; return ok }

func writeFileAtomic(path string, data []byte, perm os.FileMode) error {
	return replaceFile(path, data, perm, false, nil)
}

// 权限决定必须先同步内容，再发布并同步目录项。
func writeFileDurable(path string, data []byte, perm os.FileMode) error {
	return replaceFile(path, data, perm, true, nil)
}

func replaceFile(path string, data []byte, perm os.FileMode, durable bool, expected *[32]byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".tmp-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Chmod(perm); err != nil {
		tmp.Close()
		return err
	}
	if durable {
		if err := tmp.Sync(); err != nil {
			tmp.Close()
			return err
		}
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if expected == nil {
		err = os.Rename(tmp.Name(), path)
	} else {
		// 与停机共用原件，移走后断电也能由安装器恢复。旧 CLI 不认锁，
		// 必须核对实际移走的设置，只用 link 填空位，绝不覆盖迟到的解绑。
		old := filepath.Join(filepath.Dir(path), "config.before-resume")
		if _, err := os.Lstat(old); !os.IsNotExist(err) {
			return errors.New(recoveryHint())
		}
		if *expected != [32]byte{} {
			if !configUnchanged(path, expected) {
				return errConfigChanged
			}
			if err := os.Rename(path, old); err != nil {
				return err
			}
			if !configUnchanged(old, expected) || os.Link(tmp.Name(), path) != nil {
				if err := os.Link(old, path); err == nil || os.IsExist(err) {
					os.Remove(old)
				}
				return errConfigChanged
			}
			err = os.Remove(old)
		} else {
			err = os.Link(tmp.Name(), path)
		}
	}
	if err != nil || !durable {
		return err
	}
	dir, err := os.Open(filepath.Dir(path))
	if err != nil {
		return err
	}
	defer dir.Close()
	return dir.Sync()
}

func (c *Config) agentAllowed(name string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	for _, a := range c.Agents {
		if strings.EqualFold(a, name) {
			return true
		}
	}
	return false
}

// ---------- 谁能给谁派活：全部规则都在这里 ----------
//
// 指挥电脑：只派活、不接活；只能派给自己配对过的帮手。
// 帮手：配对好之后，接指挥电脑和同组帮手的活；也能派给同组帮手（不能派给指挥电脑）。
// 没配对的帮手、还没决定角色的电脑：不接任何活。

func inList(l []TrustedDevice, id string) bool {
	for _, t := range l {
		if t.ID == id {
			return true
		}
	}
	return false
}

// canAcceptFrom：这台电脑接不接 id 派来的活。
func (c *Config) canAcceptFrom(id string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.canAcceptLocked(id)
}

// 接活占位时一直持有设置锁，解除配对和接单就有了明确的先后顺序。
func (c *Config) canAcceptLocked(id string) bool {
	if id == "" || !c.bindLiveLocked() {
		return false // 解除过的配对（恢复了更早的设置）、说不准的、还在等确认的：都不接活
	}
	return id == c.MainID || (c.meshLive() && inList(c.Group, id))
}

// 是否仍是这次配对，只看帮手实际报告的身份，与互派协议版本无关。
func matchesBinding(sid string, i *Info) bool {
	return sid != "" && i != nil && i.YourHelper && i.BoundSID == sid
}

// canDispatchTo：这台电脑能不能往 id 派活。
func (c *Config) canDispatchTo(id string) bool {
	_, ok := c.dispatchBinding(id)
	return ok
}

// 指挥电脑派活时还要核对配对编号。帮手之间只按互派名单授权。
func (c *Config) dispatchBinding(id string) (string, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	switch {
	case id == "" || c.Role == "main" && c.refreshLocked() != nil:
		return "", false
	case c.Role == "main":
		sid := sidOf(c.Helpers, id)
		return sid, sid != "" && helperState(id, sid) == bindOK
	case c.bindLiveLocked():
		return "", c.meshLive() && inList(c.Group, id)
	}
	return "", false
}

// meshLeaseFor：帮手之间互相派活的授权有效期。指挥电脑在线时会定期续；联系不上指挥电脑超过这么久，帮手之间就停止互派。
const meshLeaseFor = 24 * time.Hour

// meshLive（调用方持有锁）：开了互相派活、并且最近收到过指挥电脑的名单。
// 用墙上时间比较（UTC 去掉单调时钟）：Mac 合盖睡眠时单调时钟不走，用它算会让授权在睡醒后多活很久；
// 记录的时间比现在还晚（改过系统时间）也按失效处理。
func (c *ConfigData) meshLive() bool {
	if !c.Mesh || c.MeshGrant == "" || c.MeshSeen.IsZero() {
		return false
	}
	if !meshConfirmed(*c) || grantRevoked(*c, c.MeshGrant) {
		return false
	}
	age := time.Now().UTC().Sub(c.MeshSeen.UTC())
	return age > -5*time.Minute && age < meshLeaseFor
}

// resetHelper：帮手回到"没配对"的干净状态。在线解除、离线解除、等确认超时都用这一个，不漏字段。
// 见过的被撤销授权编号保留，防止旧消息把它们再打开。
func resetHelper(c *ConfigData) {
	c.Unpairing = ""
	c.MainID, c.BoundSID, c.Group, c.GroupVer, c.Mesh, c.Invite = "", "", nil, 0, false, nil
	c.PairPending, c.PairAt, c.MeshSeen, c.MeshGrant = false, time.Time{}, time.Time{}, ""
}

// isMainOf：id 是不是这台帮手的指挥电脑（只有它能改名单、请这台登录 agent、解除配对）。
func (c *Config) isMainOf(id string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return id != "" && c.MainID == id && c.bindLiveLocked()
}

// bindLiveLocked（帮手，调用方持锁）：这次配对现在确定有效吗。接活、互派、收名单、登录代传都看它。
func (c *Config) bindLiveLocked() bool {
	return c.refreshLocked() == nil && c.Role == "helper" && c.MainID != "" && c.BoundSID != "" && !c.PairPending &&
		c.recoverUnpair() && c.Unpairing == ""
}

func (c *Config) projectDir(name string) (string, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	d, ok := c.Projects[name]
	return d, ok
}

func (c *Config) projectNames() []string {
	c.mu.Lock()
	defer c.mu.Unlock()
	var out []string
	for k := range c.Projects {
		out = append(out, k)
	}
	return out
}

func (c *Config) isPaused() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.Paused || c.maintenance
}

func (c *Config) setPaused(p bool) error {
	return c.update(func(c *ConfigData) error { c.Paused = p; return nil })
}

func randHex(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

// newLocalToken：命令行和 MCP 调用本机接口用的口令，每次后台启动都换一个新的。
// 存在只有自己能读的文件里（权限 600），网页里不再出现。
func newLocalToken() (string, error) {
	t := randHex(24)
	return t, writeFileAtomic(filepath.Join(stateDir(), "token"), []byte(t+"\n"), 0o600)
}

// snapshot 在锁里读出一份设置（深拷贝，可以随便用）。
func (c *Config) snapshot() ConfigData {
	c.mu.Lock()
	defer c.mu.Unlock()
	n, _ := c.ConfigData.clone() // 内存里的设置一定是写盘成功过的，编码不会失败
	return n
}
