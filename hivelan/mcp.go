package main

// hivelan mcp：给 Claude Code / Codex 用的 MCP 工具（标准输入输出，JSON-RPC）。
// 它只是转发到本机的 HiveLAN 后台，所以先要 hivelan up。

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type rpcReq struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

const maxWait = 30 // 单次等待上限（秒）：要短于 agent 客户端的工具超时（Codex 默认 60 秒）

var mcpTools = []map[string]any{
	{
		"name":        "hivelan_computers",
		"description": "List the user's own computers connected through HiveLAN: online or not, whether each one allows this computer to send it work, which agents (codex, claude) are ready there, registered projects, and how busy it is.",
		"inputSchema": map[string]any{"type": "object", "properties": map[string]any{}},
		"annotations": map[string]any{"title": "List my computers", "readOnlyHint": true, "openWorldHint": false},
	},
	{
		"name": "hivelan_dispatch",
		"description": "Run a task with a coding agent on ANOTHER of the user's computers. Use it when the user asks to run something elsewhere, to offload heavy or long work, or to get an independent second opinion.\n" +
			"- The remote agent sees nothing from this conversation or this computer. Write a complete, self-contained prompt.\n" +
			"- Where it works: a fresh empty folder by default; 'repo' (+ optional 'commit') to clone a git repository at an exact version; or 'project' for a folder the other computer has registered. Uncommitted local changes are NOT sent: if they matter, tell the user and ask before you commit or push anything.\n" +
			"- mode='review' asks for an independent judgment. Codex and Claude use read-only review. Experimental Antigravity cannot guarantee read-only access. In review mode pass only the original question and materials. NEVER include your own conclusion, expected answer or opinion in the prompt, or the review is no longer independent.\n" +
			"- computer='auto' (default) picks the least busy OTHER computer and never silently falls back to this one.\n" +
			"Returns a job id immediately. Then call hivelan_job until the status is done/failed/canceled.",
		"inputSchema": map[string]any{"type": "object", "required": []string{"prompt"}, "properties": map[string]any{
			"prompt":               map[string]any{"type": "string", "description": "Complete instructions (task mode) or the original question and materials (review mode)."},
			"mode":                 map[string]any{"type": "string", "enum": []string{"task", "review"}, "description": "task (default) or review (independent, requests read-only access)."},
			"computer":             map[string]any{"type": "string", "description": "'auto' (default: least busy other computer), 'local', or a name/id from hivelan_computers."},
			"agent":                map[string]any{"type": "string", "enum": []string{"auto", "codex", "claude", "antigravity"}, "description": "Default auto."},
			"repo":                 map[string]any{"type": "string", "description": "Optional git URL to clone first (the other computer must be able to access it)."},
			"commit":               map[string]any{"type": "string", "description": "Optional commit to check out (requires repo). Use the exact commit you want tested."},
			"project":              map[string]any{"type": "string", "description": "Optional name of a project registered on the other computer (see hivelan_computers)."},
			"request_id":           map[string]any{"type": "string", "description": "Omit for new tasks. Only for uncertain results, use the returned request_id and keep all original arguments unchanged."},
			"allow_local_fallback": map[string]any{"type": "boolean", "description": "Only with computer='auto': run on this computer if no other computer can take it. Default false."},
		}},
		"annotations": map[string]any{"title": "Send a task to another computer", "readOnlyHint": false, "destructiveHint": true, "openWorldHint": true},
	},
	{
		"name":        "hivelan_job",
		"description": fmt.Sprintf("Get the status and result of a dispatched job. wait_seconds (0-%d, default 15) waits briefly for it to finish. If it is still running, call again with the same computer and id; do NOT dispatch the task again.", maxWait),
		"inputSchema": map[string]any{"type": "object", "required": []string{"computer", "id"}, "properties": map[string]any{
			"computer":     map[string]any{"type": "string", "description": "The computer value returned by hivelan_dispatch (a stable id, or 'local')."},
			"id":           map[string]any{"type": "string"},
			"wait_seconds": map[string]any{"type": "integer", "minimum": 0, "maximum": maxWait},
		}},
		"annotations": map[string]any{"title": "Check a job", "readOnlyHint": true, "openWorldHint": false},
	},
}

func runMCP() error {
	in := bufio.NewReaderSize(os.Stdin, 1<<20)
	enc := json.NewEncoder(os.Stdout)
	for {
		line, err := in.ReadBytes('\n')
		if len(strings.TrimSpace(string(line))) > 0 {
			var req rpcReq
			if json.Unmarshal(line, &req) != nil {
				_ = enc.Encode(map[string]any{"jsonrpc": "2.0", "id": nil, "error": map[string]any{"code": -32700, "message": "parse error"}})
			} else if len(req.ID) > 0 { // 没有 id 的是通知，不回复
				res, rerr := mcpHandle(req)
				msg := map[string]any{"jsonrpc": "2.0", "id": req.ID}
				if rerr != nil {
					msg["error"] = rerr
				} else {
					msg["result"] = res
				}
				_ = enc.Encode(msg)
			}
		}
		if err != nil {
			return nil
		}
	}
}

func mcpHandle(req rpcReq) (any, map[string]any) {
	switch req.Method {
	case "initialize":
		var p struct {
			ProtocolVersion string `json:"protocolVersion"`
		}
		_ = json.Unmarshal(req.Params, &p)
		if p.ProtocolVersion == "" {
			p.ProtocolVersion = "2025-06-18"
		}
		return map[string]any{
			"protocolVersion": p.ProtocolVersion,
			"capabilities":    map[string]any{"tools": map[string]any{}},
			"serverInfo":      map[string]any{"name": "hivelan", "version": version},
			"instructions":    "HiveLAN connects the user's own computers. Dispatch only when the user asks for it, or after asking the user first. Remote agents see nothing from here: give complete prompts. After dispatching, poll hivelan_job; never re-dispatch a running job.",
		}, nil
	case "ping":
		return map[string]any{}, nil
	case "tools/list":
		return map[string]any{"tools": mcpTools}, nil
	case "tools/call":
		var p struct {
			Name      string          `json:"name"`
			Arguments json.RawMessage `json:"arguments"`
		}
		if err := json.Unmarshal(req.Params, &p); err != nil {
			return nil, map[string]any{"code": -32602, "message": "bad params"}
		}
		text, err := mcpCall(p.Name, p.Arguments)
		if err != nil {
			if e, ok := err.(dispatchError); ok {
				return map[string]any{"content": []any{map[string]any{"type": "text", "text": e.Error()}}, "structuredContent": e, "isError": true}, nil
			}
			return map[string]any{"content": []any{map[string]any{"type": "text", "text": "Error: " + err.Error()}}, "isError": true}, nil
		}
		return map[string]any{"content": []any{map[string]any{"type": "text", "text": text}}}, nil
	}
	return nil, map[string]any{"code": -32601, "message": "method not found: " + req.Method}
}

// insideJob：这个 MCP 是不是被"正在接活的 agent"启动的。是的话不允许再往外派活（防止层层转派）。
func insideJob() bool {
	if os.Getenv("HIVELAN_JOB") != "" {
		return true
	}
	cfg, err := loadConfigOpt(false)
	if err != nil {
		return false
	}
	wd, _ := os.Getwd()
	wd, _ = filepath.EvalSymlinks(wd)
	jd, _ := filepath.EvalSymlinks(cfg.WorkDir)
	return jd != "" && (wd == jd || strings.HasPrefix(wd, jd+string(os.PathSeparator)))
}

func mcpCall(name string, args json.RawMessage) (string, error) {
	c, err := newLocalClient()
	if err != nil {
		return "", err
	}
	switch name {
	case "hivelan_computers":
		var s struct {
			Net       NetStatus  `json:"net"`
			Computers []Computer `json:"computers"`
		}
		if err := c.call("GET", "/api/status", nil, &s); err != nil {
			return "", err
		}
		if s.Net.State != "running" {
			return "HiveLAN is not connected yet (" + s.Net.State + "). Ask the user to run `hivelan open` and follow the page.", nil
		}
		var b strings.Builder
		for _, x := range s.Computers {
			fmt.Fprintf(&b, "- %s", x.Name)
			if x.Self {
				b.WriteString(" (this computer)")
			}
			if !x.Online || x.Info == nil {
				fmt.Fprintf(&b, ": offline. %s\n", x.Error)
				continue
			}
			i := x.Info
			fmt.Fprintf(&b, ": %s, %d CPUs, load %.1f, memory %.0f%%, %d/%d jobs", i.OS, i.CPUs, i.Load1, i.MemUsedPct, i.Running, i.MaxJobs)
			if len(i.Projects) > 0 {
				fmt.Fprintf(&b, ", projects: %s", strings.Join(i.Projects, ", "))
			}
			if i.Role == "main" {
				b.WriteString("; this is the user's main (commanding) computer: it sends work, never accepts it\n")
				continue
			}
			if !x.Self && !x.Member {
				b.WriteString("; not in your group (not paired): you cannot dispatch to it. To add a computer, the user clicks \"Add a computer\" in HiveLAN on the main computer\n")
				continue
			}
			if !i.TrustsYou {
				b.WriteString("; not available yet (its group list is still syncing; try again in a few seconds)\n")
				continue
			}
			b.WriteString("; agents:")
			for _, a := range i.Agents {
				st := "ready"
				if ok, why := i.ready(a.Name); !ok {
					st = "unavailable (" + why + ")"
				}
				fmt.Fprintf(&b, " %s=%s", a.Name, st)
			}
			b.WriteString("\n")
		}
		return b.String(), nil
	case "hivelan_dispatch":
		if insideJob() {
			return "", fmt.Errorf("this agent is itself running a HiveLAN job; dispatching further is not allowed")
		}
		var req DispatchRequest
		if err := json.Unmarshal(args, &req); err != nil {
			return "", err
		}
		if req.RequestID == "" {
			id, err := c.newRequestID("mcp")
			if err != nil {
				return "", err
			}
			req.RequestID = id
		}
		var j Job
		if err := c.dispatch(req, &j); err != nil {
			if _, ok := err.(dispatchError); ok {
				return "", err
			}
			return "", fmt.Errorf("%v (request_id=%s; if you retry, reuse it)", err, req.RequestID)
		}
		where := map[string]string{"new": "a fresh empty folder", "repo": "a clone of " + j.Req.Repo, "project": "registered project " + j.Req.Project}[j.WorkKind]
		if j.Head != "" {
			where += " at " + j.Head
		}
		return fmt.Sprintf("Dispatched to %s (agent %s, mode %s), working in %s.\ncomputer=%s id=%s request_id=%s\nNow call hivelan_job with exactly this computer and id.",
			j.Computer, j.Req.Agent, j.Req.Mode, where, j.ComputerID, j.ID, j.Req.RequestID), nil
	case "hivelan_job":
		var p struct {
			Computer string `json:"computer"`
			ID       string `json:"id"`
			Wait     *int   `json:"wait_seconds"`
		}
		if err := json.Unmarshal(args, &p); err != nil {
			return "", err
		}
		wait := 15
		if p.Wait != nil {
			wait = *p.Wait
		}
		if wait < 0 {
			wait = 0
		}
		if wait > maxWait {
			wait = maxWait
		}
		deadline := time.Now().Add(time.Duration(wait) * time.Second)
		for {
			var j Job
			if err := c.call("GET", "/api/jobs/"+url.PathEscape(p.Computer)+"/"+url.PathEscape(p.ID), nil, &j); err != nil {
				return "", fmt.Errorf("%v. The job may still be running there; try hivelan_job again later instead of re-dispatching", err)
			}
			if !j.active() || time.Now().After(deadline) {
				return formatJob(j), nil
			}
			time.Sleep(2 * time.Second)
		}
	}
	return "", fmt.Errorf("unknown tool %s", name)
}

func formatJob(j Job) string {
	var b strings.Builder
	if j.Warning != "" {
		fmt.Fprintf(&b, "⚠ WARNING（请务必转告用户，即使状态为 done） %s\n", j.Warning)
	}
	if j.SaveWarning != "" {
		fmt.Fprintf(&b, "⚠ %s（执行结果 %s）\n", j.SaveWarning, j.ExecutionStatus)
	}
	fmt.Fprintf(&b, "status: %s", j.Status)
	if j.Error != "" {
		fmt.Fprintf(&b, " (%s)", j.Error)
	}
	fmt.Fprintf(&b, "\ncomputer: %s\nagent: %s, mode: %s\nfolder on that computer: %s (%s)\n", j.Computer, j.Req.Agent, j.Req.Mode, j.WorkDir, j.WorkKind)
	if j.Head != "" {
		fmt.Fprintf(&b, "code version: %s\n", j.Head)
	}
	if j.Started != nil {
		end := time.Now()
		if j.Finished != nil {
			end = *j.Finished
		}
		fmt.Fprintf(&b, "elapsed: %s\n", end.Sub(*j.Started).Round(time.Second))
	}
	if j.active() {
		b.WriteString("Still working. Call hivelan_job again later (do not dispatch again).\n")
		if tail := lastLines(j.LogTail, 8); tail != "" {
			fmt.Fprintf(&b, "recent log:\n%s\n", truncate(tail, 1500))
		}
		return b.String()
	}
	if j.Changes != "" {
		fmt.Fprintf(&b, "changed files (stay on that computer):\n%s\n", j.Changes)
	}
	fmt.Fprintf(&b, "result:\n%s\n", j.Result)
	if j.Status != "done" {
		fmt.Fprintf(&b, "log tail:\n%s\n", truncate(lastLines(j.LogTail, 20), 2500))
	}
	return b.String()
}

func lastLines(s string, n int) string {
	ls := strings.Split(strings.TrimRight(s, "\n"), "\n")
	if len(ls) > n {
		ls = ls[len(ls)-n:]
	}
	return strings.Join(ls, "\n")
}
