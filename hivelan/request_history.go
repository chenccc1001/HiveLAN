package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// 两本只追加的账各有独立的校验文件。每次写入先同步日志再更新摘要。
// 中途断电、半行、单独恢复旧日志或旧摘要，一律暂停核对，不能当成空账。
// 同时回滚整个状态目录无法仅靠本机文件识别。
type requestLog struct {
	path, head, digest string
	complete           bool
}

var errHistory = errors.New("编号记录不完整，暂时说不准，请先核对任务记录")

func absent(path string) bool {
	_, err := os.Lstat(path)
	return os.IsNotExist(err)
}

func logDigest(b []byte) string {
	return fmt.Sprintf("%d %x\n", len(b), sha256.Sum256(b))
}

func (l *requestLog) open(path, head string, complete bool, initial []byte, replay func([]byte) error) error {
	l.path, l.head = path, head
	if absent(path) && absent(head) {
		b := append(fmt.Appendf(nil, "v1 %t\n", complete), initial...)
		if err := writeFileAtomic(path, b, 0600); err != nil {
			return err
		}
		if err := writeFileAtomic(head, []byte(logDigest(b)), 0600); err != nil {
			return err
		}
	}
	b, err := l.read()
	if err != nil {
		return err
	}
	header, rest, ok := bytes.Cut(b, []byte("\n"))
	if !ok || (string(header) != "v1 true" && string(header) != "v1 false") {
		return errHistory
	}
	for len(rest) > 0 {
		var line []byte
		line, rest, ok = bytes.Cut(rest, []byte("\n"))
		if !ok || replay(line) != nil {
			return errHistory
		}
	}
	l.complete = string(header) == "v1 true"
	l.digest = logDigest(b)
	return nil
}

func (l *requestLog) read() ([]byte, error) {
	b, err := os.ReadFile(l.path)
	if err != nil {
		return nil, errHistory
	}
	head, err := os.ReadFile(l.head)
	if err != nil || string(head) != logDigest(b) || l.digest != "" && string(head) != l.digest {
		return nil, errHistory
	}
	return b, nil
}

func (l *requestLog) check() error {
	if l.digest == "" {
		return errHistory
	}
	_, err := l.read()
	return err
}

func (l *requestLog) add(v any) error {
	line, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return l.appendLines(append(line, '\n'))
}

func (l *requestLog) appendLines(line []byte) error {
	if l.digest == "" {
		return errHistory
	}
	b, err := l.read()
	if err != nil {
		return err
	}
	f, err := os.OpenFile(l.path, os.O_WRONLY|os.O_APPEND, 0600)
	if err != nil {
		return err
	}
	if _, err = f.Write(line); err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	digest := logDigest(append(b, line...))
	if err = writeFileAtomic(l.head, []byte(digest), 0600); err != nil {
		return err
	}
	l.digest = digest
	return l.check()
}

// 凭证只含路由、编号、时间、摘要和状态，不保存任务正文。详细列表淘汰时不动凭证。
type receipt struct {
	ID string `json:"id"`
	sentRec
}

func (d *Daemon) loadReceipts() {
	d.receipts = make(map[string]sentRec)
	path := filepath.Join(stateDir(), "dispatch.log")
	fresh := d.jobs.fresh && d.jobs.indexErr == nil && absent(sentToPath()) && absent(sentDamagedPath())
	d.sentTo = loadSentTo()
	var initial []byte
	if absent(path) {
		for id, rec := range d.sentTo {
			// 旧版放弃可能凭空制造作废，不能再据此回答没派过。
			if rec.Void {
				rec.LegacyVoid = true
				d.sentTo[id] = rec
			}
			b, _ := json.Marshal(receipt{id, rec})
			initial = append(append(initial, b...), '\n')
		}
	}
	if err := d.history.open(path, filepath.Join(d.jobs.dir, "dispatch.head"), fresh, initial, func(line []byte) error {
		var v receipt
		if json.Unmarshal(line, &v) != nil || v.ID == "" {
			return errHistory
		}
		d.receipts[v.ID] = v.sentRec
		return nil
	}); err != nil {
		return
	}
	// 明细可以落后于凭证，但若明细已有的终态从凭证中消失，可能是凭证被回滚。
	for id, old := range d.sentTo {
		rec, ok := d.receipts[id]
		if !ok || !rec.includes(old) {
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

func (rec sentRec) includes(old sentRec) bool {
	return old.Computer == rec.Computer && old.From == rec.From &&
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
