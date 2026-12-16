package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// 凭证只含路由、编号、时间、摘要和状态，不保存任务正文。详细列表淘汰时不动凭证。
type receipt struct {
	ID string `json:"id"`
	sentRec
}

func (d *Daemon) loadReceipts() {
	path := filepath.Join(stateDir(), "dispatch.log")
	head := filepath.Join(d.jobs.dir, "dispatch.head")
	// 无法证明中断位置时保留原件，旧编号只能查证，不能续派。
	// 新编号写入隔离的日志，不给旧账补签摘要。重启后始终沿用这本账。
	if absent(path+".new") && absent(head+".new") && absent(head+".new.proof") {
		d.openReceipts(path, head)
		if d.history.digest != "" {
			return
		}
	}
	d.isolated = true
	d.historyIncomplete = true
	d.openReceipts(path+".new", head+".new")
}

func (d *Daemon) openReceipts(path, head string) {
	d.sentTo = make(map[string]sentRec)
	fresh := d.jobs.fresh && d.jobs.indexErr == nil && absent(sentToPath()) && absent(sentDamagedPath())
	details := loadSentTo()
	var initial []byte
	creating := absent(path)
	if d.isolated || creating {
		for id, rec := range details {
			rec = rec.asImported()
			details[id] = rec
			if creating {
				b, _ := json.Marshal(receipt{id, rec})
				initial = append(append(initial, b...), '\n')
			}
		}
	}
	if err := d.history.open(path, head, fresh && !d.isolated, initial, func(line []byte) error {
		var v receipt
		if json.Unmarshal(line, &v) != nil || v.ID == "" {
			return errHistory
		}
		if v.Imported {
			d.historyIncomplete = true
		}
		if v.Void && (!v.Verified || v.Generation == "" && v.Install == "") {
			v.LegacyVoid = true
		}
		d.sentTo[v.ID] = v.sentRec
		return nil
	}); err != nil {
		return
	}
	// 旧程序可能只更新明细。只接纳新增编号或同一请求的单向进展；
	// 导入标记和增量一次提交，后续重启仍不能据缺号断言未派出。
	var delta []byte
	for id, old := range details {
		rec, ok := d.sentTo[id]
		if ok && rec.Imported {
			old = old.asImported()
		}
		if ok && rec.includes(old) {
			continue
		}
		if !reqIDRe.MatchString(id) || ok && !old.includes(rec) || old.JobID != "" && (old.Void || old.Conflict) {
			d.history.digest = ""
			return
		}
		old = old.asImported()
		line, _ := json.Marshal(receipt{id, old})
		delta = append(append(delta, line...), '\n')
		d.sentTo[id] = old
	}
	if len(delta) > 0 {
		d.historyIncomplete = true
		if d.history.appendLines(delta) != nil {
			d.history.digest = ""
			return
		}
	}
	for id, rec := range d.sentTo {
		d.indexPending(id, rec)
	}
}

func (d *Daemon) indexPending(id string, rec sentRec) {
	if !strings.HasPrefix(id, "web-") || rec.Sum == "" {
		return
	}
	// 已知属于其他安装的记录无法确认或放弃。早期无身份的未决记录仍须核对。
	if rec.pending() && d.installID != "" && (rec.Install == "" || rec.Install == d.installID) {
		d.webPending[rec.Sum] = id
	} else if d.webPending[rec.Sum] == id {
		delete(d.webPending, rec.Sum)
	}
}

// 旧版放弃可能凭空制造作废。脱离原凭证的明细只用于追查任务。
func (rec sentRec) asImported() sentRec {
	rec.Imported = true
	rec.LegacyVoid = rec.Void || rec.LegacyVoid
	rec.Verified = false
	rec.Generation = ""
	return rec
}

func (rec sentRec) includes(old sentRec) bool {
	return (old.Generation == "" || old.Generation == rec.Generation) && old.Computer == rec.Computer && old.From == rec.From &&
		old.Sum == rec.Sum && old.Body == rec.Body && old.Agent == rec.Agent &&
		(old.JobID == "" || rec.JobID == old.JobID) &&
		(!old.Conflict || rec.Conflict) && (!old.Void || rec.Void) && (!old.Gone || rec.Gone)
}

func (d *Daemon) sentLocked(id string) (sentRec, bool) {
	rec, ok := d.sentTo[id]
	return rec, ok
}

func (d *Daemon) mergeLocked(id string, next sentRec) sentRec {
	old, ok := d.sentLocked(id)
	if !ok || old.Reserved {
		return next
	}
	old.Gone = old.Gone || next.Gone
	if !old.Void && !old.Conflict {
		old.Conflict = next.Conflict
		if old.JobID == "" && !old.Conflict {
			old.JobID = next.JobID
			old.Void = next.Void && next.JobID == ""
		}
	}
	return old
}

type pendingRequest string

func (p pendingRequest) Error() string {
	return "同一个活还在等回执，请先确认原来的编号"
}

func (v sentRec) pending() bool {
	return !v.Reserved && v.Alias == "" && v.JobID == "" && !v.Void && !v.Conflict && !v.Gone
}

// 同号的派活、确认、放弃共用占位。网页从挑电脑之前就按摘要占位。
func (d *Daemon) beginRequest(id, sum string) (sentRec, bool, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if !reqIDRe.MatchString(id) {
		return sentRec{}, false, errors.New("request_id 格式不对")
	}
	if d.sending[id] {
		return sentRec{}, false, fmt.Errorf("正在处理这个编号，等几秒再确认%w", errMaybeSent)
	}
	if d.history.check() != nil {
		return sentRec{}, false, fmt.Errorf("%v%w", errHistory, errMaybeSent)
	}
	rec, ok := d.sentLocked(id)
	if rec.Alias != "" && sum != "" {
		return sentRec{}, false, pendingRequest(rec.Alias)
	}
	if sum != "" && strings.HasPrefix(id, "web-") && rec.Reserved && rec.Install == d.installID {
		original := d.webPending[sum]
		if original == "" {
			original = d.webSending[sum]
		}
		if original != "" {
			// 即使 409 正文中断，也能凭临时号找到原任务，不能把临时号确认成未派出。
			if err := d.saveReceiptLocked(id, sentRec{Install: d.installID, Alias: original, At: time.Now()}); err != nil {
				return sentRec{}, false, fmt.Errorf("%v%w", err, errMaybeSent)
			}
			return sentRec{}, false, pendingRequest(original)
		}
		d.webSending[sum] = id
	}
	d.sending[id] = true
	return rec, ok, nil
}

func (d *Daemon) endRequest(id string) {
	d.mu.Lock()
	delete(d.sending, id)
	for sum, active := range d.webSending {
		if active == id {
			delete(d.webSending, sum)
			break
		}
	}
	d.mu.Unlock()
}

// 即使派活凭证丢失，也先从接单端寻找正面证据。没有原路由时，
// 其他来源的同号任务可能来自另一台电脑，不能归给本机或换来源重发。
func (d *Daemon) recoverLocal(rid string) (Job, bool, error) {
	self := d.node.Status().SelfID
	r := d.jobs
	r.mu.Lock()
	defer r.mu.Unlock()
	owner := "local"
	found := false
	for key := range r.requests {
		from, id, ok := strings.Cut(key, "\x00")
		if !ok || id != rid {
			continue
		}
		if found || from != "local" && from != self {
			return Job{}, false, errHistory
		}
		owner, found = from, true
	}
	j, got, err := r.lookupLocked(owner, rid)
	if got {
		j.ComputerID = "local"
	}
	return j, got, err
}

// 安装身份与账本代次、后台进程分别管理。清空数据后不会继承旧浏览器的确认权限。
func installIdentity() string {
	path := filepath.Join(stateDir(), "install_id")
	if absent(path) {
		id := randHex(16)
		if publishLogFile(path, []byte(id)) != nil {
			return ""
		}
		return id
	}
	b, err := os.ReadFile(path)
	if err != nil || len(b) != 32 || !reqIDRe.Match(b) {
		return ""
	}
	return string(b)
}

func (d *Daemon) issueRequest(prefix string) (string, error) {
	switch prefix {
	case "web", "mcp", "cli", "pairtest":
	default:
		return "", errors.New("请求来源不对")
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	id := prefix + "-" + randHex(16)
	if _, ok := d.sentTo[id]; ok || d.installID == "" {
		return "", errHistory
	}
	if err := d.saveReceiptLocked(id, sentRec{Reserved: true, Install: d.installID, At: time.Now()}); err != nil {
		return "", err
	}
	return id, nil
}

func (c *localClient) newRequestID(prefix string) (string, error) {
	var out struct {
		ID string `json:"request_id"`
	}
	if err := c.call("POST", "/api/requests/new", map[string]string{"prefix": prefix}, &out); err != nil {
		return "", fmt.Errorf("未能登记新任务，请检查指挥电脑的 HiveLAN 是否已升级：%w", err)
	}
	if !strings.HasPrefix(out.ID, prefix+"-") || !reqIDRe.MatchString(out.ID) {
		return "", errHistory
	}
	return out.ID, nil
}

func (d *Daemon) recordsReady() bool {
	d.mu.Lock()
	ready := d.installID != "" && d.history.check() == nil
	d.mu.Unlock()
	r := d.jobs
	r.mu.Lock()
	defer r.mu.Unlock()
	return ready && r.indexErr == nil && unchanged(filepath.Join(r.dir, "requests.idx"), r.indexFile) && r.decisions.check() == nil
}

func checkSender(req JobRequest, generation string) error {
	if generation == "" || req.RequestID == "" {
		return errors.New("请先升级指挥电脑")
	}
	return nil
}

// 缺凭证只查正面证据。本机旧联网来源须有原文。只向在线、仍获授权的帮手查号，不发任务或作废请求。
func (d *Daemon) findPrevious(ctx context.Context, id string, req *DispatchRequest) (Job, bool) {
	j, got, err := d.recoverLocal(id)
	if got {
		if req == nil {
			return j, j.FromID == "local"
		}
		return j, computerKey(req.Computer) == "local" && bodySum(j.Req) == bodySum(req.JobRequest)
	}
	if err != nil || d.node.Status().SelfID == "" || req != nil && computerKey(req.Computer) == "local" {
		return Job{}, false
	}
	for _, p := range d.node.Peers() {
		if !p.Online || p.Stale || !d.cfg.canDispatchTo(p.ID) {
			continue
		}
		if req != nil && computerKey(req.Computer) != "auto" && req.Computer != p.ID && !strings.EqualFold(req.Computer, p.Name) {
			continue
		}
		old, ok, _ := d.askPeer(ctx, p.ID, id, false, "")
		if !ok {
			continue
		}
		if req != nil {
			body := req.JobRequest
			if body.Agent == "" || body.Agent == "auto" {
				body.Agent = old.Req.Agent
			}
			if bodySum(body) != bodySum(old.Req) {
				return Job{}, false
			}
		}
		return old, true
	}
	return Job{}, false
}
