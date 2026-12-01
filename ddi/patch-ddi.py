# Rewrites /System/Developer -> /var/jb/Developer (same length, 17 bytes) in the DDI's Mach-Os and re-signs
# them ad hoc, keeping each binary's entitlements and signing identifier. Writes into a new directory.
#   python3 -I ddi/patch-ddi.py DDI_ROOT OUT_DIR WORK_DIR      (OUT_DIR and WORK_DIR must not exist)
# Why: the guest's System volume is sealed (no /System/Developer), and dyld ignores DYLD_FRAMEWORK_PATH
# for testmanagerd, so its absolute framework paths have to point at the copy in /var/jb/Developer.
# The guest's patched kernel (amfi_trustcache, launch_constraints, dyld_policy) runs the ad hoc signatures.
# Needs rcodesign (cargo install apple-codesign --locked).
import os, shutil, subprocess, sys
if len(sys.argv) != 4: sys.exit("usage: patch-ddi.py DDI_ROOT OUT_DIR WORK_DIR")
src, dst, work = sys.argv[1], sys.argv[2], sys.argv[3]
R = shutil.which("rcodesign") or os.path.expanduser("~/.cargo/bin/rcodesign")
A, B = b"/System/Developer", b"/var/jb/Developer"
MAGIC = {b"\xca\xfe\xba\xbe", b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xbe\xba\xfe\xca"}
os.makedirs(dst); os.makedirs(work)
n = 0
for d, _, files in os.walk(src):
    for f in files:
        p = os.path.join(d, f); rel = os.path.relpath(p, src); q = os.path.join(dst, rel)
        os.makedirs(os.path.dirname(q), exist_ok=True)
        data = open(p, "rb").read()
        if data[:4] in MAGIC and A in data:
            info = subprocess.run([R, "print-signature-info", p], capture_output=True, text=True).stdout
            ident = next((l.split("identifier:")[1].strip() for l in info.splitlines() if l.strip().startswith("identifier:")), os.path.basename(p))
            tmp = os.path.join(work, rel.replace("/", "__"))
            open(tmp, "wb").write(data.replace(A, B))
            r = subprocess.run([R, "sign", "--binary-identifier", ident, tmp, q], capture_output=True, text=True)
            if r.returncode: print("SIGN FAILED", rel, r.stderr[-300:]); sys.exit(1)
            os.chmod(q, 0o755); n += 1
            print(f"patched {data.count(A)}x {rel} ({ident})")
        else:
            shutil.copy2(p, q)
print(n, "binaries patched")
