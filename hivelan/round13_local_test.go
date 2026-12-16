package main

import (
	"errors"
	"testing"
	"time"
)

// 联网时给本机派活，派出凭证和接单索引都必须使用固定来源。
func TestLocalDispatchFixedOwner(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	d := newDaemon(cfg, NewNode(cfg), r)
	d.node.selfID = "A"
	req := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "本机", RequestID: issued(t, d, "web")}}
	j, err := d.dispatch(t.Context(), req)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	if j.FromID != "local" || d.sentTo[req.RequestID].From != "local" {
		t.Fatal("本机任务仍依赖联网身份")
	}
	d.node.selfID = "B"
	retry, err := d.submitTo(t.Context(), "local", req)
	if err != nil || retry.ID != j.ID || len(r.List("", 10)) != 1 {
		t.Fatalf("换身份后接单端没有按原编号去重：%v", err)
	}
}

// 模拟旧版已执行但未保存回执，重启后确认和重试都要先查旧来源。
func TestLocalLegacyOwnerAfterRestart(t *testing.T) {
	for _, op := range []string{"confirm", "retry"} {
		t.Run(op, func(t *testing.T) {
			r, cfg := setupRunner(t, "echo ok")
			d := newDaemon(cfg, NewNode(cfg), r)
			req := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "旧任务", RequestID: "web-old"}}
			rec := sentRec{Computer: "local", From: "A", Agent: req.Agent, Sum: reqSum(req), Body: bodySum(req.JobRequest), At: time.Now()}
			if err := d.rememberSent(req.RequestID, rec); err != nil {
				t.Fatal(err)
			}
			info := *readyInfo("test")
			info.local, info.ID = true, rec.From
			j, err := r.Submit(req.JobRequest, Caller{ID: rec.From}, info)
			if err != nil {
				t.Fatal(err)
			}
			waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
			d = newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
			if op == "confirm" {
				out, err := d.confirmRequest(t.Context(), req.RequestID)
				got, _ := out["job"].(Job)
				if err != nil || out["state"] != "sent" || got.ID != j.ID {
					t.Fatalf("离线重启后没找到旧任务：%v %v", out["state"], err)
				}
			} else {
				d.node.selfID = "B"
				got, err := d.dispatch(t.Context(), req)
				if err != nil || got.ID != j.ID || len(d.jobs.List("", 10)) != 1 {
					t.Fatalf("换身份重试没有找回原任务：%v", err)
				}
			}
		})
	}
}

func TestLocalLegacyOwnerMissingUncertain(t *testing.T) {
	r, cfg := setupRunner(t, "echo ok")
	d := newDaemon(cfg, NewNode(cfg), r)
	d.node.selfID = "B"
	req := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "旧任务", RequestID: "web-missing"}}
	rec := sentRec{Computer: "local", From: "A", Agent: req.Agent, Sum: reqSum(req), Body: bodySum(req.JobRequest), At: time.Now()}
	if err := d.rememberSent(req.RequestID, rec); err != nil {
		t.Fatal(err)
	}
	out, err := d.confirmRequest(t.Context(), req.RequestID)
	if err != nil || out["state"] != "uncertain" {
		t.Fatalf("旧来源查不到，仍应说不准：%v %v", out["state"], err)
	}
	if _, err := d.dispatch(t.Context(), req); !errors.Is(err, errMaybeSent) {
		t.Fatalf("旧来源查不到，重试必须保留编号：%v", err)
	}
	if d.sentTo[req.RequestID].Void || len(r.requests) != 0 || len(r.List("", 10)) != 0 {
		t.Fatal("说不准时不能作废或再次接单")
	}
	// 另一个来源的同号同内容任务也不能证明旧来源的执行结果。
	info := *readyInfo("test")
	info.local, info.ID = true, "local"
	other, err := r.Submit(req.JobRequest, Caller{ID: "local"}, info)
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, r, other.ID, func(j Job) bool { return !j.active() })
	out, err = d.confirmRequest(t.Context(), req.RequestID)
	if err != nil || out["state"] != "uncertain" || d.sentTo[req.RequestID].JobID != "" {
		t.Fatalf("不能把其他来源的同号任务当成原任务：%v %v", out["state"], err)
	}

	// 即使旧明细中已关联错误的任务编号，也不能靠编号跳过来源校验。
	rec.JobID = other.ID
	if err := d.rememberSent(req.RequestID, rec); err != nil {
		t.Fatal(err)
	}
	historyState(t, d, req.RequestID, "uncertain")
	if _, err := d.dispatch(t.Context(), req); !errors.Is(err, errMaybeSent) {
		t.Fatal(err)
	}
}
