#!/bin/bash
# Snapshots of a WDA-ready vphone with CRIU and Podman: one boot, then every job starts from it in seconds.
#
#   vphone-snapshot.sh setup                     host settings (root): CRIU config, vsock namespaces, /dev/vhost-vsock
#   vphone-snapshot.sh ensure                    print the name of the snapshot that matches this host and setup,
#                                                after fetching it from SNAPSHOT_STORE or creating it (and storing it
#                                                there) when there is none; older local snapshots are removed
#   vphone-snapshot.sh run IMAGE NAME CMD...     restore a copy named NAME, run CMD in it (e.g. node /tests/x.mjs),
#                                                remove it; if the restore fails, run the job cold instead
#   vphone-snapshot.sh create IMAGE              boot a "gold" container to WDA ready, stop the VM, checkpoint it
#                                                into the local image IMAGE (≈ 10 GB, ≈ 2.5 min + the boot)
#   vphone-snapshot.sh push IMAGE | pull IMAGE   copy a snapshot to / from SNAPSHOT_STORE (zstd, ≈ 4 GB)
#   vphone-snapshot.sh key                       the snapshot key of this host and setup (see below)
#
# A typical CI host: `setup` once per boot, `img=$(vphone-snapshot.sh ensure)` before a batch, then
# `vphone-snapshot.sh run "$img" job-N bash -c 'OUT_DIR=/jobs/job-N node /tests/suite.mjs'` per job.
#
# Env: RUNNER_IMAGE (default vphone-ci), STORE (host dir mounted at /data, default /srv/vphone), TESTS (host dir
# mounted at /tests, default $PWD/tests), JOBS (host dir mounted at /jobs for results, default /srv/vphone-jobs),
# QEMU (a QEMU inside the image to use instead of the image's), VPHONE_WARMUP (command run once WDA is up, before
# the checkpoint), SHM (default 12g), PODMAN_ARGS (extra `podman run` options, word-split), CI_RUN
# (vphone-ci-run.sh inside the image, default /home/vphone/ci/vphone-ci-run.sh, the vphone-ci image's),
# SNAPSHOT_STORE (gs://bucket/dir, through gcloud storage, or a directory; it must stay private: a snapshot
# holds the guest's RAM). Runs podman and criu through sudo.
#
# The key is a hash of what a snapshot depends on: the CPU model (a snapshot only restores on the model it was
# taken on), the runner image, the QEMU binary, the reference VM's files (sizes and dates) and the container
# options. When one of them changes, `ensure` makes a new snapshot: that is how snapshots are refreshed.
#
# Every copy has its own PID and network namespace, so all of them keep the snapshot's PIDs, vsock CID 3 and
# WDA port 8100 (needs net.vsock.child_ns_mode=local, Linux >= 7.0). The image's QEMU must have
# VPHONE_VSOCK_DETACH (the vphone-ci image has it, see ci/qemu-patches).
# A derived reference VM (Disk.qcow2 over another VM's Disk.img) names its backing file by its host path: mount
# the store at that same path too (PODMAN_ARGS="-v /srv/vphone:/srv/vphone:ro -e VPHONE_REF_VM=/srv/vphone/vm").
set -euo pipefail
cmd=${1:?setup | ensure | run IMAGE NAME CMD... | create IMAGE | push IMAGE | pull IMAGE | key}
RUNNER_IMAGE=${RUNNER_IMAGE:-vphone-ci}
STORE=${STORE:-/srv/vphone} TESTS=${TESTS:-$PWD/tests} JOBS=${JOBS:-/srv/vphone-jobs} SHM=${SHM:-12g}
CI_RUN=${CI_RUN:-/home/vphone/ci/vphone-ci-run.sh}
P="sudo podman"
cpu() { grep -m1 '^model name' /proc/cpuinfo | cut -d: -f2- | sed 's/^ *//'; }
now() { date +%s.%N; }
since() { python3 -c "print(round($(now) - $1, 1))"; }
log() { echo "vphone-snapshot: $*" >&2; }
run_args() {  # options shared by the gold container and a cold job
  echo --device /dev/vhost-vsock --shm-size "$SHM" --security-opt seccomp=unconfined \
    -v "$STORE:/data:ro" -v "$TESTS:/tests:ro" -v "$JOBS:/jobs" \
    -e CID=3 -e WDA_PORT=8100 -e VPHONE_WORK=/tmp/vphone-job ${QEMU:+-e QEMU=$QEMU} ${PODMAN_ARGS:-}
}

key() {
  # shellcheck disable=SC2046,SC2016
  { cpu
    $P image inspect -f '{{.Id}}' "$RUNNER_IMAGE"
    echo "$(run_args) | ${VPHONE_WARMUP:-}"
    $P run --rm $(run_args) --entrypoint bash "$RUNNER_IMAGE" -c '
      sha256sum "${QEMU:-$VPHONE/qemu/build/qemu-system-aarch64}" | cut -d" " -f1
      r=${VPHONE_REF_VM:-/data/vm}
      ls -lL --time-style=+%s "$r" "${WDA_CONFIG:-$(dirname "$r")/wda.xctestconfiguration}" | grep -v -e "^total" -e "\.qemu\.pid$"'
  } | sha256sum | cut -c1-12
}

# The snapshot store: gs:// through gcloud storage, anything else as a directory.
store_has() { case $1 in gs://*) gcloud storage ls "$1" >/dev/null 2>&1 ;; *) [ -f "$1" ] ;; esac; }
store_put() { case $1 in gs://*) gcloud storage cp -q - "$1" ;; *) mkdir -p "$(dirname "$1")"; cat > "$1" ;; esac; }
store_get() { case $1 in gs://*) gcloud storage cat "$1" ;; *) cat "$1" ;; esac; }

create() {  # create IMAGE
  local image=$1 t
  $P rm -f vphone-gold >/dev/null 2>&1 || true
  t=$(now)
  # shellcheck disable=SC2046
  $P run -d --name vphone-gold $(run_args) -e VPHONE_SNAPSHOT=hold ${VPHONE_WARMUP:+-e "VPHONE_WARMUP=$VPHONE_WARMUP"} \
    --entrypoint "$CI_RUN" "$RUNNER_IMAGE" true >/dev/null
  until $P logs vphone-gold 2>&1 | grep -q "snapshot ready"; do
    if [ "$($P inspect -f '{{.State.Running}}' vphone-gold)" != true ]; then
      $P logs vphone-gold > "$JOBS/.$image.gold.log" 2>&1
      log "the gold container stopped before WDA was up:"; tail -20 "$JOBS/.$image.gold.log" >&2; return 1
    fi
    sleep 5
  done
  log "gold: WDA ready and VM stopped after $(since "$t") s"
  $P image rm -f "$image" >/dev/null 2>&1 || true
  t=$(now)
  $P container checkpoint vphone-gold --create-image "$image" --tcp-established --file-locks >/dev/null
  cpu | sudo tee "$JOBS/.$image.cpu" >/dev/null
  $P logs vphone-gold > "$JOBS/.$image.gold.log" 2>&1 || true
  $P rm -f vphone-gold >/dev/null
  log "snapshot $image: checkpoint $(since "$t") s, $($P images "$image" --format '{{.Size}}'), CPU $(cpu)"
}
push() {  # push IMAGE
  local image=$1 t; t=$(now)
  : "${SNAPSHOT_STORE:?SNAPSHOT_STORE not set}"
  $P image save --format oci-archive "$image" | zstd -q -T0 -3 | store_put "$SNAPSHOT_STORE/$image.tar.zst"
  cpu | store_put "$SNAPSHOT_STORE/$image.cpu"
  log "pushed $image to $SNAPSHOT_STORE in $(since "$t") s"
}
pull() {  # pull IMAGE
  local image=$1 t loaded; t=$(now)
  : "${SNAPSHOT_STORE:?SNAPSHOT_STORE not set}"
  loaded=$(store_get "$SNAPSHOT_STORE/$image.tar.zst" | zstd -q -dc | $P image load 2>&1 | sed -n 's/^Loaded image: *//p' | tail -1)
  [ -n "$loaded" ] || { log "pull of $image failed"; return 1; }
  [ "${loaded#localhost/}" = "$image" ] || $P tag "$loaded" "$image"
  store_get "$SNAPSHOT_STORE/$image.cpu" | sudo tee "$JOBS/.$image.cpu" >/dev/null
  log "pulled $image from $SNAPSHOT_STORE in $(since "$t") s"
}

case $cmd in
setup)
  command -v criu >/dev/null && command -v podman >/dev/null && command -v zstd >/dev/null || {
    echo "install criu, podman and zstd first (Ubuntu: apt-get install criu podman zstd)" >&2; exit 1; }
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
key) key ;;
create) create "${2:?create IMAGE}" ;;
push) push "${2:?push IMAGE}" ;;
pull) pull "${2:?pull IMAGE}" ;;
ensure)
  exec 9> "$JOBS/.ensure.lock"; flock 9          # one creation at a time on this host
  image=vphone-snap-$(key)
  if $P image exists "$image" && [ -f "$JOBS/.$image.cpu" ]; then
    log "$image is here"
  elif [ -n "${SNAPSHOT_STORE:-}" ] && store_has "$SNAPSHOT_STORE/$image.tar.zst" && pull "$image"; then
    :
  else
    log "no snapshot $image: creating it"
    create "$image"
    if [ -n "${SNAPSHOT_STORE:-}" ]; then push "$image"; fi
  fi
  for old in $($P images --format '{{.Repository}}' | sed 's#^localhost/##' | grep '^vphone-snap-' | grep -v -x "$image" || true); do
    $P image rm -f "$old" >/dev/null && log "removed the older snapshot $old"
  done
  echo "$image"
  ;;
run)
  image=${2:?run IMAGE NAME CMD...}; name=${3:?run IMAGE NAME CMD...}; shift 3
  [ $# -gt 0 ] || { log "no test command"; exit 2; }
  t=$(now)
  $P rm -f "$name" >/dev/null 2>&1 || true
  mode=snapshot
  if [ "$(cat "$JOBS/.$image.cpu" 2>/dev/null)" != "$(cpu)" ]; then
    log "$image was taken on another CPU model (or is missing): cold boot"; mode=cold
  elif ! $P container restore --name "$name" --file-locks "$image" >"$JOBS/$name.restore.log" 2>&1; then
    log "restore failed ($(tail -1 "$JOBS/$name.restore.log")): cold boot"; mode=cold
  fi
  rc=0
  if [ $mode = snapshot ]; then
    echo "[$name] restored in $(since "$t") s"
    $P exec -e VPHONE_SNAPSHOT=resume "$name" "$CI_RUN" "$@" || rc=$?
    if [ $rc = 3 ]; then log "nothing to resume: cold boot"; mode=cold; fi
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
*) log "unknown command $cmd"; exit 2 ;;
esac
