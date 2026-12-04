#!/usr/bin/env python3
"""Give provisioned dashboards the titles in titles.json.

    retitle.py SRC          rename in place (the downloaded dashboards)
    retitle.py SRC DST      mirror SRC into DST, renamed (the sidecar's files)

Upstream titles can't be changed at the source: grafana.com and mixin
dashboards are downloaded as-is, and kube-prometheus-stack and Cilium ship
theirs inside their charts. In mirror mode a file is only rewritten when its
content changes, so Grafana never sees a title flip back, and files gone from
SRC are removed from DST.
"""

import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, "titles.json")) as fh:
    TITLES = json.load(fh)


def retitle(raw):
    try:
        dashboard = json.loads(raw)
    except ValueError:
        return raw
    title = dashboard.get("title") if isinstance(dashboard, dict) else None
    if title not in TITLES:
        return raw
    dashboard["title"] = TITLES[title]
    return json.dumps(dashboard, indent=2).encode()


def main(src, dst):
    src, dst = os.path.abspath(src), os.path.abspath(dst)
    kept = set()
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if os.path.join(root, d) != dst]
        for name in files:
            if not name.endswith(".json"):
                continue
            path = os.path.join(root, name)
            out = os.path.join(dst, os.path.relpath(path, src))
            kept.add(out)
            with open(path, "rb") as fh:
                raw = retitle(fh.read())
            if os.path.exists(out):
                with open(out, "rb") as fh:
                    if fh.read() == raw:
                        continue
            os.makedirs(os.path.dirname(out), exist_ok=True)
            # Write beside the target and rename, so Grafana never reads half a
            # file; the .tmp suffix keeps it out of Grafana's *.json scan.
            with open(out + ".tmp", "wb") as fh:
                fh.write(raw)
            os.replace(out + ".tmp", out)
    if dst != src:
        for root, _, files in os.walk(dst):
            for name in files:
                path = os.path.join(root, name)
                if path not in kept:
                    os.remove(path)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else sys.argv[1])
