package main

// 本机设置：~/.hivelan/config.json。新手不用改，默认就能用。

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
)

type Config struct {
	Name    string   `json:"name"`     // 电脑在网络里的名字（自动取电脑名）
	Agents  []string `json:"agents"`   // 允许别的电脑使用的 agent，默认 ["codex","claude"]
	MaxJobs int      `json:"max_jobs"` // 同时最多接几个活
	JobMins int      `json:"job_minutes"`
	WebPort int      `json:"web_port"`
	WorkDir string   `json:"work_dir"` // 活的工作文件夹，默认 ~/HiveLAN/jobs
}

func loadConfig() (*Config, error) {
	cfg := &Config{Name: machineName(), Agents: []string{"codex", "claude"}, MaxJobs: 2, JobMins: 60, WebPort: 7788}
	home, _ := os.UserHomeDir()
	cfg.WorkDir = filepath.Join(home, "HiveLAN", "jobs")
	p := filepath.Join(stateDir(), "config.json")
	if b, err := os.ReadFile(p); err == nil {
		if err := json.Unmarshal(b, cfg); err != nil {
			return nil, err
		}
	} else {
		if err := os.MkdirAll(stateDir(), 0o700); err != nil {
			return nil, err
		}
		b, _ := json.MarshalIndent(cfg, "", "  ")
		_ = os.WriteFile(p, append(b, '\n'), 0o600)
	}
	if cfg.MaxJobs < 1 {
		cfg.MaxJobs = 1
	}
	if cfg.JobMins < 1 {
		cfg.JobMins = 60
	}
	return cfg, nil
}

func (c *Config) agentAllowed(name string) bool {
	for _, a := range c.Agents {
		if strings.EqualFold(a, name) {
			return true
		}
	}
	return false
}

// localToken：本机网页和 MCP 调用本机接口时要带的口令，防止别的网站冒充你发请求。
func localToken() (string, error) {
	p := filepath.Join(stateDir(), "token")
	if b, err := os.ReadFile(p); err == nil && len(strings.TrimSpace(string(b))) >= 32 {
		return strings.TrimSpace(string(b)), nil
	}
	buf := make([]byte, 24)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	t := hex.EncodeToString(buf)
	if err := os.MkdirAll(stateDir(), 0o700); err != nil {
		return "", err
	}
	return t, os.WriteFile(p, []byte(t+"\n"), 0o600)
}
