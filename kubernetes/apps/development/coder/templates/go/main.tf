# Go: the shared workspace module with go@latest.
# Repos, Docker, sizes and any extra tools are per workspace (parameters, or
# `mise use -g` inside it). The module is staged as ./modules/workspace by
# `task coder:push template=go`.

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

module "workspace" {
  source = "./modules/workspace"

  template   = "go"
  mise_tools = ["go@latest"]
}
