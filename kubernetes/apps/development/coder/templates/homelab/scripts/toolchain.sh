#!/bin/sh
# Installs the CLI toolchain into ~/.local/bin (same set as
# `task workstation:generic-linux`), straight from each project's release URL:
# an installer-redirector service is a dependency the workspace shouldn't have.
# A matching version marker skips the install, so a restart needs no network.
# Ported from code-server's `tools` init container.
set -eu

TOPF=v0.6.2
AGE=v1.3.1
FLUX=2.9.2
SOPS=v3.13.2
TASK=v3.52.0
HELMFILE=1.7.0
JQ=jq-1.8.2
KUSTOMIZE=v5.8.1
YQ=v4.53.3
TALOSCTL=v1.13.6
KUBECONFORM=v0.8.0
KUBECTL=v1.36.2
HELM=v3.21.3

BIN="${HOME}/.local/bin"
MARKER="${BIN}/.toolchain"
STAMP="${TOPF} ${AGE} ${FLUX} ${SOPS} ${TASK} ${HELMFILE} ${JQ} ${KUSTOMIZE} ${YQ} ${TALOSCTL} ${KUBECONFORM} ${KUBECTL} ${HELM}"

mkdir -p "${BIN}"
if [ -f "${MARKER}" ] && [ "$(cat "${MARKER}")" = "${STAMP}" ]; then
  echo "toolchain up to date, skipping install"
  exit 0
fi

TMP=$(mktemp -d)
cd "${TMP}"
curl -fsSL -o sops       "https://github.com/getsops/sops/releases/download/${SOPS}/sops-${SOPS}.linux.amd64"
curl -fsSL -o jq         "https://github.com/jqlang/jq/releases/download/${JQ}/jq-linux-amd64"
curl -fsSL -o yq         "https://github.com/mikefarah/yq/releases/download/${YQ}/yq_linux_amd64"
curl -fsSL -o talosctl   "https://github.com/siderolabs/talos/releases/download/${TALOSCTL}/talosctl-linux-amd64"
curl -fsSL -o kubectl    "https://dl.k8s.io/release/${KUBECTL}/bin/linux/amd64/kubectl"
curl -fsSL "https://github.com/postfinance/topf/releases/download/${TOPF}/topf_linux_amd64.tar.gz"                          | tar xz topf
curl -fsSL "https://github.com/FiloSottile/age/releases/download/${AGE}/age-${AGE}-linux-amd64.tar.gz"                      | tar xz --strip-components=1 age/age age/age-keygen
curl -fsSL "https://github.com/fluxcd/flux2/releases/download/v${FLUX}/flux_${FLUX}_linux_amd64.tar.gz"                     | tar xz flux
curl -fsSL "https://github.com/go-task/task/releases/download/${TASK}/task_linux_amd64.tar.gz"                               | tar xz task
curl -fsSL "https://github.com/helmfile/helmfile/releases/download/v${HELMFILE}/helmfile_${HELMFILE}_linux_amd64.tar.gz"    | tar xz helmfile
curl -fsSL "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2F${KUSTOMIZE}/kustomize_${KUSTOMIZE}_linux_amd64.tar.gz" | tar xz kustomize
curl -fsSL "https://github.com/yannh/kubeconform/releases/download/${KUBECONFORM}/kubeconform-linux-amd64.tar.gz"            | tar xz kubeconform
curl -fsSL "https://get.helm.sh/helm-${HELM}-linux-amd64.tar.gz"                                                             | tar xz --strip-components=1 linux-amd64/helm
chmod 0755 ./*
# Only replace the installed set once every download succeeded.
mv ./* "${BIN}/"
echo "${STAMP}" > "${MARKER}"
rm -rf "${TMP}"
