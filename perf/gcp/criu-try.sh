#!/bin/bash
# criu-try.sh boot|dump|restore|probe: CRIU feasibility for a whole vphone QEMU (TCG + lavapipe), on a GCP VM
# prepared by vm-setup.sh, with criu installed. vhost-vsock holds kernel state CRIU cannot dump: either run
# without vsock (CID=0), or with a QEMU that has VPHONE_VSOCK_DETACH (QEMU=..., branch vphone-vsock-detach),
# which closes /dev/vhost-vsock while the VM is stopped: dump stops the VM first, restore continues it.
#   boot     derive an overlay of ~/vphone-ref/vm into ~/criu/vm and start QEMU in its own session (setsid),
#            with a QMP socket; waits BOOT_S seconds.
#   dump     criu dump the QEMU tree into ~/criu/img (QEMU is gone afterwards); prints size and time.
#   restore  criu restore -d from ~/criu/img; prints the time.
#   probe    QMP query-status + a screendump to ~/criu/shot-<n>.ppm, and the serial log's tail.
set -euo pipefail
W=$HOME/criu VM=$W/vm IMG=$W/img
VPHONE=$HOME/vphone-linux REF=$HOME/vphone-ref/vm
ICD=${VK_DRIVER_FILES:-$HOME/lvp-local/lvp_local_icd.json}   # Mesa 26.2.4's lavapipe (LLVM 22) crashes
qmp() {  # qmp '{"execute":...}' -> the reply
  python3 -I - "$W/qmp.sock" "$1" <<'EOF'
import json, socket, sys
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); f = s.makefile("rw")
f.readline(); f.write('{"execute":"qmp_capabilities"}\n'); f.flush(); f.readline()
f.write(sys.argv[2] + "\n"); f.flush()
while True:
    line = f.readline()
    if '"return"' in line or '"error"' in line:
        print(line.strip()); break
EOF
}
case ${1:?boot|dump|restore|probe|qstop|qcont} in
boot)
  rm -rf "$W"; mkdir -p "$VM" "$W/home/.cache"
  [ -n "${CACHE:-}" ] && cp -a "$CACHE/.cache/." "$W/home/.cache/"   # warm GPU caches (vphone-perf/cache-w)
  find "$REF" -maxdepth 1 -type f ! -name Disk.img ! -name Disk.qcow2 ! -name .qemu.pid -exec cp -a {} "$VM/" \;
  for d in "$REF"/*/; do cp -a "$d" "$VM/"; done
  ln -s "$REF/Disk.img" "$VM/Disk.img"
  "$VPHONE/qemu/build/qemu-img" create -q -f qcow2 -F raw -b "$REF/Disk.img" "$VM/Disk.qcow2"
  cd "$W"
  HOME=$W/home XDG_CACHE_HOME=$W/home/.cache CID=${CID:-0} VPHONE_VSOCK_DETACH=1 SMP=${SMP:-8} MEM=${MEM:-8G} \
    LP_NUM_THREADS=${LP_NUM_THREADS:-6} GFX=1 WINDOW=0 GFX_ISOLATION=${GFX_ISOLATION:-off} \
    VK_DRIVER_FILES=$ICD \
    setsid "$VPHONE/run-vphone.sh" "$VM" -qmp "unix:$W/qmp.sock,server=on,wait=off" \
      -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:8100-:8100" -device "virtio-net-pci,netdev=n0,romfile=" \
      > "$W/serial.log" 2>&1 < /dev/null &
  echo $! > "$W/qemu.pid"
  sleep "${BOOT_S:-150}"
  kill -0 "$(cat "$W/qemu.pid")" && echo "QEMU up after ${BOOT_S:-150}s, pid $(cat "$W/qemu.pid")"
  ;;
dump)
  rm -rf "$IMG"; mkdir -p "$IMG"
  t=$(date +%s.%N)
  qmp '{"execute":"stop"}'
  ls -la "/proc/$(cat "$W/qemu.pid")/fd" | grep -c vhost-vsock || true
  sudo criu dump -t "$(cat "$W/qemu.pid")" -D "$IMG" -o dump.log -v2 --tcp-established --ext-unix-sk \
    --file-locks --link-remap --ghost-limit 16G
  echo "dump: $(echo "$(date +%s.%N) - $t" | bc) s, $(sudo du -sh "$IMG" | cut -f1)"
  # The overlay as of the dump: QEMU's qcow2 caches were in the dumped memory, the file must match them.
  cp --sparse=always "$VM/Disk.qcow2" "$IMG/Disk.qcow2"
  cp "$W/serial.log" "$IMG/serial.log"   # CRIU checks the size of every file the process has open
  ;;
restore)
  t=$(date +%s.%N)
  cd "$W"
  cp --sparse=always "$IMG/Disk.qcow2" "$VM/Disk.qcow2"   # every restore starts from the dump's disk
  cp "$IMG/serial.log" "$W/serial.log"
  sudo criu restore -D "$IMG" -o restore.log -v2 -d --tcp-established --ext-unix-sk --file-locks --link-remap
  echo "restore: $(echo "$(date +%s.%N) - $t" | bc) s"
  qmp '{"execute":"cont"}'
  echo "running: $(echo "$(date +%s.%N) - $t" | bc) s"
  ;;
qstop) qmp '{"execute":"stop"}' ;;   # for a checkpoint taken by podman (container checkpoint)
qcont) qmp '{"execute":"cont"}' ;;
probe)
  n=$(date +%s)
  qmp '{"execute":"query-status"}'
  qmp "{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"$W/shot-$n.ppm\"}}"
  ls -la "$W/shot-$n.ppm" 2>/dev/null; md5sum "$W/shot-$n.ppm" 2>/dev/null
  wc -l < "$W/serial.log"; tail -3 "$W/serial.log" | cut -c1-200
  ;;
esac
