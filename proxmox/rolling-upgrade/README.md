# Rolling Proxmox VE upgrade

Upgrades pve03, pve02 and then pve01, one node at a time, then the Proxmox
Backup Server VM. It runs in the always-on `Upgrade-Orchestrator` container on caspian
(Unraid), outside the cluster, and drives every host over SSH, so it watches every reboot. Before each node it
checks that the cluster is quorate, HA has no errors and every Kubernetes node
is Ready, and that the host itself is fit to upgrade: dpkg has nothing left
half-configured and there's room for a new kernel (300 MB free on `/boot/efi`,
4 GB on `/`). It then live-migrates the VMs on shared storage (the wings), runs
`apt-get dist-upgrade` and reboots. It waits for the node, its VMs and
Kubernetes to come back before touching the next one, then runs
`apt-get autoremove --purge` so old kernels don't pile up (Proxmox keeps the
running and newest ones). Any failure stops the run and sends a high-priority
Pushover alert.

Every host boots shim → GRUB from its EFI partition, which holds only the boot
loaders (about 9 MB). Don't install the `systemd-boot` package: nothing boots
through it, but its kernel-install hooks copy every kernel onto the EFI
partition. That filled pve02's and PBS's, and pve02's upgrade failed mid-dpkg
on 2026-12-11.

The Talos VMs stay put and restart with their node: the workers can't move
(iGPU), and the control planes are pinned with HA `auto-rebalance 0` so etcd
never has two members on one host. Before the reboot the
upgrade cordons that host's Talos nodes (their `topology.kubernetes.io/zone` is
the Proxmox host) and evicts their pods through the Eviction API, so PDBs are
honoured, for up to 10 minutes (`DRAIN_TIMEOUT`). It then reboots anyway, and
uncordons the nodes once their VMs are back. Proxmox gives an HA VM only 60
seconds to shut down, too little for Talos to drain itself.

```sh
task proxmox:install                    # build and start the container on caspian; key and credentials
task proxmox:check                      # dry run: health checks and the plan, no changes
task proxmox:schedule                   # once, tomorrow at 04:00 Central
task proxmox:schedule at="2026-12-13 04:00"
task proxmox:status | cancel | now      # now: start a run right away
task proxmox:logs                       # pick a run and page through its log
task proxmox:logs -- list | latest | 3 | follow
task proxmox:logs -- rm 3 | rm 2-5 | rm dry-runs  # asks first; -y to skip
```

Before rebooting PBS it waits for PBS's own tasks (verify, prune, garbage
collection) to finish.

Everything lives in `/mnt/user/appdata/pve-rolling-upgrade` on caspian: the
image build context, `config/` (env, Kubernetes CA, SSH key and known_hosts;
mounted read-only), `state/` (the schedule) and `logs/`. The SSH key is authorized as root
on the nodes (`/etc/pve/priv/authorized_keys`) and on PBS. Kubernetes access
(node status, cordon, evict) is the `proxmox-upgrade` service account
(`kubernetes/apps/kube-system/proxmox-upgrade`).

The container (`orchestrator`, its entrypoint) runs all the time with
`--restart unless-stopped` and shows in Unraid's Docker tab with the Proxmox
icon, its log there carrying every run. It idles, checking `state/schedule`
every 30 seconds, and starts the run when it's due. The schedule is on the
array, so a caspian reboot keeps it; if the run comes due over an hour late
(caspian was down at 4am), it's skipped with a Pushover message rather than
started outside the window. `check` and `now` run it inside the container
with `docker exec`; only one run can go at a time. Re-run `install` after
changing the scripts or Dockerfile; it rebuilds the image and recreates the
container (keeping the schedule), but not while a run is in progress.

Two optional Bitwarden secrets, picked up by `install`:

- `pushover-proxmox-upgrade`: the token of a Pushover application of its own,
  so upgrade messages don't arrive as Gatus. `~/.secure/proxmox-pushover.token`
  on the machine running `install` takes precedence; without either, the shared
  app token in `pushover` is used.
- `grafana-proxmox-upgrade`: a Grafana service-account token (service account
  `proxmox-upgrade`, role Editor). `~/.secure/grafana-proxmox-upgrade.token`
  takes precedence.
  The upgrade then mutes Grafana alerting for the run (everything but the
  Watchdog heartbeat) and unmutes it at the end or on failure; the silence
  expires on its own after 6 hours.

The in-cluster Gatus is muted for every run, with no setup: the upgrade creates
`observability/proxmox-upgrade-maintenance`, a ConfigMap with a Gatus
maintenance window (now, 4 hours, that weekday, UTC) and a status-page
announcement, which Gatus's config-sync sidecar loads, and empties it at the end, on failure, or when an interrupted run is noticed. Every value in it is generated: an invalid maintenance block
crashes Gatus. The external Gatus stays on, since public services shouldn't go
down during a run.

The status page also says what's coming: `task proxmox:schedule` posts an
information announcement ("Proxmox maintenance scheduled for Fri Dec 11 04:00
CST ..."), the run replaces it with a warning one, and the end of the run,
`task proxmox:cancel`, or a skipped late run clears it. Dry runs announce
nothing.
