#!/bin/bash
# job48.sh NAME CID PORT [SCENARIOS|none]: one CI job on the slimmed VM with the PGO QEMU at GFX_MODES
# (default 430x932@30): the-internet suite (all scenarios if empty, none if "none"), then type-bench.mjs.
cd "$(dirname "$(readlink -f "$0")")"
export PATH=$HOME/vphone-linux/qemu/build:$PATH VK_DRIVER_FILES=$HOME/lvp-local/lvp_local_icd.json
export QEMU=${QEMU:-$HOME/pgo-ab/pgo-lto/qemu-system-aarch64} GFX_MODES=${GFX_MODES:-430x932@30} SKIP_EXPECTED=large-dom
name=$1 cid=$2 port=$3 sc=${4:-}
out=$PWD/runs/$name
rm -rf "$out" "$out-cache"; mkdir -p "$out/t"; cp -a cache-ref/.cache "$out-cache"
cp $HOME/c48/tests/the-internet-wda.mjs $HOME/c48/type-bench.mjs "$out/t/"
t0=$(date +%s)
CID=$cid WDA_PORT=$port VPHONE_REF_VM=$HOME/vphone-ref/vm-trim VPHONE_WORK=$out/work VPHONE_GPU_CACHE=$out-cache \
  WDA_CONFIG=$HOME/vphone-ref/wda.xctestconfiguration $HOME/c48/ci/vphone-ci-run.sh bash -c '
    cd "$1"; rc=0
    if [ "$2" != none ]; then node t/the-internet-wda.mjs $2; rc=$?; fi
    node t/type-bench.mjs > typing.txt 2> typing.err; exit $rc' _ "$out" "$sc" > "$out/ci.log" 2>&1
rc=$?
rm -rf "$out/work/vm" "$out-cache"
python3 - "$out" "$rc" "$(( $(date +%s) - t0 ))" <<'PY'
import json, sys, os
out, rc, wall = sys.argv[1], sys.argv[2], sys.argv[3]
t = {}
try: t = json.load(open(f"{out}/work/timings.json"))
except Exception: pass
ok = n = 0; fails = []
try:
    for s in json.load(open(f"{out}/t/out/results.json")).get("scenarios", []):
        n += 1
        if s.get("ok"): ok += 1
        else: fails.append(s.get("id"))
except Exception: pass
typing = []
try: typing = [json.loads(l) for l in open(f"{out}/typing.txt") if l.startswith("{")]
except Exception: pass
wda, done = t.get("wda_ready_s"), t.get("tests_done_s")
print(json.dumps({"job": os.path.basename(out), "rc": int(rc), "wall_s": int(wall), "wda_ready_s": wda,
  "tests_s": done - wda if isinstance(wda, int) and isinstance(done, int) else None,
  "passed": f"{ok}/{n}", "fails": fails,
  "typing": {d["rate"]: f'{d["exact"]} kept {d["kept_mean"]} min {d["kept_min"]}' for d in typing}}))
PY
