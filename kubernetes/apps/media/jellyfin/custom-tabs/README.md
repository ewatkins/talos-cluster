# Jellyfin Custom Tabs

The **Guide** tab on Jellyfin's home page is not part of Jellyfin itself. It is
one tab of the [Custom Tabs](https://github.com/IAmParadox27/jellyfin-plugin-custom-tabs)
plugin: a self-contained block of HTML, CSS and JavaScript that builds a TV-style
programme guide from Jellyfin's Live TV API.

Jellyfin stores this in the plugin's config
(`/var/lib/jellyfin/plugins/configurations/Jellyfin.Plugin.CustomTabs.xml`), not
in Git, and nothing here deploys it. [`guide.html`](guide.html) is a copy kept so
the guide can be reviewed, diffed and restored if that config is lost.

## Layouts

- **TV** (`html.layout-tv`, e.g. the LG webOS app): viewport-scaled sizes, 2 hours
  across, remote navigation (Up/Down channel, Left/Right time, OK to watch or open
  details, Channel +/- to jump between sections).
- **Desktop** (wider than 768px, not TV): fixed pixel sizes and a 2½–4 hour window,
  so a monitor shows roughly twice as many channels.
- **Phone** (768px and narrower): compact sizes, 90 minutes across.

Only the channel grid scrolls; the guide keeps the page itself pinned to the top
so the preview never slides under the header.

## Applying changes

Plugin config is read at startup, so editing the file on disk needs a Jellyfin
restart. To apply a change live instead, either:

- paste the contents of `guide.html` into the Guide tab under
  Dashboard → Plugins → Custom Tabs and save, or
- `GET /Plugins/{id}/Configuration` with an admin API key, replace
  `Tabs[2].ContentHtml` (the Guide is the third tab), and `POST` it back.

Browsers and the TV app pick up the change on their next page reload.
