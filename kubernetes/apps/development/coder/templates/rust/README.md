# Rust template

One workspace per Rust project, such as `calagopus`. A thin wrapper over the shared module in `../_modules/workspace`: it sets the toolchain, a shared compiler cache, and one optional cluster identity, Test panel deploy.

| Toolchain (mise) | `rust@stable`, `sccache` |
| --- | --- |
| Build output | `CARGO_TARGET_DIR=/tmp/cargo-target` (off the NFS home) |
| Compiler cache | sccache in the `coder-sccache` Garage bucket |

Everything project-specific (repos, Docker, size, extra tools) is per workspace.

## Create one

```bash
coder create <name> --template rust \
  --parameter '"repos=[""git@github.com:ewatkins/<repo>.git""]"'
```

`--parameter` is CSV, hence the doubled quotes; the web form takes one URL per tag.

## Parameters

| Parameter | Choices | Default | Changeable later |
| --- | --- | --- | --- |
| Git repositories | any clone URLs | none | yes: repos added later are cloned on the next start |
| Dotfiles | Git URL or empty | empty | yes: applied on every start |
| Docker | on / off | off | yes, on restart |
| CPU cores | 2-8 | 4 | yes, on restart |
| Memory (GiB) | 4-16 | 8 | yes, on restart |
| Home disk (GiB) | 10-200 | 30 | no: set at creation |
| Test panel deploy | on / off | off | yes, on restart |

## Build cache

`/tmp` is lost whenever the pod is replaced (stop, start, update, node drain), so the first build after a restart starts with an empty target dir. `RUSTC_WRAPPER` (`~/.local/bin/rustc-sccache`, a small script around sccache) makes it fetch compiled dependencies from the `coder-sccache` bucket in Garage instead of compiling them: a few minutes instead of a full cold build. Every rust workspace shares the bucket (prefix `rust/`).

- sccache can't cache everything: build scripts still run, and proc-macro crates, binaries and incremental (workspace) crates are still compiled and linked.
- Without the `coder-sccache` Secret, or with Garage down, `SCCACHE_IGNORE_SERVER_IO_ERROR=1` makes builds compile locally rather than fail.
- If sccache itself isn't installed (the mise install failed or is still running), the wrapper runs plain `rustc`.
- `CARGO_NET_GIT_FETCH_WITH_CLI=true`: libgit2 leaves `.fuse_hidden` files in `~/.cargo/git` on the NFS home, which break the next fetch of a git dependency.
- `sccache --show-stats` shows hits and misses since the sccache server started.

## Test panel deploy

Off, the workspace has no ServiceAccount token, like every language workspace. On, the pod runs as `coder-calagopus-deploy` and gets `kubectl`, for Anvil's `scripts/deploy-test-panel.sh`. That ServiceAccount can only exec into, read logs of and restart the Calagopus test panel in `calagopus-test` (the `anvil-deploy` Role in `default/calagopus/test/rbac.yaml`); it has no rights anywhere else. Exec means a shell in the test panel, so its secrets (encryption key, database login) are readable from the workspace.

To turn it on for an existing workspace: `coder update <name> --parameter test_panel_deploy=true`, or the workspace's settings page, then restart.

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

## Change the template

Edit `main.tf` here (or the shared module), then `task coder:push template=rust`. Running workspaces pick it up on their next update. See [the Coder README](../../README.md) for the full setup.
