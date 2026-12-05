# 4. Measurements

Host unless stated: Hetzner **CPX62** (16 shared AMD EPYC Genoa vCPU, 32 GB, no GPU, no KVM, Ubuntu 26.04),
guest SMP=8, MEM=8G, software GPU (lavapipe). Guest: iPhone17,3, iOS 26.6.2 (23G90), 1x scale.

## Building and creating

| Step | Laptop (i7-7500U, 4 threads) | CPX62 |
|---|---|---|
| vphone-linux `setup.sh` (deps + build) | 1 h 15 | 12 min |
| IPSW download (11 GB) | 14 min (12 MB/s) | < 1 min (≈ 200 MB/s) |
| VM creation up to first boot (restore, cfw…) | > 15 h (cfw alone 2 h 50) | ≈ 1 h 30 |
| First boot (data migration) | never finished (watchdog) | 13 min (at 3x) |
| Normal boot to unlocked home screen | ≈ 23 min | 220 s |
| Reference VM size | | 20 GB used, 64 GB nominal; 12.7 GB as `tar -S | zstd -3` |
| Runner Docker image, first build | | 23 min; 28.8 GB, then 6.7 GB slimmed (1.8 GB zstd) |

## The 35-scenario Safari suite

| Run | Result | Suite | Notes |
|---|---|---|---|
| vphone, WDA directly (CPX62) | **34/35** | 1 256 s | only `large-dom` fails |
| vphone, Appium XCUITest driver on Linux | 34/35 | ≈ 21 min | same WDA |
| GitHub macos-26 simulator (iPhone 17 Pro Max, iOS 26.2) | 29/35 | 558 s | + boot 107 s, WDA build 278 s, WDA start 83 s |
| vphone in Docker, full job (CPX62, SMP=8) | 33/35 | 1 253 s | job total 27 min 54 s; `home` failed (Safari cold) |
| vphone in Docker, SMP=12 (CPX62) | 34/35 | 1 448 s | slower: WDA ready 525 s vs 420 s, scenarios (without `home`) 1 356 s vs 1 213 s |
| vphone in Docker, **fresh CCX43** (16 dedicated vCPU), slim image + overlay | 32/35 | 1 241 s | scenarios without `home` 1 084 s (≈ 11 % faster than CPX62); `login` lost typed characters, `geolocation` got no prompt (location simulation failed at start-up) |

WDA session creation: ≈ 87 s with Safari cold, ≈ 3–8 s when Safari already runs.
Simulator-only failures: checkboxes, dynamic-loading-2, entry-ad, login, login-bad (no "Next" bar above the
keyboard, which the forms relied on).

## A native app (testapp, 11 steps)

App installed with `ci/install-ipa.js` (vphoned signs it in the guest): 11.7 s.

| Mode | Result | Time |
|---|---|---|
| WebDriverAgent directly, app cold | 11/11 | 61 s (session + launch 4.3 s) |
| WebDriverAgent directly, again | 11/11 | 43 s |
| Appium XCUITest driver on Linux | 11/11 | 47 s (session + terminate + launch 8.1 s) |

Typing a word takes 10–13 s, a tap 3–5 s, reading a label 2–2.5 s (each includes WDA's element lookup).

## Job start-up (inside Docker)

| Phase | Full copy of the VM (first version) | qcow2 overlay (current) |
|---|---|---|
| Prepare the job's VM | 72 – 81 s | **3 s** |
| QEMU start → vphoned answers | ≈ 90 – 120 s | ≈ 90 – 120 s |
| Unlock, testmanagerd, location, config | 6 min with socat calls → **15 s** with the Node client | 15 s |
| WDA launch, relaunch, ready | ≈ 100 s | ≈ 100 s |
| **WDA ready after job start** | 420 s | **361 s** (CPX62), **315 s** (CCX43) |

## A new runner host from nothing (Hetzner, one command)

`ci/provision/new-runner.sh`, image Ubuntu 26.04, store on a volume:

| Step | Time |
|---|---|
| Detach the volume from the previous server | 15 s |
| Create the server (volume attached) | 44 s |
| SSH reachable | 22 s |
| cloud-init: `vhost_vsock`, volume mounted | 0 s after start (≈ 14 s after boot) |
| Docker installed (apt) | 15 s |
| Runner image loaded from the volume (1.8 GB zstd) | 44 s |
| **Host ready to run jobs** | **140 s** |
| Then, in the first job: WDA ready | 315 s |
| Then: the 35 scenarios | 1 241 s |
| **From nothing to the end of the first suite** | **≈ 28 min 20 s** |

Before this work the same host needed ≈ 14 min of `setup.sh`, 23 min of image build and an upload of the
VM (10 min at 21 MB/s from a home connection).

## Vphoned and tooling

- `tools/vphoned.sh` (socat) per call: 30–45 s, because vphoned keeps the connection ≈ 30 s after replying.
  Node client stopping at Content-Length: < 1 s for small calls.
- Laptop (4 threads): `/v1/health` 44 s, screenshot 58–73 s, `apps.launch` 231 s: too slow for UI tests.
- Home-made driver on CPX62 (before the real WDA): native app test 85 s (session 27 s, find 3–15 s, click
  and type < 0.5 s); 7 the-internet scenarios in ≈ 200 s.

## Google Cloud c4d-standard-16 (December 2026)

16 vCPU AMD EPYC 9B45 (Turin), 60 GB, billed per second, Ubuntu 26.04; guest SMP=8 unless stated, GPU shader
caches seeded (`VPHONE_GPU_CACHE`), lavapipe from Mesa 26.0.8 (see pitfalls: 26.2.4 crashes). QEMU builds and
patches named here live outside this repository (vphone-linux's QEMU, local branches).

| Job (inside Docker, `vphone-ci-run.sh` + `wda-up.sh`) | WDA ready after job start |
|---|---|
| Reference VM | 141 – 152 s |
| Slimmed VM (vphoned `trimmed` profile, Reduce Motion/Transparency) | 110 – 117 s |
| Reference VM, GPU caches empty | 144 – 153 s |
| Slimmed VM, GPU caches empty | 117 – 125 s |
| 2 jobs at once (SMP=8 each) | 209 – 216 s |
| 4 jobs at once (SMP=4 each, load 17) | 376 – 461 s; then all 4 lost the WDA connection while Safari started cold |

- **vCPU time at idle** (120 s, slimmed VM): QEMU with ASID-tagged TLB entries kept across address-space
  switches (`vphone-asid-ng`) 419 CPU-s vs 540 without (−15 %, 3–4 runs each); time to vphoned unchanged.
- **Where the CPU goes during a test** (60 s of `login`): vCPU threads ≈ 95 %, lavapipe ≈ 4 %, reims-vgpu and
  metal2vulkan ≈ 1.5 %. Host-side rendering is not where the time goes.
- **`login` with chunked, checked typing** (see pitfalls): 30/30 and `login-bad` 30/30, two VMs at once on the
  same host; median 52 s (66 s before).

### Snapshots with CRIU

The whole QEMU process (TCG and lavapipe keep all state in memory) checkpointed with CRIU once WDA is ready,
then restored. Needs QEMU to release `/dev/vhost-vsock` while the VM is stopped (`VPHONE_VSOCK_DETACH=1`, a
local patch, not in vphone-linux yet).

| Step | Time |
|---|---|
| Boot to WDA ready (once) | 141 – 150 s |
| QMP `stop` + `criu dump` | 8 – 10 s, image ≈ 11 GB (guest RAM included) |
| `criu restore` + QMP `cont` | **2.7 s**, WDA answers at once, vphoned too |
| Same image restored 3 times | the-internet scenarios pass each time |
| Podman: `container checkpoint --export`, then `restore --import` twice in parallel | both copies run with the same vsock CID 3 (one network namespace each, `net.vsock.child_ns_mode=local`); the import unpacks 11 GB per copy: 48 – 61 s |

