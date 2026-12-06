#!/usr/bin/env python3
"""cpu-split.py QEMU_PID SECONDS: CPU used by a vphone VM over SECONDS, split into
vCPU threads (TCG), other QEMU threads, and QEMU's child processes (reims-vgpu GPU tasks,
where lavapipe runs). Prints one JSON object (CPU-seconds and % of one core)."""
import json
import os
import sys
import time

pid, seconds = int(sys.argv[1]), float(sys.argv[2])
hz = os.sysconf("SC_CLK_TCK")


def children(p):
    try:
        with open(f"/proc/{p}/task/{p}/children") as f:
            kids = [int(x) for x in f.read().split()]
    except OSError:
        return []
    out = []
    for k in kids:
        out.append(k)
        out.extend(children(k))
    return out


def sample():
    out = {}
    for p in [pid] + children(pid):
        try:
            tids = os.listdir(f"/proc/{p}/task")
        except OSError:
            continue
        for tid in tids:
            try:
                with open(f"/proc/{p}/task/{tid}/stat") as f:
                    fields = f.read().rsplit(")", 1)[1].split()
                with open(f"/proc/{p}/task/{tid}/comm") as f:
                    name = f.read().strip()
            except OSError:
                continue
            out[(p, int(tid))] = (name, int(fields[11]) + int(fields[12]))
    return out


a = sample()
time.sleep(seconds)
b = sample()
groups = {"vcpu": 0.0, "qemu_other": 0.0, "gpu_children": 0.0}
names = {}
for key, (name, ticks) in b.items():
    used = (ticks - a.get(key, (name, 0))[1]) / hz
    if key[0] == pid:
        g = "vcpu" if "TCG" in name else "qemu_other"
    else:
        g = "gpu_children"
    groups[g] += used
    label = f"{g}:{name.rstrip('0123456789')}"
    names[label] = names.get(label, 0.0) + used
total = sum(groups.values())
top = sorted(names.items(), key=lambda x: -x[1])[:8]
print(json.dumps({
    "window_s": seconds,
    "total_cpu_s": round(total, 1),
    "total_pct_core": round(total / seconds * 100),
    **{f"{k}_cpu_s": round(v, 1) for k, v in groups.items()},
    "top": {k: round(v, 1) for k, v in top},
}))
