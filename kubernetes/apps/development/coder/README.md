# [Coder](https://github.com/coder/coder)

Self-hosted workspaces at `https://code.ewatkins.dev`. Each workspace is a one-replica Deployment in the `development` namespace, created on demand from a Terraform template. It is a Deployment rather than a bare pod so that a node drain (a tuppr Talos upgrade, for example) reschedules the workspace instead of leaving Coder pointing at a pod that no longer exists. Coder replaces code-server. A template is a kind of machine and a workspace is one project or task:

| Template | Display name | Use it for | Cluster access |
| --- | --- | --- | --- |
| `kubernetes` | Kubernetes | one workspace per cluster project (`talos`: this repo) | none, read-only or cluster-admin |
| `node` | Node.js | one workspace per JavaScript/TypeScript project | none |
| `rust` | Rust | one workspace per Rust project | none |
| `java` | Java | one workspace per Java project | none |
| `python` | Python | one workspace per Python project | none |
| `go` | Go | one workspace per Go project | none |
| `data-annotation` | Data Annotations | one workspace per DataAnnotation task | none |

## Configuration

| Setting | Value | Notes |
| --- | --- | --- |
| Chart | `coder` from `https://helm.coder.com/v2` | Version managed by Renovate |
| URL | `https://code.ewatkins.dev` | Internal gateway (`httproute.yaml`); no wildcard host, so workspace apps are path-based. The old `coder.ewatkins.dev` 301-redirects here |
| Database | `coder` user/db on `crunchy-postgres-17` | Primary, not pgbouncer: coderd's pubsub needs LISTEN/NOTIFY |
| Auth | Keycloak OIDC (`master` realm), sign-ups closed | See [Bootstrap](#bootstrap) |
| Provisioners | In-process (3, the default) | coderd's ServiceAccount has the chart's `coder-workspace-perms` Role: pods, PVCs and deployments in `development` |
| Metrics | Prometheus on `:2112` | |

### Login

The login page has a single button, **Sign in with Keycloak**:

- **No password login** (`CODER_DISABLE_PASSWORD_AUTH=true`), the owner included. The default GitHub login and GitHub git auth are off too.
- **Signing out** ends only the Coder session. Your Keycloak session is still live, so the button signs you straight back in. To really sign out, also sign out of Keycloak.
- **Token refresh:** Coder asks for `offline_access`, so its refresh token outlives the browser's Keycloak session (offline idle, 30 days by default). The `coder` client needs `offline_access` as a client scope. If a page shows "Could not refresh expired OpenID Connect token", open `https://code.ewatkins.dev/logout` and sign in again.
- **Breakglass while Keycloak is down:** `kubectl -n development set env deploy/coder CODER_DISABLE_PASSWORD_AUTH=false` (Flux reverts it on the next reconcile; set it in `app/helmrelease.yaml` instead if you need longer), then sign in at `https://code.ewatkins.dev/login` as the password-only owner `admin@ewatkins.dev`.

## Templates

Template sources live in `templates/`, which Flux doesn't read. Push one with:

```bash
coder login https://code.ewatkins.dev   # once
task coder:push template=node  # or rust, java, python, go, kubernetes, data-annotation, or task coder:push-all
```

Each template directory has a `README.md` (parameters, storage, how to create one), which is uploaded with the template and shown on its page in Coder. Each template's display name, description and icon live in its `coder.yaml`; `task coder:push` applies them after pushing the version, since they aren't part of a template version. Coder uploads only the template's own directory, so the task stages it in a temp dir with `templates/_modules` copied in as `./modules`.

Coder plans the template on push, so a broken template fails there instead of on the next workspace build. Get the CLI with `brew install coder`, or download the version that matches the server from `https://code.ewatkins.dev/bin/coder-linux-amd64`.

### `data-annotation`

One workspace per task: `coder create da-1234 --template data-annotation`, then delete it when the task is done.

| Parameter | Choices | Notes |
| --- | --- | --- |
| Task type | Coding / AI evaluation | Coding adds a Docker daemon; set at creation |
| CPU / memory | 2-8 cores / 4-16 GiB | Limits; changeable on restart |
| Home disk | 10-200 GiB, default 30 | `nfs-fast`; the size isn't enforced on NFS |

- Image `codercom/enterprise-base:ubuntu`: git, Python, build-essential, the Docker CLI and compose, and passwordless sudo as `coder` (uid 1000). The startup script adds code-server (VS Code app) and Claude Code to the home volume on first start.
- **Isolation:** no ServiceAccount token and no cluster secrets in the pod. A workspace can't reach the Kubernetes API or the age key, unlike `talos`. Exceptions: `rust` workspaces get a read-write key for the `coder-sccache` Garage bucket (their shared compiler cache, see [Build cache](#build-cache)), and the `rust` template's opt-in **Test panel deploy**, which mounts `coder-calagopus-deploy`: it can only exec into and restart the Calagopus test panel (see the [rust template README](./templates/rust/README.md)).
- **Docker (coding only):** a `docker:29-dind` sidecar, sharing its socket through an emptyDir (`DOCKER_HOST=unix:///run/dind/docker.sock`), so no Docker port listens on the pod IP. The sidecar is **privileged**, which means root on the node: fine for your own task code, not for code you don't trust. Published container ports are reachable at `localhost` from the workspace shell.
- Stopping a workspace deletes the pod and keeps the home PVC. Docker's data (`/var/lib/docker`) is an emptyDir on the node, since overlay2 can't run on NFS, so images and containers are gone after a stop. Deleting the workspace deletes the home PVC too.
- **Storage:** homes are on `nfs-fast` (the `kubernetes-fast` share on caspian's mirrored SSD pool), so a workspace starts on any node. That share is exported without `all_squash`, so files keep uid 1000; `nfs-slow` (`kubernetes`) maps every user to 99:100, which breaks git ("dubious ownership") and ssh (`~/.ssh/config` "Bad owner"). A caspian outage (see the shfs crash) takes every running workspace's home with it.

### Language templates: `node`, `rust`, `java`, `python`, `go`

A template per language, kept as small as possible: each is a thin `main.tf` over the shared module `templates/_modules/workspace` that names one toolchain. Everything project-specific lives in the **workspace**.

| Template | Toolchain (mise) |
| --- | --- |
| Node.js | `node@lts` |
| Rust | `rust@stable` |
| Java | `java@temurin-21` |
| Python | `python@3.13`, `uv` |
| Go | `go@latest` |

| Parameter | Choices | Notes |
| --- | --- | --- |
| Git repositories | any URLs | Cloned into `~/projects/<repo>` on start if missing, so repos added later clone on the next start. One repo opens straight into it |
| Docker | on / off | Same privileged dind sidecar as `data-annotation`; changeable on restart |
| CPU / memory | 2-8 cores / 4-16 GiB, default 4 / 8 | Limits; changeable on restart |
| Home disk | 10-200 GiB, default 30 | `nfs-fast`; set at creation, not enforced on NFS |
| Dotfiles | Git URL or empty | Applied with `coder dotfiles` on every start, before code-server and Claude Code run |

**Extra tools per workspace:** `mise use -g <tool>` inside the workspace (for example `mise use -g node@lts pnpm@latest` in a Rust workspace with a TypeScript frontend). It goes into `~/.config/mise/config.toml` on the home volume, so it persists across restarts and template updates.

Current workspaces:

| Workspace | Template | Repos | Extras |
| --- | --- | --- | --- |
| `pathfinder` | Node.js | drenaslia-pathfinder | Docker on; dotfiles |
| `calagopus` | Rust | calagopus-anvil, panel (upstream) | node, pnpm (mise); 8 CPU / 16 GiB / 50 GiB; dotfiles |
| `minecraft` | Java | atlas, homestead, iridium, lobby, velocity | dotfiles |

Create one with, for example:

```bash
coder create calagopus --template rust --parameter cpu=8 --parameter memory=16 --parameter disk=50 \
  --parameter '"repos=[""git@github.com:ewatkins/calagopus-anvil.git"",""https://github.com/calagopus/panel.git""]"'
```

(`--parameter` is CSV, hence the doubled quotes; the web form takes one URL per tag.)

- **Git:** clones and pushes authenticate with your Coder SSH key (`coder publickey`, or *Account → SSH key*), through the `GIT_SSH_COMMAND` the agent sets. The key is on GitHub and Forgejo (`git.ewatkins.dev`). Host keys for both are added to `~/.ssh/known_hosts` on start (all key types: Forgejo only offers RSA).
- **Toolchains:** `apt` installs land on the rootfs and vanish on restart, so [mise](https://mise.jdx.dev) installs into the home volume on first start (a few minutes; later starts reuse it). Its shims are first on the container's `PATH`, so tools work in every shell and script.
- **Personal setup lives in dotfiles, not templates:** theme, extensions, VS Code and Claude Code settings come from the private repo `ssh://git@git.ewatkins.dev/ewatkins/dotfiles.git`, set as the **Dotfiles** parameter on each workspace. Its `install.sh` merges the settings (repo keys win, editor-only keys stay) and installs missing extensions. Change it there and push; it applies on the next start.
- **Editor behaviour** is in the module, as in the old code-server pod: code-server runs with `--disable-workspace-trust` (no Restricted Mode), `--enable-remote-storage` (layout kept on the server, not per browser) and `--ignore-last-opened`, and every clone under `~/projects` is marked trusted in Claude Code (`~/.claude.json`) on start, so it never asks whether to trust the folder.
- **New language:** copy one of the language template directories, change `mise_tools`, add a `coder.yaml`, push.
- Same image, isolation, code-server and Claude Code setup as `data-annotation`.

#### Commit signing

Workspaces from the language templates sign commits and tags with `0E25059A4B2DC098`, a **sign-only subkey** of GPG key `D6D4607B96A401CA` (Eric Watkins <eric@ewatkins.dev>), whose full secret key is only in the `talos` workspace's home volume (`~/.gnupg`).

- The Bitwarden item `coder-gpg-signing` holds an `--export-secret-subkeys` export: the primary is a stub (`sec#`), so a workspace can sign but can't certify or make keys. The `coder-gpg-signing` ExternalSecret mounts it at `/var/run/secrets/gpg`, and the startup script imports it and sets `user.signingkey` and `commit.gpgsign`.
- GitHub and Forgejo hold the public key **with** this subkey; after any subkey change, re-upload `gpg --armor --export D6D4607B96A401CA` to both (GitHub can't update a key: delete it and add it again).
- **If a workspace is compromised:** in the `talos` workspace, `gpg --edit-key D6D4607B96A401CA`, `key` the subkey, `revkey`, `save`; re-upload the public key to GitHub and Forgejo; delete the Bitwarden item. Commits it signed before stay verified.
- `data-annotation` workspaces don't get the key: task work isn't signed as you.

### `kubernetes`

The shared module with `kubectl` and `helm`, plus a **Cluster access** parameter that picks the pod's ServiceAccount (`app/rbac.yaml`), so `kubectl` works in-cluster without a kubeconfig:

| Cluster access | ServiceAccount | Role |
| --- | --- | --- |
| None | (no token) | bring your own kubeconfig |
| Read-only (default) | `coder-cluster-view` | built-in `view` (no Secrets) |
| Cluster admin | `coder-cluster-admin` | `cluster-admin` |

Any workspace owner can pick Cluster admin. Here that's only you, but on a shared Coder it would hand out cluster-admin.

#### The `talos` workspace (this repo)

Built from `kubernetes`; everything talos-cluster-specific lives in its home volume, not the template:

- Repo `git@github.com:ewatkins/talos-cluster.git`, with the git-ignored `kubeconfig` and `talosconfig` in the checkout, and `age.key` linked to `~/.secure/age.key` (mode 600, with the other tokens in `~/.secure`, mode 700), so `task` works as on any workstation.
- Tools from the repo itself: `mise use -g task kubecolor`, then `task workstation:generic-linux` (talosctl, flux, sops, age, topf, ...) into `~/.local/bin`. Re-run it to update them.
- The default config paths are links to the checkout's files, so every shell (terminals, Claude Code, scripts) uses them with no env vars: `~/.talos/config` → `talosconfig`, `~/.config/sops/age/keys.txt` → `~/.secure/age.key`.
- Cluster access is **Cluster admin**: plain `kubectl` runs as `coder-cluster-admin` (pod token, no `~/.kube/config`). `task` does too: the root Taskfile sees the pod's token and leaves `KUBECONFIG` empty. The Talos admin `./kubeconfig` stays for `task talos:kubeconfig` and as the fallback if RBAC is broken (`task <name> KUBE_AUTH=kubeconfig`, or `KUBECONFIG=./kubeconfig kubectl ...`). (The `~/.talos/config` carried over from the old home still pointed at the pre-migration `10.40.1.x` addresses.)
- Home carried over from the old homelab `talos-cluster` workspace (retired): GPG (full key), SSH key and config, Claude Code history and memory (paths rewritten `/home/ewatkins` → `/home/coder`), `.kube`, `.talos`, `.aws`, `.secure`, CLI configs.
- The home is on `nfs-fast` like every workspace, so it goes down with caspian: keep a way to reach the cluster (this repo's `kubeconfig`/`talosconfig` and the age key) on another machine too.

Workspace renames are off: the module names the PVC after the workspace, so a rename would switch to an empty disk.

## Build cache

Rust workspaces share a compiler cache, sccache in the `coder-sccache` bucket in Garage (see the [rust template README](./templates/rust/README.md#build-cache)). The key reaches them as the `coder-sccache` Secret (ExternalSecret in `app/externalsecret.yaml`, Bitwarden item `coder-sccache`). One-time setup, run by hand so the secret stays out of Git and transcripts:

```bash
kubectl -n storage exec -it garage-0 -- /garage bucket create coder-sccache
kubectl -n storage exec -it garage-0 -- /garage key create coder-sccache-key
kubectl -n storage exec -it garage-0 -- /garage bucket allow --read --write coder-sccache --key coder-sccache-key
```

Store the key's ID and secret in a Bitwarden item `coder-sccache` as `garage-access-key-id` and `garage-secret-access-key`. Any rust workspace can read and write the whole bucket, so one could poison another's cache: fine with one owner, not on a shared Coder. To reclaim space, empty the bucket; the next builds refill it.

## Bootstrap

1. **Keycloak client** in the `master` realm: client ID `coder`, client authentication on, valid redirect URI `https://code.ewatkins.dev/api/v2/users/oidc/callback`.
2. **Bitwarden item** `coder-secret` with field `CODER_OIDC_CLIENT_SECRET`.
3. Open `https://code.ewatkins.dev/setup` and create the owner with username `ewatkins` and email `eric@ewatkins.dev`.
4. Sign-ups through OIDC are closed, so switch that owner to Keycloak: *Account → Security → Login type → OIDC*. Other Keycloak accounts can't sign in until an owner creates a Coder user for them.
5. Push the templates (above).

## code-server's old home

code-server and the `homelab` workspace that took over its PVC are retired (the `talos` workspace replaced both). The PVC `code-server-config` (NFS on caspian, reclaim **Delete**) is kept for now as a fallback, outside any Kustomization. When nothing more is needed from it: `kubectl -n development delete pvc code-server-config`, which deletes the data.

## Health Monitoring

Gatus checks `https://code.ewatkins.dev/healthz` (internal).
