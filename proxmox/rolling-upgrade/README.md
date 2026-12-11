# Rolling Proxmox VE upgrade

Upgrades pve03, pve02 and then pve01, one node at a time, then the Proxmox
Backup Server VM. It runs in a container on caspian (Unraid), outside the
cluster, and drives every host over SSH, so it watches every reboot. Before each node it
checks that the cluster is quorate, HA has no errors and every Kubernetes node
is Ready. It then live-migrates the VMs on shared storage (the wings), runs
`apt-get dist-upgrade` and reboots. It waits for the node, its VMs and
Kubernetes to come back before touching the next one. Any failure stops the run
and sends a high-priority Pushover alert.

The Talos VMs stay put and restart with their node: the workers can't move
(iGPU), and the control planes are pinned with HA `auto-rebalance 0` so etcd
never has two members on one host. Before the reboot the
upgrade cordons that host's Talos nodes (their `topology.kubernetes.io/zone` is
the Proxmox host) and evicts their pods through the Eviction API, so PDBs are
honoured, for up to 10 minutes (`DRAIN_TIMEOUT`). It then reboots anyway, and
uncordons the nodes once their VMs are back. Proxmox gives an HA VM only 60
seconds to shut down, too little for Talos to drain itself.

```sh
task proxmox:install                    # build and create the container on caspian; key and credentials
task proxmox:check                      # dry run: health checks and the plan, no changes
task proxmox:schedule                   # once, tomorrow at 04:00 Central
task proxmox:schedule at="2026-12-13 04:00"
task proxmox:status | cancel | now
task proxmox:logs                       # pick a run and page through its log
task proxmox:logs -- list | latest | 3 | follow
task proxmox:logs -- rm 3 | rm 2-5 | rm dry-runs  # asks first; -y to skip
```

Before rebooting PBS it waits for PBS's own tasks (verify, prune, garbage
collection) to finish.

Everything lives in `/mnt/user/appdata/pve-rolling-upgrade` on caspian: the
image build context, `run.sh`, `config/` (env, Kubernetes CA, SSH key and
known_hosts; mounted read-only) and `logs/`. The SSH key is authorized as root
on the nodes (`/etc/pve/priv/authorized_keys`) and on PBS. Kubernetes access
(node status, cordon, evict) is the `proxmox-upgrade` service account
(`kubernetes/apps/kube-system/proxmox-upgrade`).

`install` creates the stopped `Upgrade-Orchestrator` container (it shows in
Unraid's Docker tab with the Proxmox icon), and each run `docker start`s it. Docker can't change a
container's arguments at start, so `run.sh` writes them (`--dry-run` or nothing)
to `config/args` first. Re-run `install` after changing the script or
Dockerfile; it rebuilds the image and recreates the container, but not while a
run is in progress.
