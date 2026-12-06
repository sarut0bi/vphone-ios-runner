#!/bin/bash
# Snapshots of a WDA-ready vphone with CRIU and Podman: one boot, then every job starts from it in seconds.
#
#   vphone-snapshot.sh setup                     host settings (root): CRIU config, vsock namespaces, /dev/vhost-vsock
#   vphone-snapshot.sh create IMAGE              boot a "gold" container to WDA ready, stop the VM, checkpoint it
#                                                into the local image IMAGE (≈ 10 GB, ≈ 2.5 min + the boot)
#   vphone-snapshot.sh run IMAGE NAME CMD...     restore a copy named NAME, run CMD in it (e.g. node /tests/x.mjs),
#                                                remove it; if the restore fails, run the job cold instead
#
# Env (create; run reuses what the checkpoint holds): RUNNER_IMAGE (default vphone-ci), STORE (host dir mounted
# at /data, default /srv/vphone), TESTS (host dir mounted at /tests, default $PWD/tests), JOBS (host dir mounted
# at /jobs for results, default /srv/vphone-jobs), QEMU (a QEMU inside the image with VPHONE_VSOCK_DETACH, e.g.
# a binary under /data), VPHONE_WARMUP (command run once WDA is up, before the checkpoint), SHM (default 12g),
# PODMAN_ARGS (extra `podman run` options, word-split), CI_RUN (vphone-ci-run.sh inside the image, default
# /home/vphone/ci/vphone-ci-run.sh, the vphone-ci image's). Runs podman and criu through sudo.
#
# Every copy has its own PID and network namespace, so all of them keep the snapshot's PIDs, vsock CID 3 and
# WDA port 8100 (needs net.vsock.child_ns_mode=local, Linux >= 7.0). A snapshot only restores on the CPU model
# it was taken on: `run` checks it and runs the job cold on another one.
# A derived reference VM (Disk.qcow2 over another VM's Disk.img) names its backing file by its host path: mount
# the store at that same path too (PODMAN_ARGS="-v /srv/vphone:/srv/vphone:ro -e VPHONE_REF_VM=/srv/vphone/vm").
set -euo pipefail
cmd=${1:?setup | create IMAGE | run IMAGE NAME CMD...}
RUNNER_IMAGE=${RUNNER_IMAGE:-vphone-ci}
STORE=${STORE:-/srv/vphone} TESTS=${TESTS:-$PWD/tests} JOBS=${JOBS:-/srv/vphone-jobs} SHM=${SHM:-12g}
CI_RUN=${CI_RUN:-/home/vphone/ci/vphone-ci-run.sh}
P="sudo podman"
cpu() { grep -m1 '^model name' /proc/cpuinfo | cut -d: -f2- | sed 's/^ *//'; }
now() { date +%s.%N; }
since() { python3 -c "print(round($(now) - $1, 1))"; }
run_args() {  # options shared by the gold container and a cold job
  echo --device /dev/vhost-vsock --shm-size "$SHM" --security-opt seccomp=unconfined \
    -v "$STORE:/data:ro" -v "$TESTS:/tests:ro" -v "$JOBS:/jobs" \
    -e CID=3 -e WDA_PORT=8100 -e VPHONE_WORK=/tmp/vphone-job ${QEMU:+-e QEMU=$QEMU} ${PODMAN_ARGS:-}
}

case $cmd in
setup)
  command -v criu >/dev/null && command -v podman >/dev/null || {
    echo "install criu and podman first (Ubuntu: apt-get install criu podman)" >&2; exit 1; }
  sudo modprobe vhost_vsock && sudo chmod 666 /dev/vhost-vsock
  # Copies of one snapshot share CID 3, each in its own network namespace.
  sudo sysctl -q -w net.vsock.child_ns_mode=local
  # The guest RAM is an unlinked file in /dev/shm (a "ghost" file for CRIU); slirp's TCP connections are
  # closed on restore (a copy is a new container); open files may have moved (link-remap).
  sudo mkdir -p /etc/criu
  for f in default.conf crun.conf runc.conf; do
    printf 'ghost-limit 16G\nlink-remap\ntcp-close\n' | sudo tee /etc/criu/$f >/dev/null
  done
  sudo mkdir -p "$JOBS" && sudo chmod 777 "$JOBS"
  echo "setup done: $(criu --version | head -1), $(podman --version)"
  ;;
create)
  image=${2:?create IMAGE}
  $P rm -f vphone-gold >/dev/null 2>&1 || true
  t=$(now)
  # shellcheck disable=SC2046
  $P run -d --name vphone-gold $(run_args) -e VPHONE_SNAPSHOT=hold ${VPHONE_WARMUP:+-e "VPHONE_WARMUP=$VPHONE_WARMUP"} \
    --entrypoint "$CI_RUN" "$RUNNER_IMAGE" true >/dev/null
  until $P logs vphone-gold 2>&1 | grep -q "snapshot ready"; do
    if [ "$($P inspect -f '{{.State.Running}}' vphone-gold)" != true ]; then
      echo "vphone-snapshot: the gold container stopped before WDA was up:" >&2
      $P logs vphone-gold > "$JOBS/.$image.gold.log" 2>&1; tail -20 "$JOBS/.$image.gold.log" >&2; exit 1
    fi
    sleep 5
  done
  echo "gold: WDA ready and VM stopped after $(since "$t") s"
  $P image rm -f "$image" >/dev/null 2>&1 || true
  t=$(now)
  $P container checkpoint vphone-gold --create-image "$image" --tcp-established --file-locks >/dev/null
  cpu | sudo tee "$JOBS/.$image.cpu" >/dev/null
  $P logs vphone-gold > "$JOBS/.$image.gold.log" 2>&1 || true
  $P rm -f vphone-gold >/dev/null
  echo "snapshot $image: $(since "$t") s, $($P images "$image" --format '{{.Size}}'), CPU $(cpu)"
  ;;
run)
  image=${2:?run IMAGE NAME CMD...}; name=${3:?run IMAGE NAME CMD...}; shift 3
  [ $# -gt 0 ] || { echo "vphone-snapshot: no test command" >&2; exit 2; }
  t=$(now)
  $P rm -f "$name" >/dev/null 2>&1 || true
  mode=snapshot
  if [ "$(cat "$JOBS/.$image.cpu" 2>/dev/null)" != "$(cpu)" ]; then
    echo "vphone-snapshot: $image was taken on another CPU model (or is missing): cold boot" >&2; mode=cold
  elif ! $P container restore --name "$name" --file-locks "$image" >"$JOBS/$name.restore.log" 2>&1; then
    echo "vphone-snapshot: restore failed ($(tail -1 "$JOBS/$name.restore.log")): cold boot" >&2; mode=cold
  fi
  rc=0
  if [ $mode = snapshot ]; then
    echo "[$name] restored in $(since "$t") s"
    $P exec -e VPHONE_SNAPSHOT=resume "$name" "$CI_RUN" "$@" || rc=$?
    if [ $rc = 3 ]; then echo "vphone-snapshot: nothing to resume: cold boot" >&2; mode=cold; fi
    $P rm -f "$name" >/dev/null 2>&1 || true
  fi
  if [ $mode = cold ]; then
    rc=0
    # shellcheck disable=SC2046
    $P run --rm --name "$name" $(run_args) --entrypoint "$CI_RUN" "$RUNNER_IMAGE" "$@" || rc=$?
  fi
  echo "[$name] $mode job: rc=$rc after $(since "$t") s"
  exit $rc
  ;;
*) echo "vphone-snapshot: unknown command $cmd" >&2; exit 2 ;;
esac
