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

// 首页只选一个入口。引导内的实时授权、试跑进度仍由 /api/pair 提供。
func homeAction(st ConfigData, net NetStatus, cs []Computer, pending []string, expired bool, bind string, awaiting bool) nextAction {
	if len(pending) > 0 {
		return nextAction{"confirm", "上个活可能已经在运行，先确认一下，避免重复派活。", "帮我确认", pending[0]}
	}
	if st.Role == "helper" {
		if bind == "ok" && st.Paused && !st.PairPending && !awaiting && net.State == "running" {
			return nextAction{"unpause", "这台帮手已暂停接活", "恢复接活", ""}
		}
		return nextAction{"helper", "帮手电脑", "", st.MainID}
	}
	if net.State != "running" {
		return nextAction{"network", "先让这台电脑上线", "去登录", ""}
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
	var helpers []Computer
	var paired *Computer
	for _, c := range cs {
		if c.Self || !c.Member && !inList(st.Helpers, c.ID) {
			continue
		}
		helpers = append(helpers, c)
		if p != nil && p.PairedID == c.ID {
			paired = &c
		} else if p != nil && !p.Hidden && !p.TestPassed {
			continue // 别的帮手需要重连时，仍可先完成当前引导
		}
		name := computerLabel(c)
		switch c.Bind {
		case "verify", "revoked":
			return nextAction{"reconnect", "需要重新连接", "重新连接" + name, c.ID}
		case "unknown":
			return nextAction{"checkPair", "暂时核对不了「" + name + "」的权限，请检查配对撤销记录能否读取。", "重新检查", c.ID}
		}
	}
	if p != nil && !p.TestPassed {
		if p.Hidden {
			return nextAction{"resume", "「" + p.PairedName + "」还没设置完", "继续设置", p.PairedID}
		}
		return nextAction{"setup", "继续设置", "", p.PairedID}
	}
	if len(helpers) == 0 {
		return nextAction{"start", "让另一台电脑帮你干活", "添加第一台帮手电脑", ""}
	}
	// 不把已加入、试跑通过或支持互派当作现在能接活。使用派活表单的默认参数。
	if paired != nil && !p.Hidden && !paired.NeedsUpgrade {
		if _, _, err := pick([]Computer{*paired}, &DispatchRequest{}); err == nil {
			return nextAction{"done", "「" + computerLabel(*paired) + "」已加入蜂巢", "复制派活说法", paired.ID}
		}
	}
	if _, _, err := pick(helpers, &DispatchRequest{}); err == nil {
		return nextAction{"dispatch", "有帮手可以接活", "派一个活", ""}
	}
	c := helpers[0]
	for _, h := range helpers {
		if h.Online && h.Info != nil {
			c = h
			break
		}
	}
	name := "「" + computerLabel(c) + "」"
	switch {
	case !c.Online || c.Info == nil:
		return nextAction{"offline", name + "暂时不在线", "打开帮手电脑，等待连接", c.ID}
	case c.Info.Paused:
		return nextAction{"paused", name + "已暂停接活，请在那台电脑上打开 HiveLAN。", "恢复接活", c.ID}
	case !c.Member || !c.Info.TrustsYou:
		return nextAction{"checkPair", name + "还没有允许这台电脑派活，已暂停派活，请检查配对。", "重新检查", c.ID}
	case c.NeedsUpgrade:
		return nextAction{"upgrade", "请在" + name + "上把 HiveLAN 升级到最新版。", "复制升级指令", c.ID}
	case c.Info.Running >= c.Info.MaxJobs:
		return nextAction{"checkPair", name + "正在忙，等它空下来再派。", "重新检查", c.ID}
	default:
		return nextAction{"recheck", "请在" + name + "上安装、开放并登录 Codex 或 Claude Code。", "重新检测", c.ID}
	}
}

func computerLabel(c Computer) string {
	if c.Info != nil && c.Info.Display != "" {
		return c.Info.Display
	}
	return strings.TrimPrefix(c.Name, hostPrefix)
}
