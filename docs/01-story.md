# 1. The story

The goal was simple to state: **can a plain Linux server act as an iOS test runner**, driven by the same
tools as a Mac (Appium, XCUITest, WebDriverAgent), so that iOS UI tests run in ordinary Linux CI?

## Day 1 — a laptop that was too small (2026-11-28)

- Cloned [vphone-linux](https://github.com/YahiaAngelo/vphone-linux), which boots iOS in QEMU's
  `vresearch101` machine (the virtual research iPhone Apple ships for Virtualization.framework).
- The laptop (i7-7500U, 2 cores / 4 threads, 16 GB, Ubuntu 24.04) was below every requirement:
  Ubuntu 24.04 lacks `libtatsu`, `libimobiledevice-glue` and `libimobiledevice` 1.4 → upgraded to Ubuntu 26.04.
- Built everything (`setup.sh`): 1 h 15 on 4 threads.
- Created the VM (`create-vm.sh --device iPhone17,3 --ios 26.6.2`): 11 GB IPSW download, restore 1 h 10,
  `cfw` 2 h 50 (the project's test machine does it in 16 min).
- Hit Secure Boot (unsigned `apfs.ko` refused: enrolled a MOK key and signed the module), `sudo` prompts
  timing out in the middle of the script, a 10 GB `/dev/shm` that was too small.
- The **first boot never finished**: iOS's data migration watchdog
  (`datamigrator plugin SpringBoard.migrator hang`) killed it, with 4 and then 3 vCPUs. 4 threads are too slow.

## Day 2 — a rented server (2026-11-28 night)

- Rented a Hetzner CPX62 (16 shared AMD EPYC vCPU, 32 GB, no GPU, no KVM), Ubuntu 26.04.
  Build: 12 min. VM creation up to the first boot: ≈ 1 h 30.
- The first boot **still panicked**, this time with a clear cause found in the guest's stackshots
  (`unsupported screen class, no apple logo found`): `--scale 1` patches the boot chain to 1x before the
  first boot, but the 1x Apple logo is only installed after the migration. **Fix: first boot at 3x,
  switch to 1x afterwards.** Migration then passed in 13 min, first try.
- Normal boot to an unlocked home screen: 220 s on the server.
- Apps were killed by the scene-create watchdog (software GPU is slow): `FBLaunchWatchdogScale=40`.

## Day 3 — Appium, first with a home-made driver (2026-11-30)

- Brought the VM back to the laptop: it boots, but **QEMU died silently after ~40 min, five times**.
  Cause: systemd ≥ 258 puts a **per-user quota on /dev/shm**; the guest's RAM is a file there; the next page
  write past the quota is a SIGBUS. `MEM=5G` fixed it. The laptop remained too slow for Appium anyway.
- Wrote a test app (SwiftUI, built unsigned on a GitHub macOS runner) and a custom Appium driver that
  translated WebDriver commands into vphoned RPCs (accessibility tree, taps, keys). It worked
  (native app test OK in 85 s; Safari read through accessibility; 7 the-internet scenarios),
  but it was a re-implementation of XCUITest, not XCUITest.

## Day 3 night — the real WebDriverAgent (2026-11-30)

The question became: **can the real WebDriverAgent run in the guest, without Xcode or a Mac?**
It needs testmanagerd and the XCTest frameworks, which live on Xcode's developer disk image (DDI),
which is normally mounted by Xcode over USB. The recipe that worked (details in
[03-webdriveragent.md](03-webdriveragent.md)):

1. Extract the DDI from Xcode 26.6 on a GitHub macOS runner (private repository).
2. Copy it to `/var/jb/Developer` in the guest (the System volume is sealed), rewriting
   `/System/Developer` → `/var/jb/Developer` inside 27 binaries and re-signing them ad hoc;
   the guest's patched kernel accepts ad hoc signatures. Load testmanagerd with launchd.
3. Build WebDriverAgent with the same Xcode, fix its plug-in bundle id, add the DDI frameworks it expects
   Xcode to inject, sign it with `get-task-allow`.
4. Build an XCTestConfiguration on macOS that says "no IDE".
5. Launch it through FrontBoard with the test environment variables.

`/status` answered: *WebDriverAgent is ready to accept commands (WDA 16.15.3, iOS 26.6.2)*.
The home-made driver was dropped.

## Day 4 — a real suite and a comparison (2026-12-01)

- A 35-scenario suite on the-internet.herokuapp.com in Safari, using native XCUITest selectors
  (predicate strings, class chains). Fixing selectors on vphone surfaced Safari/XCUITest traps that apply
  to the simulator too ([05-pitfalls.md](05-pitfalls.md)).
- **vphone 34/35 in 1 256 s; GitHub simulator 29/35 in 558 s.** The simulator lacks the keyboard's
  "Next" bar the forms relied on.
- **Appium's official XCUITest driver works on Linux** against this WDA (`webDriverAgentUrl`, `noReset`,
  no `bundleId`, explicit `platformVersion`): 34/35 as well.
- A Docker runner image and job script: the whole job (boot, WDA, suite) in a container, 27 min 54 s, 33/35.
  Docker's seccomp profile blocked vsock, vphoned's keep-alive cost 30-45 s per call, SpringBoard refused
  one way of launching WDA, and the first WDA launch after boot dies: all fixed.

## Day 4 — making it cheap to start (2026-12-01)

- Runner image slimmed from 28.8 GB to 6.7 GB (1.8 GB compressed): the build toolchains are not needed at
  run time.
- Per-job VM copy (81 s) replaced by a qcow2 overlay on the read-only reference (3 s).
- One-command provisioning of a fresh Hetzner server with cloud-init: **ready to run jobs in 140 s**.
- 12 vCPUs instead of 8: slower (16 shared cores are saturated by vCPUs + software GPU threads).
- A native app (our test app) driven by the real WDA and by Appium XCUITest on Linux: 11/11 steps,
  43–47 s.
- Cost study ([06-costs.md](06-costs.md)): cheaper than GitHub's macOS runners and than a rented Mac mini
  below ≈ 50 jobs/day thanks to hourly billing; a rented Mac mini wins at steady volume.

## Next days — performance, snapshots, parallel jobs, bare metal (up to 2026-12-06)

All on machines billed by the second or hour (Google Cloud c4d-standard-16/48, c4a-highmem-96-metal), deleted
after use. Numbers in [04-measurements.md](04-measurements.md), traps in [05-pitfalls.md](05-pitfalls.md).

- **QEMU**: ASID-tagged TLB entries (−15 % vCPU time at idle), then a PGO + LTO build (−14 to −41 % at idle,
  −5 % on the suite). The PGO build first aborted: the fork's TCG debug assertions are wrong and become
  `__builtin_unreachable()` in a release build; a local switch turns them off (reported upstream). Pinning,
  huge pages, SMP 6/12 and TB recycling changed nothing; a 30 Hz guest display neither.
- **Snapshots with CRIU** of the whole QEMU process: restore in 2.7 s with WDA ready, instead of 2–6 min of
  boot. It needed a local QEMU patch that releases `/dev/vhost-vsock` while the VM is stopped. With Podman and
  `net.vsock.child_ns_mode=local`, two copies of one snapshot run side by side with the same CID.
- **WDA start-up** rewritten around probes (`wda-up.sh` v5–v7): relaunch on a stuck or dead WDA, terminate
  through FrontBoard, kickstart SpringBoard when FrontBoard keeps a dead pid, crash-report diagnostics,
  options for slow hosts. A 4-thread laptop still cannot keep WDA alive.
- **Typing**: WDA types at 60 keys/s and the guest drops keys even alone; 15 keys/s never dropped one under
  any load and is now the default in both modes. Login uses checked, chunked typing: 30/30.
- **Node's `fetch`** gives up after 300 s without headers: under load, opening a Safari session took longer.
  The suites now use a small `node:http` client (`tests/http.mjs`, with Content-Length: WDA refuses chunked
  bodies).
- **Parallel jobs**: 6 full-suite jobs on a c4d-standard-48; in TCG on the Axion bare metal, 12 jobs is the
  sweet spot (50.4 jobs/h), 15 collapses. Safari's cold first page gets 300 s (`FIRST_PAGE_TIMEOUT_MS`).
- **KVM on Arm bare metal** (Axion): iOS boots to launchd, then sepOS panics because the counter runs at
  1 GHz instead of 24 MHz. What assumes 24 MHz is mapped; the load-time patches are next.
- **Native test app** re-validated on the new stack: 6 jobs at once on a c4d-standard-48, all 11/11.
- **My Demo App** (Sauce Labs) suite written, 15 native scenarios, not run yet.
