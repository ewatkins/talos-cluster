# Java projects and the Minecraft server repos: Temurin JDK 21.
# Everything else (repos, Docker, sizes, signing, code-server, Claude Code)
# comes from ../_modules/workspace, staged as ./modules/workspace by
# `task coder:push template=java`.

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

  template       = "java"
  mise_tools     = ["java@temurin-21"]
  apt_packages   = []
  default_cpu    = "4"
  default_memory = "8"
  default_disk   = "30"
}
