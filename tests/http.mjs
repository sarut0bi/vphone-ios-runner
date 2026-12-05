// A fetch() for WebDriverAgent calls without hidden time limits.
// Node's built-in fetch (undici) gives up on a response whose headers take more than 300 s
// (UND_ERR_HEADERS_TIMEOUT), whatever AbortSignal the caller passes: under load, opening a WDA session
// on Safari took longer, and the suite failed while WDA was still working. This one only stops on the
// caller's signal. It covers what the suites use: method, headers, a string body, signal; and on the
// response ok, status, json(), text().
import http from 'node:http';
import https from 'node:https';

export function httpFetch(url, { method = 'GET', headers = {}, body, signal } = {}) {
  return new Promise((resolve, reject) => {
    const u = new URL(url);
    // A known length: without it node:http sends the body chunked, and WDA refuses that
    // ("Transfer-Encoding is not supported").
    const data = body === undefined ? undefined : Buffer.from(body);
    if (data) headers = { ...headers, 'content-length': data.length };
    const req = (u.protocol === 'https:' ? https : http).request(u, { method, headers, signal }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('error', reject);
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        resolve({
          ok: res.statusCode >= 200 && res.statusCode < 300,
          status: res.statusCode,
          text: async () => text,
          json: async () => JSON.parse(text),
        });
      });
    });
    req.on('error', reject);
    // No socket idle timeout either: a session creation can stay silent for minutes.
    req.setTimeout(0);
    if (data) req.write(data);
    req.end();
  });
}
