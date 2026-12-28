#!/usr/bin/env python3
"""Write a PR comment and an email saying when tuppr will start an upgrade.

Usage: tuppr-schedule.py OLD_DIR NEW_DIR MERGED_AT PR_URL OUT_DIR

OLD_DIR and NEW_DIR hold the tuppr upgrade manifests before and after the
merge. Writes comment.md, subject.txt and email.html to OUT_DIR, or nothing
when no Talos or Kubernetes version changed.
"""

import re
import sys
from html import escape
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import yaml
from croniter import croniter

SPECS = {
    "talosupgrade.yaml": ("Talos", "talos"),
    "kubernetesupgrade.yaml": ("Kubernetes", "kubernetes"),
}
# PNG, because many email clients don't show SVG.
ICON = "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/{}.png"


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


def find_upgrades(old_dir, new_dir, now):
    upgrades = []
    for name, (label, key) in SPECS.items():
        new = load(new_dir, name)
        before, after = version(load(old_dir, name), key), version(new, key)
        if not after or before == after:
            continue
        upgrade = {"label": label, "icon": ICON.format(key), "before": before, "after": after}
        windows = (new["spec"].get("maintenance") or {}).get("windows") or []
        if not windows:
            upgrade |= {"at": None, "starts": "As soon as Flux applies it", "window": None}
        else:
            start, end, is_open = next_window(windows, now)
            at = f"{start:%A, %B} {start.day} at {start:%H:%M %Z}"
            upgrade |= {
                "at": None if is_open else at,
                "starts": "As soon as Flux applies it (the window is open now)" if is_open else at,
                "window": f"{start:%H:%M}–{end:%H:%M %Z}",
            }
        upgrades.append(upgrade)
    return upgrades


def comment(upgrades):
    sections = []
    for u in upgrades:
        starts = f"`{u['at']}`" if u["at"] else u["starts"]
        window = f"`{u['window']}`" if u["window"] else "None set"
        sections.append(
            f'## <img src="{u["icon"]}" alt="" height="24" align="top"> '
            f"{u['label']} upgrade scheduled\n\n"
            "| | |\n| --- | --- |\n"
            f"| 📦 **Version** | `{u['before']}` → `{u['after']}` |\n"
            f"| 🚀 **Starts** | {starts} |\n"
            f"| 🕓 **Window** | {window} |\n"
        )
    return "\n".join(sections)


def subject(upgrades):
    return "; ".join(
        f"{u['label']} {u['after']} upgrade: {u['at'] or 'as soon as Flux applies it'}"
        for u in upgrades
    )


def email(upgrades, pr_url):
    cell = "padding:6px 16px 6px 0;font-size:14px;vertical-align:top"
    mono = f"{cell};font-family:ui-monospace,Menlo,Consolas,monospace"
    parts = []
    for u in upgrades:
        rows = [
            ("📦", "Version", f"{u['before']} → {u['after']}"),
            ("🚀", "Starts", u["starts"]),
            ("🕓", "Window", u["window"] or "None set"),
        ]
        parts.append(
            f'<h2 style="font-size:20px;margin:0 0 12px"><img src="{u["icon"]}" alt="" height="24" '
            f'style="vertical-align:middle;margin-right:8px">{u["label"]} upgrade scheduled</h2>'
            '<table role="presentation" style="border-collapse:collapse;margin:0 0 24px">'
            + "".join(
                f'<tr><td style="{cell}">{icon} <b>{name}</b></td>'
                f'<td style="{mono}">{escape(value)}</td></tr>'
                for icon, name, value in rows
            )
            + "</table>"
        )
    return (
        '<div style="font-family:-apple-system,Segoe UI,Helvetica,Arial,sans-serif">'
        + "".join(parts)
        + f'<p style="font-size:14px"><a href="{escape(pr_url)}">View the pull request</a></p></div>\n'
    )


def main(old_dir, new_dir, merged_at, pr_url, out_dir):
    now = datetime.fromisoformat(merged_at.replace("Z", "+00:00"))
    upgrades = find_upgrades(old_dir, new_dir, now)
    if upgrades:
        out = Path(out_dir)
        (out / "comment.md").write_text(comment(upgrades))
        (out / "subject.txt").write_text(subject(upgrades))
        (out / "email.html").write_text(email(upgrades, pr_url))


if __name__ == "__main__":
    main(*sys.argv[1:])
