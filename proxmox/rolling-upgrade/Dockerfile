# Short-lived orchestrator for the rolling Proxmox upgrade, run on caspian
# (Unraid) by run.sh. Built there by `task proxmox:install`; Renovate keeps the
# base image current.
FROM docker.io/library/debian:13.2-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends bash ca-certificates curl openssh-client python3 \
 && rm -rf /var/lib/apt/lists/*

COPY pve-rolling-upgrade /usr/local/bin/pve-rolling-upgrade
ENTRYPOINT ["/usr/local/bin/pve-rolling-upgrade"]
