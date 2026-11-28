// node --test tools/forgejo-mcp
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import { loadSettings, makeServer } from './server.mjs';

const TOKEN = 'tok_SECRET_123';
const base = { FORGEJO_URL: 'http://forge.test/', FORGEJO_TOKEN: TOKEN };

function fake(routes) {
  const calls = [];
  const fetchImpl = async (url, init) => {
    const u = new URL(url);
    const key = `${init.method} ${u.pathname}`;
    calls.push({ key, url: u, init, body: init.body ? JSON.parse(init.body) : undefined });
    const hit = routes[key];
    if (!(key in routes)) return new Response(JSON.stringify({ message: `no route ${key}` }), { status: 404 });
    const out = typeof hit === 'function' ? hit(u, init) : hit;
    if (out instanceof Response) return out;
    return new Response(typeof out === 'string' ? out : JSON.stringify(out), { status: 200 });
  };
  return { fetchImpl, calls };
}

async function callTool(server, name, args) {
  const res = await server.handle({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: args } });
  return { text: res.result.content[0].text, isError: !!res.result.isError };
}

test('settings: trims the address, reads lists and switches', () => {
  const s = loadSettings({ ...base, FORGEJO_MCP_REPOS: 'Me/App, me/site', FORGEJO_MCP_ALLOW_MERGE: '1' }, () => '');
  assert.equal(s.url, 'http://forge.test');
  assert.deepEqual(s.repos, ['me/app', 'me/site']);
  assert.equal(s.allowMerge, true);
  assert.equal(s.allowTags, false);
  assert.deepEqual(s.protectedBranches, ['main', 'master', 'release/*']);
});

test('settings: falls back to the lookup when the environment is trimmed', () => {
  const s = loadSettings({}, (name) => ({ FORGEJO_URL: 'http://x', FORGEJO_TOKEN: 't' })[name] || '');
  assert.equal(s.url, 'http://x');
  assert.equal(s.token, 't');
});

test('initialize and tools/list', async () => {
  const server = makeServer(loadSettings(base, () => ''), fake({}).fetchImpl);
  const init = await server.handle({ jsonrpc: '2.0', id: 0, method: 'initialize', params: { protocolVersion: '2025-03-26' } });
  assert.equal(init.result.protocolVersion, '2025-03-26');
  assert.equal(await server.handle({ jsonrpc: '2.0', method: 'notifications/initialized' }), null);
  const list = await server.handle({ jsonrpc: '2.0', id: 1, method: 'tools/list' });
  const names = list.result.tools.map((t) => t.name);
  for (const n of ['list_pulls', 'get_pull', 'create_pull', 'create_issue', 'list_runs', 'get_job_log', 'commit_patch', 'api_get']) assert.ok(names.includes(n), n);
  // Off unless switched on.
  assert.ok(!names.includes('merge_pull'));
  assert.ok(!names.includes('create_tag'));
  // No tool deletes anything.
  assert.ok(!names.some((n) => /delete|remove/.test(n)));
  for (const t of list.result.tools) assert.equal(t.inputSchema.type, 'object');
});

test('read-only mode drops every writing tool', () => {
  const server = makeServer(loadSettings({ ...base, FORGEJO_MCP_READ_ONLY: '1', FORGEJO_MCP_ALLOW_MERGE: '1' }, () => ''), fake({}).fetchImpl);
  assert.ok(server.tools.length > 5);
  assert.ok(server.tools.every((t) => !t.write));
});

test('the token goes in the header, never in a URL or an answer', async () => {
  const f = fake({
    'GET /api/v1/repos/me/app/pulls': [{ number: 3, title: `leak ${TOKEN}`, state: 'open', head: { ref: 'b', sha: 'abc' }, base: { ref: 'main' } }],
  });
  const server = makeServer(loadSettings(base, () => ''), f.fetchImpl);
  const { text } = await callTool(server, 'list_pulls', { repo: 'me/app' });
  assert.equal(f.calls[0].init.headers.Authorization, `token ${TOKEN}`);
  assert.equal(f.calls[0].init.redirect, 'manual');
  assert.ok(!f.calls[0].url.href.includes(TOKEN));
  assert.ok(!text.includes(TOKEN));
  assert.ok(text.includes('[token]'));
});

test('redirects are not followed', async () => {
  const f = fake({ 'GET /api/v1/repos/me/app/pulls': () => new Response('', { status: 302, headers: { location: 'http://evil.test/' } }) });
  const server = makeServer(loadSettings(base, () => ''), f.fetchImpl);
  const r = await callTool(server, 'list_pulls', { repo: 'me/app' });
  assert.ok(r.isError);
  assert.match(r.text, /redirect/);
  assert.equal(f.calls.length, 1);
});

test('repository list is enforced, and odd names are refused', async () => {
  const f = fake({});
  const server = makeServer(loadSettings({ ...base, FORGEJO_MCP_REPOS: 'me/*', FORGEJO_MCP_OWNER: 'me' }, () => ''), f.fetchImpl);
  for (const repo of ['other/app', 'me/../x', 'me/app/extra', 'me/a b']) {
    const r = await callTool(server, 'list_pulls', { repo });
    assert.ok(r.isError, repo);
  }
  assert.equal(f.calls.length, 0);
  await callTool(server, 'list_pulls', { repo: 'app' });
  assert.equal(f.calls[0].key, 'GET /api/v1/repos/me/app/pulls');
});

test('create_issue turns label and milestone names into ids', async () => {
  const f = fake({
    'GET /api/v1/repos/me/app/labels': [{ id: 7, name: 'bug' }, { id: 9, name: 'TV' }],
    'GET /api/v1/repos/me/app/milestones': [{ id: 4, title: '1.2' }],
    'POST /api/v1/repos/me/app/issues': { number: 12, title: 'x', state: 'open', labels: [{ name: 'bug' }] },
  });
  const server = makeServer(loadSettings(base, () => ''), f.fetchImpl);
  const r = await callTool(server, 'create_issue', { repo: 'me/app', title: 'x', labels: ['Bug', 'tv'], milestone: '1.2' });
  assert.ok(!r.isError, r.text);
  const post = f.calls.find((c) => c.key.startsWith('POST'));
  assert.deepEqual(post.body.labels, [7, 9]);
  assert.equal(post.body.milestone, 4);
  const bad = await callTool(server, 'create_issue', { repo: 'me/app', title: 'x', labels: ['nope'] });
  assert.ok(bad.isError);
  assert.match(bad.text, /No label named/);
});

test('commit_patch refuses protected branches', async () => {
  const f = fake({ 'POST /api/v1/repos/me/app/diffpatch': { commit: { sha: 'f00' } }, 'GET /api/v1/repos/me/app/branches/main': { commit: { id: 'abc123' } } });
  const server = makeServer(loadSettings(base, () => ''), f.fetchImpl);
  for (const args of [{ base_branch: 'main' }, { base_branch: 'main', new_branch: 'release/1.2' }, { base_branch: 'x', new_branch: 'MAIN' }]) {
    const r = await callTool(server, 'commit_patch', { repo: 'me/app', message: 'm', patch: 'diff', ...args });
    assert.ok(r.isError);
  }
  assert.equal(f.calls.length, 0);
  const ok = await callTool(server, 'commit_patch', { repo: 'me/app', base_branch: 'main', new_branch: 'fix/thing', message: 'm', patch: 'diff --git' });
  assert.ok(!ok.isError, ok.text);
  assert.deepEqual(f.calls[1].body, { branch: 'main', new_branch: 'fix/thing', sha: 'abc123', content: 'diff --git', message: 'm' });
});

test('merge_pull needs the reviewed head and green checks', async () => {
  const routes = {
    'GET /api/v1/repos/me/app/pulls/5': { number: 5, state: 'open', head: { ref: 'b', sha: 'aaa' }, base: { ref: 'main' } },
    'GET /api/v1/repos/me/app/commits/aaa/status': { state: 'failure', statuses: [] },
    'POST /api/v1/repos/me/app/pulls/5/merge': '',
  };
  const f = fake(routes);
  const server = makeServer(loadSettings({ ...base, FORGEJO_MCP_ALLOW_MERGE: 'true' }, () => ''), f.fetchImpl);
  let r = await callTool(server, 'merge_pull', { repo: 'me/app', number: 5, head_sha: 'bbb' });
  assert.match(r.text, /branch moved/);
  r = await callTool(server, 'merge_pull', { repo: 'me/app', number: 5, head_sha: 'aaa' });
  assert.match(r.text, /Nothing merged/);
  assert.ok(!f.calls.some((c) => c.key.startsWith('POST')));
  routes['GET /api/v1/repos/me/app/commits/aaa/status'] = { state: 'success', statuses: [] };
  r = await callTool(server, 'merge_pull', { repo: 'me/app', number: 5, head_sha: 'aaa' });
  assert.ok(!r.isError, r.text);
  const post = f.calls.find((c) => c.key.startsWith('POST'));
  assert.deepEqual(post.body, { Do: 'fast-forward-only', head_commit_id: 'aaa', delete_branch_after_merge: false });
});

test('get_job_log: tail and grep', async () => {
  const log = Array.from({ length: 500 }, (_, i) => (i === 249 ? 'ERROR: boom' : `line ${i + 1}`)).join('\n');
  const f = fake({ 'GET /api/v1/repos/me/app/actions/jobs/9/logs': log });
  const server = makeServer(loadSettings(base, () => ''), f.fetchImpl);
  const tail = await callTool(server, 'get_job_log', { repo: 'me/app', job_id: 9, tail: 3 });
  assert.equal(tail.text, 'line 498\nline 499\nline 500');
  const grep = await callTool(server, 'get_job_log', { repo: 'me/app', job_id: 9, grep: 'error' });
  assert.equal(grep.text.split('\n').length, 5);
  assert.match(grep.text, /250: ERROR: boom/);
});

test('list_runs falls back to the tasks list on older servers', async () => {
  const f = fake({
    'GET /api/v1/repos/me/app/actions/tasks': { workflow_runs: [
      { id: 1, run_number: 10, name: 'test', head_branch: 'main', head_sha: 'abc123', status: 'success' },
      { id: 2, run_number: 11, name: 'test', head_branch: 'fix/x', head_sha: 'def456', status: 'failure' }] },
  });
  const server = makeServer(loadSettings(base, () => ''), f.fetchImpl);
  const r = await callTool(server, 'list_runs', { repo: 'me/app', branch: 'fix/x' });
  const rows = JSON.parse(r.text);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].run_number, 11);
});

test('api_get keeps to plain, harmless paths', async () => {
  const f = fake({ 'GET /api/v1/repos/me/app/releases': [] });
  const server = makeServer(loadSettings(base, () => ''), f.fetchImpl);
  for (const path of ['../../admin/users', 'hooks', 'actions/secrets', 'actions/runners/registration-token', 'keys/1', 'releases?x=1']) {
    assert.ok((await callTool(server, 'api_get', { repo: 'me/app', path })).isError, path);
  }
  assert.equal(f.calls.length, 0);
  assert.ok(!(await callTool(server, 'api_get', { repo: 'me/app', path: 'releases' })).isError);
});

test('long answers are cut', async () => {
  const f = fake({ 'GET /api/v1/repos/me/app/pulls/1.diff': 'x'.repeat(200_000) });
  const server = makeServer(loadSettings(base, () => ''), f.fetchImpl);
  const r = await callTool(server, 'get_pull_diff', { repo: 'me/app', number: 1 });
  assert.ok(r.text.length < 61_000);
  assert.match(r.text, /cut: 140000 more/);
});

test('missing settings give a plain error, not a crash', async () => {
  const server = makeServer(loadSettings({}, () => ''), fake({}).fetchImpl);
  const r = await callTool(server, 'list_repos', {});
  assert.ok(r.isError);
  assert.match(r.text, /FORGEJO_URL and FORGEJO_TOKEN/);
});

test('end to end over stdio against a local HTTP server', async () => {
  const http = createServer((req, res) => {
    if (req.headers.authorization !== `token ${TOKEN}`) { res.writeHead(401); res.end('{"message":"no"}'); return; }
    res.setHeader('content-type', 'application/json');
    if (req.url.startsWith('/api/v1/repos/me/app/issues')) res.end(JSON.stringify([{ number: 1, title: 'Intro fade stutters', state: 'open', labels: [{ name: 'bug' }] }]));
    else { res.writeHead(404); res.end('{"message":"nope"}'); }
  });
  await new Promise((r) => http.listen(0, '127.0.0.1', r));
  const child = spawn(process.execPath, [fileURLToPath(new URL('./server.mjs', import.meta.url))], {
    env: { PATH: process.env.PATH, FORGEJO_URL: `http://127.0.0.1:${http.address().port}`, FORGEJO_TOKEN: TOKEN },
    stdio: ['pipe', 'pipe', 'pipe'],
  });
  let out = ''; let err = '';
  child.stdout.on('data', (d) => { out += d; });
  child.stderr.on('data', (d) => { err += d; });
  const send = (m) => child.stdin.write(JSON.stringify(m) + '\n');
  send({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 't', version: '0' } } });
  send({ jsonrpc: '2.0', method: 'notifications/initialized' });
  send({ jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'list_issues', arguments: { repo: 'me/app' } } });
  child.stdin.end();
  await new Promise((r) => child.on('close', r));
  http.close();
  const lines = out.trim().split('\n').map((l) => JSON.parse(l));
  assert.equal(lines.length, 2);
  assert.equal(lines[0].result.serverInfo.name, 'forgejo');
  assert.match(lines[1].result.content[0].text, /Intro fade stutters/);
  assert.ok(!out.includes(TOKEN) && !err.includes(TOKEN));
});
