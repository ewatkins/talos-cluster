# One throwaway Linux box per DataAnnotation task: a one-replica Deployment plus a home PVC in
# the development namespace. Terminal-first (Coder web terminal, `coder ssh`),
# with VS Code in the browser available as an app.
#
# Isolation: the pod mounts no ServiceAccount token and no cluster secret, so
# task code can't reach the Kubernetes API or the age key. A "coding"
# workspace adds a privileged Docker daemon sidecar, which is root on the
# node: fine for running your own task code, not for code you don't trust.
#
# Push with: task coder:push template=data-annotation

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

# In-cluster config: coderd's ServiceAccount, scoped by the chart's
# coder-workspace-perms Role to pods/PVCs in this namespace.
provider "kubernetes" {}

locals {
  namespace = "development"
  image     = "codercom/enterprise-base:ubuntu"
  docker    = data.coder_parameter.task_type.value == "coding"
  name      = "coder-${lower(data.coder_workspace_owner.me.name)}-${lower(data.coder_workspace.me.name)}"
  labels = {
    "app.kubernetes.io/name"     = "coder-workspace"
    "app.kubernetes.io/instance" = local.name
    "app.kubernetes.io/part-of"  = "coder"
    "com.coder.workspace.id"     = data.coder_workspace.me.id
    "com.coder.workspace.name"   = data.coder_workspace.me.name
    "com.coder.user.username"    = data.coder_workspace_owner.me.name
    "com.coder.template"         = "data-annotation"
    "ewatkins.dev/task-type"     = data.coder_parameter.task_type.value
  }
}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_parameter" "task_type" {
  name         = "task_type"
  display_name = "Task type"
  description  = "Coding gets a Docker daemon; AI evaluation is a plain shell."
  type         = "string"
  default      = "coding"
  mutable      = false
  order        = 1
  option {
    name  = "Coding"
    value = "coding"
    icon  = "/icon/code.svg"
  }
  option {
    name  = "AI evaluation"
    value = "evaluation"
    icon  = "/emojis/1f9ea.png"
  }
}

data "coder_parameter" "cpu" {
  name         = "cpu"
  display_name = "CPU cores"
  type         = "number"
  default      = "4"
  mutable      = true
  order        = 2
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
  order        = 3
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
  description  = "Also holds Docker's images and volumes on coding workspaces."
  type         = "number"
  default      = "30"
  mutable      = false
  order        = 4
  validation {
    min = 10
    max = 200
  }
}

resource "coder_agent" "main" {
  os   = "linux"
  arch = "amd64"
  dir  = "/home/coder"

  env = {
    GIT_AUTHOR_NAME     = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_AUTHOR_EMAIL    = data.coder_workspace_owner.me.email
    GIT_COMMITTER_NAME  = coalesce(data.coder_workspace_owner.me.full_name, data.coder_workspace_owner.me.name)
    GIT_COMMITTER_EMAIL = data.coder_workspace_owner.me.email
  }

  # Best-effort: a failed download is logged, and the terminal still works.
  startup_script = <<-EOT
    # The home PVC starts empty; seed the image's dotfiles once.
    if [ ! -f ~/.init_done ]; then
      cp -rT /etc/skel ~ || true
      touch ~/.init_done
    fi

    # VS Code in the browser (installs to ~/.cache on first start, then reuses it).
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
  display_name = "VS Code (Browser)"
  icon         = "/icon/code.svg"
  # A normal browser tab, not Coder's default pop-up "slim window".
  open_in      = "tab"
  url          = "http://localhost:13337/?folder=/home/coder"
  # Path-based: there is no wildcard hostname (see httproute.yaml).
  subdomain = false
  share     = "owner"

  healthcheck {
    url       = "http://localhost:13337/healthz"
    interval  = 5
    threshold = 6
  }
}

# Survives stop/start; deleted with the workspace.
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

# Exists only while the workspace runs (count = start_count), so a stopped
# workspace frees its CPU and memory and keeps only its disk.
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
        automount_service_account_token  = false
        enable_service_links             = false
        termination_grace_period_seconds = 10

        security_context {
          run_as_user  = 1000
          run_as_group = 1000
          fs_group     = 1000
          # Only fix ownership when the volume root is wrong (first start). The
          # default walks the whole PVC every start, Docker's image layers included.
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
          dynamic "volume_mount" {
            for_each = local.docker ? [1] : []
            content {
              name       = "dind-socket"
              mount_path = "/run/dind"
            }
          }
        }

        # Docker daemon for coding tasks. The socket is shared through an emptyDir
        # rather than TCP, so nothing listens on the pod IP: an unauthenticated
        # Docker port is root on the node for anything in the cluster that can
        # reach it. --group=1000 makes the socket usable by the `coder` user.
        # Containers' published ports bind in the pod's network namespace, so
        # `docker run -p 8000:8000` is reachable at localhost:8000 from the shell.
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
            read_only  = false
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
