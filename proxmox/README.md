# Proxmox hosts

Hand-managed config on pve01–03, PBS and caspian that isn't in Git. The
rolling upgrade has [its own README](rolling-upgrade/README.md).

## Networks

Each node has two NICs, each a VLAN-aware bridge:

| NIC | Bridge | Speed | Carries |
|---|---|---|---|
| nic0 | vmbr0 | 1G | Management, VLAN 30 (`192.168.30.x`, default route) |
| nic1 | vmbr1 | 2.5G, MTU 9000 | Storage, VLAN 60 (`192.168.60.x`), plus the guest VLANs: K8S (40), Minecrft (50) and others |

The Talos VMs, and so etcd, share nic1 with the storage VLAN. Corosync uses
both: link 0 on VLAN 30, link 1 on VLAN 60.

## Backups go over the 1G management link

vzdump to PBS used to saturate nic1 through the storage VLAN, and etcd
suffered during the evening backup jobs. Backups now go over nic0 instead:

- The PBS VM on caspian has a second NIC, `ens6`, on caspian's `br0.30`
  (its 1G management bond) as `192.168.30.45/24`, with no gateway. Its first
  NIC stays `192.168.60.45` on `br2.60`, and the web UI keeps that address
  (`pbs.ewatkins.dev`).
- The PVE storage `backups` (`/etc/pve/storage.cfg`) uses the server
  `backups.ewatkins.dev`. PBS's ACME certificate already covers that name, so
  the certificate is still checked by name, without a pinned fingerprint
  (that would break at every renewal).
- `backups.ewatkins.dev` is an A record for `192.168.30.45` in UniFi's local
  DNS, next to `pbs.ewatkins.dev`. Each node also maps it in `/etc/hosts`, so
  backups don't depend on the gateway's DNS; a reinstalled node works without
  that line, but should get it back.
