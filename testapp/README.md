# Test app

A one-screen SwiftUI app whose elements all have accessibility ids, for native-app tests.
Bundle id `dev.vphone.testapp`, iOS ≥ 16. Built unsigned by
[.github/workflows/build-testapp.yml](../.github/workflows/build-testapp.yml) (XcodeGen + xcodebuild):
vphoned signs an app inside the guest when installing it, so no Apple certificate is needed.

| Id | Element | Behaviour |
|---|---|---|
| `nameField` | text field | |
| `greetButton` | button "Saluer" | shows `Bonjour, <name> !` and increments the counter |
| `greeting` | text | `En attente` at start |
| `counter` | text | `Taps : N` |
| `nextButton` | link | opens the detail screen (text `detailText`) |

Install it in the guest: `node ci/rpc.js` with `files` upload + `apps.install`, or reuse
`wda/install-wda.js` as a template. On a Mac: `brew install xcodegen && xcodegen generate`.
