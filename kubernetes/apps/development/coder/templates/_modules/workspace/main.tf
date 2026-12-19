# Shared body of the language templates (node, rust, java): a one-replica Deployment plus a
# home PVC per workspace, the workspace's repos cloned into ~/projects, and
# one language toolchain installed with mise into the home volume. Each
# template is a thin main.tf that only names its toolchain.
#
# `task coder:push` copies this directory into the template as
# ./modules/workspace before pushing, since Coder only uploads the template's
# own directory.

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

variable "template" {
  description = "Template name, for pod labels."
  type        = string
}

variable "mise_tools" {
  description = "mise tools installed globally on start, e.g. [\"node@lts\"]. gh is always added."
  type        = list(string)
}

variable "service_account" {
  description = "ServiceAccount for the pod, whose token is mounted so kubectl works in-cluster. Empty: no token and no API access."
  type        = string
  default     = ""
}

variable "env" {
  description = "Extra environment variables for the workspace container, e.g. a toolchain's cache settings."
  type        = map(string)
  default     = {}
}

variable "env_secret" {
  description = "Secret in the development namespace loaded as environment variables (envFrom). Optional: a workspace still starts without it. Empty: none."
  type        = string
  default     = ""
}

variable "setup_script" {
  description = "Shell snippet run early in the startup script, before the clones and the toolchain install. Empty: none."
  type        = string
  default     = ""
}

variable "default_cpu" {
  type    = string
  default = "4"
}

variable "default_memory" {
  type    = string
  default = "8"
}

variable "default_disk" {
  type    = string
  default = "30"
}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_parameter" "repos" {
  name         = "repos"
  display_name = "Git repositories"
  description  = "Cloned into ~/projects on first start, over SSH with your Coder key (git@github.com:..., ssh://git@git.ewatkins.dev/...). Leave empty for a blank workspace."
  type         = "list(string)"
  form_type    = "tag-select"
  default      = jsonencode([])
  mutable      = true
  order        = 1
}

data "coder_parameter" "dotfiles" {
  name         = "dotfiles"
  display_name = "Dotfiles"
  description  = "Git URL of your dotfiles repo, applied with `coder dotfiles` on every start (its install.sh, or dotfile symlinks). Leave empty for none."
  type         = "string"
  default      = ""
  mutable      = true
  order        = 6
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
  default      = var.default_cpu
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
  default      = var.default_memory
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
  default      = var.default_disk
  mutable      = false
  order        = 5
  validation {
    min = 10
    max = 200
  }
}

locals {
  repos = jsondecode(data.coder_parameter.repos.value)
  # Clone directory = the repo's last path segment without .git; works for
  # both git@host:owner/repo.git and ssh://git@host/owner/repo.git.
  repo_dirs = { for url in local.repos : regex("([^/:]+?)(?:\\.git)?/?$", url)[0] => url }
  workdir   = length(local.repo_dirs) == 1 ? "/home/coder/projects/${keys(local.repo_dirs)[0]}" : "/home/coder/projects"
  clones    = join("\n", [for dir, url in local.repo_dirs : "clone '${dir}' '${url}'"])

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
    "com.coder.template"         = var.template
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

    # Template-specific setup (var.setup_script).
    ${var.setup_script}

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

    # Clone the repos once; after that they're yours to manage. Repos added
    # to the parameter later are cloned on the next start. Git over SSH
    # authenticates with your Coder SSH key (GIT_SSH_COMMAND is set by the agent).
    mkdir -p ~/projects
    clone() {
      [ -d ~/projects/"$1"/.git ] && return 0
      git clone "$2" ~/projects/"$1" || echo "clone of $1 failed: is your Coder SSH key on the remote?" >&2
    }
    ${local.clones}

    # Toolchain: mise installs into the home volume, so it survives restarts,
    # unlike apt on the rootfs. Its shims are on PATH (see the pod env), so
    # the tools work in every shell, VS Code task and script. A workspace adds
    # its own tools with `mise use -g <tool>`; they land in the same global
    # config in the home volume, so they persist too.
    if [ ! -x ~/.local/bin/mise ]; then
      curl -fsSL https://mise.run | sh || echo "mise install failed" >&2
    fi
    grep -q 'mise activate' ~/.bashrc 2>/dev/null || echo 'eval "$(~/.local/bin/mise activate bash)"' >> ~/.bashrc
    # gh comes with every template, so PRs and Actions work out of the box
    # (`gh auth login` once; the token is kept in the home volume).
    MISE_YES=1 ~/.local/bin/mise use --global gh@latest ${join(" ", var.mise_tools)} || echo "mise toolchain install failed" >&2
    ~/.local/bin/mise reshim >/dev/null 2>&1

    # VS Code in the browser, and Claude Code (~/.local/bin, self-updates).
    if [ ! -x ~/.cache/code-server/bin/code-server ]; then
      curl -fsSL https://code-server.dev/install.sh | sh -s -- --method=standalone --prefix=$HOME/.cache/code-server \
        || echo "code-server install failed" >&2
    fi
    if [ ! -x ~/.local/bin/claude ]; then
      curl -fsSL https://claude.ai/install.sh | bash || echo "claude install failed" >&2
    fi

    # Personal setup (theme, extensions, editor and Claude settings) comes
    # from the owner's dotfiles repo, not the template. Applied on every
    # start, before code-server and Claude run, so neither writes over it.
    %{ if data.coder_parameter.dotfiles.value != "" ~}
    PATH="$HOME/.cache/code-server/bin:$PATH" coder dotfiles --yes '${data.coder_parameter.dotfiles.value}' \
      || echo "dotfiles failed" >&2
    %{ endif ~}

    # Trust every clone in Claude Code, so it never stops on "Do you trust
    # the files in this folder?" (as the old code-server pod did).
    [ -s ~/.claude.json ] || echo '{}' > ~/.claude.json
    find ~/projects -mindepth 2 -maxdepth 3 -name .git -type d -printf '%h\n' | jq -R . | jq -s . > /tmp/clones.json
    jq --slurpfile r /tmp/clones.json 'reduce $r[0][] as $d (.; .projects[$d] = ((.projects[$d] // {}) + {hasTrustDialogAccepted: true}))' \
      ~/.claude.json > ~/.claude.json.tmp && mv ~/.claude.json.tmp ~/.claude.json || rm -f ~/.claude.json.tmp

    # Same flags as the old code-server pod: no Restricted Mode (every folder
    # is your own clone), editor layout kept on the server rather than per
    # browser, and an empty window unless the app link names a folder.
    ~/.cache/code-server/bin/code-server --auth none --bind-addr 127.0.0.1:13337 \
      --disable-workspace-trust --enable-remote-storage --ignore-last-opened \
      --disable-telemetry --disable-update-check >/tmp/code-server.log 2>&1 &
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
  display_name = "VS Code (Browser)"
  icon         = "/icon/code.svg"
  # A normal browser tab, not Coder's default pop-up "slim window".
  open_in      = "tab"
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
    # NFS on caspian's SSD mirror (kubernetes-fast, exported without
    # all_squash, so files keep uid 1000). Not tied to a node, so the
    # workspace starts wherever there's room. NFS doesn't enforce the size.
    storage_class_name = "nfs-fast"
    resources {
      requests = {
        storage = "${data.coder_parameter.disk.value}Gi"
      }
    }
  }
}

resource "kubernetes_deployment_v1" "main" {
  count = data.coder_workspace.me.start_count
  # The build finishes once the Deployment exists; the agent connecting is
  # what says the workspace is up (same as Coder's kubernetes example).
  wait_for_rollout = false

  metadata {
    name      = local.name
    namespace = local.namespace
    labels    = local.labels
  }

  spec {
    replicas = 1
    selector {
      match_labels = {
        "app.kubernetes.io/instance" = local.name
      }
    }
    # The home PVC is ReadWriteOnce: the old pod goes before the new one starts.
    strategy {
      type = "Recreate"
    }

    template {
      metadata {
        labels = local.labels
      }

      spec {
        hostname                         = lower(data.coder_workspace.me.name)
        # No Kubernetes API access unless the template passes a ServiceAccount.
        service_account_name            = var.service_account != "" ? var.service_account : null
        automount_service_account_token = var.service_account != ""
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
          # mise shims first, so the toolchain works in non-login shells too.
          env {
            name  = "PATH"
            value = "/home/coder/.local/share/mise/shims:/home/coder/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
          }
          dynamic "env" {
            for_each = local.docker ? [1] : []
            content {
              name  = "DOCKER_HOST"
              value = "unix:///run/dind/docker.sock"
            }
          }
          dynamic "env" {
            for_each = var.env
            content {
              name  = env.key
              value = env.value
            }
          }
          dynamic "env_from" {
            for_each = var.env_secret != "" ? [var.env_secret] : []
            content {
              secret_ref {
                name     = env_from.value
                optional = true
              }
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
            # Docker's overlay2 can't run on NFS, so its data is node-local
            # scratch: images and containers are gone after a stop.
            volume_mount {
              name       = "docker-data"
              mount_path = "/var/lib/docker"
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
        dynamic "volume" {
          for_each = local.docker ? [1] : []
          content {
            name = "docker-data"
            empty_dir {}
          }
        }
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
