locals {
  # One VM per world, named after it (the proxy carries Velocity and the
  # Lobby). Set `enabled` to build a wing; WINGS.md covers doing that one
  # node at a time.
  #
  # address           The VM's own address. While a wing is being built beside
  #                   its old VM it is a temporary .X9; after the cutover it
  #                   is consolidated to .X0 (WINGS.md, step 11).
  # service_addresses Taken over from the old VM at cutover (.X0 for the
  #                   Envoy Backend, .X1 for the game server, spares). Empty
  #                   once consolidated: game servers then listen on .X0.
  # vm_id             50 + the last octet of the wing's address (the proxy,
  #                   on .100, is 5000). Changing it replaces the VM and its
  #                   game data: renumber in Proxmox first (backup, restore
  #                   to the new ID), then move the state (README.md).
  # memory            Panel limits are 8200 MiB per game server and
  #                   2250 + 1125 MiB on the proxy; the rest is the OS,
  #                   Docker and Wings.
  # mac               Fixed, locally administered (02:...), and reads as the
  #                   wing's final address (README.md, "Target addressing").
  #                   It survives rebuilds, so the router and switch see the
  #                   same device; changing it rebuilds the VM.
  # bluemap           Mount the shared BlueMap NFS export. Only servers
  #                   that render a map write to it.
  # second_nic        A second NIC on VLAN 50 with its own address and MAC,
  #                   or null. The proxy's Lobby lives on it, so Velocity and
  #                   the Lobby can both listen on 25565 at their own address
  #                   and MAC. The guest routes replies back out the NIC they
  #                   came in on (templates/user-data.yaml.tftpl).
  # velocity_firewall Sources allowed to open connections to Velocity
  #                   (address:25565), or null. Only the proxy sets it:
  #                   the Oracle relay and the cluster nodes (Gatus).
  # ship_logs         Install Alloy to ship the game servers' logs to Loki
  #                   (Velocity's logins and logouts feed the Grafana relay
  #                   dashboard). Every production wing sets it; not test.
  wings = {
    atlas = {
      enabled           = true
      servers           = "Atlas"
      vm_id             = 5010
      node              = "pve03"
      cores             = 4
      memory            = 12288
      disk              = 32
      address           = "192.168.50.10"
      mac               = "02:00:00:00:50:10"
      service_addresses = []
      bluemap           = true
      second_nic        = null
      velocity_firewall = null
      ship_logs         = true
    }
    iridium = {
      enabled           = true
      servers           = "Iridium"
      vm_id             = 5030
      node              = "pve02"
      cores             = 4
      memory            = 12288
      disk              = 32
      address           = "192.168.50.30"
      mac               = "02:00:00:00:50:30"
      service_addresses = []
      bluemap           = false
      second_nic        = null
      velocity_firewall = null
      ship_logs         = true
    }
    homestead = {
      enabled = true
      servers = "Homestead"
      vm_id   = 5020
      node    = "pve01"
      cores   = 4
      memory  = 12288
      disk    = 64
      # Built on its final address: .20 is free since Iridium's cutover.
      address           = "192.168.50.20"
      mac               = "02:00:00:00:50:20"
      service_addresses = []
      bluemap           = true
      second_nic        = null
      velocity_firewall = null
      ship_logs         = true
    }
    # Minimal wing for the test panel (kubernetes/apps/default/calagopus/test),
    # to try extensions against a real node. Paired with that panel, not the
    # production one.
    test = {
      enabled           = true
      servers           = "the test panel (extension development)"
      vm_id             = 5040
      node              = "pve03"
      cores             = 2
      memory            = 4096
      disk              = 16
      address           = "192.168.50.40"
      mac               = "02:00:00:00:50:40"
      service_addresses = []
      bluemap           = false
      second_nic        = null
      velocity_firewall = null
      ship_logs         = false
    }
    proxy = {
      enabled = true
      servers = "Velocity, Lobby"
      vm_id   = 5000
      node    = "pve01"
      cores   = 2
      memory  = 6144
      disk    = 16
      # Velocity, consolidated onto .100 (WINGS.md, step 11).
      address           = "192.168.50.100"
      mac               = "02:00:00:00:50:01"
      service_addresses = []
      bluemap           = false
      # The Lobby, on its own NIC.
      second_nic = {
        address = "192.168.50.99"
        mac     = "02:00:00:00:50:99"
      }
      velocity_firewall = {
        address = "192.168.50.100"
        sources = ["170.9.242.78/32", "192.168.40.8/29", "192.168.40.16/32", "192.168.40.17/32"]
      }
      # Velocity's logins and logouts to Loki, for the relay dashboard.
      ship_logs = true
    }
  }

  enabled = { for name, wing in local.wings : name => wing if wing.enabled }

  # Every MAC a wing has; any change rebuilds it (replace_triggered_by).
  mac = {
    for name, wing in local.enabled : name =>
    wing.second_nic == null ? wing.mac : "${wing.mac},${wing.second_nic.mac}"
  }

  gateway = "192.168.50.1"
  ssh_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJLUii06o9M7IuYRamEe5tB5GlOlB3zJu7ydmz99gHUc Personal SSH Key"

  # Keep in step with the panel image in
  # kubernetes/apps/default/calagopus/app/helmrelease.yaml.
  wings_version = "release-1.2.11"
  wings_sha256  = "844e6a0ecda5b0298a820da9906d9ce03d0b2fcbfe741ddb40000e091665376e"

  # Ubuntu's minimal cloud image (no snapd, a fraction of the standard
  # image's packages), downloaded once to shared storage by hand: fetching
  # it from here would need Sys.Modify on a node. See README.md.
  image_id = "caspian:import/ubuntu-24.04-minimal-cloudimg-amd64-20261008.qcow2"
}

# A fixed instance-id: cloud-init runs once per VM and never again, even if
# the template below changes. Template changes reach a wing by rebuilding it.
resource "proxmox_virtual_environment_file" "meta_data" {
  for_each = local.enabled

  node_name    = "pve01"
  datastore_id = "wings-snippets"
  content_type = "snippets"
  upload_mode  = "sftp"

  source_raw {
    file_name = "wing-${each.key}-meta-data.yaml"
    data      = <<-EOF
      instance-id: wing-${each.key}
      local-hostname: wing-${each.key}
    EOF
  }
}

resource "proxmox_virtual_environment_file" "user_data" {
  for_each = local.enabled

  node_name    = "pve01"
  datastore_id = "wings-snippets"
  content_type = "snippets"
  upload_mode  = "sftp"

  source_raw {
    file_name = "wing-${each.key}-user-data.yaml"
    data = templatefile("${path.module}/templates/user-data.yaml.tftpl", {
      hostname          = "wing-${each.key}"
      ssh_key           = local.ssh_key
      service_addresses = each.value.service_addresses
      second_nic        = each.value.second_nic
      velocity_firewall = each.value.velocity_firewall
      ship_logs         = each.value.ship_logs
      gateway           = local.gateway
      bluemap           = each.value.bluemap
      wings_version     = local.wings_version
      wings_sha256      = local.wings_sha256
    })
  }
}

resource "proxmox_virtual_environment_vm" "wing" {
  for_each = local.enabled

  name        = "wing-${each.key}"
  description = "Calagopus Wings for ${each.value.servers}. Managed by tofu-controller from terraform/wings."
  # No tags: Proxmox checks tag changes against /vms/<id> only, ignoring
  # the pool, so tagging a new VM needs rights the pool-scoped token lacks
  # (PVE::GuestHelpers::assert_tag_permissions). The pool and the
  # description identify a wing instead.
  node_name = each.value.node
  vm_id     = each.value.vm_id
  # The API token's VM rights reach only this pool, and the PBS job that
  # backs up the wings selects it.
  pool_id = "wings"

  on_boot = true
  started = true
  # Boot after the Talos VMs (orders 1-6), the proxy first. Set in Proxmox
  # by hand; declared here so drift correction doesn't remove it.
  startup {
    order = { proxy = 7, atlas = 8, homestead = 9, iridium = 10, test = 11 }[each.key]
  }
  # No Proxmox protection: rebuilding a wing is a normal operation. Every
  # destroy still needs an approved plan, which is the safeguard.
  # HA may move the VM; follow it rather than recreate it.
  migrate = true
  # Never reboot a running game server to apply a config change.
  reboot_after_update = false
  stop_on_destroy     = true

  agent {
    enabled = true
    trim    = true
  }

  cpu {
    cores = each.value.cores
    type  = "x86-64-v3"
  }

  # No ballooning: Java heaps do not give memory back.
  memory {
    dedicated = each.value.memory
    floating  = 0
  }

  operating_system {
    type = "l26"
  }

  # Serial console only; no emulated display adapter.
  serial_device {}

  vga {
    type = "serial0"
  }

  scsi_hardware = "virtio-scsi-single"

  disk {
    datastore_id = "caspian-fast"
    interface    = "scsi0"
    import_from  = local.image_id
    file_format  = "qcow2"
    size         = each.value.disk
    iothread     = true
    discard      = "on"
  }

  # VLAN 50 is a 1500-MTU network, but the DATA SDN zone is 9000 and a
  # virtio NIC with no MTU set inherits it. At 9000, anything off-VLAN (the
  # NAS on VLAN 60) black-holes large packets: NFS mounts, then hangs.
  network_device {
    bridge      = "Minecrft"
    mtu         = 1500
    mac_address = each.value.mac
  }

  dynamic "network_device" {
    for_each = each.value.second_nic == null ? [] : [each.value.second_nic]
    content {
      bridge      = "Minecrft"
      mtu         = 1500
      mac_address = network_device.value.mac
    }
  }

  initialization {
    datastore_id = "caspian-fast"

    ip_config {
      ipv4 {
        address = "${each.value.address}/24"
        gateway = local.gateway
      }
    }

    # No gateway: one default route in the main table, via the first NIC.
    # The guest gives the second NIC its own routing table instead.
    dynamic "ip_config" {
      for_each = each.value.second_nic == null ? [] : [each.value.second_nic]
      content {
        ipv4 {
          address = "${ip_config.value.address}/24"
        }
      }
    }

    dns {
      servers = [local.gateway]
    }

    meta_data_file_id = proxmox_virtual_environment_file.meta_data[each.key].id
    user_data_file_id = proxmox_virtual_environment_file.user_data[each.key].id
  }

  lifecycle {
    # Bumping the image is for new wings only; it must not replace a
    # running one.
    #
    # Plans apply on merge (approvePlan: auto), and drift is corrected hourly,
    # so leave power state and placement to Proxmox: a wing stopped for a
    # rollback (WINGS.md) must stay stopped, and one HA moved must stay put.
    #
    # cloud-init runs once per VM (fixed instance-id), so a changed template
    # must never touch an existing wing. The provider treats a new snippet
    # file ID as "replace the VM", which would destroy its game data; a
    # template change reaches a wing only by a deliberate rebuild.
    ignore_changes = [
      disk[0].import_from,
      started,
      node_name,
      initialization[0].user_data_file_id,
      initialization[0].meta_data_file_id,
    ]
    # The guest's network config is bound to the MAC on first boot, so a
    # changed MAC would leave the VM with no network after its next reboot.
    # Rebuild instead.
    replace_triggered_by = [terraform_data.mac[each.key]]
  }
}

# HA, so a wing restarts elsewhere if its node dies. Managing HA needs
# Sys.Console on /; the token has it on / only, without propagation, which
# covers the HA API but not the node shell (/nodes/<node>). See README.md.
resource "proxmox_haresource" "wing" {
  for_each = local.enabled

  resource_id = "vm:${proxmox_virtual_environment_vm.wing[each.key].vm_id}"
  state       = "started"
  comment     = "wing-${each.key} (terraform/wings)"
  # Retry a failed start up to 3 times on the node, then try up to 3 other
  # nodes. Unset, Terraform would reset them to Proxmox's defaults (1 and 1).
  max_restart  = 3
  max_relocate = 3

  lifecycle {
    # WINGS.md rolls back by setting the HA state by hand; hourly drift
    # correction must not undo it.
    ignore_changes = [state]
  }
}

resource "terraform_data" "mac" {
  for_each = local.mac
  input    = each.value
}

output "wings" {
  description = "Management address of each wing."
  value       = { for name, wing in local.enabled : "wing-${name}" => wing.address }
}
