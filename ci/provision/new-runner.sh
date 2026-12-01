#!/bin/bash
# Creates a vphone runner host on Hetzner Cloud from nothing and times each step.
#
#   ci/provision/new-runner.sh <server-name>
#
# Needs: hcloud (an active context), an SSH key registered at Hetzner, and the private volume that
# holds the store:
#   <volume>/vphone/store/vm/                       reference VM (DDI + WDA installed)
#   <volume>/vphone/store/wda.xctestconfiguration
#   <volume>/vphone/store/vphone-ci.tar.zst         `docker save vphone-ci | zstd`
# A volume attaches to one server at a time: detach it from the old host first (the script does it
# when DETACH=1).
#
# Env: TYPE (cpx62), LOCATION (nbg1), IMAGE (ubuntu-26.04), VOLUME (vphone-store),
#      SSH_KEY (name of the key at Hetzner, default vphone-runner), SSH_KEY_FILE (~/.ssh/id_ed25519),
#      RUNNER_URL + RUNNER_TOKEN: also register a GitHub Actions runner (labels self-hosted,linux,vphone);
#      the token comes from the repo's Settings > Actions > Runners > New (valid 1 hour).
# The host is ready when /var/lib/vphone/ready exists; its steps are timed in /var/log/vphone-provision.log.
set -euo pipefail
NAME=${1:?usage: new-runner.sh <server-name>}
TYPE=${TYPE:-cpx62}
LOCATION=${LOCATION:-nbg1}
IMAGE=${IMAGE:-ubuntu-26.04}
VOLUME=${VOLUME:-vphone-store}
SSH_KEY=${SSH_KEY:-vphone-runner}
SSH_KEY_FILE=${SSH_KEY_FILE:-$HOME/.ssh/id_ed25519}
HERE=$(dirname "$(readlink -f "$0")")
t0=$(date +%s)
mark() { echo "[$(( $(date +%s) - t0 ))s] $*"; }

# The volume's "server" is a server id (null when detached).
vol_server=$(hcloud volume describe "$VOLUME" -o json | python3 -c 'import json,sys; print(json.load(sys.stdin).get("server") or "")')
if [ -n "$vol_server" ]; then
  [ "${DETACH:-0}" = 1 ] || { echo "volume $VOLUME is attached to $vol_server (DETACH=1 to detach it)" >&2; exit 2; }
  hcloud volume detach "$VOLUME" >/dev/null
  mark "volume detached from $vol_server"
fi

pubkey=$(cat "$SSH_KEY_FILE.pub")
userdata=$(mktemp)
trap 'rm -f "$userdata"' EXIT
sed -e "s|@PUBKEY@|$pubkey|" \
    -e "s|@RUNNER_URL@|${RUNNER_URL:-}|" -e "s|@RUNNER_TOKEN@|${RUNNER_TOKEN:-}|" \
    "$HERE/cloud-init.yaml" > "$userdata"

# --automount mounts the volume at /mnt/HC_Volume_<id> during the first boot.
hcloud server create --name "$NAME" --type "$TYPE" --location "$LOCATION" --image "$IMAGE" \
  --ssh-key "$SSH_KEY" --volume "$VOLUME" --automount --user-data-from-file "$userdata" >/dev/null
ip=$(hcloud server ip "$NAME")
mark "server created ($ip)"

ssh_opts=(-i "$SSH_KEY_FILE" -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null
          -o LogLevel=ERROR -o ConnectTimeout=5)
until ssh "${ssh_opts[@]}" "root@$ip" true 2>/dev/null; do sleep 2; done
mark "ssh up"
until ssh "${ssh_opts[@]}" "root@$ip" test -e /var/lib/vphone/ready 2>/dev/null; do
  ssh "${ssh_opts[@]}" "root@$ip" test -e /var/lib/vphone/failed 2>/dev/null && {
    ssh "${ssh_opts[@]}" "root@$ip" cat /var/log/vphone-provision.log; echo "provisioning failed" >&2; exit 1; }
  sleep 3
done
mark "host ready"
ssh "${ssh_opts[@]}" "root@$ip" cat /var/log/vphone-provision.log
echo "runner host: vphone@$ip (store at $(ssh "${ssh_opts[@]}" "root@$ip" cat /var/lib/vphone/store))"
