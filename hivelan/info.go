package main

// 本机情况：忙不忙、内存、装了哪些 agent、登录没有、在跑哪些活、登记了哪些项目。

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

type AgentInfo struct {
	Name      string `json:"name"`
	Installed bool   `json:"installed"`
	LoggedIn  string `json:"logged_in"` // yes / no / unknown（查不出来）
	Allowed   bool   `json:"allowed"`   // 这台电脑的主人是否允许别的电脑用它
}

type Info struct {
	RecordsReady      *bool  `json:"records_ready,omitempty"`
	RequestGeneration string `json:"request_generation,omitempty"`

	local       bool        // 只由本机查询设置，网络传来的内容不能指定
	ID          string      `json:"id"`
	Name        string      `json:"name"`
	Version     string      `json:"version"`
	OS          string      `json:"os"`
	CPUs        int         `json:"cpus"`
	Load1       float64     `json:"load1"`
	MemTotalGB  float64     `json:"mem_total_gb"`
	MemUsedPct  float64     `json:"mem_used_pct"`
	Agents      []AgentInfo `json:"agents"`
	Projects    []string    `json:"projects"`
	Running     int         `json:"running"`
	MaxJobs     int         `json:"max_jobs"`
	Paused      bool        `json:"paused"`
	TrustsYou   bool        `json:"trusts_you"`              // 这台电脑是否允许"问的那台"来派活
	Display     string      `json:"display,omitempty"`       // 给人看的名字（系统设置里的电脑名，可以有中文）
	Role        string      `json:"role,omitempty"`          // main / helper
	Awaiting    bool        `json:"awaiting_pair,omitempty"` // 帮手装好了，在等"问的那台"来配对（只告诉邀请里的那台指挥电脑）
	PairSID     string      `json:"pair_sid,omitempty"`      // 等的是哪个邀请（同上，只告诉那台指挥电脑）
	YourHelper  bool        `json:"your_helper,omitempty"`   // 这台是"问的那台"的帮手
	PairProto   int         `json:"pair_proto,omitempty"`    // 配对协议版本：老版本没有这个字段，不能据它的沉默判断"已解除"
	BoundSID    string      `json:"bound_sid,omitempty"`     // 配对用的邀请编号（只告诉自己的指挥电脑）
	GroupVer    int64       `json:"group_ver,omitempty"`     // 手里帮手名单的版本（只告诉自己的指挥电脑）
	GroupSum    string      `json:"group_sum,omitempty"`     // 手里名单的摘要（同上）
	MeshSeen    time.Time   `json:"mesh_seen,omitempty"`     // 最近一次收到名单的时间（同上；指挥电脑据此续期）
	Pending     bool        `json:"pair_pending,omitempty"`  // 握手完成、在等指挥电脑确认（同上）
	GrantProto  bool        `json:"grant_proto,omitempty"`   // 支持互派授权编号（v0.6.4 起）：名单摘要可以严格比对
	MeshRevoked []string    `json:"mesh_revoked,omitempty"`  // 见过被关掉的互派授权编号（同上；指挥电脑据此发现自己恢复了旧备份）
	HiveCPU     float64     `json:"hive_cpu"`                // HiveLAN 派的活占整机 CPU 的百分比
	HiveMemGB   float64     `json:"hive_mem_gb"`             // HiveLAN 派的活占用的内存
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

// 登录状态用官方命令查（codex login status / claude auth status），结果缓存 5 分钟，避免每 3 秒启动一次。
var loginCache = struct {
	sync.Mutex
	m map[string]struct {
		v string
		t time.Time
	}
}{m: map[string]struct {
	v string
	t time.Time
}{}}

// agentLoginStatus 不会卡住：缓存过期时在后台重新查，先返回上次的结果（第一次是 unknown）。
func agentLoginStatus(name, bin string) string {
	loginCache.Lock()
	c, ok := loginCache.m[name]
	fresh := ok && time.Since(c.t) < 5*time.Minute
	if !fresh && !loginChecking[name] {
		loginChecking[name] = true
		go func() {
			v := checkLogin(name, bin)
			loginCache.Lock()
			loginCache.m[name] = struct {
				v string
				t time.Time
			}{v, time.Now()}
			delete(loginChecking, name)
			loginCache.Unlock()
		}()
	}
	loginCache.Unlock()
	if ok {
		return c.v
	}
	return "unknown"
}

var loginChecking = map[string]bool{} // 由 loginCache 的锁保护

func checkLogin(name, bin string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	v := "unknown"
	switch name {
	case "codex":
		cmd := exec.CommandContext(ctx, bin, "login", "status")
		cmd.Env = cleanEnv()
		out, err := cmd.CombinedOutput()
		s := strings.ToLower(string(out))
		switch {
		case strings.Contains(s, "not logged in"):
			v = "no"
		case err == nil && strings.Contains(s, "logged in"):
			v = "yes"
		}
	case "antigravity":
		cmd := exec.CommandContext(ctx, bin, "login", "--status") // 已登录退出码 0，没登录 1
		cmd.Env = cleanEnv()
		err := cmd.Run()
		var ee *exec.ExitError
		switch {
		case err == nil:
			v = "yes"
		case errors.As(err, &ee) && ee.ExitCode() == 1:
			v = "no"
		}
	case "claude":
		cmd := exec.CommandContext(ctx, bin, "auth", "status")
		cmd.Env = cleanEnv()
		out, _ := cmd.Output()
		var st struct {
			LoggedIn *bool `json:"loggedIn"`
		}
		if json.Unmarshal(out, &st) == nil && st.LoggedIn != nil {
			if *st.LoggedIn {
				v = "yes"
			} else {
				v = "no"
			}
		}
	}
	return v
}

// forgetLoginStatus：下次查看时重新查（结果出来前先显示上次的）。
func forgetLoginStatus() {
	loginCache.Lock()
	for k, c := range loginCache.m {
		c.t = time.Time{}
		loginCache.m[k] = c
	}
	loginCache.Unlock()
}

func detectAgents(cfg *Config) []AgentInfo {
	var out []AgentInfo
	for _, name := range allAgents {
		a := AgentInfo{Name: name, LoggedIn: "unknown", Allowed: cfg.agentAllowed(name)}
		if bin := findBin(agentCmd[name]); bin != "" {
			a.Installed = true
			a.LoggedIn = agentLoginStatus(name, bin)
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
	f := strings.Fields(strings.Trim(sysctl("vm.loadavg"), "{} "))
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
				f, _ := strconv.ParseFloat(strings.Trim(strings.TrimSpace(strings.TrimPrefix(line, key)), "."), 64)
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

// localInfo：caller 是来问的那台电脑（本机自己问时为 nil）。
func localInfo(cfg *Config, jobs *JobRunner, selfID string, caller *Caller) Info {
	total, used := memUsage()
	projects := cfg.projectNames()
	sort.Strings(projects)
	i := Info{
		ID: selfID, Name: hostPrefix + cfg.Name, Version: version, OS: osName(), CPUs: runtime.NumCPU(),
		Load1: loadAvg(), MemTotalGB: round1(total), MemUsedPct: round1(used),
		Agents: detectAgents(cfg), Projects: projects, Running: jobs.Running(), MaxJobs: cfg.MaxJobs,
		Paused: cfg.isPaused(), UptimeHours: round1(uptimeHours()), Time: time.Now(),
	}
	// 指挥电脑只往外派活，不接别的电脑的活
	i.RequestGeneration = jobs.decisions.generation
	i.local = caller == nil
	i.TrustsYou = caller == nil || cfg.canAcceptFrom(caller.ID)
	i.Display = displayName()
	fillRole(&i, cfg, caller)
	cpu, memMB := jobs.Usage()
	i.HiveCPU, i.HiveMemGB = round1(cpu/float64(max(1, i.CPUs))), round1(memMB/1024)
	return i
}

// fillRole：角色相关的字段。配对细节只告诉相关的那台电脑。
func fillRole(i *Info, cfg *Config, caller *Caller) {
	st := cfg.snapshot()
	i.Role, i.PairProto = st.Role, pairProto
	if caller == nil || st.Role != "helper" {
		return
	}
	i.GrantProto = true // 先声明支持互派授权编号：配对刚完成、指挥电脑还没重新拉信息时也不会被当成老版本
	// 已经是这台指挥电脑的帮手、又收到它的新邀请：旧配对先留着，新握手成功了才换
	if awaitingInvite(st) && st.Invite.MainID == caller.ID {
		i.Awaiting, i.PairSID = true, st.Invite.SID
	}
	if st.MainID != "" && st.MainID == caller.ID {
		i.YourHelper, i.BoundSID, i.GroupVer = true, st.BoundSID, st.GroupVer
		i.GroupSum = groupSum(st.Group, st.Mesh, st.MeshGrant, "") // 帮手手里的名单 = 指挥电脑的名单去掉自己
		i.MeshSeen, i.Pending, i.GrantProto, i.MeshRevoked = st.MeshSeen, st.PairPending, true, st.MeshRevoked
		// 让主控看到已接受的最高版本，同时明确要求补发，避免给回退的设置续期。
		last, err := readMeshRecord(st)
		if err != nil || last != currentMeshRecord(st) && (st.Mesh || last.Sum != "") {
			i.Pending, i.MeshSeen = true, time.Time{}
			if last.Sum != "" && last.Version >= st.GroupVer {
				i.GroupVer, i.GroupSum = last.Version, last.Sum
			}
		}
		if st.MeshGrant != "" {
			// 只有明确撤销才报告给指挥电脑，暂时读不了只暂停本机互派。
			if m, err := revoked(); err == nil && m["grant "+st.MeshGrant] {
				i.MeshRevoked = append(i.MeshRevoked, st.MeshGrant)
			}
		}
	}
}

func round1(f float64) float64 { return float64(int64(f*10+0.5)) / 10 }

// busyScore 越小越闲：负载占比 + 内存占比 + 在跑的活。只在"都能接活"的电脑之间比较。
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

// 自动派活要先确认登录。手动指定电脑和 AI 时仍能试跑。
func (i Info) ready(name string) (bool, string) {
	if ok, why := i.usable(name); !ok {
		return false, why
	}
	if i.agent(name).LoggedIn != "yes" {
		return false, name + " 还没确认登录，请稍后再试"
	}
	return true, ""
}

// usable：这台电脑能不能接这个 agent 的活。理由用大白话，网页和 agent 都会看到。
func (i Info) usable(name string) (bool, string) {
	a := i.agent(name)
	switch {
	case !i.TrustsYou:
		return false, "这台电脑还不能接你的活，请在指挥电脑上打开 HiveLAN，检查两台电脑是否已配对"
	case i.Paused:
		return false, "暂停接活中"
	case a == nil || !a.Installed:
		return false, name + " 没安装"
	case !a.Allowed:
		return false, "这台电脑的主人没开放 " + name
	case a.LoggedIn == "no":
		return false, name + " 没登录"
	case i.Running >= i.MaxJobs:
		return false, "正忙（已有 " + strconv.Itoa(i.Running) + " 个活）"
	}
	return true, ""
}

var (
	displayOnce sync.Once
	displayVal  string
)

// displayName：macOS「系统设置 → 通用 → 关于本机」里的名字，比如"小王的 MacBook Pro"。
func displayName() string {
	displayOnce.Do(func() {
		if b, err := exec.Command("/usr/sbin/scutil", "--get", "ComputerName").Output(); err == nil {
			displayVal = strings.TrimSpace(string(b))
		}
		if len([]rune(displayVal)) > 40 {
			displayVal = string([]rune(displayVal)[:40])
		}
	})
	return displayVal
}
