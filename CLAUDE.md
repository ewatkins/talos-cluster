# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repo Is

A GitOps-managed Kubernetes home lab running on **Talos Linux** (6 nodes primarily named after the Great Lakes: superior, huron, michigan, erie, ontario, tahoe) on a Proxmox hypervisor. Flux CD watches `kubernetes/apps/` and reconciles cluster state from Git. Renovate Bot auto-creates PRs for dependency updates.

## Common Commands

All automation uses [Go Task](https://taskfile.dev). Run `task` with no args to list all available tasks.

```bash
task                          # List all tasks
task reconcile                # Force Flux to sync Git → cluster (flux:reconcile)
task validate                 # Validate all manifests against schemas (kubeconform)
task resources                # Gather cluster diagnostics
task flux:apply path=<ns>/<app> ks=<name>  # Server-side apply a Kustomization's build
task talos:upgrade node=NODE  # Manual Talos upgrade of one node (always --reboot-mode=powercycle)
task talos:upgrade-k8s        # Manual Kubernetes upgrade (dry-run diff, then prompt)
task talos:apply-node node=NODE  # Re-render clusterconfig, dry-run diff, then apply
task talos:kubeconfig         # Refresh ./kubeconfig from Talos
task sops:encrypt             # Encrypt any unencrypted *.sops.* files
task workstation:brew         # Install CLI tools locally — pick per platform:
                              #   :brew (Brewfile), :arch (Archfile), :generic-linux (curl into ~/.local/bin, bin_dir= to override)
```

tuppr does routine Talos/Kubernetes upgrades; the `talos:` tasks are the manual path. `talos:bootstrap` and `flux:bootstrap` are a rebuild checklist that hasn't been run since the talhelper/Flux Operator moves.

**Environment requirements:** Task sets `KUBECONFIG=./kubeconfig`, `TALOSCONFIG=./talosconfig` and `SOPS_AGE_KEY_FILE=./age.key` (all git-ignored; `age.key` can be a symlink to the real key), so tasks never follow whatever cluster the shell points at.

## Repository Structure

```
kubernetes/
├── apps/          # All application deployments (15 namespaces/categories)
├── bootstrap/     # One-time cluster bootstrapping resources
├── components/    # Reusable Kustomize components shared across apps
└── flux/          # Flux system config, variables, and top-level Kustomizations
talos/
├── talconfig.yaml         # Cluster definition (talhelper input)
├── clusterconfig/         # Generated Talos node configs, git-ignored (do not hand-edit)
└── talsecret.sops.yaml    # Encrypted Talos secrets
.taskfiles/        # Task module definitions (one per concern)
.renovate/         # Renovate bot configuration modules
```

## Key Architectural Patterns

### GitOps Flow
Flux watches `kubernetes/apps/` recursively (every 30 min). Each app has a `ks.yaml` (Flux `Kustomization` resource) that points to its directory. Secrets are decrypted by Flux using the `sops-age` Kubernetes secret at reconcile time.

### App Structure
Every application follows this pattern:
```
kubernetes/apps/<namespace>/<app>/
├── ks.yaml           # Flux Kustomization(s) with dependsOn, postBuild substitutions
├── kustomization.yaml # Kustomize entrypoint
├── helmrelease.yaml  # HelmRelease with chart source and values
└── ...               # Additional resources (certificates, ingress, etc.)
```

### Secret Management
- **SOPS + Age** for secrets in Git: only `data`/`stringData` fields are encrypted (metadata stays readable)
- **ExternalSecrets Operator + Bitwarden** for runtime secrets synced into the cluster
- Age public key: `age16ve7n3m9ucqtxgfv220gdf7wlgp8vhurx5vspw365g797vwy5pds56p93y`
- Never commit `age.key` or `kubeconfig` — both are git-ignored
- SOPS config is in `.sops.yaml`; run `task sops:encrypt` after editing any `.sops.yaml` file

### Variable Substitution
Flux applies post-build variable substitution using two sources:
- `cluster-settings` ConfigMap (`kubernetes/flux/vars/cluster-settings.yaml`) — non-secret values like node IPs and service IPs
- `cluster-secrets` SOPS-encrypted Secret — sensitive values like domain names and credentials

Use `${VARIABLE_NAME}` syntax in manifests; variables are defined in those two files.

### Networking
- CNI: **Cilium** (eBPF), with Cilium L2 announcements for LoadBalancer IPs
- API VIP: Talos layer-2 VIP (`192.168.40.10`) — kube-vip was removed
- Ingress: **Envoy Gateway** — internal (`192.168.40.40`) and external (`192.168.40.30`)
- DNS: **k8s-gateway** (`192.168.40.20`) + CoreDNS for in-cluster
- LoadBalancer pool: `192.168.40.100`–`192.168.40.245`

### Storage
- **OpenEBS** (default local storage)
- **Minio** (S3-compatible object storage for Loki, Thanos, etc.)

### Node Upgrades
- **tuppr** manages Talos and Kubernetes upgrades (replaced system-upgrade-controller)
- Upgrade specs live in `kubernetes/apps/system-upgrade/tuppr/upgrades/`

## Talos Cluster Details

- Cluster name: `great-lakes`
- Node IPs: superior=192.168.40.11, huron=192.168.40.12, michigan=192.168.40.13, erie=192.168.40.14, ontario=192.168.40.15, tahoe=192.168.40.16
- Node subnet: `192.168.40.0/24` (VLAN 40, gateway `192.168.40.1`); migrated off `10.40.0.0/16` on 2026-08-20
- Pod CIDR: `10.69.0.0/16` | Service CIDR: `10.96.0.0/16`
- Generated node configs live in `talos/clusterconfig/` — regenerate with `talhelper genconfig` after editing `talconfig.yaml`

## Validation

Before committing changes to manifests, run:
```bash
task kubernetes:validate      # Schema validation
```

CI runs [flate](https://github.com/home-operations/flate) validation and diffs on PRs (`.github/workflows/flate.yaml`); `flate test all --path kubernetes/flux` runs the same check locally.
