#!/usr/bin/env python3
"""Write a PR comment and an email saying when tuppr will start an upgrade.

Usage: tuppr-schedule.py OLD_DIR NEW_DIR MERGED_AT PR_URL OUT_DIR

OLD_DIR and NEW_DIR hold the tuppr upgrade manifests before and after the
merge. Writes comment.md, subject.txt, email.html and email.txt to OUT_DIR, or
nothing when no Talos or Kubernetes version changed.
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
# Accent and panel background.
COLORS = {"Talos": ("#d9480f", "#fff4ee"), "Kubernetes": ("#326ce5", "#eff4fe")}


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


def clock(moment):
    return f"{moment:%I:%M %p}".lstrip("0")


def ordinal(day):
    suffix = "th" if 11 <= day <= 13 else {1: "st", 2: "nd", 3: "rd"}.get(day % 10, "th")
    return f"{day}{suffix}"


def time_range(start, end):
    """Format a window, giving AM or PM once when both ends share it."""
    first = clock(start)
    if f"{start:%p}" == f"{end:%p}":
        first = first.split()[0]
    return f"{first}–{clock(end)} {end:%Z}"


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
            upgrade |= {"short": "As soon as Flux applies it"}
            upgrade |= {"headline": "As soon as Flux applies it", "detail": "No maintenance window is set"}
        else:
            start, end, is_open = next_window(windows, now)
            at = f"{start:%A, %B} {start.day} at {clock(start)} {start:%Z}"
            upgrade |= {
                "at": None if is_open else at,
                "starts": "As soon as Flux applies it (the window is open now)" if is_open else at,
                "short": "As soon as Flux applies it"
                if is_open
                else f"{start:%A, %B} {ordinal(start.day)} @ {clock(start)}",
                "window": time_range(start, end),
                "headline": "As soon as Flux applies it" if is_open else f"{start:%A, %B} {start.day}",
                "detail": "The window is open now" if is_open else f"{clock(start)} {start:%Z}",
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
            f"{u['label']} Upgrade Scheduled\n\n"
            "| | |\n| --- | --- |\n"
            f"| 📦 **Version** | `{u['before']}` → `{u['after']}` |\n"
            f"| 🚀 **Starts** | {starts} |\n"
            f"| 🕓 **Window** | {window} |\n"
        )
    return "\n".join(sections)


def subject(upgrades):
    return "[Upgrade] " + "; ".join(f"{u['label']} {u['after']}: {u['short']}" for u in upgrades)


def email(upgrades, pr_url):
    """Build the HTML body. Tables and inline styles, as email clients need."""
    label = "font-size:12px;line-height:16px;color:#6b7280"
    value = "font-size:15px;line-height:22px;font-weight:600;color:#111827"
    # Common fallback fonts draw the arrow low, so raise it to the middle of the digits.
    arrow = '<span style="line-height:1;vertical-align:2px">→</span>'
    table = 'table role="presentation" cellpadding="0" cellspacing="0" border="0"'
    cards = []
    for u in upgrades:
        color, tint = COLORS[u["label"]]
        cards.append(
            # overflow:hidden clips the colored strip to the rounded corners.
            '<div style="max-width:640px;margin:0 0 16px;background:#ffffff;border:1px solid #dfe3e8;'
            'border-radius:12px;overflow:hidden">'
            f'<{table} width="100%">'
            f'<tr><td height="6" style="height:6px;font-size:0;line-height:0;background:{color}">&nbsp;</td></tr>'
            '<tr><td style="padding:20px 20px 16px">'
            f'<{table}><tr>'
            f'<td style="padding-right:10px"><img src="{u["icon"]}" alt="" height="28" style="display:block"></td>'
            f'<td style="font-size:17px;font-weight:600;color:#111827">{u["label"]} Upgrade Scheduled</td>'
            "</tr></table></td></tr>"
            '<tr><td style="padding:0 20px">'
            f'<{table} width="100%"><tr><td style="padding:16px 18px;background:{tint};border-radius:8px">'
            f'<div style="font-size:22px;line-height:28px;font-weight:700;color:#111827">{escape(u["headline"])}</div>'
            f'<div style="padding-top:4px;font-size:16px;line-height:22px;font-weight:600;color:{color}">'
            f'{escape(u["detail"])}</div></td></tr></table></td></tr>'
            '<tr><td style="padding:18px 20px">'
            f'<{table} width="100%"><tr>'
            f'<td width="50%" style="vertical-align:top"><div style="{label}">Version</div>'
            f'<div style="{value}">{escape(u["before"])} {arrow} {escape(u["after"])}</div></td>'
            f'<td width="50%" style="vertical-align:top;padding-left:18px"><div style="{label}">Window</div>'
            f'<div style="{value}">{escape(u["window"] or "None set")}</div></td>'
            "</tr></table></td></tr>"
            '<tr><td style="padding:0 20px 20px">'
            f'<a href="{escape(pr_url)}" style="display:block;padding:11px 16px;background:{color};border-radius:8px;'
            'color:#ffffff;font-size:14px;line-height:18px;font-weight:600;text-align:center;text-decoration:none">'
            "View pull request</a></td></tr></table></div>"
        )
    return (
        '<div style="padding:8px 0;font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif">'
        + "".join(cards)
        + "</div>\n"
    )


def email_text(upgrades, pr_url):
    blocks = [
        f"{u['label']} Upgrade Scheduled\n\n"
        f"Version: {u['before']} → {u['after']}\n"
        f"Starts:  {u['starts']}\n"
        f"Window:  {u['window'] or 'None set'}\n"
        for u in upgrades
    ]
    return "\n".join([*blocks, f"Pull request: {pr_url}\n"])


def main(old_dir, new_dir, merged_at, pr_url, out_dir):
    now = datetime.fromisoformat(merged_at.replace("Z", "+00:00"))
    upgrades = find_upgrades(old_dir, new_dir, now)
    if upgrades:
        out = Path(out_dir)
        (out / "comment.md").write_text(comment(upgrades))
        (out / "subject.txt").write_text(subject(upgrades))
        (out / "email.html").write_text(email(upgrades, pr_url))
        (out / "email.txt").write_text(email_text(upgrades, pr_url))


if __name__ == "__main__":
    main(*sys.argv[1:])
