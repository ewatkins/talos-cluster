# Valkey

[Valkey](https://valkey.io/) is the Redis-compatible store behind the cluster's
application caches, sessions and job queues. It replaced Dragonfly (and the
Dragonfly operator) in December 2026.

There are three instances, all built from the
[`components/valkey`](../../../components/valkey/helmrelease.yaml) Kustomize
component (app-template, one Deployment and a Service of the same name):

| Instance | Address | Used by |
| --- | --- | --- |
| `valkey` (this app) | `valkey.database.svc.cluster.local:6379` | calagopus (key prefix), forgejo, paperless, patchmon, dispatcharr (DB 5), Thanos query cache |
| `immich-valkey` | `immich-valkey.media.svc.cluster.local:6379` | Immich (BullMQ job queues) |
| `netbox-valkey` | `netbox-valkey.default.svc.cluster.local:6379` | NetBox (RQ tasks on DB 0, cache on DB 1) |

To give another app its own instance, add `../../../../components/valkey` to
its Flux Kustomization's `components`; it's named `${APP}-valkey` (override with
`VALKEY_NAME`).

## Design

- **One replica, no persistence.** Everything stored is a cache or a job
  queue, and no RDB/AOF is written (`--save ""`, `--appendonly no`). A node
  drain or reboot means a short blip while the pod moves; the clients
  reconnect. Failover with Sentinel was ruled out: the apps take a single
  Redis host, so it would need a proxy (HAProxy) in front as well.
- **Memory:** 512Mi limit, `maxmemory 400mb` (`VALKEY_MAXMEMORY`) so Valkey
  refuses writes before the kernel kills it, and `noeviction` because BullMQ,
  Celery and RQ must not lose jobs to eviction.
- **Security:** runs as UID 999, read-only root filesystem, all capabilities
  dropped, `/data` an emptyDir.

## Monitoring

- A `redis_exporter` sidecar on port 9121, scraped by a ServiceMonitor.
- Grafana: "Redis Dashboard for Prometheus Redis Exporter 1.x" (gnet 763).
- Gatus: TCP check on `valkey.database:6379` (Infrastructure, priority 1).
