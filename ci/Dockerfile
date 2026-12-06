# vphone-linux runner image: QEMU, reims-vgpu and the vphone tools built from source, plus Node.js
# for the tests. It holds no Apple software: the reference VM (with the developer disk image and
# WebDriverAgent installed in it) is mounted at run time from private storage.
#
#   docker build -t vphone-ci .
#   docker run --rm --device /dev/vhost-vsock --shm-size=12g --security-opt seccomp=unconfined \
#     -v /path/to/store:/data:ro -v $PWD/tests:/tests \
#     vphone-ci node /tests/the-internet-wda.mjs
#
# Three stages: "build" compiles everything (about 22 GB: Swift and Rust toolchains, build trees),
# "prune" deletes what only the build needs, and the final stage copies the pruned tree into a single
# layer, so the published image is far smaller (QEMU links reims-vgpu statically).
FROM ubuntu:26.04 AS build

ARG VPHONE_LINUX_REPO=https://github.com/YahiaAngelo/vphone-linux
ARG VPHONE_LINUX_REF=5c4e0ec
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends sudo git ca-certificates curl python3 nodejs socat zstd \
 && rm -rf /var/lib/apt/lists/*

# setup.sh refuses to build as root (the build tree would become root-owned): a user with sudo.
RUN useradd -m -s /bin/bash vphone \
 && echo 'vphone ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/vphone && chmod 440 /etc/sudoers.d/vphone
USER vphone
WORKDIR /home/vphone

# Clone straight into place: a compiled tree must not be moved (cargo and meson keep absolute paths).
RUN git clone "$VPHONE_LINUX_REPO" vphone-linux && git -C vphone-linux checkout "$VPHONE_LINUX_REF"
RUN cd vphone-linux && ./setup/setup.sh deps -y
# rustup (installed by the deps phase) puts cargo in ~/.cargo/bin, which a non-login RUN shell does not have.
ENV PATH=/home/vphone/.cargo/bin:$PATH
# QEMU: the measured fast build, not the submodule's pinned vphone-kvm. Between "sources" (which checks the
# submodule out) and "build": check out qemu-patches/BASE (qemu-vphone's vphone-asid-ng, ASID-tagged TLB
# entries on by default) and apply qemu-patches/ (VPHONE_VSOCK_DETACH for CRIU snapshots, the tcg_debug_assert
# switch PGO needs, and inert diagnostics, kept so the source matches the profile). After "build", QEMU is
# rebuilt with PGO + LTO from qemu-pgo-profile.tar.zst (made with vphone-ios-runner's perf/build-qemu-pgo.sh on a
# boot, GCC 15.2): ≈ 30 % faster scenarios than the plain build (docs/04). The profile only holds QEMU's own
# counters; remake it when the patches or BASE change. Functions in headers included by absolute path report
# "source locations ... have changed" (the profile was made in another directory): GCC still uses their counts,
# so that warning stays a warning; a changed control flow or counter count (a stale profile) fails the build.
COPY --chown=vphone:vphone qemu-patches/ /home/vphone/qemu-patches/
COPY --chown=vphone:vphone qemu-pgo-profile.tar.zst /home/vphone/
# The build's last step compiles linux-apfs-rw against /lib/modules/$(uname -r)/build, and in a container
# uname -r is the build host's kernel: on a host that does not run Ubuntu's generic kernel (e.g. Google
# Cloud's -gcp kernel) its headers are not there. The image never loads that module (only create-vm.sh does,
# on the host), so point that path at the generic headers the deps phase installed.
RUN k=$(uname -r); [ -e "/lib/modules/$k/build" ] || { \
      h=$(ls -d /usr/src/linux-headers-*-generic | sort -V | tail -1); \
      sudo mkdir -p "/lib/modules/$k" && sudo ln -s "$h" "/lib/modules/$k/build"; }
RUN cd vphone-linux && ./setup/setup.sh sources -y \
 && base=$(cat /home/vphone/qemu-patches/BASE) \
 && { git -C qemu cat-file -e "$base^{commit}" 2>/dev/null || git -C qemu fetch -q origin "$base"; } \
 && git -C qemu checkout -q "$base" \
 && git -C qemu apply --verbose /home/vphone/qemu-patches/*.patch \
 && ./setup/setup.sh build -y
RUN cd vphone-linux/qemu/build \
 && F="-fprofile-update=atomic -DVPHONE_TCG_DEBUG_ASSERT_OFF" \
 && meson configure -Db_pgo=use -Db_lto=true \
      -Dc_args="$F -fprofile-correction -Wno-missing-profile -Wno-error=coverage-mismatch" -Dcpp_args="$F" \
 && zstd -dc /home/vphone/qemu-pgo-profile.tar.zst | tar -xf - \
 && { ninja qemu-system-aarch64 > /tmp/pgo-build.log 2>&1 || { tail -40 /tmp/pgo-build.log; exit 1; }; } \
 && ! grep -E "control flow checksum|number of counters|version mismatch" /tmp/pgo-build.log \
 && ./qemu-system-aarch64 -M help | grep -q vresearch101

FROM build AS prune
# qemu-utils: qemu-img, for the per-job copy-on-write overlay over the reference disk (installed
# here so the long build stage above keeps its cache).
USER root
RUN apt-get update && apt-get install -y --no-install-recommends qemu-utils libllvm21 && rm -rf /var/lib/apt/lists/*
# lavapipe from Mesa 26.0.8 (LLVM 21): Ubuntu 26.04's current Mesa (26.2.4, LLVM 22) crashes QEMU right after
# the unlock (llvmpipe segfault, docs/05). Pinned by hash, beside the distribution's, and the default below.
ARG MESA_LVP_DEB=https://launchpad.net/ubuntu/+archive/primary/+files/mesa-vulkan-drivers_26.0.8-1ubuntu0.3_amd64.deb
ARG MESA_LVP_SHA256=27db5fa34d50d208b58cc94317b573065329740bb98d0e12b7947b06a9d02a4e
RUN curl -fsSLo /tmp/mesa.deb "$MESA_LVP_DEB" \
 && echo "$MESA_LVP_SHA256  /tmp/mesa.deb" | sha256sum -c - \
 && mkdir -p /opt/lvp-26.0.8 \
 && dpkg-deb --fsys-tarfile /tmp/mesa.deb | tar -xOf - ./usr/lib/x86_64-linux-gnu/libvulkan_lvp.so > /opt/lvp-26.0.8/libvulkan_lvp.so \
 && printf '{"ICD": {"api_version": "1.4.335", "library_path": "/opt/lvp-26.0.8/libvulkan_lvp.so"}, "file_format_version": "1.0.1"}\n' \
      > /opt/lvp-26.0.8/lvp_icd.json \
 && rm /tmp/mesa.deb \
 && ! ldd /opt/lvp-26.0.8/libvulkan_lvp.so | grep "not found"
USER vphone
# Only the build needs these: the Swift toolchain (linux-create), Rust, the reims-vgpu build tree
# (QEMU links it statically), metal2vulkan's validation data, and the object files.
RUN cd /home/vphone \
 && rm -rf .local/share/swiftly .rustup .cargo/registry .cargo/git .cache \
      vphone-linux/reims-vgpu/target/release vphone-linux/reims-vgpu/target/debug \
      vphone-linux/reims-vgpu/target/dist-localized \
      vphone-linux/metal2vulkan/crates/metal2vulkan-validation \
      vphone-linux/linux-create/.build \
 && find vphone-linux -name '*.o' -delete \
 && find vphone-linux -name '*.a' -delete

FROM scratch
COPY --from=prune / /
ENV DEBIAN_FRONTEND=noninteractive PATH=/home/vphone/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
USER vphone
WORKDIR /home/vphone
COPY --chown=vphone:vphone vphone-ci-run.sh wda-up.sh vphoned.js /home/vphone/ci/
RUN chmod +x /home/vphone/ci/*.sh
ENV VPHONE=/home/vphone/vphone-linux VK_DRIVER_FILES=/opt/lvp-26.0.8/lvp_icd.json
ENTRYPOINT ["/home/vphone/ci/vphone-ci-run.sh"]
