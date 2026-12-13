# Kubernetes: the shared workspace module with kubectl and helm, and a
# choice of cluster access through a pre-created ServiceAccount (app/rbac.yaml),
# so kubectl works in-cluster with no kubeconfig.
# Repos, Docker, sizes and any extra tools are per workspace (parameters, or
# `mise use -g` inside it). The module is staged as ./modules/workspace by
# `task coder:push template=kubernetes`.

terraform {
  required_providers {
    coder = {
      source = "coder/coder"
    }
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
  }
}

provider "kubernetes" {}

data "coder_parameter" "access" {
  name         = "access"
  display_name = "Cluster access"
  description  = "What kubectl in the workspace can do in this cluster."
  type         = "string"
  default      = "view"
  mutable      = true
  order        = 7
  option {
    name        = "None"
    description = "No ServiceAccount token: use your own kubeconfig."
    value       = "none"
  }
  option {
    name        = "Read-only"
    description = "The built-in view role: read most resources, not Secrets."
    value       = "view"
  }
  option {
    name        = "Cluster admin"
    description = "Full control of the cluster."
    value       = "admin"
  }
}

module "workspace" {
  source = "./modules/workspace"

  template        = "kubernetes"
  mise_tools      = ["kubectl@latest", "helm@latest"]
  service_account = lookup({ view = "coder-cluster-view", admin = "coder-cluster-admin" }, data.coder_parameter.access.value, "")
}
