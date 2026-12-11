#!/bin/bash
# Runs the rolling upgrade in a throwaway container on caspian. The fixed
# container name means only one run can exist at a time. Output goes to the
# terminal and to logs/<timestamp>.log. Scheduled by `task proxmox:schedule`
# through atd. Usage: run.sh [--dry-run]
set -o pipefail
DIR=/mnt/user/appdata/pve-rolling-upgrade
mkdir -p "$DIR/logs"
log="$DIR/logs/$(date +%F-%H%M%S)${1:+-dry-run}.log"
docker run --rm --name pve-rolling-upgrade --network host \
  -v "$DIR/config:/config:ro" -v /etc/localtime:/etc/localtime:ro \
  pve-rolling-upgrade:local "$@" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
ls -1t "$DIR"/logs/*.log | tail -n +21 | xargs -r rm -f # keep the last 20
exit "$status"
