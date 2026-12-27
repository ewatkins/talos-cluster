# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repo Is

A GitOps-managed Kubernetes home lab running on **Talos Linux** (7 nodes named after lakes, the Great Lakes first: superior, huron, michigan, erie, ontario, tahoe, champlain) on a Proxmox hypervisor, except champlain, a VM on caspian (Unraid). Flux CD watches `kubernetes/apps/` and reconciles cluster state from Git. Renovate Bot auto-creates PRs for dependency updates.

## Common Commands

All automation uses [Go Task](https://taskfile.dev). Run `task` with no args to list all available tasks.

```bash
task                          # List all tasks
task reconcile                # Force Flux to sync Git → cluster (flux:reconcile)
task validate                 # Validate all manifests against schemas (kubeconform)
task resources                # Gather cluster diagnostics
task flux:apply path=<ns>/<app> ks=<name>  # Server-side apply a Kustomization's build
task talos:render             # Render + validate machine configs into talos/clusterconfig
task talos:diff [node=NODE]   # What applying topf.yaml would change on the nodes
task talos:apply [node=NODE]  # Apply via topf (diff + confirm per node)
task talos:upgrade node=NODE  # Manual Talos upgrade (topf, always --reboot-mode=powercycle)
task talos:upgrade-k8s        # Manual Kubernetes upgrade (dry-run diff, then prompt)
task talos:talosconfig        # Regenerate ./talosconfig from the Talos secrets
task talos:kubeconfig         # Refresh ./kubeconfig from Talos
task proxmox:check           # Dry run of the rolling Proxmox upgrade (health + plan)
task proxmox:schedule [at="tomorrow 04:00"]  # One-shot rolling Proxmox + PBS upgrade (container on caspian)
task proxmox:logs [-- list|latest|N|follow]  # Browse past upgrade runs' logs
task sops:encrypt             # Encrypt any unencrypted *.sops.* files
task workstation:brew         # Install CLI tools locally — pick per platform:
                              #   :brew (Brewfile), :arch (Archfile), :generic-linux (curl into ~/.local/bin, bin_dir= to override)
```

tuppr does routine Talos/Kubernetes upgrades; the `talos:` tasks are the manual path. `talos:bootstrap` and `flux:bootstrap` are a rebuild checklist that hasn't been run since the topf/Flux Operator moves.

**Environment requirements:** Task sets `KUBECONFIG=./kubeconfig`, `TALOSCONFIG=./talosconfig` and `SOPS_AGE_KEY_FILE=./age.key` (all git-ignored; `age.key` can be a symlink to the real key). Inside a pod with a ServiceAccount token (a Coder `kubernetes` workspace) it leaves `KUBECONFIG` empty instead, so kubectl/flux/helm use the pod's identity; `KUBE_AUTH=kubeconfig` forces the file. A `KUBECONFIG` exported by your shell still overrides the Taskfile's.

## Repository Structure

```
kubernetes/
├── apps/          # All application deployments (15 namespaces/categories)
├── bootstrap/     # One-time cluster bootstrapping resources
├── components/    # Reusable Kustomize components shared across apps
└── flux/          # Flux system config, variables, and top-level Kustomizations
talos/
├── topf.yaml              # Cluster definition: nodes, versions, schematics (topf input)
├── all/ control-plane/ worker/  # Machine-config patches, merged in that order
├── schematics/            # Image Factory schematics (control plane, iGPU workers)
├── clusterconfig/         # Rendered node configs, git-ignored (do not hand-edit)
└── secrets.sops.yaml      # Encrypted Talos secrets bundle
terraform/
├── talos/                 # The Talos VMs themselves (Proxmox + caspian); run by hand for now, see its README
└── ...                    # Applied by tofu-controller on merge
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
- Node IPs: superior=192.168.40.11, huron=192.168.40.12, michigan=192.168.40.13, erie=192.168.40.14, ontario=192.168.40.15, tahoe=192.168.40.16, champlain=192.168.40.17
- Node subnet: `192.168.40.0/24` (VLAN 40, gateway `192.168.40.1`); migrated off `10.40.0.0/16` on 2026-08-20
- Pod CIDR: `10.69.0.0/16` | Service CIDR: `10.96.0.0/16`
- Machine configs are built by [topf](https://github.com/postfinance/topf) from `talos/topf.yaml` + patches (talhelper is archived). Patches use the Talos 1.14 documents (KubeAPIServerConfig, ResolverConfig, ...); declaring a setting in both v1alpha1 and its document is rejected, and `topf render` doesn't validate, so use `task talos:render`. kubelet deliberately stays v1alpha1 (extraMounts has no 1.14 equivalent)

## Validation

Before committing changes to manifests, run:
```bash
task kubernetes:validate      # Schema validation
```

CI runs [flate](https://github.com/home-operations/flate) validation and diffs on PRs (`.github/workflows/flate.yaml`); `flate test all --path kubernetes/flux` runs the same check locally.
