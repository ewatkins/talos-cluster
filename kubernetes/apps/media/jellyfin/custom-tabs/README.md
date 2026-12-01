# Jellyfin Custom Tabs

The **Guide** tab on Jellyfin's home page is not part of Jellyfin itself. It is
one tab of the [Custom Tabs](https://github.com/IAmParadox27/jellyfin-plugin-custom-tabs)
plugin: a self-contained block of HTML, CSS and JavaScript that builds a TV-style
programme guide from Jellyfin's Live TV API.

Jellyfin stores this in the plugin's config
(`/var/lib/jellyfin/plugins/configurations/Jellyfin.Plugin.CustomTabs.xml`).
[`guide.html`](guide.html) is the source of truth: Flux syncs it into Jellyfin
(see below), so edit it here rather than in the dashboard, where changes would
be overwritten the next time this file changes.

## Layouts

- **TV** (`html.layout-tv`, e.g. the LG webOS app): viewport-scaled sizes, 2 hours
  across, remote navigation (Up/Down channel, Left/Right time, OK to watch or open
  details, Channel +/- to jump between sections).
- **Desktop** (wider than 768px, not TV): fixed pixel sizes and a 2½–4 hour window,
  so a monitor shows roughly twice as many channels.
- **Phone** (768px and narrower): compact sizes, 90 minutes across.

Only the channel grid scrolls; the guide keeps the page itself pinned to the top
so the preview never slides under the header.

## How changes reach Jellyfin

The `jellyfin-custom-tabs` Flux Kustomization deploys this directory:

- `configMapGenerator` packs `guide.html` and [`sync.py`](sync.py) into a
  ConfigMap whose name includes a hash of their contents.
- The `jellyfin-custom-tabs-sync` Job mounts that ConfigMap. When either file
  changes, the ConfigMap name and so the Job spec change; the Job carries
  `kustomize.toolkit.fluxcd.io/force: enabled`, so Flux recreates it and it runs
  again. Otherwise it is left alone and does not re-run.
- `sync.py` updates the plugin config through Jellyfin's API (no restart),
  touching only the tabs it manages (matched by title), and confirms the change
  took. If the content already matches it does nothing.
- The API key comes from the `jellyfin-api-secret` Bitwarden item via the
  ExternalSecret of the same name.

Browsers and the TV app pick up the change on their next page reload.

To re-run the sync without changing the file:
`kubectl -n media delete job jellyfin-custom-tabs-sync` then
`flux reconcile kustomization jellyfin-custom-tabs`.

To manage another tab (Movies, Shows), add its HTML file to the
`configMapGenerator` and to `TABS` in `sync.py`.
