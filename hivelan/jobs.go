package main

// 接活：用本机的 Codex / Claude 干别的电脑派来的活。每个活一个文件夹，记录和日志存在 ~/.hivelan/jobs/。

import (
	"context"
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
	"syscall"
	"time"
)

type JobRequest struct {
	Agent     string `json:"agent"`                // codex / claude
	Prompt    string `json:"prompt"`               // 要干的活（独立评审时是"原始问题和材料"）
	Mode      string `json:"mode,omitempty"`       // task（默认）/ review：独立评审，只读、不带派活方的结论
	Repo      string `json:"repo,omitempty"`       // 可选：先 git clone 这个仓库
	Commit    string `json:"commit,omitempty"`     // 可选：配合 repo，检出这个版本
	Project   string `json:"project,omitempty"`    // 可选：在接活电脑登记过的项目里干
	RequestID string `json:"request_id,omitempty"` // 可选：派活方生成；重复提交同一个编号不会重复干
}

type Job struct {
	ID       string     `json:"id"`
	Computer string     `json:"computer"`
	Req      JobRequest `json:"request"`
	FromID   string     `json:"from_id"`   // 派活电脑的稳定编号（已核验）
	FromName string     `json:"from_name"` // 派活电脑的名字（显示用）
	Status   string     `json:"status"`    // queued / running / canceling / done / failed / canceled
	WorkDir  string     `json:"work_dir"`
	WorkKind string     `json:"work_kind"`      // new / repo / project
	Head     string     `json:"head,omitempty"` // 实际干活时的代码版本
	Created  time.Time  `json:"created"`
	Started  *time.Time `json:"started,omitempty"`
	Finished *time.Time `json:"finished,omitempty"`
	ExitCode int        `json:"exit_code"`
	Error    string     `json:"error,omitempty"`
	Result   string     `json:"result,omitempty"`   // agent 最后的回复
	Changes  string     `json:"changes,omitempty"`  // git status --short
	LogTail  string     `json:"log_tail,omitempty"` // 日志最后几十行（查单个活时才填）
}

func (j *Job) active() bool {
	return j.Status == "queued" || j.Status == "running" || j.Status == "canceling"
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

func jobsDir() string { return filepath.Join(stateDir(), "jobs") }

func (r *JobRunner) load() {
	files, _ := filepath.Glob(filepath.Join(jobsDir(), "*.json"))
	for _, f := range files {
		b, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		var j Job
		if json.Unmarshal(b, &j) == nil && j.ID != "" {
			if j.active() {
				j.Status, j.Error = "failed", "HiveLAN 重启了，这个活被中断"
				_ = r.saveCopy(j)
			}
			r.jobs[j.ID] = &j
		}
	}
}

func (r *JobRunner) saveCopy(j Job) error {
	b, _ := json.MarshalIndent(j, "", "  ")
	return writeFileAtomic(filepath.Join(jobsDir(), j.ID+".json"), b, 0o600)
}

// update 在锁里改，再把快照写盘。
func (r *JobRunner) update(j *Job, f func()) {
	r.mu.Lock()
	f()
	c := *j
	r.mu.Unlock()
	_ = r.saveCopy(c)
}

func (r *JobRunner) Running() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	n := 0
	for _, j := range r.jobs {
		if j.active() {
			n++
		}
	}
	return n
}

var (
	repoRe    = regexp.MustCompile(`^(https://|git@|ssh://)[A-Za-z0-9._~:/@+-]+$`)
	commitRe  = regexp.MustCompile(`^[0-9a-fA-F]{7,40}$`)
	reqIDRe   = regexp.MustCompile(`^[A-Za-z0-9._-]{1,64}$`)
	projectRe = regexp.MustCompile(`^[A-Za-z0-9._\-\p{Han}]{1,40}$`)
)

func newJobID() string { return time.Now().Format("0102-150405-") + randHex(4) }

// validate 只检查请求本身，不看本机状态（方便测试）。
func validate(req *JobRequest) error {
	req.Agent = strings.ToLower(strings.TrimSpace(req.Agent))
	req.Mode = strings.ToLower(strings.TrimSpace(req.Mode))
	if req.Mode == "" {
		req.Mode = "task"
	}
	switch {
	case strings.TrimSpace(req.Prompt) == "":
		return errors.New("要写清楚做什么（prompt 不能为空）")
	case len(req.Prompt) > 100_000:
		return errors.New("任务说明太长（超过 10 万字）")
	case req.Mode != "task" && req.Mode != "review":
		return errors.New("mode 只能是 task 或 review")
	case req.Agent != "codex" && req.Agent != "claude":
		return errors.New("agent 只能是 codex 或 claude")
	case req.Repo != "" && req.Project != "":
		return errors.New("repo 和 project 只能二选一")
	case req.Repo != "" && !repoRe.MatchString(req.Repo):
		return errors.New("repo 只能是 https:// 或 git@ 开头的 git 地址")
	case req.Commit != "" && req.Repo == "":
		return errors.New("指定 commit 时必须同时给 repo")
	case req.Commit != "" && !commitRe.MatchString(req.Commit):
		return errors.New("commit 应该是 7～40 位的版本号")
	case req.RequestID != "" && !reqIDRe.MatchString(req.RequestID):
		return errors.New("request_id 只能用字母、数字和 ._-，最长 64")
	case req.Project != "" && !projectRe.MatchString(req.Project):
		return errors.New("项目名不对")
	}
	return nil
}

// Submit 接一个活。返回的是快照，后台修改不会影响它。
func (r *JobRunner) Submit(req JobRequest, from Caller, info Info) (Job, error) {
	if err := validate(&req); err != nil {
		return Job{}, err
	}
	// 同一台电脑重复提交同一个 request_id：直接返回原来的活
	if req.RequestID != "" {
		r.mu.Lock()
		for _, j := range r.jobs {
			if j.FromID == from.ID && j.Req.RequestID == req.RequestID {
				c := *j
				r.mu.Unlock()
				return c, nil
			}
		}
		r.mu.Unlock()
	}
	if ok, why := info.usable(req.Agent); !ok {
		return Job{}, errors.New(why)
	}
	id := newJobID()
	j := &Job{ID: id, Computer: info.Name, Req: req, FromID: from.ID, FromName: from.Name, Status: "queued",
		WorkDir: filepath.Join(r.cfg.WorkDir, id), WorkKind: "new", Created: time.Now(), ExitCode: -1}
	switch {
	case req.Project != "":
		d, ok := r.cfg.projectDir(req.Project)
		if !ok {
			return Job{}, fmt.Errorf("这台电脑没有登记叫 %q 的项目", req.Project)
		}
		if st, err := os.Stat(d); err != nil || !st.IsDir() {
			return Job{}, fmt.Errorf("项目 %q 的文件夹不见了", req.Project)
		}
		j.WorkDir, j.WorkKind = d, "project"
	case req.Repo != "":
		j.WorkKind = "repo"
	}
	if err := r.saveCopy(*j); err != nil {
		return Job{}, errors.New("记录不下这个活（磁盘满了？）：" + err.Error())
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(r.cfg.JobMins)*time.Minute)
	r.mu.Lock()
	r.jobs[id] = j
	r.cancel[id] = cancel
	snap := *j
	r.mu.Unlock()
	go r.run(ctx, j)
	return snap, nil
}

// Cancel 请求取消；返回 false 表示这个活已经结束或不存在。真正停下后状态才变成 canceled。
func (r *JobRunner) Cancel(id string) bool {
	r.mu.Lock()
	c, ok := r.cancel[id]
	j := r.jobs[id]
	if ok && j != nil && j.active() {
		j.Status = "canceling"
	}
	r.mu.Unlock()
	if ok {
		c()
	}
	return ok
}

const reviewPreamble = `你是一个独立评审者。下面是原始问题和材料。请只根据材料独立判断，不要假设任何人已经有结论。
只读：不要修改任何文件。回答时写清楚：你的结论、依据（引用材料里的具体位置）、你不确定的地方。

----- 原始问题和材料 -----
`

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
		r.finish(j, -1, "排队时被取消或超时")
		return
	}
	defer func() { <-r.slots }()

	now := time.Now()
	r.update(j, func() {
		if j.Status == "queued" {
			j.Status = "running"
		}
		j.Started = &now
	})
	logf, err := os.OpenFile(filepath.Join(jobsDir(), j.ID+".log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		r.finish(j, -1, "写日志失败："+err.Error())
		return
	}
	defer logf.Close()
	fmt.Fprintf(logf, "== %s 收到 %s 派来的活，用 %s（%s）\n", now.Format(time.RFC3339), j.FromName, j.Req.Agent, j.Req.Mode)
	env := cleanEnv("HIVELAN_JOB=" + j.ID) // 标记"正在接活"，接活的 agent 不能再往外派活

	if j.WorkKind != "project" {
		if err := os.MkdirAll(j.WorkDir, 0o700); err != nil {
			r.finish(j, -1, "建工作文件夹失败："+err.Error())
			return
		}
	}
	git := func(args ...string) error {
		c := exec.CommandContext(ctx, "git", args...)
		c.Dir, c.Env, c.Stdout, c.Stderr = j.WorkDir, env, logf, logf
		return c.Run()
	}
	if j.WorkKind == "repo" {
		if err := git("clone", "--", j.Req.Repo, "."); err != nil {
			r.finish(j, -1, "git clone 失败：这台电脑能访问这个仓库吗？")
			return
		}
		if j.Req.Commit != "" {
			if git("checkout", "--detach", j.Req.Commit) != nil {
				r.finish(j, -1, "仓库里找不到版本 "+j.Req.Commit+"（还没推上去？）")
				return
			}
		}
	}
	head := gitOut(j.WorkDir, "rev-parse", "HEAD")
	if j.Req.Commit != "" && !strings.HasPrefix(head, strings.ToLower(j.Req.Commit)) {
		r.finish(j, -1, "检出的版本和要求的不一致")
		return
	}
	r.update(j, func() { j.Head = head })

	prompt := j.Req.Prompt
	if j.Req.Mode == "review" {
		prompt = reviewPreamble + prompt
	}
	lastMsg := filepath.Join(jobsDir(), j.ID+".last.txt")
	var cmd *exec.Cmd
	switch j.Req.Agent {
	case "codex":
		sandbox := "workspace-write"
		if j.Req.Mode == "review" {
			sandbox = "read-only"
		}
		cmd = exec.Command(findBin("codex"), "exec", "-s", sandbox, "--skip-git-repo-check", "-C", j.WorkDir, "-o", lastMsg, prompt)
	case "claude":
		perm := "acceptEdits"
		if j.Req.Mode == "review" {
			perm = "plan" // 只读
		}
		cmd = exec.Command(findBin("claude"), "-p", "--permission-mode", perm, prompt)
	}
	var out strings.Builder
	cmd.Dir, cmd.Env, cmd.Stdin = j.WorkDir, env, nil // Stdin=nil 即接空设备，agent 不会等输入
	cmd.Stdout = io.MultiWriter(logf, &limitWriter{w: &out, n: 200 << 10})
	cmd.Stderr = logf
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true} // 独立进程组：取消时连子进程一起停
	if err := cmd.Start(); err != nil {
		r.finish(j, -1, "启动 "+j.Req.Agent+" 失败："+err.Error())
		return
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	var werr error
	select {
	case werr = <-done:
	case <-ctx.Done():
		pgid := cmd.Process.Pid
		_ = syscall.Kill(-pgid, syscall.SIGTERM) // 先请它正常退出
		select {
		case werr = <-done:
		case <-time.After(10 * time.Second):
			_ = syscall.Kill(-pgid, syscall.SIGKILL)
			werr = <-done
		}
	}
	code := 0
	if werr != nil {
		code = -1
		var ee *exec.ExitError
		if errors.As(werr, &ee) {
			code = ee.ExitCode()
		}
	}
	result := strings.TrimSpace(out.String())
	if b, e := os.ReadFile(lastMsg); e == nil && strings.TrimSpace(string(b)) != "" {
		result = strings.TrimSpace(string(b))
	}
	if len(result) > 20000 {
		result = "…" + result[len(result)-20000:]
	}
	changes := gitOut(j.WorkDir, "status", "--short")
	if len(changes) > 4000 {
		changes = changes[:4000] + "\n…"
	}
	msg := ""
	switch {
	case errors.Is(ctx.Err(), context.DeadlineExceeded):
		msg = fmt.Sprintf("超过 %d 分钟，已停止", r.cfg.JobMins)
	case errors.Is(ctx.Err(), context.Canceled):
		msg = "被取消"
	case werr != nil:
		msg = j.Req.Agent + " 出错退出（看日志）"
	}
	r.update(j, func() { j.Result, j.Changes = result, changes })
	r.finish(j, code, msg)
}

// gitOut 在 git 目录里跑一条只读命令（最多 10 秒）；不是 git 目录就返回空。
func gitOut(dir string, args ...string) string {
	if !fileExists(filepath.Join(dir, ".git")) {
		return ""
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	c := exec.CommandContext(ctx, "git", append([]string{"-C", dir}, args...)...)
	c.Env = cleanEnv()
	b, err := c.Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(b))
}

func (r *JobRunner) finish(j *Job, code int, errMsg string) {
	now := time.Now()
	r.update(j, func() {
		j.Finished, j.ExitCode, j.Error = &now, code, errMsg
		switch {
		case errMsg == "被取消" || errMsg == "排队时被取消或超时":
			j.Status = "canceled"
		case errMsg != "":
			j.Status = "failed"
		default:
			j.Status = "done"
		}
	})
}

// Get 查一个活；owner 不为空时只有派活的那台电脑能看。
func (r *JobRunner) Get(id, owner string, withLog bool) (Job, bool) {
	r.mu.Lock()
	j, ok := r.jobs[id]
	var c Job
	if ok {
		c = *j
	}
	r.mu.Unlock()
	if !ok || owner != "" && c.FromID != owner {
		return Job{}, false
	}
	if withLog {
		c.LogTail = tailFile(filepath.Join(jobsDir(), id+".log"), 60)
	}
	return c, true
}

// List 列出活（任务说明只留摘要）；owner 不为空时只列那台电脑派的。
func (r *JobRunner) List(owner string, limit int) []Job {
	r.mu.Lock()
	out := make([]Job, 0, len(r.jobs))
	for _, j := range r.jobs {
		if owner != "" && j.FromID != owner {
			continue
		}
		c := *j
		c.Req.Prompt = truncate(c.Req.Prompt, 200)
		c.Result = truncate(c.Result, 300)
		c.Changes = ""
		out = append(out, c)
	}
	r.mu.Unlock()
	sort.Slice(out, func(i, k int) bool { return out[i].Created.After(out[k].Created) })
	if len(out) > limit {
		out = out[:limit]
	}
	return out
}

// tailFile 只读文件最后 64KB，再取最后几行。
func tailFile(p string, lines int) string {
	f, err := os.Open(p)
	if err != nil {
		return ""
	}
	defer f.Close()
	const max = 64 << 10
	if st, err := f.Stat(); err == nil && st.Size() > max {
		_, _ = f.Seek(st.Size()-max, io.SeekStart)
	}
	b, _ := io.ReadAll(io.LimitReader(f, max))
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
