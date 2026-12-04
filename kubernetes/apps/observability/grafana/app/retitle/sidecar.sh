#!/bin/sh
# Run by the dashboard sidecar after every sync: Grafana reads the renamed
# mirror in _titled, never the sidecar's own files.
exec python3 /retitle/retitle.py /tmp/dashboards /tmp/dashboards/_titled
