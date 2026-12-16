package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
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
	d.receipts = make(map[string]sentRec)
	fresh := d.jobs.fresh && d.jobs.indexErr == nil && absent(sentToPath()) && absent(sentDamagedPath())
	d.sentTo = loadSentTo()
	var initial []byte
	creating := absent(path)
	if d.isolated || creating {
		for id, rec := range d.sentTo {
			rec = rec.asImported()
			d.sentTo[id] = rec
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
		if v.Void && !v.Verified {
			v.LegacyVoid = true
		}
		d.receipts[v.ID] = v.sentRec
		return nil
	}); err != nil {
		return
	}
	// 旧程序可能只更新明细。只接纳新增编号或同一请求的单向进展；
	// 导入标记和增量一次提交，后续重启仍不能据缺号断言未派出。
	var delta []byte
	for id, old := range d.sentTo {
		rec, ok := d.receipts[id]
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
		d.receipts[id] = old
	}
	if len(delta) > 0 {
		d.historyIncomplete = true
		if d.history.appendLines(delta) != nil {
			d.history.digest = ""
			return
		}
	}
	for id, rec := range d.receipts {
		if _, ok := d.sentTo[id]; ok || rec.JobID == "" {
			d.sentTo[id] = rec
		}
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
	if !ok {
		rec, ok = d.receipts[id]
	}
	return rec, ok
}

func (d *Daemon) mergeLocked(id string, next sentRec) sentRec {
	old, ok := d.sentLocked(id)
	if !ok {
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

func (v sentRec) pending() bool { return v.JobID == "" && !v.Void && !v.Conflict && !v.Gone }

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
	if sum != "" && strings.HasPrefix(id, "web-") && !ok {
		for k, s := range d.webSending {
			if s == sum {
				return sentRec{}, false, pendingRequest(k)
			}
		}
		for k, v := range d.sentTo {
			if strings.HasPrefix(k, "web-") && v.pending() && v.Sum == sum {
				return sentRec{}, false, pendingRequest(k)
			}
		}
		d.webSending[id] = sum
	}
	d.sending[id] = true
	return rec, ok, nil
}

func (d *Daemon) endRequest(id string) {
	d.mu.Lock()
	delete(d.sending, id)
	delete(d.webSending, id)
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

// 历史有缺口时，只接收本次启动后生成的新编号。已登记的重试始终查原凭证。
func (d *Daemon) canStart(id string) bool {
	if d.history.complete && !d.historyIncomplete && absent(sentDamagedPath()) && !sentDamagedMem.Load() {
		return true
	}
	_, tail, ok := strings.Cut(id, "-")
	return ok && d.requestEpoch != "" && strings.HasPrefix(tail, d.requestEpoch+"-")
}

func (c *localClient) newRequestID(prefix string) string {
	var s struct {
		Epoch string `json:"request_epoch"`
	}
	if c.call("GET", "/api/status", nil, &s) == nil && s.Epoch != "" {
		prefix += "-" + s.Epoch
	}
	return prefix + "-" + randHex(8)
}
