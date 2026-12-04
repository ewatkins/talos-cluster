# [Grafana Alloy](https://grafana.com/docs/alloy/latest/)

Alloy runs as a DaemonSet on every node, tailing the container log files under `/var/log/pods` and shipping them to [Loki](../loki/README.md). It replaces Promtail, which reached end of life; both run side by side until Alloy is verified.

The [config](app/resources/config.alloy) is a port of the Promtail chart's `kubernetes-pods` job, so log streams keep the same labels and existing LogQL queries, dashboards, and Loki alert rules work unchanged:

| Label | Source |
| --- | --- |
| `app` | First of `app.kubernetes.io/name`, `app`, the controller name (ReplicaSet hash stripped), or the pod name |
| `instance` | `app.kubernetes.io/instance` or `instance` |
| `component` | `app.kubernetes.io/component` or `component` |
| `job` | `<namespace>/<app>` |
| `namespace`, `pod`, `container`, `node_name` | Pod metadata |
| `filename` | Log file path (added by `loki.source.file`) |
| `stream` | `stdout` / `stderr` (from the CRI parser) |

## Configuration

| Setting | Value | Notes |
| --- | --- | --- |
| Chart | `grafana/alloy` | Grafana HelmRepository |
| Controller | DaemonSet | Each pod discovers only its own node's pods |
| Config | `alloy-config` ConfigMap | Generated from `app/resources/config.alloy` with Flux substitution disabled (relabel rules use `$1`) |
| Loki endpoint | `http://loki-headless.observability.svc.cluster.local:3100/loki/api/v1/push` | |
| Positions | hostPath `/var/lib/alloy` | Survive pod restarts |
| Promtail handover | `legacy_positions_file` from hostPath `/run/promtail` | Read once, on the first start, so the switch neither re-sent nor skipped lines. `/run` is tmpfs, so the old file disappears with the next node reboot. |
| Run as | root, read-only root filesystem, all capabilities dropped | Needed to read `/var/log/pods` |
| ServiceMonitor | Enabled | |

## Links

- [Documentation](https://grafana.com/docs/alloy/latest/)
- [Helm Chart](https://github.com/grafana/alloy/tree/main/operations/helm/charts/alloy)
- [GitHub Repository](https://github.com/grafana/alloy)
