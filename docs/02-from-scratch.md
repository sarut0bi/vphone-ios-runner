# 2. From scratch

Everything needed to go from nothing to a Linux CI runner that boots an emulated iPhone and runs
WebDriverAgent tests. Times are those we measured on a Hetzner CPX62 (16 shared x86 vCPU, 32 GB).

**Overview**

| Step | Where | Time | Apple software? |
|---|---|---|---|
| 1. Build host | Linux server | 15 min | no |
| 2. Create the iOS VM | Linux server | ≈ 1 h 30 + first boot 15 min | yes (IPSW, downloaded by vphone-linux) |
| 3. Extract the DDI, build WDA | **private** GitHub repo, macOS runner | 10 min | yes |
| 4. Install the DDI in the guest | Linux server | 5 min | yes |
| 5. Install and configure WDA | Linux server + private repo | 10 min | yes |
| 6. Freeze the reference VM | Linux server | 2 min | yes |
| 7. Runner image and store | Linux server | 25 min (first build) | no (image) / yes (store) |
| 8. Run a job | any runner host | ≈ 6 min to WDA + tests | — |
| 9. New runner hosts | Hetzner, one command | 140 s | — |

Keep the store (steps 2–6) private: a private volume or disk. Never in a public artifact, cache or image.

## 0. What you need

- A Linux x86-64 server: **16 vCPU or more, 32 GB RAM, 200 GB disk**, Ubuntu 26.04 (vphone-linux needs
  Ubuntu ≥ 25.04, Debian 13, Fedora 43-44 or Arch). No GPU needed (Mesa's lavapipe is used). No KVM needed.
  Fewer than 8 fast threads is not enough: iOS's first-boot migration watchdog kills a slow guest.
- Root on that server (kernel modules, udev), no Secure Boot or a MOK key to sign `apfs.ko`.
- A **private** GitHub repository with access to macOS runners (`macos-26`, Xcode 26.6 for iOS 26.6).
- On the server: Node.js ≥ 20, Python 3, `rcodesign` (installed by vphone-linux's setup), `zstd`, `jq`.
- `gh` (GitHub CLI) to fetch artifacts, or download them from the web UI.

## 1. Build host

```bash
# As root: a build user with password-less sudo. vphone-linux's setup refuses to build as root
# (the tree would become root-owned), and calls sudo itself in the middle of long steps.
useradd -m -s /bin/bash vphone
echo 'vphone ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/vphone && chmod 440 /etc/sudoers.d/vphone
loginctl enable-linger vphone          # tmux sessions (and QEMU in them) survive logout

# As vphone. Clone straight into its final place: cargo and meson keep absolute paths, a moved
# tree does not rebuild.
su - vphone
git clone https://github.com/YahiaAngelo/vphone-linux ~/vphone-linux
cd ~/vphone-linux && git checkout 5c4e0ec     # the commit used here (2026-11-25)
./setup/setup.sh -y                           # dependencies, sources, build, release: ≈ 12 min on 16 vCPU
tools/check-host.sh                           # "llvmpipe only", "Rust not installed", "libxml2.so.2 missing"
                                              # are false positives on a GPU-less Ubuntu 26.04
```

Host settings checked by `check-host.sh`: `/dev/vhost-vsock` readable by the user (`chmod 666` or udev),
`vm.max_map_count` ≥ 1048576 (default on 26.04).

**/dev/shm.** The guest's RAM is a file in /dev/shm. Two limits apply: the tmpfs size, and on systemd ≥ 258
a **per-user quota** (`usrquota`) that `df` does not show. QEMU gets a silent SIGBUS when either is hit,
often 40 minutes later. Check the real limit before choosing `MEM`:

```bash
fallocate -l 8G /dev/shm/probe && echo "8G fits"; rm -f /dev/shm/probe
```

## 2. Create the iOS VM

```bash
cd ~/vphone-linux
export WINDOW=0 SMP=8 LP_NUM_THREADS=6 \
  VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json \
  VPHONE_FIRST_BOOT_TIMEOUT=7200
# --scale 3, not 1: see below. Run it in tmux; it downloads an 11 GB IPSW from Apple's CDN.
./setup/create-vm.sh --device iPhone17,3 --ios 26.6.2 --scale 3 < /dev/null
```

Steps and times on the CPX62: sanity → bundle → firmware → gpu-driver → prepare → patch → restore → cfw:
≈ 1 h 30. Then `booted`: the first boot runs iOS's data migration (13 min here).

- **Do not create with `--scale 1`.** It patches the boot chain to 1x before the first boot, but the 1x Apple
  logo is only installed after the migration; the migration UI then hangs and the watchdog panics
  (`userspace panic: datamigrator plugin SpringBoard.migrator hang`; the first stackshot says
  `unsupported screen class, no apple logo found`). First boot at 3x, switch to 1x afterwards.
- If the first boot still panics (slow host), kill QEMU and run the same command again: it resumes.

Then switch to 1x (≈ 9× fewer pixels for the software GPU) and relax the app-launch watchdog:

```bash
VM=~/vphone-setup-work/devices/vphone-iPhone17-3-2662     # create-vm.sh prints the VM directory
tools/set-scale.sh "$VM" 1          # patches device tree, LLB and gfx-res, then shuts the guest down
./setup/start-vm.sh --no-window "$(basename "$VM")"       # boot (≈ 4-5 min to the lock screen)
python3 tools/guest-1x-logo.py 3    # if it says "/ stayed read-only", run it again

# From the repository of this project (ci/rpc.js talks to vphoned over vsock, CID 3 by default):
node ci/rpc.js screen.unlock '{"timeout_ms":60000}'
node ci/rpc.js settings.set '{"domain":"com.apple.springboard","key":"FBLaunchWatchdogScale","value":40,"type":"float"}'
node ci/rpc.js services.kickstart '{"label":"com.apple.SpringBoard","kill":true,"force":true}'
node ci/rpc.js screen.unlock '{"timeout_ms":60000}'
```

Without `FBLaunchWatchdogScale`, apps are killed at launch (`scene-create watchdog transgression`) because
the software GPU is slow. create-vm.sh already set Auto-Lock to Never.

## 3. Extract the DDI and build WebDriverAgent (private repository)

Copy [private-workflows/](../private-workflows/)`*.yml` into `.github/workflows/` of a **private** repository,
with `wda/make-xctestconfig.swift`. Then:

```bash
gh workflow run extract-ddi.yml -R you/your-private-repo
gh workflow run build-wda.yml   -R you/your-private-repo
# when both are done:
gh run download <extract-ddi run id> -R you/your-private-repo -n ios-ddi-root -D ddi-in
gh run download <build-wda run id>   -R you/your-private-repo -n WebDriverAgentRunner -D wda-in
```

Use the same Xcode for everything (here 26.6, DDI 022-21771-062). A WDA built with an older Xcode looks for
the service `com.apple.testmanagerd`, which this DDI's testmanagerd no longer offers.

## 4. Install the DDI in the guest

```bash
mkdir ddi-root && tar -xzf ddi-in/ddi-root.tgz -C ddi-root
python3 -I ddi/patch-ddi.py ddi-root ddi-patched ddi-work     # 27 binaries patched and re-signed
node ddi/ddi-install.js ddi-patched                            # copies to /var/jb/Developer, loads testmanagerd
```

`ddi-install.js` ends with `services.status` for `com.apple.dt.testmanagerd`: it must be loaded.
Why the patching: [03-webdriveragent.md](03-webdriveragent.md).

## 5. Install and configure WebDriverAgent

```bash
python3 -I wda/prepare-wda.py wda-in/WebDriverAgentRunner.ipa ddi-patched WDA-vphone.ipa
node wda/install-wda.js WDA-vphone.ipa
# prints bundle_path, e.g. /private/var/containers/Bundle/Application/<UUID>/WebDriverAgentRunner-Runner.app
```

Build the XCTest configuration for that exact path (the private repo's `xctestconfig.yml`):

```bash
gh workflow run xctestconfig.yml -R you/your-private-repo -f app_path='<bundle_path>'
gh run download <run id> -R you/your-private-repo -n xctestconfig -D .
```

The bundle path changes if WDA is reinstalled: rebuild the configuration then.

Start WDA. QEMU must forward the WDA port, so restart the VM with `run-vphone.sh`, which passes extra
arguments to QEMU:

```bash
node ci/rpc.js system.shutdown '{"force":true}'          # wait for QEMU to exit
GFX=1 WINDOW=0 SMP=8 MEM=8G LP_NUM_THREADS=6 VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json \
  ~/vphone-linux/run-vphone.sh "$VM" -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:8100-:8100 \
  > serial.log 2>&1 &
VPHONE=~/vphone-linux WDA_CONFIG=$PWD/wda.xctestconfiguration ci/wda-up.sh
curl -s http://127.0.0.1:8100/status     # "WebDriverAgent is ready to accept commands"
```

`wda-up.sh` unlocks the screen, loads testmanagerd (the guest's `/Library/LaunchDaemons` is read-only, so
it must be loaded at every boot), enables location simulation, uploads the configuration into WDA's data
container, and launches WDA through FrontBoard, relaunching it when the first launch after boot dies.

## 6. Freeze the reference VM

```bash
node ci/rpc.js system.shutdown '{"force":true}'     # clean shutdown; wait for QEMU to exit
mkdir -p /srv/vphone-store
cp -a --sparse=always "$VM" /srv/vphone-store/vm    # 20 GB used (64 GB nominal, sparse)
cp wda.xctestconfiguration /srv/vphone-store/
```

Each job boots a copy-on-write overlay of `store/vm/Disk.img`; the reference is never modified.
**Never boot two VMs on the same Disk.img**: vphone-linux opens disks with `file.locking=off`, and a
second writer corrupts APFS.

## 7. Runner image and store

```bash
docker build -t vphone-ci ci/        # ≈ 25 min the first time; 6.7 GB (1.8 GB compressed)
docker save vphone-ci | zstd -T0 -3 -o /srv/vphone-store/vphone-ci.tar.zst
```

The image contains vphone-linux built from source and Node.js, nothing from Apple. Store layout:

```
store/
  vm/                          reference VM (private)
  wda.xctestconfiguration      (private)
  vphone-ci.tar.zst            runner image, for fresh hosts
```

On Hetzner we keep the store on a **volume** (block storage, ≈ 0.05 €/GB/month), which attaches to a
new server in seconds in the same location.

## 8. Run a job

```bash
mkdir -p job && chmod 777 job tests     # the container's user is uid 1001 (ubuntu:26.04 has uid 1000)
docker run --rm --device /dev/vhost-vsock --shm-size=12g --security-opt seccomp=unconfined \
  -e SMP=8 -e SKIP_EXPECTED=large-dom \
  -v /srv/vphone-store:/data:ro -v "$PWD/tests":/tests -v "$PWD/job":/tmp/vphone-job \
  vphone-ci node /tests/the-internet-wda.mjs
```

- `--device /dev/vhost-vsock`: QEMU's vsock to vphoned.
- `--security-opt seccomp=unconfined`: Docker's default profile refuses `socket(AF_VSOCK)`; a profile that
  only adds address family 40 to the default one works too.
- `--shm-size=12g`: the guest's RAM (MEM defaults to 8G).
- The job writes `job/timings.json` (`copy_vm_s`, `qemu_started_s`, `wda_ready_s`, `tests_done_s`,
  `test_exit`), `job/serial.log`, and `tests/out/results.json` with one screenshot per scenario.
- Any command can replace the suite: it gets `WDA_URL=http://127.0.0.1:8100`.
- `OUT_DIR=/some/dir` sends a suite's results elsewhere than `tests/out/` (one per job when jobs run in parallel).

**Start jobs from a snapshot (≈ 2 min less per job).** One boot to WDA ready is checkpointed with CRIU; every
job then restores a copy in 7–20 s with WDA already up. Needs Podman, CRIU and zstd (`apt-get install podman
criu zstd`), Linux ≥ 7.0, and an image whose QEMU has `VPHONE_VSOCK_DETACH`. The `vphone-ci` image has it:
its QEMU is qemu-vphone's `vphone-asid-ng` with `ci/qemu-patches/`, built with PGO + LTO from
`ci/qemu-pgo-profile.tar.zst`, and it carries the lavapipe that works (Mesa 26.0.8, `VK_DRIVER_FILES`).

```bash
ci/vphone-snapshot.sh setup                       # once per host boot: CRIU config, vsock namespaces
export STORE=/srv/vphone-store TESTS=$PWD/tests JOBS=/srv/vphone-jobs \
  SNAPSHOT_STORE=gs://your-private-bucket/snapshots \
  VPHONE_WARMUP="cd /tmp && node /tests/the-internet-wda.mjs home"
img=$(ci/vphone-snapshot.sh ensure)               # fetch the matching snapshot, or make it (≈ 5 min) and store it
ci/vphone-snapshot.sh run "$img" job-42 bash -c 'OUT_DIR=/jobs/job-42 node /tests/the-internet-wda.mjs'
```

- `ensure` names a snapshot after a key: CPU model, runner image, QEMU binary, the reference VM's files and
  the container options. Change one (a new reference VM, a QEMU update, another host type) and the next
  `ensure` makes and stores a new snapshot; a host of the same type fetches it (≈ 4 GB) instead of booting.
- `SNAPSHOT_STORE` must stay private: a snapshot holds the guest's RAM.
- Every copy runs in its own container (PID and network namespaces), with the snapshot's vsock CID 3 and WDA
  port 8100; `net.vsock.child_ns_mode=local` keeps the copies' CIDs apart.
- `run` falls back to a cold boot when the snapshot is missing, was taken on another CPU model, or does not
  restore; its last line says which (`snapshot job` or `cold job`).

**Your own app.** Build it for a device (unsigned is fine, or a development build), install it, test it:

```bash
node ci/install-ipa.js MyApp.ipa com.example.myapp      # vphoned signs it inside the guest
WDA_URL=http://127.0.0.1:8100 node tests/testapp.mjs      # example: the test app in testapp/
```

With WDA directly, a session with the `bundleId` capability (re)launches the app. With Appium, do not pass
`appium:bundleId` (the driver would check the app over usbmuxd): call `mobile: terminateApp` then
`mobile: launchApp` — `launchApp` alone only brings a running app to the front, in whatever screen it was left.
Apps relying on Apple-provisioned entitlements (push, iCloud, App Groups, Sign in with Apple, Apple Pay),
on App Attest/DeviceCheck, or refusing jailbroken devices (this guest has a patched kernel and `/var/jb`)
will not fully work; App Store builds are FairPlay-encrypted and need the publisher's own build.

**Appium instead of raw WebDriver.** The official XCUITest driver runs on Linux against this WDA:

```bash
npm i -g appium && appium driver install xcuitest && appium &
MODE=appium APPIUM_URL=http://127.0.0.1:4723 node tests/the-internet-wda.mjs
```

The capabilities that make it skip USB (usbmuxd) entirely are in `tests/the-internet-wda.mjs`:
`appium:webDriverAgentUrl`, `appium:noReset`, **no** `appium:bundleId`, an explicit
`appium:platformVersion`, `appium:skipLogCapture`. Open Safari with `mobile: launchApp`.

## 9. New runner hosts (Hetzner)

```bash
# Once: hcloud CLI with a context, an SSH key registered at Hetzner, the store on a volume
# (store at <volume>/vphone/store). Then, for each new host:
DETACH=1 TYPE=cpx62 ci/provision/new-runner.sh vphone-runner-1
# With GitHub Actions registration (token from Settings > Actions > Runners > New, valid 1 h):
RUNNER_URL=https://github.com/you/your-repo RUNNER_TOKEN=... ci/provision/new-runner.sh vphone-runner-1
```

cloud-init installs Docker, loads `vhost_vsock`, mounts the volume, loads the runner image from it and, if
asked, registers a runner labelled `self-hosted,linux,vphone`. Then
[.github/workflows/vphone-wda.yml](../.github/workflows/vphone-wda.yml) runs the suite on it.
Measured: **ready in 140 s** (server creation 44 s, SSH 22 s, Docker 15 s, image load 44 s).
A volume attaches to one server at a time: one store per concurrent host, or a store on each host's disk.

## 10. Compare with a simulator

[.github/workflows/wda-simulator.yml](../.github/workflows/wda-simulator.yml) runs the same suite on a
GitHub macOS runner's simulator. On a Mac:

```bash
git clone --depth 1 https://github.com/appium/WebDriverAgent.git && cd WebDriverAgent
xcodebuild -project WebDriverAgent.xcodeproj -scheme WebDriverAgentRunner \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' test     # wait for "ServerURL here"
# other terminal:
RUN_HOST="my Mac" WDA_URL=http://127.0.0.1:8100 node tests/the-internet-wda.mjs
```
