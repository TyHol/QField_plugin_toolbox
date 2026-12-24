# Plugin Toolbox — QField Plugin
**!!Plugins can read and change your projects. Share and install only plugins from people you trust!!**

Share your installed QField plugins with people nearby, install plugins from a zip even without signal or from a link or QR code, check installed plugins for updates, browse and install QField plugins published on GitHub, and switch plugins on or off, open their settings or uninstall them.
Based on familiar layout of the the native plugin manager.
Tested with QField 4.4.1 on Android.

## Installation

Scan this QR code in QField: **Settings → Plugins → Install plugin from URL → tap the QR icon**. Or type the link below.

<img src="install_qr.png" width="200" alt="Install QR code">

```
https://github.com/TyHol/QField_plugin_toolbox/releases/latest/download/QField_plugin_toolbox.zip
```

Then switch **Plugin Toolbox** on in the plugin list. Plugin Toolbox has no button on the map: open it from **Settings → Plugins** with the settings icon (sliders) next to **Plugin Toolbox**. It opens on top of QField's plugin page and looks like it.

## How it finds updates and plugins

- **Updates**: a plugin whose `metadata.txt` has `homepage=https://github.com/<owner>/<repo>` is compared with that repository's latest GitHub release. Plugins from QField's own list use QField's update information.
- **GitHub plugins**: repositories with the topic `qfield-plugin` and a release with the plugin's zip attached are listed. The list is rebuilt daily.

## Features

The **Local Plugins** tab lists the installed plugins as QField's plugin page does: icon, name, author, and **Uninstall version …**. Next to the author is a link to the plugin's homepage (**GitHub page** for plugins on GitHub), if its `metadata.txt` gives one. Each row has:

- **Settings icon** (sliders): opens the plugin's own settings. It only shows for plugins that have settings and are switched on.
- **Update icon** (circular arrows): shows after **Check for updates** when a newer version exists. The line under the author says which version, e.g. *Update available: 0.6.0*. Tap the icon to install it.
- **Share icon**, with a menu:
  - **Send zip…** zips the plugin and opens the share sheet: **Quick Share** (works without signal), Bluetooth, WhatsApp, email… The zip is named after the plugin's folder, so installing it on the other phone gives the same plugin (a later copy replaces the earlier one).
  - **QR code of the download link…** shows the plugin's download link as a QR code. Someone with signal scans it in QField: **Settings → Plugins → Install plugin from URL → QR icon**. For plugins on GitHub the link is the zip of the latest release (it is looked up when you open it with signal, or comes from the last update check). Otherwise type or paste the link; **Check link** tests it, and a checked or typed link is remembered.
- **Switch**: turns the plugin on or off, as in QField's plugin list. QField may ask whether to allow a plugin the first time it is switched on.
- **Uninstall version …** deletes the plugin from the phone, after asking. Its settings stay in QField, so they come back if it is installed again.

At the bottom:

- **Check for updates** (needs signal):
  - Plugins from QField's own plugin list: uses QField's update information, and the update comes from that list.
  - Plugins whose homepage (in their `metadata.txt`) is a GitHub repository: compares the installed version with the repository's latest release, e.g. *Update available: 0.5.2*, *Up to date*, or *Newer than the latest release (0.8.0)* for a beta. The update installs the release's zip.
  - Other plugins can't be checked.
  - The results are kept, so they are still shown later without signal.
- **Install plugin from URL** (needs signal), as on QField's plugin page: type or paste the link of a plugin's zip, or tap the QR icon in the box and scan the plugin's QR code. A scanned link is installed straight away.
- The arrow next to it opens a menu, as on QField's plugin page:
  - **Install plugin from ZIP** picks a plugin zip anywhere on the phone and installs it. It **works without signal**. QField's own *Install plugin from ZIP* is only enabled once QField has loaded its online plugin list, so it is greyed out without signal. Quick Share saves received files in **Download › Quick Share**. If the phone renamed a second copy (`name (1).zip`), the copy is installed under the plugin's real name. QField may ask whether to allow the new plugin.
  - **Clear remembered permissions** makes QField forget the *Allow* or *Deny* answers (given with *Remember my choice*) for the plugins that are switched off. QField asks again when one of them is switched on.

## GitHub Plugins tab

The second tab lists QField plugins published on GitHub that aren't in QField's own plugin list. It is laid out like QField's *Available Plugins* tab: icon, name, author, a link to the plugin's GitHub page, its description and version. Search it with the box at the top.

- **Download icon**: installs the plugin from the zip of its latest release. QField may ask whether to allow it.
- **Update icon**: an older version is installed. The line under the description says which version is available.
- *Installed, version …*: it is installed already.
- **QR icon**: shows the link of the plugin's zip as a QR code, so another phone with signal can scan it in QField (**Settings → Plugins → Install plugin from URL → QR icon**) and install the plugin without this one.
- The list needs signal the first time. The last one fetched is kept, so it is still shown without signal. It is fetched again when the tab is opened more than half an hour later, or with **Refresh** under the list.

A plugin is listed when its GitHub repository has the topic `qfield-plugin` and its latest release has a zip QField can install (`main.qml` at the top of the zip, or in one folder). Plugins in QField's own list are left out: install those from QField's *Available Plugins* tab, as QField refuses them from other links. The name, icon, description and version shown come from the `metadata.txt` in the release's zip.

The list is built once a day on GitHub, by `.github/workflows/github-plugins.yml` running `tools/build_github_plugins.py`, and published on this repository's [`plugin-index`](https://github.com/TyHol/QField_plugin_toolbox/tree/plugin-index) branch. So the phone downloads one small file rather than asking GitHub about every plugin, and a new release shows up within a day.

**Plugin authors**: to be listed, add the topic `qfield-plugin` to your repository (the cog next to *About* on its GitHub page) and publish a release with your plugin's zip attached. The `skipped` part of the [list](https://github.com/TyHol/QField_plugin_toolbox/blob/plugin-index/github_plugins.json) says why a repository with the topic isn't listed.

## Sending a plugin to someone without signal

1. On your phone: Plugin Toolbox → the plugin's share icon → **Send zip…** → **Quick Share** → their phone.
2. On their phone: accept the file. If they have Plugin Toolbox: the arrow next to **Install plugin from URL** → **Install plugin from ZIP** → Download → Quick Share → the zip. With signal, the same in QField's own **Settings → Plugins** works too.

Send Plugin Toolbox itself the same way, so they can install the next plugins without signal.

## Known limitations

- Plugin Toolbox can't replace itself from a zip while it runs. Install a new copy with QField's own *Install plugin from ZIP*, or update it with **Check for updates**. During an update it switches off while it is replaced; if it doesn't come back, switch it on in QField's plugin list.
- QField may refuse a zip of a plugin that is in its own plugin list. It wants those installed from the list.
- Update checks only see GitHub releases (not development builds), and GitHub allows about 60 checks an hour without signing in.
- The GitHub Plugins list is up to a day old, and nobody reviews the plugins in it.
- This uses parts of QField that aren't an official plugin API (`pluginManager`, `sendCompressedFolderTo`), so a QField update could change them.
- **Plugins can read and change your projects. Share and install only plugins from people you trust.**

## License

GPLv3

## Author

Tony Holmes — [github.com/TyHol](https://github.com/TyHol)
