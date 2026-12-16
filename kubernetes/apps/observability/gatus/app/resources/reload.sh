#!/bin/sh
# Run by the config-sync sidecar after every change. Gatus reloads when a config
# file gets newer, so it misses deletions: without this, a removed app's check
# keeps running (and alerting) until some other check changes.
# -c: never create the file, in case the main config hasn't synced yet.
touch -c /data/config/namespace_observability.configmap_gatus-configmap.config.yaml
