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
  [ $(( $(date +%s) - t0 )) -gt 900 ] && { el "vphoned not up"; exit 1; }
  sleep 5
done
el "vphoned up"

rpc '{"method":"screen.unlock","params":{"timeout_ms":60000},"id":1}' 200 | head -c 100; echo
el "unlocked"
rpc '{"method":"services.load","params":{"paths":["/var/jb/Developer/LaunchDaemons/com.apple.dt.testmanagerd.plist"],"override":true},"id":2}' | head -c 100; echo
el "testmanagerd loaded"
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
launch_json=$(python3 -I - "$BUNDLE" "$cfg_guest" <<'EOF'
import json, sys
bundle, cfg = sys.argv[1], sys.argv[2]
src = f'''
ObjC.use("NSBundle").bundleWithPath_("/System/Library/PrivateFrameworks/FrontBoardServices.framework").load();
var D = ObjC.use("NSMutableDictionary");
var env = D.dictionary();
env.setObject_forKey_("DDI", "XCTestManagerVariant");
env.setObject_forKey_("{cfg}", "XCTestConfigurationFilePath");
env.setObject_forKey_("8100", "USE_PORT");
env.setObject_forKey_("1", "NSUnbufferedIO");
var dbg = D.dictionary(); dbg.setObject_forKey_(env, "__Environment");
dbg.setObject_forKey_("/tmp/wda-stdout.txt", "__StdOutPath");
dbg.setObject_forKey_("/tmp/wda-stderr.txt", "__StdErrPath");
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
print(json.dumps({"method": "script.eval", "params": {"source": src, "timeout_ms": 40000}, "id": 6}))
EOF
)
# Right after a boot the first accepted launch ends quietly; the next one serves on :8100 about 10 s later.
for attempt in 1 2 3 4; do
  rpc "$launch_json" | head -c 100; echo
  el "WDA launch $attempt requested"
  for i in $(seq 1 15); do
    if curl -sf -m 5 http://127.0.0.1:8100/status >/dev/null; then
      el "WDA ready on 127.0.0.1:8100"
      curl -s http://127.0.0.1:8100/status | python3 -I -c 'import json,sys; v=json.load(sys.stdin)["value"]; print(v["message"], "| WDA", v["build"]["version"], "| iOS", v["os"]["version"])'
      exit 0
    fi
    sleep 5
  done
done
el "WDA did not come up"
exit 1
