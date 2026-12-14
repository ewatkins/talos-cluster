# Kubernetes template

A workspace per cluster project: the shared module in `../_modules/workspace` with `kubectl` and `helm`, plus a choice of cluster access. The `talos` workspace (this repo) is built from it.

| Toolchain (mise) | `kubectl@latest`, `helm@latest` |
| --- | --- |

## Cluster access

The **Cluster access** parameter picks the pod's ServiceAccount (`../../app/rbac.yaml`), so `kubectl` works in-cluster with no kubeconfig. It's changeable on restart.

| Choice | ServiceAccount | Can do |
| --- | --- | --- |
| None | (no token) | nothing until you bring your own kubeconfig |
| Read-only (default) | `coder-cluster-view` | built-in `view`: read most resources, not Secrets |
| Cluster admin | `coder-cluster-admin` | `cluster-admin`: everything |

Any workspace owner can pick Cluster admin. On this Coder that's only you.

## Create one

```bash
coder create <name> --template kubernetes --parameter access=view \
  --parameter '"repos=[""git@github.com:ewatkins/<repo>.git""]"'
```

## Parameters

| Parameter | Choices | Default | Changeable later |
| --- | --- | --- | --- |
| Git repositories | any clone URLs | none | yes: repos added later are cloned on the next start |
| Dotfiles | Git URL or empty | empty | yes: applied on every start |
| Docker | on / off | off | yes, on restart |
| CPU cores | 2-8 | 4 | yes, on restart |
| Memory (GiB) | 4-16 | 8 | yes, on restart |
| Home disk (GiB) | 10-200 | 30 | no: set at creation |
| Cluster access | none / read-only / cluster admin | read-only | yes, on restart |

## What you get

- Image `codercom/enterprise-base:ubuntu` as user `coder` (uid 1000), with passwordless `sudo`.
- Two VS Code buttons on the workspace page:
  - **VS Code (Browser)** is code-server running inside the workspace, in a browser tab. It uses the template's flags and the settings and extensions your dotfiles install.
  - **VS Code Desktop** is Coder's built-in button: it opens the VS Code app on your computer over SSH (needs the Coder extension), with your local settings and extensions.
- code-server and Claude Code install into the home volume on first start.
- Repos cloned into `~/projects/<repo>`; with a single repo, VS Code (Browser) opens straight into it.
- Commits and tags signed with the Coder GPG subkey, so GitHub and Forgejo show them as Verified.
- Git over SSH authenticates with your Coder SSH key (`coder publickey`).

## Storage and lifecycle

| | Where | Survives a stop | Survives a delete |
| --- | --- | --- | --- |
| `~` (home) | `nfs-fast` PVC on caspian | yes | no |
| `/var/lib/docker` (Docker on) | emptyDir on the node | no | no |
| Anything else (`apt` installs, `/tmp`) | container rootfs | no | no |

- **Stop** deletes the pod and keeps the home PVC. **Start** makes a new pod on any node and reruns the startup script: host keys, GPG import, clones, `mise use`, dotfiles, then code-server.
- The first start takes a few minutes (mise, code-server and Claude Code install into `~`); later starts reuse them.
- Nothing stops a workspace automatically.
- Install extra tools with `mise use -g <tool>`: they go into `~/.config/mise/config.toml` and persist. `apt` installs vanish on restart.
- Docker runs as a **privileged** sidecar (root on the node): fine for your own code, not for code you don't trust.
- The `talos` workspace keeps its cluster setup (kubeconfig, talosconfig, age key, tools from `task workstation:generic-linux`) in its home volume, not the template. Its home is on caspian NFS, so keep another way into the cluster for when caspian is down.

## Change the template

Edit `main.tf` here (or the shared module), then `task coder:push template=kubernetes`. See [the Coder README](../../README.md) for the full setup.
