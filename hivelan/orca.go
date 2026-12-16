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
	b, _ := cmd.Output()
	var env struct {
		OK     bool            `json:"ok"`
		Result json.RawMessage `json:"result"`
	}
	if json.Unmarshal(b, &env) != nil || !env.OK {
		if ctx.Err() != nil {
			return errors.New("Orca 没有回应：先打开 Orca 再试")
		}
		return errors.New("Orca 没有完成这一步：打开 Orca 看看它是不是正常运行")
	}
	if out != nil {
		return json.Unmarshal(env.Result, out)
	}
	return nil
}

type orcaRepo struct {
	Path string `json:"path"`
}

// orcaDir：可选的专用项目文件夹。里面放一个标记文件，HiveLAN 只认带标记的（不会接管用户自己的同名文件夹）。
func orcaDir() string { return filepath.Join(homeDir(), "HiveLAN-指挥") }

const orcaMark = ".hivelan-orca"

func skillInstalled() bool {
	for _, p := range []string{".claude/skills/hivelan/SKILL.md", ".agents/skills/hivelan/SKILL.md"} {
		if fileExists(filepath.Join(homeDir(), p)) {
			return true
		}
	}
	return false
}

// orcaView：网页上"跟着做"清单需要的状态。检测失败就如实说"查不出来"，不当作"没有"。
func (d *Daemon) orcaView(ctx context.Context) map[string]any {
	out := map[string]any{"cli": orcaBin() != "", "app": orcaAppInstalled(), "skill": skillInstalled(), "dir": orcaDir()}
	if orcaBin() == "" {
		return out
	}
	var st struct {
		Runtime struct {
			Reachable bool `json:"reachable"`
		} `json:"runtime"`
	}
	if err := orcaRun(ctx, &st, "status"); err != nil || !st.Runtime.Reachable {
		out["running"] = false
		return out
	}
	out["running"] = true
	var rs struct {
		Repos []orcaRepo `json:"repos"`
	}
	if err := orcaRun(ctx, &rs, "repo", "list"); err != nil {
		out["projects_err"] = err.Error()
		return out
	}
	out["projects"] = len(rs.Repos)
	for _, r := range rs.Repos {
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
		if err := os.Mkdir(dir, 0o755); err != nil {
			return errors.New("建文件夹没成功：" + err.Error())
		}
		if err := os.WriteFile(filepath.Join(dir, orcaMark), []byte("HiveLAN 建的 Orca 项目文件夹，可以放心删除。\n"), 0o644); err != nil {
			return errors.New("建文件夹没成功：" + err.Error())
		}
		readme := "在 Orca 里打开这个项目，对 AI 说：「把这个活放到帮手电脑上做」。\n干活的进度在 HiveLAN 网页的「最近的活」里看。\n"
		_ = os.WriteFile(filepath.Join(dir, "说明.txt"), []byte(readme), 0o644)
	case err != nil:
		return errors.New("看不了 " + dir + "：" + err.Error())
	case fi.Mode()&os.ModeSymlink != 0 || !fi.IsDir() || !fileExists(filepath.Join(dir, orcaMark)):
		return errors.New("家目录里已经有一个叫 HiveLAN-指挥 的东西，不是 HiveLAN 建的，没有动它。直接在 Orca 里打开你平时的项目也一样")
	}
	var rs struct {
		Repos []orcaRepo `json:"repos"`
	}
	if err := orcaRun(ctx, &rs, "repo", "list"); err != nil {
		return err
	}
	for _, r := range rs.Repos {
		if filepath.Clean(r.Path) == dir {
			return nil
		}
	}
	return orcaRun(ctx, nil, "repo", "add", "--path", dir, "--kind", "folder")
}

func (d *Daemon) orcaRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/orca", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, d.orcaView(r.Context()))
	})
	mux.HandleFunc("POST /api/orca/project", func(w http.ResponseWriter, r *http.Request) {
		if err := orcaMakeProject(r.Context()); err != nil {
			writeErr(w, 409, err.Error())
			return
		}
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
}
