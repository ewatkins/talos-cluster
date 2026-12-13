# Rust projects, including Rust backends with a TypeScript frontend (calagopus):
# stable Rust via rustup, clang for crates with C code, and Node LTS + pnpm.
# Larger defaults: release builds of a big workspace want the cores and RAM.
# Everything else (repos, Docker, sizes, signing, code-server, Claude Code)
# comes from ../_modules/workspace, staged as ./modules/workspace by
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

  template       = "rust"
  mise_tools     = ["rust@stable", "node@lts", "pnpm@latest"]
  apt_packages   = ["clang"]
  default_cpu    = "8"
  default_memory = "16"
  default_disk   = "50"
}
