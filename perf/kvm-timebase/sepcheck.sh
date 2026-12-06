#!/bin/bash
# sepcheck.sh NAME: start a local job (env passed through), report the SEP outcome, stop the VM.
S=$(dirname "$(readlink -f "$0")"); d=$S/runs/$1
( MEM=5G $S/tbjob.sh "$1" >/dev/null 2>&1 & )
sleep 5; end=$((SECONDS + 1200)); res=timeout
while [ $SECONDS -lt $end ]; do
  l=$(strings $d/work/serial.log 2>/dev/null | grep -a -m1 -o -E "SEP/OS is alive|SEP Panic: :[a-z]+ ?/[-a-z]*|SEP/OS failed[^\n]*")
  [ -n "$l" ] && { res=$l; break; }
  grep -q 'rc=' $d/ci.log 2>/dev/null && { res="job ended: $(tail -2 $d/ci.log | tr '\n' ' ')"; break; }
  sleep 3
done
echo "$1 [VR_TB_SKIP=${VR_TB_SKIP:-} VR_CNTFRQ=${VR_CNTFRQ:-}]: $res after $((SECONDS))s"
grep -a "sepOS patched" $d/ci.log | sed 's/^/  /'
pkill -x qemu-system-aar; sleep 5
