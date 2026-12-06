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
| **Mesa 26.2.4's lavapipe (LLVM 22)**, e.g. on Google Cloud's Ubuntu 26.04 image, and in a `vphone-ci` image built before 2026-12-06 | QEMU dies without a message right after the unlock: `llvmpipe-N: segfault` in `dmesg` | Mesa 26.0.8's `libvulkan_lvp.so` (LLVM 21) through its own ICD file and `VK_DRIVER_FILES`; keep Mesa pinned in the image |
| Job overlay made on `Disk.img` of a reference that is itself an overlay (`Disk.qcow2`, e.g. the slimmed VM) | `SEP Panic: :sks`, vphoned never answers: the older disk boots with the reference's newer `SEPStorage` | back the job's overlay with the reference's `Disk.qcow2` when it has one (`vphone-ci-run.sh` does) |
| A script run outside the campaign that set `VK_DRIVER_FILES` | the image's lavapipe (Mesa 26.2.4) is used again: QEMU segfaults ~2 min after boot | set `VK_DRIVER_FILES` in every entry point, not only in a parent script |
| QEMU built with `--enable-debug-tcg` or PGO-instrumented (`build-qemu-pgo.sh`) | crash on the first translated block: `tcg_debug_assert` in `liveness_pass_1` (`la_dead_pref`, `assert_carry_dead`) is false in the fork since its March 2026 liveness rework. Outside debug builds these asserts become `__builtin_unreachable()`, i.e. undefined behaviour in production too | build with `-DVPHONE_TCG_DEBUG_ASSERT_OFF` (`perf/qemu-patches/on-vphone-asid-ng/0005`); reported upstream: YahiaAngelo/qemu-vphone#10 |
| QEMU binary copied without its tree | `failed to find romfile "efi-virtio.rom"` | ship `qemu-bundle/usr/local/share/qemu` next to it, or `-device virtio-net-pci,romfile=` |
| Two VMs with the same vsock CID | `vhost-vsock: unable to set guest cid: Address already in use`, QEMU exits; a job started 2 s after another one waited 30 min for vphoned | a CID per VM, or one network namespace per VM with `net.vsock.child_ns_mode=local` (Linux 7.0); `wda-up.sh` now stops at once when QEMU is gone (`QEMU_PID`) |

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

| Pitfall | Symptom | Workaround (`wda-up.sh`) |
|---|---|---|
| The first launch after boot often ends quietly | WDA's process appears, then goes, `/status` never answers; a fixed 75 s wait per launch lost that much | poll `/status` every second and `processes.list` (name cut to 16 characters: `WebDriverAgentRu`; FrontBoard reports pid -1 at launch), relaunch as soon as the process has been seen and is gone |
| A launch that stays up without serving | every relaunch returns the same pid | after 90 s up without `/status`: log the end of WDA's stderr/stdout (`files.read`), stop it through FrontBoard (`FBSSystemService terminateApplication…`) and `apps.terminate`, then relaunch (45 s cut a slow first WDA under load) |
| After `apps.terminate`, relaunches start nothing | the launch answers with the killed process's pid, no WDA/XCTest process appears, 3 relaunches lost; FrontBoard's own terminate leaves it holding the old pid too | wait up to 10 s for FrontBoard to report no pid; if it still holds one, restart SpringBoard (`services.kickstart com.apple.SpringBoard`, which hosts FrontBoard), unlock, relaunch (to be confirmed on real runs) |
| WDA's stdout/stderr unreadable | `__StdOutPath`/`__StdErrPath` in `/tmp`: the sandboxed app cannot create them | put them in WDA's data container (`<data_path>/tmp`) |
| vphoned drops the launch call itself | "closed the connection without a reply"; nothing launched | retry the launch after 3 s |
| Slow host (4-thread laptop): the launch script runs past vphoned's limit | "The script did not finish within 40 seconds", every launch fails | `WDA_LAUNCH_SCRIPT_MS` (default 40000; 150000 there) |
| Slow host: every relaunch gets a new pid that is gone within 3 s, nothing written to WDA's stderr (4-thread laptop) | probably FrontBoard's launch watchdog (~15 s to the first frame) | `wda-up.sh` prints the reason from WDA's newest crash report (`logs.crashes`/`logs.crash`) when a launch ends; `WDA_WATCHDOG_SCALE=40` sets `FBLaunchWatchdogScale` and restarts SpringBoard first (vphone-linux TROUBLESHOOTING.md). Tried on the laptop: the first WDA lived 89 s instead of 57, relaunches still vanished and no new crash report was written; the laptop is simply too slow for WDA |
| Slow host: the Lock Screen takes more than 60 s to go | `screen.unlock`: "the Lock Screen did not dismiss in time" | `wda-up.sh` tries the unlock up to 3 times |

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
| Node's `fetch` (undici) gives up when response headers take more than 300 s, whatever `AbortSignal` is passed: 3 of 6 loaded jobs failed opening the Safari session at exactly 300 s (`UND_ERR_HEADERS_TIMEOUT`) | the suites call WDA through `tests/http.mjs` (`node:http`, stops only on the caller's signal; it sets `Content-Length`: WDA refuses a chunked body, "Transfer-Encoding is not supported") |
| The address bar is a `TextField`: typing into "the first text field" sends a Google search | scope fields: `**/XCUIElementTypeWebView/**/XCUIElementTypeTextField` |
| Safari's first page with several VMs per host: `home` failed in most jobs at its 120 s limit (6-15 jobs on a c4a metal, CPU to spare) | `home` waits up to 300 s (`FIRST_PAGE_TIMEOUT_MS`); later pages find Safari warm |
| Keystrokes lost under load (WDA types 60 keys/s): `login` got "Your password is invalid" 1–3 times in 12, and 8 times in 30 when retyping whole fields | type in chunks of 4 (15 keys/s by default; validated 30/30 at 30 keys/s), read the field's length after each chunk (a secure field shows `••••`), backspace and retype only a short chunk: 30/30. Through Appium (which ignores a per-call frequency): `appium:maxTypingFrequency` 15, no key lost at that rate. Known XCTest behaviour on slow targets (Appium's documented workaround is a lower `maxTypingFrequency`), much worse under emulation and load |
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

## Snapshots (CRIU)

| Pitfall | Symptom | Workaround |
|---|---|---|
| vhost-vsock after a host reboot | QEMU exits at once: `failed to open vhost device: Permission denied` | `sudo modprobe vhost_vsock; sudo chmod 666 /dev/vhost-vsock` (or a udev rule) at every host boot |
| vhost-vsock | CRIU cannot dump a process holding `/dev/vhost-vsock` | QEMU patch `VPHONE_VSOCK_DETACH=1`: QMP `stop` closes it, `cont` reopens it with the same CID |
| Files the process has open | restore fails: "File …/serial.log has bad size" | save the overlay disk and the serial log with the image, put them back before each restore |
| Guest RAM in an unlinked `/dev/shm` file | "Can't dump ghost file … increase limit" | `ghost-limit 16G` in `/etc/criu/*.conf` (Podman passes no such option) |
| A failed vsock reopen on `cont` (CID taken meanwhile, no fd left) | first patch: the VM ran on without vsock, the job only saw vphoned time out | patch 0006: QEMU exits with the reason; `vphone-snapshot.sh run` then runs the job cold |
| `podman build` of `ci/Dockerfile` on a host without Ubuntu's generic kernel (Google Cloud's `-gcp`) | the build's last step fails: `/lib/modules/<host kernel>/build: No such file or directory` (linux-apfs-rw builds against the host's kernel, `uname -r` in a container) | the Dockerfile links that path to the generic headers; the image never loads the module |
| `podman build` with < 45 GB free | "no space left on device" while committing the build stage (≈ 22 GB, written twice) | free space first; `podman image prune` after the build gives the 22 GB back |
| A Google Cloud VM's default access scopes | `gcloud storage cp` to the bucket: "Provided scope(s) are not authorized" (read-only storage) | give the CI hosts the storage read-write scope (for `ensure` to store snapshots), or push from elsewhere |
| Derived reference VM inside a container | gold container stops at once: "Could not open backing file …/vm/Disk.img" (the overlay names its backing file by host path) | a relative backing path: `qemu-img rebase -u -F raw -b ../vm/Disk.img Disk.qcow2` (and `ln -sfn ../vm/Disk.img Disk.img`); the slimmed VM in the store has it |
| Test suites write `out/` next to themselves | `ENOENT: mkdir '/tests/out/'` with a read-only `/tests`; parallel jobs would overwrite each other | `OUT_DIR=/jobs/<name>` |
| PGO build after a source change | `-Werror=coverage-mismatch`: "source locations … have changed, the profile data may be out of date" | delete that object's `.gcda` (a cold file) and rebuild |
| Podman `checkpoint` | fails on QEMU's disk locks and slirp's TCP sockets | `--file-locks --tcp-established`; for `restore --import --name` (a new copy), `tcp-close` in the CRIU config (crun has no `--tcp-close`) |

