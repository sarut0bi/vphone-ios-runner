# 3. The real WebDriverAgent without Xcode

On a real device, Xcode does four things for XCUITest: it mounts the **developer disk image** (DDI) over
USB, which provides `testmanagerd` and the XCTest frameworks; it installs the test runner signed for
debugging; it gives the runner an **XCTest configuration**; and it launches it with test environment
variables, staying connected as "the IDE". Here each of those is done by hand, through vphoned
(vphone-linux's guest daemon on vsock port 1339), on a guest whose kernel is patched by vphone-linux.

## What the guest allows

vphone-linux's kernel patches (listed in the VM's `PatchReceipt.plist`) include `amfi_trustcache`,
`launch_constraints`, `post_validation(_unsigned)`, `dyld_policy`, plus TXM's `trustcache_bypass`:
Apple binaries outside the trust cache, or re-signed ad hoc, may run. The System volume stays sealed and
read-only, and so does `/Library/LaunchDaemons`; `/var/jb` is writable.

vphoned gives: file upload/read, `apps.install` (it signs the app inside the guest and keeps the
entitlements of the signature it receives), `apps.info`, `services.load/status/kickstart` (launchd),
`script.eval` (JavaScriptCore with an Objective-C bridge, in a fresh process per call),
`location.services/set`, `screen.unlock`, `settings.set`.

## 1. The developer disk image

- Source: Xcode 26.6's `iOS_DDI` (a cryptex, 23 MB; `/Library/Developer/DeveloperDiskImages/iOS_DDI` or
  inside Xcode), extracted on a GitHub macOS runner by
  [private-workflows/extract-ddi.yml](../private-workflows/extract-ddi.yml). Its root has `usr/libexec/testmanagerd`,
  `Library/Frameworks` (XCTest, XCUIAutomation, `_Testing_*`…), `Library/PrivateFrameworks`
  (XCTAutomationSupport, XCTestCore…), `usr/lib` (`libXCTestBundleInject`, `lib_TestingInterop`…).
- It cannot be mounted at `/System/Developer` (sealed volume). Copied instead to **`/var/jb/Developer`**.
- testmanagerd links its frameworks by absolute path, and **dyld ignores `DYLD_FRAMEWORK_PATH`** for it.
  `/System/Developer` and `/var/jb/Developer` have the same length (17 bytes), so
  [ddi/patch-ddi.py](../ddi/patch-ddi.py) rewrites the string inside the 27 Mach-O files that contain it and
  re-signs each **ad hoc with its original signing identifier** (`rcodesign sign --binary-identifier`),
  which keeps its entitlements.
- [ddi/ddi-install.js](../ddi/ddi-install.js) uploads the tree and loads a launchd job
  `com.apple.dt.testmanagerd` (MachServices `.control`, `.runner`, `.uiprocess`, user `mobile`).
  The job's plist lives under `/var/jb/Developer/LaunchDaemons` and must be loaded again at each boot
  ([ci/wda-up.sh](../ci/wda-up.sh) does it, ≈ 1 s).

## 2. The WebDriverAgent app

Built unsigned with `xcodebuild build-for-testing` on the **same Xcode** as the DDI
([private-workflows/build-wda.yml](../private-workflows/build-wda.yml)), then fixed by
[wda/prepare-wda.py](../wda/prepare-wda.py):

| Fix | Symptom without it |
|---|---|
| Plug-in id `com.facebook.WebDriverAgentRunner` → `com.facebook.WebDriverAgentRunner.xctrunner.tests` | `apps.install` refused: a plug-in's id must extend its app's |
| Add the DDI frameworks/dylibs the app lacks (`_Testing_Foundation`, `lib_TestingInterop`, `libXCTestBundleInject`…) | dyld: library not loaded (Xcode injects them at launch on a real device) |
| Sign the executable with `get-task-allow` before `apps.install` | testmanagerd grants only a restricted session |
| Same Xcode as the DDI | the runner looks for `com.apple.testmanagerd`, a service the new testmanagerd does not offer |
| Zip timestamps ≥ 1980 | Python's zipfile refuses the DDI files' old dates |

## 3. The XCTest configuration

XCTest reads `XCTestConfigurationFilePath`, an `NSKeyedArchiver` archive of the private class
`XCTestConfiguration`. Without an IDE it must say so: `reportResultsToIDE = NO`, plus `testBundleURL`
(the `.xctest` inside the installed app), `initializeForUITesting = YES`, `automationFrameworkPath`, a session
UUID. It is built on macOS with Xcode's own class ([wda/make-xctestconfig.swift](../wda/make-xctestconfig.swift)).
Building it inside the guest by loading XCTestCore in `script.eval` gets the script process killed (signal 9).
The configuration embeds the app's install path: rebuild it after reinstalling WDA.

## 4. The launch

From `script.eval`, through FrontBoard (`FBSSystemService openApplication:options:withResult:`), with
`__DebugOptions`:

- `__Environment`: `XCTestManagerVariant=DDI` (otherwise XCTest asks for the old `com.apple.testmanagerd`),
  `XCTestConfigurationFilePath=<WDA data container>/tmp/wda.xctestconfiguration`, `USE_PORT=8100`,
  `NSUnbufferedIO=1`;
- `__StdOutPath` / `__StdErrPath`: files in /tmp, for diagnostics.

Two behaviours cost hours ([ci/wda-up.sh](../ci/wda-up.sh) handles both):

1. **Keep the `FBSSystemService` object alive.** Call it from a variable, then `sleep(6)` and call it again
   (`pidForApplication_`). If the script ends right after the request, SpringBoard answers
   *"Identity of originator process could not be verified"* (FBSOpenApplicationErrorDomain 3).
2. **The first accepted launch after a boot dies silently**; the second one serves `:8100` about 10 s later.
   `wda-up.sh` relaunches after 75 s if `/status` does not answer (4 attempts).

## 5. Reaching it from the host

QEMU's default user network exposes nothing. `run-vphone.sh VM [qemu args…]` passes extra arguments to
QEMU, so the job adds `-nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:8100-:8100`.

## 6. Appium on top

Appium's XCUITest driver treats the VM as a real device. Pointed at this WDA it never needs USB when
given: `appium:webDriverAgentUrl`, `appium:noReset: true`, **no** `appium:bundleId` (it would query
installation_proxy over usbmuxd), an explicit `appium:platformVersion` (otherwise it asks lockdown over
usbmuxd), `appium:skipLogCapture: true`. Safari: `mobile: launchApp` with `com.apple.mobilesafari`.
Web contexts (`/contexts`, CSS selectors, `executeScript`) do not work: they need the Web Inspector over
usbmuxd.

**Typing speed: 15 keys per second by default.** WDA types 60 keys/s unless told otherwise, and the emulated
guest drops keys at that rate (more under load). Set `appium:maxTypingFrequency: 15` in the session (no key
lost at 15); without Appium, pass `frequency: 15` in `POST /element/{id}/value`, or the
`maxTypingFrequency` setting. Check the field's value after typing anyway: on a heavily loaded host keys can
still go missing. The tests do both (`TYPING_FREQUENCY`, chunked and checked typing; see
[05-pitfalls.md](05-pitfalls.md)).
