package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestVoidJournalRestoresOlderIndex(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	idx := filepath.Join(r.dir, "requests.idx")
	if !r.fresh || r.indexErr != nil {
		t.Fatal("首次启动应当能正常核对编号", r.indexErr)
	}
	before, err := os.ReadFile(idx)
	if err != nil {
		t.Fatal(err)
	}
	if _, got, err := r.VoidRequest("A", "late"); err != nil || got {
		t.Fatal("作废失败", err)
	}
	if err := os.WriteFile(idx, before, 0600); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		r = NewJobRunner(cfg)
		if _, _, err := r.LookupRequest("A", "late"); !errors.Is(err, errVoided) || r.fresh {
			t.Fatal("旧备份不应让编号复活", err)
		}
		if _, got, err := r.LookupRequest("B", "late"); err != nil || got {
			t.Fatal("别的来源不受影响", err)
		}
		if _, err := r.Submit(JobRequest{Agent: "codex", Prompt: "迟到", RequestID: "late"}, Caller{ID: "A"}, *readyInfo("test")); !errors.Is(err, errVoided) {
			t.Fatal("迟到的提交应被拒绝", err)
		}
	}
	b, err := os.ReadFile(idx)
	var rebuilt map[string]string
	if err != nil || json.Unmarshal(b, &rebuilt) != nil || rebuilt[requestKey("A", "late")] != voidMark {
		t.Fatal("恢复的作废记录应重新写入索引")
	}
}

func TestVoidJournalMissingIndexPauses(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	if _, _, err := r.VoidRequest("A", "late"); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(filepath.Join(r.dir, "requests.idx")); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		r = NewJobRunner(cfg)
		if r.requests[requestKey("A", "late")] != voidMark || r.indexErr == nil {
			t.Fatal("应当保留已知作废编号，暂停所有核对")
		}
		if _, _, err := r.LookupRequest("A", "late"); err == nil || errors.Is(err, errVoided) {
			t.Fatal("索引丢失，查单不能下结论")
		}
		if _, _, err := r.VoidRequest("A", "other"); err == nil {
			t.Fatal("索引丢失，不能确认作废")
		}
	}
}

func TestVoidJournalIntegrity(t *testing.T) {
	for _, mode := range []string{"rollback", "partial", "missing", "head"} {
		t.Run(mode, func(t *testing.T) {
			r, cfg := setupRunner(t, "echo ok")
			file := r.decisions.path
			before, err := os.ReadFile(file)
			if err != nil {
				t.Fatal(err)
			}
			if _, _, err := r.VoidRequest("A", "late"); err != nil {
				t.Fatal(err)
			}
			after, err := os.ReadFile(file)
			if err != nil || !bytes.HasPrefix(after, before) || len(after) <= len(before) {
				t.Fatal("作废日志必须追加写入")
			}
			switch mode {
			case "rollback":
				err = os.WriteFile(file, before, 0600)
			case "partial":
				err = os.WriteFile(file, after[:len(after)-1], 0600)
			case "missing":
				err = os.Remove(file)
			case "head":
				err = os.Remove(r.decisions.head)
			}
			if err != nil {
				t.Fatal(err)
			}
			for _, runner := range []*JobRunner{r, NewJobRunner(cfg)} {
				if _, _, err := runner.VoidRequest("A", "other"); err == nil {
					t.Fatal("损坏期间不能继续确认作废")
				}
			}
		})
	}
}

func TestVoidJournalJobsDirectoryLost(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	if _, _, err := r.VoidRequest("A", "late"); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(r.dir, r.dir+".backup"); err != nil {
		t.Fatal(err)
	}
	r = NewJobRunner(cfg)
	if _, _, err := r.VoidRequest("A", "other"); err == nil || r.indexErr == nil {
		t.Fatal("整个任务目录丢失不能当成首次启用")
	}
}

func TestVoidJournalIndexWriteFailed(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	idx := filepath.Join(r.dir, "requests.idx")
	if err := os.Rename(idx, idx+".backup"); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(idx, 0700); err != nil {
		t.Fatal(err)
	}
	// 模拟编号已核对，刚写好作废日志时索引更新失败。
	if err := r.commitDecision(requestKey("A", "late"), voidMark); err == nil || r.indexErr == nil {
		t.Fatal("索引写入失败不能回答成功")
	}
	if err := os.Remove(idx); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(idx+".backup", idx); err != nil {
		t.Fatal(err)
	}
	if _, _, err := r.VoidRequest("A", "other"); err == nil {
		t.Fatal("索引写入失败，重启核对前必须暂停")
	}
	if _, _, err := NewJobRunner(cfg).LookupRequest("A", "late"); !errors.Is(err, errVoided) {
		t.Fatal("重启后应重放已写好的作废日志", err)
	}
}

func TestVoidJournalLegacyAndAccepted(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	cfg := tcfg(ConfigData{})
	idx := filepath.Join(jobsDir(), "requests.idx")
	legacy, _ := json.Marshal(map[string]string{requestKey("A", "old"): voidMark})
	if err := writeFileAtomic(idx, legacy, 0600); err != nil {
		t.Fatal(err)
	}
	r := NewJobRunner(cfg)
	if r.indexErr != nil {
		t.Fatal(r.indexErr)
	}
	j := Job{ID: "example", FromID: "A", Req: JobRequest{RequestID: "accepted"}, Status: "done"}
	if err := r.reserveAndSaveLocked(j); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(filepath.Join(r.dir, j.ID+".json")); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(idx, []byte("{}"), 0600); err != nil {
		t.Fatal(err)
	}
	r = NewJobRunner(cfg)
	if _, _, err := r.LookupRequest("A", "old"); !errors.Is(err, errVoided) {
		t.Fatal("升级时应补记旧作废编号", err)
	}
	if _, _, err := r.VoidRequest("A", "accepted"); err == nil || errors.Is(err, errVoided) {
		t.Fatal("已经接单但任务文件消失，不能说没收到")
	}
}
