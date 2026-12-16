package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
)

// 保留后台实际选中的电脑和全部回执字段，旧后台没给的才从原请求补。
type dispatchError map[string]any

func (e dispatchError) Error() string {
	b, _ := json.Marshal(e)
	return string(b)
}

func (e dispatchError) withRequest(req DispatchRequest) error {
	if e["request_id"] == nil {
		e["request_id"] = req.RequestID
	}
	if e["computer"] == nil {
		e["computer"] = or(req.Computer, "auto")
	}
	if e["unknown_request_id"] == true {
		// 无法判断是自编新号还是旧凭证丢失，换号建议只适用于新任务。
		e["retry_without_request_id_for_new_task"] = true
		e["hint"] = e["error"]
		return e
	}
	if e["state"] == "not_sent" {
		e["hint"] = "这个编号没有派出，新任务直接重新运行即可"
		return e
	}
	e["hint"] = "用同一个 request_id 和完全相同的原参数再确认（computer 用原来的值，不要换成 picked_computer），不要换编号"
	return e
}

func (c *localClient) dispatch(req DispatchRequest, j *Job) error {
	missing := dispatchError{"uncertain": true, "error": "没能收到完整回执，暂时无法确认是否已派出去"}
	body, _ := json.Marshal(req)
	r, err := http.NewRequest("POST", c.base+"/api/dispatch", bytes.NewReader(body))
	if err != nil {
		return err
	}
	r.Header.Set("X-HiveLAN-Token", c.token)
	r.Header.Set("Content-Type", "application/json")
	for k, v := range c.extra {
		r.Header.Set(k, v)
	}
	resp, err := c.hc.Do(r)
	if err != nil {
		return missing.withRequest(req)
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return missing.withRequest(req)
	}
	var e dispatchError
	if json.Unmarshal(b, &e) != nil {
		return missing.withRequest(req)
	}
	if e["uncertain"] == true {
		delete(e, "state")
		return e.withRequest(req)
	}
	if e["state"] == "not_sent" {
		if resp.StatusCode != 409 || e["request_id"] != req.RequestID {
			return missing.withRequest(req)
		}
		return e.withRequest(req)
	}
	if resp.StatusCode == http.StatusConflict {
		return missing.withRequest(req)
	}
	if resp.StatusCode != http.StatusOK {
		if msg, ok := e["error"].(string); ok && msg != "" {
			return fmt.Errorf("%s", msg)
		}
		return fmt.Errorf("%s", resp.Status)
	}
	if err := json.Unmarshal(b, j); err != nil || j.ID == "" {
		return missing.withRequest(req)
	}
	return nil
}
