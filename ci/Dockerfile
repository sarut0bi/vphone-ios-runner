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
# Local QEMU patches (qemu-patches/, applied to the pinned qemu submodule between "sources", which checks
# it out, and "build"): VPHONE_VSOCK_DETACH, which CRIU snapshots need (vphone-snapshot.sh).
COPY --chown=vphone:vphone qemu-patches/ /home/vphone/qemu-patches/
# The build's last step compiles linux-apfs-rw against /lib/modules/$(uname -r)/build, and in a container
# uname -r is the build host's kernel: on a host that does not run Ubuntu's generic kernel (e.g. Google
# Cloud's -gcp kernel) its headers are not there. The image never loads that module (only create-vm.sh does,
# on the host), so point that path at the generic headers the deps phase installed.
RUN k=$(uname -r); [ -e "/lib/modules/$k/build" ] || { \
      h=$(ls -d /usr/src/linux-headers-*-generic | sort -V | tail -1); \
      sudo mkdir -p "/lib/modules/$k" && sudo ln -s "$h" "/lib/modules/$k/build"; }
RUN cd vphone-linux && ./setup/setup.sh sources -y \
 && git -C qemu apply --verbose /home/vphone/qemu-patches/*.patch \
 && ./setup/setup.sh build -y

FROM build AS prune
# qemu-utils: qemu-img, for the per-job copy-on-write overlay over the reference disk (installed
# here so the long build stage above keeps its cache).
USER root
RUN apt-get update && apt-get install -y --no-install-recommends qemu-utils && rm -rf /var/lib/apt/lists/*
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
ENV VPHONE=/home/vphone/vphone-linux
ENTRYPOINT ["/home/vphone/ci/vphone-ci-run.sh"]
