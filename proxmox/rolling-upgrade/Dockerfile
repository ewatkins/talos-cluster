# Orchestrator for the rolling Proxmox upgrade. `task proxmox:install` builds it
# on caspian (Unraid) and runs it as the always-on Upgrade-Orchestrator
# container, which idles until a scheduled run is due or a task runs one with
# docker exec. Renovate keeps the base image current.
FROM docker.io/library/debian:13.8-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends bash ca-certificates curl openssh-client python3 \
 && rm -rf /var/lib/apt/lists/*

COPY pve-rolling-upgrade orchestrator /usr/local/bin/
ENTRYPOINT ["/usr/local/bin/orchestrator"]
