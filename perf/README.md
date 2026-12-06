# perf/: tools of the December 2026 performance work

Scripts and QEMU patches behind [docs/04-measurements.md](../docs/04-measurements.md). They were written for
one-off measurements: paths and defaults assume the author's layout (`~/vphone-linux`, `~/vphone-ref`), so read
a script before running it. Nothing here is Apple software; VM images and IPSW contents never go in this
repository.

| Path | What |
|---|---|
| `bench.sh`, `run-all.sh` | one benchmark run (vphoned up, idle CPU, guestbench), and the campaign driver |
| `derive-vm.sh`, `trim.sh` | a derived reference VM, and the slimmed service profile |
| `build-qemu-pgo.sh` | QEMU built with PGO + LTO (`QEMU_SRC` picks the tree) |
| `cpu-split.py`, `rpc.py` | CPU per thread class; vphoned RPC from the shell |
| `gcp/vm-setup.sh`, `gcp/probe-startup.sh` | a Google Cloud c4d host for the runner |
| `gcp/criu-try.sh` | CRIU snapshot and restore of a whole QEMU process |
| `gcp/backup-vm.sh` | backup of a test VM to the private bucket (snapshot, Podman images, home without the reference VM), streamed through the machine running it |
| `gcp/metal-setup.sh` | a c4a-highmem-96-metal host: TCG, then the KVM kernel, then KVM |
| `c48/` | the c4d-48 campaigns: `job48.sh` (one job, the-internet suite + typing), `par48.sh` (N at once), `jobapp.sh`/`parapp.sh` (native test app), `campaign48.sh`, `type-bench.mjs` |
| `criu/vsock-detach-test.sh` | QEMU-level tests of `VPHONE_VSOCK_DETACH`: stop/cont cycles, CID taken or `open()` failing while stopped, quit/SIGTERM while detached, live vphoned calls, stop during an upload |
| `kvm-timebase/` | the 1 GHz counter work: `tbjob.sh` (one local job), `sepcheck.sh` (SEP verdict only), `catch.sh` (SEP registers at a panic), `im4p.py` and `unlzfse.c` (extract the sepOS and device-tree payloads) |
| `qemu-patches/on-vphone-asid-ng/` | on qemu-vphone's `vphone-asid-ng`: ASID-tag diagnostic, live A/B switch, TB recycling, `VPHONE_VSOCK_DETACH` (CRIU) and its exit on a failed reopen, `VPHONE_TCG_DEBUG_ASSERT_OFF` (PGO) |
| `qemu-patches/on-vphone-kvm/` | on qemu-vphone's `vphone-kvm`: run on a host whose counter is not 24 MHz (KVM on Axion) |

The patch series apply with `git am` and rebuild the local branches exactly (`vphone-vsock-detach`,
`vphone-kvm-timebase`).

`gcp/*-setup.sh` need `BUCKET` set to a **private** bucket holding the reference VM: it contains Apple
software and must never be public.
