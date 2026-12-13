# Node.js projects (JavaScript/TypeScript): Node LTS and pnpm.
# Everything else (repos, Docker, sizes, signing, code-server, Claude Code)
# comes from ../_modules/workspace, staged as ./modules/workspace by
# `task coder:push template=node`.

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

  template       = "node"
  mise_tools     = ["node@lts", "pnpm@latest"]
  apt_packages   = []
  default_cpu    = "4"
  default_memory = "8"
  default_disk   = "30"
}
