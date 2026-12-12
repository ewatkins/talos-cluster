# The cluster workstation that replaced the code-server pod: the same home
# PVC (code-server-config), the same identity (uid 1000 = ewatkins), and
# cluster-admin plus the SOPS age key. Run exactly one homelab workspace: the
# PVC is ReadWriteOnce, and it was code-server's home first, so it can't be
# mounted while the code-server pod still exists.
#
# Coder replaces three pieces of the old pod: its auth replaces oauth2-proxy,
# `coder ssh` replaces the openssh sidecar, and the agent startup script
# replaces the init containers (scripts/, inlined into startup_script).
#
# Push with: task coder:push template=homelab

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
  namespace = "development"
  # Tag tracked by hand (Renovate doesn't read this file). On a bump,
  # regenerate passwd/group/shadow in coder/app/configmap.yaml from the image.
  image = "ghcr.io/coder/code-server:4.146.0"
  home  = "/home/ewatkins"
  labels = {
    "app.kubernetes.io/name"     = "coder-workspace"
    "app.kubernetes.io/instance" = "coder-homelab"
    "app.kubernetes.io/part-of"  = "coder"
    "com.coder.workspace.id"     = data.coder_workspace.me.id
    "com.coder.workspace.name"   = data.coder_workspace.me.name
    "com.coder.user.username"    = data.coder_workspace_owner.me.name
    "com.coder.template"         = "homelab"
  }
}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

resource "coder_agent" "main" {
  os   = "linux"
  arch = "amd64"
  dir  = local.home

  # Each step is best-effort (exits 0), so none of them can keep the terminal
  # from coming up. Output goes to /tmp/coder-startup-script.log. The scripts
  # are inlined from scripts/ (interpolated text isn't re-parsed, so they need
  # no escaping), and each runs in its own shell so its `exit 0` ends only it.
  startup_script = <<-EOT
    S=$(mktemp -d)
    cat > "$S/toolchain.sh" <<'SCRIPT'
    ${file("${path.module}/scripts/toolchain.sh")}
    SCRIPT
    cat > "$S/devpkgs.sh" <<'SCRIPT'
    ${file("${path.module}/scripts/devpkgs.sh")}
    SCRIPT
    cat > "$S/git-pull.sh" <<'SCRIPT'
    ${file("${path.module}/scripts/git-pull.sh")}
    SCRIPT
    sh "$S/toolchain.sh" || echo "toolchain install failed"
    sh "$S/devpkgs.sh"
    sh "$S/git-pull.sh"
    rm -rf "$S"

    # Same flags as the old code-server pod: empty window (pick a project from
    # the Project Manager sidebar), no Restricted Mode, UI state on the PVC.
    code-server --auth none --bind-addr 127.0.0.1:13337 \
      --ignore-last-opened --disable-workspace-trust --enable-remote-storage \
      --disable-update-check --disable-telemetry >/tmp/code-server.log 2>&1 &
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
  # The home volume is on NFS, which has no per-volume quota: this is the whole
  # kubernetes-fast share on caspian, not the 50Gi the PVC requests. (du over
  # NFS takes minutes, too slow for a live gauge.)
  metadata {
    display_name = "NFS share (caspian)"
    key          = "disk"
    script       = "coder stat disk --path ${local.home}"
    interval     = 60
    timeout      = 1
  }
}

resource "coder_app" "code_server" {
  agent_id     = coder_agent.main.id
  slug         = "code-server"
  display_name = "VS Code"
  icon         = "/icon/code.svg"
  url          = "http://localhost:13337/"
  subdomain    = false
  share        = "owner"

  healthcheck {
    url       = "http://localhost:13337/healthz"
    interval  = 5
    threshold = 6
  }
}

resource "kubernetes_pod_v1" "main" {
  count = data.coder_workspace.me.start_count

  metadata {
    name      = "coder-homelab"
    namespace = local.namespace
    labels    = local.labels
  }

  spec {
    # Stable shell prompt (ewatkins@code), as before.
    hostname = "code"
    # cluster-admin (coder/app/rbac.yaml); kubectl and flux use in-cluster config.
    service_account_name             = "coder-homelab"
    automount_service_account_token  = true
    enable_service_links             = false
    termination_grace_period_seconds = 30

    # No fs_group on purpose, as on the old pod: kubelet's recursive group
    # pass loosened ~/.ssh private keys to 0660 on every start.
    security_context {
      run_as_user  = 1000
      run_as_group = 1000
      seccomp_profile {
        type = "RuntimeDefault"
      }
    }

    container {
      name    = "dev"
      image   = local.image
      command = ["sh", "-c", coder_agent.main.init_script]

      env {
        name  = "CODER_AGENT_TOKEN"
        value = coder_agent.main.token
      }
      env {
        name  = "TZ"
        value = "America/Chicago"
      }
      # The image bakes HOME=/home/coder and USER=coder.
      env {
        name  = "HOME"
        value = local.home
      }
      env {
        name  = "USER"
        value = "ewatkins"
      }
      env {
        name  = "LOGNAME"
        value = "ewatkins"
      }
      env {
        name  = "PATH"
        value = "${local.home}/.local/bin:/home/linuxbrew/.linuxbrew/bin:/home/linuxbrew/.linuxbrew/sbin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
      }
      env {
        name  = "SOPS_AGE_KEY_FILE"
        value = "/var/run/secrets/sops/age.key"
      }
      env {
        name  = "TALOSCONFIG"
        value = "${local.home}/projects/talos-cluster/talosconfig"
      }

      # Interactive dev box: sudo needs setuid.
      security_context {
        allow_privilege_escalation = true
        read_only_root_filesystem  = false
      }

      resources {
        requests = {
          cpu    = "100m"
          memory = "2Gi"
        }
        limits = {
          # rustc release builds peak past 3Gi, and an OOM kill takes the
          # whole workspace down.
          memory = "8Gi"
        }
      }

      volume_mount {
        name       = "home"
        mount_path = local.home
      }
      # Homebrew bottles need /home/linuxbrew/.linuxbrew; back it with the PVC.
      volume_mount {
        name       = "home"
        mount_path = "/home/linuxbrew"
        sub_path   = ".linuxbrew-home"
      }
      volume_mount {
        name       = "identity"
        mount_path = "/etc/passwd"
        sub_path   = "passwd"
        read_only  = true
      }
      volume_mount {
        name       = "identity"
        mount_path = "/etc/group"
        sub_path   = "group"
        read_only  = true
      }
      volume_mount {
        name       = "identity"
        mount_path = "/etc/profile.d/toolchain.sh"
        sub_path   = "toolchain.sh"
        read_only  = true
      }
      volume_mount {
        name       = "identity-sudoers"
        mount_path = "/etc/sudoers.d/nopasswd"
        sub_path   = "nopasswd"
        read_only  = true
      }
      # PAM validates sudo accounts against shadow.
      volume_mount {
        name       = "identity-sudoers"
        mount_path = "/etc/shadow"
        sub_path   = "shadow"
        read_only  = true
      }
      # Outside $HOME on purpose: a mount inside the PVC makes kubelet create
      # root-owned parent directories there.
      volume_mount {
        name       = "age"
        mount_path = "/var/run/secrets/sops/age.key"
        sub_path   = "age.key"
        read_only  = true
      }
    }

    # Headless Chrome on 127.0.0.1:9222 for previewing and screenshotting
    # pages served inside the pod (Playwright connectOverCDP). Loopback only:
    # a browser here can open the unauthenticated code-server on :13337.
    container {
      name  = "browser"
      image = "docker.io/chromedp/headless-shell:stable@sha256:61b560cea3966a0a935563cc1c4a17b92541bde7b75901301aef75576644d496"
      command = [
        "/headless-shell/headless-shell",
        "--no-sandbox",
        "--use-gl=angle",
        "--use-angle=swiftshader",
        "--remote-debugging-address=127.0.0.1",
        "--remote-debugging-port=9222",
        "--user-data-dir=/tmp/chrome",
        "--disable-dev-shm-usage",
      ]
      env {
        name  = "HOME"
        value = "/tmp"
      }
      security_context {
        allow_privilege_escalation = false
        read_only_root_filesystem  = true
        capabilities {
          drop = ["ALL"]
        }
      }
      resources {
        requests = {
          cpu = "10m"
        }
        limits = {
          memory = "1Gi"
        }
      }
      volume_mount {
        name       = "home"
        mount_path = local.home
        read_only  = true
      }
      volume_mount {
        name       = "browser-tmp"
        mount_path = "/tmp"
      }
    }

    volume {
      name = "home"
      persistent_volume_claim {
        # Flux-managed (code-server/app/pvc.yaml), prune disabled.
        claim_name = "code-server-config"
      }
    }
    volume {
      name = "identity"
      config_map {
        name         = "coder-homelab-identity"
        default_mode = "0644"
      }
    }
    volume {
      name = "identity-sudoers"
      config_map {
        name         = "coder-homelab-identity"
        default_mode = "0440"
      }
    }
    volume {
      name = "age"
      secret {
        secret_name = "coder-homelab-secret"
        # 0444: with no fsGroup the file is root-owned and uid 1000 reads it.
        default_mode = "0444"
      }
    }
    volume {
      name = "browser-tmp"
      empty_dir {}
    }
  }
}
