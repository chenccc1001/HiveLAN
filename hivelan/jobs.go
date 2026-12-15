package main

// 接活：用本机的 Codex / Claude 干别的电脑派来的活。每个活一个文件夹，记录和日志都存本机。

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

type JobRequest struct {
	Agent  string `json:"agent"`            // codex / claude
	Prompt string `json:"prompt"`           // 要干的活
	Repo   string `json:"repo,omitempty"`   // 可选：先 git clone 这个仓库
	Dir    string `json:"dir,omitempty"`    // 可选：在这台电脑上已有的文件夹里干
	From   string `json:"from,omitempty"`   // 谁派的（由接收方填写）
}

type Job struct {
	ID       string     `json:"id"`
	Computer string     `json:"computer"`
	Req      JobRequest `json:"request"`
	Status   string     `json:"status"` // queued / running / done / failed / canceled
	WorkDir  string     `json:"work_dir"`
	Created  time.Time  `json:"created"`
	Started  *time.Time `json:"started,omitempty"`
	Finished *time.Time `json:"finished,omitempty"`
	ExitCode int        `json:"exit_code"`
	Error    string     `json:"error,omitempty"`
	Result   string     `json:"result,omitempty"`   // agent 最后的回复
	Changes  string     `json:"changes,omitempty"`  // git diff --stat
	LogTail  string     `json:"log_tail,omitempty"` // 日志最后几十行（查询时填）
}

type JobRunner struct {
	cfg    *Config
	mu     sync.Mutex
	jobs   map[string]*Job
	cancel map[string]context.CancelFunc
	slots  chan struct{}
}

func NewJobRunner(cfg *Config) *JobRunner {
	r := &JobRunner{cfg: cfg, jobs: map[string]*Job{}, cancel: map[string]context.CancelFunc{}, slots: make(chan struct{}, cfg.MaxJobs)}
	r.load()
	return r
}

func (r *JobRunner) jobFile(id string) string { return filepath.Join(stateDir(), "jobs", id+".json") }

func (r *JobRunner) load() {
	files, _ := filepath.Glob(filepath.Join(stateDir(), "jobs", "*.json"))
	for _, f := range files {
		b, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		var j Job
		if json.Unmarshal(b, &j) == nil && j.ID != "" {
			if j.Status == "running" || j.Status == "queued" {
				j.Status, j.Error = "failed", "hivelan 重启，这个活被中断了"
			}
			r.jobs[j.ID] = &j
		}
	}
}

func (r *JobRunner) save(j *Job) {
	_ = os.MkdirAll(filepath.Join(stateDir(), "jobs"), 0o700)
	b, _ := json.MarshalIndent(j, "", "  ")
	_ = os.WriteFile(r.jobFile(j.ID), b, 0o600)
}

func (r *JobRunner) Running() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	n := 0
	for _, j := range r.jobs {
		if j.Status == "running" || j.Status == "queued" {
			n++
		}
	}
	return n
}

var repoRe = regexp.MustCompile(`^(https://|git@|ssh://)[A-Za-z0-9._~:/@+-]+$`)

func newID() string {
	b := make([]byte, 4)
	_, _ = rand.Read(b)
	return time.Now().Format("0102-150405-") + hex.EncodeToString(b)
}

func (r *JobRunner) Submit(req JobRequest, info Info) (*Job, error) {
	req.Agent = strings.ToLower(strings.TrimSpace(req.Agent))
	if strings.TrimSpace(req.Prompt) == "" {
		return nil, errors.New("prompt 不能为空")
	}
	if ok, why := info.usable(req.Agent); !ok {
		return nil, errors.New(why)
	}
	if req.Repo != "" && !repoRe.MatchString(req.Repo) {
		return nil, errors.New("repo 只能是 https:// 或 git@ 开头的 git 地址")
	}
	id := newID()
	work := filepath.Join(r.cfg.WorkDir, id)
	if req.Dir != "" {
		d := req.Dir
		if strings.HasPrefix(d, "~/") {
			home, _ := os.UserHomeDir()
			d = filepath.Join(home, d[2:])
		}
		st, err := os.Stat(d)
		if err != nil || !st.IsDir() {
			return nil, fmt.Errorf("这台电脑上没有文件夹 %s", req.Dir)
		}
		work = d
	}
	j := &Job{ID: id, Computer: hostPrefix + r.cfg.Name, Req: req, Status: "queued", WorkDir: work, Created: time.Now(), ExitCode: -1}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(r.cfg.JobMins)*time.Minute)
	r.mu.Lock()
	r.jobs[id] = j
	r.cancel[id] = cancel
	r.mu.Unlock()
	r.save(j)
	go r.run(ctx, j)
	return j, nil
}

func (r *JobRunner) Cancel(id string) bool {
	r.mu.Lock()
	c, ok := r.cancel[id]
	r.mu.Unlock()
	if ok {
		c()
	}
	return ok
}

func (r *JobRunner) update(j *Job, f func()) {
	r.mu.Lock()
	f()
	c := *j
	r.mu.Unlock()
	r.save(&c)
}

func (r *JobRunner) run(ctx context.Context, j *Job) {
	defer func() {
		r.mu.Lock()
		if c := r.cancel[j.ID]; c != nil {
			c()
		}
		delete(r.cancel, j.ID)
		r.mu.Unlock()
	}()
	select {
	case r.slots <- struct{}{}:
	case <-ctx.Done():
		r.update(j, func() { j.Status, j.Error = "canceled", "排队时被取消或超时" })
		return
	}
	defer func() { <-r.slots }()

	now := time.Now()
	r.update(j, func() { j.Status, j.Started = "running", &now })
	logDir := filepath.Join(stateDir(), "jobs")
	logPath := filepath.Join(logDir, j.ID+".log")
	logf, err := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		r.finish(j, -1, "写日志失败："+err.Error())
		return
	}
	defer logf.Close()
	fmt.Fprintf(logf, "== %s 收到来自 %s 的活，用 %s\n", time.Now().Format(time.RFC3339), j.Req.From, j.Req.Agent)

	if j.Req.Dir == "" {
		if err := os.MkdirAll(j.WorkDir, 0o700); err != nil {
			r.finish(j, -1, "建工作文件夹失败："+err.Error())
			return
		}
		if j.Req.Repo != "" {
			cmd := exec.CommandContext(ctx, "git", "clone", "--depth", "50", "--", j.Req.Repo, ".")
			cmd.Dir, cmd.Env, cmd.Stdout, cmd.Stderr = j.WorkDir, agentEnv(), logf, logf
			if err := cmd.Run(); err != nil {
				r.finish(j, -1, "git clone 失败（这台电脑能访问这个仓库吗？）")
				return
			}
		}
	}

	lastMsg := filepath.Join(logDir, j.ID+".last.txt")
	var cmd *exec.Cmd
	switch j.Req.Agent {
	case "codex":
		cmd = exec.CommandContext(ctx, findBin("codex"), "exec", "-s", "workspace-write", "--skip-git-repo-check",
			"-C", j.WorkDir, "-o", lastMsg, j.Req.Prompt)
	case "claude":
		cmd = exec.CommandContext(ctx, findBin("claude"), "-p", "--permission-mode", "acceptEdits", j.Req.Prompt)
	default:
		r.finish(j, -1, "不认识的 agent："+j.Req.Agent)
		return
	}
	var out strings.Builder
	cmd.Dir, cmd.Env = j.WorkDir, agentEnv()
	cmd.Stdin = nil
	cmd.Stdout = io.MultiWriter(logf, &limitWriter{w: &out, n: 200 << 10})
	cmd.Stderr = logf
	cmd.WaitDelay = 10 * time.Second
	err = cmd.Run()
	code := 0
	if err != nil {
		code = -1
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			code = ee.ExitCode()
		}
	}
	result := strings.TrimSpace(out.String())
	if b, e := os.ReadFile(lastMsg); e == nil && len(strings.TrimSpace(string(b))) > 0 {
		result = strings.TrimSpace(string(b))
	}
	if len(result) > 20000 {
		result = result[len(result)-20000:]
	}
	changes := ""
	if fileExists(filepath.Join(j.WorkDir, ".git")) {
		c := exec.Command("git", "-C", j.WorkDir, "status", "--short")
		if b, e := c.Output(); e == nil {
			changes = strings.TrimSpace(string(b))
			if len(changes) > 4000 {
				changes = changes[:4000] + "\n…"
			}
		}
	}
	msg := ""
	switch {
	case ctx.Err() == context.DeadlineExceeded:
		msg = fmt.Sprintf("超过 %d 分钟，已停止", r.cfg.JobMins)
	case ctx.Err() == context.Canceled:
		msg = "被取消"
	case err != nil:
		msg = "agent 出错退出（看日志）"
	}
	r.update(j, func() { j.Result, j.Changes = result, changes })
	r.finish(j, code, msg)
}

func (r *JobRunner) finish(j *Job, code int, errMsg string) {
	now := time.Now()
	r.update(j, func() {
		j.Finished, j.ExitCode, j.Error = &now, code, errMsg
		switch {
		case errMsg == "被取消":
			j.Status = "canceled"
		case errMsg != "":
			j.Status = "failed"
		default:
			j.Status = "done"
		}
	})
}

func (r *JobRunner) Get(id string, withLog bool) *Job {
	r.mu.Lock()
	j, ok := r.jobs[id]
	var c Job
	if ok {
		c = *j
	}
	r.mu.Unlock()
	if !ok {
		return nil
	}
	if withLog {
		c.LogTail = tailFile(filepath.Join(stateDir(), "jobs", id+".log"), 60)
	}
	return &c
}

func (r *JobRunner) List(limit int) []*Job {
	r.mu.Lock()
	out := make([]*Job, 0, len(r.jobs))
	for _, j := range r.jobs {
		c := *j
		c.Result = truncate(c.Result, 300)
		out = append(out, &c)
	}
	r.mu.Unlock()
	sort.Slice(out, func(i, k int) bool { return out[i].Created.After(out[k].Created) })
	if len(out) > limit {
		out = out[:limit]
	}
	return out
}

func tailFile(p string, lines int) string {
	b, err := os.ReadFile(p)
	if err != nil {
		return ""
	}
	if len(b) > 64<<10 {
		b = b[len(b)-64<<10:]
	}
	ls := strings.Split(strings.TrimRight(string(b), "\n"), "\n")
	if len(ls) > lines {
		ls = ls[len(ls)-lines:]
	}
	return strings.Join(ls, "\n")
}

func truncate(s string, n int) string {
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	return string(r[:n]) + "…"
}

type limitWriter struct {
	w io.Writer
	n int
}

func (l *limitWriter) Write(p []byte) (int, error) {
	if l.n > 0 {
		k := len(p)
		if k > l.n {
			k = l.n
		}
		_, _ = l.w.Write(p[:k])
		l.n -= k
	}
	return len(p), nil
}
