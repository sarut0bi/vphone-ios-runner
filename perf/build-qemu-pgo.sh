#!/bin/bash
# build-qemu-pgo.sh generate|use: a profile-guided (GCC PGO) + LTO build of vphone-linux's QEMU in
# qemu/build-pgo, next to the normal qemu/build (left untouched).
#   generate: configure and build an instrumented QEMU (-Db_pgo=generate). Then run real
#             workloads with QEMU=$VPHONE/qemu/build-pgo/qemu-system-aarch64; the .gcda profiles
#             are written next to the objects when QEMU exits normally (SIGTERM, not SIGKILL).
#   use:      reconfigure the same directory with -Db_pgo=use -Db_lto=true and rebuild.
# The same directory serves both phases: GCC finds each .gcda by its object's path.
# QEMU_SRC: the QEMU tree to build (default $VPHONE/qemu); the build goes to $QEMU_SRC/build-pgo.
# Both phases define VPHONE_TCG_DEBUG_ASSERT_OFF (a tree that has it, e.g. branch vphone-vsock-detach):
# liveness_pass_1's tcg_debug_asserts fail on this fork, and an instrumented build aborts on them.
set -euo pipefail
VPHONE=${VPHONE:-$HOME/vphone-linux}
PHASE=${1:?generate|use}
cd "$VPHONE"
PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v -e '/swiftly/bin$' -e '/swiftly/toolchains/' | paste -sd:)
QEMU_SRC=$(readlink -f "${QEMU_SRC:-$VPHONE/qemu}")
B=$QEMU_SRC/build-pgo
FLAGS="-fprofile-update=atomic -DVPHONE_TCG_DEBUG_ASSERT_OFF"
export PKG_CONFIG_PATH="$PWD/reims-vgpu/target/dist-vulkan/lib/pkgconfig"
case $PHASE in
generate)
  rm -rf "$B"; mkdir -p "$B"
  (cd "$B" && ../configure \
      --target-list=aarch64-softmmu --enable-pvg --enable-lzfse --enable-slirp \
      --enable-libssh --enable-zstd --enable-nettle --enable-gnutls --enable-gtk --enable-sdl \
      --disable-werror --disable-qom-cast-debug -Db_pgo=generate \
      "--extra-cflags=$FLAGS" "--extra-cxxflags=$FLAGS")
  ;;
use)
  [ -n "$(find "$B" -name '*.gcda' -print -quit)" ] || { echo "no .gcda profiles in $B" >&2; exit 1; }
  # The instrumented build updates its counters atomically (-fprofile-update=atomic): the non-atomic
  # default aborted the multi-vCPU QEMU in tcg_gen_code within seconds. -fprofile-correction stays as a guard.
  (cd "$B" && meson configure -Db_pgo=use -Db_lto=true -Dc_args="$FLAGS -fprofile-correction -Wno-missing-profile" -Dcpp_args="$FLAGS")
  ;;
*) echo "generate|use" >&2; exit 2 ;;
esac
rm -f "$B/qemu-system-aarch64"
ninja -C "$B" qemu-system-aarch64
echo "== $PHASE done: $B/qemu-system-aarch64"
