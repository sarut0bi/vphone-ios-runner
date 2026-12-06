#!/bin/bash
# Startup script for a throwaway C4A VM: prints what the vphone KVM backend needs to the serial
# console (read with `gcloud compute instances get-serial-port-output`), between PROBE markers.
{
  echo "PROBE-BEGIN"
  echo "== uname"; uname -a
  echo "== cpu"; grep -m1 -E 'CPU part|CPU implementer' /proc/cpuinfo; lscpu | grep -E 'Model name|Vendor|^CPU\(s\)'
  echo "== features"; grep -m1 Features /proc/cpuinfo
  echo "== pac"; for f in paca pacg; do grep -qw $f /proc/cpuinfo && echo "$f yes" || echo "$f no"; done
  echo "== kvm"; ls -l /dev/kvm 2>&1; dmesg | grep -i -E 'kvm|hyp|virtualization' | head -20
  echo "== boot EL"; dmesg | grep -i -E 'EL2|EL1|CPU features' | head -10
  echo "== page sizes"; getconf PAGESIZE
  echo "PROBE-END"
} > /dev/ttyAMA0 2>&1
