# All of these come from oracle-uptime-secret, so neither the tenancy, the API
# key nor the home IP is in this public repo.
variable "tenancy_ocid" {
  description = "Tenancy OCID, for the provider."
  type        = string
}

# Not from the secret: the uptime compartment, apart from minecraft-relay. The
# API key's group is granted it by an IAM policy made in the console.
variable "compartment_ocid" {
  description = "The uptime compartment."
  type        = string
  default     = "ocid1.compartment.oc1..aaaaaaaa3jeams5hnq22aylxpyuieiozqsvrmr2kumcvompqqoazxwkwacdq"
}

variable "user_ocid" {
  description = "API user the key belongs to."
  type        = string
}

variable "fingerprint" {
  description = "Fingerprint of the API key."
  type        = string
}

variable "private_key" {
  description = "PEM private key of the API key."
  type        = string
  sensitive   = true
}

variable "region" {
  description = "OCI region (us-chicago-1)."
  type        = string
}

variable "ssh_source_cidr" {
  description = "The only source allowed to SSH to the uptime VM (home, /32)."
  type        = string
  sensitive   = true
}

variable "ssh_extra_cidrs" {
  description = "More sources allowed to SSH to the uptime VM (e.g. work), comma-separated CIDRs; may be empty."
  type        = string
  sensitive   = true
  default     = ""
}

variable "pushover_token" {
  description = "Pushover application token for Gatus alerts."
  type        = string
  sensitive   = true
}

variable "pushover_user_key" {
  description = "Pushover user key for Gatus alerts."
  type        = string
  sensitive   = true
}

variable "tunnel_token" {
  description = "Token of the Cloudflare Tunnel that serves uptime.ewatkins.dev."
  type        = string
  sensitive   = true
}

variable "availability_domain" {
  description = "AD number (1-3) for the uptime VM; change it if A1 is out of capacity."
  type        = number
  default     = 1
}
