# Rolling Proxmox VE upgrade

Upgrades pve03, pve02 and then pve01, one node at a time. It runs on the
Proxmox Backup Server VM (on Unraid, outside the cluster) and drives the nodes
over SSH, so it watches every reboot, pve01's included. Before each node it
checks that the cluster is quorate, HA has no errors and every Kubernetes node
is Ready. It then live-migrates the VMs on shared storage (the wings), runs
`apt-get dist-upgrade` and reboots. It waits for the node, its VMs and
Kubernetes to come back before touching the next one. Any failure stops the run
and sends a high-priority Pushover alert.

The Talos VMs stay put and restart with their node: the workers can't move
(iGPU), and the control planes are pinned with HA `auto-rebalance 0` so etcd
never has two members on one host. Their ACPI shutdown makes Talos cordon and
drain the node, and Talos uncordons it on boot.

```sh
task proxmox:install                    # copy script, unit, SSH key and credentials to PBS
task proxmox:check                      # dry run: health checks and the plan, no changes
task proxmox:schedule                   # once, tomorrow at 04:00 Central
task proxmox:schedule at="2026-12-13 04:00"
task proxmox:status | cancel | logs | now
```

The Ready checks use the read-only `proxmox-node-reader` service account
(`kubernetes/apps/kube-system/proxmox-node-reader`).
