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
  updates may move them. Flaky scenarios seen once each: location simulation not ready at start-up so no geolocation prompt (`geolocation`; `wda-up.sh` should
  retry `location.set` until it succeeds), first Safari page load over 120 s (`home`; now 300 s, `FIRST_PAGE_TIMEOUT_MS`).
- **Slow hosts.** On a 4-thread laptop WDA dies within seconds of each relaunch, even with
  `WDA_WATCHDOG_SCALE=40` and `WDA_LAUNCH_SCRIPT_MS=150000`: 8 fast threads remain the minimum.
- **Third-party app suite not run yet.** `tests/my-demo-app.mjs` (Sauce Labs' My Demo App, 15 scenarios) was
  written from the app's source without a VM; its keyboard handling (the app's Login and To Payment
  buttons sit under the keyboard) and the selectors marked `unverified:` are to be checked on a first run.
- **Licence.** Running iOS and Xcode's DDI outside Apple hardware may breach Apple's terms.

## Next steps, by expected gain

1. **VM snapshot**: works with CRIU on the whole QEMU process (prototype, December 2026, see
   measurements): restore in 2.7 s with WDA ready, instead of ≈ 2–6 min of boot. QEMU's own migration is
   not an option (the GPU device's state lives in reims-vgpu and blocks it). **In the CI since December 2026**
   (`ci/vphone-snapshot.sh`, see 02): 1 job 250 s instead of 346 s, 2 at once 8/8 each, cold boot as the
   fallback; the vsock patch tested and fixed (a failed reopen now exits) and built into the `vphone-ci`
   image; `ensure` fetches the snapshot matching the host from a private store (2.3 GB, 51 s) or makes and
   stores a new one when the reference VM, QEMU, image or host type changed. The patch is offered
   upstream (YahiaAngelo/qemu-vphone#11, December 2026). The image runs the fast QEMU (PGO +
   asid-ng: 2 jobs from a snapshot in 408 – 415 s instead of 538 – 546 s). Left: the CI hosts need write
   access to the snapshot store (on Google Cloud, the storage read-write scope).
2. **WDA settings**: `waitForIdleTimeout=0`, `animationCoolOffTimeout=0`, a smaller snapshot depth; Reduce
   Motion in the reference VM. Often 30–50 % on this kind of suite.
3. **Several VMs per host** and the suite split between them (in progress). With one network namespace
   per VM and `net.vsock.child_ns_mode=local`, every VM can keep CID 3 (verified on Linux 7.0); with CRIU,
   every copy starts from the same snapshot. CPU is the limit: 4 VMs on 16 vCPU saturate the host.
4. **Warm Safari up** in `wda-up.sh` before the suite (the cold first page load exceeded 120 s in most jobs once several VMs share a host).
5. **A narrow seccomp profile** (Docker's default + `AF_VSOCK`) instead of `unconfined`.
6. ~~Probes instead of fixed delays in `wda-up.sh`~~ (done, December 2026); still to do: a watchdog
   during tests, diagnostics (screenshot, syslog, WDA stderr) attached on failure, and a nightly
   20-run soak to measure the flake rate.
7. **Faster single-thread CPUs** (TCG is bound by per-core speed): a dedicated Ryzen 7950X/9950X host.
8. **ARM bare metal with pointer authentication** (Google Cloud `c4a-highmem-96-metal`, Axion/Neoverse V2;
   AWS Graviton4 metal as the alternative): vphone-linux's KVM backend off Apple hardware. First try
   (December 2026):
   - the `linux-aurora-kvm` patch applies to a stock Linux 7.2.11 and the host boots; its KVM self-test
     passes 26/27 (the one failure comes from the host's 4 KB pages);
   - QEMU needs `VPHONE_TARGET_PAGE_BITS=12` on a 4 KB-page host;
   - **iOS boots under KVM up to launchd** (GXF/SPRR emulation works on a non-Apple core), then panics:
     "SEP/OS failed to boot at stage 1". sepOS parks itself after a panic in its `timer.c:19`;
   - likely cause: the generic timer runs at **1 GHz** on this core (`CNTFRQ_EL0`, fixed at 1 GHz since
     Armv8.6) against 24 MHz on Apple silicon and in the TCG model, and under KVM the guest reads the host's
     counter, unscaled.

   - fix written (QEMU branch `vphone-kvm-timebase`, `perf/qemu-patches/on-vphone-kvm/`): the device
     tree's `timebase-frequency` and sepOS's check and tick are patched at load time. Tested under TCG at
     1 GHz (`VR_CNTFRQ`): the SEP boots. sepOS's libShared cannot be patched (any change makes sks
     panic), so its delays stay 41.7× too short at 1 GHz.

   - validated under TCG at 1 GHz on a c4d (2026-12-06): WDA ready, light suite 8/8, typing and boot
     log the same as at 24 MHz.

   **Set aside** (2026-12-06): a metal session (≈ 5.7 $/h, kernel to rebuild) is out of proportion for now.
   If taken up again: boot under KVM with the fix, then measure speed and throughput against the
   break-even in [06-costs.md](06-costs.md) (≥ 47 jobs/h on that machine; AWS c7g.metal is the cheaper
   candidate). Plan it as one session with a yes/no goal (WDA ready under KVM) and one throughput figure:
   2–3 h, ≈ 12–17 $ on the c4a metal with `perf/gcp/metal-setup.sh`. Risks only KVM can show: another
   24 MHz assumption the TCG test cannot reveal, Apple's pointer authentication emulated over QARMA
   (pre-signed pointers), and lavapipe, still on the CPU, becoming the bottleneck once the vCPUs are fast.
9. **Apple Silicon Linux host with KVM.** vphone-linux supports KVM only on an Apple Silicon Mac running
   Linux (Asahi/Omarchy-M kernel with its patch): iOS needs Apple-specific CPU features (pointer
   authentication with Apple's keys, GXF/SPRR) that Ampere ARM servers do not have. Near-native speed, and
   on Apple hardware. ARM cloud servers without those features would still use TCG; they are only
   interesting for their price (CAX41: 0.066 €/h).
