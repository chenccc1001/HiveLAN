package main

// 接活：用本机的 Codex / Claude 干别的电脑派来的活。每个活一个文件夹，记录和日志存在 ~/.hivelan/jobs/。

import (
	"bufio"
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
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
	Mode      string `json:"mode,omitempty"`       // task（默认）/ review：独立评审，要求只读，不带派活方的结论
	Repo      string `json:"repo,omitempty"`       // 可选：先 git clone 这个仓库
	Commit    string `json:"commit,omitempty"`     // 可选：配合 repo，检出这个版本
	Project   string `json:"project,omitempty"`    // 可选：在接活电脑登记过的项目里干
	RequestID string `json:"request_id,omitempty"` // 可选：派活方生成；重复提交同一个编号不会重复干
}

type Job struct {
	ExecutionStatus string `json:"execution_status,omitempty"` // 保存中保留执行结果 done / failed / canceled
	SaveWarning     string `json:"save_warning,omitempty"`     // 写盘问题与执行警告分开

	ID         string     `json:"id"`
	Computer   string     `json:"computer"`    // 干活电脑的名字（显示用）
	ComputerID string     `json:"computer_id"` // 干活电脑的稳定编号：查进度、取消都用它（"local" 表示本机）
	Req        JobRequest `json:"request"`
	FromID     string     `json:"from_id"`   // 派活电脑的稳定编号（已核验）
	FromName   string     `json:"from_name"` // 派活电脑的名字（显示用）
	Status     string     `json:"status"`    // queued / running / canceling / saving / done / failed / canceled
	WorkDir    string     `json:"work_dir"`
	WorkKind   string     `json:"work_kind"`      // new / repo / project
	Head       string     `json:"head,omitempty"` // 实际干活时的代码版本
	Created    time.Time  `json:"created"`
	Started    *time.Time `json:"started,omitempty"`
	Finished   *time.Time `json:"finished,omitempty"`
	ExitCode   int        `json:"exit_code"`
	Error      string     `json:"error,omitempty"`
	Result     string     `json:"result,omitempty"` // agent 最后的回复
	Warning    string     `json:"warning,omitempty"`
	Changes    string     `json:"changes,omitempty"`  // git status --short
	LogTail    string     `json:"log_tail,omitempty"` // 日志最后几十行（查单个活时才填）
}

func (j *Job) active() bool {
	return j.Status == "queued" || j.Status == "running" || j.Status == "canceling" || j.Status == "saving"
}

type JobRunner struct {
	cfg       *Config
	dir       string // 任务记录文件夹，创建时定下来，之后不再随环境变化
	fresh     bool   // 首次启动，尚未创建任务目录和本机接口口令
	decisions requestLog
	mu        sync.Mutex
	jobs      map[string]*Job
	requests  map[string]string // 来源和请求编号 → 任务编号，先于任务记录落盘
	unsaved   int               // 结果仍在内存，维护前必须等写盘成功
	indexErr  error
	indexHash [sha256.Size]byte
	cancel    map[string]context.CancelFunc
	pgids     map[string]int         // 正在运行的活 → 进程组编号（统计占用用）
	writers   map[string]os.FileInfo // 正在改项目的任务编号 → 文件夹，别名和软链接也只占一份
}

func NewJobRunner(cfg *Config) *JobRunner {
	r := &JobRunner{cfg: cfg, dir: jobsDir(), jobs: map[string]*Job{}, cancel: map[string]context.CancelFunc{}, pgids: map[string]int{}, writers: make(map[string]os.FileInfo)}
	r.fresh = absent(r.dir) && absent(filepath.Join(stateDir(), "token"))
	r.load()
	return r
}

func jobsDir() string { return filepath.Join(stateDir(), "jobs") }

func requestKey(from, id string) string { return from + "\x00" + id }

// 正常接单仍用旧版的任务编号。只有启动 AI 之前的短暂预留带前缀。
const reservedPrefix = "reserved:"

// voidMark：派活方确认过"这个编号没收到、以后也不收"。迟到的同编号请求一律拒绝。
const voidMark = "void"

var errVoided = errors.New("这个编号已经确认作废（当时没收到），不会再接：换一个新的编号再派")

func (r *JobRunner) saveIndex() error {
	b, err := json.Marshal(r.requests)
	if err != nil {
		return err
	}
	if err := publishLogFile(filepath.Join(r.dir, "requests.idx"), b); err != nil {
		return err
	}
	r.indexHash = sha256.Sum256(b)
	return nil
}

// 作废和正式接单都是终态。日志只记编号，避免恢复旧索引且任务文件丢失时误答“没收到”。
type requestDecision struct {
	Key   string `json:"key"`   // 来源和请求编号
	Value string `json:"value"` // void 或任务编号
}

func (r *JobRunner) loadDecisions() (map[string]string, error) {
	known := make(map[string]string)
	head := filepath.Join(stateDir(), "requests.head")
	// 先标明这次要新建空表，首次写完索引才撤下。没有标记时绝不猜测丢失的索引是空的。
	init := filepath.Join(stateDir(), "requests.init")
	if absent(r.dir) && absent(head) && absent(head+".proof") && absent(init) {
		if err := publishLogFile(init, []byte("empty\n")); err != nil {
			return nil, err
		}
	}
	fresh := absent(r.dir) && absent(filepath.Join(stateDir(), "token"))
	err := r.decisions.open(filepath.Join(r.dir, "requests.log"), head, fresh, nil, func(line []byte) error {
		var v requestDecision
		if json.Unmarshal(line, &v) != nil || !reqIDRe.MatchString(v.Value) || known[v.Key] != "" {
			return errHistory
		}
		known[v.Key] = v.Value
		return nil
	})
	return known, err
}

// 和接单、作废共用锁。两份证据都写好才能回答成功或启动 AI。
func (r *JobRunner) commitDecision(key, value string) error {
	if err := r.decisions.add(requestDecision{key, value}); err != nil {
		r.indexErr = err
		return err
	}
	r.requests[key] = value
	r.indexErr = r.saveIndex()
	return r.indexErr
}

func (r *JobRunner) load() {
	r.requests = map[string]string{}
	b, err := os.ReadFile(filepath.Join(r.dir, "requests.idx"))
	missing := os.IsNotExist(err)
	if err == nil {
		r.indexHash = sha256.Sum256(b)
		if json.Unmarshal(b, &r.requests) != nil || r.requests == nil {
			r.indexErr = errors.New("任务编号表损坏")
		}
	} else if !os.IsNotExist(err) {
		r.indexErr = err
	}
	entries, err := os.ReadDir(r.dir)
	if err != nil && !os.IsNotExist(err) {
		r.indexErr = err
	}
	indexed := map[string]string{}
	changed := missing
	var known map[string]string
	init := filepath.Join(stateDir(), "requests.init")
	if r.indexErr == nil {
		known, err = r.loadDecisions()
		if err != nil {
			r.indexErr = err
		} else {
			if missing {
				marker, err := os.ReadFile(init)
				if err != nil || string(marker) != "empty\n" || len(known) != 0 {
					r.indexErr = errors.New("任务编号表丢失，请检查任务记录")
				}
				for _, entry := range entries {
					if entry.Name() != "requests.log" && !strings.HasPrefix(entry.Name(), ".tmp-") {
						r.indexErr = errHistory
					}
				}
			}
			for key, value := range known {
				switch r.requests[key] {
				case value:
				case "", reservedPrefix + value:
					r.requests[key] = value
					changed = true
				default:
					r.indexErr = errors.New("任务编号表和接单日志不一致")
				}
			}
		}
	}
	for k, value := range r.requests {
		if value == voidMark {
			if owner, rid, ok := strings.Cut(k, "\x00"); !ok || owner == "" || !reqIDRe.MatchString(rid) {
				r.indexErr = errors.New("任务编号表有冲突")
			}
			continue
		}
		id, reserved := strings.CutPrefix(value, reservedPrefix)
		owner, rid, ok := strings.Cut(k, "\x00")
		if !ok || owner == "" || !reqIDRe.MatchString(rid) || !reqIDRe.MatchString(id) || indexed[id] != "" {
			r.indexErr = errors.New("任务编号表有冲突")
		}
		indexed[id] = k
		if reserved && r.indexErr == nil {
			// 只撤回明确的预留。旧索引没有前缀，即使任务文件丢了也绝不放行。
			_, err := os.Lstat(filepath.Join(r.dir, id+".json"))
			switch {
			case os.IsNotExist(err):
				delete(r.requests, k)
			case err != nil:
				r.indexErr = err
			default:
				r.requests[k] = id // 已有文件，下面核对并按中断处理
			}
			changed = true
		}
	}
	for _, entry := range entries {
		id, ok := strings.CutSuffix(entry.Name(), ".json")
		if !ok {
			continue
		}
		b, err := os.ReadFile(filepath.Join(r.dir, entry.Name()))
		var j Job
		if err != nil || json.Unmarshal(b, &j) != nil || id == "" || j.Status == "" {
			log.Printf("任务 %q 的记录坏了，保留原来的编号", id)
			if indexed[id] == "" {
				r.indexErr = errors.New("旧任务记录损坏，无法核对编号")
			}
			continue
		}
		// 有效文件和索引各指一个编号时，无法判断哪边错了，两个编号都不能再接。
		if j.ID != id || indexed[id] != "" && indexed[id] != requestKey(j.FromID, j.Req.RequestID) {
			r.indexErr = errors.New("任务编号表和记录不一致")
			continue
		}
		// 旧版没有单独的编号表，第一次读取时补齐。
		if j.Req.RequestID != "" && indexed[id] == "" && r.requests != nil {
			key := requestKey(j.FromID, j.Req.RequestID)
			if r.requests[key] != "" {
				r.indexErr = errors.New("任务编号重复")
			} else {
				r.requests[key] = id
				changed = true
			}
		}
		// 早期版本会把原始事件和诊断放进失败记录，不能再发给派活方。
		if strings.EqualFold(j.Req.Agent, "antigravity") {
			j.LogTail = ""
			if j.Status != "done" {
				j.Result = ""
				if j.Warning != "" {
					j.Warning = "这次执行有警告，请在接活的电脑上核对实际完成的内容"
				}
				if j.Error != errStuck.Error() {
					j.Error = "Antigravity 没有完成任务，请在接活的电脑上查看"
				}
				if j.Status == "canceled" {
					j.Error = "被取消"
				}
			}
		}
		if j.active() {
			j.Status, j.Error = "failed", "HiveLAN 重启了，这个活被中断"
			r.mu.Lock()
			r.saveFinalLocked(&j)
			r.mu.Unlock()
		}
		r.jobs[id] = &j
	}
	// 首次升级或旧版运行过，补记索引和任务文件里的终态，预留不进日志。
	if r.indexErr == nil {
		var batch []byte
		for key, value := range r.requests {
			if known[key] == "" {
				line, _ := json.Marshal(requestDecision{key, value})
				batch = append(append(batch, line...), '\n')
			}
		}
		if len(batch) > 0 {
			r.indexErr = r.decisions.appendLines(batch)
		}
	}
	if changed && r.indexErr == nil {
		r.indexErr = r.saveIndex()
	}
	if r.indexErr == nil && !absent(init) {
		r.indexErr = os.Remove(init)
	}
	if r.indexErr != nil {
		log.Printf("暂时不能核对任务编号：%v", r.indexErr)
	}
}

func (r *JobRunner) saveCopy(j Job) error {
	b, _ := json.MarshalIndent(j, "", "  ")
	return writeFileAtomic(filepath.Join(r.dir, j.ID+".json"), b, 0o600)
}

// 保存失败时保留最终快照。只重试写盘，绝不重新执行任务。
func (r *JobRunner) saveFinalLocked(j *Job) {
	final := *j
	if err := r.saveCopy(final); err == nil {
		return
	} else {
		log.Printf("保存任务结果失败，将自动重试：%v", err)
	}
	r.unsaved++
	j.Status, j.ExecutionStatus = "saving", final.Status
	j.SaveWarning = "结果尚未保存，正在自动重试。请检查磁盘空间和写入权限，不要重启或重新派活。"
	go func() {
		for delay := time.Second; ; delay = min(30*time.Second, 2*delay) {
			time.Sleep(delay)
			if r.saveCopy(final) == nil {
				r.mu.Lock()
				j.Status, j.ExecutionStatus, j.SaveWarning = final.Status, "", ""
				r.unsaved--
				r.mu.Unlock()
				return
			}
		}
	}()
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
	// 结束执行与释放名额之间可能已经开始重试保存，不能重复计数。
	count := len(r.cancel) + r.unsaved
	for id := range r.cancel {
		if j := r.jobs[id]; j != nil && j.Status == "saving" {
			count--
		}
	}
	return count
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

// LookupRequest 只认派活电脑自己的编号。已接单和已结束由任务的 Status 区分。
func (r *JobRunner) LookupRequest(owner, rid string) (Job, bool, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	j, got, err := r.lookupLocked(owner, rid)
	if !got && err == nil && !r.decisions.complete {
		return Job{}, false, errHistory
	}
	return j, got, err
}

func (r *JobRunner) LookupRequestGeneration(owner, rid, generation string) (Job, bool, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.lookupGenerationLocked(owner, rid, generation)
}

// 任务文件能证明接过。旧索引即使格式合法，也不能证明从未接过；
// 升级后只对派出前已记录本代次的请求给出否定答复。
func (r *JobRunner) lookupGenerationLocked(owner, rid, generation string) (Job, bool, error) {
	j, got, err := r.lookupLocked(owner, rid)
	if !got && (err == nil || errors.Is(err, errVoided)) {
		if generation == "" && !r.decisions.complete || generation != "" && generation != r.decisions.generation {
			return Job{}, false, errHistory
		}
	}
	return j, got, err
}

func (r *JobRunner) lookupLocked(owner, rid string) (Job, bool, error) {
	if r.indexErr != nil || owner == "" || !reqIDRe.MatchString(rid) {
		return Job{}, false, errors.New("无法核对任务编号，为避免重复做已暂停接活")
	}
	// 运行中也可能恢复了旧备份。不能拿内存里的旧表回答“没收到”或覆盖磁盘。
	b, err := os.ReadFile(filepath.Join(r.dir, "requests.idx"))
	if err != nil || sha256.Sum256(b) != r.indexHash || r.decisions.check() != nil {
		return Job{}, false, errors.New("任务编号表有变化或读不了，请检查任务记录")
	}
	id, ok := r.requests[requestKey(owner, rid)]
	if !ok {
		return Job{}, false, nil
	}
	if id == voidMark {
		return Job{}, false, errVoided
	}
	j := r.jobs[id]
	var saved Job
	b, err = os.ReadFile(filepath.Join(r.dir, id+".json"))
	if j == nil || j.ID != id || j.FromID != owner || j.Req.RequestID != rid ||
		err != nil || json.Unmarshal(b, &saved) != nil || saved.ID != id || saved.FromID != owner || saved.Req != j.Req || saved.Status == "" {
		return Job{}, false, errors.New("这个活的记录坏了，不会重复做")
	}
	return *j, true, nil
}

// VoidRequest：派活方问"没收到的话，以后也别收了"。和接单在同一把锁里：
// 已经接了就返回那个活（got=true）；没接就记下作废（以后同编号的迟到请求一律拒绝），返回 got=false。
func (r *JobRunner) VoidRequest(owner, rid string) (Job, bool, error) {
	return r.VoidRequestGeneration(owner, rid, "")
}

func (r *JobRunner) VoidRequestGeneration(owner, rid, generation string) (Job, bool, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.cfg.mu.Lock()
	maint := r.cfg.maintenance
	r.cfg.mu.Unlock()
	if maint {
		return Job{}, false, errMaintenance
	}
	j, got, err := r.lookupGenerationLocked(owner, rid, generation)
	switch {
	case errors.Is(err, errVoided):
		return Job{}, false, nil
	case err != nil || got:
		return j, got, err
	}
	key := requestKey(owner, rid)
	if err := r.commitDecision(key, voidMark); err != nil {
		return Job{}, false, errors.New("记不下作废（磁盘满了？）：" + err.Error())
	}
	return Job{}, false, nil
}

// 预留时持锁，任务文件写好才算接单。落盘失败且尚未启动 AI 时可以撤回预留。
// 正式接单的编号也必须写好，才允许启动 AI。
func (r *JobRunner) reserveAndSaveLocked(j Job) error {
	key := requestKey(j.FromID, j.Req.RequestID)
	if j.Req.RequestID != "" {
		r.requests[key] = reservedPrefix + j.ID
		if err := r.saveIndex(); err != nil {
			r.indexErr = err
			delete(r.requests, key)
			return errors.New("保存任务编号失败，没有接活：" + err.Error())
		}
	}
	if err := r.saveCopy(j); err != nil {
		if j.Req.RequestID != "" {
			delete(r.requests, key)
			if rollback := r.saveIndex(); rollback != nil {
				r.indexErr = rollback
				r.requests[key] = reservedPrefix + j.ID
				return errors.New("任务没能保存，编号也没能撤回，请检查磁盘空间")
			}
		}
		return errors.New("记录不下这个活（磁盘满了？）：" + err.Error())
	}
	if j.Req.RequestID != "" {
		if err := r.commitDecision(key, j.ID); err != nil {
			return errors.New("没能确认接单，尚未启动 AI，请检查磁盘空间并重启 HiveLAN")
		}
	}
	return nil
}

// Submit 接一个活。返回的是快照，后台修改不会影响它。
func (r *JobRunner) Submit(req JobRequest, from Caller, info Info) (Job, error) {
	return r.SubmitGeneration(req, from, info, "")
}

func (r *JobRunner) SubmitGeneration(req JobRequest, from Caller, info Info, generation string) (Job, error) {
	if err := validate(&req); err != nil {
		return Job{}, err
	}
	id := newJobID()
	j := &Job{ID: id, Computer: info.Name, ComputerID: info.ID, Req: req, FromID: from.ID, FromName: from.Name, Status: "queued",
		WorkDir: filepath.Join(r.cfg.WorkDir, id), WorkKind: "new", Created: time.Now(), ExitCode: -1}
	var project os.FileInfo
	var registered string
	switch {
	case req.Project != "":
		d, ok := r.cfg.projectDir(req.Project)
		if !ok {
			return Job{}, fmt.Errorf("这台电脑没有登记叫 %q 的项目", req.Project)
		}
		registered = d
		real, err := filepath.EvalSymlinks(d)
		if err != nil {
			return Job{}, fmt.Errorf("打不开项目 %q 的文件夹", req.Project)
		}
		project, err = os.Stat(real)
		if err != nil || !project.IsDir() {
			return Job{}, fmt.Errorf("项目 %q 的文件夹不见了", req.Project)
		}
		j.WorkDir, j.WorkKind = real, "project"
	case req.Repo != "":
		j.WorkKind = "repo"
	}
	// 去重检查和占位在同一把锁里完成：同时到达的相同请求只会有一个真正开干。
	r.mu.Lock()
	defer r.mu.Unlock()
	r.cfg.mu.Lock()
	defer r.cfg.mu.Unlock()
	if r.cfg.maintenance {
		return Job{}, errMaintenance
	}
	if !(info.local && info.ID == from.ID && from.ID != "") && !r.cfg.canAcceptLocked(from.ID) {
		return Job{}, errors.New("这台电脑已不再接受你派来的活，请检查配对和互派设置")
	}
	if sid := from.expectedSID; sid != nil {
		if from.ID == r.cfg.MainID && *sid == "" {
			return Job{}, errors.New("缺少配对编号，请先升级指挥电脑")
		}
		if *sid != "" && (from.ID != r.cfg.MainID || *sid != r.cfg.BoundSID) {
			return Job{}, errBindingChanged
		}
	}
	if project != nil && r.cfg.Projects[req.Project] != registered {
		return Job{}, errors.New("项目登记已变化，请重新检查")
	}
	if req.RequestID != "" {
		old, ok, err := r.lookupGenerationLocked(from.ID, req.RequestID, generation)
		if err != nil {
			return Job{}, err
		}
		if ok {
			if old.Req != req {
				return Job{}, errors.New("这个 request_id 已经用在另一个内容不同的活上了")
			}
			return old, nil
		}
	}
	writing := project != nil && (req.Mode != "review" || req.Agent == "antigravity")
	if writing {
		for _, dir := range r.writers {
			if os.SameFile(project, dir) {
				return Job{}, errors.New("这个项目已经有一个活在改，等它做完再派")
			}
		}
	}
	info.Running, info.MaxJobs = len(r.cancel), r.cfg.MaxJobs
	info.Paused = info.Paused || r.cfg.Paused
	if ok, why := info.usable(req.Agent); !ok {
		return Job{}, errors.New(why)
	}
	// 先写盘再登记，整个过程持锁：同时到达的重复请求要等这里有结论，不会先拿到"成功"
	snap := *j
	if err := r.reserveAndSaveLocked(snap); err != nil {
		return Job{}, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(r.cfg.JobMins)*time.Minute)
	// 超时和首次手动取消都只留 30 秒收尾，重复点击不延长。
	end, _ := ctx.Deadline()
	cleanup, stop := context.WithDeadline(context.Background(), end.Add(30*time.Second))
	var timer *time.Timer
	r.jobs[id] = j
	if writing {
		r.writers[id] = project
	}
	r.cancel[id] = func() {
		if timer == nil {
			timer = time.AfterFunc(30*time.Second, stop)
		}
		cancel()
	}

	go func() {
		defer func() {
			r.mu.Lock()
			defer r.mu.Unlock()
			if timer != nil {
				timer.Stop()
			}
			cancel()
			stop()
			delete(r.cancel, id)
			delete(r.pgids, id)
			delete(r.writers, id)
		}()
		r.run(ctx, cleanup, j)
	}()
	return snap, nil
}

// Cancel 请求取消；返回 false 表示这个活已经结束或不存在。真正停下后状态才变成 canceled。
func (r *JobRunner) Cancel(id string) bool {
	r.mu.Lock()
	c, ok := r.cancel[id]
	j := r.jobs[id]
	ok = ok && j != nil && j.active() && j.Status != "saving" // 已经结束的活：取消失败（不会误报"已取消"）
	if ok {
		j.Status = "canceling"
		c()
	}
	r.mu.Unlock()
	return ok
}

// runPG 在独立进程组里运行命令（git 和 agent 都用它）：取消/超时先 SIGTERM、10 秒后 SIGKILL；
// 收尾时把记下来的整棵进程树都停掉。只停"编号和启动时间都对得上"的进程，避免误杀编号被复用的别的程序。
func runPG(ctx, cleanup context.Context, cmd *exec.Cmd, onStart func(pgid int)) (<-chan struct{}, error) {
	if cleanup.Err() != nil {
		return nil, cleanup.Err()
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.WaitDelay = 15 * time.Second // 子进程一直占着输出管道时，最多再等 15 秒
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	// 到期只结束前台等待。后台监管不跟着取消，直到确认退出才交还名额。
	stopped := make(chan struct{})
	var err error
	go func() {
		defer close(stopped)
		err = supervise(ctx, cmd, onStart)
	}()
	select {
	case <-stopped:
		return nil, err
	case <-cleanup.Done():
		return stopped, errStuck
	}
}

func supervise(ctx context.Context, cmd *exec.Cmd, onStart func(int)) error {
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
			t := procTable()
			tree.add(t, pgid)
			signalProcess(-pgid, syscall.SIGTERM)
			tree.kill(t, syscall.SIGTERM)
			select {
			case werr = <-done:
			case <-time.After(10 * time.Second):
				t = procTable()
				tree.add(t, pgid)
				signalProcess(-pgid, syscall.SIGKILL)
				if err := cmd.Process.Kill(); err != nil && !errors.Is(err, os.ErrProcessDone) {
					log.Printf("强制停止任务失败：%v", err)
				}
				tree.kill(t, syscall.SIGKILL)
				werr = <-done
			}
			break wait
		}
	}
	// 主进程退出后再确认子孙都已退出。查不到进程表不能当成已经停下。
	for {
		t := procTable()
		if t != nil {
			tree.add(t, pgid)
			pgid = -1 // 后续只复查已认出的进程和子孙，避免进程组编号被复用
			if !tree.kill(t, syscall.SIGKILL) {
				return werr
			}
		}
		time.Sleep(time.Second)
	}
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

func signalProcess(pid int, sig syscall.Signal) {
	if err := syscall.Kill(pid, sig); err != nil && !errors.Is(err, syscall.ESRCH) {
		log.Printf("没能给进程 %d 发送停止信号 %v：%v", pid, sig, err)
	}
}

// kill 只给编号和启动时间都对得上的进程发信号，返回是否还有进程需要复查。
func (s procSet) kill(t map[int]procRow, sig syscall.Signal) bool {
	alive := false
	for pid, start := range s {
		if row, ok := t[pid]; ok && row.start == start && start != "" {
			alive = true
			signalProcess(pid, sig)
		}
	}
	return alive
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

// 有些版本仅在错误日志里提示需要确认的操作被跳过。只识别提示，不转发原文。
func agySkipped(tail string) bool {
	for _, line := range strings.Split(strings.ToLower(tail), "\n") {
		if (strings.Contains(line, "skipped") || strings.Contains(line, "skipping") || strings.Contains(line, "denied")) &&
			(strings.Contains(line, "approval") || strings.Contains(line, "tool") || strings.Contains(line, "action") || strings.Contains(line, "command")) {
			return true
		}
	}
	return false
}

// agyResult 只返回最后一次回答和固定提示。工具内容、错误原文都留在本机。
func agyResult(ctx context.Context, outPath string) (answer, warning, problem string) {
	f, err := os.Open(outPath)
	if err != nil {
		return "", "", "读不到 Antigravity 的回答"
	}
	defer f.Close()
	const limit = 64 << 20
	input := &io.LimitedReader{R: f, N: limit + 1}
	scanner := bufio.NewScanner(input)
	scanner.Buffer(make([]byte, 64<<10), 4<<20)
	problem = "Antigravity 没有给出最终结果，请在接活的电脑上检查是否已登录"
	for ctx.Err() == nil && scanner.Scan() {
		var ev struct {
			Event  string          `json:"event"`
			Result json.RawMessage `json:"result"`
		}
		if len(bytes.TrimSpace(scanner.Bytes())) == 0 {
			continue
		}
		if json.Unmarshal(scanner.Bytes(), &ev) != nil {
			// 有可能是最后一条结果被截断，不能继续沿用之前的回答。
			answer, warning, problem = "", "", "Antigravity 的输出不完整，没能确认最终结果"
			continue
		}
		if ev.Event != "result" {
			continue
		}
		var res struct {
			Status   string            `json:"status"`
			Response string            `json:"response"`
			Denied   []json.RawMessage `json:"denied_actions"`
			Skipped  []json.RawMessage `json:"skipped_actions"`
		}
		answer, warning = "", ""
		if json.Unmarshal(ev.Result, &res) != nil || res.Status != "SUCCESS" {
			problem = "Antigravity 没能完成这个活，请在接活的电脑上检查登录和操作权限"
			continue
		}
		answer = strings.TrimSpace(res.Response)
		if answer == "" {
			problem = "Antigravity 返回了空回答，请检查任务说明后再试"
			continue
		}
		problem = ""
		if n := len(res.Denied) + len(res.Skipped); n > 0 {
			warning = fmt.Sprintf("已返回结果，但部分操作没有执行：有 %d 项操作被跳过或拒绝，请核对实际完成的内容", n)
		}
	}
	if ctx.Err() != nil {
		return "", "", "没来得及确认 Antigravity 的结果"
	}
	if scanner.Err() != nil || input.N == 0 {
		return "", "", "Antigravity 的输出太长或读取中断，没能确认最终结果"
	}
	return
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

func (r *JobRunner) run(ctx, cleanup context.Context, j *Job) {
	// 超出收尾期限先报告失败，后台继续等退出，确认前保留进程记录、名额和项目占位。
	var pending <-chan struct{}
	defer func() {
		if pending != nil {
			<-pending
		}
	}()
	run := func(c *exec.Cmd) error {
		var err error
		pending, err = runPG(ctx, cleanup, c, r.track(j.ID))
		return err
	}
	var result, warning, changes string
	finish := func(code int, msg string) {
		r.mu.Lock()
		defer r.mu.Unlock()
		if msg != errStuck.Error() {
			msg = or(r.stopReason(ctx), msg)
		}
		now := time.Now()
		j.Result, j.Warning, j.Changes = result, warning, changes
		j.Finished, j.ExitCode, j.Error = &now, code, msg
		switch msg {
		case "被取消":
			j.Status = "canceled"
		case "":
			j.Status = "done"
		default:
			j.Status = "failed"
		}
		r.saveFinalLocked(j)
	}
	if why := r.stopReason(ctx); why != "" { // 拿到位置的同时被取消了
		finish(-1, why)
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
		finish(-1, "写日志失败："+err.Error())
		return
	}
	defer logf.Close()
	fmt.Fprintf(logf, "== %s 收到 %s 派来的活，用 %s（%s）\n", now.Format(time.RFC3339), j.FromName, j.Req.Agent, j.Req.Mode)
	env := cleanEnv("HIVELAN_JOB=" + j.ID) // 标记"正在接活"，接活的 agent 不能再往外派活

	if j.WorkKind != "project" {
		if err := os.MkdirAll(j.WorkDir, 0o700); err != nil {
			finish(-1, "建工作文件夹失败："+err.Error())
			return
		}
	}
	git := func(args ...string) error {
		c := exec.Command("git", args...)
		c.Dir, c.Env, c.Stdout, c.Stderr = j.WorkDir, env, logf, logf
		return run(c)
	}
	if j.WorkKind == "repo" {
		if err := git("clone", "--", j.Req.Repo, "."); err != nil {
			finish(-1, or(stuckMsg(err), r.stopReason(ctx), "git clone 失败：这台电脑能访问这个仓库吗？"))
			return
		}
		if j.Req.Commit != "" {
			if err := git("checkout", "--detach", j.Req.Commit); err != nil {
				finish(-1, or(stuckMsg(err), r.stopReason(ctx), "仓库里找不到版本 "+j.Req.Commit+"（还没推上去？）"))
				return
			}
		}
	}
	// 查版本和改动也要监管子进程，收尾超时后继续占住名额。
	gitOut := func(parent context.Context, args ...string) (string, error) {
		if _, err := os.Stat(filepath.Join(j.WorkDir, ".git")); err != nil {
			if os.IsNotExist(err) && j.WorkKind == "new" {
				return "", nil
			}
			return "", err
		}
		query, stop := context.WithTimeout(parent, 10*time.Second)
		defer stop()
		c := exec.Command("git", args...)
		var out gitOutput
		c.Dir, c.Env, c.Stdout, c.Stderr = j.WorkDir, env, &out, logf
		var err error
		pending, err = runPG(query, cleanup, c, r.track(j.ID))
		if err != nil {
			return "", err
		}
		return strings.TrimSpace(out.buf.String()), query.Err()
	}
	head, headErr := gitOut(ctx, "rev-parse", "HEAD")
	if errors.Is(headErr, errStuck) {
		finish(-1, errStuck.Error())
		return
	}
	if why := r.stopReason(ctx); why != "" {
		finish(-1, why)
		return
	}
	if j.Req.Commit != "" && !strings.HasPrefix(head, strings.ToLower(j.Req.Commit)) {
		finish(-1, "检出的版本和要求的不一致")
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
		// 两种模式都请求沙箱，实际限制取决于本机的版本、账号和设置。
		mode := "auto"
		if j.Req.Mode == "review" {
			mode = "plan"
		}
		cmd = exec.Command(findBin("agy"), "--input-format", "stream-json", "--output-format", "stream-json", "--mode", mode, "--sandbox")
		line, _ := json.Marshal(map[string]any{"event": "user", "message": map[string]string{"content": prompt}})
		prompt = string(line) + "\n" // 标准输入只能是一行一条 JSON
	}
	// 输出直接写文件（不用管道）：agent 退出后哪怕留下子进程占着输出，也不会卡住等待
	outPath := filepath.Join(r.dir, j.ID+".out")
	outF, err := os.OpenFile(outPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		finish(-1, "写日志失败："+err.Error())
		return
	}
	defer outF.Close()
	// 任务说明走标准输入（不放进命令行参数：别的程序用 ps 看不到，也不受参数长度限制）；读完就是结尾，agent 不会等输入
	cmd.Dir, cmd.Env, cmd.Stdin = j.WorkDir, env, strings.NewReader(prompt)
	cmd.Stdout, cmd.Stderr = outF, logf
	werr := run(cmd)
	if werr != nil && cmd.Process == nil { // 根本没启动起来
		finish(-1, or(r.stopReason(ctx), "启动 "+j.Req.Agent+" 失败："+werr.Error()))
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
	if errors.Is(werr, errStuck) {
		finish(code, errStuck.Error())
		return
	}
	var agyErr string
	if j.Req.Agent == "antigravity" {
		result, warning, agyErr = agyResult(cleanup, outPath)
		if agyErr == "" && warning == "" && cleanup.Err() == nil && agySkipped(tailFile(logf.Name(), 200)) {
			warning = "已返回结果，但部分操作没有执行：有操作被跳过或拒绝，请核对实际完成的内容"
		}
	} else if cleanup.Err() == nil {
		result = strings.TrimSpace(tailFile(outPath, 4000))
		if last := strings.TrimSpace(tailFile(lastMsg, 64<<10)); last != "" {
			result = last
		}
	}
	if len(result) > 20000 {
		result = "…" + result[len(result)-20000:]
	}
	changes, statusErr := gitOut(cleanup, "status", "--short")
	if statusErr != nil {
		changes = "没能检查改动，请在接活的电脑上查看"
	}
	if len(changes) > 4000 {
		changes = changes[:4000] + "\n…"
	}
	msg := stuckMsg(statusErr)
	if msg == "" && agyErr != "" {
		msg = agyErr
	}
	if msg == "" && werr != nil {
		msg = j.Req.Agent + " 出错退出（看日志）"
		if j.Req.Agent == "antigravity" {
			msg = "Antigravity 意外退出，请在接活的电脑上检查是否已登录"
		}
	}
	finish(code, msg)
}

// 只保存够显示的部分，其余输出继续读完，避免堵住 Git。
type gitOutput struct{ buf bytes.Buffer }

func (o *gitOutput) Write(p []byte) (int, error) {
	if n := 4096 - o.buf.Len(); n > 0 {
		o.buf.Write(p[:min(n, len(p))])
	}
	return len(p), nil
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
	if withLog && c.Req.Agent != "antigravity" { // 原始事件和诊断只留在接活电脑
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
