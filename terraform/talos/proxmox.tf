# The six Talos VMs on Proxmox. They were built by hand and imported; this owns
# the VMs, and talos/topf.yaml owns what runs inside them.

locals {
  # Name, IP, MAC, role and host are defined once, in topf.yaml.
  topf = { for node in yamldecode(file("${path.module}/../../talos/topf.yaml")).nodes : node.host => node }

  proxmox = {
    superior = { vm_id = 4001, order = 1, hotplug = "disk,network,usb" }
    huron    = { vm_id = 4002, order = 2 }
    michigan = { vm_id = 4003, order = 3 }
    erie     = { vm_id = 4004, order = 4 }
    ontario  = { vm_id = 4005, order = 5 }
    # Standard VGA, because VirtIO-GPU claims the renderD128 that Jellyfin's
    # encoding.xml points at (see talos/schematics/worker.yaml).
    tahoe = { vm_id = 4006, order = 6, vga = "std", vga_memory = 512 }
  }
}

import {
  for_each = local.proxmox
  to       = proxmox_virtual_environment_vm.node[each.key]
  id       = "${local.topf[each.key].data.pve}/${each.value.vm_id}"
}

import {
  for_each = local.proxmox
  to       = proxmox_haresource.node[each.key]
  id       = "vm:${each.value.vm_id}"
}

resource "proxmox_virtual_environment_vm" "node" {
  for_each = local.proxmox

  name      = each.key
  vm_id     = each.value.vm_id
  node_name = local.topf[each.key].data.pve
  tags      = sort([local.topf[each.key].ip, local.topf[each.key].role, "vlan40"])

  on_boot       = true
  boot_order    = each.key == "tahoe" ? ["scsi0", "net0"] : ["scsi0"]
  scsi_hardware = "virtio-scsi-single"
  tablet_device = each.key == "tahoe"
  hotplug       = try(each.value.hotplug, null)

  # A changed setting waits for the node's next planned reboot.
  reboot_after_update = false

  startup {
    order = each.value.order
  }

  cpu {
    cores = 4
    type  = "x86-64-v3"
  }

  # MiB. Control planes keep more for the API server and etcd.
  memory {
    dedicated = local.topf[each.key].role == "control-plane" ? 16384 : 8192
  }

  operating_system {
    type = "l26"
  }

  agent {
    enabled = true
  }

  vga {
    type   = try(each.value.vga, "virtio")
    memory = try(each.value.vga_memory, null)
  }

  # Control planes are on shared iSCSI with a second disk; workers are on local
  # NVMe.
  dynamic "disk" {
    for_each = local.topf[each.key].role == "control-plane" ? { scsi0 = 100, scsi1 = 10 } : { scsi0 = 100 }
    content {
      interface    = disk.key
      size         = disk.value
      datastore_id = local.topf[each.key].role == "control-plane" ? "caspian-fast" : "local-lvm"
      file_format  = local.topf[each.key].role == "control-plane" ? "qcow2" : "raw"
      discard      = "on"
      iothread     = true
      ssd          = true
    }
  }

  dynamic "hostpci" {
    for_each = local.topf[each.key].role == "worker" ? [1] : []
    content {
      device  = "hostpci0"
      mapping = "intel-igpu"
      mdev    = "i915-GVTg_V5_8"
      rombar  = true
    }
  }

  lifecycle {
    prevent_destroy = true

    ignore_changes = [
      # Placement and power state belong to Proxmox HA and the rolling upgrade.
      node_name,
      started,
      # The control planes set `agent: 1,freeze-fs=0` by hand; the provider
      # can't express freeze-fs and would drop it.
      agent,
      # The NIC is net1 on every node but tahoe (net0). The provider numbers
      # NICs by list position, so managing it would move it to net0.
      network_device,
    ]
  }
}

# Pinned with auto-rebalance off, so etcd never has two members on one host.
# Workers can't move at all (iGPU, local disks).
resource "proxmox_haresource" "node" {
  for_each = local.proxmox

  resource_id    = "vm:${each.value.vm_id}"
  state          = "started"
  auto_rebalance = false
  max_restart    = 3
  max_relocate   = local.topf[each.key].role == "control-plane" ? 3 : 0
}
