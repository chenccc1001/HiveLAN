package main

// 高级设置「用 Orca 当操作台」：只在指挥电脑上用 Orca。
// 用户在 Orca 里打开这台电脑的一个项目，对里面的 AI 说话；活照样由 HiveLAN 派给帮手，进度在 HiveLAN 网页「最近的活」看。
// 帮手电脑不用装、不用连 Orca（不多开一套远程权限）。HiveLAN 只做检查，和一件可选的事：建一个专用的空项目文件夹。

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

func orcaBin() string {
	if p := findBin("orca"); p != "" {
		return p
	}
	if p := filepath.Join(homeDir(), ".orca/cli/bin/orca"); fileExists(p) {
		return p
	}
	return ""
}

func orcaAppInstalled() bool {
	return fileExists("/Applications/Orca.app") || fileExists(filepath.Join(homeDir(), "Applications/Orca.app"))
}

func homeDir() string { h, _ := os.UserHomeDir(); return h }

// orcaRun：跑一条本机的 orca 命令，取 JSON 里的 result。去掉可能指向别的电脑的环境变量：只操作这台自己的 Orca。
// 出错时只返回预先写好的中文说明，不转述 orca 的原始输出。
func orcaRun(ctx context.Context, out any, args ...string) error {
	bin := orcaBin()
	if bin == "" {
		return errors.New("这台电脑上没找到 Orca 的命令行")
	}
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, bin, append(args, "--json")...)
	for _, e := range os.Environ() {
		if !strings.HasPrefix(e, "ORCA_ENVIRONMENT=") && !strings.HasPrefix(e, "ORCA_PAIRING_CODE=") {
			cmd.Env = append(cmd.Env, e)
		}
	}
	b, runErr := cmd.Output()
	var env struct {
		OK     bool            `json:"ok"`
		Result json.RawMessage `json:"result"`
	}
	switch {
	case ctx.Err() != nil:
		return errOrcaSlow
	case runErr != nil || json.Unmarshal(b, &env) != nil || !env.OK || len(env.Result) == 0:
		return errors.New("Orca 没有完成这一步：打开 Orca 看看它是不是正常运行")
	}
	if out != nil {
		if err := json.Unmarshal(env.Result, out); err != nil {
			return errors.New("看不懂 Orca 的回答（Orca 版本太新或太旧？）")
		}
	}
	return nil
}

var errOrcaSlow = errors.New("Orca 没有回应（可能还在启动）：等一会儿再看")

type orcaRepo struct {
	Path            string `json:"path"`
	HiddenAt        any    `json:"hiddenAt"`        // 侧边栏里隐藏了的项目不算
	ConnectionID    any    `json:"connectionId"`    // 连到别的电脑上的项目不算（只认在这台电脑上跑的）
	ExecutionHostID any    `json:"executionHostId"` // 同上
}

func blank(v any) bool { s, ok := v.(string); return v == nil || (ok && (s == "" || s == "local")) }

// visibleRepos：侧边栏里看得见的项目。
func visibleRepos(ctx context.Context) ([]orcaRepo, error) {
	var rs struct {
		Repos *[]orcaRepo `json:"repos"`
	}
	if err := orcaRun(ctx, &rs, "repo", "list"); err != nil {
		return nil, err
	}
	if rs.Repos == nil {
		return nil, errors.New("看不懂 Orca 的项目列表")
	}
	var out []orcaRepo
	for _, r := range *rs.Repos {
		if r.HiddenAt != nil || r.Path == "" || !blank(r.ConnectionID) || !blank(r.ExecutionHostID) {
			continue
		}
		if fi, err := os.Stat(r.Path); err != nil || !fi.IsDir() { // 文件夹已经删了的也不算
			continue
		}
		out = append(out, r)
	}
	return out, nil
}

// orcaDir：可选的专用项目文件夹。里面放一个标记文件，HiveLAN 只认带标记的（不会接管用户自己的同名文件夹）。
func orcaDir() string { return filepath.Join(homeDir(), "HiveLAN-指挥") }

const (
	orcaMark     = ".hivelan-orca"
	orcaMarkText = "HiveLAN 建的 Orca 项目文件夹，可以放心删除。\n"
)

// ownMark：标记必须是普通文件、内容也对得上，才算 HiveLAN 自己建的。
func ownMark(dir string) bool {
	fi, err := os.Lstat(filepath.Join(dir, orcaMark))
	if err != nil || !fi.Mode().IsRegular() {
		return false
	}
	b, err := os.ReadFile(filepath.Join(dir, orcaMark))
	return err == nil && string(b) == orcaMarkText
}

// skillFor：每种 AI 自己的说明书位置（Claude Code 读 ~/.claude/skills，Codex 和 Antigravity 读 ~/.agents/skills）。
func skillFor() map[string]bool {
	return map[string]bool{
		"claude": fileExists(filepath.Join(homeDir(), ".claude/skills/hivelan/SKILL.md")),
		"codex":  fileExists(filepath.Join(homeDir(), ".agents/skills/hivelan/SKILL.md")),
	}
}

// orcaView：网页上"跟着做"清单需要的状态。检测失败就如实说"查不出来"，不当作"没有"。
func (d *Daemon) orcaView(ctx context.Context) map[string]any {
	out := map[string]any{"cli": orcaBin() != "", "app": orcaAppInstalled(), "skills": skillFor(), "dir": orcaDir(), "repo": d.repoURL()}
	if orcaBin() == "" {
		return out
	}
	var st struct {
		Runtime struct {
			Reachable bool `json:"reachable"`
		} `json:"runtime"`
	}
	if err := orcaRun(ctx, &st, "status"); err != nil {
		out["running"], out["status_err"] = false, err.Error() // 没打开、还在启动、版本对不上：如实说
		return out
	} else if !st.Runtime.Reachable {
		out["running"] = false
		return out
	}
	out["running"] = true
	rs, err := visibleRepos(ctx)
	if err != nil {
		out["projects_err"] = err.Error()
		return out
	}
	out["projects"] = len(rs)
	for _, r := range rs {
		if filepath.Clean(r.Path) == orcaDir() {
			out["has_dir"] = true
		}
	}
	return out
}

var orcaMu sync.Mutex

// orcaMakeProject：建 ~/HiveLAN-指挥（普通文件夹，不建 git）并加进 Orca。
// 已经有这个名字、却不是 HiveLAN 建的文件夹（或者是链接）：不碰，请用户自己选一个项目。
func orcaMakeProject(ctx context.Context) error {
	orcaMu.Lock()
	defer orcaMu.Unlock()
	dir := orcaDir()
	fi, err := os.Lstat(dir)
	switch {
	case errors.Is(err, os.ErrNotExist):
		// 先在旁边的临时文件夹里准备好（带标记），再一次改名到位：不会留下一个连自己都不认的半成品
		tmp, err := os.MkdirTemp(homeDir(), ".hivelan-orca-*")
		if err != nil {
			return errors.New("建文件夹没成功：" + err.Error())
		}
		readme := "在 Orca 里打开这个项目，对 AI 说：「把这个活放到帮手电脑上做」。\n干活的进度在 HiveLAN 网页的「最近的活」里看。\n"
		if err := os.WriteFile(filepath.Join(tmp, orcaMark), []byte(orcaMarkText), 0o644); err != nil {
			os.RemoveAll(tmp)
			return errors.New("建文件夹没成功：" + err.Error())
		}
		_ = os.WriteFile(filepath.Join(tmp, "说明.txt"), []byte(readme), 0o644)
		_ = os.Chmod(tmp, 0o755)
		if err := os.Rename(tmp, dir); err != nil {
			os.RemoveAll(tmp)
			return errors.New("建文件夹没成功：" + err.Error())
		}
	case err != nil:
		return errors.New("看不了 " + dir + "：" + err.Error())
	case fi.Mode()&os.ModeSymlink != 0 || !fi.IsDir() || !ownMark(dir):
		return errors.New("家目录里已经有一个叫 HiveLAN-指挥 的东西，不是 HiveLAN 建的，没有动它。直接在 Orca 里打开你平时的项目也一样")
	}
	has := func() (bool, error) {
		rs, err := visibleRepos(ctx)
		for _, r := range rs {
			if filepath.Clean(r.Path) == dir {
				return true, nil
			}
		}
		return false, err
	}
	if ok, err := has(); err != nil || ok {
		return err // 查不了就不加（免得加重复）；已经有了就不用加
	}
	if err := orcaRun(ctx, nil, "repo", "add", "--path", dir, "--kind", "folder"); err != nil {
		return err
	}
	if ok, err := has(); err != nil || !ok { // 加完回读一遍，确认侧边栏里真的有了
		return errors.New("Orca 说加好了，但项目列表里没看到 HiveLAN-指挥：打开 Orca 看看左边，是不是被隐藏了")
	}
	return nil
}

func (d *Daemon) orcaRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/orca", func(w http.ResponseWriter, r *http.Request) {
		if d.cfg.snapshot().Role != "main" {
			writeErr(w, 409, "只有指挥电脑需要这个")
			return
		}
		writeJSON(w, 200, d.orcaView(r.Context()))
	})
	mux.HandleFunc("POST /api/orca/project", func(w http.ResponseWriter, r *http.Request) {
		if d.cfg.snapshot().Role != "main" {
			writeErr(w, 409, "只有指挥电脑需要这个")
			return
		}
		if err := orcaMakeProject(r.Context()); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
}
