#!/bin/bash
# derive-vm.sh NEW_DIR SCRIPT: a new VM that is the reference VM plus guest changes.
#   NEW_DIR gets the reference's small files and a qcow2 overlay on its Disk.img; the VM boots
#   (lavapipe, no window), SCRIPT runs once vphoned answers (CID exported; rpc.py helps), then the
#   guest shuts down cleanly (system.shutdown) so the overlay holds a consistent disk.
# Env: REF (~/vphone-ref/vm), SMP (4), MEM (5G), CID (3), CACHE (a HOME whose .cache seeds the GPU caches).
set -euo pipefail
NEW=${1:?new vm dir} SCRIPT=$(readlink -f "${2:?script}")
HERE=$(dirname "$(readlink -f "$0")")
VPHONE=${VPHONE:-$HOME/vphone-linux}
REF=$(readlink -f "${REF:-$HOME/vphone-ref/vm}")
export PATH=$VPHONE/qemu/build:$PATH CID=${CID:-3} SMP=${SMP:-4} MEM=${MEM:-5G}
export LP_NUM_THREADS=${LP_NUM_THREADS:-2} VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json
export RPC="python3 -I $HERE/rpc.py"
[ -e "$NEW" ] && { echo "$NEW exists" >&2; exit 1; }
mkdir -p "$NEW/home/.cache"
NEW=$(readlink -f "$NEW")
[ -n "${CACHE:-}" ] && cp -a "$CACHE/.cache/." "$NEW/home/.cache/"
find "$REF" -maxdepth 1 -type f ! -name Disk.img ! -name Disk.qcow2 ! -name .qemu.pid -exec cp -a {} "$NEW/" \;
ln -s "$REF/Disk.img" "$NEW/Disk.img"
qemu-img create -q -f qcow2 -F raw -b "$REF/Disk.img" "$NEW/Disk.qcow2"
t0=$(date +%s)
log() { echo "[$(( $(date +%s) - t0 ))s] $*"; }
HOME=$NEW/home XDG_CACHE_HOME=$NEW/home/.cache GFX=1 WINDOW=0 "$VPHONE/run-vphone.sh" "$NEW" \
  > "$NEW/derive-serial.log" 2>&1 < /dev/null &
qemu=$!
until $RPC health --timeout 30 >/dev/null 2>&1; do
  kill -0 "$qemu" 2>/dev/null || { log "QEMU exited"; exit 1; }
  [ $(( $(date +%s) - t0 )) -gt 2400 ] && { log "vphoned not up"; kill -TERM "$qemu"; exit 1; }
  sleep 5
done
log "vphoned up"
bash "$SCRIPT"
log "script done; shutting down"
$RPC system.shutdown '{"force":true}' --timeout 60 || true
for _ in $(seq 1 900); do kill -0 "$qemu" 2>/dev/null || break; sleep 1; done
if kill -0 "$qemu" 2>/dev/null; then log "guest did not shut down in 15 min; SIGTERM"; kill -TERM "$qemu"; wait "$qemu" || true; exit 1; fi
log "done: $NEW"
