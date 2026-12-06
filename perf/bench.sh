#!/bin/bash
# bench.sh NAME: one measured boot of a qcow2 overlay of the reference VM (left untouched):
#   boot -> vphoned answers (time) -> SETTLE s -> CPU split over IDLE s (vCPU / other QEMU threads /
#   GPU task processes = lavapipe) -> guestbench (tools/guestbench/run.py, RUNS runs) -> SIGTERM.
# Env: REF (reference VM dir, default ~/vphone-ref/vm), SMP (4), MEM (5G), QEMU (binary),
#      CACHE (a HOME for QEMU, whose .cache holds all three shader caches: reims-vgpu's pipeline
#      records and translated shaders under $HOME/.cache, Mesa's under $XDG_CACHE_HOME; default:
#      a fresh empty dir = cold caches),
#      SETTLE (180), IDLE (120), RUNS (3), KEEP_VM=1 (keep the overlay, e.g. to keep guest changes),
#      HOOK (command run once vphoned is up, before SETTLE), any run-vphone.sh variable.
# Writes runs/NAME/{bench.log,serial.log,idle.json,guestbench.txt,result.json}.
set -euo pipefail
NAME=${1:?name}
HERE=$(dirname "$(readlink -f "$0")")
VPHONE=${VPHONE:-$HOME/vphone-linux}
export PATH=$VPHONE/qemu/build:$PATH
OUT=$HERE/runs/$NAME
REF=${REF:-$HOME/vphone-ref/vm}
rm -rf "$OUT"; mkdir -p "$OUT/vm"
export CID=${CID:-3} SMP=${SMP:-4} MEM=${MEM:-5G}
export LP_NUM_THREADS=${LP_NUM_THREADS:-$(( SMP > 2 ? SMP - 2 : 1 ))}
export VK_DRIVER_FILES=${VK_DRIVER_FILES:-/usr/share/vulkan/icd.d/lvp_icd.json}
SETTLE=${SETTLE:-180} IDLE=${IDLE:-120} RUNS=${RUNS:-3}
if [ -z "${CACHE:-}" ]; then CACHE=$OUT/cache-cold; fi
mkdir -p "$CACHE/.cache"
CACHE=$(readlink -f "$CACHE")

find "$REF" -maxdepth 1 -type f ! -name Disk.img ! -name Disk.qcow2 ! -name .qemu.pid -exec cp -a {} "$OUT/vm/" \;
[ -d "$REF/SEPStorage" ] && cp -a "$REF/SEPStorage" "$OUT/vm/"
if [ -f "$REF/Disk.qcow2" ]; then base=$REF/Disk.qcow2 fmt=qcow2; else base=$REF/Disk.img fmt=raw; fi
ln -s "$REF/Disk.img" "$OUT/vm/Disk.img"
qemu-img create -q -f qcow2 -F $fmt -b "$base" "$OUT/vm/Disk.qcow2"

t0=$(date +%s)
log() { echo "[$(( $(date +%s) - t0 ))s] $*" | tee -a "$OUT/bench.log"; }
echo "bench $NAME $(date -Is) SMP=$SMP MEM=$MEM LP=$LP_NUM_THREADS QEMU=${QEMU:-default} CACHE=$CACHE load=$(cut -d' ' -f1 /proc/loadavg)" | tee "$OUT/bench.log"
HOME=$CACHE XDG_CACHE_HOME=$CACHE/.cache GFX=1 WINDOW=0 "$VPHONE/run-vphone.sh" "$OUT/vm" -name vphone,debug-threads=on > "$OUT/serial.log" 2>&1 < /dev/null &
qemu=$!
stop() { kill -TERM "$qemu" 2>/dev/null || true; wait "$qemu" 2>/dev/null || true; }
trap stop EXIT

health() {
  python3 -I - "$CID" <<'EOF'
import socket, sys
s = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM); s.settimeout(30)
s.connect((int(sys.argv[1]), 1339))
s.sendall(b"GET /v1/health HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
d = s.recv(4096)
sys.exit(0 if b'"status"' in d else 1)
EOF
}
until health 2>/dev/null; do
  kill -0 "$qemu" 2>/dev/null || { log "QEMU exited"; exit 1; }
  [ $(( $(date +%s) - t0 )) -gt "${VPHONED_UP_TIMEOUT:-2400}" ] && { log "vphoned not up"; exit 1; }
  sleep 5
done
vphoned_s=$(( $(date +%s) - t0 ))
log "vphoned up"
if [ -n "${HOOK:-}" ]; then bash -c "$HOOK" 2>&1 | tee -a "$OUT/bench.log"; log "hook done"; fi
sleep "$SETTLE"
qpid=$(pgrep -o -x qemu-system-aar || echo "$qemu")
log "measuring QEMU pid $qpid (launcher pid $qemu)"
python3 -I "$HERE/cpu-split.py" "$qpid" "$IDLE" | tee "$OUT/idle.json"
log "idle measured"
if [ "$RUNS" -gt 0 ]; then python3 -I "$VPHONE/tools/guestbench/run.py" --cid "$CID" --runs "$RUNS" 2>&1 | tee "$OUT/guestbench.txt" || true; else : > "$OUT/guestbench.txt"; fi
log "guestbench done"
python3 -I - "$OUT" "$vphoned_s" <<'EOF'
import json, sys, re
out, vs = sys.argv[1], int(sys.argv[2])
idle = json.load(open(f"{out}/idle.json"))
gb = open(f"{out}/guestbench.txt").read()
med = re.search(r"^median .*", gb, re.M)
json.dump({"vphoned_up_s": vs, "idle_pct_core": idle["total_pct_core"],
           "idle_vcpu_s": idle["vcpu_cpu_s"], "idle_gpu_children_s": idle["gpu_children_cpu_s"],
           "guestbench_median": med.group(0) if med else None}, open(f"{out}/result.json", "w"))
EOF
stop; trap - EXIT
[ "${KEEP_VM:-0}" = 1 ] || rm -f "$OUT/vm/Disk.qcow2"
log "done"; cat "$OUT/result.json"; echo
