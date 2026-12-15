package main

// hivelan mcp：给 Claude Code / Codex 用的 MCP 工具（标准输入输出，JSON-RPC）。
// 它只是转发到本机的 hivelan 后台，所以先要 hivelan up。

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"strings"
	"time"
)

type rpcReq struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

var mcpTools = []map[string]any{
	{
		"name":        "hivelan_computers",
		"description": "List the user's own computers connected through HiveLAN: online or not, how busy (CPU, memory, running jobs), and which coding agents (codex, claude) each can run. Call this before dispatching if you need to choose a computer.",
		"inputSchema": map[string]any{"type": "object", "properties": map[string]any{}},
	},
	{
		"name": "hivelan_dispatch",
		"description": "Send a task to a coding agent on another of the user's computers (or pick the least busy automatically). The remote agent works in a fresh folder unless 'repo' (git URL it will clone) or 'dir' (existing folder on that computer) is given. " +
			"The remote agent cannot see this conversation or local files: write a complete, self-contained prompt. Returns a job id; then call hivelan_job to wait for the result.",
		"inputSchema": map[string]any{"type": "object", "required": []string{"prompt"}, "properties": map[string]any{
			"prompt":   map[string]any{"type": "string", "description": "Complete instructions for the remote agent."},
			"computer": map[string]any{"type": "string", "description": "Computer name from hivelan_computers, or 'auto' (default) for the least busy other computer."},
			"agent":    map[string]any{"type": "string", "enum": []string{"auto", "codex", "claude"}, "description": "Which agent to run there. Default auto."},
			"repo":     map[string]any{"type": "string", "description": "Optional git URL to clone into the job folder first."},
			"dir":      map[string]any{"type": "string", "description": "Optional existing folder on that computer to work in."},
		}},
	},
	{
		"name":        "hivelan_job",
		"description": "Get the status and result of a dispatched job. Set wait_seconds (up to 600) to block until the job finishes or the time runs out.",
		"inputSchema": map[string]any{"type": "object", "required": []string{"computer", "id"}, "properties": map[string]any{
			"computer":     map[string]any{"type": "string"},
			"id":           map[string]any{"type": "string"},
			"wait_seconds": map[string]any{"type": "integer", "minimum": 0, "maximum": 600},
		}},
	},
}

func runMCP() error {
	in := bufio.NewReaderSize(os.Stdin, 1<<20)
	out := json.NewEncoder(os.Stdout)
	for {
		line, err := in.ReadBytes('\n')
		if len(strings.TrimSpace(string(line))) > 0 {
			var req rpcReq
			if json.Unmarshal(line, &req) != nil {
				_ = out.Encode(map[string]any{"jsonrpc": "2.0", "id": nil, "error": map[string]any{"code": -32700, "message": "parse error"}})
			} else if len(req.ID) > 0 { // 没有 id 的是通知，不回复
				res, rerr := mcpHandle(req)
				msg := map[string]any{"jsonrpc": "2.0", "id": req.ID}
				if rerr != nil {
					msg["error"] = rerr
				} else {
					msg["result"] = res
				}
				_ = out.Encode(msg)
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
			"instructions":    "HiveLAN connects the user's own computers. Use it to run work on another computer: heavy builds, tests, long tasks, or parallel tasks. Dispatched agents see nothing from here, so give complete prompts.",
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
			return map[string]any{"content": []any{map[string]any{"type": "text", "text": "Error: " + err.Error()}}, "isError": true}, nil
		}
		return map[string]any{"content": []any{map[string]any{"type": "text", "text": text}}}, nil
	}
	return nil, map[string]any{"code": -32601, "message": "method not found: " + req.Method}
}

func mcpCall(name string, args json.RawMessage) (string, error) {
	c, err := newLocalClient()
	if err != nil {
		return "", err
	}
	switch name {
	case "hivelan_computers":
		var s struct {
			LoggedIn  bool       `json:"logged_in"`
			Computers []Computer `json:"computers"`
		}
		if err := c.call("GET", "/api/status", nil, &s); err != nil {
			return "", err
		}
		if !s.LoggedIn {
			return "HiveLAN is not logged in yet. Ask the user to open http://127.0.0.1:7788 and log in.", nil
		}
		var b strings.Builder
		for _, x := range s.Computers {
			fmt.Fprintf(&b, "- %s", x.Name)
			if x.Self {
				b.WriteString(" (this computer)")
			}
			if !x.Online || x.Info == nil {
				fmt.Fprintf(&b, ": offline %s\n", x.Error)
				continue
			}
			i := x.Info
			fmt.Fprintf(&b, ": %s, %d CPUs, load %.1f, memory %.0f%% of %.0f GB, %d/%d jobs running; agents:",
				i.OS, i.CPUs, i.Load1, i.MemUsedPct, i.MemTotalGB, i.Running, i.MaxJobs)
			for _, a := range i.Agents {
				st := "ready"
				if ok, why := i.usable(a.Name); !ok {
					st = "unavailable (" + why + ")"
				}
				fmt.Fprintf(&b, " %s=%s", a.Name, st)
			}
			b.WriteString("\n")
		}
		return b.String(), nil
	case "hivelan_dispatch":
		var req DispatchRequest
		if err := json.Unmarshal(args, &req); err != nil {
			return "", err
		}
		var j Job
		if err := c.call("POST", "/api/dispatch", req, &j); err != nil {
			return "", err
		}
		return fmt.Sprintf("Dispatched. computer=%s id=%s agent=%s folder=%s\nCall hivelan_job with this computer and id (wait_seconds up to 600) to get the result.",
			j.Computer, j.ID, j.Req.Agent, j.WorkDir), nil
	case "hivelan_job":
		var p struct {
			Computer string `json:"computer"`
			ID       string `json:"id"`
			Wait     int    `json:"wait_seconds"`
		}
		if err := json.Unmarshal(args, &p); err != nil {
			return "", err
		}
		if p.Wait > 600 {
			p.Wait = 600
		}
		deadline := time.Now().Add(time.Duration(p.Wait) * time.Second)
		var j Job
		for {
			if err := c.call("GET", "/api/jobs/"+url.PathEscape(p.Computer)+"/"+url.PathEscape(p.ID), nil, &j); err != nil {
				return "", err
			}
			if j.Status != "running" && j.Status != "queued" || time.Now().After(deadline) {
				break
			}
			time.Sleep(3 * time.Second)
		}
		var b strings.Builder
		fmt.Fprintf(&b, "status: %s", j.Status)
		if j.Error != "" {
			fmt.Fprintf(&b, " (%s)", j.Error)
		}
		fmt.Fprintf(&b, "\ncomputer: %s\nfolder on that computer: %s\n", j.Computer, j.WorkDir)
		if j.Status == "running" || j.Status == "queued" {
			fmt.Fprintf(&b, "Still working. Recent log:\n%s\n", truncate(j.LogTail, 3000))
			return b.String(), nil
		}
		if j.Changes != "" {
			fmt.Fprintf(&b, "changed files:\n%s\n", j.Changes)
		}
		fmt.Fprintf(&b, "result:\n%s\n", j.Result)
		if j.Status != "done" {
			fmt.Fprintf(&b, "log tail:\n%s\n", truncate(j.LogTail, 3000))
		}
		return b.String(), nil
	}
	return "", fmt.Errorf("unknown tool %s", name)
}
