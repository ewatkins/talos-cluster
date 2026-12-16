#!/usr/bin/env python3
"""Relay the cluster Gatus's results to the external Gatus's external-endpoints.

Every POLL seconds: read the latest results from the local Gatus, push each
one not pushed before to the matching external endpoint (same key), then push
the relay's own heartbeat. Only success and duration go out, never the error
text or hostname, so the public page shows no more than status.ewatkins.dev.
Keys the VM doesn't declare are skipped; scripts/gatus-external-endpoints.py
writes the VM's list.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime

LOCAL = os.environ.get("LOCAL_URL", "http://gatus.observability.svc.cluster.local").rstrip("/")
REMOTE = os.environ.get("REMOTE_URL", "https://uptime.ewatkins.dev").rstrip("/")
TOKEN = os.environ["GATUS_PUSH_TOKEN"]
POLL = int(os.environ.get("POLL_SECONDS", "30"))
KEYS_EVERY = 600
# Must match RELAY in scripts/gatus-external-endpoints.py.
RELAY_KEY = "cluster_status-relay"


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def get_json(url):
    with urllib.request.urlopen(url, timeout=20) as resp:
        return json.load(resp)


def push(key, success, duration_ms=None):
    query = {"success": "true" if success else "false"}
    if duration_ms is not None:
        query["duration"] = f"{duration_ms}ms"
    req = urllib.request.Request(
        f"{REMOTE}/api/v1/endpoints/{urllib.parse.quote(key)}/external?{urllib.parse.urlencode(query)}",
        method="POST", headers={"Authorization": f"Bearer {TOKEN}"},
    )
    with urllib.request.urlopen(req, timeout=20):
        pass


def remote_keys():
    # The external endpoints are in the public statuses list.
    return {s["key"] for s in get_json(f"{REMOTE}/api/v1/endpoints/statuses?page=1&pageSize=1")}


def main():
    last = {}  # key -> timestamp of the newest result pushed
    keys, keys_at = set(), 0.0
    missing_logged = set()
    first = True
    while True:
        started = time.monotonic()
        try:
            if started - keys_at > KEYS_EVERY or not keys:
                keys, keys_at = remote_keys(), started
            statuses = get_json(f"{LOCAL}/api/v1/endpoints/statuses?page=1&pageSize=10")
            pushed = 0
            for s in statuses:
                key = s["key"]
                if key not in keys:
                    if key not in missing_logged:
                        log(f"{key}: not on the external Gatus, skipped (rerun the generator?)")
                        missing_logged.add(key)
                    continue
                results = sorted(s.get("results") or [], key=lambda r: datetime.fromisoformat(r["timestamp"]))
                if not results:
                    continue
                newest = results[-1]["timestamp"]
                # After a restart only the latest result goes out.
                fresh = results[-1:] if key not in last else [
                    r for r in results if datetime.fromisoformat(r["timestamp"]) > datetime.fromisoformat(last[key])
                ]
                for r in fresh:
                    push(key, bool(r.get("success")), int(r.get("duration") or 0) // 1_000_000)
                    pushed += 1
                last[key] = newest
            push(RELAY_KEY, True)
            if first:
                log(f"first round: pushed {pushed} results to {REMOTE}")
                first = False
        except (urllib.error.URLError, OSError, ValueError, KeyError) as exc:
            # Stale results are retried next round; the VM's heartbeats show the gap.
            log(f"round failed: {type(exc).__name__}: {exc}")
        time.sleep(max(1, POLL - (time.monotonic() - started)))


if __name__ == "__main__":
    main()
