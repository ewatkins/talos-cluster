# [Grafana](https://grafana.com/)

Operational dashboards for metrics, logs, and alerts. Runs 2 replicas and authenticates via Keycloak generic OAuth.

## Data Sources

| Source | URL | Purpose |
| --- | --- | --- |
| Prometheus | `thanos-query-frontend.observability.svc.cluster.local:10902` | Cluster metrics via Thanos (recent data from Prometheus, older from object storage) |
| Loki | `loki-headless.observability.svc.cluster.local:3100` | Log aggregation |
| OCI Logs / OCI Metrics | Oracle Cloud | minecraft-relay VM logs and bandwidth |
| IP Geolocation | `ip-api.com` | Maps on the Minecraft relay dashboards |

The Prometheus datasource keeps the UID `prometheus`; dashboards that use `${DS_PROMETHEUS}` are mapped to that UID.

## Dashboard Folders

Every dashboard comes from Git; anything created or edited in the UI isn't kept in sync and should be exported into the repo instead. Two sources feed the same folders:

- the HelmRelease `dashboards` block (grafana.com IDs and raw URLs), one provider per folder;
- ConfigMaps/Secrets labelled `grafana_dashboard`, picked up by the sidecar from any namespace, with the folder taken from the `grafana_folder` annotation.

| Folder | Contents |
| --- | --- |
| Cluster | Kubernetes / Views (global, namespaces, nodes, pods), API server, volumes; kube-prometheus-stack's etcd, controller manager, scheduler and kubelet |
| Nodes | Node Exporter Full; kube-prometheus-stack's USE method (cluster, node) |
| Networking | Cilium agent, Hubble, CoreDNS, External DNS, Cloudflare tunnels |
| GitOps | Flux cluster, control plane, performance and API performance |
| Observability | Prometheus, Thanos (overview, query, query frontend, store, compact, sidecar), Grafana |
| Platform | cert-manager, External Secrets, Dragonfly, Spegel, Node Feature Discovery, VPA recommendations |
| Minecraft | minecraft-relay analytics, security and bandwidth |

kube-prometheus-stack and Cilium ship more dashboards than are kept; their HelmReleases drop the rest with `postRenderers`.

## Links

- [Documentation](https://grafana.com/docs/grafana/latest/)
- [GitHub Repository](https://github.com/grafana/grafana)
- [Helm Chart](https://github.com/grafana/helm-charts/tree/main/charts/grafana)
