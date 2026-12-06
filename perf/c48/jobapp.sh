#!/bin/bash
# jobapp.sh NAME CID PORT: one CI job on the slimmed VM with the PGO QEMU at GFX_MODES (default 430x932@30):
# install the native test app (VPhoneTestApp.ipa), then tests/testapp.mjs (WDA direct).
# SYNC_N/SYNC_DIR: wait until SYNC_N jobs have WDA ready, so that all of them run the app at the same time.
cd "$(dirname "$(readlink -f "$0")")"
export PATH=$HOME/vphone-linux/qemu/build:$PATH VK_DRIVER_FILES=$HOME/lvp-local/lvp_local_icd.json
export SYNC_DIR SYNC_N
export QEMU=${QEMU:-$HOME/pgo-ab/pgo-lto/qemu-system-aarch64} GFX_MODES=${GFX_MODES:-430x932@30}
name=$1 cid=$2 port=$3
out=$PWD/runs/$name
rm -rf "$out" "$out-cache"; mkdir -p "$out/t"; cp -a $HOME/vphone-perf/cache-ref/.cache "$out-cache"
cp "$HOME/c48/tests/testapp.mjs" "$HOME/c48/tests/http.mjs" "$out/t/"
t0=$(date +%s)
CID=$cid WDA_PORT=$port VPHONE_REF_VM=$HOME/vphone-ref/vm-trim VPHONE_WORK=$out/work VPHONE_GPU_CACHE=$out-cache \
  WDA_CONFIG=$HOME/vphone-ref/wda.xctestconfiguration "$HOME/c48/ci/vphone-ci-run.sh" bash -c '
    cd "$1"
    if [ -n "${SYNC_N:-}" ]; then
      touch "$SYNC_DIR/$(basename "$1")"; end=$((SECONDS + 600))
      while [ "$(ls "$SYNC_DIR" | wc -l)" -lt "$SYNC_N" ] && [ $SECONDS -lt $end ]; do sleep 1; done
      echo "sync: $(ls "$SYNC_DIR" | wc -l)/$SYNC_N ready at $(date +%T)" > sync.txt
    fi
    s=$SECONDS; node "$HOME/c48/ci/install-ipa.js" "$HOME/c48/VPhoneTestApp.ipa" > install.log 2>&1
    echo "install rc=$? install_s=$((SECONDS - s))" >> install.log
    node t/testapp.mjs' _ "$out" > "$out/ci.log" 2>&1
rc=$?
[ -n "${SYNC_N:-}" ] && [ ! -e "$SYNC_DIR/$name" ] && touch "$SYNC_DIR/failed-$name"
rm -rf "$out/work/vm" "$out-cache"
python3 - "$out" "$rc" "$(( $(date +%s) - t0 ))" <<'PY'
import json, sys, os, re, glob
out, rc, wall = sys.argv[1], sys.argv[2], sys.argv[3]
t = {}
try: t = json.load(open(f"{out}/work/timings.json"))
except Exception: pass
app = {}
for f in glob.glob(f"{out}/t/out/testapp-*.json"):
    r = json.load(open(f))
    steps = r.get("steps", [])
    app = {"ok": r.get("ok"), "total_s": round(r.get("total_ms", 0) / 1000, 1),
           "steps": f'{sum(1 for x in steps if x.get("ok"))}/{len(steps)}',
           "failed": [x["name"] for x in steps if not x.get("ok")]}
inst = None
try: inst = re.search(r"install rc=(\d+) install_s=(\d+)", open(f"{out}/install.log").read()).groups()
except Exception: pass
print(json.dumps({"job": os.path.basename(out), "rc": int(rc), "wall_s": int(wall), "wda_ready_s": t.get("wda_ready_s"),
                  "install": inst, "app": app}))
PY
