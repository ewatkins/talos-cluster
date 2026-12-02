"""Push Jellyfin's web customizations from Git into Jellyfin.

Run by the jellyfin-customizations-sync Job. Everything goes through Jellyfin's
API and takes effect at once (no restart):

- branding.css + marquee.css -> Dashboard > General > Custom CSS (branding config)
- *.html       -> tabs of the Custom Tabs plugin, matched by title

Only the fields listed here are written; everything else in those configs
(login disclaimer, splash screen, any other tab) is left exactly as it is.
"""

import json
import os
import sys
import time
import urllib.error
import urllib.request

URL = os.environ["JELLYFIN_URL"].rstrip("/")
AUTH = {"Authorization": 'MediaBrowser Token="%s"' % os.environ["JELLYFIN_API_KEY"]}
SRC = os.environ.get("SRC_DIR", "/src")
CUSTOM_CSS = ("branding.css", "marquee.css")  # concatenated in this order
TABS = {"Movies": "movies.html", "Shows": "shows.html", "Guide": "guide.html"}  # tab title -> file


def read(name):
    with open(os.path.join(SRC, name), encoding="utf-8") as f:
        return f.read()


def call(path, body=None):
    headers = dict(AUTH)
    if body is not None:
        headers["Content-Type"] = "application/json"
        body = json.dumps(body).encode()
    req = urllib.request.Request(URL + path, data=body, headers=headers, method="POST" if body is not None else "GET")
    with urllib.request.urlopen(req, timeout=30) as resp:
        data = resp.read()
        return json.loads(data) if data else None


def wait_for_jellyfin():
    # Flux can apply this while Jellyfin is still starting up; give it ~10 min.
    for _ in range(60):
        try:
            return call("/Plugins")
        except urllib.error.HTTPError as e:
            if e.code in (401, 403):
                sys.exit("Jellyfin rejected the API key (HTTP %d)" % e.code)
            err = "HTTP %d" % e.code
        except (urllib.error.URLError, OSError) as e:
            err = str(e)
        print("waiting for Jellyfin (%s)" % err, flush=True)
        time.sleep(10)
    sys.exit("Jellyfin did not come up")


def sync(label, path, apply):
    """GET config, let apply() edit it (returns changed names), POST, verify."""
    cfg = call(path)
    changed = apply(cfg)
    if not changed:
        print("%s: already up to date" % label)
        return
    call(path, cfg)
    if apply(call(path)):
        sys.exit("%s: %s did not take, Jellyfin still has the old content" % (label, ", ".join(changed)))
    print("%s: updated %s" % (label, ", ".join(changed)))


def apply_branding(cfg):
    css = "\n".join(read(name) for name in CUSTOM_CSS)
    if cfg.get("CustomCss") == css:
        return []
    cfg["CustomCss"] = css
    return ["Custom CSS"]


def apply_tabs(cfg):
    changed = []
    for title, name in TABS.items():
        tab = next((t for t in cfg.get("Tabs", []) if t.get("Title") == title), None)
        if tab is None:
            sys.exit('Custom Tabs: no "%s" tab in the plugin config' % title)
        html = read(name)
        if tab.get("ContentHtml") != html:
            tab["ContentHtml"] = html
            changed.append(title)
    return changed


plugins = wait_for_jellyfin()
sync("Branding", "/System/Configuration/branding", apply_branding)
plugin = next((p for p in plugins if p.get("Name") == "Custom Tabs"), None)
if not plugin:
    sys.exit("Custom Tabs plugin is not installed")
sync("Custom Tabs", "/Plugins/%s/Configuration" % plugin["Id"], apply_tabs)
