# The external Gatus (status.ewatkins.dev, also uptime.ewatkins.dev), moved here from a GCP VM: one
# small VM in its own compartment (uptime) and VCN, apart from the
# Minecraft relay's (terraform/oracle-relay). It takes no inbound traffic but
# SSH; a Cloudflare Tunnel publishes Gatus. The checks and the compose file sit beside this
# file and the VM pulls them from main (cloud-init.yaml), so only a
# cloud-init change needs a new VM. E2.1.Micro isn't offered in
# us-chicago-1, so this is A1 like the relay: 1 OCPU + 2 GB here and 1 + 6
# there, inside Always Free's 4 + 24 (and 2 VCNs).

locals {
  # The uptime compartment, apart from minecraft-relay. The uptime user's API
  # key (oci-uptime) can manage only this compartment, through the uptime
  # group's IAM policy (made by hand in the console).
  compartment_ocid = "ocid1.compartment.oc1..aaaaaaaa3jeams5hnq22aylxpyuieiozqsvrmr2kumcvompqqoazxwkwacdq"
  ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJLUii06o9M7IuYRamEe5tB5GlOlB3zJu7ydmz99gHUc ewatkins@ewatkins-pc"
}

data "oci_identity_availability_domains" "ads" {
  compartment_id = local.compartment_ocid
}

# The newest Ubuntu 24.04 Minimal build for A1 (Arm images carry
# "aarch64" in their version). Only read at create time; a
# newer image doesn't replace the VM (ignore_changes below).
data "oci_core_images" "ubuntu" {
  compartment_id           = local.compartment_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04 Minimal aarch64"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
}

resource "oci_core_vcn" "uptime" {
  compartment_id = local.compartment_ocid
  display_name   = "uptime-vcn"
  cidr_blocks    = ["10.1.0.0/16"]
  dns_label      = "uptime"
}

resource "oci_core_internet_gateway" "uptime" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.uptime.id
  display_name   = "uptime-igw"
  enabled        = true
}

resource "oci_core_route_table" "uptime" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.uptime.id
  display_name   = "uptime"

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.uptime.id
  }
}

# Nothing comes in but SSH; Gatus is reached through the tunnel, which only
# dials out.
resource "oci_core_security_list" "uptime" {
  compartment_id = local.compartment_ocid
  vcn_id         = oci_core_vcn.uptime.id
  display_name   = "uptime"

  egress_security_rules {
    destination      = "0.0.0.0/0"
    destination_type = "CIDR_BLOCK"
    protocol         = "all"
    stateless        = false
  }

  ingress_security_rules {
    description = "SSH from home"
    source      = var.ssh_source_cidr
    source_type = "CIDR_BLOCK"
    protocol    = "6"
    stateless   = false
    tcp_options {
      min = 22
      max = 22
    }
  }

  # Extra SSH sources (work, ...), the same list the relay uses.
  dynamic "ingress_security_rules" {
    for_each = toset(compact([for c in split(",", var.ssh_extra_cidrs) : trimspace(c)]))
    content {
      description = "SSH"
      source      = ingress_security_rules.value
      source_type = "CIDR_BLOCK"
      protocol    = "6"
      stateless   = false
      tcp_options {
        min = 22
        max = 22
      }
    }
  }

  # Path MTU discovery: "fragmentation needed" from anywhere.
  ingress_security_rules {
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    protocol    = "1"
    stateless   = false
    icmp_options {
      type = 3
      code = 4
    }
  }
}

resource "oci_core_subnet" "uptime" {
  compartment_id             = local.compartment_ocid
  vcn_id                     = oci_core_vcn.uptime.id
  display_name               = "uptime-subnet"
  cidr_block                 = "10.1.0.0/24"
  dns_label                  = "pub"
  route_table_id             = oci_core_route_table.uptime.id
  security_list_ids          = [oci_core_security_list.uptime.id]
  dhcp_options_id            = oci_core_vcn.uptime.default_dhcp_options_id
  prohibit_public_ip_on_vnic = false
  prohibit_internet_ingress  = false
}

resource "oci_core_instance" "uptime" {
  compartment_id      = local.compartment_ocid
  availability_domain = data.oci_identity_availability_domains.ads.availability_domains[var.availability_domain - 1].name
  display_name        = "uptime"
  shape               = "VM.Standard.A1.Flex"

  shape_config {
    ocpus         = 1
    memory_in_gbs = 2
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = 50
  }

  create_vnic_details {
    subnet_id        = oci_core_subnet.uptime.id
    # No ephemeral IP: the reserved one below takes its place (a private IP
    # holds only one public IP).
    assign_public_ip = false
    hostname_label   = "uptime"
  }

  metadata = {
    ssh_authorized_keys = local.ssh_public_key
    user_data = base64encode(templatefile("${path.module}/cloud-init.yaml", {
      ssh_public_key    = local.ssh_public_key
      pushover_token    = var.pushover_token
      pushover_user_key = var.pushover_user_key
      home_wan_ip       = trimsuffix(var.ssh_source_cidr, "/32")
      tunnel_token      = var.tunnel_token
      gatus_push_token  = var.gatus_push_token
    }))
  }

  # cloud-init only runs at first boot, so a new image or a rotated secret
  # must not rebuild the VM (and lose Gatus's history) on its own. To roll
  # one out, taint the instance or edit /opt/gatus on the VM.
  lifecycle {
    ignore_changes = [metadata, source_details, availability_domain]
  }
}

# A reserved IP, so the address survives a rebuild: Grafana labels the
# checks' source address as External Gatus (external_gatus_ip in Bitwarden's
# grafana-ip-labels), and SSH needs no lookup. It is also the VM's only route
# out, so losing it stops every check.
data "oci_core_vnic_attachments" "uptime" {
  compartment_id = local.compartment_ocid
  instance_id    = oci_core_instance.uptime.id
}

data "oci_core_private_ips" "uptime" {
  vnic_id = data.oci_core_vnic_attachments.uptime.vnic_attachments[0].vnic_id
}

resource "oci_core_public_ip" "uptime" {
  compartment_id = local.compartment_ocid
  display_name   = "uptime"
  lifetime       = "RESERVED"
  private_ip_id  = data.oci_core_private_ips.uptime.private_ips[0].id

  lifecycle {
    prevent_destroy = true
  }
}

output "uptime_public_ip" {
  description = "Reserved public IP of the uptime VM."
  value       = oci_core_public_ip.uptime.ip_address
}
