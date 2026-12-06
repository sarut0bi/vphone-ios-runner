// Sauce Labs' "My Demo App" for iOS (github.com/saucelabs/my-demo-app-ios, release 2.4.0, asset
// SauceLabs-Demo-App.ipa), driven by the real WebDriverAgent. Two modes, same scenarios:
//   MODE=wda    (default) straight to WDA's WebDriver API
//   MODE=appium through Appium's XCUITest driver, attached to that WDA (webDriverAgentUrl)
// The .ipa is not in this repository (no licence to redistribute it): download it from the release, then
//   node ci/install-ipa.js SauceLabs-Demo-App.ipa com.saucelabs.mydemo.app.ios
//
//   WDA_URL=http://127.0.0.1:8100 node tests/my-demo-app.mjs [only-id,...]
//   MODE=appium APPIUM_URL=http://127.0.0.1:4723 node tests/my-demo-app.mjs
// Writes out/my-demo-app-<mode>.json and out/my-demo-app-<mode>-<scenario>.png.
//
// Selectors come from the app's source at tag 2.4.0 (storyboards, controllers, its own XCUITests in
// MyDemoAppUITests/PageObjects/PageObject.swift). Those not confirmed there are marked "unverified:".
// The app keeps its state (cart, login, sort) in memory only: each scenario relaunches it.
import { writeFile, mkdir } from 'node:fs/promises';
// Node's own fetch gives up after 300 s without response headers; WDA can take longer (see http.mjs).
import { httpFetch as fetch } from './http.mjs';
import { pathToFileURL } from 'node:url';

const MODE = process.env.MODE || 'wda';
const WDA_URL = process.env.WDA_URL || 'http://127.0.0.1:8100';
const BASE = MODE === 'appium' ? (process.env.APPIUM_URL || 'http://127.0.0.1:4723') : WDA_URL;
const BUNDLE = process.env.BUNDLE_ID || 'com.saucelabs.mydemo.app.ios';
const TYPING_FREQUENCY = Number(process.env.TYPING_FREQUENCY || 15);
const only = (process.argv[2] || '').split(',').filter(Boolean);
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
  if (!res.ok || (v && typeof v === 'object' && v.error)) {
    const e = new Error(`${method} ${path}: ${v?.error || res.status} ${String(v?.message || '').slice(0, 200)}`);
    e.wdaError = v?.error;
    throw e;
  }
  return v;
}
const elId = (v) => v?.ELEMENT || v?.['element-6066-11e4-a07c-4f60c38f9b56'];

// ---- session -------------------------------------------------------------------------------
const run = { started: new Date().toISOString(), host: process.env.RUN_HOST || 'vphone-linux + WebDriverAgent', mode: MODE, bundle: BUNDLE, scenarios: [] };
const total0 = Date.now();
const status = await (await fetch(`${WDA_URL}/status`)).json().then((j) => j.value);
run.wda = { version: status.build?.version, ios: status.os?.version, sdk: status.os?.sdkVersion };
let S;
let t = Date.now();
if (MODE === 'appium') {
  // No bundleId capability: with one, the driver checks the app over usbmuxd (no USB here).
  const created = await call('POST', '/session', { capabilities: { alwaysMatch: {
    platformName: 'iOS', 'appium:automationName': 'XCUITest', 'appium:webDriverAgentUrl': WDA_URL,
    'appium:udid': process.env.UDID || 'vphone', 'appium:deviceName': 'vphone', 'appium:noReset': true, 'appium:skipLogCapture': true,
    // WDA types 60 keys/s by default; the emulated guest drops keys at that rate (none lost at 15).
    'appium:maxTypingFrequency': TYPING_FREQUENCY,
    'appium:platformVersion': process.env.IOS_VERSION || status.os?.version, 'appium:newCommandTimeout': 600,
  } } }, 600000);
  S = `/session/${created.sessionId}`;
} else {
  const created = await call('POST', '/session', { capabilities: { alwaysMatch: { bundleId: BUNDLE, shouldWaitForQuiescence: false } } }, 600000);
  S = `/session/${created?.sessionId || (await call('GET', '/status')).sessionId}`;
}
run.session_ms = Date.now() - t;
console.log(`session ${S.split('/').pop()} (${run.session_ms} ms), WDA ${run.wda.version}, iOS ${run.wda.ios}, ${BUNDLE}`);

// The few calls that differ between WDA's own API and Appium's.
const strat = (u) => (MODE === 'appium' && (u === 'predicate string' || u === 'class chain') ? `-ios ${u}` : u);
const mobile = (script, args, timeoutMs) => call('POST', `${S}/execute/sync`, { script: `mobile: ${script}`, args: [args] }, timeoutMs);
const X = {
  terminate: () => (MODE === 'appium' ? mobile('terminateApp', { bundleId: BUNDLE }, 600000) : call('POST', `${S}/wda/apps/terminate`, { bundleId: BUNDLE }, 600000)),
  launch: () => (MODE === 'appium' ? mobile('launchApp', { bundleId: BUNDLE }, 600000) : call('POST', `${S}/wda/apps/launch`, { bundleId: BUNDLE }, 600000)),
  doubleTap: (id) => (MODE === 'appium' ? mobile('doubleTap', { elementId: id }) : call('POST', `${S}/wda/element/${id}/doubleTap`, {})),
  // A hardware key (XCUIElement typeKey), sent to the app: not the on-screen keyboard.
  hwKeys: (keys) => (MODE === 'appium' ? mobile('keys', { keys }) : call('POST', `${S}/wda/element/0/keyboardInput`, { keys })),
  dismissKeyboard: (names) => (MODE === 'appium' ? mobile('hideKeyboard', { keys: names }) : call('POST', `${S}/wda/keyboard/dismiss`, { keyNames: names })),
  alertAccept: (name) => (MODE === 'appium' && name ? mobile('alert', { action: 'accept', buttonLabel: name }) : call('POST', `${S}/alert/accept`, name ? { name } : {})),
};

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
const note = (name) => current.steps.push({ name, ms: 0, ok: true });
const expect = (cond, msg) => { if (!cond) throw new Error(msg); };
const q = (s) => s.replace(/"/g, '\\"');
// Locators: an accessibility id, or a predicate string; '**/' starts a class chain.
const ID = (id) => ({ using: 'accessibility id', value: id });
const P = (value) => ({ using: value.startsWith('**/') ? 'class chain' : 'predicate string', value });
const T = {
  text: (s) => P(`type == "XCUIElementTypeStaticText" AND label == "${q(s)}"`),
  // XCUITest's app.buttons["x"]: identifier or label.
  button: (s) => P(`type == "XCUIElementTypeButton" AND (name == "${q(s)}" OR label == "${q(s)}")`),
  // An empty field's value is its placeholder; placeholderValue keeps it once the field is filled.
  // unverified: placeholderValue in a WDA predicate (the value == fallback covers an empty field).
  field: (placeholder) => P(`type == "XCUIElementTypeTextField" AND (placeholderValue == "${q(placeholder)}" OR value == "${q(placeholder)}")`),
};
const find = (loc) => call('POST', `${S}/element`, { using: strat(loc.using), value: loc.value }).then(elId);
const finds = (loc) => call('POST', `${S}/elements`, { using: strat(loc.using), value: loc.value }).then((a) => a.map(elId));
async function waitFind(loc, timeoutMs = 30000) {
  const end = Date.now() + timeoutMs;
  let last;
  for (;;) {
    try { return await find(loc); } catch (e) { last = e; }
    if (Date.now() > end) throw new Error(`not found in ${timeoutMs} ms: ${loc.value} (${last?.wdaError || last?.message})`);
    await sleep(500);
  }
}
async function waitGone(loc, timeoutMs = 30000) {
  const end = Date.now() + timeoutMs;
  for (;;) {
    if ((await finds(loc)).length === 0) return;
    if (Date.now() > end) throw new Error(`still present after ${timeoutMs} ms: ${loc.value}`);
    await sleep(500);
  }
}
const attr = (id, name) => call('GET', `${S}/element/${id}/attribute/${name}`);
const rect = (id) => call('GET', `${S}/element/${id}/rect`);
const selected = (id) => call('GET', `${S}/element/${id}/selected`);
const click = (id) => call('POST', `${S}/element/${id}/click`, {});
const see = (loc, timeoutMs) => step(`see ${loc.value}`, () => waitFind(loc, timeoutMs));
const tap = (loc, timeoutMs) => step(`tap ${loc.value}`, async () => press(await waitFind(loc, timeoutMs)));
// Waits for an element's label (re-found each time: labels are read from a fresh snapshot).
async function waitLabel(loc, expected, timeoutMs = 20000) {
  const end = Date.now() + timeoutMs;
  let last;
  for (;;) {
    try { last = await attr(await find(loc), 'label'); if (last === expected) return last; } catch { /* retry */ }
    if (Date.now() > end) throw new Error(`${loc.value}: expected "${expected}", got "${last}"`);
    await sleep(500);
  }
}
async function waitSelected(loc, want, timeoutMs = 15000) {
  const end = Date.now() + timeoutMs;
  let last;
  for (;;) {
    try { last = await selected(await find(loc)); if (Boolean(last) === want) return; } catch { /* retry */ }
    if (Date.now() > end) throw new Error(`${loc.value}: selected ${last}, ${want} expected`);
    await sleep(500);
  }
}

// Alerts (UIAlertController): WDA's text holds the title and the message.
async function waitAlert(timeoutMs = 20000) {
  const end = Date.now() + timeoutMs;
  for (;;) {
    try { return String(await call('GET', `${S}/alert/text`)); } catch { /* none yet */ }
    if (Date.now() > end) throw new Error('no alert');
    await sleep(500);
  }
}

// ---- keyboard ------------------------------------------------------------------------------
// The app has no keyboard handling: no Done key, no tap-outside, no scrolling above the keyboard, and its
// Login / To Payment buttons sit under it (storyboard frames). WDA's /wda/keyboard/dismiss only knows key
// names, which an iPhone keyboard lacks for this. So: a hardware Tab key first (with a hardware key event
// iOS hides the on-screen keyboard; seen with Appium on a simulator), then WDA's dismissal by key name.
let WIN;
async function keyboardRect() {
  WIN ??= await call('GET', `${S}/window/rect`).catch(() => ({ width: 430, height: 932 }));
  const kb = await finds(P('type == "XCUIElementTypeKeyboard"'));
  if (!kb.length) return null;
  const r = await rect(kb[0]).catch(() => null);
  // A hidden keyboard can stay in the tree, below the screen.
  return r && r.height > 40 && r.y < WIN.height - 10 ? r : null;
}
let tabbedKeyboardAway = false;
async function hideKeyboard() {
  if (!(await keyboardRect())) return 'none';
  // unverified: on this guest (real iOS 26.6.2 in QEMU, not a simulator).
  try { await X.hwKeys(['']); } catch (e) { note(`hardware Tab refused: ${e.message.slice(0, 120)}`); }
  await sleep(1000);
  if (!(await keyboardRect())) { tabbedKeyboardAway = true; note('keyboard hidden by a hardware Tab'); return 'tab'; }
  try { await X.dismissKeyboard(['Done', 'done', 'Hide keyboard', 'Return', 'return']); } catch { /* checked below */ }
  if (!(await keyboardRect())) { note('keyboard dismissed by key name'); return 'dismiss'; }
  throw new Error('the on-screen keyboard could not be dismissed');
}
// Taps an element, first moving the keyboard away when it covers the element.
async function press(id) {
  const kb = await keyboardRect();
  if (kb) {
    const r = await rect(id);
    if (r.y + r.height > kb.y) await hideKeyboard();
  }
  return click(id);
}
// Taps a button that leads somewhere, and checks it went there. After a hardware Tab, a single tap was
// seen to be taken by the (hidden) keyboard; a double tap went through: try it once.
async function pressTo(name, loc, dest, timeoutMs = 30000) {
  await step(`tap ${name}`, async () => press(await waitFind(loc)));
  try { return await step(`reach ${dest.value}`, () => waitFind(dest, timeoutMs)); } catch (e) {
    if (!tabbedKeyboardAway || (await finds(loc)).length === 0) throw e;
    note(`${name}: single tap lost, double tap`);
    await X.doubleTap(await find(loc));
    return step(`reach ${dest.value} (after double tap)`, () => waitFind(dest, timeoutMs));
  }
}

// Types into a field, reading it back after each chunk (same logic as typeChecked in the-internet-wda.mjs:
// the guest drops keystrokes under load). Chunks of 4 at TYPING_FREQUENCY keys/s; a short chunk is
// backspaced to the last good length and retyped slower; past that the field is cleared and restarted.
// A secure field reads back as dots: only its length is compared. `norm` maps the read value before the
// comparison, for fields that format what is typed (card number, expiry date); such a field is cleared and
// restarted on any mismatch instead of backspaced (its formatting characters shift the positions).
async function typeChecked(label, loc, s, { secure = false, norm = null } = {}) {
  const CHUNK = 4, TRIES = 5, RESTARTS = 3;
  const id = await step(`find ${label}`, async () => {
    const el = await waitFind(loc);
    // The keyboard may cover the field: WDA would tap the keyboard to focus it.
    const kb = await keyboardRect();
    if (kb) { const r = await rect(el); if (r.y + r.height > kb.y) await hideKeyboard(); }
    return el;
  });
  const placeholder = await attr(id, 'placeholderValue').catch(() => null);
  const read = async () => {
    const v = String((await attr(id, 'value')) ?? '');
    const plain = placeholder && v === placeholder ? '' : v;      // an empty field reads as its placeholder
    return norm ? norm(plain) : plain;
  };
  const len = (v) => [...v].length;
  const good = (v, n) => len(v) === n && (secure || v === s.slice(0, n));
  const type = (text, frequency) =>
    call('POST', `${S}/element/${id}/value`, { value: [...text], text, ...(MODE !== 'appium' && { frequency }) });
  await call('POST', `${S}/element/${id}/clear`, {});
  let done = 0, retries = 0, restarts = 0;
  while (done < s.length) {
    const part = s.slice(done, done + CHUNK);
    let ok = false;
    for (let i = 1; i <= TRIES && !ok; i++) {
      await type(part, [TYPING_FREQUENCY, 10, 5][Math.min(i, 3) - 1]);
      const v = await read();
      if (good(v, done + part.length)) { ok = true; break; }
      retries++;
      if (norm) break;
      if (len(v) > done && good([...v].slice(0, done).join(''), done)) await type('\b'.repeat(len(v) - done), 5);
      if (!good(await read(), done)) break;
    }
    if (ok) { done += part.length; continue; }
    if (++restarts > RESTARTS) throw new Error(`${label}: "${secure ? '•'.repeat(len(await read())) : await read()}" after ${retries} chunk retries, ${restarts - 1} restarts ("${secure ? '•'.repeat(s.length) : s}" expected)`);
    await call('POST', `${S}/element/${id}/clear`, {});
    done = 0;
  }
  note(`typed ${label}: ${retries} chunk retries, ${restarts} restarts`);
}
const digits = (v) => v.replace(/\D/g, '');

// ---- app ------------------------------------------------------------------------------------
const PRODUCT = 'Sauce Labs Backpack - Black';            // first product by name; $ 29.99; colours Green (default), Blue, Black, Gray
const CATALOG = ID('Catalog-screen');
async function restartApp() {
  await step('terminate app', () => X.terminate().catch(() => {}));
  await step('launch app', () => X.launch());
  await see(CATALOG, 120000);
}
async function scenario(id, title, fn) {
  if (only.length && !only.includes(id)) return;
  current = { id, title, steps: [], ok: false };
  tabbedKeyboardAway = false;
  const t0 = Date.now();
  try { await restartApp(); await fn(); current.ok = true; } catch (e) { current.error = e.message; }
  current.ms = Date.now() - t0;
  try {
    const png = await call('GET', `${S}/screenshot`);
    current.screenshot = `my-demo-app-${MODE}-${id}.png`;
    await writeFile(new URL(current.screenshot, out), Buffer.from(png, 'base64'));
  } catch { /* none */ }
  // Leave no dialog behind (the next scenario relaunches the app anyway).
  try { await call('GET', `${S}/alert/text`); await X.alertAccept(); } catch { /* no alert */ }
  run.scenarios.push(current);
  console.log(`${current.ok ? 'OK  ' : 'FAIL'} ${id.padEnd(22)} ${(current.ms / 1000).toFixed(1).padStart(6)} s${current.error ? `  ${current.error.slice(0, 160)}` : ''}`);
}

// The catalog: product names carry the id "Product Name" and the product's name as label
// (CatalogViewController sets accessibilityLabel). The first one on screen, by position: the tree's order
// of collection view cells is not guaranteed.
async function firstProductName() {
  const ids = (await finds(ID('Product Name'))).slice(0, 4);
  expect(ids.length > 0, 'no product in the catalog');
  const items = [];
  for (const id of ids) items.push({ label: await attr(id, 'label'), r: await rect(id) });
  items.sort((a, b) => a.r.y - b.r.y || a.r.x - b.r.x);
  return items[0].label;
}
// unverified: the badge (cartCountLbl) has no identifier; it is the number drawn over the Cart tab item.
async function cartBadge() {
  const tab = await rect(await waitFind(ID('Cart-tab-item')));
  for (const id of await finds(P('type == "XCUIElementTypeStaticText" AND label MATCHES "[0-9]+"'))) {
    const r = await rect(id).catch(() => null);
    if (!r) continue;
    const cx = r.x + r.width / 2, cy = r.y + r.height / 2;
    if (cx >= tab.x - 20 && cx <= tab.x + tab.width + 20 && cy >= tab.y - 30 && cy <= tab.y + tab.height) return attr(id, 'label');
  }
  return null;
}
async function expectBadge(want, timeoutMs = 15000) {
  const end = Date.now() + timeoutMs;
  let got;
  for (;;) {
    got = await cartBadge();
    if (got === want) return;
    if (Date.now() > end) throw new Error(`cart badge "${got}", "${want}" expected`);
    await sleep(1000);
  }
}
async function openProduct(name = PRODUCT) {
  await tap(T.text(name), 60000);
  await see(ID('ProductDetails-screen'));
  await step('product name', () => waitFind(T.text(name)));
}
const openCart = () => pressTo('Cart tab', ID('Cart-tab-item'), ID('Cart-screen'));
const openMenu = () => pressTo('More tab', ID('More-tab-item'), ID('LogOut-menu-item'));
// The menu's last row: identifier LogOut-menu-item whatever the state; its text is "Login" or "Log Out"
// (MenuViewController.loginBtnLbl).
const menuLoginText = (s) => step(`menu shows "${s}"`, () => waitFind(T.text(s), 15000));
const USERNAME = P('**/XCUIElementTypeTextField');           // the login screen's only fields (no id, no placeholder)
const PASSWORD = P('**/XCUIElementTypeSecureTextField');
// Two "Login" buttons in the storyboard, one per container (with and without Face ID); one is shown.
const LOGIN_BUTTON = P('type == "XCUIElementTypeButton" AND label == "Login"');   // unverified: which of the two is found first
async function openLogin() {
  await openMenu();
  await pressTo('menu Login', ID('LogOut-menu-item'), USERNAME);
  await see(PASSWORD);
}
// The demo accounts are buttons titled with the address; a tap fills the user name and "10203040".
// unverified: found by accessibility id = their title (WDA's name falls back to the label; no identifier set).
async function pickAccount(email) {
  await tap(ID(email));
  await step('user name filled', async () => expect((await attr(await find(USERNAME), 'value')) === email, 'user name not filled'));
  await step('password filled', async () => { const v = String(await attr(await find(PASSWORD), 'value') ?? ''); expect(v.length === 8, `password "${v}"`); });
}
async function addToCart(name = PRODUCT, extra = 0) {
  await openProduct(name);
  for (let i = 0; i < extra; i++) await tap(T.button('AddPlus Icons'));
  await waitLabel(ID('Amount'), String(1 + extra));
  await tap(ID('AddToCart'));
  await expectBadge(String(1 + extra));
}

// ---- scenarios -----------------------------------------------------------------------------
try {
  await scenario('launch', 'Lancement : catalogue visible', async () => {
    // The "Products" title: its accessibility label is set to "title" in the storyboard, so only its presence is checked.
    await see(ID('title'));
    await step('several products', async () => { const n = (await finds(ID('Product Name'))).length; expect(n >= 4, `${n} produits visibles`); });
    await step(`first product is "${PRODUCT}"`, async () => { const f = await firstProductName(); expect(f === PRODUCT, `premier produit "${f}"`); });
    for (const tab of ['Catalog-tab-item', 'Cart-tab-item', 'More-tab-item']) await see(ID(tab));
    await step('no cart badge', async () => expect((await cartBadge()) === null, 'badge affiché'));
  });

  await scenario('sort', 'Tri du catalogue', async () => {
    // The sort button: title "Button", image "SortNameAscending Icons" (storyboard); no identifier.
    const SORT = P('type == "XCUIElementTypeButton" AND label == "Button"');      // unverified: label "Button" (seen by others with Appium on a simulator)
    const sortBy = async (option, first) => {
      await tap(SORT);
      await see(T.text('Sort by:'));
      await tap(T.button(option));
      await step('menu closed', () => waitGone(T.text('Sort by:')));
      await step(`first is "${first}"`, async () => {
        const end = Date.now() + 15000;
        for (let f; ; await sleep(1000)) {
          f = await firstProductName();
          if (f === first) return;
          if (Date.now() > end) throw new Error(`premier produit "${f}"`);
        }
      });
    };
    await sortBy('Name - Descending', 'Test.allTheThings() T-Shirt - Yellow');
    // Prices are compared as strings ("9.99" > "49.99"): the bike light comes first.
    await sortBy('Price - Descending', 'Sauce Labs Bike Light');
    await sortBy('Name - Ascending', PRODUCT);
  });

  await scenario('product-detail', 'Détail produit : prix, couleur, quantité', async () => {
    await openProduct();
    await step('price "$ 29.99"', () => waitLabel(ID('Price'), '$ 29.99'));
    await see(T.text('Product Highlights'));
    await step('amount 1', () => waitLabel(ID('Amount'), '1'));
    // Colour buttons are named after their normal-state image (PageObject.getColor).
    const colour = (c) => T.button(`${c}ColorUnSelected Icons`);
    await step('Green selected', () => waitSelected(colour('Green'), true));
    await step('Blue not selected', () => waitSelected(colour('Blue'), false));
    await tap(colour('Blue'));
    await step('Blue selected', () => waitSelected(colour('Blue'), true));
    await step('Green not selected', () => waitSelected(colour('Green'), false));
    await tap(T.button('AddPlus Icons'));
    await tap(T.button('AddPlus Icons'));
    await step('amount 3', () => waitLabel(ID('Amount'), '3'));
    await tap(T.button('SubtractMinus Icons'));
    await step('amount 2', () => waitLabel(ID('Amount'), '2'));
  });

  await scenario('add-to-cart', 'Ajout au panier et badge', async () => {
    await addToCart(PRODUCT, 1);
    await openCart();
    await see(T.text(PRODUCT));
    await see(T.text('2 Items'));
    await see(T.text('$59.98'));                      // total: "$" + %.2f (MyCartViewController)
    await see(ID('ProceedToCheckout'));
  });

  await scenario('cart-quantity', 'Quantité modifiée dans le panier', async () => {
    await addToCart();
    await openCart();
    await see(T.text('1 Items'));
    await tap(T.button('AddPlus Icons'));
    await see(T.text('2 Items'));
    await see(T.text('$59.98'));
    await step('badge 2', () => expectBadge('2'));
    await tap(T.button('SubtractMinus Icons'));
    await see(T.text('1 Items'));
  });

  await scenario('cart-remove', 'Retrait du panier', async () => {
    await addToCart();
    await openCart();
    await see(T.text(PRODUCT));
    await tap(T.button('Remove Item'));
    await see(T.text('No Items'));
    await step('product gone', () => waitGone(T.text(PRODUCT)));
    await step('no cart badge', async () => expect((await cartBadge()) === null, 'badge affiché'));
    await pressTo('Go Shopping', ID('GoShopping'), CATALOG);
  });

  await scenario('login', 'Connexion avec un compte de démo', async () => {
    await openLogin();
    await pickAccount('bob@example.com');
    await pressTo('Login', LOGIN_BUTTON, CATALOG);
    await openMenu();
    await menuLoginText('Log Out');
  });

  await scenario('login-typed', 'Connexion saisie au clavier', async () => {
    await openLogin();
    await typeChecked('user name', USERNAME, 'alice@example.com');
    await typeChecked('password', PASSWORD, '10203040', { secure: true });
    // The Login button lies under the keyboard: press() moves the keyboard away first.
    await pressTo('Login', LOGIN_BUTTON, CATALOG);
    await openMenu();
    await menuLoginText('Log Out');
  });

  // The app accepts any non-empty user name and password: a refused login is an empty field.
  await scenario('login-no-username', 'Connexion refusée : nom d’utilisateur vide', async () => {
    await openLogin();
    await tap(LOGIN_BUTTON);
    await step('alert "Username is required"', async () => { const a = await waitAlert(); expect(a.includes('Username is required'), `alerte "${a}"`); });
    await step('OK', () => X.alertAccept('OK'));
    await step('still on the login screen', () => waitFind(USERNAME));
  });

  await scenario('login-no-password', 'Connexion refusée : mot de passe vide', async () => {
    await openLogin();
    await typeChecked('user name', USERNAME, 'bob@example.com');
    // Under the keyboard, like in login-typed; the double tap of pressTo() would raise the alert twice.
    await tap(LOGIN_BUTTON);
    await step('alert "Password is required"', async () => {
      let a = await waitAlert().catch(() => null);
      if (a === null && tabbedKeyboardAway) { note('single tap lost, double tap'); await X.doubleTap(await find(LOGIN_BUTTON)); a = await waitAlert(); }
      expect(String(a).includes('Password is required'), `alerte "${a}"`);
    });
    await step('OK', () => X.alertAccept('OK'));
    await step('not logged in', async () => expect((await finds(CATALOG)).length === 0, 'connexion acceptée'));
  });

  await scenario('logout', 'Déconnexion', async () => {
    await openLogin();
    await pickAccount('alice@example.com');
    await pressTo('Login', LOGIN_BUTTON, CATALOG);
    await openMenu();
    await menuLoginText('Log Out');
    await pressTo('Log Out', ID('LogOut-menu-item'), USERNAME);
    await openMenu();
    await menuLoginText('Login');
  });

  await scenario('checkout', 'Commande : adresse, paiement, revue, confirmation', async () => {
    await addToCart();
    await openCart();
    // Not logged in: checkout goes through the login screen, then to the shipping address.
    await pressTo('Proceed To Checkout', ID('ProceedToCheckout'), USERNAME);
    await pickAccount('bob@example.com');
    await pressTo('Login', LOGIN_BUTTON, ID('ShippingAddress-screen'));
    // Fields are found by placeholder (storyboard). Values are dictionary words: autocorrection stays quiet.
    await typeChecked('full name', T.field('Rebecca Winter'), 'Anna Smith');
    await typeChecked('address line 1', T.field('Mandorley 112'), '12 Main Street');
    await typeChecked('city', T.field('Truro'), 'Boston');
    await typeChecked('zip code', T.field('89750'), '02108');
    await typeChecked('country', T.field('United Kingdom'), 'United States');
    await pressTo('To Payment', T.button('To Payment'), ID('Payment-screen'));
    // Card fields: FormTextField with placeholders set in PaymentMethodViewController; number and date are formatted.
    await typeChecked('name on card', T.field('Maxim Winter'), 'Anna Smith');
    await typeChecked('card number', T.field('3258 1265 7568 7896'), '4111111111111111', { norm: digits });
    await typeChecked('expiration date', T.field('03/25'), '0330', { norm: digits });
    await typeChecked('security code', T.field('123'), '737', { norm: digits });
    // Billing address = shipping address (the checkbox is selected by default).
    await pressTo('Review Order', T.button('Review Order'), T.text('Review your order'));
    await see(T.text('Anna Smith'));
    await see(T.text('12 Main Street'));
    await see(T.text(PRODUCT));
    await see(T.text('$35.98'));                      // 29.99 + 5.99 delivery (ReviewYourOrderViewController)
    await pressTo('Place Order', T.button('Place Order'), ID('CheckoutComplete-screen'));
    await see(T.text('Checkout Complete'));
    await pressTo('Continue Shopping', ID('ContinueShopping'), CATALOG);
  });

  await scenario('menu-about', 'Menu et page About', async () => {
    await openMenu();
    for (const item of ['Webview-menu-item', 'GeoLocation-menu-item', 'Drawing-menu-item', 'About-menu-item', 'ResetAppState-menu-item', 'Biometrics-menu-item', 'LogOut-menu-item']) await see(ID(item));
    await menuLoginText('Login');
    await pressTo('About', ID('About-menu-item'), ID('About-screen'));
    // Not tapped: it opens an SFSafariViewController on saucelabs.com.
    await see(T.button('Go to saucelabs.com'));
  });

  // Accessibility only: the page's content as WKWebView exposes it (no web context here).
  await scenario('webview', 'Web view (accessibilité seulement)', async () => {
    await openMenu();
    await pressTo('Webview', ID('Webview-menu-item'), ID('Webview-screen'));
    // "https://" is added when missing (WebViewViewController); fewer symbol keys to type.
    await typeChecked('URL', T.field('https://www.website.com'), 'example.com');
    await pressTo('Go To Site', T.button('Go To Site'), P('type == "XCUIElementTypeWebView"'));
    await step('page text', () => waitFind(P('label CONTAINS[c] "Example Domain" OR value CONTAINS[c] "Example Domain"'), 120000));  // unverified: network from the guest
  });

  await scenario('reset-app-state', 'Remise à zéro de l’état de l’app (menu)', async () => {
    await addToCart();
    await openMenu();
    await tap(ID('ResetAppState-menu-item'));
    await step('confirm alert', async () => { const a = await waitAlert(); expect(a.includes('Reset App State'), `alerte "${a}"`); });
    await step('RESET APP', () => X.alertAccept('RESET APP'));
    await step('done alert', async () => {
      const end = Date.now() + 20000;
      for (let a; ; await sleep(500)) {
        a = await waitAlert().catch(() => '');
        if (a.includes('App State has been reset')) return;
        if (Date.now() > end) throw new Error(`alerte "${a}"`);
      }
    });
    await step('OK', () => X.alertAccept('OK'));
    await step('no cart badge', async () => expect((await cartBadge()) === null, 'badge affiché'));
    await openCart();
    await see(T.text('No Items'));
  });
} finally {
  await call('DELETE', S).catch(() => {});
  run.total_ms = Date.now() - total0;
  run.passed = run.scenarios.filter((s) => s.ok).length;
  run.ok = run.passed === run.scenarios.length;
  await writeFile(new URL(`my-demo-app-${MODE}.json`, out), JSON.stringify(run, null, 2));
  console.log(`${run.passed}/${run.scenarios.length} OK (${MODE}), ${(run.total_ms / 1000).toFixed(0)} s total`);
  // SKIP_EXPECTED=webview,... tolerates known failures.
  const tolerated = (process.env.SKIP_EXPECTED || '').split(',').filter(Boolean);
  const failed = run.scenarios.filter((x) => !x.ok && !tolerated.includes(x.id));
  process.exitCode = failed.length ? 1 : 0;
}
