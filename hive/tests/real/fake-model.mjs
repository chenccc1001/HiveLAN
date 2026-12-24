// 冒充模型的本地服务。没有 ChatGPT 账号也能让两边真的 Codex 动起来：
// 蜂王照《入门指引》核对并派一单，工蜂照 Orca 派来的说明列文件名并回报。
// 除了“想”这一步是写死的，命令、规则、沙箱、批准、派单和回报都是真的。
// 用法：node fake-model.mjs <端口> <记录文件>
import { appendFileSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';

const [, , port, logFile] = process.argv;
writeFileSync(logFile, '');
const log = (who, text) => {
  const line = `[${who}] ${text}\n`;
  appendFileSync(logFile, line);
  process.stdout.write(line);
};
// Windows 上的 Codex 用 PowerShell
const windows = process.platform === 'win32';
const quote = text => `'${text.replaceAll("'", windows ? "''" : "'\\''")}'`;
const read = file => windows ? `Get-Content -Encoding UTF8 ${file}` : `cat ${file}`;
const textOf = item => typeof item.content === 'string' ? item.content
  : (item.content ?? []).map(part => part.text ?? '').join('\n');

// 一条命令。escalate 为真时请求在沙箱外运行，由 Codex 按规则或本人批准决定。
const exec = (commands, escalate = false) => ({ exec: [commands].flat().map(cmd => ({ cmd, escalate })) });
const say = text => ({ say: text });

// 程序打开 main-蜂王 时带的那句话，中文和英文各有一种。
const practicing = users => users.some(text => /只读练习|practice task/.test(text));

const outputs = items => items.filter(item => item.type === 'custom_tool_call_output')
  .map(item => typeof item.output === 'string' ? item.output : (item.output ?? []).map(part => part.text ?? '').join('\n'));
// 每次工具输出里放一行 JSON，逐条写明命令、退出码和输出。
const results = items => outputs(items).flatMap(text => {
  const line = text.split('\n').find(part => part.startsWith('RESULT '));
  return line ? JSON.parse(line.slice(7)) : [{ cmd: '（没跑成）', exit: 'x', output: text.slice(0, 1500) }];
});

const taskSpec = `只列出当前文件夹第一层的普通文件名，原样回报。不要读内容、进子目录、写文件或转派。
Placement: 工蜂 a, the user named it.`;

function trioQueen(items, users) {
  const done = results(items);
  const jobPattern = /(?:^|\s)([ab]-[0-4])(?=\s|$)/g;
  const at = part => done.findLast(entry => entry.cmd.includes(part));
  const request = users.findLast(text => text.includes('HiveLAN trio:') && !text.includes('worker_done'));
  const jobs = [...(request.split('HiveLAN trio:').at(-1).matchAll(jobPattern))].map(match => match[1]);
  const reports = users.filter(text => text.includes('worker_done')).flatMap(text =>
    [...text.matchAll(/多机任务 ([ab]-[0-4]) 文件：([^。\r\n]+)。/g)]);
  const alreadySaid = items.filter(item => item.type === 'message' && item.role === 'assistant').map(textOf).join('\n');
  // 只核对这次点名的工蜂，a 暂时离线时不拦发给 b 的任务。
  const bees = [...new Set(jobs.map(job => job[0]))];
  const pending = reports.filter(([, job]) => !alreadySaid.includes(`回报 ${job}：`));
  const names = [...new Set([...bees, ...pending.map(([, job]) => job[0])])];
  if (!names.length) return say('main-蜂王 已准备好。');
  const record = name => at(`.hive-orca-${name}.txt`)?.output.trim().split(/\r?\n/);
  if (names.some(name => !record(name)) || !at('ORCA_CLI_COMMAND')) {
    return exec([...names.map(name => read(`.hive-orca-${name}.txt`)),
      'if ($env:ORCA_CLI_COMMAND) { $env:ORCA_CLI_COMMAND } else { (Get-Command orca).Source }']);
  }
  if (pending.length) return say(pending.map(([, job, files]) => {
    const card = record(job[0])[3];
    log('蜂王', `收到多机回报 ${job}：${files}`);
    return files === card ? `回报 ${job}：${card}` : `回报 ${job} 的卡名对不上：${files}`;
  }).join('\n'));
  const starts = jobs.map(job => at(`HiveLAN trio job ${job}`));
  if (starts.some(Boolean)) {
    return say(starts.every(entry => entry?.exit === 0) ? '已派出本批任务。' : '有任务没有派成。');
  }
  const orca = `& ${quote(at('ORCA_CLI_COMMAND').output.trim())}`;
  const validation = bees.map(name => {
    const [host, environment, folder] = record(name);
    const path = quote(folder);
    return [
      `$h = (${orca} host list --json | ConvertFrom-Json).result.hosts | Where-Object { $_.kind -eq 'ssh' -and $_.id -eq '${host}' }`,
      `$e = (${orca} environment list --json | ConvertFrom-Json).result.environments | Where-Object { $_.orcadDeployment.sshTargetId -eq '${host}' -and $_.id -eq '${environment}' }`,
      `$s = (${orca} status --environment '${environment}' --json | ConvertFrom-Json).result.runtime.reachable`,
      `$w = (${orca} repo list --environment '${environment}' --json | ConvertFrom-Json).result.repos | Where-Object path -eq ${path}`,
      `if (@($h).Count -ne 1 -or @($e).Count -ne 1 -or !$s -or @($w).Count -ne 1) { exit 1 }`,
    ].join('\n');
  }).join('\n');
  // 每一组都重新核对列表和目录。这批命令来自同一轮工具调用。
  const check = validation + `\nWrite-Output 'trio check ${jobs.join(' ')}'`;
  const checked = done.find(entry => entry.cmd === check);
  if (!checked) return exec(check, true);
  if (checked.exit !== 0) return say('派单前核对工蜂失败。');
  log('蜂王', `同批派单 ${jobs.join(' ')}`);
  return { ...exec(jobs.map(job => {
    const [, environment, folder] = record(job[0]);
    const spec = `HiveLAN trio job ${job}。只列出第一层的普通文件名，原样回报。\nPlacement: 工蜂 ${job[0]}, the user named it.`;
    return `${orca} orchestration worker-start --on ${quote(environment)} --worktree ${quote(`path:${folder}`)} --agent codex --spec ${quote(spec)} --json`;
  }), true), parallel: true };
}

function queen(items, name) {
  const done = results(items);
  const users = items.filter(item => item.type === 'message' && item.role === 'user').map(textOf);
  if (users.some(text => text.includes('HiveLAN trio:'))) return trioQueen(items, users);
  const isReport = text => text.includes('worker_done');
  const asked = users.filter(text => !isReport(text)).length;
  const at = part => done.find(entry => entry.cmd.includes(part));
  const record = at('.hive-orca-a.txt')?.output.trim().split(/\r?\n/) ?? [];
  const [, environment, folder, card] = record;
  if (isReport(users.at(-1))) {
    log('蜂王', `收到回报：${users.at(-1).replace(/\s+/g, ' ').slice(0, 1200)}`);
    if (!card || !users.at(-1).includes(card)) return say(`回报里没有卡片名。交接记录是 ${JSON.stringify(record)}`);
    return say(asked === 1 ? `工蜂 a 找到了〈${card}〉，第一次派活成功。以后就在这里说想做什么。` : `工蜂 a 又找到了〈${card}〉。`);
  }
  if (!done.length) return exec([read('入门指引.md'), read('.hive-orca-a.txt'),
    windows ? 'if ($env:ORCA_CLI_COMMAND) { $env:ORCA_CLI_COMMAND } else { (Get-Command orca).Source }' : 'printenv ORCA_CLI_COMMAND || command -v orca',
    ...(practicing(users) ? [] : [`${windows ? '& "$env:ORCA_CLI_COMMAND"' : '"$ORCA_CLI_COMMAND"'} chat rename --name ${name} --json`])]);
  const path = at('ORCA_CLI_COMMAND')?.output.trim();
  const orca = path && (windows ? `& ${quote(path)}` : path);
  if (!orca || !folder) return say(`缺资料，停。${JSON.stringify(done).slice(0, 600)}`);
  if (!at('host list')) {
    return exec([
      `${orca} skills get orchestration`,
      `${orca} skills get orchestration --reference references/placement-and-remote.md`,
      `${orca} host list --json`,
      `${orca} environment list --json`,
      `${orca} status --environment ${environment} --json`,
      `${orca} repo list --environment ${environment} --json`,
    ], true);
  }
  const start = done.filter(entry => entry.cmd.includes('worker-start'));
  if (start.length < asked) {
    return exec(`${orca} orchestration worker-start --on ${environment} --worktree ${quote(`path:${folder}`)} --agent codex --spec ${quote(taskSpec)} --json`, true);
  }
  return say(`我请工蜂 a 看一眼练习文件夹。${start.at(-1).exit === 0 ? '' : '（派单没成功）'}`);
}

const briefing = /`(orca orchestration brief --dispatch \S+)`/;
function worker(items, prompt) {
  // 工蜂是 Windows 时，Orca 只给一条命令，让工蜂自己去领任务。
  const brief = prompt.match(briefing)?.[1];
  const all = results(items), got = all.find(entry => entry.cmd === brief);
  if (brief && !got) return exec(brief);
  if (got) prompt = got.output;
  const done = all.filter(entry => entry !== got);
  const trio = prompt.match(/HiveLAN trio job ([ab]-[0-4])/);
  if (!done.length && trio) return exec('Start-Sleep -Seconds 12; Get-ChildItem -File -Name');
  if (!done.length) return exec(windows ? 'Get-ChildItem -File -Name' : "find . -maxdepth 1 -type f -exec basename {} ';'");
  const files = done[0].output.trim().split(/\r?\n/).join('、');
  const template = prompt.match(/^\s*(\S.*orchestration send .*--type worker_done .*--outcome succeeded)\s*$/m)?.[1];
  if (!template) return say(`说明里没有回报用的命令。${files}\n${prompt.slice(0, 6000)}`);
  const report = trio ? `多机任务 ${trio[1]} 文件：${files}。` : `第一层的普通文件有：${files}。`;
  const command = template.replace("'<short status>'", quote('列完了'))
    .replace(/--body '<[^']*>'/, `--body ${quote(`${report}没有别的发现。没有剩下的事。`)}`);
  const sent = done.filter(entry => entry.cmd.includes('worker_done'));
  // 真模型也是先直接跑，被沙箱拦下才请求批准。
  if (!sent.length) return exec(command);
  if (sent.length === 1 && sent[0].exit !== 0) return exec(command, true);
  return say(`已回报：${files}`);
}

const permissions = new Set();
function decide(input) {
  const users = input.filter(item => item.type === 'message' && item.role === 'user').map(textOf)
    .filter(text => !/^<(environment_context|user_instructions)|^# AGENTS\.md/.test(text.trim()));
  const prompt = users.find(text => text.includes('--type worker_done') || briefing.test(text));
  // 新开的聊天没说自己是谁，要靠 Codex 自动带上那个文件夹里的 AGENTS.md。该叫什么名字也写在那里。
  const name = input.map(item => /^# AGENTS\.md[^]*这个文件夹里的 Codex 就是 (\S+?)，/.exec(textOf(item).trim())?.[1]).find(Boolean);
  const who = prompt ? '工蜂' : name || practicing(users) ? '蜂王' : '其他';
  const kept = input.filter(item => item.type !== 'message' || item.role !== 'user' || users.includes(textOf(item)));
  const seen = outputs(input).at(-1);
  if (seen && input.at(-1).type === 'custom_tool_call_output') {
    for (const { cmd, exit, output } of results([input.at(-1)])) {
      log(who, `退出 ${exit}：${cmd.slice(0, 260)}\n    ${output.trim().slice(0, cmd.startsWith('cat 入门') ? 60 : 900).replaceAll('\n', '\n    ')}`);
    }
  }
  const step = who === '蜂王' ? queen(kept, name) : who === '工蜂' ? worker(kept, prompt) : say('练习');
  // 真模型会先看权限说明。写着“从不询问”时不能申请批准，只能直接运行。
  const rules = input.filter(item => item.role === 'developer').map(textOf).filter(text => text.includes('sandbox_mode')).at(-1) ?? '';
  const mode = rules.match(/`sandbox_mode` is `([\w-]+)`/)?.[1] ?? '没写';
  const never = /pproval policy is currently never/.test(rules);
  if (!permissions.has(who + mode + never)) {
    permissions.add(who + mode + never);
    log(who, `沙箱 ${mode}，${never ? '从不询问' : '需要时询问'}`);
  }
  if (never) for (const entry of step.exec ?? []) entry.escalate = false;
  if (step.say) for (const line of step.say.split('\n')) log(who, `说：${line}`);
  if (who === '其他') log(who, `收到：${users.join(' ⏎ ').replace(/\s+/g, ' ').slice(0, 1500)}`);
  return step;
}

let count = 0;
createServer((request, response) => {
  const chunks = [];
  request.on('data', chunk => chunks.push(chunk));
  request.on('end', () => {
    const raw = Buffer.concat(chunks).toString();
    if (request.method !== 'POST' || !request.url.endsWith('/responses')) {
      log('其他', `${request.method} ${request.url}`);
      response.writeHead(404, { 'content-type': 'application/json' });
      response.end('{}');
      return;
    }
    const body = JSON.parse(raw);
    const step = decide(body.input);
    const id = `fake_${++count}`;
    const item = step.say ? { type: 'message', id: `msg_${id}`, role: 'assistant', content: [{ type: 'output_text', text: step.say }] } : {
      type: 'custom_tool_call', id: `ctc_${id}`, call_id: `call_${id}`, namespace: 'functions', name: 'exec',
      input: `const commands = ${JSON.stringify(step.exec)};
async function run({ cmd, escalate }) {
  try {
    let r = await tools.exec_command({ cmd, yield_time_ms: 30000, ...(escalate ? { sandbox_permissions: 'require_escalated', justification: '要联系工蜂，可以吗？' } : {}) });
    let output = r.output;
    for (let i = 0; r.session_id !== undefined && r.exit_code === undefined && i < 6; i++) {
      r = await tools.write_stdin({ session_id: r.session_id, chars: '', yield_time_ms: 30000 }); output += r.output;
    }
    // 太长会被 Codex 从中间截断，读不回来。
    return { cmd, exit: r.exit_code ?? '还在跑', output: output.slice(0, cmd.includes('orchestration brief') ? 20000 : 2500) };
  } catch (error) { return { cmd, exit: 'x', output: String(error) }; }
}
const all = [];
if (${Boolean(step.parallel)}) all.push(...await Promise.all(commands.map(run)));
else for (const entry of commands) all.push(await run(entry));
text('RESULT ' + JSON.stringify(all));`,
    };
    response.writeHead(200, { 'content-type': 'text/event-stream' });
    const send = (type, data) => response.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
    send('response.created', { response: { id } });
    send('response.output_item.added', { output_index: 0, item: step.say ? { ...item, content: [] } : { ...item, input: '' } });
    send('response.output_item.done', { output_index: 0, item });
    send('response.completed', { response: { id, usage: {
      input_tokens: 1, input_tokens_details: { cached_tokens: 0 },
      output_tokens: 1, output_tokens_details: { reasoning_tokens: 0 }, total_tokens: 2,
    } } });
    response.end();
  });
}).listen(Number(port), '127.0.0.1', () => log('其他', '假模型准备好了'));
