package main

import (
	"encoding/json"
	"errors"
	"os"
	"strings"
)

var errDamagedRevoked = errors.New("撤销记录损坏，已暂停授权。运行 ~/.local/bin/hivelan reset-pairings 归档原件并清空本机全部配对")

func writableRevoked() error {
	s, err := os.Lstat(revokedPath())
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	if !s.Mode().IsRegular() || s.Mode().Perm()&0200 == 0 {
		return os.ErrPermission
	}
	return nil
}

// 同时兼容旧版逐项撤销与完整解除意图。未知或残缺的记录不能当作空白略过。
func readRevocation(line string, m map[string]bool) bool {
	f := strings.Split(line, " ")
	switch f[0] {
	case "helper", "paired", "unpaired":
		if len(f) != 3 || f[1] == "" || f[2] == "" {
			return false
		}
	case "grant", "mesh-record":
		if len(f) != 2 || f[1] == "" {
			return false
		}
	case "reset":
		if len(f) != 2 || len(f[1]) != 32 || !hexRe.MatchString(f[1]) || m["reset"] {
			return false
		}
		m["reset"] = true
	case "leave":
		var intent unpairIntent
		if json.Unmarshal([]byte(strings.TrimPrefix(line, "leave ")), &intent) != nil || (intent.Reason != manualUnpair && intent.Reason != autoUnpair) {
			return false
		}
		if intent.Current.MainID != "" {
			m[intent.Current.key()] = true
		}
		if intent.Reason == manualUnpair && intent.Candidate.MainID != "" {
			m[intent.Candidate.key()] = true
		}
	default:
		return false
	}
	m[line] = true
	return true
}

func (c *ConfigData) resetPairings(id string) {
	resetHelper(c)
	c.PairReset, c.Pair, c.Helpers, c.MeshPeers = id, nil, nil, nil
}

// 只处理确实损坏的撤销文件，临时权限问题和正常文件都不允许重置。
// 原件归档成功后先清设置，最后原子发布。中途退出时损坏文件仍会阻止旧授权。
func (d *Daemon) resetPairings() error {
	c := d.cfg
	c.mu.Lock()
	defer c.mu.Unlock()
	revokedMu.Lock()
	defer revokedMu.Unlock()
	b, err := readRevokedFile()
	if err != nil {
		return err
	}
	if _, _, err = parseRevoked(b); !errors.Is(err, errDamagedRevoked) {
		return errors.New("未确认撤销记录损坏，保留现有配对")
	}
	if err = writableRevoked(); err != nil {
		return err
	}
	id := randHex(16)
	if err = writeFileDurable(revokedPath()+".damaged-"+id, b, 0600); err != nil {
		return err
	}
	var next strings.Builder
	next.WriteString("reset " + id + "\n")
	// 只沿用完整的撤销记录，不从残缺文件中恢复任何授权。
	for _, line := range strings.SplitAfter(string(b), "\n") {
		if strings.HasSuffix(line, "\n") && !strings.HasPrefix(line, "paired ") && !strings.HasPrefix(line, "reset ") && readRevocation(strings.TrimSuffix(line, "\n"), map[string]bool{}) {
			next.WriteString(line)
		}
	}
	if c.MainID != "" {
		next.WriteString(unpairRequest{c.MainID, c.BoundSID}.key() + "\n")
	}
	if i := c.Invite; i != nil {
		next.WriteString(unpairRequest{i.MainID, i.SID}.key() + "\n")
	}
	if c.MeshGrant != "" {
		next.WriteString("grant " + c.MeshGrant + "\n")
	}
	clean := c.ConfigData
	clean.resetPairings(id)
	if err = saveData(&clean); err != nil {
		return err
	}
	c.resetPairings(id)
	return writeFileDurable(revokedPath(), []byte(next.String()), 0600)
}
