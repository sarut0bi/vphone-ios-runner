#!/bin/bash
# trim.sh: guest changes for speed, run by derive-vm.sh once vphoned answers ($RPC = rpc.py).
#   - vphoned's "trimmed" service profile (vphone-cli Research/Guest/service_trimming.md: on iOS
#     26.6.2, 127 launchd jobs; honoured from the next boot);
#   - Reduce Motion and Reduce Transparency (vphone-linux docs/ADVANCED.md).
set -u
echo "== service profile before"; $RPC services.profile '{}' | head -c 400; echo
echo "== apply trimmed"; $RPC services.profile.apply '{"profile":"trimmed","force":true}' | head -c 1500; echo
for key in ReduceMotionEnabled EnhancedBackgroundContrastEnabled; do
  echo "== $key"
  $RPC settings.set "{\"domain\":\"com.apple.Accessibility\",\"key\":\"$key\",\"type\":\"bool\",\"value\":true}" | head -c 200; echo
done
echo "== service profile after"; $RPC services.profile '{}' | head -c 400; echo
