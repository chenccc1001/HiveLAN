# 第十三轮合并审查

**建议先暂停批量升级和开放互派。** 本轮找到了四个会重复执行、误报未派出或恢复旧权限的 P0。最短反例只需恢复派活侧三份旧文件，接活侧还能查到已完成，网页确认却会把同一编号永久写成作废。

审查范围为 `bd83c16..bbb2581`，含 `8538597` 的派活、安装、网页及测试，以及追加的配对合并。下文 Go 和网页行号以 `bbb2581` 的 `hivelan/` 为根。按第十三轮清单复查，包含尚未解决的旧问题。P0 阻断发布，P1 会误导操作、丢失用户决定或阻塞恢复，P2 是可单独修复的边缘故障。

## P0

### 1. 恢复派活记录后，已完成的本机任务被确认成没派出

`request_history.go:64–73,145–168`，`server.go:689–704,720–721`。实测见 `TestReviewRestore`。

在新目录先确认一个无关编号，留存 `dispatch.log`、`jobs/dispatch.head`、`sent.json`。派本机演示任务至完成，仅恢复这三份文件并重启。接单索引、接单日志和任务文件均保留，按来源查单仍为 `done`。三份旧文件彼此吻合，旧头仍标完整，确认直接写 Void 并返回 `not_sent`。再次确认沿用错误结论。

负结论前先核对本机接单记录，匹配时找回原任务，证据矛盾时保留“还说不准”。给派活记录增加独立保存的版本证据。跨机历史没有可信依据时，不能靠补写作废证明过去没执行。

### 2. 升级前丢失派活明细，同号重试实际产生两份任务

`server.go:587–607,695–698,902–905`，`jobs.go:90–92,511–520`。见 `TestReviewLegacyRetry`。

旧版联网时本机任务按来源 A 登记。保留接单索引和完成记录，去掉派活明细后升级。确认答 `uncertain`，但指定本机重试只查来源 local，接单端认为是新活。用两版程序和模拟执行器实测，两个来源下同号任务均完成。附录用现有测试工具重建旧来源，复现两条记录。单进程同号锁无法合并两个来源。

让确认和重试共用历史完整性判断。对旧本机来源先核实身份和内容，不能证明是新请求时拒绝重发。新请求可使用升级后签发、能验证代次的编号，避免把所有新活一起拦住。

### 3. 旧版帮手恢复早期任务目录后，升级会替旧活签发作废

`jobs.go:119–130,155–180,390–398,423–434`，`server.go:219–228,731–750,890–891`。见附录跨版本测试。

在 `bd83c16` 作废一个无关编号，保存此时的任务目录，再接单并执行到 `done`。升级前恢复早期目录，其中有合法旧索引。新版认得无关编号，却给已经执行的编号返回 `got=false, err=nil`。实测至作废成功。按接口分支，仍有目标、尚无 JobID 的派活方随后会得到 `not_sent`，此段未做双机实测。

首次创建日志时不能把导入的旧索引视为连续完整的历史。确认协议应携带接单端的记录代次。升级前的待确认号没有正面证据时，即使已挡住迟到请求，也只能提示核对。

### 4. 帮手恢复旧设置会重新信任已移除成员，甚至恢复已确认关闭的互派

`pair.go:675–690,717–737,1283–1318`，`config.go:298–315,326–334`。两条实测均只恢复设置，未回滚独立撤销文件。

- `TestRemovedPeerRestore`。A 在第 7 版允许 B，收到第 8 版移除 B 的名单后已拒绝 B。互派仍开着，授权编号沿用。租约内恢复第 7 版，A 又允许 B。若 B 离线错过解绑，重新联网时存在实际互派窗口。
- `TestReviewCloseAfterRestore`。同一绑定留存第 6 版关闭、第 7 版开启两份设置。先恢复第 6 版，再收第 8 版关闭并得到 200，最后恢复第 7 版，旧权限复活。接到关闭时本地已经是关闭状态，代码拿不到第 7 版的授权编号，独立文件没有记录这次关闭。

按指挥电脑和配对编号独立保存已接受的最高版本、名单摘要和关闭决定。每次接受名单都要先持久化，再回复成功。启动、接活、派活和续期均检查版本与摘要。恢复低版本或同版不同名单时暂停互派，保留指挥电脑重新同步的入口。测试验证了本机权限判断，未向真实工蜂派活。

## P1

| 编号 | 位置与复现 | 建议 |
|---|---|---|
| 1 | `pair.go:295–318,1024–1067`。手动解除时先写候选邀请撤销，当前绑定尚未写入时中断。模拟该落盘状态并重启，后台清掉候选后旧绑定仍接活。此时尚未向用户报告成功。见 `TestUnpairCut`。 | 先持久化包含解除原因、当前和候选编号的完整意图，再逐项撤销。重启先停权并续办。两处都写失败时保留明确警告。 |
| 2 | `server.go:1625–1641`、`app.js:399–411,500,845`、`main.go:733–744,754–761`。解除尚未保存时，状态为 unpairing 且保留主控，网页仍打勾让人直接派活。历史绑定缺 SID 时，网页每次解除都收到 400 要求刷新，在线 CLI 也拒绝。见网页“正在解除”和 `TestNoSIDUnpair`。 | 按设计第 0 节优先显示“已暂停接活，请检查磁盘空间”，保留一个下一步。旧绑定单独提供核对后清理入口，保持普通接口的 SID 校验。测试的 200 断言刻画当前路径不可用，修复后应改测新入口。 |
| 3 | `pair.go:590–626,654–690`、`app.js:765`。开启互派时，旧协议 A 收到关闭，新版 B 的开启名单却含 A。回填正确摘要后，A 无升级提示且待同步数为零，页面显示全部同步。见 `TestReviewLegacyOpen`。 | 按绑定保存协议能力，排除不能参与互派的成员。分开报告“已确认关闭”和“支持开启”。旧版没有已验证的租约时，页面不要保证最多 24 小时。 |
| 4 | `request_history.go:134–161,219–221`。新版启动后再由旧版写入一条仅在明细的新记录，回新版连续两次重启，所有带编号的新派活都被拦。见 `TestReviewOld`，模拟旧明细。 | 保留冲突保护，停机核对可证明的增量并迁移，剩余未知号仍按不确定处理。提供具体的修复入口。 |
| 5 | `jobs.go:155–169,276–280`、`request_history.go:64–80,104–119`。首次写完接单日志、首份索引尚未生成时退出，或派活日志同步后未更新摘要就退出。模拟两种边界，两次重启仍无法处理新编号。见 `TestReviewInitCrash`、`TestReviewHeadCrash`。 | 首次初始化整体发布，后续增加可校验的待提交记录和恢复步骤。无法证明是正常中断时继续暂停，不能直接重算摘要放行。 |
| 6 | `scripts/install.sh:155–163,183–206,313–316,385–392,431–435`。旧 v2 已有设置，替换时中断，当前设置仅 JSON 空格不同。未记录预期摘要，连续两次恢复均失败，重新安装也先走同一检查。见附录。 | 仅在严格验证语义等价时继续。实质差异保留双方文件，提供保留当前设置且暂不启动的恢复出口。不能直接覆盖解绑决定。 |
| 7 | `app.js:544–548,580–586,688–695`。派出后清除浏览器待确认记录，后台轮询找回编号，确认已派却拿不到表单摘要。原文仍在，再点一次产生第二个编号。见“清存储后确认”。 | 在原标签页按编号保留内存摘要。缺失时保留已派提醒，由用户明确开始新任务，避免误清编辑内容。 |
| 8 | `server.go:764–791,1464–1470`、`app.js:569–580,608,692–695`。A 已确认成功，延迟其回包，B 主动放弃，先送达放弃广播。A 忽略迟到的成功，原表单再点可重派。见“确认后放弃先回”。 | 放弃只取消提醒，已派证据优先。放弃接口返回已知终态，跨页合并时允许成功覆盖放弃。 |
| 9 | `app.js:12–14,579,660–671`、`server.go:1442–1446`。同内容原编号待确认，拦截新编号的 409 正文读取。旁观页实显“确认了，这个活没有派出去。需要的话再派一次。”只能证明新编号被拒，原任务可能已执行。见“409 正文中断”。 | 缺正文时保留不确定状态，按原编号追溯。后台保留临时编号到原编号的映射，避免仅查临时编号再次误判。 |
| 10 | `app.js:611–618,695–698`。等待期间模拟配额耗尽，确认已派的广播写入失败，页面仍提示确认成功，原文和待确认卡未清。 | 先在本页应用确证，另报跨页同步失败并提供重试。 |
| 11 | `scripts/test-web.mjs:149–154`、`app.js:119`。合并版直接运行 13 项全失败，模拟节点缺少 contains，首屏渲染中断。 | 补齐模拟节点，另测真实焦点保持。临时补一个返回 false 的方法后原 13 项全过，新增 5 项均失败。 |

## P2

`pair.go:510–512,611–615,682–688`。旧帮手能更新版本却不报摘要时，关闭尝试只存在内存。保留配置并每轮重建后台对象，十轮版本从 7 增至 17。见 `TestReviewLegacyRestart`。应按绑定持久保存已尝试的关闭版本，同版本补发，继续提示升级，不能把已尝试当作已核实。


`scripts/install.sh:63–66,82–89`。安装锁目录建成到 PID 落盘之间中断，会留下空 PID。模拟文件长度限制后再次恢复仍失败。先在临时目录写好归属再原子排他发布，并在本次创建后写错时清理。无法证明归属的旧锁仍需保留。

## 验证边界

- `8538597` 和 `bbb2581` 原有 Go 测试均通过。新版包含同号互斥、单份日志回滚、旧协议关闭摘要、配置写失败时对账收敛等测试。没有把本次混版误报等同于版本无限增长。安装回归脚本通过，启动服务为模拟；脚本在追加合并前启动。差异空白检查通过。
- Go 复现用临时目录和演示执行器。网页测试在内存运行，计数表示提交次数，未启动真实 AI。另用无头 Chrome 在 1280 和 390 宽度核对解除中画面。截图在仓库外。
- 尚未实测真实断电、磁盘耗尽、跨机网络中断或真实服务升级。故障通过文件快照、写入限制、模拟回包及重载注入。以下代码仅在临时副本运行，预期在本版失败。

## 附录 A · 同版 Go 反例

在临时副本 `hivelan/review_test.go` 放入以下内容，进入该目录执行 `go test -run 'Test(Review|RemovedPeerRestore|UnpairCut|NoSIDUnpair)' -v`。十一项均复现。

```go
package main

import (
	"os"
	"testing"
	"time"
)

func TestReviewRestore(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	d := newDaemon(c, NewNode(c), r)
	historyState(t, d, "unused", "not_sent")
	snapshot := map[string][]byte{}
	for _, p := range []string{d.history.path, d.history.head, sentToPath()} {
		b, e := os.ReadFile(p)
		if e != nil {
			t.Fatal(e)
		}
		snapshot[p] = b
	}
	j, e := d.dispatch(t.Context(), DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "demo", RequestID: "web-r"}})
	if e != nil {
		t.Fatal(e)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	for p, b := range snapshot {
		if e := os.WriteFile(p, b, 0600); e != nil {
			t.Fatal(e)
		}
	}
	d = historyDaemon(c)
	got, ok, e := d.jobs.LookupRequest("local", "web-r")
	if !ok || e != nil || got.Status != "done" {
		t.Fatal(e, got.Status)
	}
	historyState(t, d, "web-r", "sent")
}
func TestReviewOld(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	_ = newDaemon(c, NewNode(c), r)
	if e := os.WriteFile(sentToPath(), []byte(`{"web-old":{"computer":"local","from":"local","job_id":"demo"}}`), 0600); e != nil {
		t.Fatal(e)
	}
	for range 2 {
		d := historyDaemon(c)
		_, _, e := d.beginRequest("web-new", "new")
		if e != nil {
			t.Error(e)
		}
	}
}
func TestReviewInitCrash(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	c := tcfg(ConfigData{})
	r := JobRunner{dir: jobsDir()}
	if _, e := r.loadDecisions(); e != nil {
		t.Fatal(e)
	}
	// interrupt before first saveIndex
	for range 2 {
		r2 := NewJobRunner(c)
		if _, _, e := r2.LookupRequest("A", "new"); e != nil {
			t.Error(e)
		}
	}
}
func TestReviewHeadCrash(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	d := newDaemon(c, NewNode(c), r)
	f, e := os.OpenFile(d.history.path, os.O_APPEND|os.O_WRONLY, 0600)
	if e != nil {
		t.Fatal(e)
	}
	if _, e = f.WriteString(`{"id":"web-old","computer":"local"}` + "\n"); e != nil {
		t.Fatal(e)
	}
	if e = f.Sync(); e != nil {
		t.Fatal(e)
	}
	if e = f.Close(); e != nil {
		t.Fatal(e)
	}
	for range 2 {
		if _, _, e := historyDaemon(c).beginRequest("web-new", "new"); e != nil {
			t.Error(e)
		}
	}
}
func TestReviewLegacyRetry(t *testing.T) {
	r, c := setupRunner(t, "echo ok")
	q := DispatchRequest{Computer: "local", JobRequest: JobRequest{Agent: "codex", Prompt: "demo", RequestID: "old-A"}}
	i := *readyInfo("demo")
	i.local, i.ID = true, "A"
	j, e := r.Submit(q.JobRequest, Caller{ID: "A"}, i)
	if e != nil {
		t.Fatal(e)
	}
	waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	d := historyDaemon(c)
	d.node.selfID = "A"
	historyState(t, d, q.RequestID, "uncertain")
	x, e := d.dispatch(t.Context(), q)
	if e == nil && x.ID != j.ID {
		waitFor(t, d.jobs, x.ID, func(j Job) bool { return !j.active() })
		t.Fatalf("重复接单 %d", len(d.jobs.List("", 10)))
	}
}
func TestRemovedPeerRestore(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	b := ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa", GroupVer: 7, Mesh: true, MeshGrant: "g1", MeshSeen: time.Now(), Group: []TrustedDevice{{ID: "HLPB"}}}
	cfg := tcfg(b)
	d := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	d.node = NewNode(d.cfg)
	if code, _ := callAs(d.peerHelpers, Caller{ID: "MAIN"}, `{"ver":8,"sid":"sa","mesh":true,"grant":"g1"}`); code != 200 || d.cfg.canAcceptFrom("HLPB") {
		t.Fatal(code)
	}
	if e := saveData(&b); e != nil {
		t.Fatal(e)
	}
	c, e := loadConfig()
	if e != nil {
		t.Fatal(e)
	}
	if c.canAcceptFrom("HLPB") || c.canDispatchTo("HLPB") {
		t.Fatal("旧成员恢复互派")
	}
}
func TestUnpairCut(t *testing.T) {
	d := replacementHelper(t)
	i := d.cfg.snapshot().Invite
	if e := recordUnpaired(i.MainID, i.SID); e != nil {
		t.Fatal(e)
	}
	d = reloadHelper(t)
	d.helperTick()
	if d.cfg.canAcceptFrom("MAIN") {
		t.Fatal("旧配对仍接活")
	}
}
func TestNoSIDUnpair(t *testing.T) {
	d := replacementHelper(t)
	if e := d.cfg.update(func(c *ConfigData) error { c.BoundSID = ""; c.Invite = nil; return nil }); e != nil {
		t.Fatal(e)
	}
	w := postBinding(d, "/api/unpair", `{"main_id":"MAIN","sid":""}`)
	if w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
}
func TestReviewLegacyOpen(t *testing.T) {
	d, s := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "sa"}, TrustedDevice{ID: "HLPB", SID: "sb"})
	p := d.node.peers["HLPA"]
	p.Info.GrantProto = false
	if err := d.setMesh(true); err != nil {
		t.Fatal(err)
	}
	d.pushGroup(t.Context())
	for _, q := range *s {
		i := d.node.peers[map[string]string{"sa": "HLPA", "sb": "HLPB"}[q.SID]].Info
		i.GroupVer = q.Ver
		if q.SID == "sa" {
			i.GroupSum = legacyClosedSum()
		} else {
			i.GroupSum = groupSum(q.Helpers, q.Mesh, q.Grant, "HLPB")
			if inList(q.Helpers, "HLPA") {
				t.Errorf("still in list")
			}
		}
	}
	st := d.cfg.snapshot()
	if !d.needsUpgrade(st, p) && d.groupPending(st) == 0 {
		t.Error("legacy closed counted as open")
	}
}
func TestReviewCloseAfterRestore(t *testing.T) {
	t.Setenv("HIVELAN_HOME", t.TempDir())
	before := ConfigData{Schema: configSchema, Role: "helper", MainID: "MAIN", BoundSID: "sa", GroupVer: 6}
	cfg := tcfg(before)
	h := newDaemon(cfg, NewNode(cfg), NewJobRunner(cfg))
	main := Caller{ID: "MAIN"}
	if code, _ := callAs(h.peerHelpers, main, `{"ver":7,"sid":"sa","mesh":true,"grant":"g1","helpers":[{"id":"HLPB"}]}`); code != 200 {
		t.Fatal(code)
	}
	open := cfg.snapshot()
	if !cfg.canAcceptFrom("HLPB") {
		t.Fatal("not open")
	}
	if err := saveData(&before); err != nil {
		t.Fatal(err)
	}
	h = reloadHelper(t)
	if code, _ := callAs(h.peerHelpers, main, `{"ver":8,"sid":"sa","mesh":false}`); code != 200 {
		t.Fatal(code)
	}
	if err := saveData(&open); err != nil {
		t.Fatal(err)
	}
	h = reloadHelper(t)
	if h.cfg.canAcceptFrom("HLPB") || h.cfg.canDispatchTo("HLPB") {
		t.Fatal("closed grant revived")
	}
}
func TestReviewLegacyRestart(t *testing.T) {
	d, s := meshMain13(t, false, TrustedDevice{ID: "HLPA", SID: "sa"})
	i := d.node.peers["HLPA"].Info
	i.GrantProto = false
	i.GroupSum = ""
	for range 10 {
		d.reconcileHelpers(t.Context(), d.cfg.snapshot())
		i.GroupVer = (*s)[len(*s)-1].Ver
		n := newDaemon(d.cfg, d.node, NewJobRunner(d.cfg))
		n.fakePost = d.fakePost
		d = n
	}
	if i.GroupVer != 8 {
		t.Fatalf("ver=%d", i.GroupVer)
	}
}
```

## 附录 B · 跨版本接单记录

先在同一个终端执行 `export REVIEW_HOME=$(mktemp -d)`，只用全新的临时目录。在 `bd83c16` 的临时副本中将下段存入 `hivelan/review_test.go`，进入该目录执行 `go test -count=1 -run TestOldHelper -v`，确认输出 done。只把较早索引留给下一版。

```go
package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestOldHelper(t *testing.T) {
	r, _ := setupRunner(t, "echo ok")
	if _, _, err := r.VoidRequest("A", "earlier"); err != nil {
		t.Fatal(err)
	}
	idx := filepath.Join(r.dir, "requests.idx")
	before, err := os.ReadFile(idx)
	if err != nil {
		t.Fatal(err)
	}
	j, err := r.Submit(JobRequest{Agent: "codex", Prompt: "任务", RequestID: "web-old"}, Caller{ID: "A"}, *readyInfo("test"))
	if err != nil {
		t.Fatal(err)
	}
	done := waitFor(t, r, j.ID, func(j Job) bool { return !j.active() })
	t.Log(done.Status)
	if err := writeFileAtomic(filepath.Join(os.Getenv("REVIEW_HOME"), "jobs", "requests.idx"), before, 0600); err != nil {
		t.Fatal(err)
	}
}
```

再在 `bbb2581` 的临时副本 `hivelan/` 单独新增以下测试文件，执行 `go test -count=1 -run TestNewHelper -v`。

```go
package main

import (
	"os"
	"testing"
)

func TestNewHelper(t *testing.T) {
	t.Setenv("HIVELAN_HOME", os.Getenv("REVIEW_HOME"))
	r := NewJobRunner(tcfg(ConfigData{}))
	if _, _, err := r.LookupRequest("A", "earlier"); err != errVoided {
		t.Fatal("fixture failed", err)
	}
	if _, got, err := r.VoidRequest("A", "web-old"); err == nil && !got {
		t.Fatal("already executed, void succeeded")
	}
}
```

## 附录 C · 网页反例

临时副本的 `scripts/test-web.mjs` 模拟节点在 `querySelectorAll` 旁加入 `contains: () => false,`，再把下段追加到末尾。运行 `node scripts/test-web.mjs`。

```js
test('清存储后确认', async t => {
  const {open,server,local}=browser(t), a=await open()
  a.nodes.prompt.value='整理示例'
  await a.click('fsubmit')
  local.delete(pending)
  await a.poll()
  await a.click('pendCheck')
  await a.poll()
  await a.click('fsubmit')
  assert.equal(server.dispatches.length,1)
})
test('确认后放弃先回', async t => {
  const {open,server,deliver}=browser(t), a=await open(), b=await open()
  a.nodes.prompt.value='整理示例'
  await a.click('fsubmit')
  await deliver()
  const fetch=a.fetch, g=gate()
  a.fetch=async(...x)=>{
    const r=await fetch(...x)
    if(x[0].endsWith('/confirm')) await g.wait
    return r
  }
  const c=a.click('pendCheck')
  await tick()
  await b.click('fdiscard')
  await deliver()
  g.release()
  await c
  await a.poll()
  await a.click('fsubmit')
  assert.equal(server.dispatches.length,1)
})
test('409 正文中断', async t => {
  const {open,server,deliver}=browser(t), a=await open(), b=await open()
  server.pendingId='web-first'
  const fetch=a.fetch
  a.fetch=async(...x)=>{
    const r=await fetch(...x)
    if(r.status===409) r.json=async()=>{throw Error()}
    return r
  }
  a.nodes.prompt.value=b.nodes.prompt.value='整理示例'
  await a.click('fsubmit')
  await deliver()
  assert.doesNotMatch(b.nodes.ferr.textContent,/没有派出去/)
})
test('正在解除', async t => {
  const a=await browser(t).open(), fetch=a.fetch
  a.fetch=async(...x)=>x[0]==='/api/status'
    ? reply({role:'helper',net:{state:'running'},main_id:'hive-a',
      bind:'unpairing',unpairing:true,computers:[helper]}) : fetch(...x)
  await a.poll()
  assert.doesNotMatch(a.nodes.right.innerHTML,/直接对 AI/)
})
test("等待期间配额耗尽", async t => {
  const {open,server}=browser(t), a=await open()
  a.nodes.prompt.value="整理示例"
  await a.click("fsubmit")
  a.localStorage.full=true
  await a.click("pendCheck")
  await a.poll()
  assert.equal(server.records.get(server.dispatches[0]).state,"sent")
  assert.equal(a.nodes.prompt.value,"")
})
```

## 附录 D · 安装恢复

在仓库根目录分别用 Bash 运行。第一段抽取本次合并版的真实恢复函数，模拟已有配置的 v2 替换中断。第二段仅在临时家目录模拟 PID 写入中断。

```bash
(
  STATE=$(mktemp -d) || exit 1
  trap 'rm -rf "$STATE"' EXIT
  BK=$STATE/b
  mkdir "$BK"
  sed -n '146,214p' scripts/install.sh > "$STATE/f"
  source "$STATE/f"
  say(){ echo "$*"; }
  FORMAT=v2 HAD_CFG=1 BEFORE=- PLANNED=-
  echo '{"role":"helper"}' > "$BK/config.json"
  echo '{ "role": "helper" }' > "$STATE/config.json"
  restore_config || restore_config
)
```

```bash
(
  d=$(mktemp -d) || exit 1
  trap 'rm -rf "$d"' EXIT
  export HOME="$d" HIVELAN_HOME="$d/state"
  (ulimit -f 0; bash scripts/install.sh --recover) || :
  bash scripts/install.sh --recover
)
```
