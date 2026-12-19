# Rust: the shared workspace module with rust@stable and sccache, whose cache
# is the coder-sccache bucket in Garage, so a restarted workspace's first
# build reuses compiled dependencies. Optionally kubectl with the
# coder-calagopus-deploy ServiceAccount (Test panel deploy).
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
  mise_tools      = concat(["rust@stable", "sccache@latest"], data.coder_parameter.test_panel_deploy.value == "true" ? ["kubectl@latest"] : [])
  service_account = data.coder_parameter.test_panel_deploy.value == "true" ? "coder-calagopus-deploy" : ""

  env = {
    # Build output off the NFS home: build scripts (openssl-src) fail there
    # and builds crawl. /tmp is lost on restart; sccache refills it.
    CARGO_TARGET_DIR = "/tmp/cargo-target"
    # libgit2 leaves .fuse_hidden files in ~/.cargo/git on the NFS home,
    # which break the next fetch of a git dependency; git itself doesn't.
    CARGO_NET_GIT_FETCH_WITH_CLI = "true"

    # Runs sccache, or plain rustc while sccache isn't installed (setup_script).
    RUSTC_WRAPPER = "/home/coder/.local/bin/rustc-sccache"
    # Garage in-cluster, path-style. Credentials (AWS_ACCESS_KEY_ID,
    # AWS_SECRET_ACCESS_KEY) come from the coder-sccache Secret.
    SCCACHE_BUCKET        = "coder-sccache"
    SCCACHE_ENDPOINT      = "http://garage-api.storage.svc.cluster.local:3900"
    SCCACHE_REGION        = "us-east-1"
    SCCACHE_S3_USE_SSL    = "false"
    SCCACHE_S3_KEY_PREFIX = "rust"
    # If Garage or the key is unavailable, compile locally instead of
    # failing the build.
    SCCACHE_IGNORE_SERVER_IO_ERROR = "1"
  }
  env_secret = "coder-sccache"

  # cargo fails outright if RUSTC_WRAPPER can't run, so a failed sccache
  # install must not be able to block builds.
  setup_script = <<-EOT
    mkdir -p ~/.local/bin
    cat > ~/.local/bin/rustc-sccache <<'WRAPPER'
    #!/bin/sh
    # Written by the rust template on every start. $1 is the real rustc.
    command -v sccache >/dev/null 2>&1 && exec sccache "$@"
    exec "$@"
    WRAPPER
    chmod +x ~/.local/bin/rustc-sccache
  EOT
}
