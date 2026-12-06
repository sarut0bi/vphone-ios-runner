#!/bin/bash
# metal-setup.sh STAGE: prepares a c4a-highmem-96-metal (Axion, Neoverse V2, Ubuntu 26.04 arm64) for vphone.
#   tcg     build vphone-linux (pinned commit, QEMU branch vphone-kvm) + lavapipe 26.0.8, fetch the reference VM:
#           ready to boot with ACCEL=tcg (the arm64 TCG baseline)
#   kernel  build Linux 7.2.11 + kvm/linux-aurora-kvm's patch from the running kernel's config, install it,
#           make it the next boot (reboot by hand, with the serial console open)
#   kvm     after the reboot: check the five KVM caps (kvm/kvm-exits-test.c), udmabuf limits, then boot
#           the reference VM with ACCEL=kvm
# Run as the login user (sudo for packages and the kernel). Logs in ~/metal-setup-STAGE.log.
set -euxo pipefail
STAGE=${1:?tcg, kernel or kvm}
BUCKET=${BUCKET:?your private bucket, gs://...}
VPHONE_COMMIT=${VPHONE_COMMIT:-5c4e0ec33c0189ee10d484d965848b3b9d37e39f}   # vphone-linux main, qemu = vphone-kvm
KVER=7.2.11
exec > >(tee -a ~/metal-setup-$STAGE.log) 2>&1
cd ~

case $STAGE in
tcg)
  sudo apt-get update -q
  # docs/SETUP.md's Ubuntu list (VM-creation tools left out), plus what the reference VM needs at run time.
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q git gcc g++ clang lld binutils make cmake \
    ninja-build meson python3 python3-pil python3-setuptools pkg-config rsync unzip curl zstd \
    libglib2.0-dev libpixman-1-dev liblzfse-dev libslirp-dev libssh-dev libzstd-dev nettle-dev \
    libgnutls28-dev libgtk-3-dev libsdl2-dev libbz2-dev libx11-dev libxkbcommon-dev libwayland-dev \
    wayland-protocols libvulkan-dev vulkan-tools socat bc flex bison libelf-dev libssl-dev \
    libllvm21 nodejs python3-venv linux-tools-generic
  command -v cargo || { curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal; }
  . ~/.cargo/env
  # Bucket: the reference VM, the runtime bits and lavapipe 26.0.8 for arm64 (26.2.4 crashes, see docs/05).
  gcloud storage cp "$BUCKET/ref-vm-20261201.tar.zst" "$BUCKET/ref-vm-20261201.sha256" \
    "$BUCKET/arm64/mesa-vulkan-drivers_26.0.8-1ubuntu0.3_arm64.deb" . &
  fetch=$!
  [ -d vphone-linux ] || git clone --recurse-submodules https://github.com/YahiaAngelo/vphone-linux
  (cd vphone-linux && git checkout "$VPHONE_COMMIT" && git submodule update --init --recursive)
  (cd vphone-linux && nice ./build.sh)
  wait $fetch
  mkdir -p lvp-local && dpkg-deb -x mesa-vulkan-drivers_26.0.8-1ubuntu0.3_arm64.deb lvp-deb
  cp lvp-deb/usr/lib/aarch64-linux-gnu/libvulkan_lvp.so lvp-local/
  printf '{"ICD": {"api_version": "1.4.335", "library_path": "%s/lvp-local/libvulkan_lvp.so"}, "file_format_version": "1.0.1"}\n' \
    "$HOME" > lvp-local/lvp_local_icd.json
  VK_DRIVER_FILES=$HOME/lvp-local/lvp_local_icd.json vulkaninfo --summary | grep -i llvmpipe
  sha256sum -c ref-vm-20261201.sha256
  mkdir -p vphone-ref && zstd -dc ref-vm-20261201.tar.zst | tar -C vphone-ref -xSf - && rm ref-vm-20261201.tar.zst
  sudo modprobe vhost_vsock && sudo chmod 666 /dev/vhost-vsock
  sudo mount -o remount,size=400G /dev/shm
  vphone-linux/qemu/build/qemu-system-aarch64 -M help | grep vresearch101
  echo "TCG READY: VK_DRIVER_FILES=\$HOME/lvp-local/lvp_local_icd.json ACCEL=tcg ... run-vphone.sh"
  ;;
kernel)
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q dwarves debhelper-compat libdw-dev kmod cpio
  [ -d linux-$KVER ] || { curl -sfO https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-$KVER.tar.xz && tar xf linux-$KVER.tar.xz; }
  cd linux-$KVER
  patch -p1 -N < ~/vphone-linux/kvm/linux-aurora-kvm/0001-kvm-arm64-userspace-exits-for-apple-guests.patch || true
  cp /boot/config-"$(uname -r)" .config
  # Keep what this host needs (IDPF network, NVMe for Hyperdisk) built in; no module signing keys of Ubuntu's.
  scripts/config --enable KVM --enable IDPF --enable BLK_DEV_NVME \
    --set-str SYSTEM_TRUSTED_KEYS "" --set-str SYSTEM_REVOCATION_KEYS "" \
    --disable DEBUG_INFO_BTF --set-str LOCALVERSION "-vphone-kvm"
  make olddefconfig
  grep -E "^CONFIG_(KVM|IDPF|ARM64_4K_PAGES|BLK_DEV_NVME)=" .config
  make -j"$(nproc)" bindeb-pkg
  sudo dpkg -i ../linux-image-${KVER}-vphone-kvm*_arm64.deb ../linux-headers-${KVER}-vphone-kvm*_arm64.deb
  # Boot it once (grub-reboot): if it does not come up, a plain reset returns to Ubuntu's kernel.
  entry=$(sudo awk -F"'" '/menuentry .*-vphone-kvm/ && !/recovery/ {print $2; exit}' /boot/grub/grub.cfg)
  sudo grub-reboot "Advanced options for Ubuntu>$entry"
  echo "KERNEL READY: open the serial console (gcloud compute connect-to-serial-port), then sudo reboot"
  ;;
kvm)
  uname -r | grep vphone-kvm
  ls -l /dev/kvm && sudo chmod 666 /dev/kvm
  sudo modprobe udmabuf && sudo tee /sys/module/udmabuf/parameters/list_limit <<< 65536 && \
    sudo tee /sys/module/udmabuf/parameters/size_limit_mb <<< 2048 && sudo chmod 666 /dev/udmabuf
  cd ~/linux-$KVER && make headers_install INSTALL_HDR_PATH=$HOME/kvm-hdr
  cd ~/vphone-linux/kvm && cc -O2 -I"$HOME/kvm-hdr/include" -o ~/kvm-exits-test kvm-exits-test.c && ~/kvm-exits-test
  sudo modprobe vhost_vsock && sudo chmod 666 /dev/vhost-vsock
  sudo mount -o remount,size=400G /dev/shm
  echo "KVM READY: VK_DRIVER_FILES=\$HOME/lvp-local/lvp_local_icd.json ACCEL=kvm SMP=8 MEM=8G GFX=1 WINDOW=0 VSOCK=vhost CID=3 vphone-linux/run-vphone.sh <vm copy>"
  ;;
esac
