# Talos VMs (OpenTofu, run from a workstation)

The VMs the cluster runs on. This directory owns the virtual machines;
[`talos/topf.yaml`](../../talos/topf.yaml) owns what runs inside them, and is
where each node's name, IP, MAC, role and host come from.

| Node | Where | Defined in |
| --- | --- | --- |
| superior, huron, michigan (control plane) | Proxmox 4001-4003, disks on `caspian-fast` | [`proxmox.tf`](./proxmox.tf) |
| erie, ontario, tahoe (iGPU workers) | Proxmox 4004-4006, disks on `local-lvm` | [`proxmox.tf`](./proxmox.tf) |
| champlain (worker) | libvirt on caspian (Unraid) | [`caspian.tf`](./caspian.tf) |

The Proxmox VMs were built by hand and imported on 2026-12-26.

## Why not tofu-controller

The other directories here are applied by tofu-controller on merge. This one
isn't, because the controller runs on these VMs:

- A bad plan could take down the cluster that has to fix it.
- It would need rights over the Talos VMs, which the wings token deliberately
  lacks, and libvirt access to caspian, which amounts to root on the NAS.

## Use

Needs `tofu`, SSH access to `root@caspian`, and the Proxmox token:

```sh
export PROXMOX_VE_API_TOKEN="$(cat ~/.secret/talos-tofu.token)"
tofu -chdir=terraform/talos init
tofu -chdir=terraform/talos plan
```

- **The token is read-only** (`terraform-talos@pve`, PVEAuditor), so `plan`
  shows drift but `apply` can't change a Proxmox VM. Before granting it write
  access, test on one worker: importing made the provider try to update every
  VM, although nothing differed, and Proxmox refused only because of the token.
- **Any change to champlain restarts it**, even its description. Drain it first.
- `prevent_destroy` is set on the Proxmox VMs and on champlain's disk.
- State is local and git-ignored. It holds no secrets. The Proxmox VMs can be
  re-imported by the `import` blocks if it is lost.

## caspian's VLAN 40 bridge

champlain's NIC is on `br2.40`, which Unraid's own network settings don't know
about. `/boot/config/br2.40.sh` creates it on the 10G bond, and
`/boot/config/go` runs that before Unraid starts, so it exists when VMs
autostart. The host has no address on it.
