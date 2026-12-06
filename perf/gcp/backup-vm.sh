#!/bin/bash
# Backup of vphone-x86 to the private bucket, streamed through this laptop (the VM's own scope is read-only).
set -uo pipefail
B=${BUCKET:?your private bucket, gs://...}
V="gcloud compute ssh vphone-x86 --zone=europe-west4-a ${PROJECT:+--project=$PROJECT} --command"
up() {  # up REMOTE_CMD GS_URL
  local t=$(date +%s); $V "$1" 2>/dev/null | gcloud storage cp -q - "$2"
  echo "$(date +%H:%M) $2: $(gcloud storage ls -l "$2" | head -1 | awk '{print $1}') bytes in $(( $(date +%s) - t )) s"
}
D=$B/backup/vphone-x86-20261206
# 1. the snapshot, where `ensure` looks for it (SNAPSHOT_STORE=$B/snapshots)
up 'cat /var/tmp/snapstore/vphone-snap-f7e8df8d815c.cpu' $B/snapshots/vphone-snap-f7e8df8d815c.cpu
up 'cat /var/tmp/snapstore/vphone-snap-f7e8df8d815c.tar.zst' $B/snapshots/vphone-snap-f7e8df8d815c.tar.zst
# 2. the Podman images
up 'sudo podman image save --format oci-archive vphone-ci | zstd -q -T8 -3' $B/images/vphone-ci-20261206.oci.tar.zst
up 'sudo podman image save --format oci-archive vphone-rt | zstd -q -T8 -3' $B/images/vphone-rt-20261206.oci.tar.zst
# 3. the home directory (the reference VM vphone-ref/vm is the bucket's ref-vm-20261201.tar.zst, unchanged)
up 'cd ~ && { find . -path ./vphone-ref/vm -prune -o -path ./.cache -prune -o -type f -printf "%10s %TY-%Tm-%Td %p\n" | sort -k3; sudo podman images; sudo podman image inspect vphone-ci --format "vphone-ci {{.Id}}"; } ' $D/MANIFEST.txt
up 'cd ~ && sudo tar -C / -cf - etc/criu etc/modules-load.d 2>/dev/null | zstd -q' $D/etc.tar.zst
up 'cd ~ && tar --exclude=./vphone-ref/vm --exclude=./.cache -cf - . | zstd -q -T8 -3' $D/home.tar.zst
echo "$(date +%H:%M) BACKUP DONE"
