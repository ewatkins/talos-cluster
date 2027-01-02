#!/usr/bin/env python3
"""Print a short Pulse health summary for Hermes. Only sends GET requests.

Used by the daily homelab report and runnable on demand. Needs a Pulse token
with just the monitoring:read scope.
"""
import json
import os
import sys
import urllib.request
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import opencode_usage  # noqa: E402

URL = os.environ.get("PULSE_URL", "http://pulse.observability.svc.cluster.local:7655")
TOKEN_FILE = os.environ.get("PULSE_TOKEN_FILE", "/secrets/pulse/token")
STORAGE_WARN = 85
BACKUP_WINDOW = timedelta(hours=26)


def get(path):
    with open(TOKEN_FILE, encoding="utf-8") as f:
        token = f.read().strip()
    req = urllib.request.Request(URL + path, headers={"X-API-Token": token})
    with urllib.request.urlopen(req, timeout=20) as resp:
        return json.load(resp)


def get_all(path):
    rows, page = [], 1
    while True:
        body = get(f"{path}?limit=100&page={page}")
        rows += body["data"]
        if page >= body["meta"]["totalPages"]:
            return rows
        page += 1


def parse(ts):
    return datetime.fromisoformat(ts.replace("Z", "+00:00"))


def section(title, lines, empty):
    print(f"\n## {title}")
    print("\n".join(f"- {line}" for line in lines) if lines else empty)


def main():
    now = datetime.now(timezone.utc)
    print(f"Pulse summary, {now:%Y-%m-%d %H:%M} UTC")

    alerts = get("/api/alerts/active")
    section("Active alerts", [
        f"{a.get('level', '?')}: {a.get('resourceName', '?')}: {a.get('message', '?')}"
        for a in alerts], "None")

    resources = get_all("/api/resources")
    bad = []
    for r in resources:
        health = r.get("health") or {}
        if health.get("verdict", "ok") == "ok" and r.get("status") == "online":
            continue
        reasons = [x.get("summary") or x.get("code", "?") for x in
                   (r.get("physicalDisk") or {}).get("risk", {}).get("reasons", [])
                   or health.get("reasons", [])]
        where = f" on {r['parentName']}" if r.get("parentName") else ""
        bad.append(f"{r['type']} {r['name']}{where}: {r.get('status')}"
                   f" ({'; '.join(reasons) or 'no reason given'})")
    section(f"Needs attention ({len(resources)} resources checked)", bad, "None")

    full = []
    for r in resources:
        pct = ((r.get("metrics") or {}).get("disk") or {}).get("percent")
        if r["type"] in ("storage", "agent", "pbs") and pct and pct >= STORAGE_WARN:
            full.append(f"{r['type']} {r['name']}: {pct:.0f}% used")
    section(f"Storage at or over {STORAGE_WARN}%", full, "None")

    # Newest first, so stop paging once a whole page is older than the window.
    recent, page = [], 1
    while True:
        body = get(f"/api/recovery/points?limit=100&page={page}")
        fresh = [p for p in body["data"]
                 if p.get("completedAt") and now - parse(p["completedAt"]) < BACKUP_WINDOW]
        recent += fresh
        if not fresh or page >= body["meta"]["totalPages"]:
            break
        page += 1
    good = sorted({(p.get("subjectRef") or {}).get("name") or "unnamed"
                   for p in recent if p.get("outcome") == "success"})
    failed = [f"{(p.get('subjectRef') or {}).get('name') or 'unnamed'}: {p.get('outcome')}"
              f" {(p.get('details') or {}).get('error') or ''}".rstrip()
              for p in recent if p.get("outcome") != "success"]
    section("Backup tasks in the last 26 hours that did not succeed", failed, "None")
    print(f"\nSuccessful backups in that time: {', '.join(good) or 'NONE, which is unexpected'}")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # the report must say Pulse failed, not go quiet
        print(f"PULSE CHECK FAILED: {type(exc).__name__}: {exc}")
        failed = True
    else:
        failed = False
    # Its own failures are printed, and don't fail the report.
    opencode_usage.main()
    sys.exit(failed)
