#!/bin/bash
# par48.sh TAG N SMP [SCENARIOS]: N job48.sh at once (CID 100+i, port 8300+i); batch time and throughput.
cd "$(dirname "$(readlink -f "$0")")"
tag=$1 n=$2; export SMP=$3 MEM=8G LP_NUM_THREADS=$(( $3 > 2 ? $3 - 2 : 1 ))
echo "=== $tag: $n jobs, SMP=$SMP, GFX_MODES=${GFX_MODES:-430x932@30} $(date -Is)"
t0=$(date +%s)
for i in $(seq 1 "$n"); do ./job48.sh "$tag-$i" $((100 + i)) $((8300 + i)) "${4:-}" & sleep 2; done
wait
w=$(( $(date +%s) - t0 ))
echo "--- $tag: batch ${w} s, $(python3 -c "print(round($n*3600/$w,1))") jobs/h, load $(cut -d' ' -f1-3 /proc/loadavg)"
