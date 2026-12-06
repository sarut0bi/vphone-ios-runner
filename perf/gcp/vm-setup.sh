#!/bin/bash
# vm-setup.sh: run once (as the login user, with sudo) on a fresh Ubuntu 26.04 x86 GCP VM.
# Installs the runtime libraries, fetches the vphone runtime bundle and the reference VM from the
# private bucket, and prepares vsock and /dev/shm. Leaves ~/vphone-linux, ~/vphone-perf,
# ~/vphone-ios-runner/ci and ~/vphone-ref/{vm,wda.xctestconfiguration} as on the dev PC.
set -euxo pipefail
BUCKET=${BUCKET:?your private bucket, gs://...}
cd ~
gcloud storage cp "$BUCKET/vphone-runtime.tar.zst" "$BUCKET/ref-vm-20261201.tar.zst" "$BUCKET/ref-vm-20261201.sha256" . &
fetch=$!
sudo apt-get update -q
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q zstd
wait $fetch
zstd -dc vphone-runtime.tar.zst | tar -xf -
grep -v -E '^(libc6|libgcc-s1)$' packages.txt | xargs sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q
mkdir -p vphone-ios-runner && mv vphone-ios-runner-ci vphone-ios-runner/ci
echo "010def57688d6d497f24914d5225474a8dca560627f5de412fcfa54f3f0be3d6  ref-vm-20261201.tar.zst" | sha256sum -c -
mkdir -p vphone-ref && zstd -dc ref-vm-20261201.tar.zst | tar -C vphone-ref -xSf -
rm -f ref-vm-20261201.tar.zst
sudo modprobe vhost_vsock
sudo chmod 666 /dev/vhost-vsock
sudo mount -o remount,size=40G /dev/shm
ldd vphone-linux/qemu/build/qemu-system-aarch64 | grep 'not found' && exit 1
vphone-linux/qemu/build/qemu-system-aarch64 -M help | grep -q vresearch101
echo "SETUP OK: $(nproc) vCPU, $(free -g | awk '/Mem/{print $2}') GB"
