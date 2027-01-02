#!/usr/bin/env python3
"""Print how much of the OpenCode Go plan Pulse uses. Only sends GET requests.

Part of the daily homelab report (pulse_report.py runs it) and runnable on
demand. The key can read usage and list models, but cannot call models. It only
works from the addresses on its IP allowlist in the OpenCode Console.
"""
import csv
import io
import json
import os
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone

KEY_FILE = os.environ.get("OPENCODE_KEY_FILE", "/secrets/opencode/key")
ACCOUNT = os.environ.get("OPENCODE_PULSE_ACCOUNT", "Pulse")
LIMITS_URL = "https://opencode.ai/inference/go/v1/usage"
EXPORT_URL = "https://opencode.ai/console/api/v2/usage/export?range=30d"
WARN = 80
TOKENS = ("input_tokens", "output_tokens", "cache_read_tokens",
          "cache_write_5m_tokens", "cache_write_1h_tokens")


def get(url):
    with open(KEY_FILE, encoding="utf-8") as f:
        key = f.read().strip()
    req = urllib.request.Request(url, headers={
        "Authorization": f"Bearer {key}", "User-Agent": "hermes-usage-report"})
    with urllib.request.urlopen(req, timeout=20) as resp:
        return resp.read().decode("utf-8")


def total(rows):
    requests = sum(int(r["requests"]) for r in rows)
    tokens = sum(int(r[t] or 0) for r in rows for t in TOKENS)
    cost = sum(int(r["cost_micro_cents"]) for r in rows) / 100_000_000
    # Not a dollar sign before the brace: Flux would substitute it as a variable.
    return f"{requests:,} requests, {tokens:,} tokens, {cost:.3f} USD"


def is_pulse(row):
    return (row["user_type"] == "service_account"
            and row["user_name"].strip().lower() == ACCOUNT.lower())


def limits():
    usage = json.loads(get(LIMITS_URL))["usage"]
    for name, label in (("rolling", "5-hour"), ("weekly", "Weekly"), ("monthly", "Monthly")):
        m = usage[name]
        resets = datetime.fromisoformat(m["resetsAt"].replace("Z", "+00:00"))
        flag = ""
        if m["status"] != "ok":
            flag = " LIMIT REACHED, so Pulse's AI checks fail until it resets"
        elif m["percent"] >= WARN:
            flag = " WARNING: nearly used up"
        print(f"- {label} limit: {m['percent']}% used, resets {resets:%Y-%m-%d %H:%M} UTC{flag}")


def usage(now):
    rows = list(csv.DictReader(io.StringIO(get(EXPORT_URL))))
    pulse = [r for r in rows if is_pulse(r)]
    yesterday = f"{now - timedelta(days=1):%Y-%m-%d}"
    print(f"- Pulse yesterday (UTC): {total([r for r in pulse if r['day'] == yesterday])}")
    print(f"- Pulse today so far: {total([r for r in pulse if r['day'] == f'{now:%Y-%m-%d}'])}")
    print(f"- Pulse last 30 days: {total(pulse)}"
          f" (models: {', '.join(sorted({r['model'] for r in pulse})) or 'none'})")
    print(f"- Everything else last 30 days: {total([r for r in rows if not is_pulse(r)])}")


def main():
    print("\n## OpenCode Go usage")
    ok = True
    for name, part in (("plan limits", limits),
                       ("Pulse usage", lambda: usage(datetime.now(timezone.utc)))):
        try:
            part()
        except urllib.error.HTTPError as exc:
            hint = (": OpenCode refused the key. Check its IP allowlist (the public IP may"
                    " have changed), expiry and permissions") if exc.code in (401, 403) else ""
            print(f"- OPENCODE CHECK FAILED ({name}): HTTP {exc.code}{hint}")
            ok = False
        except Exception as exc:  # never hide the rest of the report
            print(f"- OPENCODE CHECK FAILED ({name}): {type(exc).__name__}: {exc}")
            ok = False
    return ok


if __name__ == "__main__":
    raise SystemExit(0 if main() else 1)
