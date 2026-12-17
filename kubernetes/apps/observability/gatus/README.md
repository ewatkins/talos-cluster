# [Gatus](https://github.com/TwiN/gatus)

Automated developer-oriented status page that monitors endpoints and alerts on failures.

## Configuration

Endpoints can be added in three ways:

1. Directly in the main [config](app/resources/config.yaml)
2. Via a dedicated `ConfigMap` with the label `gatus.io/enabled: "true"`
3. Via a shared [Kustomize component](../../../components/gatus/)

A `k8s-sidecar` (native sidecar) runs alongside Gatus and watches cluster-wide for ConfigMaps carrying the `gatus.io/enabled` label, the main config included. When a matching ConfigMap is created, updated, or deleted, the sidecar writes it into `/data/config` on the PVC (`GATUS_CONFIG_PATH`) and Gatus picks it up without a restart. The SQLite history lives beside it at `/data/sqlite.db`.

## Adding via ConfigMap

The ConfigMap must have the label `gatus.io/enabled: "true"` to be picked up automatically.

```yaml
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: "${APP}-gatus"
  labels:
    gatus.io/enabled: "true"
data:
  config.yaml: |
    endpoints:
      - name: "${APP}"
        group: "${GATUS_GROUP:-Apps}"
        url: "https://${GATUS_SUBDOMAIN:-${APP}}.${GATUS_DOMAIN:-default.domain}"
        interval: 1m
        ui:
          hide-hostname: true
          hide-url: true
        conditions:
          - "[STATUS] == ${GATUS_STATUS:-200}"
        alerts:
          - type: pushover
```

## Public page

status.ewatkins.dev runs on the Oracle VM ([config](../../../../terraform/oracle-uptime/config.yaml)) and shows this Gatus's results, relayed by [gatus-push](push/). When a push to main touches a check, the [gatus-sync workflow](../../../../.github/workflows/gatus-sync.yaml) waits for Flux to deploy it and updates the page's list of checks. A schedule catches anything that missed, though GitHub can start it hours late. Only its name, group, status, response time and any `*.ewatkins.dev` hostname become public. To keep a check off the page, add its key to `EXCLUDE` in [gatus-external-endpoints.py](../../../../scripts/gatus-external-endpoints.py).

## Alerting

### Groups

The `internal` component puts a check in **Apps** and the `media` component in **Media**; set `GATUS_GROUP` in the app's `ks.yaml` `postBuild.substitute` to file it elsewhere. Current groups: Proxmox, Network, Databases, Storage (infrastructure); Monitoring, Development, Apps (internal tools); Media, Arr; Minecraft; External; Guarded. Keep groups to about seven checks; the page shows four per row on wide screens (`ui.custom-css` in the main config). A check's key is `<group>_<name>`, so moving it starts its history over.

Every check runs each minute, here and on the external Gatus, so an alert fires after about 3 minutes; don't set a different `interval` or `failure-threshold` per check.

Gatus sends alerts to Pushover itself (`alerting.pushover` in the main [config](app/resources/config.yaml)); nothing goes through Grafana. Each endpoint opts in with an `alerts` entry, and `default-alert` supplies the rest: 3 failures in a row to fire, 2 successes to resolve, a notice on resolve, and a reminder every 12h.

Groups that other things depend on (External, Proxmox, Network, Databases, Storage, Guarded) send at high priority with a 4h reminder:

```yaml
alerts:
  - type: pushover
    minimum-reminder-interval: 4h
    provider-override:
      priority: 1
```

Everything else uses the plain `- type: pushover` shown above. The shared components already include the right block.

## Adding via Kustomize Component

Include one of the following components in the app's `kustomization.yaml`:

- `components/gatus/external` — DNS resolves externally, expects HTTP 200
- `components/gatus/internal` — Internal only, hides URL/hostname
- `components/gatus/guarded` — Verifies the endpoint is _not_ externally accessible

Add the following to `ks.yaml` under `postBuild.substitute` as needed:

| Variable | Description |
| --- | --- |
| `APP` | Application name (usually set via `*app` substitution) |
| `GATUS_SUBDOMAIN` | Override the subdomain if different from the app name |
| `GATUS_PATH` | Health check path, e.g. `/-/healthz` |
| `GATUS_STATUS` | Expected HTTP status code if not `200` |

## Links

- [Documentation](https://gatus.io/docs)
- [GitHub Repository](https://github.com/TwiN/gatus)
- [Helm Chart](https://github.com/TwiN/helm-charts/tree/master/charts/gatus)
