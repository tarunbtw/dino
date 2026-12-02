import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pkg from '../dist/index.js';
const { Dino } = pkg;

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const sdkRoot = path.resolve(__dirname, '..');

test('bin/dino.js passes syntax check', () => {
  execFileSync(process.execPath, ['--check', path.join(sdkRoot, 'bin', 'dino.js')]);
});

test('Dino TypeScript SDK client serializes requests and parses errors', async () => {
  const seen = [];
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const body = chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : null;
      seen.push({ method: req.method, url: req.url, auth: req.headers.authorization, body });
      if (req.url === '/fail') {
        res.writeHead(403, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ success: false, error: 'Forbidden' }));
        return;
      }
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ success: true, ok: true }));
    });
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  try {
    const client = new Dino({ host: '127.0.0.1', port, socketPath: '', token: 'test-tok' });
    const status = await client.status();
    assert.equal(status.ok, true);

    await client.goto('https://example.com');
    await client.click('e1', { native: true });
    await client.type('e2', 'hello', { clear: true, submit: true });
    await client.snapshot({ mode: 'json', viewportOnly: true, limit: 25 });

    await assert.rejects(() => client.request('GET', '/fail'), /Dino HTTP 403/);

    assert.equal(seen[0].auth, 'Bearer test-tok');
    assert.deepEqual(seen[1].body, { action: 'url', url: 'https://example.com', allowLocalFiles: false });
    assert.equal(seen[2].body.native, true);
    assert.equal(seen[3].body.submit, true);
    assert.match(seen[4].url, /^\/snapshot\?mode=json&limit=25&viewportOnly=true$/);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});
