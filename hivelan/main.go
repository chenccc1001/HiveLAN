package main

import (
	"errors"
	"flag"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

var version = "0.4.0-dev"

const usage = `HiveLAN：让你的几台电脑一起干活。

常用：
  hivelan up              启动（开机自动运行），并打开网页
  hivelan open            打开网页
  hivelan status          看看有哪些电脑、忙不忙
  hivelan allow <电脑名>   允许那台电脑来这台派活（也可以在网页上点）
  hivelan knock <电脑名>   请那台电脑允许你来派活（对方网页会弹出提示）
  hivelan setup-agents    让 Claude Code / Codex 学会"派活到别的电脑"
  hivelan doctor          出问题时运行它，自动检查
  hivelan down            停止，并取消开机自动运行

其他：
  hivelan dispatch [-computer auto|local|名字] [-agent codex|claude] [-review] [-repo 地址 [-commit 版本]] [-project 名字] "要做的事"
  hivelan job <电脑名> <编号> [-wait 秒]
  hivelan run             在前台运行（调试用）
  hivelan mcp             MCP 工具（由 Claude Code / Codex 调用，不用手动运行）
  hivelan version
`

func main() {
	log.SetFlags(log.Ldate | log.Ltime)
	if len(os.Args) < 2 {
		fmt.Print(usage)
		return
	}
	var err error
	switch os.Args[1] {
	case "run":
		err = runDaemon()
	case "up":
		err = cmdUp()
	case "open":
		err = cmdOpen()
	case "down":
		err = cmdDown()
	case "status":
		err = cmdStatus()
	case "allow":
		err = cmdAllow(os.Args[2:])
	case "init":
		err = cmdInit(os.Args[2:])
	case "knock":
		err = cmdKnock(os.Args[2:])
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
		fmt.Println("hivelan", version)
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

func plistPath() string {
	h, _ := os.UserHomeDir()
	return filepath.Join(h, "Library/LaunchAgents", launchLabel+".plist")
}

type statusResp struct {
	Net       NetStatus       `json:"net"`
	Name      string          `json:"name"`
	Computers []Computer      `json:"computers"`
	Pending   []Caller        `json:"pending"`
	Trusted   []TrustedDevice `json:"trusted"`
	Paused    bool            `json:"paused"`
	Role      string          `json:"role"`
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

func cmdUp() error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	exe, _ = filepath.EvalSymlinks(exe)
	if _, err := loadConfig(); err != nil {
		return err
	}
	if !daemonUp() {
		logPath := filepath.Join(stateDir(), "hivelan.log")
		plist := fmt.Sprintf(`<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>%s</string>
  <key>ProgramArguments</key><array><string>%s</string><string>run</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>%s</string>
  <key>StandardErrorPath</key><string>%s</string>
</dict></plist>
`, launchLabel, xmlEsc(exe), xmlEsc(logPath), xmlEsc(logPath))
		if err := os.MkdirAll(filepath.Dir(plistPath()), 0o755); err != nil {
			return err
		}
		if err := writeFileAtomic(plistPath(), []byte(plist), 0o644); err != nil {
			return err
		}
		uid := fmt.Sprint(os.Getuid())
		_ = exec.Command("launchctl", "bootout", "gui/"+uid+"/"+launchLabel).Run()
		if out, err := exec.Command("launchctl", "bootstrap", "gui/"+uid, plistPath()).CombinedOutput(); err != nil {
			return fmt.Errorf("设置开机自动运行失败：%s", strings.TrimSpace(string(out)))
		}
		fmt.Print("正在启动")
		for i := 0; i < 30 && !daemonUp(); i++ {
			time.Sleep(500 * time.Millisecond)
			fmt.Print(".")
		}
		fmt.Println()
		if !daemonUp() {
			return fmt.Errorf("没启动起来，看看日志：%s", logPath)
		}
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

func cmdDown() error {
	uid := fmt.Sprint(os.Getuid())
	_ = exec.Command("launchctl", "bootout", "gui/"+uid+"/"+launchLabel).Run()
	if fileExists(plistPath()) {
		if err := os.Remove(plistPath()); err != nil {
			return err
		}
	}
	fmt.Println("已停止，开机不再自动运行。（登录状态和设置还在 ~/.hivelan，下次 hivelan up 不用重新登录）")
	return nil
}

// ---------- 命令行 ----------

func cmdStatus() error {
	s, err := getStatus()
	if err != nil {
		return err
	}
	switch s.Net.State {
	case "running":
		role := map[string]string{"main": "（这台是指挥电脑）", "helper": "（这台是帮手电脑）"}[s.Role]
		fmt.Printf("已登录：%s %s\n\n", s.Net.Account, role)
	case "needs_login":
		fmt.Println("还没登录：运行 hivelan open，在网页上登录。")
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
		}
		if x.Info == nil {
			fmt.Printf("%s %s  %s\n", mark, name, x.Error)
			continue
		}
		i := x.Info
		if !x.Self && i.Role == "main" {
			fmt.Printf("🧭 %s  指挥电脑（只派活、不接活）\n", name)
			continue
		}
		if !x.Self && !i.TrustsYou {
			fmt.Printf("⚪ %s  还不能用：在 %s 上打开 HiveLAN 网页，点「允许」\n", name, name)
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
		trust := ""
		if !x.Self && !x.Trusted {
			trust = "  [它还不能用这台电脑：网页上点「允许」，或运行 hivelan allow " + strings.TrimPrefix(x.Name, hostPrefix) + "]"
		}
		fmt.Printf("%s %s  负载 %d%%  内存 %.0f%%  在干 %d 个活  |  %s%s\n", mark, name,
			int(i.Load1/float64(max(1, i.CPUs))*100), i.MemUsedPct, i.Running, strings.Join(ag, "，"), trust)
	}
	for _, p := range s.Pending {
		fmt.Printf("\n⚠️  %s 想在这台电脑上派活。允许：hivelan allow %s\n", p.Name, strings.TrimPrefix(p.Name, hostPrefix))
	}
	return nil
}

func cmdAllow(args []string) error {
	if len(args) != 1 {
		return errors.New("用法：hivelan allow <电脑名>")
	}
	s, err := getStatus()
	if err != nil {
		return err
	}
	var peers []*PeerView
	for _, x := range s.Computers {
		if !x.Self {
			peers = append(peers, &PeerView{ID: x.ID, Name: x.Name})
		}
	}
	for _, p := range s.Pending {
		peers = append(peers, &PeerView{ID: p.ID, Name: strings.ToLower(p.Name)})
	}
	p, err := findPeerIn(dedupe(peers), args[0])
	if err != nil {
		return err
	}
	c, _ := newLocalClient()
	if err := c.call("POST", "/api/trust", map[string]any{"id": p.ID, "allow": true}, nil); err != nil {
		return err
	}
	fmt.Printf("已允许 %s 来这台电脑派活。撤销：在网页上点「撤销」。\n", strings.TrimPrefix(p.Name, hostPrefix))
	return nil
}

// cmdInit：安装脚本用。--pair 配对码 → 这台是帮手；--repo 安装来源。
func cmdInit(args []string) error {
	fs := flag.NewFlagSet("init", flag.ContinueOnError)
	pair := fs.String("pair", "", "配对码（从指挥电脑的网页上复制）")
	repo := fs.String("repo", "", "安装来源")
	if err := fs.Parse(args); err != nil {
		return err
	}
	cfg, err := loadConfig()
	if err != nil {
		return err
	}
	if *repo != "" {
		cfg.RepoURL = *repo
	}
	if *pair != "" {
		if len(normCode(*pair)) != 8 {
			return errors.New("配对码不对：应该是 8 位，像 ABCD-EFGH")
		}
		if cfg.Role == "main" {
			return errors.New("这台电脑是指挥电脑，不能再当帮手")
		}
		cfg.Role, cfg.PairCode, cfg.MainID = "helper", strings.ToUpper(*pair), ""
	}
	if err := cfg.Save(); err != nil {
		return err
	}
	if *pair != "" {
		fmt.Println("已记下配对码。指挥电脑会自动找到这台电脑。")
	}
	return nil
}

func cmdKnock(args []string) error {
	if len(args) != 1 {
		return errors.New("用法：hivelan knock <电脑名>")
	}
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	var out struct {
		Trusted bool `json:"trusted"`
	}
	if err := c.call("POST", "/api/knock", map[string]any{"id": args[0]}, &out); err != nil {
		return err
	}
	if out.Trusted {
		fmt.Println("它已经允许你派活了。")
	} else {
		fmt.Printf("已发出请求。到 %s 的 HiveLAN 网页上点「允许」即可。\n", args[0])
	}
	return nil
}

func dedupe(ps []*PeerView) []*PeerView {
	seen := map[string]bool{}
	var out []*PeerView
	for _, p := range ps {
		if !seen[p.ID] {
			seen[p.ID] = true
			out = append(out, p)
		}
	}
	return out
}

func cmdDispatch(args []string) error {
	fs := flag.NewFlagSet("dispatch", flag.ExitOnError)
	computer := fs.String("computer", "auto", "auto（另一台最闲的）/ local / 电脑名")
	agent := fs.String("agent", "auto", "codex / claude / auto")
	review := fs.Bool("review", false, "独立评审：对方只读")
	repo := fs.String("repo", "", "先 clone 的 git 地址")
	commit := fs.String("commit", "", "配合 -repo：检出这个版本")
	project := fs.String("project", "", "那台电脑登记过的项目名")
	_ = fs.Parse(args)
	prompt := strings.Join(fs.Args(), " ")
	if prompt == "" {
		return errors.New(`要写清楚做什么：hivelan dispatch "……"`)
	}
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	mode := "task"
	if *review {
		mode = "review"
	}
	var j Job
	req := DispatchRequest{Computer: *computer, JobRequest: JobRequest{Agent: *agent, Prompt: prompt, Mode: mode,
		Repo: *repo, Commit: *commit, Project: *project, RequestID: "cli-" + randHex(8)}}
	if err := c.call("POST", "/api/dispatch", req, &j); err != nil {
		return err
	}
	fmt.Printf("已派给 %s（%s），编号 %s\n查看结果：hivelan job %s %s -wait 30\n", strings.TrimPrefix(j.Computer, hostPrefix), j.Req.Agent, j.ID, j.ComputerID, j.ID)
	return nil
}

func cmdJob(args []string) error {
	fs := flag.NewFlagSet("job", flag.ExitOnError)
	wait := fs.Int("wait", 0, "最多等多少秒（命令行不限）")
	var pos []string
	for len(args) > 0 { // 允许参数和 -wait 混着写
		_ = fs.Parse(args)
		args = fs.Args()
		if len(args) > 0 {
			pos = append(pos, args[0])
			args = args[1:]
		}
	}
	if len(pos) != 2 {
		return errors.New("用法：hivelan job <电脑名> <编号> [-wait 秒]")
	}
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	deadline := time.Now().Add(time.Duration(*wait) * time.Second)
	var j Job
	for {
		if err := c.call("GET", "/api/jobs/"+pos[0]+"/"+pos[1], nil, &j); err != nil {
			return err
		}
		if !j.active() || time.Now().After(deadline) {
			break
		}
		time.Sleep(2 * time.Second)
	}
	fmt.Print(formatJob(j))
	return nil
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
	ok := func(b bool, good, bad string) {
		if b {
			fmt.Println("✅ " + good)
		} else {
			fmt.Println("❌ " + bad)
		}
	}
	info := func(s string) { fmt.Println("ℹ️  " + s) }
	if _, err := loadConfig(); err != nil {
		ok(false, "", err.Error())
		return nil
	}
	s, err := getStatus()
	ok(err == nil, "后台在运行", "后台没在运行 → 运行 hivelan up")
	if err != nil {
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
		ok(false, "", "还没登录 → 运行 hivelan open，在网页上登录")
	case "error":
		ok(false, "", "网络出了问题："+s.Net.Error)
	default:
		ok(false, "", "还在连接 → 等十几秒再运行 hivelan doctor；一直这样的话，检查网络或代理软件")
	}
	if s.Paused {
		info("这台电脑暂停接活中（网页上可以恢复）")
	}
	others := 0
	for _, x := range s.Computers {
		if x.Self {
			for _, a := range x.Info.Agents {
				switch {
				case !a.Installed:
					info("这台电脑没装 " + a.Name + "（装了才能接 " + a.Name + " 的活）")
				case !a.Allowed:
					info("这台电脑没开放 " + a.Name + " 给别的电脑用（设置文件里的 agents）")
				case a.LoggedIn == "no":
					ok(false, "", "本机 "+a.Name+" 没登录 → 先在终端里运行 "+a.Name+" 登录一次")
				case a.LoggedIn == "unknown":
					info("本机 " + a.Name + " 的登录状态查不出来，第一次派活时就知道了")
				default:
					ok(true, "本机 "+a.Name+" 可以接活", "")
				}
			}
			continue
		}
		others++
		short := strings.TrimPrefix(x.Name, hostPrefix)
		if x.Online && x.Info != nil {
			ok(true, fmt.Sprintf("能连上 %s（%d 毫秒）", short, x.LatencyMs), "")
			if !x.Info.TrustsYou {
				info(short + " 还没允许这台电脑派活 → 去 " + short + " 的网页上点「允许」，或在那台运行 hivelan allow " + strings.TrimPrefix(s.Name, hostPrefix))
			}
		} else {
			ok(false, "", fmt.Sprintf("连不上 %s：%s", short, x.Error))
		}
	}
	if s.Net.State == "running" && others == 0 {
		info("还没发现别的电脑：在另一台电脑上安装 HiveLAN，登录同一个账号（" + s.Net.Account + "）")
	}
	for _, p := range s.Pending {
		info(p.Name + " 想来这台电脑派活 → hivelan allow " + strings.TrimPrefix(p.Name, hostPrefix))
	}
	return nil
}
