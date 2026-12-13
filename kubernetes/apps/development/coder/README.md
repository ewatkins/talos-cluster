# [Coder](https://github.com/coder/coder)

Self-hosted workspaces at `https://coder.ewatkins.dev`. Each workspace is a pod in the `development` namespace, created on demand from a Terraform template. Coder replaces code-server. A template is a kind of machine and a workspace is one project or task:

| Template | Display name | Use it for | Cluster access |
| --- | --- | --- | --- |
| `homelab` | Homelab Admin | `talos-cluster` (exactly one workspace) | cluster-admin + age key |
| `dev` | Development | one workspace per personal project | none |
| `data-annotation` | Data Annotations | one workspace per DataAnnotation task | none |

## Configuration

| Setting | Value | Notes |
| --- | --- | --- |
| Chart | `coder` from `https://helm.coder.com/v2` | Version managed by Renovate |
| URL | `https://coder.ewatkins.dev` | Internal gateway (`httproute.yaml`); no wildcard host, so workspace apps are path-based |
| Database | `coder` user/db on `crunchy-postgres-17` | Primary, not pgbouncer: coderd's pubsub needs LISTEN/NOTIFY |
| Auth | Keycloak OIDC (`master` realm), sign-ups closed | See [Bootstrap](#bootstrap) |
| Provisioners | In-process (3, the default) | coderd's ServiceAccount has the chart's `coder-workspace-perms` Role: pods, PVCs and deployments in `development` |
| Metrics | Prometheus on `:2112` | |

### Login

`/login` redirects straight to Keycloak (`httproute.yaml`), because Coder has no setting to skip its login page. The redirect keeps `?redirect=`, so you land back where you started.

- **No password login** (`CODER_DISABLE_PASSWORD_AUTH=true`), the owner included. The GitHub login and GitHub git auth defaults are off too, so Keycloak is the only way in.
- **Breakglass while Keycloak is down:**
  1. Turn password login back on: `kubectl -n development set env deploy/coder CODER_DISABLE_PASSWORD_AUTH=false` (Flux reverts it on the next reconcile; set it in `app/helmrelease.yaml` instead if you need longer).
  2. Skip the gateway, whose `/login` redirect points at Keycloak: `kubectl -n development port-forward svc/coder 8080:80`.
  3. Sign in at `http://localhost:8080/login` as the password-only owner `admin@ewatkins.dev`.
- **Signing out** ends only the Coder session. Your Keycloak session is still live, so the next visit to `/login` signs you straight back in. To really sign out, also sign out of Keycloak.

## Templates

Template sources live in `templates/`, which Flux doesn't read. Push one with:

```bash
coder login https://coder.ewatkins.dev   # once
task coder:push template=data-annotation  # or dev, homelab, or task coder:push-all
```

Each template's display name, description and icon live in its `coder.yaml`; `task coder:push` applies them after pushing the version, since they aren't part of a template version.

Coder plans the template on push, so a broken template fails there instead of on the next workspace build. Get the CLI with `brew install coder`, or download the version that matches the server from `https://coder.ewatkins.dev/bin/coder-linux-amd64`.

### `data-annotation`

One workspace per task: `coder create da-1234 --template data-annotation`, then delete it when the task is done.

| Parameter | Choices | Notes |
| --- | --- | --- |
| Task type | Coding / AI evaluation | Coding adds a Docker daemon; set at creation |
| CPU / memory | 2-8 cores / 4-16 GiB | Limits; changeable on restart |
| Home disk | 10-200 GiB, default 30 | `openebs-hostpath`, which also holds Docker data |

- Image `codercom/enterprise-base:ubuntu`: git, Python, build-essential, the Docker CLI and compose, and passwordless sudo as `coder` (uid 1000). The startup script adds code-server (VS Code app) and Claude Code to the home volume on first start.
- **Isolation:** no ServiceAccount token and no cluster secrets in the pod. A workspace can't reach the Kubernetes API or the age key, unlike `homelab`.
- **Docker (coding only):** a `docker:29-dind` sidecar, sharing its socket through an emptyDir (`DOCKER_HOST=unix:///run/dind/docker.sock`), so no Docker port listens on the pod IP. The sidecar is **privileged**, which means root on the node: fine for your own task code, not for code you don't trust. Published container ports are reachable at `localhost` from the workspace shell.
- Stopping a workspace deletes the pod and keeps the PVC (home plus Docker images). Deleting the workspace deletes both. `openebs-hostpath` pins a workspace to the node its disk is on.

### `dev`

One workspace per personal project: `coder create minecraft --template dev --parameter project=minecraft`.

| Parameter | Choices | Notes |
| --- | --- | --- |
| Project | `drenaslia-pathfinder`, `calagopus`, `minecraft`, `scratch` | Repos cloned into `~/projects` on first start (`local.projects` in `main.tf`); set at creation |
| Docker | on / off | Same privileged dind sidecar as `data-annotation`; changeable on restart |
| CPU / memory | 2-8 cores / 4-16 GiB | Limits; changeable on restart |
| Home disk | 10-200 GiB, default 30 | `openebs-hostpath` |

- **Git:** clones and pushes authenticate with your Coder SSH key (`coder publickey`, or *Account → SSH key*), through the `GIT_SSH_COMMAND` the agent sets. Add the key once to GitHub and to Forgejo (`git.ewatkins.dev`). Host keys for both are added to `~/.ssh/known_hosts` on start.
- **Runtimes:** `apt` installs land on the rootfs and vanish on restart, so the startup script installs [mise](https://mise.jdx.dev) into the home volume: `mise use node@22`, `mise use java@21`, and so on persist.
- Same image, isolation, code-server and Claude Code setup as `data-annotation`.
- To add a project, add it to `local.projects` and re-push.

#### Commit signing

Dev workspaces sign commits and tags with `0E25059A4B2DC098`, a **sign-only subkey** of GPG key `D6D4607B96A401CA` (Eric Watkins <eric@ewatkins.dev>), whose full secret key stays in the homelab home volume (`~/.gnupg`).

- The Bitwarden item `coder-gpg-signing` holds an `--export-secret-subkeys` export: the primary is a stub (`sec#`), so a workspace can sign but can't certify or make keys. The `coder-gpg-signing` ExternalSecret mounts it at `/var/run/secrets/gpg`, and the startup script imports it and sets `user.signingkey` and `commit.gpgsign`.
- GitHub and Forgejo hold the public key **with** this subkey; after any subkey change, re-upload `gpg --armor --export D6D4607B96A401CA` to both (GitHub can't update a key: delete it and add it again).
- **If a workspace is compromised:** in the homelab workspace, `gpg --edit-key D6D4607B96A401CA`, `key` the subkey, `revkey`, `save`; re-upload the public key to GitHub and Forgejo; delete the Bitwarden item. Commits it signed before stay verified.
- `data-annotation` workspaces don't get the key: task work isn't signed as you.

### `homelab`

The cluster workstation: the old code-server pod as a Coder workspace. Keep it to `talos-cluster` (and other cluster work); personal projects go in `dev` workspaces, so their code doesn't run next to cluster-admin and the age key. Its disk metric shows the whole `kubernetes-fast` NFS share on caspian: NFS has no per-volume quota, so the PVC's 50Gi isn't enforced or measurable from inside.

- Mounts the **same PVC** (`code-server-config`, `/home/ewatkins`), so projects, dotfiles, `~/.claude`, brew and the toolchain carry over unchanged.
- ServiceAccount `coder-homelab` (cluster-admin, `app/rbac.yaml`) and the SOPS age key at `/var/run/secrets/sops/age.key` (`coder-homelab-secret`, from the `sops-age` Bitwarden item).
- uid 1000 is `ewatkins` via `coder-homelab-identity` (`app/configmap.yaml`, copied from code-server's).
- The startup script runs the ports of code-server's init containers (`templates/homelab/scripts/`): pinned toolchain into `~/.local/bin`, build-essential/clang from the `.deb` cache, `git pull` of every clone plus Claude Code trust. code-server starts on `:13337` with the old flags and shows as the VS Code app; headless Chrome is still a sidecar on `127.0.0.1:9222`.
- Replaced pieces: Coder's auth instead of oauth2-proxy, and `coder ssh` / `coder config-ssh` instead of the openssh sidecar (VS Code Remote-SSH works through `coder config-ssh`).
- **Create only one**, and only after the code-server pod is gone: the PVC is ReadWriteOnce, and two writers would share one home.
- The toolchain versions in `scripts/toolchain.sh` and the image tag in `main.tf` are **not** tracked by Renovate. Bump them by hand and re-push.

## Bootstrap

1. **Keycloak client** in the `master` realm: client ID `coder`, client authentication on, valid redirect URI `https://coder.ewatkins.dev/api/v2/users/oidc/callback`.
2. **Bitwarden item** `coder-secret` with field `CODER_OIDC_CLIENT_SECRET`.
3. Open `https://coder.ewatkins.dev/setup` and create the owner with username `ewatkins` and email `eric@ewatkins.dev`.
4. Sign-ups through OIDC are closed, so switch that owner to Keycloak: *Account → Security → Login type → OIDC*. Other Keycloak accounts can't sign in until an owner creates a Coder user for them.
5. Push the templates (above).

## Retiring code-server

`code-server/app/pvc.yaml` carries `kustomize.toolkit.fluxcd.io/prune: disabled`, and its PV reclaim policy is `Delete`. The annotation is what keeps the home directory alive when code-server's Kustomization is removed. Make sure it is live before removing anything:

```bash
kubectl -n development get pvc code-server-config -o jsonpath='{.metadata.annotations}'
```

Then, in one commit: move `pvc.yaml` into `coder/app/`, remove `code-server/` and its entry in `development/kustomization.yaml`, and drop the Web IDE link from homepage. Once the code-server pod is gone, create the `homelab` workspace. The Bitwarden item `code-server-secret` and the Keycloak `code-server` client can be deleted afterwards.

## Health Monitoring

Gatus checks `https://coder.ewatkins.dev/healthz` (internal).
