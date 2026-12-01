#!/usr/bin/env python3
"""Turns an unsigned WebDriverAgentRunner.ipa (xcodebuild build-for-testing) into one that runs on a
vphone-linux guest with the patched developer disk image.

    python3 -I wda/prepare-wda.py WebDriverAgentRunner.ipa DDI_PATCHED_ROOT WDA-vphone.ipa

DDI_PATCHED_ROOT is the output of ddi/patch-ddi.py (the DDI root with /var/jb/Developer paths).
Needs rcodesign (cargo install apple-codesign) on PATH or in ~/.cargo/bin.

Each step fixes something the guest refused without it:
  1. The test plug-in's bundle id must extend the app's: installd refuses
     com.facebook.WebDriverAgentRunner (plug-in) inside com.facebook.WebDriverAgentRunner.xctrunner (app),
     so the plug-in becomes com.facebook.WebDriverAgentRunner.xctrunner.tests.
  2. The app gets the DDI frameworks and dylibs it lacks (_Testing_*, lib_TestingInterop,
     libXCTestBundleInject, ...): Xcode injects them at launch, nothing does here.
  3. The main executable is re-signed ad hoc with get-task-allow: without it, testmanagerd grants
     only a restricted session. vphoned's apps.install keeps the entitlements of the signature.
  4. Zip entries get a fixed 2026 timestamp: zipfile refuses files dated before 1980, which some
     extracted DDI files are.
The output holds Apple software (Xcode's XCTest frameworks, the DDI's): keep it private.
"""
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import zipfile

APP = "Payload/WebDriverAgentRunner-Runner.app/"
APP_ID = "com.facebook.WebDriverAgentRunner.xctrunner"
ENTITLEMENTS = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>get-task-allow</key><true/>
  <key>com.apple.security.get-task-allow</key><true/>
</dict></plist>
"""
STAMP = (2026, 1, 1, 0, 0, 0)


def rcodesign():
    found = shutil.which("rcodesign") or os.path.expanduser("~/.cargo/bin/rcodesign")
    if not os.path.exists(found):
        sys.exit("rcodesign not found (cargo install apple-codesign --locked)")
    return found


def main(src, ddi, dst):
    tmp = tempfile.mkdtemp(prefix="wda-")
    with zipfile.ZipFile(src) as zi:
        entries = {i.filename: zi.read(i.filename) for i in zi.infolist() if not i.is_dir()}

    # 1. plug-in bundle id
    plug = APP + "PlugIns/WebDriverAgentRunner.xctest/Info.plist"
    raw = entries[plug]
    fmt = plistlib.FMT_BINARY if raw.startswith(b"bplist") else plistlib.FMT_XML
    info = plistlib.loads(raw)
    info["CFBundleIdentifier"] = APP_ID + ".tests"
    entries[plug] = plistlib.dumps(info, fmt=fmt)

    # 2. DDI frameworks and dylibs the app does not have
    have = {n[len(APP + "Frameworks/"):].split("/")[0] for n in entries if n.startswith(APP + "Frameworks/")}
    added = set()
    fw_root = os.path.join(ddi, "Library/Frameworks")
    for fw in sorted(os.listdir(fw_root)):
        if fw in have:
            continue
        for d, _, files in os.walk(os.path.join(fw_root, fw)):
            for f in files:
                p = os.path.join(d, f)
                if not os.path.islink(p):
                    entries[APP + "Frameworks/" + os.path.relpath(p, fw_root)] = open(p, "rb").read()
        added.add(fw)
    lib_root = os.path.join(ddi, "usr/lib")
    for lib in sorted(os.listdir(lib_root)):
        if lib.endswith(".dylib") and lib not in have:
            entries[APP + "Frameworks/" + lib] = open(os.path.join(lib_root, lib), "rb").read()
            added.add(lib)

    # 3. get-task-allow on the main executable
    exe = APP + "WebDriverAgentRunner-Runner"
    ent = os.path.join(tmp, "ent.xml")
    open(ent, "w").write(ENTITLEMENTS)
    unsigned, signed = os.path.join(tmp, "exe"), os.path.join(tmp, "exe.signed")
    open(unsigned, "wb").write(entries[exe])
    subprocess.run([rcodesign(), "sign", "--entitlements-xml-file", ent, "--binary-identifier", APP_ID,
                    unsigned, signed], check=True, capture_output=True)
    entries[exe] = open(signed, "rb").read()

    # 4. write with a fixed timestamp and exec bits
    with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as zo:
        for name in sorted(entries):
            zinfo = zipfile.ZipInfo(name, date_time=STAMP)
            zinfo.external_attr = 0o100755 << 16
            zinfo.compress_type = zipfile.ZIP_DEFLATED
            zo.writestr(zinfo, entries[name])
    shutil.rmtree(tmp)
    print(f"plug-in id -> {APP_ID}.tests")
    print(f"added from the DDI: {', '.join(sorted(added)) or 'nothing'}")
    print(f"signed {exe} with get-task-allow")
    print(f"wrote {dst} ({os.path.getsize(dst) // 1024} KiB)")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
