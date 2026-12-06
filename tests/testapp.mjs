// A native app (testapp/, bundle id dev.vphone.testapp) driven by the real WebDriverAgent. Two modes:
//   MODE=wda    (default) straight to WDA's WebDriver API
//   MODE=appium through Appium's XCUITest driver, attached to that WDA (webDriverAgentUrl)
// Install the app first: node ci/install-ipa.js VPhoneTestApp.ipa
//
//   WDA_URL=http://127.0.0.1:8100 node tests/testapp.mjs
//   MODE=appium APPIUM_URL=http://127.0.0.1:4723 node tests/testapp.mjs
// Writes out/testapp-<mode>.json and out/testapp-<mode>-*.png.
import { writeFile, mkdir } from 'node:fs/promises';
// Node's own fetch gives up after 300 s without response headers; WDA can take longer (see http.mjs).
import { httpFetch as fetch } from './http.mjs';
import { pathToFileURL } from 'node:url';

const MODE = process.env.MODE || 'wda';
const WDA_URL = process.env.WDA_URL || 'http://127.0.0.1:8100';
const BASE = MODE === 'appium' ? (process.env.APPIUM_URL || 'http://127.0.0.1:4723') : WDA_URL;
const BUNDLE = process.env.BUNDLE_ID || 'dev.vphone.testapp';
// OUT_DIR: where results go (default out/ next to this file; parallel jobs each need their own).
const out = process.env.OUT_DIR ? pathToFileURL(process.env.OUT_DIR.replace(/\/*$/, '/')) : new URL('./out/', import.meta.url);
await mkdir(out, { recursive: true });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function call(method, path, body, timeoutMs = 300000) {
  const res = await fetch(`${BASE}${path}`, {
    method, headers: { 'content-type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(timeoutMs),
  });
  const json = await res.json().catch(() => ({}));
  const v = json.value;
  if (!res.ok || (v && typeof v === 'object' && v.error)) throw new Error(`${method} ${path}: ${v?.error || res.status} ${String(v?.message || '').slice(0, 200)}`);
  return v;
}
const elId = (v) => v?.ELEMENT || v?.['element-6066-11e4-a07c-4f60c38f9b56'];

const run = { started: new Date().toISOString(), mode: MODE, bundle: BUNDLE, steps: [] };
const t0 = Date.now();
async function step(name, fn) {
  const t = Date.now();
  try {
    const r = await fn();
    run.steps.push({ name, ms: Date.now() - t, ok: true });
    console.log(`OK   ${name.padEnd(36)} ${((Date.now() - t) / 1000).toFixed(1).padStart(6)} s`);
    return r;
  } catch (e) {
    run.steps.push({ name, ms: Date.now() - t, ok: false, error: e.message });
    console.log(`FAIL ${name.padEnd(36)} ${((Date.now() - t) / 1000).toFixed(1).padStart(6)} s  ${e.message.slice(0, 160)}`);
    throw e;
  }
}

let S;
const status = await (await fetch(`${WDA_URL}/status`)).json().then((j) => j.value);
const find = (id) => call('POST', `${S}/element`, { using: 'accessibility id', value: id }).then(elId);
async function waitFind(id, timeoutMs = 30000) {
  const end = Date.now() + timeoutMs;
  for (;;) {
    try { return await find(id); } catch (e) { if (Date.now() > end) throw new Error(`${id} not found in ${timeoutMs} ms`); }
    await sleep(500);
  }
}
async function waitText(id, expected, timeoutMs = 15000) {
  const end = Date.now() + timeoutMs;
  let last;
  for (;;) {
    try {
      const el = await find(id);
      last = await call('GET', `${S}/element/${el}/attribute/label`);
      if (last === expected) return last;
    } catch { /* retry */ }
    if (Date.now() > end) throw new Error(`${id}: expected "${expected}", got "${last}"`);
    await sleep(500);
  }
}
const click = async (id) => call('POST', `${S}/element/${await waitFind(id)}/click`, {});
async function shot(name) {
  const png = await call('GET', `${S}/screenshot`);
  await writeFile(new URL(`testapp-${MODE}-${name}.png`, out), Buffer.from(png, 'base64'));
}

let ok = false;
try {
  await step('session + launch app', async () => {
    if (MODE === 'appium') {
      // No bundleId capability: with one, the driver checks the app over usbmuxd (no USB here).
      const created = await call('POST', '/session', { capabilities: { alwaysMatch: {
        platformName: 'iOS', 'appium:automationName': 'XCUITest', 'appium:webDriverAgentUrl': WDA_URL,
        'appium:udid': 'vphone', 'appium:deviceName': 'vphone', 'appium:noReset': true, 'appium:skipLogCapture': true,
        // WDA types 60 keys/s by default; the emulated guest drops keys at that rate (none lost at 15).
        'appium:maxTypingFrequency': Number(process.env.TYPING_FREQUENCY || 15),
        'appium:platformVersion': process.env.IOS_VERSION || status.os?.version, 'appium:newCommandTimeout': 600,
      } } }, 600000);
      S = `/session/${created.sessionId}`;
      // launchApp only brings a running app to the front: terminate it first for a fresh start.
      await call('POST', `${S}/execute/sync`, { script: 'mobile: terminateApp', args: [{ bundleId: BUNDLE }] }, 600000).catch(() => {});
      await call('POST', `${S}/execute/sync`, { script: 'mobile: launchApp', args: [{ bundleId: BUNDLE }] }, 600000);
    } else {
      const created = await call('POST', '/session', { capabilities: { alwaysMatch: { bundleId: BUNDLE, shouldWaitForQuiescence: false } } }, 600000);
      S = `/session/${created?.sessionId || (await call('GET', '/status')).sessionId}`;
    }
  });
  await step('see the first screen', () => waitText('greeting', 'En attente', 60000));
  await step('type "vphone" in nameField', async () => {
    const el = await waitFind('nameField');
    await call('POST', `${S}/element/${el}/value`, { value: [...'vphone'], text: 'vphone' });
  });
  await step('nameField value is "vphone"', async () => {
    const v = await call('GET', `${S}/element/${await find('nameField')}/attribute/value`);
    if (v !== 'vphone') throw new Error(`value "${v}"`);
  });
  await step('tap greetButton', () => click('greetButton'));
  await step('greeting is "Bonjour, vphone !"', () => waitText('greeting', 'Bonjour, vphone !'));
  await step('counter is "Taps : 1"', () => waitText('counter', 'Taps : 1'));
  await step('tap greetButton again', () => click('greetButton'));
  await step('counter is "Taps : 2"', () => waitText('counter', 'Taps : 2'));
  await shot('main');
  await step('tap nextButton', () => click('nextButton'));
  await step('detail screen shows detailText', () => waitText('detailText', 'Deuxième écran'));
  await shot('detail');
  ok = true;
} catch { /* reported by step() */ }
run.ok = ok;
run.total_ms = Date.now() - t0;
await writeFile(new URL(`testapp-${MODE}.json`, out), JSON.stringify(run, null, 2));
console.log(`${ok ? 'PASS' : 'FAIL'} testapp (${MODE}) in ${(run.total_ms / 1000).toFixed(1)} s`);
process.exitCode = ok ? 0 : 1;
