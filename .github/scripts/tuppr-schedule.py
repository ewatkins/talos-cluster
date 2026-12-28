#!/usr/bin/env python3
"""Print a PR comment saying when tuppr will start a merged version bump.

Usage: tuppr-schedule.py OLD_DIR NEW_DIR MERGED_AT

OLD_DIR and NEW_DIR hold the tuppr upgrade manifests before and after the
merge. Prints nothing when no Talos or Kubernetes version changed.
"""

import re
import sys
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import yaml
from croniter import croniter

SPECS = {
    "talosupgrade.yaml": ("Talos", "talos"),
    "kubernetesupgrade.yaml": ("Kubernetes", "kubernetes"),
}
ICONS = {"Talos": "🐧", "Kubernetes": "☸️"}
NOTES = {
    "Talos": "One node at a time. Nodes not started when the window closes wait for the next one",
    "Kubernetes": "Runs to completion, even past the end of the window",
}


def load(directory, name):
    path = Path(directory, name)
    return (yaml.safe_load(path.read_text()) or {}) if path.exists() else {}


def version(doc, key):
    return doc.get("spec", {}).get(key, {}).get("version")


def duration(value):
    """Parse a Go duration such as 30m or 1h30m."""
    parts = re.findall(r"(\d+)([hms])", value)
    if not parts or "".join(n + u for n, u in parts) != value:
        raise ValueError(f"unsupported duration: {value}")
    units = {"h": "hours", "m": "minutes", "s": "seconds"}
    return sum((timedelta(**{units[u]: int(n)}) for n, u in parts), timedelta())


def next_window(windows, now):
    """Return (start, end, already_open) of the open or next window."""
    upcoming = []
    for window in windows:
        local = now.astimezone(ZoneInfo(window.get("timezone") or "UTC"))
        length = duration(window["duration"])
        # get_prev excludes an exact match, so look from just after now.
        last = croniter(window["start"], local + timedelta(seconds=1)).get_prev(datetime)
        if last + length > local:
            return last, last + length, True
        start = croniter(window["start"], local).get_next(datetime)
        upcoming.append((start, start + length, False))
    return min(upcoming, key=lambda w: w[0])


def main(old_dir, new_dir, merged_at):
    now = datetime.fromisoformat(merged_at.replace("Z", "+00:00"))
    sections = []
    for name, (label, key) in SPECS.items():
        new = load(new_dir, name)
        before, after = version(load(old_dir, name), key), version(new, key)
        if not after or before == after:
            continue
        windows = (new["spec"].get("maintenance") or {}).get("windows") or []
        if not windows:
            alert, headline = "WARNING", "Starts as soon as Flux applies it"
            window = "None set"
        else:
            start, end, is_open = next_window(windows, now)
            window = f"{start:%H:%M}–{end:%H:%M %Z}"
            if is_open:
                alert = "WARNING"
                headline = "The window is open now, so it can start as soon as Flux applies it"
            else:
                alert = "IMPORTANT"
                headline = f"Starts {start:%A, %B} {start.day} at {start:%H:%M %Z}"
        sections.append(
            f"## {ICONS[label]} {label} upgrade scheduled\n\n"
            f"> [!{alert}]\n> **{headline}**\n\n"
            "| | |\n| --- | --- |\n"
            f"| 📦 **Version** | `{before}` → `{after}` |\n"
            f"| 🕓 **Window** | {window} |\n"
            f"| 🔄 **Rollout** | {NOTES[label]} |\n"
            "| 🩺 **May be delayed by** | Failing health checks or another running upgrade |"
        )
    if sections:
        print("\n\n".join(sections))


if __name__ == "__main__":
    main(*sys.argv[1:])
