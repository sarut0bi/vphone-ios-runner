#!/bin/bash
# catch.sh: on "SEP Panic" in the job's serial log, dump the SEP core's registers and its frame chain
# through QEMU's HMP monitor (SEP = cpu index SMP).
S=$(dirname "$(readlink -f "$0")"); d=$S/runs/$1; mon=$S/mon.sock; sep=${SMP:-4}
until strings $d/work/serial.log 2>/dev/null | grep -a -q "SEP Panic"; do
  grep -q 'rc=' $d/ci.log 2>/dev/null && { echo "job ended without SEP panic"; exit 1; }; sleep 1; done
hmp() { printf '%s\n' "$@" | socat - UNIX-CONNECT:$mon 2>&1 | tr -d '\r' | grep -v "^(qemu)\|QEMU [0-9]"; }
hmp "cpu $sep" "info registers" > $d/sep-regs.txt
fp=$(grep -o "X29=[0-9a-f]*" $d/sep-regs.txt | cut -d= -f2)
echo "fp=$fp" >> $d/sep-regs.txt
for i in $(seq 1 12); do
  [ -z "$fp" ] || [ "$fp" = 0000000000000000 ] && break
  line=$(hmp "cpu $sep" "x /2gx 0x$fp" | grep ":" | head -1)
  echo "frame $i @0x$fp: $line" >> $d/sep-regs.txt
  fp=$(echo "$line" | awk '{print $2}' | sed 's/^0x//')
done
hmp "cpu $sep" "x /16gx \$sp" >> $d/sep-regs.txt
echo caught
