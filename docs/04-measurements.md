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

| Job (`vphone-ci-run.sh` + `wda-up.sh` on the host, no Docker) | WDA ready after job start |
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
- **WDA typing speed vs exact input** (20 characters, 8 tries each, c4d-standard-48, 1 to 6 VMs at once; the
  same with 30 or 60 Hz display and at every load): 60 keys/s 1/8 exact (≈ 14 of 20 characters typed),
  30 keys/s 7/8, 15 and 10 keys/s 8/8. Typing 20 characters takes 2–5 s at any of these speeds (fixed costs
  dominate), hence 15 keys/s as the default.
- **`login` with chunked, checked typing** (see pitfalls): 30/30 and `login-bad` 30/30, two VMs at once on the
  same host; median 52 s (66 s before).

### Full job with the 35-scenario suite

One job at a time, guest SMP=8, the suite as it was before the `login` fix (`login` then failed about 1 time in 6
on both VMs, slimmed or not).

| VM / QEMU | WDA ready | Suite | Job total | Passed |
|---|---|---|---|---|
| Reference VM | 149 s | 822 s | 16 min 12 s | 34/35 (`large-dom`) |
| Slimmed VM | 113 s | 792 s | 15 min 06 s | 33/35 (+ `login`) |
| Slimmed VM, QEMU `vphone-asid-ng` (2 runs) | 113 s | 774 – 776 s | 14 min 50 s | 33/35 (+ `login`) |

The suite is ~85 % of the job and mostly waiting (page loads, the cold Safari start in `home`, timeouts):
the slimmed VM and asid-ng take 3 – 6 % off it. Same suite inside Docker on Hetzner (2026-12-01): 27 min 54 s.

### Jobs in parallel on one c4d-standard-16

Slimmed VM, full suite, all jobs started together; throughput = jobs × 3600 / batch time.

| Jobs × guest SMP | Batch time | Throughput | WDA ready | Failures beyond `large-dom`/`login` |
|---|---|---|---|---|
| 1 × 8 | ≈ 900 s | 4.0 jobs/h | 113 s | — |
| 2 × 8 | 1 300 s | 5.5 jobs/h | 210 s / 385 s | — |
| 3 × 5 | 1 594 s | 6.8 jobs/h | 285 – 296 s | `home` (cold Safari over its 120 s) in 2 of 3 |
| 4 × 4 | — | 0 | 376 – 461 s | all 4: WDA closed the connection while `POST /session` started Safari |

About 5 – 8 host vCPU per job; the suite's waiting is why 2 jobs on 16 vCPU still gain. Cost per job at
on-demand price (≈ 0.78 $/h for c4d-standard-16): 0.12 – 0.14 $, whatever the machine size.

### Guest display refresh (`GFX_MODES`), slimmed VM, 8 scenarios

`GFX_MODES=430x932@<Hz>` (run-vphone.sh); scenarios home, checkboxes, dropdown, js-alerts, iframe,
infinite-scroll, tables, hovers. QEMU CPU during the scenarios includes lavapipe (in-process).

| Refresh | vCPU at idle (120 s) | WDA ready | 8 scenarios | QEMU CPU during them | Passed |
|---|---|---|---|---|---|
| 60 Hz (2 runs) | 369 / 384 CPU-s | 117 / 111 s | 264 / 271 s | 1 324 / 1 337 CPU-s | 8/8 |
| 30 Hz | **269 (−28 %)** | 115 s | 266 s | 1 377 CPU-s | 8/8 |
| 15 Hz | (one boot hung in APFS mount, 40 min) | 113 s | 276 s | 1 504 CPU-s | 8/8 |

iOS accepts 15 and 30 Hz (screenshots fine). Lower refresh saves CPU only while the screen is still, not during
tests.

### QEMU built with PGO + LTO

Same QEMU tree (asid-ng + tb-recycle + vsock-detach), built normally vs PGO + LTO with a profile of the boot only
(iBoot to launchd). Slimmed VM, 60 Hz, same 8 scenarios, order normal, PGO, normal, PGO.

| | normal (2 runs) | PGO + LTO (2 runs) |
|---|---|---|
| vphoned up | 67 / 61 s | 63 / 63 s |
| vCPU at idle (120 s) | 369 / 349 CPU-s | **213 / 308** (−14 to −41 %) |
| guestbench total | 7.25 / 7.57 s | 6.68 / — |
| WDA ready | 117 / 116 s | failed (WDA relaunch, see pitfalls) / **104 s** |
| 8 scenarios | 256 / 257 s | **243 s** (−5 %; `home` 52 s vs 61 – 64) |

### Host tuning that changed nothing

Slimmed VM, one run each, against 50 – 73 s to vphoned and 473 – 519 CPU-s idle for the untuned runs: vCPU
threads pinned one per physical core (61 s, 490), transparent huge pages for the guest RAM (58 s, 512), guest
SMP 6 (68 s, 530) and 12 (58 s, 538). QEMU's `VPHONE_TB_RECYCLE=1` on top of asid-ng: 442 vs 419 CPU-s idle.

### TLB entries tagged by ASID: what the second half would gain

asid-ng keeps the global TLB entries across address-space switches. The second half would also keep the
per-process ones, tagged by ASID. A diagnostic build (`perf/qemu-patches/on-vphone-asid-ng/0001`, counters
`atag_*`, laptop, slimmed VM) measured what it could restore:

- ~60 % of ASID switches return to one of the last 8 ASIDs, and ~88 % of those with no TLB flush in between;
- the entries that could be restored are ~30–35 % of TLB fills, mostly EL0.

Estimated gain: 2–4 % of vCPU time, far below the 10–25 % first expected; not pursued. QEMU also handles
`TLBI ASIDE1IS` as a full flush on every vCPU (could be narrowed; not measured).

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
| (c4d-standard-16, slimmed VM, PGO QEMU, 30 Hz) Podman: `container checkpoint --create-image` (once, WDA ready after 111 s) | 159 s, a 9.8 GB image |
| Podman: `container restore <image>`, 1 copy | 8.5 s |
| Podman: `container restore <image>`, 2 copies in parallel + QMP `cont` until WDA answers | **36 s** (both); then native test app 11/11 in each (install 7 – 8 s, app 50.4 s) |

**`VPHONE_VSOCK_DETACH` tests** (2026-12-06, `perf/criu/vsock-detach-test.sh`, laptop, slimmed VM):

| Test | First patch | With the fix (patch 0006) |
|---|---|---|
| 20 stop/cont soon after boot | 20/20: no vhost fd while stopped, one while running | same |
| 10 stop/cont with vphoned up, a call after each | 10/10 replies | (same code path) |
| Stop during a 200 MB upload to vphoned | the upload fails at once (2.7 s), a new call after `cont` works | (same) |
| CID taken by another process while stopped | **QEMU runs on without vsock, silently** | QEMU exits: "cannot reopen with guest cid 52 after a stop: Address already in use" |
| `open()` failing while stopped (prlimit) | **same silent failure** | QEMU exits: "… Too many open files" |
| QMP `quit`, SIGTERM while detached | clean exit | clean exit |

**Jobs from a snapshot in the CI** (2026-12-06, c4d-standard-16, `ci/vphone-snapshot.sh` with Podman, slimmed
VM, PGO QEMU with the fix, SMP 8, 30 Hz, light suite of 8 scenarios, Safari warmed up before the checkpoint):

| | Restore | WDA ready | Job | Scenarios |
|---|---|---|---|---|
| Snapshot creation (once) | — | 116 s (boot + warm-up) | + 153 s checkpoint, 9.4 GB image | — |
| 1 job, cold boot (the fallback path) | — | 106 s | 346 s | 8/8 |
| 1 job from the snapshot | 7.2 s | **0 s** | **250 s** | 8/8 |
| 2 jobs at once from the snapshot | 7.3 / 19.2 s | 0 s | 374 s / 366 s (≈ 19 jobs/h) | 8/8, 8/8 |
| 3 jobs at once (24 guest vCPU on 16) | 7.2 / 45.6 / 45.8 s | 0 – 1 s | 656 – 758 s | 7/8 each: `home` (first page load too slow under that load) |

A job from the snapshot saves the whole boot (≈ 100 s here) and the scenarios take as long as after a cold boot.
Parallel restores slow each other (the image is unpacked per copy).

**The whole cycle with the `vphone-ci` image** (2026-12-06, same host; the image's own QEMU: vphone-kvm +
`ci/qemu-patches`, a plain build without PGO or asid-ng):

| Step | Result |
|---|---|
| `podman build` of `vphone-ci` (16 vCPU) | ≈ 25 min, a 4.8 GB image; needs ≈ 45 GB free at its peak |
| `ensure` with no snapshot anywhere: boot + warm-up, checkpoint, store | 304 s (126 s to WDA ready, 155 s checkpoint, 9.3 GB; 23 s to store it, **2.3 GB** with zstd) |
| `ensure` with the snapshot only in the store: fetch and load | 51 s |
| 2 jobs at once from the fetched snapshot | restored in 23 / 40 s, WDA ready at once, **8/8 and 8/8**, 538 / 546 s |

The scenarios took ≈ 510 s here against ≈ 350 s with the PGO + asid-ng QEMU of the runs above: the image's
QEMU was the slower one. The image now builds that QEMU (qemu-vphone's `vphone-asid-ng` + `ci/qemu-patches`,
PGO + LTO from `ci/qemu-pgo-profile.tar.zst`) and carries Mesa 26.0.8's lavapipe; same cycle, the image alone
(no host mount but the store; the slimmed VM backs onto `../vm/Disk.img`):

| | Plain QEMU image | PGO + asid-ng image |
|---|---|---|
| `ensure` from nothing (WDA ready) | 304 s (126 s) | 291 s (111 s) |
| 2 jobs at once from the snapshot | 538 / 546 s, 8/8 and 8/8 | **408 / 415 s**, 8/8 and 8/8 (−24 %) |

The image build reuses the profile from another directory: 14 functions of headers included by absolute path
report "source locations changed" and keep their counts; nothing else differs.


## Google Cloud c4d-standard-48 (December 2026)

48 vCPU AMD EPYC Turin, 182 GB. Slimmed VM, QEMU built with PGO + LTO, `GFX_MODES=430x932@30`, wda-up v6/v7,
guest SMP=8 per job unless stated.

**Typing as a responsiveness probe** (`type-bench.mjs`: 20 characters typed 8 times in one WDA call at a given
`frequency`, read back, no retry; Safari text field):

| Load | 60 keys/s | 30 keys/s | 15 keys/s | 10 keys/s |
|---|---|---|---|---|
| 1 job alone, 60 Hz | 1/8 exact | 7/8 | 8/8 | 8/8 |
| 1 job alone, 30 Hz | 1/8 | 7/8 | 8/8 | 8/8 |
| 3 or 6 jobs typing together | 0/24 · 0/16 | 18/24 · 16/16 | 24/24 · 16/16 | all |
| 6 jobs, the others running the full suite | 0/48 | 5/48 | **48/48** | 48/48 |

The guest drops keys at WDA's default speed even alone; 15 keys/s never dropped one, under any load. 30 Hz
changes nothing. A 20-character call takes 2 – 5 s whatever the speed (fixed costs dominate).

**Jobs in parallel:**

| Jobs × SMP | WDA ready | WDA failures | Outcome |
|---|---|---|---|
| 3 × 8 | 146 – 211 s | 0/3 | — |
| 6 × 8 | 228 – 243 s | 1/6 | — |
| 9 × 8 (72 vCPU on 48) | 620 – 696 s | **5/9** | over the limit |
| 6 × 8, full 35-scenario suite | 233 – 389 s | 0/6 | 3 jobs 34/35 (suite 741 – 788 s, as fast as alone); 3 lost `POST /session` at exactly 300 s (Node fetch's header limit, since fixed by `tests/http.mjs`) |
| 6 × 8, native test app (install + `tests/testapp.mjs`, all 6 running the app together) | 234 – 253 s | 0/6 | **6/6 jobs 11/11**: install 9 – 11 s, app 56.7 – 58.8 s (43 – 47 s alone on 2026-12-01), job 321 – 331 s |

## Google Cloud c4a-highmem-96-metal (Axion, Neoverse V2, bare metal, December 2026)

96 cores, 743 GB, Ubuntu 26.04 arm64, ~5.7 $/h. vphone-linux main (QEMU submodule `vphone-kvm`) built on the
machine in ~10 min; lavapipe from Mesa 26.0.8 arm64 (`perf/gcp/metal-setup.sh`).

**KVM.** The `linux-aurora-kvm` patch applies with no conflict to Linux 7.2.11 and builds (Ubuntu's GCP config +
IDPF); the machine boots it. `kvm-exits-test`: 26/27, the one failure assumes 16 KiB host pages. QEMU needs
`VPHONE_TARGET_PAGE_BITS=12` on a 4 KiB-page host (else `kvm_init` asserts `TARGET_PAGE_SIZE <= host page size`).
iOS boots under KVM to launchd, then panics: `SEP/OS failed to boot at stage 1`. The SEP vCPU sits in sepOS's
halt loop (`wfe; b .`) after a panic at `timer.c:19`. Cause: `CNTFRQ_EL0` is 1 GHz on Axion (24 MHz on
Apple silicon and in the TCG model); under KVM the guest reads the host's counter, which cannot be rescaled.
Not fixed yet.

What assumes 24 MHz (iOS 26.6.2 23G90, read offline from the IPSW; the sepOS payload is neither encrypted
nor compressed, and offsets are into it):

- **sepOS kernel, `timer.c:19`**: `mrs x8, CNTFRQ_EL0; cmp w8, #24000000; b.ne panic` at 0x7cf4–0x7d04,
  an exact match and the image's only `CNTFRQ_EL0` read. It is the panic seen on the metal.
- **sepOS kernel, scheduler tick**: 240 000 ticks (`mov`/`movk` at 0x7930/0x7940, stored at 0x1d7d0), i.e.
  10 ms at 24 MHz and 240 µs at 1 GHz. It is not fatal, but gives 41× as many timer interrupts.
- **sepOS library** (Mach-O at 0x158000, the only one that reads `CNTVCT_EL0`): `us_to_ticks` (×24 at
  0x1a243c), `ticks_to_us` (÷24 at 0x1a2470) and `delay_us` (×24 at 0x1a23b0). At 1 GHz every delay and
  timeout would end 41.7× too soon. There is no other 24 MHz constant: the kernel has no other tick constant
  that is a whole number of milliseconds, and the other ×24 multiplications are structure sizes.
- **AP**: the IPSW's device tree (`DeviceTree.vresearch101ap`, signed) hard-codes `timebase-frequency` and
  the other `*-frequency` properties at 24 MHz on all 32 CPU nodes, so XNU's clock under KVM runs 41.7×
  fast.

The fix is in QEMU, branch `vphone-kvm-timebase` (commit d63a9c895d, local, not pushed; the same change as a patch in
`perf/qemu-patches/on-vphone-kvm/`). It patches at load time, as
`virt_patches.c` already does for SPTM/TXM/XNU, and only when the counter is not 24 MHz:

- **AP**: it sets `timebase-frequency` to the counter's frequency in every copy of the device tree in RAM,
  36 nodes in all, at SPTM's first SPRR/GXF write (before XNU reads it).
- **sepOS kernel**: the check takes the real frequency, and the tick stays 10 ms. Both are patched in TZ0
  at the SEP's first GIC CPU interface write. That comes after AVPSEPBooter has checked the image and just
  before `timer.c:19`.

Under KVM the frequency is the host's `CNTFRQ_EL0`. `VR_CNTFRQ=<Hz>` runs a TCG guest at another
frequency, which tests all this on any PC.

Local tests (TCG, 4 cores, slimmed VM, `VR_CNTFRQ=1000000000`), up to the SEP's verdict:

| sepOS patches | Outcome |
|---|---|
| check + tick + libShared (×24/÷24 made ×1000/÷1000, then saturating) | `SEP Panic: :sks`, `ert/BOOT` |
| SEP at 1 GHz with all patches, AP left at 24 MHz | the same panic |
| check + tick, or the check alone | `SEP/OS is alive` |
| check + tick + only `ticks_to_us` (one instruction) | `SEP Panic: :sks` |
| check + tick + one `nop` written into unreachable padding of libShared | `SEP Panic: :sks` |

**Any change to libShared makes sks panic at boot, even a `nop` in padding.** Something measures the
library: there is no code signature, and its hash is not stored in the image. libShared is therefore left
alone. Its microsecond conversions stay ×24, so its delays and timeouts are 41.7× too short on a 1 GHz
host. `VR_TB_LIB=1` patches it anyway, for research.

With the check and the tick patched (the defaults):

- **Time to `SEP/OS is alive`**: 17 s at 1 GHz, against 14 s at 24 MHz.
- **Scanning guest RAM for the device tree**: the first version scanned all of it and took 54 s, because
  reading a shared-memory guest RAM allocates every page. The scan now reads only resident pages.
- **Full boot**: at 1 GHz it logs the same lines, errors included, as at 24 MHz.
- **This laptop** (2 cores / 4 threads, `MEM=4G`, `VPHONED_UP_TIMEOUT=2400`): neither frequency got vphoned
  up within 40 minutes. Getting to WDA at 1 GHz needs a bigger host, for example a c4d under TCG with
  `VR_CNTFRQ=1000000000`.

**Validated up to WDA and the tests** (2026-12-06, Google Cloud c4d-standard-16, TCG, the fix's QEMU built
on `vphone-kvm`, slimmed VM, `job48.sh` with SMP 6 and 8 GB, one job at 24 MHz and one at 1 GHz started 2 s
apart, cold GPU caches, two rounds):

| | 24 MHz | 1 GHz (`VR_CNTFRQ`) |
|---|---|---|
| sepOS | alive, no panic | alive, no panic (check and tick patched, 38 device-tree nodes) |
| WDA ready | 195 s / 177 s | 187 s / 195 s |
| Light suite (8 scenarios), round 2 | 8/8 | **8/8**, each scenario within the 24 MHz run's spread |
| Typing (8 strings at 10/15/30/60 keys/s) | 8/8 at 10 and 15, 0/8 at 30 and 60 | the same |
| Boot log | 2 `AKS … unwrap_key failed`, 6–7 AppleCredentialManager lines | the same |

(Round 1 ran no scenario in either job: `job48.sh` did not copy `tests/http.mjs`; fixed.) So libShared's
delays, 41.7× too short at 1 GHz, did not show in boot, unlock, WDA, Safari or typing. Under TCG only the
counter's rate changes; KVM itself stays untested past launchd.

Armv8.6 and later fix the counter at 1 GHz, so the same patches should serve every recent Arm server.

**TCG, light suite** (8 scenarios: home, checkboxes, dropdown, js-alerts, iframe, infinite-scroll, tables,
hovers), slimmed VM, SMP=8 per job, jobs started 2 s apart:

| Jobs | WDA ready | 8 scenarios | WDA up | Throughput | Load (96 cores) |
|---|---|---|---|---|---|
| 1 | 163 s | 402 s | 1/1 | 6.4 jobs/h | ~7 |
| 6 | 187 – 199 s | 446 – 514 s | 5/6 | 30.6 jobs/h | ~20 |
| 9 | 194 – 206 s | 461 – 670 s | 8/9 | 36.9 jobs/h | ~28 |
| **12** | 273 – 373 s | 474 – 542 s | **12/12** | **50.4 jobs/h** | ~53 |
| 15 | 616 – 735 s | 474 – 534 s | **9/15** | 43.1 jobs/h | ~62 |

12 jobs per machine is the reasonable maximum in TCG; at 15 WDA start-up collapses. `home` (the cold Safari
start, 120 s limit) fails in most jobs as soon as several run together, with CPU to spare: a test limit, not
a capacity one. One core of Axion emulates ~30 % slower than one of Turin (WDA ready 152 – 163 s vs ~110 s).
