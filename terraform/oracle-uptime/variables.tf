# All of these come from oracle-uptime-secret, so neither the tenancy, the API
# key nor the home IP is in this public repo.
variable "tenancy_ocid" {
  description = "Tenancy OCID, for the provider."
  type        = string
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
  description = "Token of the Cloudflare Tunnel that serves status.ewatkins.dev and uptime.ewatkins.dev."
  type        = string
  sensitive   = true
}

variable "availability_domain" {
  description = "AD number (1-3) for the uptime VM; change it if A1 is out of capacity."
  type        = number
  default     = 1
}

variable "gatus_push_token" {
  description = "Bearer token the cluster's gatus-push uses for the VM Gatus's external-endpoints (GATUS_PUSH_TOKEN in the oci-uptime Bitwarden item)."
  type        = string
  sensitive   = true
  # Empty only so plans work before Bitwarden has it; config.yaml needs it.
  default = ""
}
