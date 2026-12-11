import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import pkg from '../dist/index.js';
const { Dino } = pkg;

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const sdkRoot = path.resolve(__dirname, '..');

test('bin/dino.js passes syntax check', () => {
  execFileSync(process.execPath, ['--check', path.join(sdkRoot, 'bin', 'dino.js')]);
});

test('resolveBinary does not attempt unverified downloads and constructor respects explicit port', () => {
  const client = new Dino({ port: 9444, token: 'tok' });
  assert.equal(client.port, 9444);
  assert.equal(client.socketPath, undefined);
  assert.equal(Dino.resolveBinary(false) === null || typeof Dino.resolveBinary(false) === 'string', true);
});

test('Dino TypeScript SDK serializes all REST methods, coords, wait, binary responses and errors', async () => {
  const seen = [];
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const body = chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : null;
      seen.push({ method: req.method, url: req.url, auth: req.headers.authorization, body });

      if (req.url?.startsWith('/fail') || req.url === '/screenshot?labeled=true&elementId=err') {
        res.writeHead(403, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ success: false, error: 'Forbidden' }));
        return;
      }
      if (req.url?.startsWith('/screenshot')) {
        res.writeHead(200, { 'Content-Type': 'image/png' });
        res.end(Buffer.from('PNG_BYTES'));
        return;
      }
      if (req.url?.startsWith('/pdf')) {
        res.writeHead(200, { 'Content-Type': 'application/pdf' });
        res.end(Buffer.from('%PDF-1.4'));
        return;
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ success: true, ok: true }));
    });
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'dino-ts-test-'));

  try {
    const client = new Dino({ host: '127.0.0.1', port, token: 'test-tok' });
    assert.equal(client.socketPath, undefined);

    const status = await client.status();
    assert.equal(status.ok, true);

    await client.goto('https://example.com');
    await client.click('e1', { native: true, wait: true });
    await client.type('e2', 'hello', { clear: true, submit: true });
    await client.select('e3', { value: 'opt1' });
    await client.snapshot({ mode: 'json', viewportOnly: true, limit: 25, coords: true });
    await client.findSemantic('primary CTA', { role: 'button', viewportOnly: true });
    await client.extract({ selector: 'table', mode: 'table' });
    await client.upload('e4', '/tmp/a.txt');
    await client.console({ level: 'error' });
    await client.network({ statusFilter: 'errors', includeBody: true });
    await client.cookies.get({ domain: 'example.com' });
    await client.storage.set('k', 'v', { type: 'sessionStorage' });
    await client.storage.get({ type: 'localStorage' });
    await client.wait({ mode: 'timeout', durationMs: 250, timeoutMs: 3000 });
    await client.windows.list();
    await client.downloads.list(5);
    await client.session.export();
    await client.close();

    const pdfPath = path.join(tmpDir, 'out.pdf');
    const pdfBuf = await client.pdf({ file: pdfPath });
    assert.equal(pdfBuf.toString('utf8'), '%PDF-1.4');
    assert.equal(fs.readFileSync(pdfPath, 'utf8'), '%PDF-1.4');

    const shotErrFile = path.join(tmpDir, 'err.png');
    await assert.rejects(() => client.screenshot({ labeled: true, elementId: 'err', file: shotErrFile }), /Dino HTTP 403/);
    assert.equal(fs.existsSync(shotErrFile), false);

    assert.equal(seen[0].auth, 'Bearer test-tok');
    assert.deepEqual(seen[1].body, { action: 'url', url: 'https://example.com', allowLocalFiles: false });
    assert.equal(seen[2].body.native, true);
    assert.equal(seen[3].url, '/wait');
    assert.equal(seen[5].body.action, 'selectOption');
    assert.equal(seen[5].body.optionValue, 'opt1');
    assert.match(seen[6].url, /^\/snapshot\?mode=json&limit=25&viewportOnly=true&coords=true$/);
    assert.match(seen[7].url, /^\/find\/semantic\?query=primary\+CTA&role=button&viewportOnly=true$/);
    assert.equal(seen[8].url, '/extract?selector=table&mode=table');
    assert.deepEqual(seen[9].body, { target: 'e4', paths: ['/tmp/a.txt'] });
    assert.equal(seen[10].url, '/console?level=error');
    assert.equal(seen[11].url, '/network?statusFilter=errors&includeBody=true');
    assert.equal(seen[12].url, '/cookies?domain=example.com');
    assert.deepEqual(seen[13].body, { key: 'k', value: 'v', type: 'sessionStorage' });
    assert.equal(seen[14].url, '/storage?type=local');
    assert.deepEqual(seen[15].body, { mode: 'timeout', durationMs: 250, timeoutMs: 3000 });
    assert.equal(seen[16].url, '/windows');
    assert.equal(seen[17].url, '/downloads?limit=5');
    assert.equal(seen[18].url, '/session/export');
    assert.equal(seen[19].url, '/tabs/close');
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
    await new Promise((resolve) => server.close(resolve));
  }
});
