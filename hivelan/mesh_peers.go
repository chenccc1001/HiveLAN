package main

import "log"

// 只保存在指挥电脑，不随名单下发。关闭尝试只用于决定补发版本，不能替代摘要确认。
type meshPeer struct {
	SID      string `json:"sid"`
	Grant    bool   `json:"grant"`
	CloseVer int64  `json:"close_ver,omitempty"`
}

func meshCapable(st ConfigData, id, sid string) bool {
	m := st.MeshPeers[id]
	return sid != "" && m.SID == sid && m.Grant
}

func (st *ConfigData) setMeshPeer(id string, m meshPeer) {
	if st.MeshPeers == nil {
		st.MeshPeers = make(map[string]meshPeer)
	}
	st.MeshPeers[id] = m
}

// 一轮下发共用同一份能力记录。离线沿用这次绑定的证据，旧绑定或尚未核实的设备不进入开启名单。
func (d *Daemon) rememberMeshPeers(peers []*PeerView) {
	d.meshMu.Lock()
	defer d.meshMu.Unlock()
	st := d.cfg.snapshot()
	changes := make(map[string]meshPeer)
	for _, p := range peers {
		i := p.Info
		if !p.Online || p.Stale || i == nil || !inList(st.Helpers, p.ID) {
			continue
		}
		sid := sidOf(st.Helpers, p.ID)
		if sid == "" || replacementSID(st, p.ID) != "" {
			continue
		}
		grant := i.GrantProto && matchesBinding(sid, i)
		if m := st.MeshPeers[p.ID]; m.SID != sid || m.Grant != grant {
			changes[p.ID] = meshPeer{SID: sid, Grant: grant}
		}
	}
	if len(changes) == 0 {
		return
	}
	err := d.cfg.update(func(c *ConfigData) error {
		bump := c.Mesh && len(c.MeshPeers) > 0
		changed := false
		for id, m := range changes {
			if sidOf(c.Helpers, id) == m.SID {
				changed = changed || c.MeshPeers[id].Grant != m.Grant
				c.setMeshPeer(id, m)
			}
		}
		// 初次升级时按 prepareGroup 对照已有摘要。此后升级或降级会改变其它帮手的名单。
		if bump && changed {
			c.GroupVer = d.effVer(*c) + 1
		}
		return nil
	})
	if err != nil && d.meshOn(st) {
		d.blockMesh(st, 0)
		log.Print("帮手版本信息没保存，已暂停互派。请检查磁盘空间后重新打开互派")
	}
}

func (d *Daemon) rememberLegacyClose(st ConfigData, p *PeerView, ver int64) {
	d.mu.Lock()
	if d.legacyClose == nil {
		d.legacyClose = make(map[string]int64)
	}
	d.legacyClose[closeKey(st, p)] = ver
	d.mu.Unlock()
	sid := helperSID(st, p)
	if m := st.MeshPeers[p.ID]; m.SID == sid && m.CloseVer == ver {
		return
	}
	if err := d.cfg.update(func(c *ConfigData) error {
		if !inList(c.Helpers, p.ID) || helperSID(*c, p) != sid {
			return errStalePage
		}
		m := c.MeshPeers[p.ID]
		if m.Grant || (m.SID == sid && m.CloseVer > ver) {
			return errStalePage
		}
		c.setMeshPeer(p.ID, meshPeer{SID: sid, CloseVer: ver})
		return nil
	}); err != nil {
		log.Print("旧帮手关闭版本尚未保存，仍将补发关闭名单")
	}
}
