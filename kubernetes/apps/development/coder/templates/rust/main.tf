# Rust: the shared workspace module with rust@stable.
# Repos, Docker, sizes and any extra tools are per workspace (parameters, or
# `mise use -g` inside it). The module is staged as ./modules/workspace by
# `task coder:push template=rust`.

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

  template   = "rust"
  mise_tools = ["rust@stable"]
}
