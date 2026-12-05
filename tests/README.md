# Tests

- `the-internet-wda.mjs`: 35 Safari scenarios (below).
- `testapp.mjs`: the native test app ([../testapp/](../testapp/)): type, tap, read labels, navigate;
  `MODE=wda` or `MODE=appium`, `BUNDLE_ID` (default `dev.vphone.testapp`). Install the app first with
  `node ci/install-ipa.js VPhoneTestApp.ipa`. Writes `out/testapp-<mode>.json` and two screenshots.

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
