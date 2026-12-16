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
	"strconv"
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
	ID         string     `json:"id"`
	Computer   string     `json:"computer"`    // 干活电脑的名字（显示用）
	ComputerID string     `json:"computer_id"` // 干活电脑的稳定编号：查进度、取消都用它（"local" 表示本机）
	Req        JobRequest `json:"request"`
	FromID     string     `json:"from_id"`   // 派活电脑的稳定编号（已核验）
	FromName   string     `json:"from_name"` // 派活电脑的名字（显示用）
	Status     string     `json:"status"`    // queued / running / canceling / done / failed / canceled
	WorkDir    string     `json:"work_dir"`
	WorkKind   string     `json:"work_kind"`      // new / repo / project
	Head       string     `json:"head,omitempty"` // 实际干活时的代码版本
	Created    time.Time  `json:"created"`
	Started    *time.Time `json:"started,omitempty"`
	Finished   *time.Time `json:"finished,omitempty"`
	ExitCode   int        `json:"exit_code"`
	Error      string     `json:"error,omitempty"`
	Result     string     `json:"result,omitempty"`   // agent 最后的回复
	Changes    string     `json:"changes,omitempty"`  // git status --short
	LogTail    string     `json:"log_tail,omitempty"` // 日志最后几十行（查单个活时才填）
}

func (j *Job) active() bool {
	return j.Status == "queued" || j.Status == "running" || j.Status == "canceling"
}

type JobRunner struct {
	cfg    *Config
	dir    string // 任务记录文件夹，创建时定下来，之后不再随环境变化
	mu     sync.Mutex
	jobs   map[string]*Job
	cancel map[string]context.CancelFunc
	pgids  map[string]int // 正在运行的活 → 进程组编号（统计占用用）
	slots  chan struct{}
}

func NewJobRunner(cfg *Config) *JobRunner {
	r := &JobRunner{cfg: cfg, dir: jobsDir(), jobs: map[string]*Job{}, cancel: map[string]context.CancelFunc{}, pgids: map[string]int{}, slots: make(chan struct{}, cfg.MaxJobs)}
	r.load()
	return r
}

func jobsDir() string { return filepath.Join(stateDir(), "jobs") }

func (r *JobRunner) load() {
	files, _ := filepath.Glob(filepath.Join(r.dir, "*.json"))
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
	return writeFileAtomic(filepath.Join(r.dir, j.ID+".json"), b, 0o600)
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
	case !knownAgent(req.Agent):
		return errors.New("agent 只能是 codex、claude 或 antigravity")
	case req.Repo != "" && req.Project != "":
		return errors.New("repo 和 project 只能二选一")
	case req.Repo != "" && !repoRe.MatchString(req.Repo):
		return errors.New("repo 只能是 https:// 或 git@ 开头的 git 地址")
	case req.Repo != "" && repoHasCreds(req.Repo):
		return errors.New("repo 地址里不能带账号或口令（会被记进任务记录）：用不带口令的地址，让那台电脑自己登录 git")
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
	id := newJobID()
	j := &Job{ID: id, Computer: info.Name, ComputerID: info.ID, Req: req, FromID: from.ID, FromName: from.Name, Status: "queued",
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
	// 去重检查和占位在同一把锁里完成：同时到达的相同请求只会有一个真正开干。
	r.mu.Lock()
	if req.RequestID != "" {
		for _, old := range r.jobs {
			if old.FromID == from.ID && old.Req.RequestID == req.RequestID {
				c := *old
				r.mu.Unlock()
				if c.Req.Prompt != req.Prompt || c.Req.Agent != req.Agent || c.Req.Mode != req.Mode ||
					c.Req.Repo != req.Repo || c.Req.Commit != req.Commit || c.Req.Project != req.Project {
					return Job{}, errors.New("这个 request_id 已经用在另一个内容不同的活上了")
				}
				return c, nil
			}
		}
	}
	if ok, why := info.usable(req.Agent); !ok {
		r.mu.Unlock()
		return Job{}, errors.New(why)
	}
	// 先写盘再登记，整个过程持锁：同时到达的重复请求要等这里有结论，不会先拿到"成功"
	snap := *j
	if err := r.saveCopy(snap); err != nil {
		r.mu.Unlock()
		return Job{}, errors.New("记录不下这个活（磁盘满了？）：" + err.Error())
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(r.cfg.JobMins)*time.Minute)
	r.jobs[id] = j
	r.cancel[id] = cancel
	r.mu.Unlock()
	go r.run(ctx, j)
	return snap, nil
}

// Cancel 请求取消；返回 false 表示这个活已经结束或不存在。真正停下后状态才变成 canceled。
func (r *JobRunner) Cancel(id string) bool {
	r.mu.Lock()
	c, ok := r.cancel[id]
	j := r.jobs[id]
	ok = ok && j != nil && j.active() // 已经结束的活：取消失败（不会误报"已取消"）
	if ok {
		j.Status = "canceling"
	}
	r.mu.Unlock()
	if ok {
		c()
	}
	return ok
}

// runPG 在独立进程组里运行命令（git 和 agent 都用它）：取消/超时先 SIGTERM、10 秒后 SIGKILL；
// 收尾时把记下来的整棵进程树都停掉。只停"编号和启动时间都对得上"的进程，避免误杀编号被复用的别的程序。
func runPG(ctx context.Context, cmd *exec.Cmd, onStart func(pgid int)) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.WaitDelay = 15 * time.Second // 子进程一直占着输出管道时，最多再等 15 秒
	if err := cmd.Start(); err != nil {
		return err
	}
	pgid := cmd.Process.Pid
	tree := procSet{}
	tree.add(procTable(), pgid) // 立即记一次：主进程的启动时间
	if onStart != nil {
		onStart(pgid)
	}
	done := make(chan error, 1)
	go func() { done <- cmd.Wait() }()
	tick := time.NewTicker(3 * time.Second) // 运行中定期记下子孙：主进程退出后它们会被过继，到时就认不出来了
	defer tick.Stop()
	var werr error
wait:
	for {
		select {
		case werr = <-done:
			break wait
		case <-tick.C:
			tree.add(procTable(), pgid)
		case <-ctx.Done():
			deadline := time.Now().Add(30 * time.Second) // 从收到取消起，总共最多等 30 秒（包括下面查进程表的时间）
			// 主进程还没被回收，它的编号和进程组编号不会被别的程序占用：可以直接停，不依赖进程表
			tree.add(procTable(), pgid)
			_ = syscall.Kill(-pgid, syscall.SIGTERM)
			tree.kill(syscall.SIGTERM)
			select {
			case werr = <-done:
			case <-time.After(10 * time.Second):
				tree.add(procTable(), pgid)
				_ = syscall.Kill(-pgid, syscall.SIGKILL)
				_ = cmd.Process.Kill()
				tree.kill(syscall.SIGKILL)
				select {
				case werr = <-done:
				case <-time.After(time.Until(deadline)):
					return errStuck
				}
			}
			break wait
		}
	}
	tree.add(procTable(), pgid)
	tree.kill(syscall.SIGKILL) // 正常结束也收尾：不留后台子进程
	return werr
}

// procSet：记下来的进程（编号 → 启动时间）。
type procSet map[int]string

// add 把 root 的进程组成员和子孙都记下来（root 已退出时，仍按记过的进程找子孙）。
// 进程组编号在组里还有进程时不会被系统复用，所以只要 root 这个编号没被别的程序占用，组里的进程就都是我们的。
func (s procSet) add(t map[int]procRow, root int) {
	roots := map[int]bool{}
	for pid, start := range s {
		if row, ok := t[pid]; ok && row.start == start {
			roots[pid] = true
		}
	}
	rootRow, rootAlive := t[root]
	reused := rootAlive && s[root] != "" && s[root] != rootRow.start
	if rootAlive && !reused {
		roots[root] = true
	}
	if !reused {
		for pid, row := range t {
			if row.pgid == root {
				roots[pid] = true
			}
		}
	}
	for pid := range descendants(t, roots) {
		if _, ok := s[pid]; !ok {
			s[pid] = t[pid].start
		}
	}
}

// kill 只给"编号和启动时间都还对得上"的进程发信号。
func (s procSet) kill(sig syscall.Signal) {
	t := procTable()
	for pid, start := range s {
		if row, ok := t[pid]; ok && row.start == start && start != "" {
			_ = syscall.Kill(pid, sig)
		}
	}
}

func (r *JobRunner) track(id string) func(int) {
	return func(pgid int) {
		r.mu.Lock()
		r.pgids[id] = pgid
		r.mu.Unlock()
	}
}

// procTable 读一次进程表：pid → (ppid, pgid, cpu%, 内存KB, 启动时间)。
type procRow struct {
	ppid  int
	pgid  int
	cpu   float64
	rss   float64
	start string
}

func procTable() map[int]procRow {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "/bin/ps", "-A", "-o", "pid=,ppid=,pgid=,pcpu=,rss=,lstart=").Output()
	if err != nil {
		return nil
	}
	return parseProcTable(string(out))
}

func parseProcTable(out string) map[int]procRow {
	t := map[int]procRow{}
	for _, line := range strings.Split(out, "\n") {
		f := strings.Fields(line)
		if len(f) < 6 {
			continue
		}
		pid, _ := strconv.Atoi(f[0])
		ppid, _ := strconv.Atoi(f[1])
		pgid, _ := strconv.Atoi(f[2])
		c, _ := strconv.ParseFloat(f[3], 64)
		m, _ := strconv.ParseFloat(f[4], 64)
		t[pid] = procRow{ppid, pgid, c, m, strings.Join(f[5:], " ")}
	}
	return t
}

// descendants：roots 和它们所有的子孙进程。agent（比如 Codex）常把命令放进新的进程组，按进程组统计会漏掉。
func descendants(t map[int]procRow, roots map[int]bool) map[int]bool {
	in := map[int]bool{}
	for r := range roots {
		if _, ok := t[r]; ok {
			in[r] = true
		}
	}
	for changed := true; changed; {
		changed = false
		for pid, row := range t {
			if !in[pid] && in[row.ppid] {
				in[pid], changed = true, true
			}
		}
	}
	return in
}

// Usage 统计 HiveLAN 派的活（整棵进程树）一共占多少 CPU（%，可超过 100）和内存（MB）。
func (r *JobRunner) Usage() (cpu, memMB float64) {
	r.mu.Lock()
	roots := map[int]bool{}
	for _, g := range r.pgids {
		roots[g] = true
	}
	r.mu.Unlock()
	if len(roots) == 0 {
		return 0, 0
	}
	t := procTable()
	for pid := range descendants(t, roots) {
		cpu += t[pid].cpu
		memMB += t[pid].rss / 1024
	}
	return cpu, memMB
}

// agyResult：从 Antigravity 的 stream-json 输出里取最后的回答；没成功就返回原因。
func agyResult(outPath string) (string, string) {
	b, err := os.ReadFile(outPath)
	if err != nil {
		return "", "读不到 Antigravity 的输出"
	}
	var res struct {
		Status   string `json:"status"`
		Response string `json:"response"`
		Error    string `json:"error"`
		Denied   []struct {
			Name string `json:"display_name"`
		} `json:"denied_actions"`
	}
	found := false
	for _, line := range strings.Split(string(b), "\n") {
		var ev struct {
			Event  string          `json:"event"`
			Result json.RawMessage `json:"result"`
		}
		if json.Unmarshal([]byte(line), &ev) == nil && ev.Event == "result" && json.Unmarshal(ev.Result, &res) == nil {
			found = true
		}
	}
	if !found {
		return strings.TrimSpace(tailFile(outPath, 4000)), "Antigravity 没有给出结果（看日志；没登录的话在那台电脑上运行 agy 登录一次）"
	}
	out := strings.TrimSpace(res.Response)
	if len(res.Denied) > 0 {
		var names []string
		for _, d := range res.Denied {
			names = append(names, d.Name)
		}
		out += "\n\n（有些操作需要确认、被自动跳过了：" + strings.Join(names, "、") + "）"
	}
	if res.Status != "SUCCESS" {
		return out, "Antigravity 出错：" + or(res.Error, res.Status)
	}
	return out, ""
}

// errStuck：强制结束后仍确认不了进程退出。这时不能说"已取消"。
var errStuck = errors.New("没能确认停下：程序强制结束后仍没有退出，可能还在运行（重启这台电脑可以清掉）")

func stuckMsg(err error) string {
	if errors.Is(err, errStuck) {
		return errStuck.Error()
	}
	return ""
}

// repoHasCreds：https 地址里带了 账号@（含口令），或 ssh:// 地址里带了 账号:口令@。git@ 这种普通 SSH 用户名不算。
func repoHasCreds(repo string) bool {
	for _, pre := range []string{"https://", "ssh://"} {
		if strings.HasPrefix(repo, pre) {
			host, _, _ := strings.Cut(strings.TrimPrefix(repo, pre), "/")
			user, _, has := strings.Cut(host, "@")
			return has && (pre == "https://" || strings.Contains(user, ":"))
		}
	}
	return false
}

// stopReason：活是因为取消或超时停下的，就返回对应说明。
func (r *JobRunner) stopReason(ctx context.Context) string {
	switch {
	case errors.Is(ctx.Err(), context.DeadlineExceeded):
		return fmt.Sprintf("超过 %d 分钟，已停止", r.cfg.JobMins)
	case errors.Is(ctx.Err(), context.Canceled):
		return "被取消"
	}
	return ""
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
		delete(r.pgids, j.ID)
		r.mu.Unlock()
	}()
	select {
	case r.slots <- struct{}{}:
	case <-ctx.Done():
		r.finish(j, -1, r.stopReason(ctx))
		return
	}
	defer func() { <-r.slots }()
	if why := r.stopReason(ctx); why != "" { // 拿到位置的同时被取消了
		r.finish(j, -1, why)
		return
	}

	now := time.Now()
	r.update(j, func() {
		if j.Status == "queued" {
			j.Status = "running"
		}
		j.Started = &now
	})
	logf, err := os.OpenFile(filepath.Join(r.dir, j.ID+".log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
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
		c := exec.Command("git", args...)
		c.Dir, c.Env, c.Stdout, c.Stderr = j.WorkDir, env, logf, logf
		return runPG(ctx, c, r.track(j.ID))
	}
	if j.WorkKind == "repo" {
		if err := git("clone", "--", j.Req.Repo, "."); err != nil {
			r.finish(j, -1, or(stuckMsg(err), r.stopReason(ctx), "git clone 失败：这台电脑能访问这个仓库吗？"))
			return
		}
		if j.Req.Commit != "" {
			if err := git("checkout", "--detach", j.Req.Commit); err != nil {
				r.finish(j, -1, or(stuckMsg(err), r.stopReason(ctx), "仓库里找不到版本 "+j.Req.Commit+"（还没推上去？）"))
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
	lastMsg := filepath.Join(r.dir, j.ID+".last.txt")
	var cmd *exec.Cmd
	switch j.Req.Agent {
	case "codex":
		sandbox := "workspace-write"
		if j.Req.Mode == "review" {
			sandbox = "read-only"
		}
		cmd = exec.Command(findBin("codex"), "exec", "-s", sandbox, "--skip-git-repo-check", "-C", j.WorkDir, "-o", lastMsg, "-") // "-"：任务说明从标准输入读
	case "claude":
		perm := "acceptEdits"
		if j.Req.Mode == "review" {
			perm = "plan" // 只读
		}
		cmd = exec.Command(findBin("claude"), "-p", "--permission-mode", perm) // 不带说明时从标准输入读
	case "antigravity":
		// auto + 沙箱：能改工作文件夹里的文件、在沙箱里跑命令（相当于 codex 的 workspace-write）；评审用 plan
		args := []string{"--input-format", "stream-json", "--output-format", "stream-json", "--mode", "auto", "--sandbox"}
		if j.Req.Mode == "review" {
			args = []string{"--input-format", "stream-json", "--output-format", "stream-json", "--mode", "plan"}
		}
		cmd = exec.Command(findBin("agy"), args...)
		line, _ := json.Marshal(map[string]any{"event": "user", "message": map[string]string{"content": prompt}})
		prompt = string(line) + "\n" // 标准输入只能是一行一条 JSON
	}
	// 输出直接写文件（不用管道）：agent 退出后哪怕留下子进程占着输出，也不会卡住等待
	outPath := filepath.Join(r.dir, j.ID+".out")
	outF, err := os.OpenFile(outPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		r.finish(j, -1, "写日志失败："+err.Error())
		return
	}
	defer outF.Close()
	// 任务说明走标准输入（不放进命令行参数：别的程序用 ps 看不到，也不受参数长度限制）；读完就是结尾，agent 不会等输入
	cmd.Dir, cmd.Env, cmd.Stdin = j.WorkDir, env, strings.NewReader(prompt)
	cmd.Stdout, cmd.Stderr = outF, logf
	werr := runPG(ctx, cmd, r.track(j.ID))
	if werr != nil && cmd.Process == nil { // 根本没启动起来
		r.finish(j, -1, or(r.stopReason(ctx), "启动 "+j.Req.Agent+" 失败："+werr.Error()))
		return
	}
	code := 0
	if werr != nil {
		code = -1
		var ee *exec.ExitError
		if errors.As(werr, &ee) {
			code = ee.ExitCode()
		}
	}
	result := strings.TrimSpace(tailFile(outPath, 4000))
	if b, e := os.ReadFile(lastMsg); e == nil && strings.TrimSpace(string(b)) != "" {
		result = strings.TrimSpace(string(b))
	}
	agyErr := ""
	if j.Req.Agent == "antigravity" {
		result, agyErr = agyResult(outPath)
	}
	if len(result) > 20000 {
		result = "…" + result[len(result)-20000:]
	}
	changes := gitOut(j.WorkDir, "status", "--short")
	if len(changes) > 4000 {
		changes = changes[:4000] + "\n…"
	}
	msg := r.stopReason(ctx)
	if errors.Is(werr, errStuck) {
		msg = errStuck.Error() // 不报"被取消"：进程可能还在
	}
	if msg == "" && agyErr != "" {
		msg = agyErr
	}
	if msg == "" && werr != nil {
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
		case errMsg == "被取消":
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
		c.LogTail = tailFile(filepath.Join(r.dir, id+".log"), 40)
		if o := tailFile(filepath.Join(r.dir, id+".out"), 20); o != "" {
			c.LogTail += "\n----- 输出 -----\n" + o
		}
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
	sort.Slice(out, func(i, k int) bool { // 还在跑的排最前、不算进条数限制
		if a, b := out[i].active(), out[k].active(); a != b {
			return a
		}
		return out[i].Created.After(out[k].Created)
	})
	n := 0
	for n < len(out) && out[n].active() {
		n++
	}
	if len(out) > n+limit {
		out = out[:n+limit]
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

// or 返回第一个不为空的。
func or(xs ...string) string {
	for _, x := range xs {
		if x != "" {
			return x
		}
	}
	return ""
}

func truncate(s string, n int) string {
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	return string(r[:n]) + "…"
}
