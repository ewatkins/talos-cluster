# [Scrutiny](https://github.com/AnalogJ/scrutiny)

Scrutiny is the SMART disk-health dashboard for the physical machines behind
the cluster. Only the hub (web UI/API + embedded InfluxDB, `omnibus` image)
runs in Kubernetes — the Talos nodes are VMs with no real disks. SMART data
is pushed to the hub by collectors running on the machines that own drives.

## Configuration

| Setting | Value | Notes |
| --- | --- | --- |
| URL | `https://scrutiny.ewatkins.dev` | Internal gateway only |
| Image | `ghcr.io/starosdev/scrutiny` (`2.x-omnibus`, digest-pinned) | Web + API + embedded InfluxDB, runs as root. **Fork**, not analogj: it adds MegaRAID/HBA detection, and its `SmartSupport` type parses both bool (SATA) and object (NVMe) `smart_support`, so NVMe drives can register. Pinned to a release rather than the floating `latest-omnibus` tag so Renovate raises real version bumps. |
| Storage | `scrutiny-data` PVC (openebs-hostpath, 5Gi) | `/opt/scrutiny/config` + `/opt/scrutiny/influxdb` |
| API auth | None | Sign-in is optional in 2.x and off by default. LAN-only exposure; collectors POST unauthenticated, and anyone on the LAN can change settings or delete drives |

## Upgrading from 1.x to 2.x

2.x migrates the database at startup, and changing the image tag back does not
undo that. Back up the volume first, with Scrutiny stopped. See the
[upgrade guide](https://github.com/Starosdev/scrutiny/blob/master/docs/UPGRADE_2.0.md).

```bash
# 1. Stop Scrutiny, and keep Flux from starting it again
flux -n observability suspend helmrelease scrutiny
kubectl -n observability scale deployment scrutiny --replicas=0
kubectl -n observability wait --for=delete pod -l app.kubernetes.io/name=scrutiny --timeout=2m

# 2. Copy the volume through a temporary pod
kubectl -n observability run scrutiny-backup --image=docker.io/library/busybox:1.37 --restart=Never \
  --overrides='{"spec":{"containers":[{"name":"scrutiny-backup","image":"docker.io/library/busybox:1.37","command":["sleep","3600"],"volumeMounts":[{"name":"data","mountPath":"/data"}]}],"volumes":[{"name":"data","persistentVolumeClaim":{"claimName":"scrutiny-data"}}]}}'
kubectl -n observability wait --for=condition=Ready pod/scrutiny-backup --timeout=2m
kubectl -n observability exec scrutiny-backup -- tar czf - -C /data config influxdb > ~/scrutiny-1.x.tar.gz
tar tzf ~/scrutiny-1.x.tar.gz   # must list config/scrutiny.db and influxdb/engine
kubectl -n observability delete pod scrutiny-backup

# 3. Merge the update, then let Flux roll it out
task reconcile
flux -n observability resume helmrelease scrutiny
kubectl -n observability rollout status deployment scrutiny
```

Then check `https://scrutiny.ewatkins.dev/api/version`, and that every drive has
a fresh reading after the next collector run. 2.x flags threshold failures that
1.x missed, so a drive can change to failed without anything new being wrong.

To go back, stop Scrutiny the same way, empty the volume, unpack the backup into
it, and revert the image tag. Never start 1.x on data that 2.x has used: it
deletes older readings. That is why the HelmRelease sets
`upgrade.remediation.retries: 0`, so Flux leaves a failed upgrade in place
instead of rolling back to the old image.

## Collectors (configured outside GitOps)

Each collector runs `smartctl` locally and POSTs results to
`https://scrutiny.ewatkins.dev`. `--host-id` groups drives per machine in the UI.

Use the starosdev fork's collectors, not analogj's. They don't have to match the
hub exactly (1.67.0 and 1.81.0 collectors reported fine to a 1.82.0 hub), but
keep them close. Upgrade the hub first, then the collectors. To see what each
machine runs:

```bash
curl -s https://scrutiny.ewatkins.dev/api/summary \
  | jq -r '.data.summary[].device | [.host_id, .device_name, .collector_version] | @tsv' | sort
```

2.x collectors skip common virtual disks unless `exclude_virtual_disks: false`
is set in `collector.yaml`.

### caspian (Unraid NAS)

Two containers, both managed from Unraid's Docker tab: `scrutiny-collector`
(SMART) and `scrutiny-collector-zfs` (ZFS pools). Keep both on the same version.

#### scrutiny-collector

- **Image**: `ghcr.io/starosdev/scrutiny:<version>-collector`, for example
  `2.5.0-collector`.
- **Privileged**: ON (or pass each `/dev/sdX` device + `SYS_RAWIO`) so
  `smartctl` can reach the drives, including MegaRAID/HBA disks.
- **Udev**: `/run/udev` mounted read-only for device-model detection.
- `COLLECTOR_API_ENDPOINT=https://scrutiny.ewatkins.dev`, `COLLECTOR_HOST_ID=Caspian`.
- **`COLLECTOR_CRON_SCHEDULE`**: this fork runs its **own internal scheduler**,
  so `run` blocks and only collects on this schedule (default `0 0 * * *` =
  midnight). Set it to `0 * * * *` for hourly. To force an immediate one-off
  from the container console, clear the var for that invocation:
  `COLLECTOR_CRON_SCHEDULE= scrutiny-collector-metrics run`.

Because the caspian drives sit behind a MegaRAID/HBA, the fork auto-detects
each disk twice — once as `/dev/sdX`, once via `--device megaraid,N /dev/bus/11`
— which duplicates them in the UI. Auto-detection can't be disabled, but an
`allow_listed_devices` allow-list restricts collection to only the listed
paths. `/mnt/user/appdata/scrutiny-collector/collector.yaml` is mounted at
`/opt/scrutiny/config/collector.yaml`:

```yaml
version: 1
host:
  id: Caspian
allow_listed_devices:
  - /dev/sda
  - /dev/sdb
  # ... one line each, through /dev/sdp
```

Drive names shift between boots, so the list covers a range instead of today's
eight names. The megaraid `/dev/bus/N` entries don't match it, so they're dropped
and only the eight array/cache disks register.

#### scrutiny-collector-zfs

- **Image**: `ghcr.io/starosdev/scrutiny:<version>-collector-zfs`.
- **Device**: `/dev/zfs`. It doesn't need to be privileged.
- `COLLECTOR_ZFS_API_ENDPOINT=https://scrutiny.ewatkins.dev`,
  `COLLECTOR_ZFS_HOST_ID=Caspian`.
- `COLLECTOR_ZFS_CRON_SCHEDULE=*/15 * * * *`, `COLLECTOR_ZFS_RUN_STARTUP=true`.

### pve01 / pve02 / pve03 (Proxmox hosts)

Collector binary + cron on each host, from the starosdev fork's releases.

```bash
apt-get install -y smartmontools
curl -fsSL -o /usr/local/bin/scrutiny-collector-metrics \
  https://github.com/Starosdev/scrutiny/releases/download/v2.5.0/scrutiny-collector-metrics-linux-amd64
chmod +x /usr/local/bin/scrutiny-collector-metrics

# one-off test run (root, so smartctl can reach the disks incl. any HBA)
/usr/local/bin/scrutiny-collector-metrics run \
  --api-endpoint https://scrutiny.ewatkins.dev --host-id "$(hostname)"

# hourly via cron. COLLECTOR_CRON_SCHEDULE must stay UNSET here: with it set,
# the fork's `run` starts its own blocking scheduler instead of a one-shot,
# which would pile up under OS cron.
cat > /etc/cron.d/scrutiny <<'EOF'
0 * * * * root /usr/local/bin/scrutiny-collector-metrics run --api-endpoint https://scrutiny.ewatkins.dev --host-id "$(hostname)" >/dev/null 2>&1
EOF
```

## Links

- [starosdev fork (hub + collectors in use here)](https://github.com/Starosdev/scrutiny)
- [Upstream documentation](https://github.com/AnalogJ/scrutiny#readme)
- [Collector docs](https://github.com/AnalogJ/scrutiny/blob/master/docs/INSTALL_HUB_SPOKE.md)
