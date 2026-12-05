#!/bin/bash
# Runs one test job on a fresh copy of the reference vphone VM:
#   copy the VM -> boot iOS headless with WDA's port forwarded -> bring WebDriverAgent up -> run the command.
#
#   vphone-ci-run.sh <test command...>          (e.g. node /tests/the-internet-wda.mjs)
#
# Env: VPHONE_REF_VM (reference VM dir, default /data/vm), VPHONE_WORK (default /tmp/vphone-job),
#      CID (vsock CID, unique per host, default 3), SMP (default 8), MEM (default 8G),
#      WDA_PORT (host port for WDA, default 8100), VPHONE_QEMU_ARGS (extra QEMU options, word-split), WDA_CONFIG (default <dir of VPHONE_REF_VM>/wda.xctestconfiguration).
# Writes $VPHONE_WORK/serial.log and $VPHONE_WORK/timings.json.
set -euo pipefail
VPHONE=${VPHONE:-$HOME/vphone-linux}
REF=${VPHONE_REF_VM:-/data/vm}
WORK=${VPHONE_WORK:-/tmp/vphone-job}
export CID=${CID:-3}
SMP=${SMP:-8}
MEM=${MEM:-8G}
WDA_PORT=${WDA_PORT:-8100}
export WDA_CONFIG=${WDA_CONFIG:-$(dirname "$REF")/wda.xctestconfiguration}
HERE=$(dirname "$(readlink -f "$0")")
t0=$(date +%s)
declare -A T
mark() { T[$1]=$(( $(date +%s) - t0 )); echo "[${T[$1]}s] $1"; }

mkdir -p "$WORK"
# /dev/shm holds the guest's RAM; a per-user quota (systemd >= 258) or a small --shm-size kills QEMU
# with SIGBUS much later, without a message. Check that the whole RAM fits now.
probe="/dev/shm/vphone-probe-$$"
if ! fallocate -l "$MEM" "$probe" 2>/dev/null; then
  echo "vphone-ci-run: /dev/shm cannot hold $MEM (docker run --shm-size=12g, or a systemd user quota)" >&2
  exit 2
fi
unlink "$probe"

# The job's VM: the small files copied, Disk.img (64 GB nominal, 20 GB used) left in place and read
# through a copy-on-write overlay (run-vphone.sh boots Disk.qcow2 when the VM dir has one), so the
# reference stays untouched and nothing big is copied. VPHONE_COPY=1 copies the whole VM instead.
# VPHONE_REF_CACHE=<local dir>: copy the reference there once (e.g. from a network volume to local
# NVMe) and overlay that copy in later jobs.
if [ -n "${VPHONE_REF_CACHE:-}" ]; then
  if [ ! -f "$VPHONE_REF_CACHE/.complete" ]; then
    mkdir -p "$VPHONE_REF_CACHE"
    cp -a --sparse=always "$REF/." "$VPHONE_REF_CACHE/"
    touch "$VPHONE_REF_CACHE/.complete"
  fi
  REF=$VPHONE_REF_CACHE
fi
if [ "${VPHONE_COPY:-0}" = 1 ] || ! command -v qemu-img >/dev/null; then
  cp -a --sparse=always "$REF" "$WORK/vm"
else
  mkdir -p "$WORK/vm"
  find "$REF" -maxdepth 1 -type f ! -name Disk.img ! -name Disk.qcow2 ! -name .qemu.pid \
    -exec cp -a {} "$WORK/vm/" \;
  ln -s "$REF/Disk.img" "$WORK/vm/Disk.img"
  # A reference that is itself an overlay (Disk.qcow2 over Disk.img, e.g. a VM derived from another
  # with guest changes) must be the backing file: Disk.img alone is the older disk, and booting it
  # with the reference's newer SEPStorage makes the SEP panic (sks).
  if [ -f "$REF/Disk.qcow2" ]; then
    qemu-img create -q -f qcow2 -F qcow2 -b "$REF/Disk.qcow2" "$WORK/vm/Disk.qcow2"
  else
    qemu-img create -q -f qcow2 -F raw -b "$REF/Disk.img" "$WORK/vm/Disk.qcow2"
  fi
fi
mark copy_vm

# GPU shader caches: reims-vgpu keeps its translated shaders and pipeline records under
# $HOME/.cache, Mesa (lavapipe) its compiled shaders under $XDG_CACHE_HOME. A fresh container
# starts with none and compiles every iOS shader again on the CPU, beside the emulated vCPUs.
# VPHONE_GPU_CACHE (default <dir of VPHONE_REF_VM>/gpu-cache, when it exists) seeds them: a copy
# of a .cache directory from an earlier boot of the same VM with the same image.
GPU_CACHE=${VPHONE_GPU_CACHE:-$(dirname "$REF")/gpu-cache}
QEMU_HOME=$WORK/home
mkdir -p "$QEMU_HOME/.cache"
if [ -d "$GPU_CACHE" ]; then
  cp -a "$GPU_CACHE/." "$QEMU_HOME/.cache/"
  echo "GPU caches seeded from $GPU_CACHE ($(du -sh "$QEMU_HOME/.cache" | cut -f1))"
fi
mark seed_caches

HOME=$QEMU_HOME XDG_CACHE_HOME=$QEMU_HOME/.cache \
GFX=1 WINDOW=0 SMP=$SMP MEM=$MEM LP_NUM_THREADS=$(( SMP > 2 ? SMP - 2 : 1 )) \
  VK_DRIVER_FILES=${VK_DRIVER_FILES:-/usr/share/vulkan/icd.d/lvp_icd.json} \
  "$VPHONE/run-vphone.sh" "$WORK/vm" \
  -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:${WDA_PORT}-:8100" ${VPHONE_QEMU_ARGS:-} \
  > "$WORK/serial.log" 2>&1 < /dev/null &
qemu=$!
stop() { kill "$qemu" 2>/dev/null || true; wait "$qemu" 2>/dev/null || true; }
trap stop EXIT
mark qemu_started

VPHONE=$VPHONE QEMU_PID=$qemu WDA_PORT=$WDA_PORT "$HERE/wda-up.sh"
mark wda_ready

status=0
WDA_URL="http://127.0.0.1:${WDA_PORT}" "$@" || status=$?
mark tests_done

{
  echo "{"
  first=1
  for k in copy_vm seed_caches qemu_started wda_ready tests_done; do
    [ $first = 1 ] || echo ","
    first=0
    printf '  "%s_s": %s' "$k" "${T[$k]:-null}"
  done
  printf ',\n  "test_exit": %s\n}\n' "$status"
} > "$WORK/timings.json"
cat "$WORK/timings.json"
exit $status
