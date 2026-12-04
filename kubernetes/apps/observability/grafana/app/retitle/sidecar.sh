#!/bin/sh
# Run by the dashboard sidecar after every sync: Grafana reads the renamed
# mirror on the storage volume, never the sidecar's own files.
exec python3 /retitle/retitle.py /tmp/dashboards /var/lib/grafana/dashboards/_sidecar
