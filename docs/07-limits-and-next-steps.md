# 7. Limits and next steps

## What does not work (yet)

- **Web contexts.** Appium's `WEBVIEW`/Safari contexts, CSS selectors and `executeScript` need the Web
  Inspector, reached over usbmuxd; not available here. Safari is driven through accessibility only.
- **Building apps.** No Xcode on Linux: apps (and WebDriverAgent) are built on macOS; this runner only tests.
- **One device model.** iPhone17,3, iOS 26.6.2. Another iOS version means a new VM and the matching Xcode's DDI.
- **Speed.** The guest runs under QEMU's TCG (instruction translation): tests take ≈ 2.3× longer than on a
  simulator. 12 vCPUs instead of 8 made it slower on a 16-vCPU shared host.
- **Fragile spots.** The first WDA launch after boot dies; SpringBoard rejects some launch patterns;
  vphoned is deaf on about one boot in 15–20. Workarounds are in place, but iOS, Xcode or vphone-linux
  updates may move them. Flaky scenarios seen once each: typed characters lost under load (`login`),
  location simulation not ready at start-up so no geolocation prompt (`geolocation`; `wda-up.sh` should
  retry `location.set` until it succeeds), first Safari page load over 120 s (`home`).
- **Licence.** Running iOS and Xcode's DDI outside Apple hardware may breach Apple's terms.

## Next steps, by expected gain

1. **VM memory snapshot** taken with WDA running and Safari warm: job start from ≈ 6 min to under a minute,
   and all fragile start-up steps happen once, when the snapshot is made. To test: whether vphone-linux's
   devices support QEMU migration (the GPU device registers a migration blocker; try a headless config).
2. **WDA settings**: `waitForIdleTimeout=0`, `animationCoolOffTimeout=0`, a smaller snapshot depth; Reduce
   Motion in the reference VM. Often 30–50 % on this kind of suite.
3. **Several VMs per host** (unique vsock CID, overlay and port each) and the suite split between them.
4. **Warm Safari up** in `wda-up.sh` before the suite (the cold first page load exceeded 120 s once).
5. **A narrow seccomp profile** (Docker's default + `AF_VSOCK`) instead of `unconfined`.
6. **Probes instead of fixed delays** in `wda-up.sh` (watch WDA's pid, relaunch as soon as it dies), a
   watchdog during tests, diagnostics (screenshot, syslog, WDA stderr) attached on failure, and a nightly
   20-run soak to measure the flake rate.
7. **Faster single-thread CPUs** (TCG is bound by per-core speed): a dedicated Ryzen 7950X/9950X host.
8. **Apple Silicon Linux host with KVM.** vphone-linux supports KVM only on an Apple Silicon Mac running
   Linux (Asahi/Omarchy-M kernel with its patch): iOS needs Apple-specific CPU features (pointer
   authentication with Apple's keys, GXF/SPRR) that Ampere ARM servers do not have. Near-native speed, and
   on Apple hardware. ARM cloud servers without those features would still use TCG; they are only
   interesting for their price (CAX41: 0.066 €/h).
