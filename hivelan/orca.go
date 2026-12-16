package main

// 高级设置「用 Orca 当操作台」：在指挥电脑的 Orca 里看见每台电脑的 AI。
// HiveLAN 只帮着检查和做能自动做的事：查 Orca 装没装、哪台帮手已经连进 Orca、给每台电脑建一个项目（每台一个 main）。
// 派活仍然走 HiveLAN；Orca 只是一个能同时看所有电脑的窗口。
// 配对用的访问链接相当于密码：只传给本机的 orca 命令，不写日志、不存盘。

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

func orcaBin() string {
	if p := findBin("orca"); p != "" {
		return p
	}
	home, _ := os.UserHomeDir()
	if p := filepath.Join(home, ".orca/cli/bin/orca"); fileExists(p) {
		return p
	}
	return ""
}

// orcaRun：跑一条 orca 命令，取 JSON 里的 result。
func orcaRun(ctx context.Context, timeout time.Duration, out any, args ...string) error {
	bin := orcaBin()
	if bin == "" {
		return errors.New("这台电脑上没找到 Orca")
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, append(args, "--json")...)
	b, err := cmd.Output()
	var env struct {
		OK     bool            `json:"ok"`
		Result json.RawMessage `json:"result"`
		Error  any             `json:"error"`
	}
	if json.Unmarshal(b, &env) != nil {
		if ctx.Err() != nil {
			return errors.New("Orca 没有回应（打开 Orca 再试）")
		}
		if err != nil {
			return errors.New("Orca 命令没成功：" + shortErr(err))
		}
		return errors.New("看不懂 Orca 的回答")
	}
	if !env.OK {
		msg := "Orca 说没成功"
		if m, ok := env.Error.(map[string]any); ok && m["message"] != nil {
			msg += "：" + truncate(strings.TrimSpace(toStr(m["message"])), 200)
		}
		return errors.New(msg)
	}
	if out != nil {
		return json.Unmarshal(env.Result, out)
	}
	return nil
}

func toStr(v any) string { b, _ := json.Marshal(v); return strings.Trim(string(b), `"`) }

type orcaRepo struct {
	Path string `json:"path"`
}

func orcaRepos(ctx context.Context, env string) ([]orcaRepo, error) {
	var r struct {
		Repos []orcaRepo `json:"repos"`
	}
	args := []string{"repo", "list"}
	if env != "" {
		args = append(args, "--environment", env)
	}
	err := orcaRun(ctx, 12*time.Second, &r, args...)
	return r.Repos, err
}

// orcaFolderName：每台电脑的项目文件夹名（在 Orca 侧栏里一眼看出是哪台）。
var notNameRe = regexp.MustCompile(`[^A-Za-z0-9_-]+`)

func orcaFolderName(machine string) string {
	n := strings.Trim(notNameRe.ReplaceAllString(strings.TrimPrefix(machine, hostPrefix), "-"), "-")
	if n == "" {
		n = "this"
	}
	return "HiveLAN-" + truncate(n, 40)
}

// makeOrcaFolder：在这台电脑上建好项目文件夹（一个只有一次空提交的 git 仓库，分支叫 main）。已经有了就直接用。
func makeOrcaFolder(machine string) (string, error) {
	home, _ := os.UserHomeDir()
	dir := filepath.Join(home, orcaFolderName(machine))
	if fileExists(filepath.Join(dir, ".git")) {
		return dir, nil
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	git := findBin("git")
	if git == "" {
		return "", errors.New("这台电脑上没有 git（Orca 的项目需要它）")
	}
	mail := "hivelan" + "@" + "localhost"
	for _, a := range [][]string{{"init", "-q", "-b", "main"}, {"-c", "user.name=HiveLAN", "-c", "user.email=" + mail, "commit", "-q", "--allow-empty", "-m", "HiveLAN 项目"}} {
		cmd := exec.Command(git, a...)
		cmd.Dir = dir
		if b, err := cmd.CombinedOutput(); err != nil {
			return "", errors.New("建项目文件夹没成功：" + truncate(strings.TrimSpace(string(b)), 200))
		}
	}
	return dir, nil
}

type orcaHelper struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Online  bool   `json:"online"`
	Env     string `json:"env,omitempty"` // 它在 Orca 里的名字
	Linked  bool   `json:"linked"`        // Orca 里已经有这台
	Reach   bool   `json:"reach"`         // 而且现在连得上
	Project bool   `json:"project"`       // 它上面的项目已经加进 Orca
	Err     string `json:"err,omitempty"`
}

// orcaView：网页上"跟着做"清单需要的全部状态。
func (d *Daemon) orcaView(ctx context.Context) map[string]any {
	out := map[string]any{"installed": orcaBin() != ""}
	if orcaBin() == "" {
		return out
	}
	var st struct {
		Runtime struct {
			Reachable bool `json:"reachable"`
		} `json:"runtime"`
	}
	running := orcaRun(ctx, 8*time.Second, &st, "status") == nil && st.Runtime.Reachable
	out["running"] = running
	if !running {
		return out
	}
	myDir := filepath.Join(homeDir(), orcaFolderName(d.cfg.Name))
	if rs, err := orcaRepos(ctx, ""); err == nil {
		out["local_project"] = hasRepo(rs, myDir)
	}
	out["local_name"] = orcaFolderName(d.cfg.Name)
	var envs struct {
		Environments []struct {
			Name string `json:"name"`
		} `json:"environments"`
	}
	_ = orcaRun(ctx, 8*time.Second, &envs, "environment", "list")
	st2 := d.cfg.snapshot()
	var hs []orcaHelper
	used := map[string]bool{}
	for _, h := range st2.Helpers {
		v := orcaHelper{ID: h.ID, Name: h.Name}
		if p, err := d.node.PeerByID(h.ID); err == nil {
			v.Online, v.Name = p.Online, peerName(p)
		}
		want := v.Name
		if n := st2.OrcaNames[h.ID]; n != "" {
			want = n // 用户说过它在 Orca 里叫什么
		}
		for _, e := range envs.Environments {
			if strings.EqualFold(e.Name, want) {
				v.Linked, v.Env = true, e.Name
				used[e.Name] = true
			}
		}
		if v.Linked {
			if rs, err := orcaRepos(ctx, v.Env); err == nil {
				v.Reach = true
				for _, r := range rs {
					if strings.HasPrefix(filepath.Base(r.Path), "HiveLAN-") {
						v.Project = true
					}
				}
			} else {
				v.Err = err.Error()
			}
		}
		hs = append(hs, v)
	}
	out["helpers"] = hs
	var free []string // Orca 里已经连上、但还没对上号的电脑（用户以前自己连的）
	for _, e := range envs.Environments {
		if !used[e.Name] {
			free = append(free, e.Name)
		}
	}
	out["unmatched"] = free
	return out
}

func homeDir() string { h, _ := os.UserHomeDir(); return h }

func hasRepo(rs []orcaRepo, dir string) bool {
	for _, r := range rs {
		if filepath.Clean(r.Path) == filepath.Clean(dir) {
			return true
		}
	}
	return false
}

var orcaLinkRe = regexp.MustCompile(`^orca://pair\?[A-Za-z0-9._~%=&+/:-]{8,}$`)

// orcaLink：把帮手的访问链接交给本机 Orca 保存（名字用帮手的电脑名，这样 HiveLAN 认得出是哪台）。
func (d *Daemon) orcaLink(ctx context.Context, helperID, link string) error {
	link = strings.TrimSpace(link)
	if len(link) > 4000 {
		link = ""
	}
	if !orcaLinkRe.MatchString(link) {
		return errors.New("这不像 Orca 的访问链接：应该是 orca://pair? 开头的一整串。在那台电脑的 Orca 里点「复制」再粘贴")
	}
	name := ""
	for _, h := range d.cfg.snapshot().Helpers {
		if h.ID == helperID {
			name = h.Name
			if p, err := d.node.PeerByID(h.ID); err == nil {
				name = peerName(p)
			}
		}
	}
	if name == "" {
		return errors.New("那台电脑不在你的帮手名单里")
	}
	return orcaRun(ctx, 30*time.Second, nil, "environment", "add", "--name", name, "--pairing-code", link)
}

// orcaProjects：给这台和每台已经连进 Orca 的帮手各建一个项目。返回还没做成的原因（做成的不提）。
func (d *Daemon) orcaProjects(ctx context.Context) []string {
	var probs []string
	dir, err := makeOrcaFolder(d.cfg.Name)
	if err != nil {
		probs = append(probs, "这台："+err.Error())
	} else if rs, err := orcaRepos(ctx, ""); err != nil || !hasRepo(rs, dir) {
		if err := orcaRun(ctx, 20*time.Second, nil, "repo", "add", "--path", dir, "--kind", "git"); err != nil {
			probs = append(probs, "这台："+err.Error())
		}
	}
	v := d.orcaView(ctx)
	hs, _ := v["helpers"].([]orcaHelper)
	for _, h := range hs {
		if !h.Linked || h.Project {
			continue
		}
		p, err := d.node.PeerByID(h.ID)
		if err != nil || !p.Online {
			probs = append(probs, h.Name+"：现在不在线")
			continue
		}
		var r struct {
			Dir string `json:"dir"`
		}
		if err := d.peerPost(ctx, p, "/peer/orca-folder", map[string]string{}, &r, 20*time.Second); err != nil {
			probs = append(probs, h.Name+"："+err.Error())
			continue
		}
		if err := orcaRun(ctx, 20*time.Second, nil, "repo", "add", "--environment", h.Env, "--path", r.Dir, "--kind", "git"); err != nil {
			probs = append(probs, h.Name+"："+err.Error())
		}
	}
	return probs
}

// peerOrcaFolder（帮手）：指挥电脑请这台建好自己的 Orca 项目文件夹（固定在家目录下，名字由这台自己决定）。
func (d *Daemon) peerOrcaFolder(w http.ResponseWriter, r *http.Request) {
	_, _ = io.Copy(io.Discard, io.LimitReader(r.Body, 1024))
	if !d.cfg.isMainOf(callerOf(r).ID) {
		writeErr(w, 403, "只有指挥电脑能做这件事")
		return
	}
	dir, err := makeOrcaFolder(d.cfg.Name)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]string{"dir": dir})
}

func (d *Daemon) orcaRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/orca", func(w http.ResponseWriter, r *http.Request) {
		if d.cfg.snapshot().Role != "main" {
			writeErr(w, 409, "只有指挥电脑需要这个")
			return
		}
		writeJSON(w, 200, d.orcaView(r.Context()))
	})
	mux.HandleFunc("POST /api/orca/link", func(w http.ResponseWriter, r *http.Request) {
		var q struct {
			ID   string `json:"id"`
			Link string `json:"link"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 8192)).Decode(&q) != nil {
			writeErr(w, 400, "请求格式不对")
			return
		}
		if err := d.orcaLink(r.Context(), q.ID, q.Link); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("POST /api/orca/name", func(w http.ResponseWriter, r *http.Request) { // "这台在 Orca 里叫 …"
		var q struct {
			ID  string `json:"id"`
			Env string `json:"env"`
		}
		if json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&q) != nil || len(q.Env) > 100 {
			writeErr(w, 400, "请求格式不对")
			return
		}
		err := d.cfg.update(func(c *ConfigData) error {
			if !inList(c.Helpers, q.ID) {
				return errors.New("那台电脑不在你的帮手名单里")
			}
			if c.OrcaNames == nil {
				c.OrcaNames = map[string]string{}
			}
			c.OrcaNames[q.ID] = q.Env
			return nil
		})
		if err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("POST /api/orca/projects", func(w http.ResponseWriter, r *http.Request) {
		if d.cfg.snapshot().Role != "main" {
			writeErr(w, 409, "只有指挥电脑需要这个")
			return
		}
		probs := d.orcaProjects(r.Context())
		writeJSON(w, 200, map[string]any{"ok": len(probs) == 0, "problems": probs})
	})
}
