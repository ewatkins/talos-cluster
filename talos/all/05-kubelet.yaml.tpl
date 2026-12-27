---
# kubelet stays in the v1alpha1 form: Talos 1.14's KubeletConfig has no
# equivalent of extraMounts, which the OpenEBS hostpath volumes need. So the
# generated KubeletConfig and KubeNodeConfig documents are dropped.
apiVersion: v1alpha1
kind: KubeletConfig
$patch: delete
---
apiVersion: v1alpha1
kind: KubeNodeConfig
$patch: delete
---
machine:
  kubelet:
    image: ghcr.io/siderolabs/kubelet:{{ .KubernetesVersion }}
    defaultRuntimeSeccompProfileEnabled: true
    disableManifestsDirectory: true
    nodeIP:
      validSubnets:
        - 192.168.40.0/24
    extraMounts:
      - destination: /var/openebs/local
        type: bind
        source: /var/openebs/local
        options:
          - rbind
          - rshared
          - rw
    extraArgs:
      rotate-server-certificates: "true"
    extraConfig:
      # Prune unused images well before the ~85% DiskPressure eviction
      # threshold; the kubelet default (85/80) races eviction. huron hit 75%
      # with 530 cached images before this was added.
      imageGCHighThresholdPercent: 70
      imageGCLowThresholdPercent: 60
  nodeLabels:
    # The physical host (pve01/02/03 or caspian); see data.pve in topf.yaml.
    topology.kubernetes.io/zone: {{ .Node.Data.pve }}
