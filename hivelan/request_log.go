package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"hash"
	"os"
	"path/filepath"
	"strconv"
)

// 两本只追加的账各有独立的校验文件。每次写入先同步日志再更新摘要。
// 独立见证先登记待写内容。只能续写完全吻合的事务，其他差异一律暂停。
// 同时回滚整个状态目录无法仅靠本机文件识别。
type requestLog struct {
	path, head, digest string
	complete, legacy   bool
	generation         string
	sum                hash.Hash
	file               os.FileInfo
}

var errHistory = errors.New("编号记录不完整，暂时说不准，请先核对任务记录")

func absent(path string) bool {
	_, err := os.Lstat(path)
	return os.IsNotExist(err)
}

func logDigest(b []byte) string {
	return fmt.Sprintf("%d %x\n", len(b), sha256.Sum256(b))
}

// 首次建账和升级用完整文件，日常写入只暂存增量。提交后只保留摘要。
type logWrite struct {
	Before  string
	After   string
	Replace bool
	Data    []byte
}

func syncLogFile(path string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	return errors.Join(f.Sync(), f.Close())
}

func publishLogFile(path string, b []byte) error {
	if err := writeFileAtomic(path, b, 0600); err != nil {
		return err
	}
	if err := syncLogFile(path); err != nil {
		return err
	}
	return syncLogFile(filepath.Dir(path))
}

func (l *requestLog) prepare(w logWrite) error {
	b, err := json.Marshal(w)
	if err != nil {
		return err
	}
	return publishLogFile(l.head+".proof", b)
}

// 中断时可能只写了半行，也可能只差最后的见证。拒绝任意拼接、截断及跨代恢复。
func (l *requestLog) finish(w logWrite) error {
	head, err := os.ReadFile(l.head)
	if err != nil && !(w.Before == "" && absent(l.head)) {
		return errHistory
	}
	b, err := os.ReadFile(l.path)
	if err != nil && !(w.Before == "" && absent(l.path)) {
		return errHistory
	}
	if len(w.Data) == 0 || w.After == "" || (string(head) != w.Before && string(head) != w.After) {
		return errHistory
	}
	if logDigest(b) != w.After {
		if string(head) != w.Before {
			return errHistory
		}
		if w.Replace {
			if logDigest(w.Data) != w.After || !(w.Before == "" && absent(l.path) || logDigest(b) == w.Before) {
				return errHistory
			}
			if err := publishLogFile(l.path, w.Data); err != nil {
				return err
			}
		} else {
			size, _, _ := bytes.Cut([]byte(w.Before), []byte(" "))
			n, err := strconv.Atoi(string(size))
			if err != nil || n < 0 || n > len(b) || logDigest(b[:n]) != w.Before ||
				!bytes.HasPrefix(w.Data, b[n:]) || logDigest(append(b[:n], w.Data...)) != w.After {
				return errHistory
			}
			f, err := os.OpenFile(l.path, os.O_WRONLY|os.O_APPEND, 0600)
			if err != nil {
				return err
			}
			_, err = f.Write(w.Data[len(b)-n:])
			if err = errors.Join(err, f.Close()); err != nil {
				return err
			}
		}
	}
	if err := syncLogFile(l.path); err != nil {
		return err
	}
	return l.seal(w.After)
}

func (l *requestLog) seal(after string) error {
	if err := publishLogFile(l.head, []byte(after)); err != nil {
		return err
	}
	return publishLogFile(l.head+".proof", []byte("ok "+after))
}

func (l *requestLog) commit(w logWrite) error {
	if err := l.prepare(w); err != nil {
		return err
	}
	return l.finish(w)
}

func (l *requestLog) open(path, head string, complete bool, initial []byte, replay func([]byte) error) error {
	*l = requestLog{path: path, head: head}
	proof, err := os.ReadFile(head + ".proof")
	switch {
	case err != nil && absent(head+".proof"):
		before := ""
		if !absent(path) || !absent(head) {
			// 只迁移有配套摘要的旧账。旧版的完整标记不足以证明从未回滚。
			b, e := os.ReadFile(path)
			h, e2 := os.ReadFile(head)
			header, rest, ok := bytes.Cut(b, []byte("\n"))
			if e != nil || e2 != nil || string(h) != logDigest(b) || !ok || (string(header) != "v1 true" && string(header) != "v1 false") {
				return errHistory
			}
			before, initial, complete = string(h), rest, false
		}
		b := append(fmt.Appendf(nil, "v2 %t %t %s\n", complete, before != "", randHex(16)), initial...)
		if err := l.commit(logWrite{before, logDigest(b), true, b}); err != nil {
			return err
		}
	case err != nil:
		return errHistory
	case !bytes.HasPrefix(proof, []byte("ok ")):
		var w logWrite
		if json.Unmarshal(proof, &w) != nil {
			return errHistory
		}
		if err := l.finish(w); err != nil {
			return err
		}
	}
	b, err := l.read()
	if err != nil {
		return err
	}
	header, rest, ok := bytes.Cut(b, []byte("\n"))
	if !ok {
		return errHistory
	}
	if _, err := fmt.Sscanf(string(header), "v2 %t %t %s", &l.complete, &l.legacy, &l.generation); err != nil || len(l.generation) != 32 {
		return errHistory
	}
	for len(rest) > 0 {
		var line []byte
		line, rest, ok = bytes.Cut(rest, []byte("\n"))
		if !ok || replay(line) != nil {
			return errHistory
		}
	}
	l.file, err = os.Stat(path)
	if err != nil || l.file.Size() != int64(len(b)) {
		return errHistory
	}
	l.sum = sha256.New()
	l.sum.Write(b)
	l.digest = fmt.Sprintf("%d %x\n", len(b), l.sum.Sum(nil))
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
	proof, err := os.ReadFile(l.head + ".proof")
	if err != nil || string(proof) != "ok "+string(head) {
		return nil, errHistory
	}
	return b, nil
}

// 启动时全量验账。运行中只核对文件身份、长度、修改时间和两个固定大小的摘要。
func unchanged(path string, before os.FileInfo) bool {
	now, err := os.Stat(path)
	return err == nil && before != nil && os.SameFile(before, now) && now.Size() == before.Size() && now.ModTime() == before.ModTime()
}

func (l *requestLog) check() error {
	if l.digest == "" || !unchanged(l.path, l.file) {
		return errHistory
	}
	head, err := os.ReadFile(l.head)
	if err != nil || string(head) != l.digest {
		return errHistory
	}
	proof, err := os.ReadFile(l.head + ".proof")
	if err != nil || string(proof) != "ok "+l.digest {
		return errHistory
	}
	return nil
}

func (l *requestLog) add(v any) error {
	line, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return l.appendLines(append(line, '\n'))
}

func (l *requestLog) appendLines(line []byte) error {
	if err := l.check(); err != nil {
		return err
	}
	// 只有中断恢复才读旧内容；写失败后本进程停用这本账，重启由 finish 恢复。
	size := l.file.Size() + int64(len(line))
	l.sum.Write(line)
	after := fmt.Sprintf("%d %x\n", size, l.sum.Sum(nil))
	w := logWrite{l.digest, after, false, line}
	l.digest = ""
	if err := l.prepare(w); err != nil {
		return err
	}
	f, err := os.OpenFile(l.path, os.O_WRONLY|os.O_APPEND, 0600)
	if err != nil {
		return err
	}
	_, err = f.Write(line)
	info, statErr := f.Stat()
	if err = errors.Join(err, statErr, f.Sync(), f.Close()); err != nil {
		return err
	}
	if !os.SameFile(l.file, info) || info.Size() != size {
		return errHistory
	}
	if err = l.seal(after); err != nil {
		return err
	}
	l.file, l.digest = info, after
	return nil
}
