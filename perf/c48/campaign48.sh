#!/bin/bash
# campaign48.sh (c4d-standard-48): typing control alone at 60 then 30 Hz, then 6 x SMP8 and 9 x SMP5 at 30 Hz
# with the full suite + typing. Slimmed VM, PGO QEMU, wda-up v6, fixed login (perf-2026-12).
cd ~/vphone-perf
export SMP=8 MEM=8G
echo "=== ctl $(date -Is)"
GFX_MODES=430x932@60 ./job48.sh ctl60 90 8100 none
GFX_MODES=430x932@30 ./job48.sh ctl30 91 8100 none
./par48.sh p6x8 6 8
./par48.sh p9x5 9 5
echo "=== c48 done $(date -Is)"
