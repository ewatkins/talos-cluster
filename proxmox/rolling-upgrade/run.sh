#!/bin/bash
# Starts the Upgrade-Orchestrator container on caspian (created by
# `task proxmox:install`) and waits for it. Output goes to the terminal and to
# logs/<timestamp>.log. Scheduled by `task proxmox:schedule` through atd.
# Usage: run.sh [--dry-run]
set -o pipefail
DIR=/mnt/user/appdata/pve-rolling-upgrade
NAME=Upgrade-Orchestrator
mkdir -p "$DIR/logs"
log="$DIR/logs/$(date +%F-%H%M%S)${1:+-dry-run}.log"
stamp() { echo "[$(date '+%F %T')] $*" | tee -a "$log"; }

if ! docker inspect "$NAME" >/dev/null 2>&1; then
  stamp "Proxmox upgrade stopped: container $NAME is missing; run task proxmox:install"
  exit 1
elif [ "$(docker inspect -f '{{.State.Running}}' "$NAME")" = true ]; then
  stamp "Proxmox upgrade stopped: a run is already in progress"
  exit 1
fi

printf '%s\n' "$*" >"$DIR/config/args"
docker start -a "$NAME" 2>&1 | tee -a "$log"
status=${PIPESTATUS[0]}
ls -1t "$DIR"/logs/*.log | tail -n +21 | xargs -r rm -f # keep the last 20
exit "$status"
