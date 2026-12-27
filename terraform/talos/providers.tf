# Run from a workstation for now, not tofu-controller; README.md says why.

# PROXMOX_VE_API_TOKEN (terraform-talos@pve!tofu) comes from the environment.
provider "proxmox" {
  endpoint = "https://pve01.ewatkins.dev:8006/"
}

# libvirt on caspian (Unraid), over SSH with your own key. known_hosts pins the
# host keys: the Go SSH client rejects ~/.ssh/known_hosts if it lists key types
# it doesn't know.
provider "libvirt" {
  uri = "qemu+ssh://root@192.168.30.40/system?sshauth=privkey&keyfile=${pathexpand("~/.ssh/id_ed25519")}&knownhosts=${path.module}/known_hosts"
}

# Only used to register the ISO's schematic with the Image Factory.
provider "talos" {}
