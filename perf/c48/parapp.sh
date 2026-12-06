#!/bin/bash
# parapp.sh TAG N SMP: N jobapp.sh at once (CID 100+i, port 8300+i), all running the app together.
cd "$(dirname "$(readlink -f "$0")")"
tag=$1 n=$2; export SMP=$3 MEM=8G LP_NUM_THREADS=$(( $3 > 2 ? $3 - 2 : 1 ))
export SYNC_DIR=$PWD/sync-$tag SYNC_N=$n; rm -rf "$SYNC_DIR"; mkdir -p "$SYNC_DIR"
echo "=== $tag: $n app jobs, SMP=$SMP $(date -Is)"
t0=$(date +%s)
for i in $(seq 1 "$n"); do ./jobapp.sh "$tag-$i" $((100 + i)) $((8300 + i)) & sleep 2; done
wait
echo "--- $tag: batch $(( $(date +%s) - t0 )) s, load $(cut -d' ' -f1-3 /proc/loadavg)"
