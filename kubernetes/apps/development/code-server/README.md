# [code-server](https://github.com/coder/code-server)

VS Code in the browser, used as the central development environment for this cluster repo and other personal projects. It is internal-only and sits behind Keycloak OIDC enforced by an Envoy Gateway SecurityPolicy.

## Configuration

| Setting | Value | Notes |
| --- | --- | --- |
| Image | `ghcr.io/coder/code-server` | Official upstream image; tag managed by Renovate |
| Chart | `app-template` (OCI) from `flux-system` | |
| URL | `https://code.ewatkins.dev` | A record to `${CODE_SERVER}` (192.168.40.145); no gateway involved |
| Auth | Keycloak OIDC via in-pod oauth2-proxy sidecar | TLS from cert-manager (`code-server-tls`); code-server itself runs `--auth none` on loopback |
| Home | `/home/ewatkins` (PVC root) | `HOME` env overrides the image's `/home/coder` |
| Identity | uid/gid 1000 = `ewatkins` | `code-server-identity` ConfigMap overrides `/etc/passwd`, `group`, `shadow`, and `sudoers.d/nopasswd` (all four needed — PAM validates sudo against shadow). Regenerate from the image when bumping its tag |
| Workspace | none (empty window) | `--ignore-last-opened`, no folder arg: pick a project from the Project Manager sidebar (`projectManager.git.baseFolders` = `~/projects`). Deep link: `/?folder=/home/ewatkins/projects/<name>` |
| SSH | `ssh ewatkins@code.ewatkins.dev` (port 22) | Sidecar `linuxserver/openssh-server`; same IP as https via Cilium `lb-ipam-sharing-key` |
| Config PVC | `code-server-config`, 50Gi, `ReadWriteOnce` | StorageClass `nfs-fast` |
| Cluster access | ServiceAccount `code-server` bound to `cluster-admin` | `kubectl`/`flux` use the in-cluster config |
| Resources | requests: 100m CPU, 2Gi memory; limits: 8Gi memory | rustc release builds peak past 3Gi, and an OOM kill takes the whole IDE down |
| Server flags | `--enable-remote-storage`, `--disable-workspace-trust`, `--disable-update-check`, `--disable-telemetry` | UI state lives on the PVC, not per-browser; no Restricted Mode; Renovate owns upgrades |

## Authentication

code-server has no native OIDC, so an **oauth2-proxy sidecar** owns port 443: it terminates TLS (cert-manager `Certificate`, dns01), runs the Keycloak OIDC flow, and proxies authenticated traffic (websockets included) to code-server on loopback `127.0.0.1:8080` — which is unreachable from outside the pod, so there is no unauthenticated bypass path, in-cluster or otherwise. Unauthenticated requests are redirected to Keycloak (302). The Keycloak client must be created manually in the `master` realm:

| Setting | Value |
| --- | --- |
| Client ID | `code-server` |
| Client authentication | On (confidential) |
| Valid redirect URI | `https://code.ewatkins.dev/oauth2/callback` |
| Valid post logout redirect URI | `https://code.ewatkins.dev/*` |

The generated client secret goes into the Bitwarden `code-server-secret` item as `CODE_SERVER_OIDC_CLIENT_SECRET`.

oauth2-proxy also needs a cookie-encryption secret in the Bitwarden item: `CODE_SERVER_COOKIE_SECRET`, generated with `openssl rand -base64 32 | tr -- '+/' '-_'`.

Signing in to Keycloak is not enough on its own: oauth2-proxy only admits the addresses listed in `allowed-emails` in `app/configmap.yaml` (`--authenticated-emails-file`), because a session here is a cluster-admin shell. Any other account in the `master` realm gets a 403 after login. Edit that list to grant access; the ConfigMap change rolls the pod via reloader.

## Toolchain

An init container installs the same CLI tools as `task workstation:generic-linux` (topf, age, flux, sops, task, helmfile, jq, kustomize, yq, talosctl, kubeconform, kubectl, helm) into `~/.local/bin` on the PVC, which is first on `PATH`.

Versions are **pinned in the init container script** and downloaded from each project's release URL. Deliberately *not* via an installer-redirector like `i.jpillora.com` (which `task workstation:generic-linux` uses): that would make every pod start depend on a third-party service being healthy, and the pod cannot schedule while it is down — which is exactly what happened when that service started returning HTTP 500.

The install is guarded by a version marker (`~/.local/bin/.toolchain`). A restart whose pinned versions match the marker skips the install entirely, so the pod starts even with no network. Bumping a version in the script invalidates the marker and reinstalls.

### C toolchain (build-essential)

The upstream image ships no compiler or libc headers, so nothing native (Rust crates, node-gyp, cgo) can link. `apt-get install` would land on the ephemeral rootfs and vanish on restart, so it is split in two:

- The `y-devpkgs` init container (same image as the IDE) downloads `build-essential` and `clang` as `.deb` files into `~/.cache/devpkgs`. The cache is keyed on the image's `libc6`/`libgcc-s1`/`libstdc++6` versions, because `libc6-dev` must match `libc6` exactly; an image bump that moves them triggers a refetch, otherwise the download is skipped.
- A `postStart` hook on the IDE container runs `sudo dpkg -i` over that cache on every start. It needs no network and takes seconds; output goes to `/tmp/devpkgs.log`.

Both halves are best-effort: a failed download keeps the previous cache, and a failed install is logged without blocking the IDE. To add a package, append it to the `apt-get install --download-only` line and delete `~/.cache/devpkgs/.key` to force a refetch on the next restart.

Anything else in `/home/ewatkins` (VS Code extensions, dotfiles, language runtimes, cloned repos) persists on the PVC too. Note that **no secret is mounted under `/home/ewatkins`**: a mount there makes the kubelet create its parent directories as root inside the PVC, and code-server then cannot write its own `~/.config`.

## Secrets

The `code-server-secret` Secret is assembled from two Bitwarden items:

| Bitwarden item | Field | Becomes |
| --- | --- | --- |
| `code-server-secret` | `CODE_SERVER_OIDC_CLIENT_SECRET` | `client-secret` (oauth2-proxy) |
| `code-server-secret` | `CODE_SERVER_COOKIE_SECRET` | `cookie-secret` (oauth2-proxy session encryption) |
| `sops-age` | `age_agekey` (base64) | `age.key`, mounted at `/var/run/secrets/sops/age.key` (`SOPS_AGE_KEY_FILE`) |

The Age key is **not** copied into a code-server-specific field. It is read from the `sops-age` Bitwarden item, which `kubernetes/flux/vars/pushsecret.yaml` keeps in sync with the live `sops-age` Secret in `flux-system` — the one Flux actually decrypts with. Rotating the key therefore reaches code-server on its own.

There is deliberately **no stored `talosconfig`**. It is derived data (gitignored, generated by topf from `talos/secrets.sops.yaml`), so it is regenerated from the repo instead of held as a copy that can drift. `TALOSCONFIG` points at the repo's `./talosconfig`, the same file the Taskfile uses:

```bash
cd ~/projects/talos-cluster
task talos:talosconfig                                # decrypts talos/secrets.sops.yaml with the mounted Age key
talosctl version                                      # confirm it reaches the cluster
```

`kubectl` needs no kubeconfig at all — it falls back to the pod's ServiceAccount.

## Homebrew and Claude Code

Both live in persistent storage and are installed **once from the IDE terminal** (they self-update thereafter, so they are deliberately not managed by the init container's pinned toolchain):

```bash
# Homebrew — /home/linuxbrew is a PVC mount (~/.linuxbrew-home), so bottles work and installs persist
NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

# Claude Code — installs to ~/.local/bin, config in ~/.claude
curl -fsSL https://claude.ai/install.sh | bash
```

`brew shellenv` is evaluated by `/etc/profile.d/toolchain.sh` when brew is present. Caveats: brew formulas without bottles need a compiler (`brew install gcc` — also persisted); neither brew nor other glibc-linked tools run in **ssh sessions**, which land in the musl (Alpine) sidecar — use the IDE terminal for those.

## Working on this repo from code-server

The repo's root `Taskfile.yaml` pins `SOPS_AGE_KEY_FILE` and `KUBECONFIG` to repo-root paths, which override the pod's environment. After cloning to `~/projects/talos-cluster`, run once:

```bash
cd ~/projects/talos-cluster

# Taskfile expects ./age.key
ln -s /var/run/secrets/sops/age.key age.key

# Taskfile expects ./kubeconfig; build one from the pod's ServiceAccount.
# tokenFile (not an embedded token) so it follows the projected token as it rotates.
SA=/var/run/secrets/kubernetes.io/serviceaccount
kubectl config set-cluster great-lakes --kubeconfig=kubeconfig \
  --server=https://kubernetes.default.svc --certificate-authority=$SA/ca.crt --embed-certs=true
kubectl config set-context default --kubeconfig=kubeconfig --cluster=great-lakes --user=code-server
kubectl config use-context default --kubeconfig=kubeconfig
yq -i '.users = [{"name": "code-server", "user": {"tokenFile": "'"$SA"'/token"}}]' kubeconfig

task talos:talosconfig
```

Both files are gitignored, and both live on the PVC, so this survives pod restarts.

### Auto-pull on pod start

The `z-git-pull` init container runs `git pull --rebase --autostash` in every clone under `~/projects` (one or two levels deep, so `~/projects/talos-cluster` and `~/projects/minecraft/homestead` alike) before the IDE comes up, so a new session never opens onto a checkout that Renovate or another machine has since moved past. Each clone pulls its current branch's upstream; clones without one (detached HEAD, local-only branch) are skipped, and each pull is capped at 30 seconds.

The same container then marks every clone as trusted in Claude Code (`hasTrustDialogAccepted` under `projects` in `~/.claude.json`), so a fresh clone never stops on the "trust this folder?" prompt — from the next pod start on. It runs here rather than later because no Claude process is up yet to write the file back over the edit; if `~/.claude.json` doesn't exist the step is skipped, and a failed edit leaves the file untouched. `--autostash` restores uncommitted work afterwards and `--rebase` replays local commits on top instead of creating merge commits.

It reuses the code-server image (already on the node, already has git and ssh) rather than pulling a second image, and it is **best-effort by construction** — a missing clone, an unreachable GitHub, or a rebase conflict all `exit 0`, and a conflict additionally triggers `git rebase --abort` so the tree is never left mid-rebase. None of those may be the reason the IDE won't start.

The push side of that pull needs `~/.ssh/id_ed25519` at mode `0600` — see the `fsGroup` note below for why that used to reset on every restart.

A matching Claude Code `SessionStart` hook in `.claude/settings.json` runs the same pull, so a Claude session started against a long-running pod is current too. That file is covered by the repo's `.claude/` gitignore, so it lives on the PVC only.

## SSH

A `linuxserver/openssh-server` sidecar shares the pod and the home PVC. https (443) and ssh (22) are two ports on **one** LoadBalancer Service at `${CODE_SERVER}` (192.168.40.145) — deliberately one Service, not two sharing the IP: Cilium L2-announces per service, and split services get announced from different nodes, so two MACs answer ARP for the same address and established connections reset when the client's ARP cache flips. unifi-dns publishes the A record from the service annotation. (The internal gateway couldn't host this: its port 22 belongs to forgejo.)

- **Key auth only** (`PASSWORD_ACCESS=false`). `~/.ssh/authorized_keys` is **imported with `ssh-import-id gh:ewatkins gh:mmu-ewatkins` on every pod start** by the `ssh-home.sh` custom-cont-init script (which also moves the sidecar user's home from the image default `/config` to `/home/ewatkins`). Manage keys on either GitHub account; the import is atomic and authoritative — revoking a key on GitHub removes it here, manual edits to the file are overwritten, and if GitHub is unreachable the previous file is kept, so an outage cannot cause lockout.
- Host keys persist in `~/.ssh-server/` (the sidecar's `/config`, a subdirectory of the home PVC), so clients don't see host-key warnings after pod restarts.
- An SSH session is nearly as privileged as the IDE terminal: the pod's ServiceAccount token (cluster-admin) automounts into every container, and the shared toolchain's `kubectl` works against it. Only the age key mount (`/var/run/secrets/sops/age.key`) is app-container-only. `scp`, `rsync`, `sftp`, and VS Code Remote-SSH all work.
- No first-time key setup needed — the GitHub sync provides the initial `authorized_keys` too. sshd `StrictModes` requires the home not be group/world-writable; the init container enforces `0755`.

### Why the pod sets no `fsGroup`

The init container's `chmod 0755 /home/ewatkins` and `fsGroup` are mutually exclusive, and `fsGroup` lost.

`fsGroupChangePolicy: OnRootMismatch` skips the recursive ownership pass only when the volume root already carries the setgid bit and group-write. `0755` has neither, so the root mismatched on every start, kubelet walked the whole PVC, and OR'd `0660` onto every regular file. Anything created `0600` came back `0660` — host keys (sshd: "no hostkeys available") and, less visibly, `~/.ssh` **private keys**, which `ssh` refuses outright with "UNPROTECTED PRIVATE KEY FILE", breaking `git push` after every restart.

With `fsGroup` gone the PVC is owned entirely by the init container's `chown 1000:1000`, and file modes are left alone. The one thing `fsGroup` was still buying was group-readability on the mounted age key, so `code-server-secret` is mounted `0444` instead of `0400` — the mount is visible only to this pod's containers, whose only non-root uid is the intended reader.

`ssh-home.sh` still re-tightens host keys to `0600`; it's now a no-op safety net rather than load-bearing.

## Headless browser

A `chromedp/headless-shell` sidecar runs headless Chrome with its DevTools port on `127.0.0.1:9222`, so pages served inside the pod (a local preview on `127.0.0.1:8765`, say) can be opened, driven and screenshotted from the IDE terminal or by Claude Code. It shares the pod's network and the home PVC, so it reaches loopback dev servers and `file://` paths under `/home/ewatkins`. Connect with any CDP client, for example Playwright without its own browser download:

```js
// npm i playwright-core
const { chromium } = require('playwright-core');
const browser = await chromium.connectOverCDP('http://127.0.0.1:9222');
const page = await browser.newPage({ viewport: { width: 1400, height: 900 } });
await page.goto('http://127.0.0.1:8765/');
await page.screenshot({ path: 'preview.png', fullPage: true });
await browser.close(); // disconnects; the sidecar's Chrome keeps running
```

- **Loopback only.** The container's command replaces the image's `run.sh`, which exposes the unauthenticated DevTools port on `0.0.0.0` through socat. A browser in this pod can open code-server on `127.0.0.1:8080` (`--auth none`, so a cluster-admin shell), so the port must never be reachable from outside the pod.
- **`stable` pinned by digest.** The image also publishes dev and canary builds whose versions sort above stable, so Renovate follows the `stable` tag's digest rather than a version. Each update restarts the pod, like any other image bump here.
- `--no-sandbox`, because Chrome's sandbox needs user namespaces and RuntimeDefault seccomp blocks them; the rootfs is read-only, capabilities are dropped, and the profile lives in an `emptyDir` at `/tmp`, so every pod start begins with a clean profile.
- Fonts are the image's DejaVu set; pages that ship their own web fonts render with those.

## Health Monitoring

Gatus monitors `https://code.ewatkins.dev` every 1 minute, expecting HTTP 302 (the unauthenticated redirect to Keycloak).

## Links

- [Documentation](https://coder.com/docs/code-server)
- [GitHub Repository](https://github.com/coder/code-server)
