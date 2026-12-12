# One workspace per personal project: the project's repos cloned into
# ~/projects on first start, on a disk of its own. Like data-annotation, the
# pod gets no ServiceAccount token and no cluster secrets; cluster work
# belongs in the homelab template.
#
# Git over SSH uses your Coder SSH key (`coder publickey`, or Account → SSH
# key in the UI). Add it once to GitHub and to Forgejo (git.ewatkins.dev) and
# every workspace can clone and push.
#
# To add a project, add it to local.projects and re-push.
# Push with: task coder:push template=dev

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

locals {
  # Project => repos cloned into ~/projects/<name>.
  projects = {
    "drenaslia-pathfinder" = {
      icon = "/emojis/1f9ed.png"
      repos = {
        "drenaslia-pathfinder" = "git@github.com:ewatkins/drenaslia-pathfinder.git"
      }
    }
    "calagopus" = {
      icon = "/emojis/1f419.png"
      repos = {
        "calagopus-anvil" = "git@github.com:ewatkins/calagopus-anvil.git"
        "calagopus-panel" = "https://github.com/calagopus/panel.git"
      }
    }
    "minecraft" = {
      icon = "/emojis/26cf-fe0f.png"
      repos = {
        "atlas"     = "ssh://git@git.ewatkins.dev/minecraft/atlas.git"
        "homestead" = "ssh://git@git.ewatkins.dev/minecraft/homestead.git"
        "iridium"   = "ssh://git@git.ewatkins.dev/minecraft/iridium.git"
        "lobby"     = "ssh://git@git.ewatkins.dev/minecraft/lobby.git"
        "velocity"  = "ssh://git@git.ewatkins.dev/minecraft/velocity.git"
      }
    }
    "scratch" = {
      icon  = "/emojis/1f4dd.png"
      repos = {}
    }
  }

  project = local.projects[data.coder_parameter.project.value]
  # A single-repo project opens straight into its repo.
  workdir = length(local.project.repos) == 1 ? "/home/coder/projects/${keys(local.project.repos)[0]}" : "/home/coder/projects"
  clones  = join("\n", [for name, url in local.project.repos : "clone ${name} ${url}"])

  namespace = "development"
  image     = "codercom/enterprise-base:ubuntu"
  docker    = data.coder_parameter.docker.value
  name      = "coder-${lower(data.coder_workspace_owner.me.name)}-${lower(data.coder_workspace.me.name)}"
  labels = {
    "app.kubernetes.io/name"     = "coder-workspace"
    "app.kubernetes.io/instance" = local.name
    "app.kubernetes.io/part-of"  = "coder"
    "com.coder.workspace.id"     = data.coder_workspace.me.id
    "com.coder.workspace.name"   = data.coder_workspace.me.name
    "com.coder.user.username"    = data.coder_workspace_owner.me.name
    "com.coder.template"         = "dev"
    "ewatkins.dev/project"       = data.coder_parameter.project.value
  }
}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_parameter" "project" {
  name         = "project"
  display_name = "Project"
  description  = "Repos to clone into ~/projects on first start."
  type         = "string"
  default      = "scratch"
  mutable      = false
  order        = 1
  dynamic "option" {
    for_each = local.projects
    content {
      name  = option.key
      value = option.key
      icon  = option.value.icon
    }
  }
}

data "coder_parameter" "docker" {
  name         = "docker"
  display_name = "Docker"
  description  = "Run a Docker daemon next to the workspace (privileged sidecar)."
  type         = "bool"
  default      = "false"
  mutable      = true
  order        = 2
}

data "coder_parameter" "cpu" {
  name         = "cpu"
  display_name = "CPU cores"
  type         = "number"
  default      = "4"
  mutable      = true
  order        = 3
  option {
    name  = "2"
    value = "2"
  }
  option {
    name  = "4"
    value = "4"
  }
  option {
    name  = "8"
    value = "8"
  }
}

data "coder_parameter" "memory" {
  name         = "memory"
  display_name = "Memory (GiB)"
  type         = "number"
  default      = "8"
  mutable      = true
  order        = 4
  option {
    name  = "4"
    value = "4"
  }
  option {
    name  = "8"
    value = "8"
  }
  option {
    name  = "16"
    value = "16"
  }
}

data "coder_parameter" "disk" {
  name         = "disk"
  display_name = "Home disk (GiB)"
  type         = "number"
  default      = "30"
  mutable      = false
  order        = 5
  validation {
    min = 10
    max = 200
  }
}

resource "coder_agent" "main" {
  os   = "linux"
  arch = "amd64"
  dir  = local.workdir

  env = {
    GIT_AUTHOR_NAME     = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_AUTHOR_EMAIL    = data.coder_workspace_owner.me.email
    GIT_COMMITTER_NAME  = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_COMMITTER_EMAIL = data.coder_workspace_owner.me.email
  }

  # Best-effort: a failed step is logged and the terminal still comes up.
  startup_script = <<-EOT
    # The home PVC starts empty; seed the image's dotfiles once.
    if [ ! -f ~/.init_done ]; then
      cp -rT /etc/skel ~ || true
      touch ~/.init_done
    fi

    # Host keys for the git remotes, so the first clone doesn't stop on a prompt.
    mkdir -p ~/.ssh && chmod 700 ~/.ssh
    for h in github.com git.ewatkins.dev; do
      ssh-keygen -F "$h" -f ~/.ssh/known_hosts >/dev/null 2>&1 || ssh-keyscan "$h" >> ~/.ssh/known_hosts 2>/dev/null
    done

    # Commit signing with the Coder subkey (coder-gpg-signing). Re-imported on
    # every start (idempotent); the agent's git identity is eric@ewatkins.dev,
    # which matches the key's uid, so GitHub and Forgejo show Verified.
    if [ -r /var/run/secrets/gpg/signing.asc ]; then
      # The image ships gpg without gpg-agent, which gpg needs to import and
      # sign. apt lands on the rootfs, so this runs on every start (seconds).
      command -v gpg-agent >/dev/null || { sudo apt-get update -qq && sudo apt-get install -y -qq --no-install-recommends gpg-agent; } >/dev/null 2>&1
      mkdir -p ~/.gnupg && chmod 700 ~/.gnupg
      gpg --batch --import /var/run/secrets/gpg/signing.asc >/dev/null 2>&1 || echo "gpg import failed" >&2
      # Trust your own key locally, so `git log --show-signature` reads Good
      # (G) instead of good-but-unknown (U). Verification on GitHub and
      # Forgejo doesn't depend on this.
      gpg --list-keys --with-colons 2>/dev/null | awk -F: '/^fpr/{print $10":6:"; exit}' | gpg --batch --import-ownertrust >/dev/null 2>&1
      git config --global user.signingkey "$(cat /var/run/secrets/gpg/key-id)!"
      git config --global commit.gpgsign true
      git config --global tag.gpgSign true
    fi

    # Clone the project's repos once; after that they're yours to manage.
    # Git over SSH authenticates with your Coder SSH key (GIT_SSH_COMMAND is
    # set by the agent).
    mkdir -p ~/projects
    clone() {
      [ -d ~/projects/"$1"/.git ] && return 0
      git clone "$2" ~/projects/"$1" || echo "clone of $1 failed: is your Coder SSH key on the remote?" >&2
    }
    ${local.clones}

    # mise for language runtimes (node, java, rust, ...): installs into the
    # home volume, so runtimes survive restarts, unlike apt on the rootfs.
    if [ ! -x ~/.local/bin/mise ]; then
      curl -fsSL https://mise.run | sh || echo "mise install failed" >&2
    fi
    grep -q 'mise activate' ~/.bashrc 2>/dev/null || echo 'eval "$(~/.local/bin/mise activate bash)"' >> ~/.bashrc

    # VS Code in the browser.
    if [ ! -x ~/.cache/code-server/bin/code-server ]; then
      curl -fsSL https://code-server.dev/install.sh | sh -s -- --method=standalone --prefix=$HOME/.cache/code-server \
        || echo "code-server install failed" >&2
    fi
    ~/.cache/code-server/bin/code-server --auth none --bind-addr 127.0.0.1:13337 \
      --disable-telemetry --disable-update-check >/tmp/code-server.log 2>&1 &

    # Claude Code: installs to ~/.local/bin, self-updates after that.
    if [ ! -x ~/.local/bin/claude ]; then
      curl -fsSL https://claude.ai/install.sh | bash || echo "claude install failed" >&2
    fi
  EOT

  metadata {
    display_name = "CPU"
    key          = "cpu"
    script       = "coder stat cpu"
    interval     = 10
    timeout      = 1
  }
  metadata {
    display_name = "Memory"
    key          = "mem"
    script       = "coder stat mem"
    interval     = 10
    timeout      = 1
  }
  metadata {
    display_name = "Home disk"
    key          = "disk"
    script       = "coder stat disk --path $HOME"
    interval     = 60
    timeout      = 1
  }
}

resource "coder_app" "code_server" {
  agent_id     = coder_agent.main.id
  slug         = "code-server"
  display_name = "VS Code"
  icon         = "/icon/code.svg"
  url          = "http://localhost:13337/?folder=${local.workdir}"
  subdomain    = false
  share        = "owner"

  healthcheck {
    url       = "http://localhost:13337/healthz"
    interval  = 5
    threshold = 6
  }
}

resource "kubernetes_persistent_volume_claim_v1" "home" {
  metadata {
    name      = "${local.name}-home"
    namespace = local.namespace
    labels    = local.labels
  }
  wait_until_bound = false
  spec {
    access_modes = ["ReadWriteOnce"]
    # Node-local and fast, and works for Docker's overlay2. The workspace is
    # pinned to the node its disk is on.
    storage_class_name = "openebs-hostpath"
    resources {
      requests = {
        storage = "${data.coder_parameter.disk.value}Gi"
      }
    }
  }
}

resource "kubernetes_pod_v1" "main" {
  count = data.coder_workspace.me.start_count

  metadata {
    name      = local.name
    namespace = local.namespace
    labels    = local.labels
  }

  spec {
    hostname                         = lower(data.coder_workspace.me.name)
    automount_service_account_token  = false
    enable_service_links             = false
    termination_grace_period_seconds = 10

    security_context {
      run_as_user            = 1000
      run_as_group           = 1000
      fs_group               = 1000
      fs_group_change_policy = "OnRootMismatch"
    }

    container {
      name              = "dev"
      image             = local.image
      image_pull_policy = "Always"
      command           = ["sh", "-c", coder_agent.main.init_script]

      env {
        name  = "CODER_AGENT_TOKEN"
        value = coder_agent.main.token
      }
      dynamic "env" {
        for_each = local.docker ? [1] : []
        content {
          name  = "DOCKER_HOST"
          value = "unix:///run/dind/docker.sock"
        }
      }

      security_context {
        run_as_user = 1000
      }

      resources {
        requests = {
          cpu    = "250m"
          memory = "512Mi"
        }
        limits = {
          cpu    = data.coder_parameter.cpu.value
          memory = "${data.coder_parameter.memory.value}Gi"
        }
      }

      volume_mount {
        name       = "home"
        mount_path = "/home/coder"
      }
      # Outside $HOME: a mount inside the PVC makes kubelet create root-owned
      # parent directories there.
      volume_mount {
        name       = "gpg"
        mount_path = "/var/run/secrets/gpg"
        read_only  = true
      }
      dynamic "volume_mount" {
        for_each = local.docker ? [1] : []
        content {
          name       = "dind-socket"
          mount_path = "/run/dind"
        }
      }
    }

    # Same Docker sidecar as data-annotation: socket over an emptyDir, never a
    # TCP port. Privileged, so root on the node.
    dynamic "container" {
      for_each = local.docker ? [1] : []
      content {
        name    = "dind"
        image   = "docker.io/library/docker:29-dind"
        command = ["dind", "dockerd", "--host=unix:///run/dind/docker.sock", "--group=1000"]

        security_context {
          privileged  = true
          run_as_user = 0
        }

        resources {
          requests = {
            cpu    = "50m"
            memory = "256Mi"
          }
          limits = {
            memory = "${data.coder_parameter.memory.value}Gi"
          }
        }

        volume_mount {
          name       = "dind-socket"
          mount_path = "/run/dind"
        }
        volume_mount {
          name       = "home"
          mount_path = "/var/lib/docker"
          sub_path   = ".docker-data"
        }
      }
    }

    volume {
      name = "home"
      persistent_volume_claim {
        claim_name = kubernetes_persistent_volume_claim_v1.home.metadata[0].name
      }
    }
    volume {
      name = "gpg"
      secret {
        secret_name = "coder-gpg-signing"
        # The pod's fsGroup (1000) owns the files, so group-read is enough.
        default_mode = "0440"
        # A workspace still starts if the secret is missing; it just
        # doesn't sign.
        optional = true
      }
    }
    dynamic "volume" {
      for_each = local.docker ? [1] : []
      content {
        name = "dind-socket"
        empty_dir {}
      }
    }
  }
}

resource "coder_metadata" "home" {
  resource_id = kubernetes_persistent_volume_claim_v1.home.id
  hide        = true
  item {
    key   = "size"
    value = "${data.coder_parameter.disk.value}Gi"
  }
}
