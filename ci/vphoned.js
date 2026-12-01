'use strict';

// A minimal client for vphoned's HTTP API (vphone-cli's guest daemon, vsock port 1339).
//
// Node has no AF_VSOCK, so a request goes through one of:
//   - TCP (host + port): a bridge such as
//       socat TCP-LISTEN:13390,bind=127.0.0.1,reuseaddr,fork \
//             VSOCK-CONNECT:3:1339,setsockopt=40:2:x0000400000000000,setsockopt=40:0:x0000400000000000
//     or an SSH tunnel to a remote host running that bridge;
//   - socat (default): one `socat` child per request, as tools/vphoned.sh does.
// vphoned drops a half-closed connection before it answers, so the write side stays open
// until the reply is complete.

const net = require('node:net');
const { spawn } = require('node:child_process');

// 4 MiB vsock buffers: Linux caps the send credit at this size and iOS only sends a credit
// update when its 512 KiB window is nearly full, so a larger upload would stall with 256 KiB.
const VSOCK_BUF = 'x0000400000000000';

class VphonedError extends Error {
  constructor(method, error) {
    const code = (error && error.code) || 'unknown';
    super(`vphoned ${method}: ${code}: ${(error && error.message) || JSON.stringify(error)}`);
    this.code = code;
    this.method = method;
    this.vphoned = error;
  }
}

class VphonedClient {
  /**
   * @param {object} opts
   * @param {number} [opts.cid=3] guest vsock CID (socat mode)
   * @param {string} [opts.host] TCP bridge host (TCP mode when set)
   * @param {number} [opts.port=13390] TCP bridge port
   * @param {string} [opts.socat='socat'] socat binary
   * @param {number} [opts.timeoutMs=300000] per-request timeout
   * @param {object} [opts.log] logger with debug()
   */
  constructor(opts = {}) {
    this.cid = opts.cid ?? 3;
    this.host = opts.host;
    this.port = opts.port ?? 13390;
    this.socat = opts.socat || 'socat';
    this.timeoutMs = opts.timeoutMs ?? 300000;
    this.log = opts.log;
    this.nextId = 1;
    // One request at a time: on a slow emulated guest, parallel requests only queue inside
    // vphoned and make each one time out.
    this.queue = Promise.resolve();
  }

  describeTarget() {
    return this.host ? `tcp://${this.host}:${this.port}` : `vsock cid ${this.cid} port 1339 (socat)`;
  }

  _open() {
    if (this.host) {
      const sock = net.connect({ host: this.host, port: this.port });
      return {
        write: (buf) => { if (!sock.destroyed) sock.write(buf); },
        onData: (fn) => sock.on('data', fn),
        onEnd: (fn) => { sock.on('end', fn); sock.on('close', fn); },
        onError: (fn) => sock.on('error', fn),
        close: () => sock.destroy(),
      };
    }
    const target = `VSOCK-CONNECT:${this.cid}:1339,setsockopt=40:2:${VSOCK_BUF},setsockopt=40:0:${VSOCK_BUF}`;
    const secs = String(Math.ceil(this.timeoutMs / 1000));
    const child = spawn(this.socat, ['-T', secs, 'STDIN,ignoreeof!!STDOUT', target], {
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    let stderr = '';
    child.stderr.on('data', (d) => { stderr += d; });
    // socat exits when vphoned closes the connection; a write after that is EPIPE, which the
    // close handler below already reports.
    child.stdin.on('error', () => {});
    return {
      write: (buf) => child.stdin.write(buf),
      onData: (fn) => child.stdout.on('data', fn),
      onEnd: (fn) => child.on('close', fn),
      onError: (fn) => {
        child.on('error', fn);
        child.on('close', (code) => {
          if (code && stderr) fn(new Error(`socat: ${stderr.trim()}`));
        });
      },
      close: () => { try { child.kill('SIGTERM'); } catch { /* gone */ } },
    };
  }

  /** Send one raw HTTP request; resolves {status, headers, body: Buffer}. */
  request(method, path, body = null, contentType = 'application/json', timeoutMs = this.timeoutMs) {
    const run = () => new Promise((resolve, reject) => {
      const payload = body == null ? Buffer.alloc(0) : (Buffer.isBuffer(body) ? body : Buffer.from(body));
      let head = `${method} ${path} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n`;
      if (payload.length) head += `Content-Type: ${contentType}\r\nContent-Length: ${payload.length}\r\n`;
      head += '\r\n';

      const conn = this._open();
      let buf = Buffer.alloc(0);
      let done = false;
      const timer = setTimeout(() => finish(new Error(`vphoned ${method} ${path}: no reply in ${timeoutMs} ms`)), timeoutMs);

      const tryParse = (final) => {
        const sep = buf.indexOf('\r\n\r\n');
        if (sep < 0) return final ? finish(new Error(`vphoned closed the connection without a reply (${this.describeTarget()})`)) : undefined;
        const headerText = buf.subarray(0, sep).toString('latin1');
        const lines = headerText.split('\r\n');
        const statusLine = lines.shift();
        const status = Number((statusLine.match(/HTTP\/1\.[01] (\d{3})/) || [])[1] || 0);
        const headers = {};
        for (const l of lines) {
          const i = l.indexOf(':');
          if (i > 0) headers[l.slice(0, i).trim().toLowerCase()] = l.slice(i + 1).trim();
        }
        const rest = buf.subarray(sep + 4);
        if (/chunked/i.test(headers['transfer-encoding'] || '')) {
          const decoded = decodeChunked(rest);
          if (decoded) return finish(null, { status, headers, body: decoded });
          return final ? finish(new Error('vphoned: truncated chunked reply')) : undefined;
        }
        if (headers['content-length'] !== undefined) {
          const len = Number(headers['content-length']);
          if (rest.length >= len) return finish(null, { status, headers, body: rest.subarray(0, len) });
          return final ? finish(new Error(`vphoned: reply cut at ${rest.length}/${len} bytes`)) : undefined;
        }
        if (final) return finish(null, { status, headers, body: rest });
      };

      function finish(err, res) {
        if (done) return;
        done = true;
        clearTimeout(timer);
        conn.close();
        if (err) reject(err); else resolve(res);
      }

      conn.onData((d) => { buf = Buffer.concat([buf, d]); tryParse(false); });
      conn.onEnd(() => tryParse(true));
      conn.onError((e) => finish(e));
      conn.write(Buffer.concat([Buffer.from(head, 'latin1'), payload]));
    });
    const p = this.queue.then(run, run);
    this.queue = p.catch(() => {});
    return p;
  }

  /** Call one RPC method; resolves its `result`, rejects with VphonedError. */
  async rpc(method, params = {}, { timeoutMs } = {}) {
    const id = this.nextId++;
    const body = JSON.stringify({ method, params, id });
    const t0 = Date.now();
    const res = await this.request('POST', '/v1/rpc', body, 'application/json', timeoutMs ?? this.timeoutMs);
    let json;
    try {
      json = JSON.parse(res.body.toString('utf8'));
    } catch {
      throw new VphonedError(method, { code: 'bad_reply', message: `HTTP ${res.status}: ${res.body.toString('utf8', 0, 200)}` });
    }
    this.log?.debug?.(`vphoned ${method} answered in ${Date.now() - t0} ms`);
    if (json.error) throw new VphonedError(method, json.error);
    return json.result !== undefined ? json.result : json;
  }

  /** Upload bytes to an absolute guest path (PUT /v1/files/content). */
  async upload(guestPath, data, { timeoutMs } = {}) {
    const res = await this.request('PUT', `/v1/files/content?path=${encodeURIComponent(guestPath)}`,
      data, 'application/octet-stream', timeoutMs ?? Math.max(this.timeoutMs, 600000));
    if (res.status !== 200) {
      throw new VphonedError('files.content', { code: `http_${res.status}`, message: res.body.toString('utf8', 0, 300) });
    }
  }
}

function decodeChunked(buf) {
  const out = [];
  let i = 0;
  for (;;) {
    const eol = buf.indexOf('\r\n', i);
    if (eol < 0) return null;
    const size = parseInt(buf.subarray(i, eol).toString('latin1'), 16);
    if (Number.isNaN(size)) return null;
    if (size === 0) return Buffer.concat(out);
    const start = eol + 2;
    if (buf.length < start + size + 2) return null;
    out.push(buf.subarray(start, start + size));
    i = start + size + 2;
  }
}

module.exports = { VphonedClient, VphonedError, decodeChunked };
