package main

import (
	"flag"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

var version = "0.1.0-dev"

const usage = `HiveLAN：让你的几台电脑一起干活。

常用：
  hivelan up              启动（开机自动运行），并打开网页
  hivelan down            停止，并取消开机自动运行
  hivelan status          看看有哪些电脑、忙不忙
  hivelan setup-agents    让 Claude Code / Codex 学会"派活到别的电脑"
  hivelan doctor          出问题时运行它，自动检查

其他：
  hivelan dispatch [-computer 名字] [-agent codex|claude] "要做的事"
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
		err = runDaemon(false)
	case "up":
		err = cmdUp()
	case "down":
		err = cmdDown()
	case "status":
		err = cmdStatus()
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

func daemonUp() bool {
	c, err := newLocalClient()
	if err != nil {
		return false
	}
	var s map[string]any
	return c.call("GET", "/api/status", nil, &s) == nil
}

func cmdUp() error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	exe, _ = filepath.EvalSymlinks(exe)
	cfg, err := loadConfig()
	if err != nil {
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
		if err := os.WriteFile(plistPath(), []byte(plist), 0o644); err != nil {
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
	page := fmt.Sprintf("http://127.0.0.1:%d", cfg.WebPort)
	fmt.Println("HiveLAN 在运行（开机会自动运行）。网页：" + page)
	c, _ := newLocalClient()
	var s struct {
		LoggedIn bool   `json:"logged_in"`
		AuthURL  string `json:"auth_url"`
	}
	for i := 0; i < 20; i++ { // 首次启动时登录网址要等几秒才有
		if c.call("GET", "/api/status", nil, &s) == nil && (s.LoggedIn || s.AuthURL != "") {
			break
		}
		time.Sleep(500 * time.Millisecond)
	}
	if !s.LoggedIn && s.AuthURL != "" {
		fmt.Println("\n还没登录。在网页上点「去登录」，或者直接打开这个网址：\n  " + s.AuthURL)
		fmt.Println("（每台电脑都登录同一个账号，它们就会自动认识彼此）")
	}
	_ = exec.Command("open", page).Start()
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
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	var s struct {
		LoggedIn  bool       `json:"logged_in"`
		AuthURL   string     `json:"auth_url"`
		Account   string     `json:"account"`
		Computers []Computer `json:"computers"`
	}
	if err := c.call("GET", "/api/status", nil, &s); err != nil {
		return err
	}
	if !s.LoggedIn {
		fmt.Println("还没登录。打开这个网址登录：", s.AuthURL)
		return nil
	}
	fmt.Printf("已登录：%s\n\n", s.Account)
	for _, x := range s.Computers {
		mark := "🟢"
		if !x.Online {
			mark = "🔴"
		} else if x.Info != nil && x.Info.Running > 0 {
			mark = "🟠"
		}
		name := strings.TrimPrefix(x.Name, hostPrefix)
		if x.Self {
			name += "（这台）"
		}
		if x.Info == nil {
			fmt.Printf("%s %s  %s\n", mark, name, x.Error)
			continue
		}
		i := x.Info
		var ag []string
		for _, a := range i.Agents {
			st := "✓"
			if ok, why := i.usable(a.Name); !ok {
				st = "✗ " + why
			}
			ag = append(ag, a.Name+" "+st)
		}
		fmt.Printf("%s %s  CPU %d%%  内存 %.0f%%  在干 %d 个活  |  %s\n", mark, name,
			int(i.Load1/float64(max(1, i.CPUs))*100), i.MemUsedPct, i.Running, strings.Join(ag, "，"))
	}
	return nil
}

func cmdDispatch(args []string) error {
	fs := flag.NewFlagSet("dispatch", flag.ExitOnError)
	computer := fs.String("computer", "auto", "电脑名，或 auto")
	agent := fs.String("agent", "auto", "codex / claude / auto")
	repo := fs.String("repo", "", "先 clone 的 git 地址")
	dir := fs.String("dir", "", "那台电脑上已有的文件夹")
	_ = fs.Parse(args)
	prompt := strings.Join(fs.Args(), " ")
	if prompt == "" {
		return fmt.Errorf("要写清楚做什么：hivelan dispatch \"……\"")
	}
	c, err := newLocalClient()
	if err != nil {
		return err
	}
	var j Job
	req := DispatchRequest{Computer: *computer, JobRequest: JobRequest{Agent: *agent, Prompt: prompt, Repo: *repo, Dir: *dir}}
	if err := c.call("POST", "/api/dispatch", req, &j); err != nil {
		return err
	}
	fmt.Printf("已派给 %s（%s），编号 %s\n查看结果：hivelan job %s %s -wait 600\n", j.Computer, j.Req.Agent, j.ID, j.Computer, j.ID)
	return nil
}

func cmdJob(args []string) error {
	fs := flag.NewFlagSet("job", flag.ExitOnError)
	wait := fs.Int("wait", 0, "最多等多少秒")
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
		return fmt.Errorf("用法：hivelan job <电脑名> <编号> [-wait 秒]")
	}
	raw, _ := mcpCall("hivelan_job", []byte(fmt.Sprintf(`{"computer":%q,"id":%q,"wait_seconds":%d}`, pos[0], pos[1], *wait)))
	fmt.Print(raw)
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
	cfg, err := loadConfig()
	if err != nil {
		ok(false, "", "设置文件读不了："+err.Error())
		return nil
	}
	up := daemonUp()
	ok(up, "后台在运行", "后台没在运行 → 运行 hivelan up")
	if !up {
		return nil
	}
	c, _ := newLocalClient()
	var s struct {
		LoggedIn  bool       `json:"logged_in"`
		AuthURL   string     `json:"auth_url"`
		Account   string     `json:"account"`
		Computers []Computer `json:"computers"`
	}
	if err := c.call("GET", "/api/status", nil, &s); err != nil {
		ok(false, "", err.Error())
		return nil
	}
	ok(s.LoggedIn, "已登录："+s.Account, "还没登录 → 打开 "+s.AuthURL)
	if !s.LoggedIn {
		return nil
	}
	others := 0
	for _, x := range s.Computers {
		if x.Self {
			for _, a := range x.Info.Agents {
				if !a.Installed {
					fmt.Printf("ℹ️  这台电脑没装 %s（装了才能接 %s 的活）\n", a.Name, a.Name)
					continue
				}
				_, why := x.Info.usable(a.Name)
				ok(why == "" || strings.Contains(why, "正忙"), "本机 "+a.Name+" 可以接活", "本机 "+a.Name+"："+why)
			}
			continue
		}
		others++
		if x.Online && x.Info != nil {
			ok(true, fmt.Sprintf("能连上 %s（%d 毫秒）", strings.TrimPrefix(x.Name, hostPrefix), x.LatencyMs), "")
		} else {
			ok(false, "", fmt.Sprintf("连不上 %s：%s → 那台电脑开机了吗？运行了 hivelan up 吗？", strings.TrimPrefix(x.Name, hostPrefix), x.Error))
		}
	}
	if others == 0 {
		fmt.Println("ℹ️  还没发现别的电脑：在另一台电脑上安装 HiveLAN，登录同一个账号（" + s.Account + "）")
	}
	for _, k := range []string{"HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"} {
		if v := os.Getenv(k); v != "" {
			u, _ := url.Parse(v)
			host := v
			if u != nil {
				host = u.Host
			}
			fmt.Printf("ℹ️  设置了代理 %s=%s：一般没影响；如果登录或连接异常，试试关掉代理软件的\"虚拟网卡/增强模式\"\n", k, host)
		}
	}
	resp, err := http.Get(fmt.Sprintf("http://127.0.0.1:%d/", cfg.WebPort))
	if err == nil {
		resp.Body.Close()
	}
	ok(err == nil, fmt.Sprintf("网页正常：http://127.0.0.1:%d", cfg.WebPort), "网页打不开")
	return nil
}
