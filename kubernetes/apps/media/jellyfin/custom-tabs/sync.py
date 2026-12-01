"""Push the Custom Tabs plugin's tab HTML from Git into Jellyfin.

Run by the jellyfin-custom-tabs-sync Job. Updates the plugin config through
Jellyfin's API, which takes effect at once (no restart). Only the tabs listed
in TABS are touched; any other tab is left exactly as it is.
"""

import json
import os
import sys
import time
import urllib.error
import urllib.request

URL = os.environ["JELLYFIN_URL"].rstrip("/")
AUTH = {"Authorization": 'MediaBrowser Token="%s"' % os.environ["JELLYFIN_API_KEY"]}
TABS = {"Guide": "/tabs/guide.html"}  # tab title -> file


def call(path, body=None):
    headers = dict(AUTH)
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(URL + path, data=body, headers=headers, method="POST" if body is not None else "GET")
    with urllib.request.urlopen(req, timeout=30) as resp:
        return resp.read()


def wait_for_jellyfin():
    # Flux can apply this while Jellyfin is still starting up; give it ~10 min.
    for attempt in range(60):
        try:
            return json.loads(call("/Plugins"))
        except urllib.error.HTTPError as e:
            if e.code in (401, 403):
                sys.exit("Jellyfin rejected the API key (HTTP %d)" % e.code)
            err = "HTTP %d" % e.code
        except (urllib.error.URLError, OSError) as e:
            err = str(e)
        print("waiting for Jellyfin (%s)" % err, flush=True)
        time.sleep(10)
    sys.exit("Jellyfin did not come up")


plugins = wait_for_jellyfin()
plugin = next((p for p in plugins if p.get("Name") == "Custom Tabs"), None)
if not plugin:
    sys.exit("Custom Tabs plugin is not installed")
cfg_path = "/Plugins/%s/Configuration" % plugin["Id"]
cfg = json.loads(call(cfg_path))

changed = []
for title, path in TABS.items():
    tab = next((t for t in cfg.get("Tabs", []) if t.get("Title") == title), None)
    if tab is None:
        sys.exit('no "%s" tab in the Custom Tabs config' % title)
    with open(path, encoding="utf-8") as f:
        html = f.read()
    if tab.get("ContentHtml") != html:
        tab["ContentHtml"] = html
        changed.append(title)

if not changed:
    print("already up to date: " + ", ".join(TABS))
    sys.exit(0)

call(cfg_path, json.dumps(cfg).encode())
after = json.loads(call(cfg_path))
for title, path in TABS.items():
    tab = next(t for t in after["Tabs"] if t.get("Title") == title)
    with open(path, encoding="utf-8") as f:
        if tab.get("ContentHtml") != f.read():
            sys.exit('"%s" did not take: Jellyfin still has the old content' % title)
print("updated: " + ", ".join(changed))
