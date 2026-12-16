package main

import (
	"strings"
	"time"
)

// Target 只给已有操作定位电脑或待确认编号，不包含邀请内容。
type nextAction struct {
	Kind   string `json:"kind"`
	Title  string `json:"title"`
	Button string `json:"button"`
	Target string `json:"target,omitempty"`
}

func (d *Daemon) recentExpiry() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return time.Since(d.expiredAt) < 2*time.Hour
}

// 机器的基本条件和 AI 的挑选顺序只在这里判定。登录不明时须同时点名电脑和 AI。
type capability struct {
	Mode     string   `json:"mode"`
	Agents   []string `json:"agents,omitempty"`
	Explicit []string `json:"explicit,omitempty"`
	Reason   string   `json:"reason,omitempty"`
	Action   string   `json:"action,omitempty"`
}

func (c Computer) capability() capability {
	i := c.Info
	unavailable := func(action, reason string) capability {
		return capability{Mode: "unavailable", Action: action, Reason: reason}
	}
	switch {
	case c.Bind == "verify" || c.Bind == "revoked":
		return unavailable("reconnect", "需要重新连接")
	case c.Bind == "unknown":
		return unavailable("checkPair", "暂时核对不了权限，请检查配对撤销记录能否读取")
	case !c.Online || c.Stale || i == nil:
		return unavailable("offline", "暂时不在线")
	case i.Role == "main":
		return unavailable("checkPair", "是指挥电脑，只派活、不接活")
	case !c.Self && !c.Member:
		return unavailable("checkPair", "和这台不在一个组里（没配对）")
	case !i.TrustsYou:
		return unavailable("checkPair", "还没有允许这台电脑派活，已暂停派活，请检查配对")
	case !c.Self && i.RequestGeneration == "":
		return unavailable("upgrade", "请升级这台帮手的 HiveLAN")
	case i.RecordsReady != nil && !*i.RecordsReady:
		return unavailable("checkPair", "任务记录异常，请检查磁盘空间和权限后重启 HiveLAN")
	case i.Paused:
		return unavailable("paused", "已暂停接活，请在帮手电脑上恢复接活")
	case i.Running >= i.MaxJobs:
		return unavailable("checkPair", "正忙，等它空下来再派")
	}
	var auto, explicit []string
	for _, name := range allAgents {
		if ok, _ := i.usable(name); !ok {
			continue
		}
		if i.agent(name).LoggedIn == "yes" && name != "antigravity" {
			auto = append(auto, name)
		} else {
			explicit = append(explicit, name)
		}
	}
	if len(auto) > 0 {
		return capability{Mode: "auto", Agents: auto, Explicit: explicit}
	}
	if len(explicit) > 0 {
		return capability{Mode: "explicit", Explicit: explicit, Reason: "请明确选择这台电脑和 AI（" + strings.Join(explicit, "、") + "）"}
	}
	return unavailable("recheck", "请在这台电脑上安装、开放并登录 AI")
}

// 首页只选一个入口。引导内的实时授权、试跑进度仍由 /api/pair 提供。
func homeAction(st ConfigData, net NetStatus, cs []Computer, pending []string, expired bool, bind string, awaiting bool) nextAction {
	if net.State == "needs_login" || st.Role != "helper" && net.State != "running" {
		return nextAction{"network", "先让这台电脑上线", "去登录", ""}
	}
	if len(pending) > 0 {
		return nextAction{"confirm", "上个活可能已经在运行，先确认一下，避免重复派活。", "帮我确认", pending[0]}
	}
	if st.Role == "helper" {
		if bind == "ok" && st.Paused && !st.PairPending && !awaiting && net.State == "running" {
			return nextAction{"unpause", "这台帮手已暂停接活", "恢复接活", ""}
		}
		return nextAction{"helper", "帮手电脑", "", st.MainID}
	}
	p := st.Pair
	if p != nil && p.PairedID == "" {
		if time.Now().Before(p.Expires) {
			return nextAction{"setup", "连接帮手电脑", "", ""}
		}
		expired = true
	}
	if expired {
		return nextAction{"expired", "邀请过期了", "重新生成邀请", ""}
	}
	var issue, manual nextAction
	auto := false
	for _, c := range cs {
		if c.Self || !c.Member && !inList(st.Helpers, c.ID) {
			continue
		}
		cap := c.capability()
		name := computerLabel(c)
		paired := p != nil && p.PairedID == c.ID && !p.Hidden
		switch cap.Mode {
		case "auto":
			if paired && p.TestPassed {
				return nextAction{"done", "「" + name + "」已加入蜂巢", "复制派活说法", c.ID}
			}
			auto = true
		case "explicit":
			manual = nextAction{"dispatch", "「" + name + "」" + cap.Reason, "派一个活", c.ID}
		default:
			if issue.Kind == "" || issue.Kind == "offline" || paired {
				button := map[string]string{"upgrade": "复制升级指令", "reconnect": "重新连接" + name, "offline": "打开帮手电脑，等待连接", "recheck": "重新检测"}[cap.Action]
				if button == "" {
					button = "重新检查"
				}
				issue = nextAction{cap.Action, "「" + name + "」" + cap.Reason, button, c.ID}
			}
		}
	}
	if p != nil && !p.Hidden && !p.TestPassed {
		if issue.Target == p.PairedID && (issue.Kind == "reconnect" || issue.Kind == "upgrade") {
			return issue
		}
		return nextAction{"setup", "继续设置", "", p.PairedID}
	}
	if auto {
		return nextAction{"dispatch", "有帮手可以接活", "派一个活", ""}
	}
	if manual.Kind != "" {
		return manual
	}
	if p != nil && p.Hidden && !p.TestPassed && issue.Kind != "reconnect" {
		return nextAction{"resume", "「" + p.PairedName + "」还没设置完", "继续设置", p.PairedID}
	}
	if issue.Kind != "" {
		return issue
	}
	return nextAction{"start", "让另一台电脑帮你干活", "添加第一台帮手电脑", ""}
}

func computerLabel(c Computer) string {
	if c.Info != nil && c.Info.Display != "" {
		return c.Info.Display
	}
	return strings.TrimPrefix(c.Name, hostPrefix)
}
