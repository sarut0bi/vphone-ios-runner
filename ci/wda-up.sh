#!/bin/bash
# Brings WebDriverAgent up in a booted vphone guest and waits for http://127.0.0.1:8100/status on the host.
# Needs: the patched DDI in /var/jb/Developer (ddi-install.js), WDA installed (com.facebook.WebDriverAgentRunner.xctrunner),
# ~/wda.xctestconfiguration built for that install path, and QEMU started with
#   -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:8100-:8100
set -u
VPHONE=${VPHONE:-$HOME/vphone-linux}
CONFIG=${WDA_CONFIG:-$HOME/wda.xctestconfiguration}
BUNDLE=com.facebook.WebDriverAgentRunner.xctrunner
export CID=${CID:-3}                                   # the guest's vsock CID (tools/vphoned.sh reads it)
VPHONED_JS=${VPHONED_JS:-$(dirname "$(readlink -f "$0")")/vphoned.js}
cd "$VPHONE"
t0=$(date +%s)
el() { echo "[$(( $(date +%s) - t0 ))s] $*"; }
WDA_PORT=${WDA_PORT:-8100}                             # host port forwarded to the guest's :8100
# QEMU_PID: when given, stop at once if QEMU has died (e.g. "vhost-vsock: unable to set guest cid") instead of
# waiting for vphoned until the timeout.
qemu_dead() { [ -n "${QEMU_PID:-}" ] && ! kill -0 "$QEMU_PID" 2>/dev/null; }
# One vphoned call through the Node client: it stops at Content-Length. tools/vphoned.sh (socat) waits for the
# guest to close the connection, which vphoned does only ~30 s after its reply.
rpc() {
  node -e '
const { VphonedClient } = require(process.argv[1]);
const c = new VphonedClient({ cid: Number(process.env.CID), timeoutMs: Number(process.argv[3]) * 1000 });
c.request("POST", "/v1/rpc", process.argv[2]).then((r) => process.stdout.write(r.body.toString())).catch((e) => { process.stderr.write(e.message + "\n"); process.exit(1); });
' "$VPHONED_JS" "$1" "${2:-120}"
}
health() {
  node -e '
const { VphonedClient } = require(process.argv[1]);
new VphonedClient({ cid: Number(process.env.CID), timeoutMs: 15000 }).request("GET", "/v1/health").then((r) => process.stdout.write(r.body.toString())).catch(() => process.exit(1));
' "$VPHONED_JS"
}

until health 2>/dev/null | grep -q '"status"'; do
  [ $(( $(date +%s) - t0 )) -gt "${VPHONED_UP_TIMEOUT:-900}" ] && { el "vphoned not up"; exit 1; }
  qemu_dead && { el "QEMU exited before vphoned came up"; exit 1; }
  sleep 2
done
el "vphoned up"

# On a slow host the Lock Screen can take more than the 60 s allowed: try again (it costs nothing when unlocked).
for try in 1 2 3; do
  u=$(rpc '{"method":"screen.unlock","params":{"timeout_ms":60000},"id":1}' 200 2>&1); echo "${u:0:100}"
  case $u in *'"error"'*) [ "$try" -lt 3 ] && el "unlock not done, again" ;; *) break ;; esac
done
el "unlocked"
rpc '{"method":"services.load","params":{"paths":["/var/jb/Developer/LaunchDaemons/com.apple.dt.testmanagerd.plist"],"override":true},"id":2}' | head -c 100; echo
el "testmanagerd loaded"
# WDA_WATCHDOG_SCALE (slow hosts): FrontBoard kills an app that has not drawn its first frame in ~15 s
# ("scene-create watchdog transgression", 0x8badf00d); it multiplies that limit by this SpringBoard default,
# read when SpringBoard starts (vphone-linux docs/TROUBLESHOOTING.md). Unset: nothing changes.
if [ -n "${WDA_WATCHDOG_SCALE:-}" ]; then
  rpc "{\"method\":\"settings.set\",\"params\":{\"domain\":\"com.apple.springboard\",\"key\":\"FBLaunchWatchdogScale\",\"value\":$WDA_WATCHDOG_SCALE,\"type\":\"float\"},\"id\":15}" | head -c 100; echo
  rpc '{"method":"services.kickstart","params":{"label":"com.apple.SpringBoard","kill":true,"force":true},"id":16}' 60 | head -c 100; echo
  sleep 15
  for try in 1 2 3; do
    u=$(rpc '{"method":"screen.unlock","params":{"timeout_ms":60000},"id":17}' 200 2>&1); echo "${u:0:100}"
    case $u in *'"error"'*) ;; *) break ;; esac
  done
  el "launch watchdog scale $WDA_WATCHDOG_SCALE, SpringBoard restarted"
fi
rpc '{"method":"location.services","params":{"enabled":true},"id":3}' | head -c 80; echo
rpc '{"method":"location.set","params":{"latitude":48.8584,"longitude":2.2945},"id":4}' | head -c 80; echo
el "location simulated"

# The data container (where the XCTest configuration goes) comes from the installed app.
data=$(rpc "{\"method\":\"apps.info\",\"params\":{\"bundle_id\":\"$BUNDLE\"},\"id\":5}" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["data_path"])')
cfg_guest="$data/tmp/wda.xctestconfiguration"
node -e '
const { VphonedClient } = require(process.argv[3]);
new VphonedClient({ cid: Number(process.env.CID), timeoutMs: 120000 }).upload(process.argv[1], require("fs").readFileSync(process.argv[2])).then(() => console.log("config uploaded"));
' "$cfg_guest" "$CONFIG" "$VPHONED_JS"

# FrontBoard launch with the XCTest environment (script.eval, Objective-C bridge).
# WDA's stdout/stderr in its own data container: the sandboxed app cannot create files in /tmp.
wda_out="$data/tmp/wda-stdout.txt" wda_err="$data/tmp/wda-stderr.txt"
# WDA_LAUNCH_SCRIPT_MS: vphoned stops the launch script after this (it sleeps 6 s and calls FrontBoard; a
# 4-thread laptop needed more than 40 s).
launch_json=$(python3 -I - "$BUNDLE" "$cfg_guest" "$wda_out" "$wda_err" "${WDA_LAUNCH_SCRIPT_MS:-40000}" <<'EOF'
import json, sys
bundle, cfg, out, err = sys.argv[1:5]
src = f'''
ObjC.use("NSBundle").bundleWithPath_("/System/Library/PrivateFrameworks/FrontBoardServices.framework").load();
var D = ObjC.use("NSMutableDictionary");
var env = D.dictionary();
env.setObject_forKey_("DDI", "XCTestManagerVariant");
env.setObject_forKey_("{cfg}", "XCTestConfigurationFilePath");
env.setObject_forKey_("8100", "USE_PORT");
env.setObject_forKey_("1", "NSUnbufferedIO");
var dbg = D.dictionary(); dbg.setObject_forKey_(env, "__Environment");
dbg.setObject_forKey_("{out}", "__StdOutPath");
dbg.setObject_forKey_("{err}", "__StdErrPath");
var opts = D.dictionary(); opts.setObject_forKey_(dbg, "__DebugOptions");
opts.setObject_forKey_(ObjC.use("NSNumber").numberWithBool_(true), "__UnlockDevice");
// Keep the service in a variable and use it again after the request: SpringBoard checks who asked while
// it handles the request, and a client whose FrontBoard connection is gone is refused with
// "Identity of originator process could not be verified" (FBSOpenApplicationErrorDomain 3).
var s = ObjC.use("FBSSystemService").sharedService();
s.openApplication_options_withResult_("{bundle}", opts, null);
sleep(6);
print("launch requested, pid " + s.pidForApplication_("{bundle}"));
'''
print(json.dumps({"method": "script.eval", "params": {"source": src, "timeout_ms": int(sys.argv[5])}, "id": 6}))
EOF
)
# WDA's process in the guest: prints "up", "down", or "?" when vphoned's list did not come back whole.
# By pid when the launch returned one (FrontBoard often has none yet: -1), else by name; the guest kernel
# cuts process names to 16 characters ("WebDriverAgentRu").
wda_proc() {
  rpc '{"method":"processes.list","params":{},"id":7}' 30 2>/dev/null | python3 -I -c '
import json, sys
try:
    procs = json.load(sys.stdin)["result"]["processes"]
except Exception:
    print("?"); sys.exit()
pid = int(sys.argv[1] or 0)
up = any(p.get("pid") == pid if pid > 0 else "WebDriverAgent" in p.get("name", "") for p in procs)
print("up" if up else "down")' "${1:-}"
}
# Right after a boot a launch can end quietly; the next one serves on :8100 about 10 s later. Instead of a fixed
# wait per launch, poll /status every second and relaunch as soon as WDA's process has been seen and is gone.
# A launch whose process has not shown up yet is never cut short: on a loaded guest (cold GPU caches) WDA can
# take over a minute to start. WDA_ATTEMPT_S stays the per-launch bound.
# A WDA process can also stay up without ever serving: FrontBoard then hands the same pid back to every new
# launch. So a process up for WDA_STUCK_S without /status is terminated before the relaunch. The first WDA after
# a boot can take a while to serve (up to ~50 s seen under load), hence 90 s; a seen process is bounded by
# WDA_STUCK_S rather than WDA_ATTEMPT_S. Relaunches after a quiet end or a lost call terminate nothing.
# When vphoned drops the launch call itself, the launch is retried after a few seconds instead of waiting.
# The end of a guest file (WDA's stdout/stderr, set in the launch's __DebugOptions) into the job's log.
guest_tail() {
  local size
  size=$(rpc "{\"method\":\"files.read\",\"params\":{\"path\":\"$1\",\"limit\":1},\"id\":10}" 30 2>/dev/null |
    python3 -I -c 'import json,sys; print(json.load(sys.stdin)["result"]["size"])' 2>/dev/null) || { echo "  $1: unreadable"; return; }
  rpc "{\"method\":\"files.read\",\"params\":{\"path\":\"$1\",\"binary\":true,\"offset\":$(( size > 3000 ? size - 3000 : 0 )),\"limit\":3000},\"id\":11}" 30 2>/dev/null |
    python3 -I -c 'import base64,json,sys; sys.stdout.write(base64.b64decode(json.load(sys.stdin)["result"]["content"]).decode("utf-8","replace"))' 2>/dev/null |
    tail -n 15 | sed "s|^|  $(basename "$1"): |"
}
# Stopping WDA: through FrontBoard first, which otherwise keeps the killed app as running and answers the
# next launch with the old pid and nothing started (seen after apps.terminate alone), then apps.terminate.
terminate_json=$(python3 -I - "$BUNDLE" <<'PY'
import json, sys
src = f'''
ObjC.use("NSBundle").bundleWithPath_("/System/Library/PrivateFrameworks/FrontBoardServices.framework").load();
var s = ObjC.use("FBSSystemService").sharedService();
s.terminateApplication_forReason_andReport_withDescription_("{sys.argv[1]}", 5, false, "wda-up relaunch");
var pid = -1;
for (var i = 0; i < 10; i++) {{ sleep(1); pid = s.pidForApplication_("{sys.argv[1]}"); if (pid <= 0) break; }}
print("FrontBoard pid after terminate: " + pid);
'''
print(json.dumps({"method": "script.eval", "params": {"source": src, "timeout_ms": 20000}, "id": 12}))
PY
)
# Why WDA's last process ended, from iOS's newest crash report for it (a watchdog kill, an exception...).
wda_crash() {
  rpc "{\"method\":\"logs.crashes\",\"params\":{\"bundle_id\":\"$BUNDLE\"},\"id\":18}" 30 2>/dev/null | python3 -I -c '
import json, re, sys
try:
    r = json.load(sys.stdin)["result"]
except Exception:
    sys.exit()
paths = sorted(set(re.findall(r"/[^\"\s]+\.(?:ips|crash)", json.dumps(r))))
print(paths[-1] if paths else "")' | {
    read -r path
    [ -n "$path" ] || { echo "  no crash report for WDA"; return; }
    rpc "{\"method\":\"logs.crash\",\"params\":{\"path\":\"$path\"},\"id\":19}" 60 2>/dev/null | python3 -I -c '
import json, sys
try:
    txt = json.dumps(json.load(sys.stdin)["result"])
except Exception:
    sys.exit()
txt = txt.encode().decode("unicode_escape", "replace")
keys = ("watchdog", "8badf00d", "termination reason", "exception type", "\"termination\"", "\"exception\"")
hits = [l.strip()[:220] for l in txt.splitlines()
        if any(k in l.lower() for k in keys) and "procname" not in l]
print("\n".join("  crash: " + h for h in hits[:4]) or "  crash report without a reason line")' 
    # Report names carry the guest's date: one from an earlier day is not about this job.
    case $path in *"$(date -u +%Y-%m-%d)"*) echo "  ($path)" ;; *) echo "  ($path: an older report, not from this job)" ;; esac
  }
}
WDA_ATTEMPT_S=${WDA_ATTEMPT_S:-75}
WDA_STUCK_S=${WDA_STUCK_S:-90}
stuck=0
for attempt in 1 2 3 4; do
  qemu_dead && { el "QEMU exited"; exit 1; }
  if [ "$stuck" = 1 ]; then
    el "WDA output before the relaunch:"
    guest_tail "$wda_err"; guest_tail "$wda_out"
    tout=$(rpc "$terminate_json" 40 2>&1); echo "${tout:0:160}"
    rpc "{\"method\":\"apps.terminate\",\"params\":{\"bundle_id\":\"$BUNDLE\"},\"id\":8}" 30 2>&1 | head -c 100; echo
    # FrontBoard still holding the app (its pid stays > 0, no such process): it lives in SpringBoard, so
    # restart SpringBoard, which forgets it, then unlock again.
    if printf '%s' "$tout" | grep -qE 'after terminate: [1-9]'; then
      el "FrontBoard still holds WDA: restarting SpringBoard"
      rpc '{"method":"services.kickstart","params":{"label":"com.apple.SpringBoard","kill":true,"force":true},"id":13}' 60 2>&1 | head -c 100; echo
      sleep 15
      rpc '{"method":"screen.unlock","params":{"timeout_ms":60000},"id":14}' 200 2>&1 | head -c 100; echo
    fi
    sleep 5
  fi
  stuck=0
  out=$(rpc "$launch_json" $(( ${WDA_LAUNCH_SCRIPT_MS:-40000} / 1000 + 30 )) 2>&1)
  echo "${out:0:100}"
  case $out in
    *"launch requested"*) ;;
    *) el "WDA launch $attempt failed"; sleep 3; continue ;;
  esac
  pid=$(printf '%s' "$out" | grep -oE 'pid [0-9]+' | head -1 | cut -d' ' -f2)
  el "WDA launch $attempt requested (pid ${pid:-not yet known})"
  ta=$(date +%s) n=0 seen=0 tup=0 unk=0
  while [ "$seen" = 1 ] || [ $(( $(date +%s) - ta )) -lt "$WDA_ATTEMPT_S" ]; do
    if curl -sf -m 4 "http://127.0.0.1:$WDA_PORT/status" >/dev/null; then
      el "WDA ready on 127.0.0.1:$WDA_PORT"
      curl -s "http://127.0.0.1:$WDA_PORT/status" | python3 -I -c 'import json,sys; v=json.load(sys.stdin)["value"]; print(v["message"], "| WDA", v["build"]["version"], "| iOS", v["os"]["version"])'
      exit 0
    fi
    n=$(( n + 1 ))
    if [ $(( n % 3 )) = 0 ]; then
      case $(wda_proc "$pid") in
        up) [ "$seen" = 1 ] || { el "WDA process up"; tup=$(date +%s); }; seen=1
            if [ $(( $(date +%s) - tup )) -ge "$WDA_STUCK_S" ]; then el "WDA up ${WDA_STUCK_S}s without /status"; stuck=1; break; fi ;;
        down) if [ "$seen" = 1 ]; then el "WDA launch $attempt ended quietly"; wda_crash; break; fi ;;
        *) unk=$(( unk + 1 )) ;;
      esac
    fi
    qemu_dead && { el "QEMU exited"; exit 1; }
    sleep 1
  done
  if [ "$seen" = 0 ]; then
    # Never seen: say what the guest runs instead, to tell a missed detection from a launch that did nothing.
    guest_tail "$wda_err"; wda_crash
    el "WDA launch $attempt never seen ($unk unreadable process lists); related processes:"
    rpc '{"method":"processes.list","params":{},"id":9}' 30 2>/dev/null | python3 -I -c '
import json, sys, re
try:
    procs = json.load(sys.stdin)["result"]["processes"]
except Exception:
    print("  (no process list)"); sys.exit()
hits = [str(p.get("name")) + ":" + str(p.get("pid")) for p in procs if re.search("webdriver|xctrunner|testmanager|xctest", p.get("name", ""), re.I)]
print("  " + (", ".join(hits) or "none"))'
  fi
done
el "WDA did not come up"
exit 1
