#!/bin/bash
# tbjob.sh NAME [env...]: one local job (boot -> WDA ready -> `true`) with this branch's QEMU, the
# counter at VR_CNTFRQ (from the caller's env).
S=$(dirname "$(readlink -f "$0")"); name=$1
out=$S/runs/$name; rm -rf "$out"; mkdir -p "$out"
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json QEMU=$HOME/vphone-linux/qemu/build/qemu-system-aarch64
export SMP=${SMP:-4} MEM=${MEM:-6G} CID=${CID:-41} WDA_PORT=${WDA_PORT:-8141}
t0=$(date +%s)
VPHONE_REF_VM=$HOME/vphone-ref/vm-trim VPHONE_WORK=$out/work WDA_CONFIG=$HOME/vphone-ref/wda.xctestconfiguration \
  timeout ${JOB_TIMEOUT:-2400} $HOME/vphone-ios-runner/ci/vphone-ci-run.sh true > "$out/ci.log" 2>&1
echo "rc=$? wall=$(( $(date +%s) - t0 ))s" | tee -a "$out/ci.log"
rm -rf "$out/work/vm"
