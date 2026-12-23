// 把真实 Tailscale 状态变成替身 API 的设备列表。
import { readFileSync } from 'node:fs';

const { Self, Peer } = JSON.parse(readFileSync(0, 'utf8'));
const devices = [Self, ...Object.values(Peer ?? {})].map(peer => ({
  addresses: peer.TailscaleIPs,
  hostname: peer.HostName,
  nodeId: String(peer.ID),
}));
console.log(JSON.stringify({ devices }));
console.log(200);
