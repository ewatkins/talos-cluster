---
# NIC selected by MAC (see topf.yaml). MTU 1500: VLAN 40 is a 1500 network, and
# 9000 black-holed off-VLAN traffic.
apiVersion: v1alpha1
kind: LinkAliasConfig
name: ethSel0
selector:
  match: glob("{{ .Node.Data.mac }}", mac(link.hardware_addr))
---
apiVersion: v1alpha1
kind: LinkConfig
name: ethSel0
mtu: 1500
addresses:
  - address: {{ .Node.IP }}/24
routes:
  - gateway: 192.168.40.1
---
apiVersion: v1alpha1
kind: ResolverConfig
nameservers:
  - address: 192.168.40.1
searchDomains:
  disableDefault: true
hostDNS:
  enabled: true
  resolveMemberNames: true
  forwardKubeDNSToHost: false
