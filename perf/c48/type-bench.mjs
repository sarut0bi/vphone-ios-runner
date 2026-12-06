// type-bench.mjs: guest responsiveness through typing. In the visible username field of the-internet's
// /login page in Safari, types TEXT in one WDA call (no check, no retry) TRIES times at each rate
// (keys per second, WDA's `frequency`), reads the field back and clears it.
// Prints one JSON line per rate: exact typings, characters kept (mean, min), call time (median).
const WDA = process.env.WDA_URL || 'http://127.0.0.1:8100';
const TEXT = process.env.TEXT || 'SuperSecretPassword!';
const TRIES = Number(process.env.TRIES || 8);
const RATES = (process.env.RATES || '60,30,15,10').split(',').map(Number);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function wda(method, path, body) {
  const res = await fetch(`${WDA}${path}`, { method, headers: { 'content-type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(300000) });
  const v = (await res.json().catch(() => ({}))).value;
  if (!res.ok || (v && typeof v === 'object' && v.error)) throw new Error(`${method} ${path}: ${v?.error} ${String(v?.message || '').slice(0, 150)}`);
  return v;
}
const elId = (v) => v?.ELEMENT || v?.['element-6066-11e4-a07c-4f60c38f9b56'];
const created = await wda('POST', '/session', { capabilities: { alwaysMatch: { bundleId: 'com.apple.mobilesafari', shouldWaitForQuiescence: false } } });
const S = `/session/${created?.sessionId || (await wda('GET', '/status')).sessionId}`;
const find = async (using, value, ms = 60000) => {
  const end = Date.now() + ms;
  for (;;) {
    try { return elId(await wda('POST', `${S}/element`, { using, value })); } catch (e) { if (Date.now() > end) throw e; }
    await sleep(500);
  }
};
await wda('POST', `${S}/url`, { url: 'https://the-internet.herokuapp.com/login' });
await find('predicate string', 'label CONTAINS[c] "Login Page" OR value CONTAINS[c] "Login Page"');
const FIELD = '**/XCUIElementTypeWebView/**/XCUIElementTypeTextField';
// The same prefix-match as the suite: characters kept = length of the longest correct prefix.
const kept = (v) => { let i = 0; while (i < v.length && v[i] === TEXT[i]) i++; return i; };
for (const rate of RATES) {
  let exact = 0; const keptAll = []; const ms = [];
  for (let t = 0; t < TRIES; t++) {
    try {
      const id = await find('class chain', FIELD);
      await wda('POST', `${S}/element/${id}/clear`, {});
      const t0 = Date.now();
      await wda('POST', `${S}/element/${id}/value`, { value: [...TEXT], text: TEXT, frequency: rate });
      ms.push(Date.now() - t0);
      const v = String((await wda('GET', `${S}/element/${id}/attribute/value`)) ?? '');
      if (v === TEXT) exact++;
      keptAll.push(kept(v));
    } catch (e) { keptAll.push(0); console.error(`rate ${rate}: ${e.message}`); }
  }
  ms.sort((a, b) => a - b);
  console.log(JSON.stringify({ rate, exact: `${exact}/${TRIES}`,
    kept_mean: +(keptAll.reduce((a, b) => a + b, 0) / keptAll.length).toFixed(1), kept_min: Math.min(...keptAll),
    of: TEXT.length, call_ms_median: ms[Math.floor(ms.length / 2)] ?? null }));
}
