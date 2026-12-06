#!/bin/bash
# run-all.sh STEP...: the measurement campaign on the x86 measurement VM (each step logs to
# logs/STEP.txt and leaves runs/NAME/). Steps, in the intended order:
#   base-cold   reference VM, empty GPU caches (bench.sh)
#   base-warm   reference VM, GPU caches from base-cold (cache-ref)
#   trim-vm     derive ~/vphone-ref/vm-trim (trim.sh: trimmed service profile, Reduce Motion/Transparency)
#   trim-warm   trimmed VM, warm caches
#   ci-base     full CI job to "WDA ready" (vphone-ci-run.sh, test command `true`), reference VM, warm caches
#   ci-trim     the same on the trimmed VM
#   ci-cold, ci-trim-cold   the same with empty GPU caches (as the CI did before the gpu-cache seed)
#   smp-N       trimmed VM, warm caches, SMP=N (LP_NUM_THREADS=N-2)
#   pin         trimmed VM, warm caches, vCPU threads pinned (tools/pin-threads.sh once vphoned is up):
#               one vCPU per physical core (0-7), everything else on their hyper-thread siblings (8-15)
#   thp         trimmed VM, warm caches, transparent huge pages for the guest RAM in /dev/shm (advise)
#   asid-a/b/c  trimmed VM, warm caches, the qemu-asid build: A VPHONE_ASID_NG=0, B default (asid-ng), C + VPHONE_TB_RECYCLE=1
#   ci-asid-a/c full CI job with that build, arms A and C
#   pgo-train   trimmed VM booted with the instrumented QEMU (QEMU=qemu/build-pgo/...), SIGTERM at the end
#   pgo         trimmed VM, warm caches, the PGO+LTO QEMU
set -uo pipefail
cd "$(dirname "$(readlink -f "$0")")"
export PATH=$HOME/vphone-linux/qemu/build:$PATH
export SMP=${SMP:-8} MEM=${MEM:-8G}
# The GCP image's Mesa 26.2.4 (LLVM 22) lavapipe segfaults under iOS; use the dev PC's 26.0.8 (LLVM 21).
[ -f "$HOME/lvp-local/lvp_local_icd.json" ] && export VK_DRIVER_FILES=$HOME/lvp-local/lvp_local_icd.json
mkdir -p logs
fresh_cache() { rm -rf cache-w; cp -a cache-ref cache-w; }
TRIM=$HOME/vphone-ref/vm-trim
ASIDQ=$HOME/vphone-perf/qemu-asid/build/qemu-system-aarch64
for step in "$@"; do
  echo "=== $step $(date -Is)"
  case $step in
    base-cold) ./bench.sh base-cold && { rm -rf cache-ref; cp -a runs/base-cold/cache-cold cache-ref; } ;;
    base-warm) fresh_cache; CACHE=cache-w ./bench.sh base-warm ;;
    trim-vm)   rm -rf "$TRIM"; CACHE=$PWD/cache-ref ./derive-vm.sh "$TRIM" ./trim.sh ;;
    trim-warm) fresh_cache; REF=$TRIM CACHE=cache-w ./bench.sh trim-warm ;;
    ci-base|ci-trim|ci-cold|ci-trim-cold)
      ref=$HOME/vphone-ref/vm; case $step in ci-trim*) ref=$TRIM ;; esac
      out=runs/$step; rm -rf "$out"; mkdir -p "$out"
      rm -rf gpu-cache-ci
      case $step in *cold) mkdir -p gpu-cache-empty; rmdir gpu-cache-empty ;; *) cp -a cache-ref/.cache gpu-cache-ci ;; esac
      VPHONE_REF_VM=$ref VPHONE_WORK=$PWD/$out/work VPHONE_GPU_CACHE=$PWD/gpu-cache-ci \
        WDA_CONFIG=$HOME/vphone-ref/wda.xctestconfiguration VPHONED_UP_TIMEOUT=1800 \
        "$HOME/vphone-ios-runner/ci/vphone-ci-run.sh" true > "$out/ci.log" 2>&1
      cp "$out/work/timings.json" "$out/" 2>/dev/null; rm -rf "$out/work/vm"
      cat "$out/timings.json" 2>/dev/null || tail -5 "$out/ci.log" ;;
    smp-*)     n=${step#smp-}; fresh_cache; SMP=$n LP_NUM_THREADS=$(( n - 2 )) REF=$TRIM CACHE=cache-w ./bench.sh "$step" ;;
    pin)       fresh_cache; VCPU_CORES="0 1 2 3 4 5 6 7" GPU_CPUS=8-15 OTHER_CPUS=8-15 REF=$TRIM CACHE=cache-w \
                 HOOK="$HOME/vphone-linux/tools/pin-threads.sh \$(pgrep -x qemu-system-aar | head -1)" ./bench.sh pin ;;
    thp)       fresh_cache; echo advise | sudo tee /sys/kernel/mm/transparent_hugepage/shmem_enabled
               REF=$TRIM CACHE=cache-w ./bench.sh thp; grep -i AnonHugePages\|ShmemHugePages /proc/meminfo
               echo never | sudo tee /sys/kernel/mm/transparent_hugepage/shmem_enabled ;;
    asid-a|asid-b|asid-c)
      # QEMU with origin/vphone-asid-ng + tb-recycle (peer session jo-f2): A = ASID_NG off, B = default, C = + TB_RECYCLE
      fresh_cache; arm=(); case $step in asid-a) arm=(VPHONE_ASID_NG=0) ;; asid-c) arm=(VPHONE_TB_RECYCLE=1) ;; esac
      env "${arm[@]}" QEMU=$ASIDQ REF=$TRIM CACHE=cache-w ./bench.sh "$step" ;;
    ci-asid-a|ci-asid-b|ci-asid-c)
      out=runs/$step; rm -rf "$out"; mkdir -p "$out"; rm -rf gpu-cache-ci; cp -a cache-ref/.cache gpu-cache-ci
      case $step in ci-asid-a) arm=(VPHONE_ASID_NG=0) ;; ci-asid-b) arm=(VPHONE_ASID_NG=1) ;; *) arm=(VPHONE_TB_RECYCLE=1) ;; esac
      env "${arm[@]}" QEMU=$ASIDQ VPHONE_REF_VM=$TRIM VPHONE_WORK=$PWD/$out/work VPHONE_GPU_CACHE=$PWD/gpu-cache-ci \
        WDA_CONFIG=$HOME/vphone-ref/wda.xctestconfiguration VPHONED_UP_TIMEOUT=1800 \
        "$HOME/vphone-ios-runner/ci/vphone-ci-run.sh" true > "$out/ci.log" 2>&1
      cp "$out/work/timings.json" "$out/" 2>/dev/null; rm -rf "$out/work/vm"; cat "$out/timings.json" 2>/dev/null ;;
    pgo-train) fresh_cache; QEMU=$HOME/vphone-linux/qemu/build-pgo/qemu-system-aarch64 REF=$TRIM CACHE=cache-w RUNS=5 ./bench.sh pgo-train ;;
    pgo)       fresh_cache; QEMU=$HOME/vphone-linux/qemu/build-pgo/qemu-system-aarch64 REF=$TRIM CACHE=cache-w ./bench.sh pgo ;;
    *) echo "unknown step $step"; continue ;;
  esac > "logs/$step.txt" 2>&1
  echo "--- $step: $(cat runs/$step/result.json 2>/dev/null || cat runs/$step/timings.json 2>/dev/null | tr -d '\n' || tail -2 logs/$step.txt)"
done
