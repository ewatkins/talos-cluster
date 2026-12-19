# Rust: the shared workspace module with rust@stable, and optionally kubectl
# with the coder-calagopus-deploy ServiceAccount (Test panel deploy).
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

data "coder_parameter" "test_panel_deploy" {
  name         = "test_panel_deploy"
  display_name = "Test panel deploy"
  description  = "Mount the coder-calagopus-deploy ServiceAccount and install kubectl, so Anvil's scripts/deploy-test-panel.sh can deploy to the Calagopus test panel. It can do nothing outside calagopus-test."
  type         = "bool"
  default      = "false"
  mutable      = true
  order        = 7
}

module "workspace" {
  source = "./modules/workspace"

  template        = "rust"
  mise_tools      = concat(["rust@stable"], data.coder_parameter.test_panel_deploy.value == "true" ? ["kubectl@latest"] : [])
  service_account = data.coder_parameter.test_panel_deploy.value == "true" ? "coder-calagopus-deploy" : ""
}
