# Workflows for a PRIVATE repository

These three workflows produce files that contain Apple software (Xcode's developer disk image, Xcode's
XCTest frameworks bundled into WebDriverAgent). Artifacts of a public repository can be downloaded by
anyone, so **never run them in a public repository**. Copy this folder's files into
`.github/workflows/` of a private repository, together with `wda/make-xctestconfig.swift`.

| Workflow | Runner | Produces (artifact, kept 1 day) |
|---|---|---|
| `extract-ddi.yml` | macos-26 | `ios-ddi-root`: `ddi-root.tgz`, the iOS DDI's file tree from the runner's Xcode |
| `build-wda.yml` | macos-26 | `WebDriverAgentRunner`: unsigned `WebDriverAgentRunner.ipa` (build-for-testing) |
| `xctestconfig.yml` | macos-26 | `xctestconfig`: `wda.xctestconfiguration` for a given app path in the guest |

All three must use **the same Xcode** as each other: testmanagerd's protocol and service names change
between Xcode versions. The runs documented here used Xcode 26.6 (DDI 022-21771-062, WDA 16.15.3).
