import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, '..');
const builtApp = process.argv[2];
if (!builtApp) {
  console.error('Usage: node scripts/live_e2e.mjs <path-to-Dino.app>');
  process.exit(1);
}
const binaryPath = path.join(builtApp, 'Contents/MacOS/Dino');
assert(fs.existsSync(binaryPath), `Missing binary at ${binaryPath}`);

function getFreePort() {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.unref();
    srv.on('error', reject);
    srv.listen(0, '127.0.0.1', () => {
      const addr = srv.address();
      srv.close(() => resolve(addr.port));
    });
  });
}

function unixRequest(socketPath, method, reqPath, bodyObj, token) {
  return new Promise((resolve, reject) => {
    const payload = bodyObj !== undefined ? Buffer.from(JSON.stringify(bodyObj)) : null;
    const headers = { Host: 'localhost' };
    if (token) headers.Authorization = `Bearer ${token}`;
    if (payload) {
      headers['Content-Type'] = 'application/json';
      headers['Content-Length'] = String(payload.length);
    }
    const req = http.request({ socketPath, path: reqPath, method, headers }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve({ status: res.statusCode, body: Buffer.concat(chunks) }));
    });
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

function tcpRequest(port, method, reqPath, bodyObj, token) {
  return new Promise((resolve, reject) => {
    const payload = bodyObj !== undefined ? Buffer.from(JSON.stringify(bodyObj)) : null;
    const headers = { Host: `127.0.0.1:${port}` };
    if (token) headers.Authorization = `Bearer ${token}`;
    if (payload) {
      headers['Content-Type'] = 'application/json';
      headers['Content-Length'] = String(payload.length);
    }
    const req = http.request({ hostname: '127.0.0.1', port, path: reqPath, method, headers }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve({ status: res.statusCode, body: Buffer.concat(chunks) }));
    });
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

function encodeWSFrame(text) {
  const payload = Buffer.from(text, 'utf8');
  const mask = crypto.randomBytes(4);
  let header;
  if (payload.length < 126) {
    header = Buffer.alloc(2);
    header[0] = 0x81;
    header[1] = 0x80 | payload.length;
  } else {
    header = Buffer.alloc(4);
    header[0] = 0x81;
    header[1] = 0x80 | 126;
    header.writeUInt16BE(payload.length, 2);
  }
  const masked = Buffer.alloc(payload.length);
  for (let i = 0; i < payload.length; i++) masked[i] = payload[i] ^ mask[i % 4];
  return Buffer.concat([header, mask, masked]);
}

function decodeWSFrames(buf) {
  const frames = [];
  let offset = 0;
  while (offset + 2 <= buf.length) {
    const opcode = buf[offset] & 0x0f;
    let len = buf[offset + 1] & 0x7f;
    let hdrLen = 2;
    if (len === 126) {
      if (offset + 4 > buf.length) break;
      len = buf.readUInt16BE(offset + 2);
      hdrLen = 4;
    } else if (len === 127) {
      if (offset + 10 > buf.length) break;
      len = Number(buf.readBigUInt64BE(offset + 2));
      hdrLen = 10;
    }
    if (offset + hdrLen + len > buf.length) break;
    frames.push({ opcode, data: buf.subarray(offset + hdrLen, offset + hdrLen + len).toString('utf8') });
    offset += hdrLen + len;
  }
  return { frames, rest: buf.subarray(offset) };
}

async function runCDPCheck(port, token, targetPath) {
  return new Promise((resolve, reject) => {
    const key = crypto.randomBytes(16).toString('base64');
    const sock = net.createConnection({ host: '127.0.0.1', port }, () => {
      sock.write(
        `GET ${targetPath} HTTP/1.1\r\n` +
        `Host: 127.0.0.1:${port}\r\n` +
        `Upgrade: websocket\r\n` +
        `Connection: Upgrade\r\n` +
        `Authorization: Bearer ${token}\r\n` +
        `Sec-WebSocket-Key: ${key}\r\n` +
        `Sec-WebSocket-Version: 13\r\n\r\n`
      );
    });
    let upgraded = false;
    let acc = Buffer.alloc(0);
    let sawTargets = false;
    let evalValue = null;
    let sawHistory = false;
    let sawCookies = false;
    let goNodeId = 0;
    const timer = setTimeout(() => {
      sock.destroy();
      reject(new Error('CDP WebSocket timeout'));
    }, 8000);

    sock.on('data', (chunk) => {
      acc = Buffer.concat([acc, chunk]);
      if (!upgraded) {
        const idx = acc.indexOf('\r\n\r\n');
        if (idx === -1) return;
        const headerText = acc.subarray(0, idx).toString('utf8');
        if (!headerText.startsWith('HTTP/1.1 101')) {
          clearTimeout(timer);
          sock.destroy();
          reject(new Error(`Unexpected CDP upgrade response: ${headerText}`));
          return;
        }
        upgraded = true;
        acc = acc.subarray(idx + 4);
        sock.write(encodeWSFrame(JSON.stringify({ id: 1, method: 'Target.getTargets' })));
        sock.write(encodeWSFrame(JSON.stringify({
          id: 2,
          method: 'Runtime.evaluate',
          params: { expression: '1 + 41', returnByValue: true }
        })));
        sock.write(encodeWSFrame(JSON.stringify({ id: 3, method: 'Page.getNavigationHistory' })));
        sock.write(encodeWSFrame(JSON.stringify({ id: 4, method: 'Network.getCookies' })));
        sock.write(encodeWSFrame(JSON.stringify({ id: 5, method: 'DOM.querySelector', params: { nodeId: 1, selector: '#go' } })));
      }
      if (upgraded && acc.length > 0) {
        const parsed = decodeWSFrames(acc);
        acc = parsed.rest;
        for (const f of parsed.frames) {
          if (f.opcode !== 1) continue;
          const msg = JSON.parse(f.data);
          if (msg.id === 1 && Array.isArray(msg.result?.targetInfos)) {
            sawTargets = true;
          }
          if (msg.id === 2) {
            evalValue = msg.result?.result?.value;
          }
          if (msg.id === 3 && Array.isArray(msg.result?.entries)) {
            sawHistory = true;
          }
          if (msg.id === 4 && Array.isArray(msg.result?.cookies)) {
            sawCookies = true;
          }
          if (msg.id === 5 && typeof msg.result?.nodeId === 'number') {
            goNodeId = msg.result.nodeId;
          }
          if (sawTargets && evalValue === 42 && sawHistory && sawCookies && goNodeId >= 2) {
            clearTimeout(timer);
            sock.end();
            resolve();
            return;
          }
        }
      }
    });
    sock.on('error', (err) => {
      clearTimeout(timer);
      reject(err);
    });
  });
}

async function runMCPCheck(env) {
  return new Promise((resolve, reject) => {
    const mcp = spawn(binaryPath, ['mcp'], { env, stdio: ['pipe', 'pipe', 'pipe'] });
    let stdoutBuf = '';
    const got = {};
    const timer = setTimeout(() => {
      mcp.kill('SIGKILL');
      reject(new Error(`MCP check timed out. Received keys: ${Object.keys(got).join(',')}`));
    }, 8000);

    mcp.stdout.on('data', (d) => {
      stdoutBuf += d.toString('utf8');
      const lines = stdoutBuf.split('\n');
      stdoutBuf = lines.pop() ?? '';
      for (const line of lines) {
        if (!line.trim()) continue;
        const msg = JSON.parse(line);
        if (msg.id !== undefined) got[msg.id] = msg;
        if (got[1] && got[2] && got[3] && got[4]) {
          clearTimeout(timer);
          mcp.kill('SIGTERM');
          try {
            assert.equal(got[1].result.serverInfo.name, 'dino-browser');
            assert(Array.isArray(got[2].result.tools) && got[2].result.tools.length > 10);
            assert.equal(Boolean(got[3].result.isError), false);
            assert.equal(Boolean(got[4].result.isError), false);
            const evalText = got[4].result.content?.[0]?.text ?? '';
            assert(evalText.includes('Dino E2E'), `Unexpected MCP eval output: ${evalText}`);
            resolve();
          } catch (e) {
            reject(e);
          }
        }
      }
    });
    mcp.on('error', (e) => { clearTimeout(timer); reject(e); });

    const reqs = [
      { jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-11-25' } },
      { jsonrpc: '2.0', id: 2, method: 'tools/list', params: {} },
      { jsonrpc: '2.0', id: 3, method: 'tools/call', params: { name: 'dino_status', arguments: {} } },
      { jsonrpc: '2.0', id: 4, method: 'tools/call', params: { name: 'dino_evaluate', arguments: { script: "document.getElementById('out').textContent" } } },
    ];
    for (const r of reqs) mcp.stdin.write(JSON.stringify(r) + '\n');
  });
}

const tmpHome = fs.mkdtempSync(path.join(os.tmpdir(), 'dino_e2e_'));
const sockPath = path.join(tmpHome, 'worker.sock');
const token = crypto.randomBytes(24).toString('hex');
const port = await getFreePort();

const fixtureHTML = `<!doctype html><html><head><title>E2E Fixture</title></head><body>
  <input id="name" type="text" />
  <select id="choice">
    <option value="alpha">Alpha</option>
    <option value="beta">Beta</option>
  </select>
  <button id="go" onclick="document.getElementById('out').textContent = document.getElementById('name').value + ':' + document.getElementById('choice').value">Go</button>
  <div id="out"></div>
</body></html>`;

const fixtureServer = http.createServer((req, res) => {
  res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
  res.end(fixtureHTML);
});
await new Promise((resolve) => fixtureServer.listen(0, '127.0.0.1', resolve));
const fixturePort = fixtureServer.address().port;

const childEnv = {
  ...process.env,
  HOME: tmpHome,
  DINO_TOKEN: token,
  DINO_AGENT_PORT: String(port),
  DINO_SOCKET_PATH: sockPath,
};

let worker = null;
try {
  worker = spawn(
    binaryPath,
    ['headless', '--port', String(port), '--socket', sockPath, '--profile', 'ephemeral', '--no-reap'],
    { env: childEnv, stdio: ['ignore', 'pipe', 'pipe'] }
  );

  // Wait for UNIX socket + /status ready
  let ready = false;
  for (let i = 0; i < 60; i++) {
    if (fs.existsSync(sockPath)) {
      try {
        const res = await unixRequest(sockPath, 'GET', '/status', undefined, token);
        if (res.status === 200) {
          ready = true;
          break;
        }
      } catch {
        // retry
      }
    }
    await new Promise((r) => setTimeout(r, 150));
  }
  assert(ready, 'Headless Dino worker failed to become ready');

  // 1. Auth guard + UNIX socket navigation/snapshot/act/eval/storage/pdf/windows
  const publicHealth = await tcpRequest(port, 'GET', '/status');
  assert.equal(publicHealth.status, 200);
  assert.equal(JSON.parse(publicHealth.body.toString('utf8')).authRequired, true);
  const unauthTabs = await tcpRequest(port, 'GET', '/tabs');
  assert.equal(unauthTabs.status, 401, 'Unauthenticated /tabs TCP request must fail with 401');

  const navRes = await unixRequest(sockPath, 'POST', '/navigate', { url: `http://127.0.0.1:${fixturePort}/` }, token);
  assert.equal(navRes.status, 200);

  const snapRes = await unixRequest(sockPath, 'GET', '/snapshot', undefined, token);
  assert.equal(snapRes.status, 200);
  const snapJson = JSON.parse(snapRes.body.toString('utf8'));
  assert.equal(snapJson.success, true);
  assert(snapJson.totalElements >= 3 && typeof snapJson.summary === 'string' && snapJson.summary.includes('E2E Fixture'));

  const snapFullRes = await unixRequest(sockPath, 'GET', '/snapshot?mode=json', undefined, token);
  assert.equal(snapFullRes.status, 200);
  const snapFullJson = JSON.parse(snapFullRes.body.toString('utf8'));
  assert(Array.isArray(snapFullJson.elements) && snapFullJson.elements.length >= 3);

  assert.equal((await unixRequest(sockPath, 'POST', '/action', { action: 'type', target: '#name', text: 'Dino E2E 🚀', clear: true }, token)).status, 200);
  assert.equal((await unixRequest(sockPath, 'POST', '/action', { action: 'selectOption', target: '#choice', optionValue: 'beta' }, token)).status, 200);
  assert.equal((await unixRequest(sockPath, 'POST', '/action', { action: 'click', target: '#go' }, token)).status, 200);

  const evalRes = await unixRequest(sockPath, 'POST', '/eval', { expression: "document.getElementById('out').textContent" }, token);
  assert.equal(evalRes.status, 200);
  assert.equal(JSON.parse(evalRes.body.toString('utf8')).result, 'Dino E2E 🚀:beta');

  // Diff uses prior /snapshot baseline cleanly, /dialog GET responds, and mock routes capture body telemetry
  const diffJson = JSON.parse((await unixRequest(sockPath, 'GET', '/diff', undefined, token)).body.toString('utf8'));
  assert.equal(diffJson.hasBaseline, true, 'snapshot must seed /diff baseline');
  assert.equal((await unixRequest(sockPath, 'GET', '/dialog', undefined, token)).status, 200);
  assert.equal((await unixRequest(sockPath, 'POST', '/route', { pattern: '*/api/e2e_mock', action: 'mock', body: { ok: true } }, token)).status, 200);
  assert.equal((await unixRequest(sockPath, 'POST', '/eval', { expression: "fetch('/api/e2e_mock').then(r => r.text())" }, token)).status, 200);
  const netJson = JSON.parse((await unixRequest(sockPath, 'GET', '/network?includeBody=true', undefined, token)).body.toString('utf8'));
  assert(netJson.entries.some((e) => (e.url || '').includes('/api/e2e_mock') && (e.body || '').includes('"ok":true')), 'Mocked network entry must capture body');

  // Storage set & get
  assert.equal((await unixRequest(sockPath, 'POST', '/storage', { action: 'set', type: 'local', key: 'e2e_k', value: 'ok' }, token)).status, 200);
  const storRes = await unixRequest(sockPath, 'GET', '/storage?type=local&redact=false', undefined, token);
  assert.equal(storRes.status, 200);
  assert.equal(JSON.parse(storRes.body.toString('utf8')).localStorage.e2e_k, 'ok');

  // PDF generation
  const pdfRes = await unixRequest(sockPath, 'POST', '/pdf', {}, token);
  assert.equal(pdfRes.status, 200);
  assert(pdfRes.body.subarray(0, 5).toString('utf8') === '%PDF-', 'Expected valid PDF header');

  // Tabs & windows REST endpoints
  const winList = JSON.parse((await unixRequest(sockPath, 'GET', '/windows', undefined, token)).body.toString('utf8'));
  assert.equal(winList.success, true);
  assert(Array.isArray(winList.windows));
  const badTab = await unixRequest(sockPath, 'POST', '/tabs/new', { url: 'javascript:alert(1)' }, token);
  assert.equal(badTab.status, 400);
  const tabNewRes = JSON.parse((await unixRequest(sockPath, 'POST', '/tabs/new', { url: 'about:blank', select: false }, token)).body.toString('utf8'));
  assert.equal(tabNewRes.success, true);
  const createdTabId = tabNewRes.tab?.id || tabNewRes.tabId;
  assert(createdTabId);
  assert.equal((await unixRequest(sockPath, 'POST', '/tabs/close', { tabId: createdTabId }, token)).status, 200);

  // OAuth / window.open popup tracks openerTabId
  const beforeTabs = JSON.parse((await unixRequest(sockPath, 'GET', '/tabs', undefined, token)).body.toString('utf8')).tabs;
  const mainTabId = beforeTabs.find((t) => t.active)?.id || beforeTabs[0].id;
  await unixRequest(sockPath, 'POST', '/eval', { expression: "Boolean(window.open('about:blank', 'oauth_pop'))", world: 'page' }, token);
  const afterPopupTabs = JSON.parse((await unixRequest(sockPath, 'GET', '/tabs', undefined, token)).body.toString('utf8')).tabs;
  const popupTab = afterPopupTabs.find((t) => t.openerTabId === mainTabId);
  assert(popupTab, 'window.open popup must expose openerTabId in GET /tabs');
  await unixRequest(sockPath, 'POST', '/tabs/close', { tabId: popupTab.id }, token);
  await unixRequest(sockPath, 'POST', '/tabs/switch', { tabId: mainTabId }, token);

  // 2. Real CDP WebSocket discovery + handshake + Runtime.evaluate
  const listRes = await tcpRequest(port, 'GET', '/json/list', undefined, token);
  assert.equal(listRes.status, 200);
  const targets = JSON.parse(listRes.body.toString('utf8'));
  assert(targets.length >= 1 && targets[0].id);
  await runCDPCheck(port, token, `/devtools/page/${targets[0].id}?token=${encodeURIComponent(token)}`);

  // 3. Real Dino MCP stdio server round-trip
  await runMCPCheck(childEnv);

  // 4. Real TypeScript SDK round-trip
  const { Dino } = await import(path.join(rootDir, 'sdks/typescript/dist/index.js'));
  const tsClient = new Dino({ port, socketPath: sockPath, token });
  const tsStatus = await tsClient.status();
  assert(tsStatus.tabCount >= 1);
  const tsEval = await tsClient.evaluate("document.getElementById('out').textContent");
  assert.equal(tsEval, 'Dino E2E 🚀:beta');
  const tsWait = await tsClient.wait({ mode: 'timeout', durationMs: 30 });
  assert.equal(tsWait.waitedMs, 30);
  const tsStor = await tsClient.storage.get({ type: 'localStorage', redact: false });
  assert.equal(tsStor.localStorage?.e2e_k, 'ok');
  const tsWins = await tsClient.windows.list();
  assert.equal(tsWins.success, true);

  // 5. Real Python SDK round-trip
  const pyOut = execFileSync(
    'python3',
    [
      '-c',
      `import sys; sys.path.insert(0, ${JSON.stringify(path.join(rootDir, 'sdks/python'))}); ` +
      `from dino_browser import Dino; ` +
      `c = Dino(port=${port}, socket_path=${JSON.stringify(sockPath)}, token=${JSON.stringify(token)}); ` +
      `s = c.status(); assert s['tabCount'] >= 1; ` +
      `ev = c.evaluate("document.getElementById('out').textContent"); ` +
      `assert ev == 'Dino E2E 🚀:beta', ev; ` +
      `w = c.wait(mode='timeout', duration_ms=30); assert w['waitedMs'] == 30, w; ` +
      `st = c.storage.get('localStorage', redact=False); assert st['localStorage']['e2e_k'] == 'ok', st; ` +
      `wl = c.windows.list(); assert wl['success'] is True; print('PY_E2E_OK')`
    ],
    { encoding: 'utf8' }
  );
  assert(pyOut.includes('PY_E2E_OK'));

  // 6. Real cold CLI auto-boot ('dino goto <url> -s' with empty HOME and no pre-started worker)
  worker.kill('SIGKILL');
  worker = null;
  const autoHome = fs.mkdtempSync(path.join(os.tmpdir(), 'dino_autoboot_'));
  try {
    const autoEnv = { ...process.env, HOME: autoHome };
    delete autoEnv.DINO_AGENT_PORT;
    delete autoEnv.DINO_SOCKET_PATH;
    delete autoEnv.DINO_TOKEN;
    const { execFile } = await import('node:child_process');
    const autoOut = await new Promise((resolve, reject) => {
      execFile(binaryPath, ['goto', `http://127.0.0.1:${fixturePort}/`, '-s'], { env: autoEnv, encoding: 'utf8' }, (err, stdout, stderr) => {
        if (err) {
          reject(new Error(`Cold auto-boot failed: ${stderr || err.message}`));
          return;
        }
        resolve(stdout);
      });
    });
    assert(autoOut.includes('E2E Fixture'), `Cold auto-boot snap output missing fixture title: ${autoOut}`);
  } finally {
    try {
      execFileSync(binaryPath, ['stop', '--workers'], {
        env: { ...process.env, HOME: autoHome },
        stdio: 'ignore',
      });
    } catch {}
    fs.rmSync(autoHome, { recursive: true, force: true });
  }

  console.log('✔ Live E2E passed: REST/Socket, Multi-Window, Storage, PDF, CDP WebSocket, MCP stdio, TS SDK, Python SDK, Cold Auto-Boot');
} finally {
  if (worker) {
    worker.kill('SIGKILL');
  }
  fixtureServer.close();
  fs.rmSync(tmpHome, { recursive: true, force: true });
}
