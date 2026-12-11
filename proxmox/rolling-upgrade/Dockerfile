# Orchestrator for the rolling Proxmox upgrade. `task proxmox:install` builds it
# on caspian (Unraid) and creates the stopped Upgrade-Orchestrator container;
# run.sh starts it for each run. Renovate keeps the base image current.
FROM docker.io/library/debian:13.2-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends bash ca-certificates curl openssh-client python3 \
 && rm -rf /var/lib/apt/lists/*

COPY pve-rolling-upgrade /usr/local/bin/pve-rolling-upgrade
# docker start can't change a container's arguments, so run.sh writes them
# (e.g. --dry-run) to /config/args before each start.
ENTRYPOINT ["/bin/sh", "-c", "exec /usr/local/bin/pve-rolling-upgrade $(cat /config/args 2>/dev/null)"]
