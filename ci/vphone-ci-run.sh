#!/bin/bash
# Runs one test job on a fresh copy of the reference vphone VM:
#   copy the VM -> boot iOS headless with WDA's port forwarded -> bring WebDriverAgent up -> run the command.
#
#   vphone-ci-run.sh <test command...>          (e.g. node /tests/the-internet-wda.mjs)
#
# Env: VPHONE_REF_VM (reference VM dir, default /data/vm), VPHONE_WORK (default /tmp/vphone-job),
#      CID (vsock CID, unique per host, default 3), SMP (default 8), MEM (default 8G),
#      WDA_PORT (host port for WDA, default 8100), WDA_CONFIG (default <dir of VPHONE_REF_VM>/wda.xctestconfiguration).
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
  qemu-img create -q -f qcow2 -F raw -b "$REF/Disk.img" "$WORK/vm/Disk.qcow2"
fi
mark copy_vm

GFX=1 WINDOW=0 SMP=$SMP MEM=$MEM LP_NUM_THREADS=$(( SMP > 2 ? SMP - 2 : 1 )) \
  VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json \
  "$VPHONE/run-vphone.sh" "$WORK/vm" \
  -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:${WDA_PORT}-:8100" \
  > "$WORK/serial.log" 2>&1 < /dev/null &
qemu=$!
stop() { kill "$qemu" 2>/dev/null || true; wait "$qemu" 2>/dev/null || true; }
trap stop EXIT
mark qemu_started

VPHONE=$VPHONE "$HERE/wda-up.sh"
mark wda_ready

status=0
WDA_URL="http://127.0.0.1:${WDA_PORT}" "$@" || status=$?
mark tests_done

{
  echo "{"
  first=1
  for k in copy_vm qemu_started wda_ready tests_done; do
    [ $first = 1 ] || echo ","
    first=0
    printf '  "%s_s": %s' "$k" "${T[$k]:-null}"
  done
  printf ',\n  "test_exit": %s\n}\n' "$status"
} > "$WORK/timings.json"
cat "$WORK/timings.json"
exit $status
