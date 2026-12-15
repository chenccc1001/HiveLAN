package main

// 本机情况：忙不忙、内存、装了哪些 agent、登录没有、在跑哪些活。

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

type AgentInfo struct {
	Name      string `json:"name"`
	Installed bool   `json:"installed"`
	LoggedIn  string `json:"logged_in"` // yes / no / unknown
	Allowed   bool   `json:"allowed"`   // 这台电脑的主人是否允许别的电脑用它
	Path      string `json:"-"`
}

type Info struct {
	Name        string      `json:"name"`
	Version     string      `json:"version"`
	OS          string      `json:"os"`
	CPUs        int         `json:"cpus"`
	Load1       float64     `json:"load1"`
	MemTotalGB  float64     `json:"mem_total_gb"`
	MemUsedPct  float64     `json:"mem_used_pct"`
	Agents      []AgentInfo `json:"agents"`
	Running     int         `json:"running"`
	MaxJobs     int         `json:"max_jobs"`
	UptimeHours float64     `json:"uptime_hours"`
	Time        time.Time   `json:"time"`
}

// 后台程序被 launchd 启动时 PATH 很短，找 agent 要多看几个常见位置。
func searchPath() []string {
	home, _ := os.UserHomeDir()
	dirs := filepath.SplitList(os.Getenv("PATH"))
	dirs = append(dirs,
		filepath.Join(home, ".local/bin"), filepath.Join(home, ".npm-global/bin"),
		filepath.Join(home, ".bun/bin"), filepath.Join(home, ".claude/local"),
		"/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin")
	seen := map[string]bool{}
	var out []string
	for _, d := range dirs {
		if d != "" && !seen[d] {
			seen[d] = true
			out = append(out, d)
		}
	}
	return out
}

func agentEnv() []string {
	env := os.Environ()
	p := "PATH=" + strings.Join(searchPath(), ":")
	for i, e := range env {
		if strings.HasPrefix(e, "PATH=") {
			env[i] = p
			return env
		}
	}
	return append(env, p)
}

func findBin(name string) string {
	for _, d := range searchPath() {
		p := filepath.Join(d, name)
		if st, err := os.Stat(p); err == nil && !st.IsDir() && st.Mode()&0o111 != 0 {
			return p
		}
	}
	return ""
}

func fileExists(p string) bool { _, err := os.Stat(p); return err == nil }

func detectAgents(cfg *Config) []AgentInfo {
	home, _ := os.UserHomeDir()
	var out []AgentInfo
	for _, name := range []string{"codex", "claude"} {
		a := AgentInfo{Name: name, Path: findBin(name), LoggedIn: "unknown", Allowed: cfg.agentAllowed(name)}
		a.Installed = a.Path != ""
		if a.Installed {
			switch name {
			case "codex":
				if fileExists(filepath.Join(home, ".codex/auth.json")) {
					a.LoggedIn = "yes"
				} else {
					a.LoggedIn = "no"
				}
			case "claude":
				// 凭证可能在文件里，也可能在钥匙串里（后台读不到），所以只能判断"有文件=已登录"
				if fileExists(filepath.Join(home, ".claude/.credentials.json")) {
					a.LoggedIn = "yes"
				}
			}
		}
		out = append(out, a)
	}
	return out
}

func sysctl(name string) string {
	b, err := exec.Command("/usr/sbin/sysctl", "-n", name).Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(b))
}

func loadAvg() float64 {
	s := strings.Trim(sysctl("vm.loadavg"), "{} ")
	f := strings.Fields(s)
	if len(f) > 0 {
		v, _ := strconv.ParseFloat(f[0], 64)
		return v
	}
	return 0
}

// macOS 内存占用：(活跃 + 联动 + 压缩) / 总量，接近"活动监视器"里的"已使用内存"。
func memUsage() (totalGB, usedPct float64) {
	total, _ := strconv.ParseFloat(sysctl("hw.memsize"), 64)
	out, err := exec.Command("/usr/bin/vm_stat").Output()
	if err != nil || total == 0 {
		return total / (1 << 30), 0
	}
	page := 16384.0
	if ps := sysctl("hw.pagesize"); ps != "" {
		page, _ = strconv.ParseFloat(ps, 64)
	}
	get := func(key string) float64 {
		for _, line := range strings.Split(string(out), "\n") {
			if strings.HasPrefix(line, key) {
				v := strings.Trim(strings.TrimSpace(strings.TrimPrefix(line, key)), ".")
				f, _ := strconv.ParseFloat(v, 64)
				return f
			}
		}
		return 0
	}
	used := (get("Pages active:") + get("Pages wired down:") + get("Pages occupied by compressor:")) * page
	return total / (1 << 30), used / total * 100
}

func uptimeHours() float64 {
	s := sysctl("kern.boottime") // { sec = 1700000000, usec = 0 } ...
	i := strings.Index(s, "sec = ")
	if i < 0 {
		return 0
	}
	f := strings.FieldsFunc(s[i+6:], func(r rune) bool { return r == ',' || r == ' ' })
	if len(f) == 0 {
		return 0
	}
	sec, _ := strconv.ParseInt(f[0], 10, 64)
	return time.Since(time.Unix(sec, 0)).Hours()
}

func osName() string {
	if runtime.GOOS == "darwin" {
		if v, err := exec.Command("/usr/bin/sw_vers", "-productVersion").Output(); err == nil {
			return "macOS " + strings.TrimSpace(string(v))
		}
	}
	return runtime.GOOS
}

func localInfo(cfg *Config, jobs *JobRunner) Info {
	total, used := memUsage()
	return Info{
		Name: hostPrefix + cfg.Name, Version: version, OS: osName(), CPUs: runtime.NumCPU(),
		Load1: loadAvg(), MemTotalGB: round1(total), MemUsedPct: round1(used),
		Agents: detectAgents(cfg), Running: jobs.Running(), MaxJobs: cfg.MaxJobs,
		UptimeHours: round1(uptimeHours()), Time: time.Now(),
	}
}

func round1(f float64) float64 { return float64(int64(f*10+0.5)) / 10 }

// busyScore 越小越闲：CPU 负载占比 + 内存占比 + 在跑的活。
func busyScore(i *Info) float64 {
	cpus := float64(i.CPUs)
	if cpus == 0 {
		cpus = 1
	}
	return i.Load1/cpus + i.MemUsedPct/100 + float64(i.Running)*0.5
}

func (i Info) agent(name string) *AgentInfo {
	for k := range i.Agents {
		if i.Agents[k].Name == name {
			return &i.Agents[k]
		}
	}
	return nil
}

// usable：这台电脑能不能接这个 agent 的活。
func (i Info) usable(name string) (bool, string) {
	a := i.agent(name)
	switch {
	case a == nil || !a.Installed:
		return false, name + " 没安装"
	case !a.Allowed:
		return false, "这台电脑的主人没允许别的电脑使用 " + name
	case a.LoggedIn == "no":
		return false, name + " 没登录"
	case i.Running >= i.MaxJobs:
		return false, "正忙（已有 " + strconv.Itoa(i.Running) + " 个活）"
	}
	return true, ""
}

func mustJSON(v any) string { b, _ := json.MarshalIndent(v, "", "  "); return string(b) }
