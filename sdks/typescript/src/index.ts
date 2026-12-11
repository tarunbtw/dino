/**
 * Dino Browser TypeScript SDK
 * Ultra-light native macOS agentic browser driver, token-optimized perception, and Unix socket bridge.
 */

import * as http from 'http';
import * as fs from 'fs';
import * as path from 'path';
import * as os from 'os';
import { execFile, execFileSync, spawn } from 'child_process';

export interface DinoOptions {
  port?: number;
  host?: string;
  socketPath?: string;
  token?: string;
}

export interface SnapshotOptions {
  mode?: 'text' | 'json';
  limit?: number;
  offset?: number;
  viewportOnly?: boolean;
  coords?: boolean;
  includeCoords?: boolean;
  target?: string;
  role?: string;
  text?: string;
  depth?: number;
  tabId?: string;
}

export interface WaitOptions {
  mode?: 'auto' | 'stability' | 'selector' | 'networkidle' | 'navigation' | 'url' | 'timeout' | 'text' | 'state';
  selector?: string;
  timeoutMs?: number;
  timeout?: number;
  durationMs?: number;
  duration?: number;
  urlPattern?: string;
  state?: string;
  quietMs?: number;
  idleMs?: number;
  text?: string;
  tabId?: string;
}

export interface ActionOptions {
  target?: string;
  native?: boolean;
  submit?: boolean;
  clear?: boolean;
  wait?: boolean | WaitOptions;
  modifiers?: string[];
  tabId?: string;
}

export interface ScreenshotOptions {
  file?: string;
  labeled?: boolean;
  crop?: boolean;
  fullPage?: boolean;
  clip?: { x: number; y: number; width: number; height: number };
  elementId?: string;
  tabId?: string;
}

export interface PdfOptions {
  file?: string;
  clip?: { x: number; y: number; width: number; height: number };
  tabId?: string;
}

export interface ExtractOptions {
  selector?: string;
  mode?: 'auto' | 'table' | 'jsonld' | 'records' | string;
  tabId?: string;
}

export interface CookieInput {
  name: string;
  value: string;
  domain?: string;
  path?: string;
  secure?: boolean;
  httpOnly?: boolean;
  expires?: number;
}

export interface LaunchOptions {
  headless?: boolean;
  profile?: string;
  idleTimeout?: number;
  port?: number;
  binPath?: string;
  args?: string[];
}

export class Dino {
  readonly port: number;
  readonly host: string;
  readonly socketPath?: string;
  readonly token: string;

  constructor(options: DinoOptions = {}) {
    if (os.platform() !== 'darwin') {
      console.warn('Dino is a native Apple Silicon browser engine and runs on macOS.');
    }
    this.port = options.port ?? 9222;
    this.host = options.host ?? '127.0.0.1';
    if (options.socketPath !== undefined) {
      this.socketPath = options.socketPath || undefined;
    } else if (options.port !== undefined || options.host !== undefined) {
      this.socketPath = undefined;
    } else {
      this.socketPath = Dino.resolveSocketPath();
    }
    this.token = options.token ?? Dino.loadToken();
  }

  static loadToken(): string {
    if (process.env.DINO_TOKEN) return process.env.DINO_TOKEN.trim();
    const dinoTokenFile = path.join(os.homedir(), '.dino', 'agent-token');
    try {
      if (fs.existsSync(dinoTokenFile)) {
        return fs.readFileSync(dinoTokenFile, 'utf8').trim();
      }
    } catch {
      // ignore token read error
    }
    return '';
  }

  private static isProcessAlive(pid: unknown): boolean {
    if (typeof pid !== 'number' || !Number.isInteger(pid) || pid <= 0) return false;
    try {
      process.kill(pid, 0);
      return true;
    } catch (err: any) {
      return err?.code === 'EPERM';
    }
  }

  static resolveSocketPath(profile?: string): string | undefined {
    const dinoDir = path.join(os.homedir(), '.dino');
    const workersDir = path.join(dinoDir, 'workers');

    // 1. Check live worker descriptors
    if (fs.existsSync(workersDir)) {
      try {
        const files = fs.readdirSync(workersDir).filter((f: string) => f.startsWith('worker-') && f.endsWith('.json'));
        for (const file of files) {
          try {
            const raw = fs.readFileSync(path.join(workersDir, file), 'utf8');
            const data = JSON.parse(raw);
            if (!Dino.isProcessAlive(data.pid)) continue;
            if (typeof data.socketPath !== 'string' || !fs.existsSync(data.socketPath)) continue;
            if (!profile || data.profile === profile) {
              return data.socketPath;
            }
          } catch {
            // ignore malformed worker descriptor
          }
        }
      } catch {
        // ignore directory scan error
      }
    }

    if (profile) {
      return undefined;
    }

    // 2. Default socket ~/.dino/dino.sock
    const defaultSock = path.join(dinoDir, 'dino.sock');
    if (fs.existsSync(defaultSock)) return defaultSock;

    // 3. Fallback to any active worker socket without stale JSON mismatch
    if (fs.existsSync(workersDir)) {
      try {
        const sock = fs.readdirSync(workersDir).find((f: string) => f.endsWith('.sock'));
        if (sock) return path.join(workersDir, sock);
      } catch {
        // ignore directory scan error
      }
    }
    return undefined;
  }

  static resolveBinary(_autoDownload: boolean = false): string | null {
    if (process.env.DINO_BIN && fs.existsSync(process.env.DINO_BIN)) {
      return process.env.DINO_BIN;
    }

    const candidates = [
      '/Applications/Dino.app/Contents/MacOS/Dino',
      '/Applications/Dino.app/Contents/MacOS/dino',
      path.join(os.homedir(), '.dino', 'Dino.app', 'Contents', 'MacOS', 'Dino'),
      path.join(os.homedir(), '.dino', 'bin', 'dino')
    ];
    for (const candidate of candidates) {
      if (fs.existsSync(candidate)) return candidate;
    }

    try {
      const resolved = execFileSync('/usr/bin/which', ['dino'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
      if (resolved && fs.existsSync(resolved)) return resolved;
    } catch {
      // not on PATH
    }

    return null;
  }

  static async waitForSocket(profile?: string, timeoutMs: number = 3000): Promise<string> {
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      const sock = Dino.resolveSocketPath(profile);
      if (sock && fs.existsSync(sock)) return sock;
      await new Promise(r => setTimeout(r, 50));
    }
    throw new Error(`Dino socket not found after ${timeoutMs}ms. Ensure engine is running.`);
  }

  /**
   * Spawns an isolated background Dino engine and returns a connected Dino client instance.
   */
  static async launch(options: LaunchOptions = {}): Promise<Dino> {
    const headless = options.headless ?? true;
    const profile = options.profile ?? 'agent';
    const idleTimeout = options.idleTimeout ?? 60;
    const binary = options.binPath ?? Dino.resolveBinary(false);

    if (!binary) {
      throw new Error('Dino binary not found. Install via "brew install tarunbtw/tap/dino", "npx dino-browser install", or set DINO_BIN.');
    }

    if (headless && !(options.args || []).length) {
      const startArgs = ['start', '--profile', profile, '--idle-timeout', String(idleTimeout)];
      if (options.port) startArgs.push('--port', String(options.port));

      const stdout = await new Promise<string>((resolve, reject) => {
        execFile(binary, startArgs, { env: process.env, timeout: 15000 }, (err, out, errOut) => {
          if (err) {
            reject(new Error(`Failed to start Dino worker: ${errOut || err.message}`));
            return;
          }
          resolve(out);
        });
      });

      let parsedPort = options.port;
      let parsedSocket: string | undefined;
      for (const line of stdout.split('\n')) {
        const trimmed = line.trim();
        if (trimmed.includes('Socket:')) {
          const candidate = trimmed.split('Socket:')[1]?.trim();
          if (candidate) parsedSocket = candidate;
        } else if (trimmed.includes('HTTP: http://127.0.0.1:')) {
          const p = Number(trimmed.split(':').pop()?.trim());
          if (Number.isFinite(p) && p > 0) parsedPort = p;
        }
      }
      if (parsedSocket && fs.existsSync(parsedSocket)) {
        return new Dino({ socketPath: parsedSocket, port: parsedPort });
      }
      if (parsedPort) {
        return new Dino({ port: parsedPort });
      }
    }

    const spawnArgs = [...(options.args || [])];
    if (headless && !spawnArgs.includes('--headless')) spawnArgs.push('--headless');
    if (!spawnArgs.includes('--profile')) spawnArgs.push('--profile', profile);
    if (!spawnArgs.includes('--idle-timeout')) spawnArgs.push('--idle-timeout', String(idleTimeout));
    if (options.port) spawnArgs.push('--port', String(options.port));

    const child = spawn(binary, spawnArgs, {
      detached: true,
      stdio: 'ignore',
      env: process.env
    });
    child.unref();

    const socketPath = await Dino.waitForSocket(profile, 4000);
    return new Dino({ socketPath, port: options.port });
  }

  private buildRequestOptions(method: string, endpoint: string, headers: Record<string, string | number>, timeoutMs: number): http.RequestOptions {
    const reqOptions: http.RequestOptions = {
      method,
      headers,
      timeout: timeoutMs
    };
    if (this.socketPath && fs.existsSync(this.socketPath)) {
      reqOptions.socketPath = this.socketPath;
      reqOptions.path = endpoint;
    } else {
      reqOptions.host = this.host;
      reqOptions.port = this.port;
      reqOptions.path = endpoint;
    }
    return reqOptions;
  }

  private request<T = any>(method: string, endpoint: string, body?: any, timeoutMs: number = 30000): Promise<T> {
    return new Promise((resolve, reject) => {
      const payload = body !== undefined ? JSON.stringify(body) : undefined;
      const headers: Record<string, string | number> = {
        'Content-Type': 'application/json'
      };
      if (this.token) {
        headers['Authorization'] = `Bearer ${this.token}`;
      }
      if (payload !== undefined) {
        headers['Content-Length'] = Buffer.byteLength(payload);
      }

      const req = http.request(this.buildRequestOptions(method, endpoint, headers, timeoutMs), (res) => {
        const chunks: Buffer[] = [];
        res.on('data', chunk => chunks.push(chunk));
        res.on('end', () => {
          const raw = Buffer.concat(chunks).toString('utf8');
          if (res.statusCode && res.statusCode >= 400) {
            return reject(new Error(`Dino HTTP ${res.statusCode}: ${raw}`));
          }
          if (!raw) {
            return resolve(undefined as unknown as T);
          }
          try {
            const parsed = JSON.parse(raw);
            resolve(parsed as T);
          } catch {
            resolve(raw as unknown as T);
          }
        });
      });

      req.on('timeout', () => {
        req.destroy();
        reject(new Error(`Dino request timed out after ${timeoutMs}ms`));
      });

      req.on('error', reject);

      if (payload !== undefined) {
        req.write(payload);
      }
      req.end();
    });
  }

  private requestBuffer(endpoint: string, file?: string, timeoutMs: number = 30000): Promise<Buffer> {
    return new Promise((resolve, reject) => {
      const headers: Record<string, string | number> = this.token
        ? { 'Authorization': `Bearer ${this.token}` }
        : {};

      const req = http.request(this.buildRequestOptions('GET', endpoint, headers, timeoutMs), (res) => {
        const chunks: Buffer[] = [];
        res.on('data', chunk => chunks.push(chunk));
        res.on('end', () => {
          const buf = Buffer.concat(chunks);
          if (res.statusCode && res.statusCode >= 400) {
            return reject(new Error(`Dino HTTP ${res.statusCode}: ${buf.toString('utf8')}`));
          }
          if (file) {
            fs.writeFileSync(file, buf);
          }
          resolve(buf);
        });
      });

      req.on('timeout', () => {
        req.destroy();
        reject(new Error(`Dino binary request timed out after ${timeoutMs}ms`));
      });

      req.on('error', reject);
      req.end();
    });
  }

  private async runAction(payload: Record<string, any>, wait?: boolean | WaitOptions, tabId?: string) {
    const res = await this.request('POST', '/action', payload);
    if (wait) {
      const waitOpts: WaitOptions = typeof wait === 'object' ? { ...wait } : { mode: 'auto' };
      if (tabId && !waitOpts.tabId) waitOpts.tabId = tabId;
      await this.wait(waitOpts);
    }
    return res;
  }

  // --- Status & Tabs ---

  async status() {
    return this.request('GET', '/status');
  }

  async tabs(): Promise<any[]> {
    const res = await this.request('GET', '/tabs');
    return res.tabs || [];
  }

  async newTab(url?: string, options: { isGhost?: boolean; select?: boolean } = {}) {
    return this.request('POST', '/tabs/new', {
      url: url || '',
      isGhost: options.isGhost ?? false,
      select: options.select ?? true
    });
  }

  async switchTab(tabIdOrIndex: string | number) {
    const body = typeof tabIdOrIndex === 'number' ? { index: tabIdOrIndex } : { tabId: tabIdOrIndex };
    return this.request('POST', '/tabs/switch', body);
  }

  async closeTab(tabIdOrIndex?: string | number) {
    const body = typeof tabIdOrIndex === 'number' ? { index: tabIdOrIndex } : (tabIdOrIndex ? { tabId: tabIdOrIndex } : {});
    return this.request('POST', '/tabs/close', body);
  }

  async close(tabIdOrIndex?: string | number) {
    return this.closeTab(tabIdOrIndex);
  }

  // --- Navigation ---

  async goto(url: string, options: { allowLocalFiles?: boolean; tabId?: string } = {}) {
    return this.request('POST', '/navigate', {
      action: 'url',
      url,
      allowLocalFiles: options.allowLocalFiles ?? false,
      tabId: options.tabId
    });
  }

  async back(tabId?: string) {
    return this.request('POST', '/navigate', { action: 'back', tabId });
  }

  async forward(tabId?: string) {
    return this.request('POST', '/navigate', { action: 'forward', tabId });
  }

  async reload(tabId?: string) {
    return this.request('POST', '/navigate', { action: 'reload', tabId });
  }

  // --- Perception & Inspection ---

  async snapshot(options: SnapshotOptions = {}) {
    const params = new URLSearchParams();
    if (options.mode) params.append('mode', options.mode);
    if (options.limit !== undefined) params.append('limit', String(options.limit));
    if (options.offset !== undefined) params.append('offset', String(options.offset));
    if (options.viewportOnly) params.append('viewportOnly', 'true');
    if (options.coords ?? options.includeCoords) params.append('coords', 'true');
    if (options.target) params.append('target', options.target);
    if (options.role) params.append('role', options.role);
    if (options.text) params.append('text', options.text);
    if (options.depth !== undefined) params.append('depth', String(options.depth));
    if (options.tabId) params.append('tabId', options.tabId);
    const qs = params.toString();
    return this.request('GET', qs ? `/snapshot?${qs}` : '/snapshot');
  }

  async diff(tabId?: string) {
    const endpoint = tabId ? `/diff?tabId=${encodeURIComponent(tabId)}` : '/diff';
    return this.request('GET', endpoint);
  }

  async find(query: { role?: string; text?: string; selector?: string; viewportOnly?: boolean; tabId?: string }) {
    const params = new URLSearchParams();
    if (query.role) params.append('role', query.role);
    if (query.text) params.append('text', query.text);
    if (query.selector) params.append('selector', query.selector);
    if (query.viewportOnly) params.append('viewportOnly', 'true');
    if (query.tabId) params.append('tabId', query.tabId);
    return this.request('GET', `/find?${params.toString()}`);
  }

  async findSemantic(query: string, options: { role?: string; viewportOnly?: boolean; tabId?: string } = {}) {
    const params = new URLSearchParams({ query });
    if (options.role) params.append('role', options.role);
    if (options.viewportOnly) params.append('viewportOnly', 'true');
    if (options.tabId) params.append('tabId', options.tabId);
    return this.request('GET', `/find/semantic?${params.toString()}`);
  }

  async extract(options: ExtractOptions = {}) {
    const params = new URLSearchParams();
    if (options.selector) params.append('selector', options.selector);
    if (options.mode) params.append('mode', options.mode);
    if (options.tabId) params.append('tabId', options.tabId);
    const qs = params.toString();
    return this.request('GET', qs ? `/extract?${qs}` : '/extract');
  }

  // --- Atomic Actions ---

  async click(target: string, options: ActionOptions = {}) {
    return this.runAction({
      action: 'click',
      target,
      native: options.native ?? false,
      tabId: options.tabId
    }, options.wait, options.tabId);
  }

  async dblclick(target: string, options: ActionOptions = {}) {
    return this.runAction({
      action: 'dblclick',
      target,
      native: options.native ?? false,
      tabId: options.tabId
    }, options.wait, options.tabId);
  }

  async type(target: string, text: string, options: ActionOptions = {}) {
    return this.runAction({
      action: 'type',
      target,
      text,
      submit: options.submit ?? false,
      clear: options.clear ?? false,
      native: options.native ?? false,
      tabId: options.tabId
    }, options.wait, options.tabId);
  }

  async press(key: string, options: { modifiers?: string[]; wait?: boolean | WaitOptions; tabId?: string } = {}) {
    return this.runAction({
      action: 'press',
      key,
      modifiers: options.modifiers,
      tabId: options.tabId
    }, options.wait, options.tabId);
  }

  async select(target: string, option: { value?: string; text?: string; wait?: boolean | WaitOptions; tabId?: string }) {
    return this.runAction({
      action: 'selectOption',
      target,
      optionValue: option.value,
      optionText: option.text,
      tabId: option.tabId
    }, option.wait, option.tabId);
  }

  async scroll(direction: 'up' | 'down' | 'left' | 'right' = 'down', amount: number = 300, options: { native?: boolean; wait?: boolean | WaitOptions; tabId?: string } = {}) {
    return this.runAction({
      action: 'scroll',
      direction,
      amount,
      native: options.native ?? false,
      tabId: options.tabId
    }, options.wait, options.tabId);
  }

  async drag(from: string, to: string, options: { native?: boolean; wait?: boolean | WaitOptions; tabId?: string } = {}) {
    return this.runAction({
      action: 'drag',
      target: from,
      toTarget: to,
      native: options.native ?? true,
      tabId: options.tabId
    }, options.wait, options.tabId);
  }

  async hover(target: string, options: { wait?: boolean | WaitOptions; tabId?: string } = {}) {
    return this.runAction({
      action: 'hover',
      target,
      tabId: options.tabId
    }, options.wait, options.tabId);
  }

  async upload(target: string, files: string | string[], options: { tabId?: string } = {}) {
    const paths = Array.isArray(files) ? files : [files];
    return this.request('POST', '/upload', {
      target,
      paths,
      tabId: options.tabId
    });
  }

  async wait(options: WaitOptions = {}) {
    return this.request('POST', '/wait', {
      mode: options.mode || 'auto',
      selector: options.selector,
      timeoutMs: options.timeoutMs ?? options.timeout,
      durationMs: options.durationMs ?? options.duration,
      urlPattern: options.urlPattern,
      state: options.state,
      quietMs: options.quietMs,
      idleMs: options.idleMs,
      text: options.text,
      tabId: options.tabId
    });
  }

  async evaluate(expression: string, options: { world?: 'isolated' | 'page'; tabId?: string } = {}) {
    const res = await this.request('POST', '/evaluate', {
      expression,
      world: options.world || 'isolated',
      tabId: options.tabId
    });
    return res.result;
  }

  // --- Vision, Screenshots & PDF ---

  async screenshot(options: ScreenshotOptions = {}): Promise<Buffer> {
    const params = new URLSearchParams();
    if (options.labeled) params.append('labeled', 'true');
    if (options.crop) params.append('somCrop', 'true');
    if (options.fullPage) params.append('fullPage', 'true');
    if (options.elementId) params.append('elementId', options.elementId);
    if (options.clip) {
      params.append('clip', `${options.clip.x},${options.clip.y},${options.clip.width},${options.clip.height}`);
    }
    if (options.tabId) params.append('tabId', options.tabId);

    const qs = params.toString();
    return this.requestBuffer(qs ? `/screenshot?${qs}` : '/screenshot', options.file);
  }

  async pdf(options: PdfOptions = {}): Promise<Buffer> {
    const params = new URLSearchParams();
    if (options.clip) {
      params.append('clip', `${options.clip.x},${options.clip.y},${options.clip.width},${options.clip.height}`);
    }
    if (options.tabId) params.append('tabId', options.tabId);

    const qs = params.toString();
    return this.requestBuffer(qs ? `/pdf?${qs}` : '/pdf', options.file);
  }

  // --- Telemetry ---

  async console(options: { level?: string; tabId?: string } = {}) {
    const params = new URLSearchParams();
    if (options.level) params.append('level', options.level);
    if (options.tabId) params.append('tabId', options.tabId);
    const qs = params.toString();
    return this.request('GET', qs ? `/console?${qs}` : '/console');
  }

  async clearConsole(tabId?: string) {
    const qs = tabId ? `?tabId=${encodeURIComponent(tabId)}` : '';
    return this.request('DELETE', `/console${qs}`);
  }

  async network(options: { statusFilter?: string; includeBody?: boolean; tabId?: string } = {}) {
    const params = new URLSearchParams();
    if (options.statusFilter) params.append('statusFilter', options.statusFilter);
    if (options.includeBody) params.append('includeBody', 'true');
    if (options.tabId) params.append('tabId', options.tabId);
    const qs = params.toString();
    return this.request('GET', qs ? `/network?${qs}` : '/network');
  }

  async clearNetwork(tabId?: string) {
    const qs = tabId ? `?tabId=${encodeURIComponent(tabId)}` : '';
    return this.request('DELETE', `/network${qs}`);
  }

  // --- Subsystems ---

  readonly cookies = {
    get: (options: { domain?: string; allDomains?: boolean; tabId?: string } = {}) => {
      const params = new URLSearchParams();
      if (options.domain) params.append('domain', options.domain);
      if (options.allDomains) params.append('allDomains', 'true');
      if (options.tabId) params.append('tabId', options.tabId);
      const qs = params.toString();
      return this.request('GET', qs ? `/cookies?${qs}` : '/cookies');
    },
    set: (cookies: CookieInput | CookieInput[], options: { domain?: string; tabId?: string } = {}) => {
      const body = Array.isArray(cookies)
        ? { cookies, domain: options.domain, tabId: options.tabId }
        : { ...cookies, domain: cookies.domain ?? options.domain, tabId: options.tabId };
      return this.request('POST', '/cookies', body);
    },
    clear: (options: { domain?: string; allDomains?: boolean; tabId?: string } = {}) => {
      return this.request('DELETE', '/cookies', {
        domain: options.domain,
        allDomains: options.allDomains ?? false,
        tabId: options.tabId
      });
    }
  };

  readonly storage = {
    get: (options: { type?: 'all' | 'local' | 'session' | 'cookies' | 'localStorage' | 'sessionStorage'; redact?: boolean; tabId?: string } = {}) => {
      const params = new URLSearchParams();
      if (options.type) {
        const mappedType = options.type === 'localStorage' ? 'local' : (options.type === 'sessionStorage' ? 'session' : options.type);
        params.append('type', mappedType);
      }
      if (options.redact === false) params.append('redact', 'false');
      if (options.tabId) params.append('tabId', options.tabId);
      const qs = params.toString();
      return this.request('GET', qs ? `/storage?${qs}` : '/storage');
    },
    set: (key: string, value: string, options: { type?: 'localStorage' | 'sessionStorage'; tabId?: string } = {}) => {
      return this.request('POST', '/storage', {
        key,
        value,
        type: options.type ?? 'localStorage',
        tabId: options.tabId
      });
    },
    clear: (options: { type?: 'all' | 'local' | 'session' | 'cookies'; key?: string; tabId?: string } = {}) => {
      return this.request('DELETE', '/storage', {
        type: options.type ?? 'all',
        key: options.key,
        tabId: options.tabId
      });
    }
  };

  readonly downloads = {
    list: (limit?: number) => {
      const qs = limit !== undefined ? `?limit=${limit}` : '';
      return this.request('GET', `/downloads${qs}`);
    },
    last: () => this.request('GET', '/downloads/last'),
    wait: (options: { timeoutMs?: number; filename?: string; since?: string | number } = {}) => {
      return this.request('POST', '/downloads/wait', options);
    },
    delete: (filename: string) => {
      return this.request('DELETE', '/downloads', { filename });
    }
  };

  readonly session = {
    export: (tabId?: string) => {
      const qs = tabId ? `?tabId=${encodeURIComponent(tabId)}` : '';
      return this.request('GET', `/session/export${qs}`);
    },
    import: (state: { cookies?: any[]; origins?: any[] }, tabId?: string) => {
      const qs = tabId ? `?tabId=${encodeURIComponent(tabId)}` : '';
      return this.request('POST', `/session/import${qs}`, state);
    }
  };

  readonly playbook = {
    record: (name: string) => this.request('POST', '/playbook/record', { name }),
    stop: () => this.request('POST', '/playbook/stop'),
    run: (name: string, variables: Record<string, string> = {}) =>
      this.request('POST', '/playbook/replay', { name, variables }),
    list: () => this.request('GET', '/playbook/list'),
    export: (name: string) => this.request('GET', `/playbook/export?name=${encodeURIComponent(name)}`),
    delete: (name: string) => this.request('DELETE', `/playbook?name=${encodeURIComponent(name)}`)
  };

  readonly route = {
    block: (pattern: string) => this.request('POST', '/route', { pattern, action: 'abort' }),
    mock: (pattern: string, body: any, status: number = 200, headers?: Record<string, string>) =>
      this.request('POST', '/route', { pattern, action: 'mock', body, status, headers }),
    list: () => this.request('GET', '/route/list'),
    clear: () => this.request('DELETE', '/route')
  };

  readonly windows = {
    list: () => this.request('GET', '/windows'),
    create: (options: { url?: string } = {}) => this.request('POST', '/windows/new', options),
    focus: (windowId: string) => this.request('POST', '/windows/focus', { windowId }),
    close: (windowId?: string) => this.request('POST', '/windows/close', windowId ? { windowId } : {})
  };

  readonly dialog = {
    get: (tabId?: string) => this.request('GET', tabId ? `/dialog?tabId=${encodeURIComponent(tabId)}` : '/dialog'),
    handle: (options: { policy?: string; action?: string; response?: string; tabId?: string }) =>
      this.request('POST', '/dialog', options)
  };

  readonly hitl = {
    status: () => this.request('GET', '/hitl/status'),
    resolve: () => this.request('POST', '/hitl/resolve')
  };
}

export const dino = new Dino();
export default Dino;
