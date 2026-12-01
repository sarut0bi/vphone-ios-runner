# 5. Pitfalls and workarounds

Grouped by layer. Each one cost at least one failed run.

## Host and vphone-linux

| Pitfall | Symptom | Workaround |
|---|---|---|
| Ubuntu 24.04 too old | `libtatsu`, `libimobiledevice-glue`, `libimobiledevice` 1.4 missing; `linux-create` does not build | Ubuntu ≥ 25.04 (we used 26.04) |
| `setup.sh` run as root | stops at vphone-cli: "run this as your user, not root" | a user with `NOPASSWD` sudo |
| Compiled tree moved | reims-vgpu's xtask `cd`s to the old absolute path | clone in place; or `git clean -xdff` everywhere and rebuild |
| sudo prompts inside create-vm.sh | the script stops after 15 min of download when nobody types the password (5 min timeout) | `NOPASSWD`, or run it in a real terminal |
| Two create-vm.sh at once | two `curl -C -` appending to the same `.ipsw.part`: corrupt IPSW | one at a time; `unzip -tq` the IPSW |
| Secure Boot | `insmod apfs.ko`: "Loading of unsigned module is rejected" | enrol a MOK key and `kmodsign` the module (again after each kernel update), or disable Secure Boot |
| `/dev/shm` too small | QEMU "Bus error", no OOM trace | `--shm-size` in Docker, or remount /dev/shm bigger |
| **systemd ≥ 258 per-user quota on /dev/shm** | QEMU disappears silently 36-64 min after boot (`rc=135`, SIGBUS); `df` shows plenty of space | test with `fallocate -l $MEM`; `MEM` below the quota, or raise it (`usrquota_block_hardlimit`), or run in Docker (no PAM quota) |
| QEMU in a tmux session | killed ("signal 1 from systemd") when the session closes | `loginctl enable-linger`, keep the session open |
| Host with 4 threads | first-boot migration watchdog panic (`SpringBoard.migrator hang`) | ≥ 8 fast threads; we used 16 |
| **`--scale 1` at creation** | first boot panics: "unsupported screen class, no apple logo found" | create at 3x, `tools/set-scale.sh VM 1` after the first boot |
| `guest-1x-logo.py` | "/ stayed read-only" | run it again |
| Software GPU (lavapipe) is slow | apps killed: `scene-create watchdog transgression` | `settings.set com.apple.springboard FBLaunchWatchdogScale=40` + kickstart SpringBoard |
| Intel iGPU with ANV | `reims-vgpu: fatal: the Vulkan device was lost` after ~44 min | lavapipe (`VK_DRIVER_FILES=.../lvp_icd.json`) |
| `screen.unlock` default timeout (10 s) | "the Lock Screen did not dismiss in time" on a slow guest | `{"timeout_ms":60000}` |
| `pkill -f pattern` inside `ssh '...'` | kills the ssh command itself (the pattern is in its own command line) | `pkill -x qemu-system-aar`, or a pid file |
| Same Disk.img booted twice | APFS corruption (`file.locking=off`) | one disk (or overlay) per VM |

## vphoned

| Pitfall | Symptom | Workaround |
|---|---|---|
| Keep-alive | each `tools/vphoned.sh` call takes 30-45 s: vphoned closes ~30 s after replying, socat waits | a client that stops at Content-Length (`ci/vphoned.js`, `ci/rpc.js`): WDA set-up went from 6 min to 15 s |
| Large replies | answers above 8-16 KB lost on a busy guest | `files.read` with `offset`/`limit` |
| `logs.syslog` | "seconds must be 0.1–60" | several calls of ≤ 60 s |
| `/v1/health` | `health_check_timed_out` while RPCs work | do not treat it as down; use a real RPC as liveness |
| vphoned deaf on ~1 boot in 15-20 (upstream known issue) | no answer at all | detect and reboot the VM |
| `script.eval` loading XCTestCore | the script process gets signal 9 | build the XCTest configuration on macOS |

## WebDriverAgent

See [03-webdriveragent.md](03-webdriveragent.md) for the full recipe. In short: same Xcode for DDI and WDA;
plug-in id `…xctrunner.tests`; DDI frameworks inside the app; `get-task-allow`; XCTest configuration
without IDE; `XCTestManagerVariant=DDI`; keep the `FBSSystemService` object alive across `sleep(6)`;
relaunch once after boot; forward the port with `hostfwd`.

## Docker

| Pitfall | Symptom | Workaround |
|---|---|---|
| Default seccomp profile | `socket(AF_VSOCK)`: EPERM (QEMU itself works, it uses /dev/vhost-vsock) | `--security-opt seccomp=unconfined`, or a profile adding family 40 |
| rustup's cargo not on PATH in `RUN` | `cargo: not found` during the build | `ENV PATH=/home/vphone/.cargo/bin:$PATH` |
| ubuntu:26.04 already has uid 1000 (`ubuntu`) | the container user is 1001: "Permission denied" on bind mounts | `chmod 777` the job and test directories, or match uids |
| Build toolchains in the image | 28.8 GB image | multi-stage, prune Swift/Rust/build trees, flatten: 6.7 GB |
| Adding a package to the first `apt-get` line | invalidates the 23-minute build cache | add it in a later stage |
| Copying the 20 GB VM per job | 81 s | qcow2 overlay on the read-only reference: 3 s |

## Safari with XCUITest (simulator too)

| Pitfall | Workaround |
|---|---|
| The address bar is a `TextField`: typing into "the first text field" sends a Google search | scope fields: `**/XCUIElementTypeWebView/**/XCUIElementTypeTextField` |
| Tapping a field zooms Safari and the element goes stale | type without tapping (WDA focuses it); find the element again on retry |
| Keyboard open: tapping the submit button only closes the keyboard | "Next" above the keyboard, then `/wda/keys` ending with `\n` |
| Checkbox state read on the element found before the click | find it again after the click |
| `<select>` | an `Other` element whose `value` is the selected option |
| `<input type=range>` | a `Slider`, value 0 to 5 here; drag it |
| Basic auth in the URL | ignored: Safari shows its `SFDialogView` |
| Geolocation prompt | vphoned `location.services {"enabled":true}` + `location.set` |
| Key "A" | registered as SHIFT on that page; type another letter |
| Very large DOM (`large-dom`) | not exposed to accessibility by WebKit: fails everywhere |
| Safari cold start | session creation 87 s instead of 3 s; first page load can exceed 120 s: warm Safari up before the suite |
| Alert buttons | "Close" on iOS 26 for an `alert()` |

## Native apps

| Pitfall | Workaround |
|---|---|
| Appium `mobile: launchApp` on a running app | it only activates it, on the screen it was left on: `mobile: terminateApp` first |
| `appium:bundleId` capability on a vphone | the driver queries installation_proxy over usbmuxd and fails: launch with `mobile: launchApp` instead |
| Entitlements needing an Apple provisioning profile | lost when vphoned re-signs the app: those features fail |
| Jailbreak detection, App Attest, DeviceCheck | the guest looks jailbroken (patched kernel, `/var/jb`): expect refusals |
| App Store apps | FairPlay-encrypted: use the publisher's unencrypted build |

## Provisioning (Hetzner)

| Pitfall | Workaround |
|---|---|
| SSH key not ticked at creation | root password by e-mail: always pass `--ssh-key` |
| Shared-core limit per account | a second shared-vCPU server is refused while another exists (even powered off): use a dedicated type, delete the old one, or ask Hetzner for a higher limit |
| Volume attaches to one server at a time | detach first (`DETACH=1`); shut the old server down cleanly so the volume is unmounted |
| `hcloud volume describe -o format='{{.Server.Name}}'` | the field is a server id: read it from `-o json` |
