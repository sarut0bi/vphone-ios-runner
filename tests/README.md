# Tests

- `the-internet-wda.mjs`: 35 Safari scenarios (below).
- `testapp.mjs`: the native test app ([../testapp/](../testapp/)): type, tap, read labels, navigate;
  `MODE=wda` or `MODE=appium`, `BUNDLE_ID` (default `dev.vphone.testapp`). Install the app first with
  `node ci/install-ipa.js VPhoneTestApp.ipa`. Writes `out/testapp-<mode>.json` and two screenshots.
- `my-demo-app.mjs`: Sauce Labs' My Demo App for iOS, 15 scenarios (below).

## the-internet suite

35 scenarios on [the-internet.herokuapp.com](https://the-internet.herokuapp.com) in Safari, with native
XCUITest selectors (predicate strings, class chains, accessibility ids). No custom layer: plain W3C
WebDriver calls to WebDriverAgent, or Appium's XCUITest driver.

```bash
node the-internet-wda.mjs                       # all scenarios
node the-internet-wda.mjs login,js-alerts       # a subset
```

| Variable | Default | Meaning |
|---|---|---|
| `MODE` | `wda` | `wda`: WebDriverAgent directly; `appium`: through Appium's XCUITest driver |
| `WDA_URL` | `http://127.0.0.1:8100` | WebDriverAgent (both modes: Appium gets it as `webDriverAgentUrl`) |
| `APPIUM_URL` | `http://127.0.0.1:4723` | Appium server (`MODE=appium`) |
| `IOS_VERSION` | from WDA's `/status` | `appium:platformVersion` |
| `RUN_HOST` | `vphone-linux + WebDriverAgent` | label stored in the results |
| `TYPING_FREQUENCY` | `15` | keys per second, both modes (`appium:maxTypingFrequency` / WDA's `frequency`; WDA's default is 60 and keys get lost on this guest) |
| `FIRST_PAGE_TIMEOUT_MS` | `300000` | how long `home`, the first page (Safari cold), may take |
| `SKIP_EXPECTED` | | comma-separated scenario ids whose failure does not fail the run (e.g. `large-dom`) |

Output: `out/results.json` (session time, per-scenario and per-step times and errors) and
`out/<scenario>.png`. Exit code 1 when an unexpected scenario fails.

Scenarios: home, ab-test, add-remove, basic-auth, checkboxes, disappearing, dropdown, dynamic-content,
dynamic-controls, dynamic-loading-1/2, entry-ad, floating-menu, forgot-password, login, login-bad, slider,
hovers, infinite-scroll, inputs, js-alerts, key-presses, new-window, notifications, redirect, status-404,
shifting, tables, typos, nested-frames, iframe, shadow-dom, large-dom, geolocation, slow.
The login uses the site's public demo credentials.

Not covered yet: file upload and file download. These are the only cases of Taiko's the-internet examples
([getgauge/taiko `packages/examples`](https://github.com/getgauge/taiko/tree/master/packages/examples)) missing
here. In Safari on iOS they go through the native file picker and Safari's download manager.

## My Demo App suite

15 scenarios on Sauce Labs' [My Demo App for iOS](https://github.com/saucelabs/my-demo-app-ios) 2.4.0, a
native shop app (catalog, product page, cart, login, checkout, menu). Same structure as `testapp.mjs`:
plain W3C WebDriver calls, `MODE=wda` or `MODE=appium`, native XCUITest selectors taken from the app's
source (storyboards, controllers, its own XCUITests); the few not confirmed there are marked `unverified:`
in the code. Not run on a vphone yet.

The app is **not provided** here (its repository has no licence): download the device build from the
release, then install it (vphoned signs it in the guest):

```bash
gh release download 2.4.0 -R saucelabs/my-demo-app-ios -p SauceLabs-Demo-App.ipa
node ci/install-ipa.js SauceLabs-Demo-App.ipa com.saucelabs.mydemo.app.ios
node my-demo-app.mjs                        # all scenarios
node my-demo-app.mjs login,checkout         # a subset
```

Variables: `MODE`, `WDA_URL`, `APPIUM_URL`, `IOS_VERSION`, `RUN_HOST`, `TYPING_FREQUENCY`, `SKIP_EXPECTED`
as above, plus `BUNDLE_ID` (default `com.saucelabs.mydemo.app.ios`). Output: `out/my-demo-app-<mode>.json`
and `out/my-demo-app-<mode>-<scenario>.png`. Exit code 1 when an unexpected scenario fails.

Each scenario relaunches the app: it keeps the cart, the login and the sort order in memory only.

| Scenario | What it checks |
|---|---|
| `launch` | catalog screen, products, first product by name, tab items, no cart badge |
| `sort` | sort menu: name descending, price descending (prices compared as strings: the $9.99 bike light first), name ascending |
| `product-detail` | price, highlights, default colour, colour switch, quantity + and − |
| `add-to-cart` | quantity 2, Add To Cart, cart badge, cart contents and total |
| `cart-quantity` | + and − in the cart, item count, total, badge |
| `cart-remove` | Remove Item, empty cart, no badge, Go Shopping |
| `login` | login with a demo account button (bob@example.com fills both fields), menu shows "Log Out" |
| `login-typed` | the same, typed (checked, chunked typing as in the-internet's login) |
| `login-no-username` | refused: empty user name, "Username is required" alert |
| `login-no-password` | refused: empty password, "Password is required" alert |
| `logout` | log in, Log Out, menu shows "Login" again |
| `checkout` | cart → login → shipping address → payment (formatted card number and date) → review (total with $5.99 delivery) → order complete |
| `menu-about` | menu items, About screen |
| `webview` | menu Webview, URL typed, page text through accessibility only (no web context); needs network from the guest |
| `reset-app-state` | menu Reset App State, its two alerts, cart emptied |

The app accepts any non-empty user name and password: a "wrong password" case does not exist, the refused
logins are the empty-field ones. Left out: the QR code scanner (no camera), Face ID (biometrics), geolocation,
drawing, push notifications, crash and bug-report entries.

The app has no keyboard handling (no Done key, nothing scrolls above the keyboard) and its Login, To Payment
and lower address fields sit under the keyboard. The suite moves the keyboard away when it covers what it
taps: a hardware Tab key first (`mobile: keys` / WDA `keyboardInput`), then WDA's dismissal by key name; after
a Tab, a lost single tap is retried as a double tap. This is the part most likely to need work on the first
run.
