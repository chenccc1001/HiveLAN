package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

var (
	version = "0.6.4-dev"
	build   = "dev" // 安装脚本编译时填上（源码版本 + 时间），用来确认"跑起来的就是刚装的那个"
)

func shortBuild(id string) string {
	return id[:min(8, len(id))]
}

const usage = `HiveLAN：让你的几台电脑一起干活。

常用：
  hivelan up              启动（开机自动运行），并打开网页
  hivelan open            打开网页
  hivelan status          看看有哪些电脑、忙不忙
  hivelan unpair          这台帮手不再听指挥电脑的（加电脑、移除电脑都在指挥电脑的网页上点）
  hivelan reset-pairings   仅撤销记录损坏时，归档原件并清空本机全部配对
  hivelan doctor          出问题时运行它，自动检查
  hivelan down            停止，并取消开机自动运行

其他：
  hivelan dispatch [-computer auto|名字] [-agent codex|claude] [-review] [-repo 地址 [-commit 版本]] [-project 名字]
                   [-request-id 编号] [-json] [-stdin | "要做的事"]
  hivelan job <电脑编号> <活的编号> [-wait 秒] [-json]
  hivelan status [-json]
  hivelan init [--invite 邀请码] [--repo 地址] [--check]   安装脚本用
  hivelan setup-agents    （旧用法）把 HiveLAN 登记成 Claude Code / Codex 的 MCP 工具
  hivelan run             在前台运行（调试用）
  hivelan mcp             MCP 工具（由 Claude Code / Codex 调用，不用手动运行）
  hivelan version
`

// 在"接活"环境里只能运行这些（不能改配置、不能装、不能停、不能开网页）。派活由后台拒绝，给出明白的提示。
var jobSafe = map[string]bool{"status": true, "job": true, "version": true, "--version": true, "-v": true,
	"help": true, "--help": true, "-h": true, "mcp": true, "doctor": true, "dispatch": true}

func main() {
	log.SetFlags(log.Ldate | log.Ltime)
	if len(os.Args) < 2 {
		fmt.Print(usage)
		return
	}
	if insideJob() && !jobSafe[os.Args[1]] {
		fmt.Fprintln(os.Stderr, "出错了：正在接活的 agent 不能运行 hivelan "+os.Args[1]+"（只能查看：status、job）")
		os.Exit(1)
	}
	var err error
	switch os.Args[1] {
	case "run":
		// launchd 的后台由安装器或 up 启动。手动前台运行时，先在锁内完成设置创建和迁移。
		if os.Getppid() != 1 {
			var release func()
			release, err = lockSettings("run")
			if err != nil {
				break
			}
			_, err = loadConfig()
			release()
			if err != nil {
				break
			}
		}
		err = runDaemon()
	case "up":
		err = cmdUp()
	case "open":
		err = cmdOpen()
	case "maintenance":
		err = cmdMaintenance(os.Args[2:])
	case "down":
		err = cmdDown()
	case "status":
		err = cmdStatus(os.Args[2:])
	case "init":
		err = cmdInit(os.Args[2:])
	case "reset-pairings":
		var c *localClient
		if c, err = newLocalClient(); err == nil {
			err = c.call("POST", "/api/reset-pairings", nil, nil)
			if err == nil {
				fmt.Println("已归档损坏的撤销记录并清空本机全部配对，请在指挥电脑上重新邀请。")
			}
		}
	case "unpair":
		err = cmdUnpair()
	case "dispatch":
		err = cmdDispatch(os.Args[2:])
	case "job":
		err = cmdJob(os.Args[2:])
	case "mcp":
		err = runMCP()
	case "setup-agents":
		err = cmdSetupAgents()
	case "doctor":
		err = cmdDoctor()
	case "version", "--version", "-v":
		if len(os.Args) == 3 && os.Args[2] == "-build" {
			fmt.Println(build)
		} else {
			fmt.Println("hivelan", version, shortBuild(build))
		}
	case "help", "--help", "-h":
		fmt.Print(usage)
	default:
		fmt.Print(usage)
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "出错了："+err.Error())
		os.Exit(1)
	}
}

// ---------- 开机自动运行（macOS launchd） ----------

const launchLabel = "dev.hivelan.agent"

// envXML：用了自定义的设置文件夹（HIVELAN_HOME）时，开机自启也要用同一个。
func envXML() string {
	h := os.Getenv("HIVELAN_HOME")
	if h == "" {
		return ""
	}
	return "\n  <key>EnvironmentVariables</key><dict><key>HIVELAN_HOME</key><string>" + xmlEsc(h) + "</string></dict>"
}

func plistPath() string {
	h, _ := os.UserHomeDir()
	return filepath.Join(h, "Library/LaunchAgents", launchLabel+".plist")
}

type statusResp struct {
	PID              int             `json:"pid"`
	Instance         string          `json:"instance"`
	MaintenanceProto int             `json:"maintenance_proto"`
	RecordsReady     *bool           `json:"records_ready,omitempty"`
	Maintenance      *bool           `json:"maintenance"`
	Net              NetStatus       `json:"net"`
	Name             string          `json:"name"`
	Version          string          `json:"version"`
	Build            string          `json:"build"`
	Computers        []Computer      `json:"computers"`
	Paused           bool            `json:"paused"`
	Role             string          `json:"role"`
	MainID           string          `json:"main_id"`
	BoundSID         string          `json:"bound_sid"`
	InviteMainID     string          `json:"invite_main_id"`
	InviteSID        string          `json:"invite_sid"`
	Bind             string          `json:"bind"`
	Unpairing        bool            `json:"unpairing"`
	MeshPaused       bool            `json:"mesh_paused"`
	Helpers          []TrustedDevice `json:"helpers"`
	PairPending      bool            `json:"pair_pending"`
	Awaiting         bool            `json:"awaiting"`
}

func getStatus() (*statusResp, error) {
	c, err := newLocalClient()
	if err != nil {
		return nil, err
	}
	var s statusResp
	return &s, c.call("GET", "/api/status", nil, &s)
}

func daemonUp() bool { _, err := getStatus(); return err == nil }

func healthy(ctx context.Context, instance string, pid int) bool {
	c, err := newLocalClient()
	if err != nil {
		return false
	}
	deadline, _ := ctx.Deadline()
	c.hc.Timeout = min(time.Second, time.Until(deadline))
	var h statusResp
	return c.hc.Timeout > 0 && c.call("GET", "/api/health", nil, &h) == nil && h.Instance == instance && h.PID > 0 && (pid == 0 || h.PID == pid) && h.Build == build
}

func cmdUp() error {
	release, err := lockSettings("up")
	if err != nil {
		return err
	}
	defer release()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	exe, err = filepath.EvalSymlinks(exe)
	if err != nil {
		return err
	}
	registered, pid, instance, err := launchService(ctx)
	if err != nil {
		return err
	}
	if registered {
		if pid == 0 || !healthy(ctx, instance, pid) {
			return errors.New("后台状态不明，请运行 ~/.local/bin/hivelan doctor 检查")
		}
	} else {
		cfg, err := loadConfig()
		if err != nil {
			return err
		}
		if portBusy(cfg.WebPort) {
			return errors.New("网页端口已被占用，请运行 ~/.local/bin/hivelan doctor 检查")
		}
		instance = randHex(12)
		logPath := filepath.Join(stateDir(), "hivelan.log")
		installArg := "<string>--instance=" + instance + "</string>"
		if installPending() {
			installArg += "<string>--install=" + xmlEsc(build) + "</string>"
		}
		plist := fmt.Sprintf(`<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>%s</string>
  <key>ProgramArguments</key><array><string>%s</string><string>run</string>%s</array>%s
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>%s</string>
  <key>StandardErrorPath</key><string>%s</string>
</dict></plist>
`, launchLabel, xmlEsc(exe), installArg, envXML(), xmlEsc(logPath), xmlEsc(logPath))
		if err := os.MkdirAll(filepath.Dir(plistPath()), 0o755); err != nil {
			return err
		}
		if err := writeFileAtomic(plistPath(), []byte(plist), 0o644); err != nil {
			return err
		}
		uid := fmt.Sprint(os.Getuid())
		if out, err := exec.CommandContext(ctx, "launchctl", "bootstrap", "gui/"+uid, plistPath()).CombinedOutput(); err != nil {
			return fmt.Errorf("设置开机自动运行失败：%s", strings.TrimSpace(string(out)))
		}
		fmt.Print("正在启动")
		for !healthy(ctx, instance, 0) {
			select {
			case <-ctx.Done():
				return fmt.Errorf("没启动起来，看看日志：%s", logPath)
			case <-time.After(500 * time.Millisecond):
				fmt.Print(".")
			}
		}
		fmt.Println()
	}
	if installPending() {
		return nil
	}
	fmt.Println("HiveLAN 在运行（开机会自动运行）。")
	return cmdOpen()
}

// cmdOpen 要一张一次性票据，用它打开网页（票据 60 秒内有效、只能用一次）。
func cmdOpen() error {
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	var t struct{ Ticket string }
	if err := c.call("POST", "/api/ticket", nil, &t); err != nil {
		return err
	}
	u := c.base + "/login?t=" + t.Ticket
	if err := exec.Command("open", u).Run(); err != nil {
		fmt.Println("请在浏览器里打开（60 秒内有效）：" + u)
		return nil
	}
	fmt.Println("已在浏览器里打开 HiveLAN 网页。")
	return nil
}

func xmlEsc(s string) string {
	return strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;").Replace(s)
}

func launchService(ctx context.Context) (bool, int, string, error) {
	target := fmt.Sprintf("gui/%d/%s", os.Getuid(), launchLabel)
	// launchctl print 返回 113 表示服务未注册，其他错误不能当成已停止。

	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "launchctl", "print", target)
	cmd.WaitDelay = 200 * time.Millisecond
	out, err := cmd.Output()
	if err != nil {
		if e, ok := err.(*exec.ExitError); ok && e.ExitCode() == 113 {
			return false, 0, "", nil
		}
		return false, 0, "", errors.New("暂时查不到 HiveLAN 的开机启动状态，请稍后再试")
	}
	var instance string
	var pid int
	for _, line := range strings.Split(string(out), "\n") {
		if id, ok := strings.CutPrefix(strings.TrimSpace(line), "--instance="); ok {
			instance = id
		}
		if value, ok := strings.CutPrefix(strings.TrimSpace(line), "pid = "); ok {
			pid, err = strconv.Atoi(value)
			if err != nil || pid <= 0 {
				return false, 0, "", errors.New("认不出正在运行的 HiveLAN，请稍后再试")
			}
		}
	}
	if pid > 0 {
		return true, pid, instance, nil
	}
	if strings.Contains(string(out), "state = running") {
		return false, 0, "", errors.New("暂时查不到 HiveLAN 的进程编号，请稍后再试")
	}
	return true, 0, instance, nil // 已注册但当前没有进程
}

// 状态查询失败时，只有启动项未注册、网页端口也明确空闲才算已停止。
// 返回非空状态表示运行中，返回错误表示说不准。
func daemonState() (*statusResp, int, error) {
	return serviceState(false)
}

func serviceState(probe bool) (*statusResp, int, error) {
	registered, pid, instance, err := launchService(context.Background())
	if err != nil {
		return nil, 0, err
	}
	c, err := newLocalClient()
	s := new(statusResp)
	if err == nil {
		var h statusResp
		if probe && instance != "" {
			// 健康检查不探测 AI，先排除不回应的实例。角色和维护开关仍须核对完整状态。
			c.hc.Timeout = time.Second
			if pid <= 0 || c.call("GET", "/api/health", nil, &h) != nil || h.PID != pid || h.Instance != instance || h.Build == "" {
				return nil, 0, errors.New("后台尚未通过健康检查")
			}
		}
		c.hc.Timeout = 5 * time.Second
		err = c.call("GET", "/api/status", nil, s)
		if err == nil && h.Build != "" && s.Build != h.Build {
			return nil, 0, errors.New("后台版本已变化")
		}
	}
	if err == nil && s.Build != "" && matchService(s, pid, instance) {
		return s, pid, nil
	}
	cfg, err := loadConfigOpt(false)
	if err != nil {
		return nil, 0, err
	}
	if !registered {
		ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", cfg.WebPort))
		if err == nil {
			ln.Close()
			return nil, 0, nil
		}
	}
	return nil, 0, errors.New("后台状态不明，可能仍有活在做。请稍后再试，不要强行重启")
}

func cmdDown() error {
	release, err := lockSettings("down")
	if err != nil {
		return err
	}
	defer release()
	changedPause := false
	target := fmt.Sprintf("gui/%d/%s", os.Getuid(), launchLabel)
	s, pid, err := daemonState()
	if err != nil {
		return err
	}
	if s != nil {
		sameService := func() bool {
			current, currentPID, err := daemonState()
			return err == nil && current != nil && currentPID == pid && current.Instance == s.Instance && current.Build == s.Build
		}
		legacy := s.MaintenanceProto < maintenanceProto
		if legacy {
			fmt.Fprintln(os.Stderr, "旧版无法确认外派是否结束。如果正在外派，请稍后再升级。停机期间请勿派活或改设置。")
			if !s.Paused {
				changedPause = true
				defer func() {
					if changedPause && sameService() {
						_ = pauseLegacy(false)
					}
				}()
				if err := pauseLegacy(true); err != nil {
					return err
				}
			}
		} else if s.Maintenance == nil {
			return errors.New("后台没有报告维护状态")
		}
		if s.Maintenance != nil && !*s.Maintenance {
			if err := setMaintenance(true); err != nil {
				return err
			}
			defer func() {
				if sameService() {
					_ = setMaintenance(false)
				}
			}()
		}
		current, currentPID, err := daemonState()
		if err != nil || current == nil || currentPID != pid || current.Instance != s.Instance || current.Build != s.Build ||
			(s.Maintenance != nil && (current.Maintenance == nil || !*current.Maintenance)) {
			return errors.New("后台实例或维护状态已变化，已取消停机")
		}
		if legacy {
			idle := false
			for _, c := range current.Computers {
				if c.Self && c.Info != nil {
					idle = c.Info.Running == 0
					break
				}
			}
			if !current.Paused || !idle {
				return errors.New("没能确认旧版已经暂停且空闲，请等活都结束再试")
			}
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := exec.CommandContext(ctx, "launchctl", "bootout", target).Run(); err != nil {
			return fmt.Errorf("没能停下 HiveLAN，请稍后再试（%w）", err)
		}
	}
	port := 7788
	if cfg, err := loadConfigOpt(false); err == nil {
		port = cfg.WebPort
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	for {
		registered, _, _, err := launchService(ctx)
		if err != nil {
			return err
		}
		if !registered && (pid == 0 || syscall.Kill(pid, 0) == syscall.ESRCH) && !portBusyContext(ctx, port) {
			break
		}
		select {
		case <-ctx.Done():
			return errors.New("还不能确认 HiveLAN 已停止。请在「活动监视器」查看 hivelan 是否仍在运行，稍后再试")
		case <-time.After(500 * time.Millisecond):
		}
	}
	if err := os.Remove(plistPath()); err != nil && !os.IsNotExist(err) {
		return fmt.Errorf("没能取消开机自动运行（%w）", err)
	}
	if changedPause {
		changedPause = false // 已停稳，出错也不能让旧实例恢复接活。
		// 旧版暂停会写入磁盘，停稳后只改回原来的开关，保留其余旧格式字段。
		b, err := os.ReadFile(configPath())
		var raw map[string]json.RawMessage
		if err != nil || json.Unmarshal(b, &raw) != nil || raw == nil {
			return errors.New("无法恢复原来的接活设置")
		}
		raw["paused"] = json.RawMessage("false")
		next, err := json.MarshalIndent(raw, "", "  ")
		if err != nil {
			return err
		}
		if err = restoreLegacyPause(b, next); err != nil {
			return err
		}
	}
	fmt.Println("已停止，开机不再自动运行。（登录状态和设置还在 ~/.hivelan，下次 ~/.local/bin/hivelan up 不用重新登录）")
	return nil
}

// ---------- 命令行 ----------

func cmdStatus(args []string) error {
	fs := flag.NewFlagSet("status", flag.ContinueOnError)
	asJSON := fs.Bool("json", false, "输出 JSON（给 agent 用）")
	service := fs.Bool("service", false, "确认后台属于系统启动项（安装脚本用）")
	onlyBuild := fs.Bool("build", false, "只打印正在运行的后台的编译编号（安装脚本用）")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if *service {
		s, _, err := serviceState(os.Getenv("HIVELAN_PROBE") == "1")
		if err != nil {
			return err
		}
		if s == nil {
			return errors.New("后台未启动")
		}
		return json.NewEncoder(os.Stdout).Encode(s)
	}
	if *onlyBuild {
		s, err := getStatus()
		if err != nil {
			return err
		}
		fmt.Println(s.Build)
		return nil
	}
	if *asJSON {
		c, err := newLocalClient()
		if err != nil {
			return err
		}
		var raw json.RawMessage
		if err := c.call("GET", "/api/status", nil, &raw); err != nil {
			return err
		}
		fmt.Println(string(raw))
		return nil
	}
	s, err := getStatus()
	if err != nil {
		return err
	}
	fmt.Printf("HiveLAN %s %s\n", s.Version, shortBuild(s.Build))
	switch s.Net.State {
	case "running":
		role := map[string]string{"main": "（这台是指挥电脑：只派活、不接活）", "helper": "（这台是帮手电脑）"}[s.Role]
		if s.Role == "helper" && s.MainID == "" {
			role = "（这台是帮手，还没配对）"
		}
		fmt.Printf("已登录：%s %s\n\n", s.Net.Account, role)
	case "needs_login":
		fmt.Println("还没登录：运行 ~/.local/bin/hivelan open，在网页上登录。")
		if s.Net.AuthURL != "" {
			fmt.Println("登录链接（在任何一台电脑的浏览器里打开都行）：" + s.Net.AuthURL)
		}
		fmt.Println()
	case "error":
		fmt.Println("网络出了问题：" + s.Net.Error + "\n")
	default:
		fmt.Print("正在连接…\n\n")
	}
	for _, x := range s.Computers {
		mark := "🟢"
		if !x.Online {
			mark = "🔴"
		} else if x.Info != nil && (x.Info.Running > 0 || x.Info.Paused) {
			mark = "🟠"
		}
		name := strings.TrimPrefix(x.Name, hostPrefix)
		if x.Info != nil && x.Info.Display != "" {
			name = x.Info.Display
		}
		if x.Self {
			name += "（这台）"
			if note := s.localBindingNotice(); note != "" {
				fmt.Println(name, note)
				continue
			}
		}
		if note := bindingNotice(x.Bind, x.NeedsUpgrade); note != "" {
			fmt.Println(name, note)
			continue
		}
		if x.Info == nil {
			fmt.Printf("%s %s  %s\n", mark, name, x.Error)
			continue
		}
		i := x.Info
		switch {
		case !x.Self && i.Role == "main":
			fmt.Printf("🧭 %s  指挥电脑（只派活、不接活）\n", name)
			continue
		case !x.Self && i.Awaiting:
			fmt.Printf("⏳ %s  装好了，正在和这台配对\n", name)
			continue
		case !x.Self && !x.Member:
			fmt.Printf("⚪ %s  不在你的组里\n", name)
			continue
		}
		var ag []string
		for _, a := range i.Agents {
			st := "✓"
			if ok, why := i.usable(a.Name); !ok {
				st = "✗ " + why
			} else if a.LoggedIn == "unknown" {
				st = "（登录状态未验证）"
			}
			ag = append(ag, a.Name+" "+st)
		}
		fmt.Printf("%s %s  负载 %d%%  内存 %.0f%%  在干 %d 个活  |  %s\n", mark, name,
			int(i.Load1/float64(max(1, i.CPUs))*100), i.MemUsedPct, i.Running, strings.Join(ag, "，"))
	}
	return nil
}

// cmdInit：安装脚本用。--invite 邀请 → 这台是帮手；不带邀请 → 这台是指挥电脑；--check 只检查不保存。
func cmdInit(args []string) error {
	fs := flag.NewFlagSet("init", flag.ContinueOnError)
	stdin := fs.Bool("invite-stdin", false, "从标准输入读取邀请")
	invite := fs.String("invite", "", "邀请码（从指挥电脑的网页上复制）")
	pair := fs.String("pair", "", "同 --invite")
	repo := fs.String("repo", "", "安装来源")
	check := fs.Bool("check", false, "只检查，不保存")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if !*check {
		release, err := lockSettings("init")
		if err != nil {
			return err
		}
		defer release()
	}
	if *invite == "" {
		invite = pair
	}
	if *invite == "" && !*stdin {
		missing := false
		fs.Visit(func(f *flag.Flag) {
			if f.Name == "invite" || f.Name == "pair" {
				missing = true
			}
		})
		if missing {
			return errors.New("请回到指挥电脑复制新邀请")
		}
	}
	if *stdin {
		b, err := io.ReadAll(io.LimitReader(os.Stdin, 8193))
		if err != nil || len(b) > 8192 || strings.TrimSpace(string(b)) == "" {
			return errors.New("没有读到有效的邀请，请回到指挥电脑复制新邀请")
		}
		*invite = strings.TrimSpace(string(b))
	}
	cfg, err := loadConfigOpt(false) // 邀请校验成功前不创建或改写配置
	if err != nil {
		return err
	}
	if cfg.Unpairing != "" {
		return errUnpairUnsaved
	}
	msg := ""
	if u := cleanRepoURL(*repo); u != "" {
		cfg.RepoURL = u
	}
	if *invite != "" {
		inv, err := parseInvite(*invite)
		if err != nil {
			return fmt.Errorf("%w。请回到指挥电脑复制新邀请", err)
		}
		switch {
		case unpairedBefore(inv.MainID, inv.SID):
			return errors.New("邀请已经作废或暂时核对不了，请检查撤销记录或换新邀请")
		case cfg.Role == "main":
			return errors.New("这台电脑是指挥电脑，不能再当帮手。要加电脑，请在这台的网页上点「加一台电脑」")
		case cfg.Role == "helper" && cfg.MainID != "" && cfg.MainID == inv.MainID && cfg.BoundSID == inv.SID:
			msg = "这台已经是那台指挥电脑的帮手了，保持不变。"
		case cfg.Role == "helper" && cfg.MainID != "" && cfg.MainID == inv.MainID:
			// 同一台指挥电脑发来了新邀请：先记下，旧配对留着；双方用新邀请验证成功后才换（贴错了旧邀请也不会丢掉现在的配对）
			cfg.Invite = inv
			msg = "已记下新的邀请。指挥电脑会自动找到这台电脑（30 分钟内有效）；验证成功前，原来的配对照常可用。"
		case cfg.Role == "helper" && cfg.MainID != "":
			return errors.New("这台已经是另一台指挥电脑的帮手。要换，先运行 ~/.local/bin/hivelan unpair，再重新安装")
		default:
			cfg.Role, cfg.Invite = "helper", inv
			msg = "已记下邀请。指挥电脑会自动找到这台电脑（30 分钟内有效）。"
		}
	} else if cfg.Role == "" {
		if _, err := os.Lstat(filepath.Join(stateDir(), "install-helper")); !os.IsNotExist(err) {
			return errors.New("这台要装成帮手，请回到指挥电脑复制新邀请")
		}
		cfg.Role = "main"
		msg = "这台是指挥电脑：在网页上点「加一台电脑」，把别的电脑加进来。"
	}
	if *check {
		n, err := runningJobs()
		if err != nil {
			return err
		}
		if n > 0 {
			return fmt.Errorf("这台电脑正在干 %d 个活：等干完再装（或在网页上取消）", n)
		}
		return nil
	}
	if portBusy(cfg.WebPort) {
		return errors.New("后台还在运行，请先用 ~/.local/bin/hivelan down 停下再改设置")
	}
	if err := cfg.Save(); err != nil {
		return err
	}
	if msg != "" {
		fmt.Println(msg)
	}
	return nil
}

// runningJobs：后台在运行时，本机正在干几个活（后台没运行就是 0）。
func runningJobs() (int, error) {
	cfg, err := loadConfigOpt(false)
	if err != nil {
		return 0, err
	}
	s, err := getStatus()
	if err != nil {
		if portBusy(cfg.WebPort) {
			return 0, errors.New("HiveLAN 后台在运行但没有回应，确认不了它有没有在干活：等一会儿再装，或先运行 ~/.local/bin/hivelan down")
		}
		return 0, nil // 后台没运行：没有活
	}
	if s.Unpairing {
		return 0, errUnpairUnsaved
	}
	for _, c := range s.Computers {
		if c.Self && c.Info != nil {
			return c.Info.Running, nil
		}
	}
	return 0, nil
}

// portBusy：本机网页端口有没有程序在听（后台可能还活着，只是暂时没回应）。
func portBusy(port int) bool { return portBusyContext(context.Background(), port) }
func portBusyContext(ctx context.Context, port int) bool {
	d := net.Dialer{Timeout: time.Second}
	c, err := d.DialContext(ctx, "tcp", fmt.Sprintf("127.0.0.1:%d", port))
	if err == nil {
		c.Close()
	}
	return err == nil || ctx.Err() != nil
}

func (s statusResp) localBindingNotice() string {
	if s.Unpairing || s.Bind == "unpairing" {
		return bindingNotice("unpairing", false)
	}
	// 旧后台可能不返回绑定编号，握手尚未结束时不能引导清理。
	if s.Role == "helper" && s.MainID != "" && s.BoundSID == "" && !(s.Bind == "" && s.PairPending) {
		return "旧配对已暂停接活，请运行 ~/.local/bin/hivelan unpair 清理后重新加为帮手"
	}
	if s.MeshPaused && s.Bind == "ok" {
		return "帮手互派已暂停，请检查磁盘空间并让指挥电脑上线同步名单"
	}
	return bindingNotice(s.Bind, false)
}

func bindingNotice(bind string, upgrade bool) string {
	switch bind {
	case "verify", "revoked":
		return "需要重新连接，请在指挥电脑上重新加这台帮手"
	case "unknown":
		return "暂时核对不了配对，已暂停授权，请检查撤销记录"
	case "unpairing":
		return "正在解除配对，已停止接活，请检查磁盘空间和权限，暂勿重启"
	}
	if upgrade {
		return "请升级这台帮手，再核对互派状态"
	}
	return ""
}

func cmdUnpair() error {
	release, err := lockSettings("unpair")
	if err != nil {
		return err
	}
	defer release()
	var st statusResp
	if c, err := newLocalClient(); err == nil && c.call("GET", "/api/status", nil, &st) == nil {
		q, path := leaveRequest{MainID: st.MainID, SID: &st.BoundSID, InviteMainID: st.InviteMainID, InviteSID: st.InviteSID}, "/api/unpair"
		if st.MainID == "" {
			q, path = leaveRequest{MainID: st.InviteMainID, SID: &st.InviteSID}, "/api/invite/cancel"
		} else if st.BoundSID == "" && st.Role == "helper" {
			path = "/api/unpair/legacy"
		}
		if q.MainID == "" || (*q.SID == "" && path != "/api/unpair/legacy") {
			return errors.New("没有可核对的配对或邀请")
		}
		if err := c.call("POST", path, q, nil); err != nil {
			return err
		}
	} else {
		cfg, err := loadConfigOpt(false)
		if err != nil {
			return err
		}
		if portBusy(cfg.WebPort) {
			return errors.New("HiveLAN 后台没有回应，请稍后重试")
		}
		if cfg.Role != "helper" {
			return errors.New("这台不是帮手")
		}
		d := &Daemon{cfg: cfg}
		if err := d.unpairSelf(""); err != nil {
			return err
		}
	}
	fmt.Println("已解除配对：这台不再接任何电脑的活。要重新加入，在指挥电脑的网页上点「加一台电脑」。")
	return nil
}

func cmdDispatch(args []string) error {
	fs := flag.NewFlagSet("dispatch", flag.ContinueOnError)
	computer := fs.String("computer", "auto", "auto（最闲的一台帮手）/ 电脑名或编号")
	agent := fs.String("agent", "auto", "codex / claude / antigravity / auto")
	review := fs.Bool("review", false, "独立评审（Codex 和 Claude 只读，Antigravity 为实验支持，尽量限制但不保证只读）")
	repo := fs.String("repo", "", "先 clone 的 git 地址")
	commit := fs.String("commit", "", "配合 -repo：检出这个版本")
	project := fs.String("project", "", "那台电脑登记过的项目名")
	reqID := fs.String("request-id", "", "新任务留空自动编号，仅在结果不确定时填返回的 request_id 并沿用全部原参数")
	stdin := fs.Bool("stdin", false, "从标准输入读要做的事（长任务、带引号的内容用这个）")
	asJSON := fs.Bool("json", false, "输出 JSON")
	if err := fs.Parse(args); err != nil {
		return err
	}
	prompt := strings.Join(fs.Args(), " ")
	if *stdin {
		b, err := io.ReadAll(io.LimitReader(os.Stdin, 1<<20))
		if err != nil {
			return err
		}
		prompt = string(b)
	}
	if strings.TrimSpace(prompt) == "" {
		return errors.New(`要写清楚做什么：hivelan dispatch "……"，或 hivelan dispatch -stdin < 任务.txt`)
	}
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	mode := "task"
	if *review {
		mode = "review"
	}
	id := *reqID
	if id == "" {
		id, err = c.newRequestID("cli")
		if err != nil {
			return err
		}
	}
	var j Job
	req := DispatchRequest{Computer: *computer, JobRequest: JobRequest{Agent: *agent, Prompt: prompt, Mode: mode,
		Repo: *repo, Commit: *commit, Project: *project, RequestID: id}}
	if err := c.dispatch(req, &j); err != nil {
		if e, ok := err.(dispatchError); ok {
			if *asJSON {
				fmt.Println(e.Error())
			} else if e["state"] == "not_sent" {
				return fmt.Errorf("%v。%v", e["error"], e["hint"])
			} else if e["unknown_request_id"] == true {
				return fmt.Errorf("%v", e["error"])
			}
			return e
		}
		if *asJSON {
			b, _ := json.Marshal(map[string]string{"error": err.Error(), "request_id": id})
			fmt.Println(string(b))
			return err
		}
		return fmt.Errorf("%v\n（这次的 request_id 是 %s：重试时用同一个）", err, id)
	}
	if *asJSON {
		b, _ := json.Marshal(j)
		fmt.Println(string(b))
		return nil
	}
	fmt.Printf("已派给 %s（%s），编号 %s\n查看结果：hivelan job %s %s -wait 30\n", strings.TrimPrefix(j.Computer, hostPrefix), j.Req.Agent, j.ID, j.ComputerID, j.ID)
	return nil
}

func cmdJob(args []string) error {
	fs := flag.NewFlagSet("job", flag.ContinueOnError)
	wait := fs.Int("wait", 0, "最多等多少秒")
	asJSON := fs.Bool("json", false, "输出 JSON")
	var pos []string
	for len(args) > 0 { // 允许参数和 -wait 混着写
		if err := fs.Parse(args); err != nil {
			return err
		}
		args = fs.Args()
		if len(args) > 0 {
			pos = append(pos, args[0])
			args = args[1:]
		}
	}
	if len(pos) != 2 {
		return errors.New("用法：hivelan job <电脑编号> <活的编号> [-wait 秒] [-json]")
	}
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	deadline := time.Now().Add(time.Duration(*wait) * time.Second)
	for {
		var j Job
		if err := c.call("GET", "/api/jobs/"+url.PathEscape(pos[0])+"/"+url.PathEscape(pos[1]), nil, &j); err != nil {
			return err
		}
		if !j.active() || time.Now().After(deadline) {
			if *asJSON {
				b, _ := json.Marshal(j)
				fmt.Println(string(b))
			} else {
				fmt.Print(formatJob(j))
			}
			return nil
		}
		time.Sleep(2 * time.Second)
	}
}

// ---------- 让 agent 学会派活 ----------

func cmdSetupAgents() error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	exe, _ = filepath.EvalSymlinks(exe)
	done := 0
	if p := findBin("claude"); p != "" {
		if exec.Command(p, "mcp", "get", "hivelan").Run() == nil {
			fmt.Println("Claude Code：已经装好了")
		} else if out, err := exec.Command(p, "mcp", "add", "--scope", "user", "hivelan", "--", exe, "mcp").CombinedOutput(); err != nil {
			fmt.Println("Claude Code：没装上：", strings.TrimSpace(string(out)))
		} else {
			fmt.Println("Claude Code：装好了")
			done++
		}
	} else {
		fmt.Println("Claude Code：这台电脑上没有，跳过")
	}
	if p := findBin("codex"); p != "" {
		if exec.Command(p, "mcp", "get", "hivelan").Run() == nil {
			fmt.Println("Codex：已经装好了")
		} else if out, err := exec.Command(p, "mcp", "add", "hivelan", "--", exe, "mcp").CombinedOutput(); err != nil {
			fmt.Println("Codex：没装上：", strings.TrimSpace(string(out)))
		} else {
			fmt.Println("Codex：装好了")
			done++
		}
	} else {
		fmt.Println("Codex：这台电脑上没有，跳过")
	}
	if done > 0 {
		fmt.Println("\n重新打开 Claude Code / Codex 后，就可以说：\"把这个活放到别的电脑上做\"。")
		fmt.Println("第一次派活时，agent 可能会问你是否允许使用 hivelan 工具，选允许即可。")
	}
	return nil
}

// ---------- 自动检查 ----------

func cmdDoctor() error {
	if installPhase() != "" || installPending() {
		fmt.Println(recoveryHint())
		return nil
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	if _, err := os.Lstat(filepath.Join(home, ".local", "bin", ".hivelan-install.lock")); !os.IsNotExist(err) {
		fmt.Println(lockHint)
		return nil
	}
	ok := func(b bool, good, bad string) {
		if b {
			fmt.Println("✅ " + good)
		} else {
			fmt.Println("❌ " + bad)
		}
	}
	info := func(s string) { fmt.Println("ℹ️  " + s) }
	if _, err := loadConfigOpt(false); err != nil { // 只读：检查不改设置
		ok(false, "", err.Error())
		return nil
	}
	if _, err := revoked(); errors.Is(err, errDamagedRevoked) {
		ok(false, "", err.Error())
		return nil
	}
	s, _, err := daemonState()
	if err != nil {
		ok(false, "", err.Error())
		return nil
	}
	ok(s != nil, "后台在运行", "后台已停止 → 运行 ~/.local/bin/hivelan up")
	if s == nil {
		return nil
	}
	if s.Net.Proxy == "not_found" {
		info("检测到代理软件的「假 IP」模式，但没找到能用的本机代理端口 → 试试关掉代理软件的「虚拟网卡 / 增强模式」")
	} else if s.Net.Proxy != "" {
		info("检测到代理软件，HiveLAN 已自动改走 " + s.Net.Proxy + " 连网")
	}
	switch s.Net.State {
	case "running":
		ok(true, "已登录："+s.Net.Account, "")
	case "needs_login":
		ok(false, "", "还没登录 → 运行 ~/.local/bin/hivelan open，在网页上登录")
	case "error":
		ok(false, "", "网络出了问题："+s.Net.Error)
	default:
		ok(false, "", "还在连接 → 等十几秒再运行 ~/.local/bin/hivelan doctor；一直这样的话，检查网络或代理软件")
	}
	if s.Maintenance != nil && *s.Maintenance {
		info("这台电脑正在维护，暂时不接新活，也不能改设置。")
	} else if s.Paused && s.Role != "main" && (s.Bind == "ok" || s.Bind == "") && !s.Unpairing {
		info("这台电脑暂停接活中（网页上可以恢复）")
	}
	if note := s.localBindingNotice(); note != "" {
		info(note)
	} else if s.Awaiting {
		info("已收到新邀请，请回指挥电脑网页等待配对完成。")
	} else if s.PairPending {
		info("这台帮手还在等指挥电脑确认配对，暂时不能接活。")
	}
	others := 0
	for _, x := range s.Computers {
		if x.Self {
			if s.Role == "main" {
				info("这台是指挥电脑，负责派活，不接其他电脑派来的活。")
			}
			for _, a := range x.Info.Agents {
				if s.Role == "main" && !a.Installed {
					info("这台电脑没装 " + a.Name)
					continue
				}
				switch {
				case !a.Installed:
					info("这台电脑没装 " + a.Name + "（装了才能接 " + a.Name + " 的活）")
				case s.Role != "main" && !a.Allowed:
					info("这台电脑没开放 " + a.Name + " 给别的电脑用（设置文件里的 agents）")
				case a.LoggedIn == "no":
					ok(false, "", "本机 "+a.Name+" 没登录 → 先在终端里运行 "+agentCmd[a.Name]+" 登录一次")
				case a.LoggedIn == "unknown":
					info("本机 " + a.Name + " 的登录状态查不出来，第一次派活时就知道了")
				default:
					if s.Role != "helper" || x.Info.Paused || s.Paused || s.PairPending || s.Awaiting || s.Bind != "ok" || s.MainID == "" || (s.Maintenance != nil && *s.Maintenance) {
						ok(true, "本机 "+a.Name+" 已登录", "")
					} else if s.MeshPaused {
						ok(true, "本机 "+a.Name+" 可以接指挥电脑的活", "")
					} else {
						ok(true, "本机 "+a.Name+" 可以接活", "")
					}
				}
			}
			continue
		}
		others++
		short := strings.TrimPrefix(x.Name, hostPrefix)
		if note := bindingNotice(x.Bind, x.NeedsUpgrade); note != "" {
			info(short + " " + note)
			continue
		}
		if x.Online && x.Info != nil {
			ok(true, fmt.Sprintf("能连上 %s（%d 毫秒）", short, x.LatencyMs), "")
			if !x.Member && x.Info.Role != "main" {
				info(short + " 不在你的组里（没配对）")
			}
		} else {
			ok(false, "", fmt.Sprintf("连不上 %s：%s", short, x.Error))
		}
	}
	if s.Net.State == "running" && others == 0 {
		info("还没发现别的电脑：在指挥电脑的网页上点「加一台电脑」")
	}
	return nil
}
