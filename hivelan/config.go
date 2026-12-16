package main

// 本机设置：~/.hivelan/config.json。新手不用手改：允许哪台电脑派活、登记项目，都可以在网页上点。

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type TrustedDevice struct {
	ID    string    `json:"id"`   // 设备的稳定编号（不会因改名而变）
	Name  string    `json:"name"` // 允许时的名字，仅用于显示
	Added time.Time `json:"added"`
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
	SID         string    `json:"sid"`
	Secret      string    `json:"secret"`
	Created     time.Time `json:"created"`
	Expires     time.Time `json:"expires"`
	PairedID    string    `json:"paired_id,omitempty"`
	PairedName  string    `json:"paired_name,omitempty"`
	TestAttempt int       `json:"test_attempt,omitempty"`
	TestID      string    `json:"test_id,omitempty"`
}

// ConfigData 是写进设置文件的全部内容。
type ConfigData struct {
	Name     string            `json:"name"`        // 电脑在网络里的名字（自动取电脑名）
	Agents   []string          `json:"agents"`      // 允许别的电脑使用的 agent，默认 ["codex","claude"]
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
	Group    []TrustedDevice `json:"group,omitempty"`     // 帮手：同一个指挥电脑下的其他帮手（可以互相派活）
	GroupVer int64           `json:"group_ver,omitempty"` // 名单版本：指挥电脑每改一次加一
	Helpers  []TrustedDevice `json:"helpers,omitempty"`   // 指挥电脑：已配对的帮手
	Pair     *PairRecord     `json:"pair,omitempty"`      // 指挥电脑：正在加的电脑
	RepoURL  string          `json:"repo_url,omitempty"`  // 安装来源（用来生成"帮我装"那句话）

	Trusted  []TrustedDevice `json:"trusted,omitempty"`   // 旧版本的"允许名单"，已不再使用（保留以便回退）
	PairCode string          `json:"pair_code,omitempty"` // 旧版本的配对码，已不再使用
}

type Config struct {
	ConfigData
	mu sync.Mutex
}

func (d ConfigData) clone() ConfigData {
	b, _ := json.Marshal(d)
	var n ConfigData
	_ = json.Unmarshal(b, &n)
	return n
}

func configPath() string { return filepath.Join(stateDir(), "config.json") }

func loadConfig() (*Config, error) {
	cfg := &Config{ConfigData: ConfigData{Name: machineName(), Agents: []string{"codex", "claude"}, MaxJobs: 2, JobMins: 60, WebPort: 7788}}
	home, _ := os.UserHomeDir()
	cfg.WorkDir = filepath.Join(home, "HiveLAN", "jobs")
	b, err := os.ReadFile(configPath())
	switch {
	case err == nil:
		if err := json.Unmarshal(b, &cfg.ConfigData); err != nil {
			return nil, errors.New("设置文件 " + configPath() + " 格式不对：" + err.Error())
		}
	case errors.Is(err, os.ErrNotExist): // 只有"确实还没有"才新建；读不了（权限等）就报错，不覆盖
		if err := os.MkdirAll(stateDir(), 0o700); err != nil {
			return nil, err
		}
		if err := cfg.Save(); err != nil {
			return nil, err
		}
	default:
		return nil, errors.New("读不了设置文件 " + configPath() + "：" + err.Error())
	}
	cfg.migrate()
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
	return cfg, nil
}

// Save 原子写入：先写临时文件再替换，避免写一半时断电把设置弄坏。只在启动时（还没有并发）直接调用。
func (c *Config) Save() error {
	b, _ := json.MarshalIndent(c, "", "  ")
	return writeFileAtomic(configPath(), append(b, '\n'), 0o600)
}

// update 是运行中改设置的唯一入口：持锁修改并写盘，写盘失败就把内存恢复原样，
// 保证"网页显示失败"时权限确实没有变。
func (c *Config) update(fn func(c *Config) error) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	old := c.ConfigData.clone()
	err := fn(c)
	if err == nil {
		err = c.Save()
	}
	if err != nil {
		c.ConfigData = old
	}
	return err
}

// migrate：旧版本升级上来。旧的 8 位配对码已经不安全，直接作废；
// 旧版本配对好的帮手（有 MainID、没有名单）把旧允许名单里的其他帮手当作同组。
func (c *Config) migrate() {
	c.PairCode = ""
	if c.Role == "helper" && c.MainID != "" && c.Group == nil {
		for _, t := range c.Trusted {
			if t.ID != c.MainID {
				c.Group = append(c.Group, t)
			}
		}
	}
	if c.Role != "main" {
		c.Pair, c.Helpers = nil, nil
	}
}

func writeFileAtomic(path string, data []byte, perm os.FileMode) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".tmp-*")
	if err != nil {
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		os.Remove(tmp.Name())
		return err
	}
	if err := tmp.Chmod(perm); err != nil {
		tmp.Close()
		os.Remove(tmp.Name())
		return err
	}
	if err := tmp.Close(); err != nil {
		os.Remove(tmp.Name())
		return err
	}
	return os.Rename(tmp.Name(), path)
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
	if id == "" || c.Role != "helper" || c.MainID == "" {
		return false
	}
	return id == c.MainID || inList(c.Group, id)
}

// canDispatchTo：这台电脑能不能往 id 派活。
func (c *Config) canDispatchTo(id string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	switch {
	case id == "":
		return false
	case c.Role == "main":
		return inList(c.Helpers, id)
	case c.Role == "helper" && c.MainID != "":
		return inList(c.Group, id)
	}
	return false
}

// isMainOf：id 是不是这台帮手的指挥电脑（只有它能改名单、请这台登录 agent、解除配对）。
func (c *Config) isMainOf(id string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return id != "" && c.Role == "helper" && c.MainID == id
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
	return c.Paused
}

func (c *Config) setPaused(p bool) error {
	return c.update(func(c *Config) error { c.Paused = p; return nil })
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
	return c.ConfigData.clone()
}
