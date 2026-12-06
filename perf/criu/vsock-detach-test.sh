#!/bin/bash
# vsock-detach-test.sh TEST...: tests of QEMU's VPHONE_VSOCK_DETACH (QMP stop closes /dev/vhost-vsock,
# cont reopens it with the same CID). Each test boots its own QEMU on an overlay of $REF.
#   cycles    20 stop/cont soon after boot: no vhost fd while stopped, one while running; QEMU stays up
#   cidtaken  while stopped another process takes the CID: cont must fail loudly (QEMU exits)
#   openfail  while stopped QEMU may not open more files (prlimit): cont must fail loudly (QEMU exits)
#   quit      QMP quit while detached: clean exit, no assert or crash
#   term      SIGTERM while detached: clean exit
#   live      once vphoned answers: 10 stop/cont, a vphoned health call after each
#   transfer  once vphoned answers: stop in the middle of a 200 MB upload; the upload ends (error or done)
#             and a new call works after cont
# Env: QEMU (the binary under test), REF (default ~/vphone-ref/vm-trim), CID (default 52), MEM, SMP,
# RUNNER (vphone-ios-runner checkout, for ci/vphoned.js). Results in $W/results.txt (W=~/vsock-test).
set -uo pipefail
QEMU=${QEMU:?the QEMU binary to test}
REF=${REF:-$HOME/vphone-ref/vm-trim} CID=${CID:-52} VPHONE=${VPHONE:-$HOME/vphone-linux}
RUNNER=${RUNNER:-$HOME/vphone-ios-runner}
W=${W:-$HOME/vsock-test} RES=${W:-$HOME/vsock-test}/results.txt
export VK_DRIVER_FILES=${VK_DRIVER_FILES:-$HOME/lvp-local/lvp_local_icd.json}
QEMU_IMG=${QEMU_IMG:-$(dirname "$QEMU")/qemu-img}; [ -x "$QEMU_IMG" ] || QEMU_IMG=$VPHONE/qemu/build/qemu-img
mkdir -p "$W"
log() { echo "$*" | tee -a "$RES"; }
qmp() {  # qmp '{"execute":...}' -> the reply ("no QMP" when QEMU is gone)
  timeout 20 python3 -I - "$W/qmp.sock" "$1" <<'EOF' 2>/dev/null || echo "no QMP"
import socket, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); f = s.makefile("rw")
f.readline(); f.write('{"execute":"qmp_capabilities"}\n'); f.flush(); f.readline()
f.write(sys.argv[2] + "\n"); f.flush()
while True:
    line = f.readline()
    if not line: print("closed"); break
    if '"return"' in line or '"error"' in line: print(line.strip()); break
EOF
}
vfds() { ls -l "/proc/$PID/fd" 2>/dev/null | grep -c vhost-vsock; }
alive() { kill -0 "$PID" 2>/dev/null; }
boot() {  # boot SECONDS: QEMU on a fresh overlay, QMP on $W/qmp.sock, its output in $W/serial.log
  rm -rf "$W/vm" "$W/home"; mkdir -p "$W/vm" "$W/home/.cache"
  find "$REF" -maxdepth 1 -type f ! -name Disk.img ! -name Disk.qcow2 ! -name .qemu.pid -exec cp -a {} "$W/vm/" \;
  for d in "$REF"/*/; do cp -a "$d" "$W/vm/"; done
  ln -s "$(readlink -f "$REF/Disk.img")" "$W/vm/Disk.img"
  if [ -f "$REF/Disk.qcow2" ]; then
    "$QEMU_IMG" create -q -f qcow2 -F qcow2 -b "$(readlink -f "$REF/Disk.qcow2")" "$W/vm/Disk.qcow2"
  else
    "$QEMU_IMG" create -q -f qcow2 -F raw -b "$(readlink -f "$REF/Disk.img")" "$W/vm/Disk.qcow2"
  fi
  (cd "$W" && HOME=$W/home XDG_CACHE_HOME=$W/home/.cache QEMU=$QEMU CID=$CID VSOCK=vhost VPHONE_VSOCK_DETACH=1 \
     SMP=${SMP:-4} MEM=${MEM:-4G} GFX=1 WINDOW=0 \
     exec setsid "$VPHONE/run-vphone.sh" "$W/vm" -qmp "unix:$W/qmp.sock,server=on,wait=off" \
     > "$W/serial.log" 2>&1 < /dev/null) &
  PID=
  for _ in $(seq 60); do PID=$(pgrep -n -f "qemu-system-aarch64.*$W/vm" || true); [ -n "$PID" ] && break; sleep 1; done
  sleep "$1"
}
cid_holder() {  # a process owning /dev/vhost-vsock with guest CID $CID, until killed ($HOLDER)
  python3 -I -c '
import fcntl, os, struct, sys, time
fd = os.open("/dev/vhost-vsock", os.O_RDWR)
fcntl.ioctl(fd, 0xAF01)                                               # VHOST_SET_OWNER
try:
    fcntl.ioctl(fd, 0x4008AF60, struct.pack("Q", int(sys.argv[1])))   # VHOST_VSOCK_SET_GUEST_CID
    print("  holder: CID", sys.argv[1], "taken", flush=True)
except OSError as e:
    print("  holder: cannot take CID", sys.argv[1], "-", e, flush=True)
time.sleep(3600)' "$CID" >> "$RES" &
  HOLDER=$!; sleep 1; tail -1 "$RES"
}
end_vm() {
  if alive; then qmp '{"execute":"quit"}' >/dev/null; sleep 3; kill -9 "$PID" 2>/dev/null; fi
  wait 2>/dev/null; rm -rf "$W/vm"
}
errs() {  # QEMU's own messages about vsock, and crashes (not the guest's AssertMacros lines)
  cp "$W/serial.log" "$W/serial-$t.log" 2>/dev/null
  grep -a -E "vhost|vsock|qemu-system|Assertion|Segmentation|Aborted|core dumped" "$W/serial.log" | grep -a -v AssertMacros |
    tail -4 | cut -c1-200 | sed 's/^/    log: /' | tee -a "$RES"; }
health() { CID=$CID VPHONED_TIMEOUT=10 timeout 15 "$VPHONE/tools/vphoned.sh" GET /v1/health 2>/dev/null | grep -q . ; }
wait_vphoned() { for _ in $(seq 360); do health && return 0; alive || return 1; sleep 5; done; return 1; }
health_after_cont() { for _ in $(seq 10); do health && return 0; sleep 2; done; return 1; }

for t in "$@"; do
  log "=== $t $(date -Is) QEMU=$QEMU"
  case $t in
  cycles)
    boot 20; log "  running: vhost fds $(vfds)"; bad=0
    for i in $(seq 20); do
      qmp '{"execute":"stop"}' >/dev/null; s=$(vfds)
      qmp '{"execute":"cont"}' >/dev/null; r=$(vfds)
      { [ "$s" = 0 ] && [ "$r" = 1 ] && alive; } || { bad=$((bad + 1)); log "  cycle $i: fds stopped $s, running $r"; }
    done
    log "  20 cycles, $bad bad; QEMU $(alive && echo up || echo DEAD)"; errs; end_vm ;;
  cidtaken)
    boot 15; qmp '{"execute":"stop"}' >/dev/null; log "  stopped: vhost fds $(vfds)"
    cid_holder
    log "  cont: $(qmp '{"execute":"cont"}')"; sleep 3
    log "  QEMU $(alive && echo "still up: vhost fds $(vfds), $(qmp '{"execute":"query-status"}')" || echo exited)"
    errs; kill "$HOLDER" 2>/dev/null; end_vm ;;
  openfail)
    boot 15; qmp '{"execute":"stop"}' >/dev/null
    n=$(ls "/proc/$PID/fd" | wc -l); prlimit --pid "$PID" --nofile="$n:$n"
    log "  stopped, open files limited to $n"
    log "  cont: $(qmp '{"execute":"cont"}')"; sleep 3
    log "  QEMU $(alive && echo "still up: vhost fds $(vfds), $(qmp '{"execute":"query-status"}')" || echo exited)"
    errs; end_vm ;;
  quit)
    boot 15; qmp '{"execute":"stop"}' >/dev/null; log "  stopped: vhost fds $(vfds)"
    qmp '{"execute":"quit"}' >/dev/null; for _ in $(seq 20); do alive || break; sleep 1; done
    log "  QEMU $(alive && echo "STILL UP" || echo exited)"; errs; end_vm ;;
  term)
    boot 15; qmp '{"execute":"stop"}' >/dev/null; kill -TERM "$PID"
    for _ in $(seq 20); do alive || break; sleep 1; done
    log "  QEMU $(alive && echo "STILL UP" || echo exited)"; errs; end_vm ;;
  live)
    boot 5; wait_vphoned || { log "  vphoned never answered"; errs; end_vm; continue; }
    log "  vphoned up"; bad=0
    for i in $(seq 10); do
      qmp '{"execute":"stop"}' >/dev/null; sleep 2; qmp '{"execute":"cont"}' >/dev/null
      health_after_cont || { bad=$((bad + 1)); log "  cycle $i: no vphoned reply"; }
    done
    log "  10 cycles, $bad without a reply; QEMU $(alive && echo up || echo DEAD)"; errs; end_vm ;;
  transfer)
    boot 5; wait_vphoned || { log "  vphoned never answered"; errs; end_vm; continue; }
    ( cd "$RUNNER/ci" && CID=$CID timeout 300 node -e '
const { VphonedClient } = require("./vphoned.js");
const c = new VphonedClient({ cid: Number(process.env.CID), timeoutMs: 240000 });
const t = Date.now();
c.upload("/var/tmp/vsock-test.bin", require("crypto").randomBytes(200 << 20))
  .then(() => console.log(`upload done in ${Date.now() - t} ms`))
  .catch(e => { console.log(`upload failed after ${Date.now() - t} ms: ${e.message}`); process.exit(1); });
' > "$W/upload.log" 2>&1; echo "rc=$?" >> "$W/upload.log" ) &
    up=$!; sleep 3; qmp '{"execute":"stop"}' >/dev/null; log "  stopped mid-upload"; sleep 5
    qmp '{"execute":"cont"}' >/dev/null; wait $up
    log "  upload: $(tr '\n' ' ' < "$W/upload.log" | cut -c1-200)"
    log "  new call after cont: $(health_after_cont && echo ok || echo FAILED)"; errs; end_vm ;;
  *) log "  unknown test $t" ;;
  esac
done
