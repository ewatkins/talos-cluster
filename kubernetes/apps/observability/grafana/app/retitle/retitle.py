#!/usr/bin/env python3
"""Give provisioned dashboards the titles and folders in layout.json.

    retitle.py SRC DST          mirror SRC into DST (the sidecar's files)
    retitle.py --move SRC DST   same, then delete SRC's files (the downloads)

Each SRC/<dir>/<name>.json lands in DST/<folder>/<name>.json, where <dir> is
the top-level folder (a grafana_folder annotation, or a download provider's
directory) and layout.json may override the folder, nested with "/", and the
title, and fix queries with "replace": [old, new] string pairs applied in
order to every string in the dashboard (expressions, variable queries). Upstream titles can't be changed at the source: grafana.com and mixin
dashboards are downloaded as-is, and kube-prometheus-stack and Cilium ship
theirs inside their charts.

A file is only rewritten when its content changes, so Grafana never sees a
title flip back, and files no longer produced are removed from DST.
"""

import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(HERE, "layout.json")) as fh:
    LAYOUT = {
        old: new if isinstance(new, dict) else {"title": new}
        for old, new in json.load(fh).items()
    }


def place(raw, folder):
    """Return (folder, content) for a dashboard file."""
    try:
        dashboard = json.loads(raw)
    except ValueError:
        return folder, raw
    entry = LAYOUT.get(dashboard.get("title")) if isinstance(dashboard, dict) else None
    if not entry:
        return folder, raw
    fixed = replace(dashboard, entry.get("replace", []))
    fixed["title"] = entry.get("title", dashboard["title"])
    if fixed != dashboard:
        raw = json.dumps(fixed, indent=2).encode()
    return entry.get("folder", folder), raw


def replace(value, pairs):
    """Copy of value with every string run through the replace pairs."""
    if isinstance(value, dict):
        return {k: replace(v, pairs) for k, v in value.items()}
    if isinstance(value, list):
        return [replace(v, pairs) for v in value]
    if isinstance(value, str):
        for old, new in pairs:
            value = value.replace(old, new)
    return value


def main(src, dst, move):
    src, dst = os.path.abspath(src), os.path.abspath(dst)
    kept = set()
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if os.path.join(root, d) != dst]
        for name in files:
            if not name.endswith(".json"):
                continue
            path = os.path.join(root, name)
            with open(path, "rb") as fh:
                folder, raw = place(fh.read(), os.path.relpath(root, src))
            out = os.path.normpath(os.path.join(dst, folder, name))
            kept.add(out)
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
    for root, _, files in os.walk(dst):
        for name in files:
            path = os.path.join(root, name)
            if path not in kept:
                os.remove(path)
    if move:
        # Keep the directories: they are the download providers' paths, and an
        # empty one lets each provider drop dashboards it provisioned before,
        # where a missing one only logs errors.
        for root, _, files in os.walk(src):
            for name in files:
                os.remove(os.path.join(root, name))


if __name__ == "__main__":
    args = sys.argv[1:]
    move = args[:1] == ["--move"]
    main(*args[move:], move)
