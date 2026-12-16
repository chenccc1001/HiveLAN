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

type Config struct {
	Name     string            `json:"name"`        // 电脑在网络里的名字（自动取电脑名）
	Agents   []string          `json:"agents"`      // 允许别的电脑使用的 agent，默认 ["codex","claude"]
	MaxJobs  int               `json:"max_jobs"`    // 同时最多接几个活
	JobMins  int               `json:"job_minutes"` // 单个活最长多少分钟
	WebPort  int               `json:"web_port"`
	WorkDir  string            `json:"work_dir"` // 活的工作文件夹，默认 ~/HiveLAN/jobs
	Trusted  []TrustedDevice   `json:"trusted"`  // 允许来这台电脑派活的设备
	Projects map[string]string `json:"projects"` // 登记的项目：名字 → 文件夹。别的电脑只能在这些文件夹里干活
	Paused   bool              `json:"paused"`   // 暂停接活
	MTU      int               `json:"mtu"`      // 内嵌网络的包大小。默认 1200：有些 5G / 运营商网络大包会丢，小一点更稳

	Role     string          `json:"role,omitempty"`      // main（指挥电脑）/ helper（帮手）/ 空（还没决定）
	MainID   string          `json:"main_id,omitempty"`   // 帮手：自己的指挥电脑的稳定编号
	PairCode string          `json:"pair_code,omitempty"` // 帮手：安装时拿到、还没用掉的配对码
	Helpers  []TrustedDevice `json:"helpers,omitempty"`   // 指挥电脑：已配对的帮手
	RepoURL  string          `json:"repo_url,omitempty"`  // 安装来源（用来生成"帮我装"那句话）

	mu sync.Mutex `json:"-"`
}

func configPath() string { return filepath.Join(stateDir(), "config.json") }

func loadConfig() (*Config, error) {
	cfg := &Config{Name: machineName(), Agents: []string{"codex", "claude"}, MaxJobs: 2, JobMins: 60, WebPort: 7788}
	home, _ := os.UserHomeDir()
	cfg.WorkDir = filepath.Join(home, "HiveLAN", "jobs")
	if b, err := os.ReadFile(configPath()); err == nil {
		if err := json.Unmarshal(b, cfg); err != nil {
			return nil, errors.New("设置文件 " + configPath() + " 格式不对：" + err.Error())
		}
	} else {
		if err := os.MkdirAll(stateDir(), 0o700); err != nil {
			return nil, err
		}
		if err := cfg.Save(); err != nil {
			return nil, err
		}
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
	oldTrusted := append([]TrustedDevice(nil), c.Trusted...)
	oldProjects := make(map[string]string, len(c.Projects))
	for k, v := range c.Projects {
		oldProjects[k] = v
	}
	oldPaused := c.Paused
	oldRole, oldMain, oldCode := c.Role, c.MainID, c.PairCode
	oldHelpers := append([]TrustedDevice(nil), c.Helpers...)
	err := fn(c)
	if err == nil {
		err = c.Save()
	}
	if err != nil {
		c.Trusted, c.Projects, c.Paused = oldTrusted, oldProjects, oldPaused
		c.Role, c.MainID, c.PairCode, c.Helpers = oldRole, oldMain, oldCode, oldHelpers
	}
	return err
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

func (c *Config) isTrusted(id string) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	for _, t := range c.Trusted {
		if t.ID == id {
			return true
		}
	}
	return false
}

func (c *Config) trust(id, name string) error {
	return c.update(func(c *Config) error {
		for _, t := range c.Trusted {
			if t.ID == id {
				return nil
			}
		}
		c.Trusted = append(c.Trusted, TrustedDevice{ID: id, Name: name, Added: time.Now()})
		return nil
	})
}

func (c *Config) untrust(id string) error {
	return c.update(func(c *Config) error {
		var out []TrustedDevice // 新切片：失败回滚时旧切片不能被改过
		for _, t := range c.Trusted {
			if t.ID != id {
				out = append(out, t)
			}
		}
		c.Trusted = out
		return nil
	})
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

// snapshot 在锁里读出几个常用字段。
func (c *Config) roleInfo() (role, mainID, pairCode string, helpers []TrustedDevice) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.Role, c.MainID, c.PairCode, append([]TrustedDevice(nil), c.Helpers...)
}
