terraform {
  required_version = ">= 1.10"

  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "9.15.0"
    }
  }

  # No backend block: tofu-controller stores the state in the Secret
  # tfstate-default-oracle-uptime in the oracle-uptime namespace, beside the
  # Terraform object (kubernetes/apps/observability/gatus-external).
}
