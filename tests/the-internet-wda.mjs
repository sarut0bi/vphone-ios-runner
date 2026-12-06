// the-internet.herokuapp.com in Safari, driven by the real WebDriverAgent (XCUITest). Two modes, same tests:
//   MODE=wda    (default) straight to WDA's own WebDriver HTTP API
//   MODE=appium through Appium's official XCUITest driver, attached to that WDA (webDriverAgentUrl)
// Locators are XCUITest's: predicate strings, class chains, accessibility ids. Waits poll.
//
//   WDA_URL=http://127.0.0.1:8100 node the-internet-wda.mjs [only-id,...]
//   MODE=appium APPIUM_URL=http://127.0.0.1:4723 WDA_URL=http://127.0.0.1:8100 node the-internet-wda.mjs
//
// Writes out/results.json and one screenshot per scenario.

import { writeFile, mkdir } from 'node:fs/promises';
// Node's own fetch gives up after 300 s without response headers; WDA can take longer (see http.mjs).
import { httpFetch as fetch } from './http.mjs';
import { pathToFileURL } from 'node:url';

const MODE = process.env.MODE || 'wda';
const WDA_URL = process.env.WDA_URL || 'http://127.0.0.1:8100';
const WDA = MODE === 'appium' ? (process.env.APPIUM_URL || 'http://127.0.0.1:4723') : WDA_URL;
const SITE = 'https://the-internet.herokuapp.com';
const only = (process.argv[2] || '').split(',').filter(Boolean);
// OUT_DIR: where results go (default out/ next to this file; parallel jobs each need their own).
const out = process.env.OUT_DIR ? pathToFileURL(process.env.OUT_DIR.replace(/\/*$/, '/')) : new URL('./out/', import.meta.url);
await mkdir(out, { recursive: true });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function wda(method, path, body, timeoutMs = 300000) {
  const res = await fetch(`${WDA}${path}`, {
    method,
    headers: { 'content-type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(timeoutMs),
  });
  const json = await res.json().catch(() => ({}));
  const v = json.value;
  if (!res.ok || (v && typeof v === 'object' && v.error)) {
    const e = new Error(`${method} ${path}: ${v?.error || res.status} ${String(v?.message || '').slice(0, 200)}`);
    e.wdaError = v?.error;
    throw e;
  }
  return v;
}
const elId = (v) => v?.ELEMENT || v?.['element-6066-11e4-a07c-4f60c38f9b56'];

// ---- session -------------------------------------------------------------------------------
const run = { started: new Date().toISOString(), host: process.env.RUN_HOST || 'vphone-linux + WebDriverAgent', scenarios: [] };
const total0 = Date.now();
const status = await (await fetch(`${WDA_URL}/status`)).json().then((j) => j.value);
run.wda = { version: status.build?.version, ios: status.os?.version, sdk: status.os?.sdkVersion };
run.mode = MODE;
let t = Date.now();
let SID;
if (MODE === 'appium') {
  // The official XCUITest driver, attached to the running WDA. No bundleId, noReset and an explicit
  // platformVersion: the driver would otherwise ask the device over usbmuxd, which a vphone has no USB for.
  const created = await wda('POST', '/session', { capabilities: { alwaysMatch: {
    platformName: 'iOS', 'appium:automationName': 'XCUITest', 'appium:webDriverAgentUrl': WDA_URL,
    'appium:udid': process.env.UDID || 'vphone', 'appium:noReset': true, 'appium:skipLogCapture': true,
    'appium:deviceName': 'vphone', 'appium:newCommandTimeout': 600,
    // WDA types 60 keys/s by default; the emulated guest drops keys at that rate (none lost at 15).
    'appium:maxTypingFrequency': Number(process.env.TYPING_FREQUENCY || 15),
    // Without it the driver asks the device for its iOS version over usbmuxd: take it from WDA.
    'appium:platformVersion': process.env.IOS_VERSION || status.os?.version,
  } } }, 600000);
  SID = created.sessionId;
  await wda('POST', `/session/${SID}/execute/sync`, { script: 'mobile: launchApp', args: [{ bundleId: 'com.apple.mobilesafari' }] }, 600000);
} else {
  const created = await wda('POST', '/session', { capabilities: { alwaysMatch: { bundleId: 'com.apple.mobilesafari', shouldWaitForQuiescence: false } } }, 600000);
  SID = created?.sessionId || (await wda('GET', '/status')).sessionId;
}
run.session_ms = Date.now() - t;
const S = `/session/${SID}`;
// The few calls that differ between WDA's own API and Appium's.
const strat = (u) => (MODE === 'appium' && (u === 'predicate string' || u === 'class chain') ? `-ios ${u}` : u);
const mobile = (script, args) => wda('POST', `${S}/execute/sync`, { script: `mobile: ${script}`, args: [args] });
const X = {
  drag: (a) => (MODE === 'appium' ? mobile('dragFromToForDuration', a) : wda('POST', `${S}/wda/dragfromtoforduration`, a)),
  alertButtons: () => (MODE === 'appium' ? mobile('alert', { action: 'getButtons' }) : wda('GET', `${S}/wda/alert/buttons`)),
  alertAccept: (name) => (MODE === 'appium' && name ? mobile('alert', { action: 'accept', buttonLabel: name }) : wda('POST', `${S}/alert/accept`, name ? { name } : {})),
  keys: async (s) => {
    if (MODE !== 'appium') return wda('POST', `${S}/wda/keys`, { value: [...s] });
    const active = elId(await wda('GET', `${S}/element/active`));
    return wda('POST', `${S}/element/${active}/value`, { text: s, value: [...s] });
  },
  windowSize: () => (MODE === 'appium' ? wda('GET', `${S}/window/rect`) : wda('GET', `${S}/window/size`)),
};
console.log(`session ${SID} (${run.session_ms} ms), WDA ${run.wda.version}, iOS ${run.wda.ios}`);

// ---- helpers -------------------------------------------------------------------------------
let current;
async function step(name, fn) {
  const t0 = Date.now();
  try {
    const r = await fn();
    current.steps.push({ name, ms: Date.now() - t0, ok: true });
    return r;
  } catch (e) {
    current.steps.push({ name, ms: Date.now() - t0, ok: false, error: e.message });
    throw e;
  }
}
const q = (s) => s.replace(/"/g, '\\"');
const P = {
  text: (s) => `label CONTAINS[c] "${q(s)}" OR value CONTAINS[c] "${q(s)}"`,
  textOf: (type, s) => `type == "${type}" AND (label CONTAINS[c] "${q(s)}" OR value CONTAINS[c] "${q(s)}")`,
  labelIs: (type, s) => `type == "${type}" AND label ==[c] "${q(s)}"`,
};
const find = (value, using = 'predicate string') => wda('POST', `${S}/element`, { using: strat(using), value }).then(elId);
const finds = (value, using = 'predicate string') => wda('POST', `${S}/elements`, { using: strat(using), value }).then((a) => a.map(elId));
async function waitFind(value, { using = 'predicate string', timeoutMs = 30000 } = {}) {
  const end = Date.now() + timeoutMs;
  let last;
  for (;;) {
    try { return await find(value, using); } catch (e) { last = e; }
    if (Date.now() > end) throw new Error(`not found in ${timeoutMs} ms: ${value} (${last?.wdaError || last?.message})`);
    await sleep(500);
  }
}
async function waitGone(value, timeoutMs = 30000) {
  const end = Date.now() + timeoutMs;
  for (;;) {
    if ((await finds(value)).length === 0) return;
    if (Date.now() > end) throw new Error(`still present after ${timeoutMs} ms: ${value}`);
    await sleep(500);
  }
}
const attr = (id, name) => wda('GET', `${S}/element/${id}/attribute/${name}`);
const text = (id) => wda('GET', `${S}/element/${id}/text`);
const rect = (id) => wda('GET', `${S}/element/${id}/rect`);
const click = (id) => wda('POST', `${S}/element/${id}/click`, {});
const type = (id, s) => wda('POST', `${S}/element/${id}/value`, { value: [...s], text: s });
const expect = (cond, msg) => { if (!cond) throw new Error(msg); };
// Types into the field a predicate finds. No tap first: WDA focuses the field itself, and a tap makes
// Safari zoom on it, which re-renders the page and turns a found element stale. Retried on stale.
// Fields of the page itself: inside the web view (Safari's address bar is a text field too).
const WEB_FIELD = '**/XCUIElementTypeWebView/**/XCUIElementTypeTextField';
const WEB_SECURE = '**/XCUIElementTypeWebView/**/XCUIElementTypeSecureTextField';
async function typeInto(pred, s, using = pred.startsWith('**/') ? 'class chain' : 'predicate string') {
  for (let i = 1; ; i++) {
    const id = await waitFind(pred, { using });
    try { return await type(id, s); } catch (e) {
      if (!/stale/i.test(e.message) || i >= 4) throw e;
      await sleep(1000);
    }
  }
}

const open = (path) => step(`open ${path}`, () => wda('POST', `${S}/url`, { url: path.startsWith('http') ? path : `${SITE}${path}` }));
const see = (s, timeoutMs) => step(`see "${s}"`, () => waitFind(P.text(s), { timeoutMs }));
const tapLink = (s) => step(`tap link "${s}"`, async () => click(await waitFind(P.textOf('XCUIElementTypeLink', s))));
const tapButton = (s) => step(`tap button "${s}"`, async () => click(await waitFind(P.textOf('XCUIElementTypeButton', s))));
const alertText = () => wda('GET', `${S}/alert/text`);
async function waitAlert(timeoutMs = 20000) {
  const end = Date.now() + timeoutMs;
  for (;;) {
    try { return await alertText(); } catch { /* none yet */ }
    if (Date.now() > end) throw new Error('no alert');
    await sleep(500);
  }
}
async function acceptAllow() {
  const buttons = await X.alertButtons().catch(() => []);
  const allow = (buttons || []).find((b) => /allow/i.test(b) && !/don/i.test(b));
  await X.alertAccept(allow);
}
async function dragScreen(fromY, toY) {
  const win = await X.windowSize().catch(() => ({ width: 430, height: 932 }));
  const x = Math.round(win.width / 2);
  await X.drag({ fromX: x, fromY: Math.round(win.height * fromY), toX: x, toY: Math.round(win.height * toY), duration: 0.2 });
}

async function scenario(id, title, fn) {
  if (only.length && !only.includes(id)) return;
  current = { id, title, steps: [], ok: false };
  const t0 = Date.now();
  try { await fn(); current.ok = true; } catch (e) { current.error = e.message; }
  current.ms = Date.now() - t0;
  // Leave no dialog behind for the next scenario.
  try { await alertText(); await wda('POST', `${S}/alert/dismiss`, {}).catch(() => wda('POST', `${S}/alert/accept`, {})); } catch { /* no alert */ }
  try {
    const shot = await wda('GET', `${S}/screenshot`);
    current.screenshot = `${id}.png`;
    await writeFile(new URL(current.screenshot, out), Buffer.from(shot, 'base64'));
  } catch { /* none */ }
  run.scenarios.push(current);
  console.log(`${current.ok ? 'OK  ' : 'FAIL'} ${id.padEnd(20)} ${(current.ms / 1000).toFixed(1).padStart(6)} s${current.error ? `  ${current.error.slice(0, 160)}` : ''}`);
}

// ---- scenarios -----------------------------------------------------------------------------
try {
  await scenario('home', 'Accueil : liste des exemples', async () => {
    await open('/');
    // First page of the run: Safari may still be starting cold. With several VMs on one host this took
    // more than 120 s in most jobs, with CPU to spare (c4a metal, 6-12 jobs).
    await see('Welcome to the-internet', Number(process.env.FIRST_PAGE_TIMEOUT_MS || 300000));
    for (const l of ['A/B Testing', 'Checkboxes', 'Form Authentication', 'JavaScript Alerts']) await step(`link ${l}`, () => waitFind(P.labelIs('XCUIElementTypeLink', l)));
  });

  await scenario('ab-test', 'A/B Testing', async () => {
    await open('/abtest');
    await see('A/B Test');
  });

  await scenario('add-remove', 'Ajout et suppression d’éléments', async () => {
    await open('/add_remove_elements/');
    for (let i = 0; i < 3; i++) await tapButton('Add Element');
    const dels = await step('count Delete', () => finds(P.labelIs('XCUIElementTypeButton', 'Delete')));
    expect(dels.length === 3, `${dels.length} boutons Delete (3 attendus)`);
    await step('click Delete', () => click(dels[0]));
    await sleep(500);
    const left = await step('count Delete', () => finds(P.labelIs('XCUIElementTypeButton', 'Delete')));
    expect(left.length === 2, `${left.length} boutons Delete (2 attendus)`);
  });

  await scenario('basic-auth', 'Authentification HTTP Basic', async () => {
    // Safari ignores credentials in the URL; it shows its own sign-in dialog.
    await open('/basic_auth');
    await step('user name', () => typeInto('type == "XCUIElementTypeTextField" AND value == "User Name"', 'admin'));
    await step('password', () => typeInto('type == "XCUIElementTypeSecureTextField" AND value == "Password"', 'admin'));
    await step('sign in', async () => click(await waitFind(P.labelIs('XCUIElementTypeButton', 'Sign In'))));
    await see('Congratulations', 30000);
  });

  await scenario('checkboxes', 'Cases à cocher', async () => {
    await open('/checkboxes');
    await see('checkbox 1');
    const boxPred = 'type IN {"XCUIElementTypeSwitch","XCUIElementTypeCheckBox"} OR (type == "XCUIElementTypeButton" AND value IN {"0","1"})';
    // Values are read from a fresh search each time: an element found before a click can keep its old state.
    const states = async () => { const b = await finds(boxPred); return Promise.all(b.map(async (id) => String(await attr(id, 'value')))); };
    const boxes = await step('find checkboxes', () => finds(boxPred));
    expect(boxes.length === 2, `${boxes.length} cases (2 attendues)`);
    const before = await step('read states', states);
    await step('click both', async () => { await click(boxes[0]); await sleep(800); await click(boxes[1]); await sleep(800); });
    const after = await step('read states again', states);
    expect(after[0] !== before[0] && after[1] !== before[1], `avant ${before}, après ${after}`);
  });

  await scenario('disappearing', 'Éléments qui disparaissent (menu)', async () => {
    await open('/disappearing_elements');
    await see('Disappearing Elements');
    for (const l of ['Home', 'About', 'Contact Us', 'Portfolio']) await step(`link ${l}`, () => waitFind(P.labelIs('XCUIElementTypeLink', l)));
  });

  await scenario('dropdown', 'Menu déroulant', async () => {
    await open('/dropdown');
    await see('Dropdown List');
    // Safari exposes the <select> as an Other element whose value is the selected option.
    const sel = 'type != "XCUIElementTypeStaticText" AND (label CONTAINS[c] "select an option" OR value CONTAINS[c] "select an option")';
    await step('open select', async () => click(await waitFind(sel)));
    await step('choose Option 2', async () => {
      // iOS shows either a picker wheel (with Done) or a menu of options.
      const wheels = await finds('type == "XCUIElementTypePickerWheel"');
      if (wheels.length) {
        await wda('POST', `${S}/element/${wheels[0]}/value`, { value: [...'Option 2'], text: 'Option 2' });
        const done = await finds(P.labelIs('XCUIElementTypeButton', 'Done'));
        if (done.length) await click(done[0]);
      } else {
        await click(await waitFind('label ==[c] "Option 2" AND type != "XCUIElementTypeStaticText"'));
      }
    });
    await sleep(800);
    await step('selected', () => waitFind('type != "XCUIElementTypeStaticText" AND value ==[c] "Option 2"', { timeoutMs: 10000 }));
  });

  await scenario('dynamic-content', 'Contenu dynamique (change au rechargement)', async () => {
    await open('/dynamic_content');
    await see('Dynamic Content');
    const grab = async () => (await Promise.all((await finds('type == "XCUIElementTypeStaticText" AND label.length > 60')).slice(0, 3).map(text))).join('|');
    const a = await step('read content', grab);
    await open('/dynamic_content');
    await see('Dynamic Content');
    const b = await step('read again', grab);
    expect(a && b && a !== b, 'le contenu n’a pas changé');
  });

  await scenario('dynamic-controls', 'Contrôles dynamiques', async () => {
    await open('/dynamic_controls');
    await see('Dynamic Controls');
    await tapButton('Remove');
    await see("It's gone!", 30000);
    await tapButton('Add');
    await see("It's back!", 30000);
    await tapButton('Enable');
    await see("It's enabled!", 30000);
    await step('type in field', () => typeInto(WEB_FIELD, 'vphone'));
    await step('field value', async () => expect(String(await attr(await waitFind(WEB_FIELD, { using: 'class chain' }), 'value')).includes('vphone'), 'texte non saisi'));
  });

  for (const n of [1, 2]) {
    await scenario(`dynamic-loading-${n}`, `Chargement dynamique ${n}`, async () => {
      await open(`/dynamic_loading/${n}`);
      await see('Dynamically Loaded Page Elements');
      await tapButton('Start');
      await see('Hello World!', 30000);
    });
  }

  await scenario('entry-ad', 'Fenêtre modale (Entry Ad)', async () => {
    await open('/entry_ad');
    await see('This is a modal window', 20000);
    await step('close modal', async () => click(await waitFind('label ==[c] "Close" OR value ==[c] "Close"')));
    await step('modal gone', () => waitGone('label CONTAINS[c] "This is a modal window"', 15000));
  });

  await scenario('floating-menu', 'Menu flottant après défilement', async () => {
    await open('/floating_menu');
    await see('Floating Menu');
    await step('scroll down', async () => { for (let i = 0; i < 3; i++) await dragScreen(0.75, 0.25); });
    const home = await step('menu still there', () => waitFind(P.labelIs('XCUIElementTypeLink', 'Home')));
    const r = await rect(home);
    expect(r.y >= 0 && r.y < 900, `menu hors écran (y=${r.y})`);
  });

  await scenario('forgot-password', 'Mot de passe oublié', async () => {
    await open('/forgot_password');
    await see('Forgot Password');
    // Return submits the form: with the keyboard up, a tap on the button only dismisses it.
    await step('type email + Return', () => typeInto(WEB_FIELD, 'vphone@example.com\n'));
    await step('result page', () => waitFind(`${P.text('Internal Server Error')} OR ${P.text("e-mail's been sent")}`, { timeoutMs: 30000 }));
  });

  // Types into a field, reads its value back and, on a mismatch, clears it and types again (3 tries).
  // Keystrokes do get lost now and then. A secure field reads back masked ("••••"): only its length counts.
  // Under load the guest drops keystrokes (measured: 1 to 13 of 20 lost, so retyping a whole field fails
  // again). Type in chunks of 4 and read the field's length after each: a short chunk is backspaced to the
  // last good length and retyped slower, so a lost key costs one chunk. A secure field shows only its length
  // ("••••"), which is all this needs; a plain field is also checked character by character.
  async function typeChecked(label, chain, s, secure = false) {
    const CHUNK = 4, TRIES = 5, RESTARTS = 3;
    const read = async (id) => String((await attr(id, 'value')) ?? '');
    const len = (v) => [...v].length;
    // A secure field only tells its length; a plain one is compared too.
    const good = (v, n) => len(v) === n && (secure || v === s.slice(0, n));
    const type = (id, text, frequency) =>
      wda('POST', `${S}/element/${id}/value`, { value: [...text], text, ...(MODE !== 'appium' && { frequency }) });
    const id = await step(`find ${label}`, () => waitFind(chain, { using: 'class chain' }));
    await wda('POST', `${S}/element/${id}/clear`, {});
    let done = 0, retries = 0, restarts = 0;
    while (done < s.length) {
      const part = s.slice(done, done + CHUNK);
      let ok = false;
      for (let t = 1; t <= TRIES && !ok; t++) {
        // keys per second (WDA; through Appium the session's maxTypingFrequency applies): TYPING_FREQUENCY, then slower
        await type(id, part, [Number(process.env.TYPING_FREQUENCY || 15), 10, 5][Math.min(t, 3) - 1]);
        const v = await read(id);
        if (good(v, done + part.length)) { ok = true; break; }
        retries++;
        // Back to the last good length: backspace what this chunk left, if what precedes it is intact.
        if (len(v) > done && good([...v].slice(0, done).join(''), done)) await type(id, '\b'.repeat(len(v) - done), 5);
        if (!good(await read(id), done)) break;                  // cannot get back: start the field again
      }
      if (ok) { done += part.length; continue; }
      if (++restarts > RESTARTS) throw new Error(`${label}: ${len(await read(id))} caractères, ${retries} reprises de bloc, ${restarts - 1} recommencements (${s.length} attendus)`);
      await wda('POST', `${S}/element/${id}/clear`, {});
      done = 0;
    }
    current.steps.push({ name: `typed ${label}: ${retries} chunk retries, ${restarts} restarts`, ms: 0, ok: true });
  }
  const login = async (user, pass) => {
    await open('/login');
    await see('Login Page');
    await typeChecked('username', WEB_FIELD, user);
    // As a user does: the keyboard's Next moves the focus to the password field (Safari zooms on the
    // focused field, so finding and tapping the next one misses). The password then goes to that field,
    // found explicitly (already focused: WDA does not tap it), not to whatever has the focus, and is
    // checked before Return submits the form.
    await step('keyboard Next', async () => click(await waitFind(P.labelIs('XCUIElementTypeButton', 'Next'))));
    await typeChecked('password', WEB_SECURE, pass, true);
    await step('Return', () => X.keys('\n'));
  };
  await scenario('login', 'Connexion puis déconnexion', async () => {
    await login('tomsmith', 'SuperSecretPassword!');
    // Last resort: a rejected login (a key lost despite the check) is redone once.
    await step('login result', () => waitFind(`${P.text('You logged into a secure area')} OR ${P.text('is invalid')}`, { timeoutMs: 30000 }));
    if ((await finds(P.text('is invalid'))).length) {
      current.steps.push({ name: 'login rejected, retrying once', ms: 0, ok: true });
      await login('tomsmith', 'SuperSecretPassword!');
    }
    await see('You logged into a secure area', 30000);
    await tapLink('Logout');
    await see('You logged out of the secure area', 30000);
  });
  await scenario('login-bad', 'Connexion refusée', async () => {
    await login('tomsmith', 'wrong');
    await see('Your password is invalid', 30000);
  });

  await scenario('slider', 'Curseur horizontal', async () => {
    await open('/horizontal_slider');
    await see('Horizontal Slider');
    const s = await step('find slider', () => waitFind('type == "XCUIElementTypeSlider"'));
    // Drag the thumb from the left end to the middle of the track.
    await step('drag to middle', async () => {
      const r = await rect(s);
      const y = Math.round(r.y + r.height / 2);
      await X.drag({ fromX: Math.round(r.x + 4), fromY: y, toX: Math.round(r.x + r.width / 2), toY: y, duration: 0.5 });
    });
    await step('value changed', async () => {
      // The value is the range's own (0 to 5, step 0.5).
      const v = Number.parseFloat(await attr(s, 'value'));
      expect(v >= 1.5 && v <= 3.5, `curseur à ${v}`);
    });
    await step('range shows a middle value', () => waitFind('type == "XCUIElementTypeStaticText" AND label IN {"2","2.5","3"}', { timeoutMs: 10000 }));
  });

  await scenario('hovers', 'Survol au toucher (Hovers)', async () => {
    await open('/hovers');
    await see('Hovers');
    const imgs = await step('find avatars', () => finds('type == "XCUIElementTypeImage"'));
    expect(imgs.length >= 3, `${imgs.length} images`);
    await step('tap first', () => click(imgs[0]));
    await see('name: user1', 10000);
  });

  await scenario('infinite-scroll', 'Défilement infini', async () => {
    await open('/infinite_scroll');
    await see('Infinite Scroll');
    const count = async () => (await finds('type == "XCUIElementTypeStaticText" AND label.length > 200')).length;
    const before = await step('count paragraphs', count);
    await step('scroll', async () => { for (let i = 0; i < 6; i++) await dragScreen(0.8, 0.2); await sleep(1500); });
    const after = await step('count again', count);
    expect(after > before, `${before} → ${after} paragraphes`);
  });

  await scenario('inputs', 'Champ numérique', async () => {
    await open('/inputs');
    await see('Inputs');
    await step('type 42', () => typeInto(WEB_FIELD, '42'));
    await step('value 42', async () => { const v = String(await attr(await waitFind(WEB_FIELD, { using: 'class chain' }), 'value')); expect(v === '42', `valeur ${v}`); });
  });

  await scenario('js-alerts', 'Alertes JavaScript', async () => {
    await open('/javascript_alerts');
    await tapButton('Click for JS Alert');
    await step('alert text', async () => expect((await waitAlert()).includes('I am a JS Alert'), 'texte'));
    await step('accept', () => wda('POST', `${S}/alert/accept`, {}));
    await see('You successfully clicked an alert');
    await tapButton('Click for JS Confirm');
    await step('dismiss confirm', async () => { await waitAlert(); await wda('POST', `${S}/alert/dismiss`, {}); });
    await see('You clicked: Cancel');
    await tapButton('Click for JS Prompt');
    await step('answer prompt', async () => { await waitAlert(); await wda('POST', `${S}/alert/text`, { value: [...'vphone'], text: 'vphone' }); await wda('POST', `${S}/alert/accept`, {}); });
    await see('You entered: vphone');
  });

  await scenario('key-presses', 'Touches clavier', async () => {
    await open('/key_presses');
    await see('Key Presses');
    // A capital would go through Shift, which the page reports last ("SHIFT"): type a lower-case key.
    await step('type b', () => typeInto(WEB_FIELD, 'b'));
    await see('You entered: B', 10000);
  });

  await scenario('new-window', 'Nouvel onglet (Multiple Windows)', async () => {
    await open('/windows');
    await see('Opening a new window');
    await tapLink('Click Here');
    await see('New Window', 20000);
  });

  await scenario('notifications', 'Messages de notification', async () => {
    await open('/notification_message_rendered');
    await tapLink('Click here');
    await see('Action', 20000);
  });

  await scenario('redirect', 'Lien de redirection', async () => {
    await open('/redirector');
    await tapLink('here');
    await see('Status Codes', 20000);
  });

  await scenario('status-404', 'Code HTTP 404', async () => {
    await open('/status_codes');
    await tapLink('404');
    await see('This page returned a 404 status code', 20000);
  });

  await scenario('shifting', 'Contenu qui se décale (menu)', async () => {
    await open('/shifting_content/menu');
    const links = await step('menu links', async () => { await waitFind(P.labelIs('XCUIElementTypeLink', 'Home')); return finds('type == "XCUIElementTypeLink" AND label IN {"Home","About","Contact Us","Portfolio","Gallery"}'); });
    expect(links.length === 5, `${links.length} liens (5 attendus)`);
  });

  await scenario('tables', 'Tableaux de données', async () => {
    await open('/tables');
    await see('Data Tables');
    for (const s of ['Smith', 'Bach', 'jdoe@hotmail.com', '$51.00']) await step(`cell ${s}`, () => waitFind(P.text(s), { timeoutMs: 10000 }));
  });

  await scenario('typos', 'Fautes de frappe', async () => {
    await open('/typos');
    await see('Sometimes you');
  });

  await scenario('nested-frames', 'Frames imbriquées', async () => {
    await open('/nested_frames');
    for (const s of ['LEFT', 'MIDDLE', 'RIGHT', 'BOTTOM']) await see(s, 20000);
  });

  await scenario('iframe', 'Iframe (éditeur TinyMCE)', async () => {
    await open('/iframe');
    await see('An iFrame containing the TinyMCE WYSIWYG Editor');
    await step('editor content', () => waitFind(`${P.text('Your content goes here')} OR ${P.text('TinyMCE')}`, { timeoutMs: 20000 }));
  });

  await scenario('shadow-dom', 'Shadow DOM', async () => {
    await open('/shadowdom');
    await see("Let's have some different text!");
    await see('In a list!');
  });

  await scenario('large-dom', 'DOM large et profond', async () => {
    await open('/large');
    // A predicate on the whole page is slow here (the DOM is 50 levels deep): look for short texts.
    await see('No siblings', 60000);
    await step('find 1.1', () => waitFind('type == "XCUIElementTypeStaticText" AND label == "1.1"', { timeoutMs: 60000 }));
  });

  await scenario('geolocation', 'Géolocalisation (autorisation)', async () => {
    await open('/geolocation');
    await tapButton('Where am I?');
    await step('accept permission', async () => { await waitAlert(20000); await acceptAllow(); });
    // A second, system-level prompt may follow (Safari, then location services).
    try { await waitAlert(5000); await acceptAllow(); } catch { /* none */ }
    await step('coordinates', () => waitFind(`${P.text('Latitude')} OR ${P.text('Error')}`, { timeoutMs: 30000 }));
  });

  await scenario('slow', 'Ressources lentes', async () => {
    await open('/slow');
    await see('Slow Resources', 60000);
  });
} finally {
  await wda('DELETE', S).catch(() => {});
  run.total_ms = Date.now() - total0;
  run.passed = run.scenarios.filter((s) => s.ok).length;
  await writeFile(new URL('results.json', out), JSON.stringify(run, null, 2));
  console.log(`${run.passed}/${run.scenarios.length} OK, ${(run.total_ms / 1000).toFixed(0)} s total`);
  // A CI job fails when a scenario fails (SKIP_EXPECTED=large-dom,... tolerates known ones).
  const tolerated = (process.env.SKIP_EXPECTED || '').split(',').filter(Boolean);
  const failed = run.scenarios.filter((x) => !x.ok && !tolerated.includes(x.id));
  process.exitCode = failed.length ? 1 : 0;
}
