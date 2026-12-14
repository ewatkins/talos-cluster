# Data Annotations template

A disposable Linux workspace for a single DataAnnotation task: create one per task and delete it when the task is done. Unlike the language templates, it has its own `main.tf` (not the shared module), with no toolchain, repos or dotfiles.

## Create one

```bash
coder create da-1234 --template data-annotation
```

## Parameters

| Parameter | Choices | Default | Changeable later |
| --- | --- | --- | --- |
| Task type | Coding / AI evaluation | Coding | no: Coding adds Docker |
| CPU cores | 2-8 | 4 | yes, on restart |
| Memory (GiB) | 4-16 | 8 | yes, on restart |
| Home disk (GiB) | 10-200 | 30 | no: set at creation |

## What you get

- Image `codercom/enterprise-base:ubuntu`: git, Python, build-essential, the Docker CLI and compose, and passwordless `sudo` as `coder` (uid 1000).
- Two VS Code buttons on the workspace page:
  - **VS Code (Browser)** is code-server running inside the workspace, in a browser tab. It uses the template's flags and the settings and extensions your dotfiles install.
  - **VS Code Desktop** is Coder's built-in button: it opens the VS Code app on your computer over SSH (needs the Coder extension), with your local settings and extensions.
- code-server and Claude Code install into the home volume on first start.
- **Coding** tasks get a `docker:29-dind` sidecar. Its socket is shared through an emptyDir (`DOCKER_HOST=unix:///run/dind/docker.sock`), so no Docker port listens on the pod IP. Published container ports are reachable at `localhost`. The sidecar is **privileged** (root on the node): fine for task code, not for code you don't trust.

## Isolation

- No ServiceAccount token and no cluster secrets: the workspace can't reach the Kubernetes API or the age key.
- No GPG signing key: task work isn't signed as you.

## Storage and lifecycle

| | Where | Survives a stop | Survives a delete |
| --- | --- | --- | --- |
| `~` (home) | `nfs-fast` PVC on caspian | yes | no |
| `/var/lib/docker` (Coding) | emptyDir on the node | no | no |
| Anything else (`apt` installs, `/tmp`) | container rootfs | no | no |

- **Stop** deletes the pod and keeps the home PVC; **start** makes a new pod on any node. Docker images and containers are gone after a stop.
- **Delete** the workspace when the task is done: that removes the home PVC too.

## Change the template

Edit `main.tf`, then `task coder:push template=data-annotation`. See [the Coder README](../../README.md) for the full setup.
