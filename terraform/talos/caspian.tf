# champlain: a Talos worker on caspian (Unraid), using its spare RAM.
#
# This owns the VM only. What runs inside it (address, install disk, labels) is
# in talos/topf.yaml, like every other node; the IP and MAC come from there.

locals {
  name    = "champlain"
  address = local.topf["champlain"].ip
  gateway = "192.168.40.1"
  mac     = local.topf["champlain"].data.mac

  memory_gib = 32
  disk_gib   = 100

  # The ISO boots the empty disk once, into maintenance mode. tuppr upgrades
  # Talos after that, so this doesn't need to follow topf.yaml's version.
  iso_version = "v1.14.8"

  # caspian has two sockets, split by parity (even CPUs = socket 0, odd =
  # socket 1), and CPU N's hyperthread is N+28. The PBS VM has socket 0 cores
  # 1-5; this takes cores 1-7 on socket 1 (the last for the emulator).
  vcpu_pins     = ["3", "31", "5", "33", "7", "35", "9", "37", "11", "39", "13", "41"]
  emulator_pins = "15,43"
  numa_node     = "1"
}

# VLAN 40 has no DHCP, so the installer gets its address from the kernel
# command line. It applies to the ISO only; the installed system uses topf's.
# The interface must be named (net.ifnames=0 makes the only NIC eth0): without
# one, Talos put the address on another link and the node never answered.
resource "talos_image_factory_schematic" "iso" {
  schematic = yamlencode({
    customization = {
      extraKernelArgs = [
        "net.ifnames=0",
        "ip=${local.address}::${local.gateway}:255.255.255.0::eth0:off",
      ]
    }
  })
}

resource "libvirt_pool" "this" {
  name = local.name
  type = "dir"

  # The mirrored SSD pool, not /mnt/user, which goes through FUSE.
  target = { path = "/mnt/cache/domains/${local.name}" }

  create = {
    build     = true
    start     = true
    autostart = true
  }
  # Never delete the directory with the pool.
  destroy = { delete = false }
}

resource "libvirt_volume" "iso" {
  name   = "talos-${local.iso_version}.iso"
  pool   = libvirt_pool.this.name
  target = { format = { type = "iso" } }

  create = {
    content = {
      url = "https://factory.talos.dev/image/${talos_image_factory_schematic.iso.id}/${local.iso_version}/metal-amd64.iso"
    }
  }
}

resource "libvirt_volume" "disk" {
  name          = "vdisk1.img"
  pool          = libvirt_pool.this.name
  capacity      = local.disk_gib
  capacity_unit = "GiB"
  allocation    = 0
  target        = { format = { type = "raw" } }

  lifecycle {
    # Holds the node's OpenEBS volumes.
    prevent_destroy = true
  }
}

resource "libvirt_domain" "this" {
  name        = local.name
  type        = "kvm"
  description = "Talos worker ${local.address}. Managed by terraform/talos in talos-cluster; don't edit it in Unraid."
  autostart   = true
  running     = true

  memory      = local.memory_gib
  memory_unit = "GiB"
  vcpu        = length(local.vcpu_pins)

  cpu = {
    mode     = "host-passthrough"
    topology = { sockets = 1, cores = length(local.vcpu_pins) / 2, threads = 2 }
  }

  cpu_tune = {
    vcpu_pin     = [for i, cpu in local.vcpu_pins : { vcpu = i, cpu_set = cpu }]
    emulator_pin = { cpu_set = local.emulator_pins }
  }

  # preferred, not strict: page cache keeps each socket's free memory low.
  numa_tune = {
    memory = { mode = "preferred", nodeset = local.numa_node }
  }

  os = {
    type         = "hvm"
    type_arch    = "x86_64"
    type_machine = "pc-q35-9.2"
    # The ISO only boots while the disk is empty.
    boot_devices = [{ dev = "hd" }, { dev = "cdrom" }]
  }

  features = {
    acpi = true
    apic = {}
  }

  clock = { offset = "utc" }

  on_poweroff = "destroy"
  on_reboot   = "restart"
  on_crash    = "restart"

  # Talos needs time to drain and unmount.
  destroy = { graceful = true }

  devices = {
    disks = [
      {
        device = "disk"
        driver = { name = "qemu", type = "raw", cache = "none", io = "native", discard = "unmap" }
        source = { volume = { pool = libvirt_pool.this.name, volume = libvirt_volume.disk.name } }
        # /dev/sda, which topf's install disk selector expects.
        target = { dev = "sda", bus = "scsi" }
        # The control planes' etcd disks share this SSD pool, over iSCSI.
        io_tune = { write_bytes_sec = 100 * 1024 * 1024 }
      },
      {
        device    = "cdrom"
        read_only = true
        driver    = { name = "qemu", type = "raw" }
        source    = { volume = { pool = libvirt_pool.this.name, volume = libvirt_volume.iso.name } }
        target    = { dev = "sdb", bus = "sata" }
      },
    ]

    controllers = [{ type = "scsi", index = 0, model = "virtio-scsi" }]

    interfaces = [{
      mac    = { address = local.mac }
      model  = { type = "virtio" }
      source = { bridge = { bridge = "br2.40" } }
    }]

    serials  = [{ target = { port = 0 } }]
    consoles = [{ target = { type = "serial", port = 0 } }]

    channels = [{
      source = { unix = { mode = "bind" } }
      target = { virt_io = { name = "org.qemu.guest_agent.0" } }
    }]

    graphics    = [{ vnc = { auto_port = true, listen = "127.0.0.1" } }]
    videos      = [{ model = { type = "vga", vram = 16384, heads = 1, primary = "yes" } }]
    mem_balloon = { model = "none" }
    rngs        = [{ model = "virtio", backend = { random = "/dev/urandom" } }]
  }
}
