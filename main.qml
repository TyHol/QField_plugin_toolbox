import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.qfield
import org.qgis
import QtCore
import Theme

// Plugin Toolbox — send installed QField plugins to people nearby, install
// plugins from a zip even without signal, and check installed plugins for
// updates.
//
// Sending: QField zips the plugin's folder (sendCompressedFolderTo) and opens
// the share sheet — Quick Share, Bluetooth, WhatsApp, email…; or the plugin's
// download link is shown as a QR code for QField's own "Install plugin from
// URL" scanner (that needs signal on the other phone).
// Installing: QField's "Install plugin from ZIP" is only enabled once QField
// has loaded its online plugin list, so it is greyed out without signal; this
// plugin calls the same installer (pluginManager.installFromFile) directly.
// Updates: plugins from QField's own list use QField's update information;
// plugins whose homepage is a GitHub repository are compared with its latest
// release, whose zip is then installed (pluginManager.installFromUrl).
Item {
    id: plugin

    property var mainWindow: iface.mainWindow()
    readonly property string version: "0.1.0"

    // This plugin's folder name, which is its id in QField's plugin list.
    readonly property string _selfId: {
        var u = String(Qt.resolvedUrl(".")).replace(/\/+$/, "")
        return decodeURIComponent(u.substring(u.lastIndexOf("/") + 1))
    }
    readonly property bool _hasPluginManager: typeof pluginManager !== "undefined" && !!pluginManager

    // Where QField keeps app plugins, as in QField's own ZIP installer.
    function _pluginsDir() {
        return platformUtilities.appDataDirs()[0] + "/plugins/"
    }

    Settings {
        id: toolboxSettings
        category: "PluginToolbox"
        property string links:   "{}"   // { plugin id: download link typed by the user }
        property string updates: "{}"   // { plugin id: { latest, link, error, time } } from GitHub
    }

    Component.onCompleted: iface.addItemToPluginsToolbar(toolboxButton)

    QfToolButton {
        id: toolboxButton
        bgcolor: Theme.darkGray
        iconSource: "icon.svg"
        iconColor: Theme.mainColor
        round: true
        onClicked: plugin.openToolbox()
    }

    function openToolbox() {
        if (!_busy) statusLabel.text = ""
        refreshPlugins()
        toolboxDialog.open()
    }

    function _json(text) {
        try { var o = JSON.parse(text || "{}"); return o && typeof o === "object" ? o : {} } catch (e) { return {} }
    }

    // ── Installed plugins ────────────────────────────────────────────────────
    // QField's plugin model lists the installed plugins and, once fetched, the
    // ones in its online list; only installed, non-bundled ones are shown.
    ListModel { id: pluginsModel }
    // pid, pname, pversion, pauthor, phomepage, picon, pon, premote, pself,
    // pstatus (update line), pupdate (can update here), platest

    Instantiator {
        id: pluginRows
        model: plugin._hasPluginManager ? pluginManager.pluginModel : null
        delegate: QtObject {
            property var uuid:      Uuid
            property var name:      Name
            property var version:   Version
            property var author:    Author
            property var homepage:  Homepage
            property var icon:      Icon
            property var on:        Enabled
            property var local:     InstalledLocally
            property var bundled:   Bundled
            property var remote:    AvailableRemotely
            property var hasUpdate: AvailableUpdate
        }
        onObjectAdded:   rebuildTimer.restart()
        onObjectRemoved: rebuildTimer.restart()
    }
    Timer { id: rebuildTimer; interval: 50; onTriggered: plugin._rebuildList() }

    function refreshPlugins() {
        if (!_hasPluginManager) return
        try { pluginManager.pluginModel.refresh(false) } catch (e) {}
        rebuildTimer.restart()
    }

    function _rebuildList() {
        var infos = _json(toolboxSettings.updates)
        var rows = []
        for (var i = 0; i < pluginRows.count; i++) {
            var o = pluginRows.objectAt(i)
            if (!o || !o.local || o.bundled || !o.uuid) continue
            var row = { pid: String(o.uuid), pname: String(o.name || o.uuid), pversion: String(o.version || ""),
                        pauthor: String(o.author || ""), phomepage: String(o.homepage || ""), picon: String(o.icon || ""),
                        pon: _isOn(String(o.uuid)), pconfig: _isConfigurable(String(o.uuid)),
                        premote: !!o.remote, pself: String(o.uuid) === _selfId }
            var st = _updateState(row, _noConnection[row.pid] || infos[row.pid], !!o.hasUpdate)
            row.pstatus = st.text
            row.pupdate = st.canUpdate
            row.platest = st.latest
            rows.push(row)
        }
        rows.sort(function(a, b) { return a.pname.toLowerCase().localeCompare(b.pname.toLowerCase()) })
        pluginsModel.clear()
        for (var r = 0; r < rows.length; r++) pluginsModel.append(rows[r])
    }

    function _rowIndex(pid) {
        for (var i = 0; i < pluginsModel.count; i++) if (pluginsModel.get(i).pid === pid) return i
        return -1
    }

    // Asked from QField each time: the model's Enabled role is only kept up
    // to date while QField's own plugin page is listening.
    function _isOn(pid) {
        try { return !!pluginManager.isAppPluginEnabled(pid) } catch (e) { return false }
    }
    function _isConfigurable(pid) {
        try { return !!pluginManager.isAppPluginConfigurable(pid) } catch (e) { return false }
    }

    // ── Switching plugins on and off, their settings, uninstalling ──────────
    // Plugin Toolbox doesn't offer these for itself: it would be unloaded
    // while its own code is still running.
    function setPluginOn(pid, on) {
        if (!pid || pid === _selfId || !_hasPluginManager) return
        if (on) pluginManager.enableAppPlugin(pid)    // QField may ask for permission first
        else pluginManager.disableAppPlugin(pid)
        rebuildTimer.restart()
    }

    function openPluginMenu(i, anchor) {
        var p = pluginsModel.get(i)
        pluginMenu.pid = p.pid
        pluginMenu.pname = p.pname
        pluginMenu.pversion = p.pversion
        pluginMenu.pconfig = p.pconfig && p.pon
        pluginMenu.popup(anchor, 0, anchor.height)
    }

    function openPluginSettings(pid) {
        if (!pid || pid === _selfId) return
        // Later: the menu closes first, then the plugin opens its settings page.
        Qt.callLater(function() { pluginManager.configureAppPlugin(pid) })
    }

    function askUninstall(pid, name, version) {
        if (!pid || pid === _selfId) return
        uninstallDialog.pid = pid
        uninstallDialog.pname = name + (version ? " " + version : "")
        uninstallDialog.open()
    }

    function uninstallPlugin(pid) {
        if (!pid || pid === _selfId || !_hasPluginManager) return
        var i = _rowIndex(pid)
        var name = i >= 0 ? pluginsModel.get(i).pname : pid
        try {
            pluginManager.uninstall(pid)
        } catch (e) {
            statusLabel.text = qsTr("Could not uninstall %1: %2").arg(name).arg(e)
            return
        }
        var infos = _json(toolboxSettings.updates)
        delete infos[pid]
        toolboxSettings.updates = JSON.stringify(infos)
        var transient = _noConnection
        delete transient[pid]
        _noConnection = transient
        statusLabel.text = qsTr("Uninstalled %1.").arg(name)
        refreshPlugins()
    }

    Connections {
        target: plugin._hasPluginManager ? pluginManager : null
        ignoreUnknownSignals: true
        // Keep QField's plugin list in step too, as its own plugin page does.
        function onAppPluginEnabled(uuid)  { plugin._syncEnabled(uuid, true) }
        function onAppPluginDisabled(uuid) { plugin._syncEnabled(uuid, false) }
    }
    function _syncEnabled(uuid, on) {
        try { pluginManager.pluginModel.updatePluginEnabledStateByUuid(uuid, on, on && pluginManager.isAppPluginConfigurable(uuid)) } catch (e) {}
        rebuildTimer.restart()
    }

    function _iconUrl(p) {
        p = String(p || "")
        if (!p) return ""
        if (/^(file|qrc|https?):/i.test(p)) return p
        if (p.charAt(0) === ":") return "qrc" + p
        if (/^[A-Za-z]:/.test(p)) return "file:///" + p
        return "file://" + p
    }

    // ── Versions ─────────────────────────────────────────────────────────────
    // "v0.5.2" → { nums: [0,5,2], pre: "" }; "0.9.0-beta1" → pre "beta1".
    function _parseVersion(v) {
        var m = String(v || "").trim().replace(/^[^0-9]*/, "").match(/^(\d+(?:\.\d+)*)(.*)$/)
        return m ? { nums: m[1].split(".").map(Number), pre: m[2].replace(/^[-.+_ ]+/, "") } : null
    }
    // -1: a older than b, 0: same, 1: a newer, null: can't tell
    function _compareVersions(a, b) {
        var x = _parseVersion(a), y = _parseVersion(b)
        if (!x || !y) return null
        for (var i = 0; i < Math.max(x.nums.length, y.nums.length); i++) {
            var d = (x.nums[i] || 0) - (y.nums[i] || 0)
            if (d !== 0) return d < 0 ? -1 : 1
        }
        if (x.pre === y.pre) return 0
        if (!x.pre) return 1    // 0.9.0 is newer than 0.9.0-beta1
        if (!y.pre) return -1
        return x.pre < y.pre ? -1 : 1
    }
    function _cleanVersion(v) { return String(v || "").trim().replace(/^[vV](?=\d)/, "") }

    // QField names a plugin after its zip: "name-v1.2.zip" → "name".
    function _zipId(fileName) { return String(fileName || "").replace(/(-v?\d+(\.\d+)*)?\.zip$/i, "") }
    function _urlFileName(url) {
        var s = String(url || "").replace(/[?#].*$/, "")
        try { return decodeURIComponent(s.substring(s.lastIndexOf("/") + 1)) } catch (e) { return s.substring(s.lastIndexOf("/") + 1) }
    }
    // ── Checking for updates ─────────────────────────────────────────────────
    property bool _checking: false
    property bool _checkedOnce: false
    property var  _pendingChecks: ({})     // pid → XMLHttpRequest
    property bool _remotePending: false
    property bool _remoteFetched: false

    function _githubRepo(homepage) {
        var m = String(homepage || "").match(/^https?:\/\/(?:www\.)?github\.com\/([^\/\s?#]+)\/([^\/\s?#]+)/i)
        return m ? { owner: m[1], repo: m[2].replace(/\.git$/i, "") } : null
    }

    // The update line under a plugin; info: the stored GitHub answer.
    function _updateState(row, info, remoteUpdate) {
        var none = { text: "", canUpdate: false, latest: "" }
        if (_pendingChecks[row.pid] || (row.premote && _remotePending)) return { text: qsTr("Checking for updates…"), canUpdate: false, latest: "" }
        if (row.premote) {
            if (remoteUpdate) return { text: qsTr("Update available in QField's plugin list"), canUpdate: true, latest: "" }
            return _remoteFetched ? { text: qsTr("Up to date"), canUpdate: false, latest: "" } : none
        }
        if (info) {
            if (info.error) return { text: info.error, canUpdate: false, latest: "" }
            var latest = _cleanVersion(info.latest)
            var cmp = _compareVersions(row.pversion, latest)
            if (cmp === null) return { text: qsTr("Latest release: %1").arg(latest || "?"), canUpdate: false, latest: latest }
            if (cmp > 0) return { text: qsTr("Newer than the latest release (%1)").arg(latest), canUpdate: false, latest: latest }
            if (cmp === 0) return { text: qsTr("Up to date"), canUpdate: false, latest: latest }
            if (!info.link) return { text: qsTr("Update available: %1 (its release has no zip)").arg(latest), canUpdate: false, latest: latest }
            if (_zipId(_urlFileName(info.link)) !== row.pid)
                return { text: qsTr("Update available: %1 — its zip (%2) would install as a separate plugin; install it with QField → Settings → Plugins → Install plugin from URL.").arg(latest).arg(_urlFileName(info.link)),
                         canUpdate: false, latest: latest }
            return { text: qsTr("Update available: %1").arg(latest), canUpdate: true, latest: latest }
        }
        if (_checkedOnce && !_githubRepo(row.phomepage))
            return { text: qsTr("Can't check for updates (its homepage isn't on GitHub)"), canUpdate: false, latest: "" }
        return none
    }

    function checkForUpdates() {
        if (_checking) return
        _checkedOnce = true
        var started = 0
        var needRemote = false
        for (var i = 0; i < pluginsModel.count; i++) {
            var p = pluginsModel.get(i)
            if (p.premote) { needRemote = true; continue }
            if (_githubRepo(p.phomepage)) { _lookupGithub(p.pid, p.phomepage); started++ }
        }
        if (needRemote && _hasPluginManager) {
            _remotePending = true
            _remoteFetched = false
            try { pluginManager.pluginModel.refresh(true) } catch (e) { _remotePending = false }
        }
        _checking = started > 0 || _remotePending
        if (_checking) checkTimeout.restart()
        statusLabel.text = _checking ? qsTr("Checking for updates…") : qsTr("None of these plugins can be checked for updates (their homepages aren't on GitHub).")
        _rebuildList()
    }

    // GitHub's latest release: its tag is the version, its zip the download.
    function _lookupGithub(pid, homepage, done) {
        var gh = _githubRepo(homepage)
        if (!gh) return false
        if (_pendingChecks[pid]) return true
        var xhr = new XMLHttpRequest()
        var pending = _pendingChecks
        pending[pid] = xhr
        _pendingChecks = pending
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || plugin._pendingChecks[pid] !== xhr) return
            plugin._githubResult(pid, xhr.status, xhr.responseText)
            if (done) done()
        }
        xhr.open("GET", "https://api.github.com/repos/" + gh.owner + "/" + gh.repo + "/releases/latest")
        xhr.setRequestHeader("Accept", "application/vnd.github+json")
        try { xhr.setRequestHeader("User-Agent", "QField-Plugin-Toolbox") } catch (e) {}
        xhr.send()
        return true
    }

    function _githubResult(pid, status, text) {
        var pending = _pendingChecks
        delete pending[pid]
        _pendingChecks = pending
        var info = { latest: "", link: "", error: "", time: Date.now() }
        if (status === 200) {
            try {
                var r = JSON.parse(text)
                info.latest = String(r.tag_name || r.name || "")
                info.link = _pickAsset(r.assets || [], pid)
            } catch (e) { info.error = qsTr("Couldn't read GitHub's answer") }
        } else if (status === 404) info.error = qsTr("No releases on GitHub")
        else if (status === 403 || status === 429) info.error = qsTr("GitHub asks to wait before checking again")
        else if (status === 0) info.error = qsTr("Couldn't check — no connection?")
        else info.error = qsTr("GitHub answered HTTP %1").arg(status)
        var infos = _json(toolboxSettings.updates)
        var transient = _noConnection
        if (status === 0) {
            // No connection: shown until QField restarts, never stored, and
            // an earlier answer stays as it was.
            if (infos[pid] && !infos[pid].error) delete transient[pid]
            else transient[pid] = info
        } else {
            delete transient[pid]
            infos[pid] = info
            toolboxSettings.updates = JSON.stringify(infos)
        }
        _noConnection = transient
        _checkDone()
    }
    property var _noConnection: ({})   // pid → answer of a check that couldn't connect

    // The release's zip: preferably named after the plugin.
    function _pickAsset(assets, pid) {
        var zips = assets.filter(function(a) { return /\.zip$/i.test(String(a.name || "")) && a.browser_download_url })
        if (zips.length === 0) return ""
        var lower = pid.toLowerCase()
        var best = zips.filter(function(a) { return a.name.toLowerCase() === lower + ".zip" })[0]
                || zips.filter(function(a) { return _zipId(a.name).toLowerCase() === lower })[0]
                || zips.filter(function(a) { return a.name.toLowerCase().indexOf(lower) === 0 })[0]
                || zips[0]
        return String(best.browser_download_url)
    }

    function _checkDone() {
        _rebuildList()
        if (Object.keys(_pendingChecks).length > 0 || _remotePending) return
        if (!_checking) return
        _checking = false
        checkTimeout.stop()
        var updates = 0
        for (var i = 0; i < pluginsModel.count; i++) if (pluginsModel.get(i).pupdate) updates++
        statusLabel.text = updates > 0 ? qsTr("%1 update(s) available.").arg(updates) : qsTr("Check finished — no updates to install.")
    }

    Connections {
        target: plugin._hasPluginManager ? pluginManager.pluginModel : null
        ignoreUnknownSignals: true
        function onRemoteFetched() {
            if (!plugin._remotePending) return
            plugin._remotePending = false
            plugin._remoteFetched = true
            plugin._checkDone()
        }
        function onIsRefreshingChanged() {
            // A failed fetch ends without remoteFetched.
            if (plugin._remotePending && !pluginManager.pluginModel.isRefreshing) Qt.callLater(function() {
                if (!plugin._remotePending) return
                plugin._remotePending = false
                plugin._checkDone()
            })
        }
    }

    Timer {
        id: checkTimeout
        interval: 25000
        onTriggered: {
            var pids = Object.keys(plugin._pendingChecks)
            for (var i = 0; i < pids.length; i++) {
                var x = plugin._pendingChecks[pids[i]]
                plugin._githubResult(pids[i], 0, "")
                try { x.abort() } catch (e) {}
            }
            plugin._remotePending = false
            plugin._checkDone()
        }
    }

    function updatePlugin(i) {
        var p = pluginsModel.get(i)
        if (_busy) return
        if (p.premote) {
            _startInstall(qsTr("Updating %1 from QField's plugin list…").arg(p.pname), function() { pluginManager.installFromRepository(p.pid) })
            return
        }
        var info = _json(toolboxSettings.updates)[p.pid]
        if (!info || !info.link) return
        var note = p.pself ? " " + qsTr("Plugin Toolbox switches off while it is replaced; if it doesn't come back, switch it on in QField → Settings → Plugins.") : ""
        _startInstall(qsTr("Downloading %1 %2…").arg(p.pname).arg(_cleanVersion(info.latest)) + note,
                      function() { pluginManager.installFromUrl(info.link) })
    }

    // ── Sending a plugin as a zip ────────────────────────────────────────────
    // QField zips the folder as "<plugin id>.zip" with the files at the top,
    // which is what its installer expects; the id stays the same on the other
    // phone, so a later copy replaces the earlier one.
    function sharePlugin(i) {
        var p = pluginsModel.get(i)
        try {
            platformUtilities.sendCompressedFolderTo(_pluginsDir() + p.pid, p.pid)
        } catch (e) {
            statusLabel.text = qsTr("Could not open the share sheet: %1").arg(e)
            return
        }
        statusLabel.text = qsTr("Sending %1 as %2.zip. In the share sheet, choose Quick Share (works without signal), Bluetooth, WhatsApp, email… On the other phone: Plugin Toolbox → Install from ZIP…, or, with signal, QField → Settings → Plugins → ▾ → Install plugin from ZIP.")
                               .arg(p.pname).arg(p.pid)
    }

    // ── Install link as a QR code ────────────────────────────────────────────
    function _saveLink(pid, url) {
        if (!pid) return
        var links = _json(toolboxSettings.links)
        url = String(url || "").trim()
        if (url) links[pid] = url
        else delete links[pid]
        toolboxSettings.links = JSON.stringify(links)
    }
    function _isWebLink(url) { return /^https?:\/\/\S+$/i.test(String(url || "").trim()) }

    // Without a GitHub answer yet: a release asset named after the plugin.
    function _guessLink(homepage, pid) {
        var gh = _githubRepo(homepage)
        return gh ? "https://github.com/" + gh.owner + "/" + gh.repo + "/releases/latest/download/" + pid + ".zip" : ""
    }

    function _releaseLinkStatus(info) {
        return qsTr("The zip of the latest release on GitHub (%1).").arg(_cleanVersion(info.latest))
    }

    function openLink(i) {
        var p = pluginsModel.get(i)
        linkDialog.pid = p.pid
        linkDialog.pname = p.pname
        linkDialog.premote = p.premote
        linkDialog.edited = false
        var saved = _json(toolboxSettings.links)[p.pid] || ""
        var info = _json(toolboxSettings.updates)[p.pid]
        var release = info && !info.error && info.link ? info.link : ""
        var guess = _guessLink(p.phomepage, p.pid)
        linkField.text = saved || release || guess
        linkStatus.text = saved ? ""
                        : release ? _releaseLinkStatus(info)
                        : guess ? qsTr("Guessed from the plugin's homepage — tap Check link, or type the right link.")
                        : qsTr("Type the link of the plugin's zip file (e.g. from its GitHub releases page).")
        linkDialog.open()
        // Ask GitHub for the exact zip of the latest release.
        if (!saved && !release && guess) {
            _lookupGithub(p.pid, p.phomepage, function() {
                var got = plugin._json(toolboxSettings.updates)[p.pid]
                if (!linkDialog.visible || linkDialog.pid !== p.pid || linkDialog.edited || !got || got.error || !got.link) return
                linkField.text = got.link
                linkStatus.text = plugin._releaseLinkStatus(got)
            })
        }
    }

    property var _linkXhr: null
    function checkLink(url) {
        url = String(url || "").trim()
        if (!_isWebLink(url)) { linkStatus.text = qsTr("That isn't a web link — it should start with https://"); return }
        if (_linkXhr) { var old = _linkXhr; _linkXhr = null; old.abort() }
        var xhr = new XMLHttpRequest()
        _linkXhr = xhr
        linkStatus.text = qsTr("Checking…")
        linkTimeout.restart()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || xhr !== plugin._linkXhr) return
            linkTimeout.stop()
            plugin._linkXhr = null
            if (xhr.status >= 200 && xhr.status < 300) {
                linkStatus.text = qsTr("The link works.")
                plugin._saveLink(linkDialog.pid, url)
            } else if (xhr.status === 0) {
                linkStatus.text = qsTr("Couldn't check the link — no connection?")
            } else {
                linkStatus.text = qsTr("The link doesn't work (HTTP %1). Find the zip's link on the plugin's download page.").arg(xhr.status)
            }
        }
        xhr.open("HEAD", url)
        xhr.send()
    }
    Timer {
        id: linkTimeout
        interval: 15000
        onTriggered: {
            if (!plugin._linkXhr) return
            var x = plugin._linkXhr
            plugin._linkXhr = null
            x.abort()
            linkStatus.text = qsTr("No answer — no connection?")
        }
    }
    // ── Installing: from a zip (works without signal) or an update ───────────
    // A picked zip is copied into QField's plugins folder (as QField's own ZIP
    // installer does), then installed; QField deletes the zip afterwards.
    property var    _zipSource:  null
    property bool   _busy:       false   // an install or update is running
    property string _installZip: ""

    function _startInstall(message, run) {
        _busy = true
        statusLabel.text = message
        try { run() } catch (e) { _busy = false; statusLabel.text = qsTr("Not installed: %1").arg(e) }
    }

    function installFromZip() {
        if (!_hasPluginManager) { statusLabel.text = qsTr("This QField version doesn't let plugins install plugins."); return }
        // "*/*": phones often label received zips as generic files, which a
        // narrower filter would hide; the extension is checked afterwards.
        _zipSource = platformUtilities.getFile(_pluginsDir(), "{filename}", "*/*", plugin)
    }

    Connections {
        target: plugin._zipSource
        ignoreUnknownSignals: true
        function onResourceReceived(path) {
            plugin._zipSource = null
            if (path) plugin._installPicked(String(path))
            else statusLabel.text = qsTr("No file selected.")
        }
    }

    function _installPicked(path) {
        var full = (path.charAt(0) === "/" || /^[A-Za-z]:/.test(path)) ? path : _pluginsDir() + path
        var slash = full.lastIndexOf("/")
        var base = full.substring(slash + 1)
        if (!/\.zip$/i.test(base)) {
            platformUtilities.rmFile(full)
            statusLabel.text = qsTr("%1 isn't a zip file. Pick the plugin's .zip.").arg(base)
            return
        }
        // "name (1).zip": a second copy the phone renamed — QField would
        // install it as a separate plugin called "name (1)".
        var clean = base.replace(/\s*\(\d+\)(?=\.zip$)/i, "")
        if (clean !== base) {
            var target = full.substring(0, slash + 1) + clean
            if (platformUtilities.renameFile(full, target, true)) full = target
            else clean = base
        }
        if (_zipId(clean) === _selfId) {
            platformUtilities.rmFile(full)
            statusLabel.text = qsTr("That's Plugin Toolbox itself, which can't replace itself from a zip while it runs. Install it with QField → Settings → Plugins → ▾ → Install plugin from ZIP (needs signal), or update it here with Check for updates.")
            return
        }
        _installZip = full
        _startInstall(qsTr("Installing %1…").arg(clean), function() { pluginManager.installFromFile(full) })
    }

    Connections {
        target: plugin._hasPluginManager ? pluginManager : null
        enabled: plugin._busy
        ignoreUnknownSignals: true
        function onInstallProgress(progress) {
            if (progress > 0 && progress < 1) installProgress.value = progress
        }
        function onInstallEnded(uuid, error) { plugin._installEnded(uuid, error) }
    }

    function _installEnded(uuid, error) {
        _busy = false
        installProgress.value = 0
        var zip = _installZip
        _installZip = ""
        if (uuid) {
            statusLabel.text = qsTr("Installed %1. QField may ask whether to allow it — allow only plugins from people you trust.").arg(uuid)
            Qt.callLater(function() {
                // QField's settings page may already have switched it on.
                if (!pluginManager.isAppPluginEnabled(uuid)) pluginManager.enableAppPlugin(uuid)
                plugin.refreshPlugins()
            })
        } else {
            statusLabel.text = qsTr("Not installed: %1").arg(error || qsTr("unknown error"))
            if (zip) platformUtilities.rmFile(zip)   // QField leaves files that aren't zips
        }
    }

    // ── Dialogs ──────────────────────────────────────────────────────────────
    Dialog {
        id: toolboxDialog
        parent: mainWindow.contentItem
        title: qsTr("Plugin Toolbox")
        standardButtons: Dialog.Close
        closePolicy: Popup.CloseOnEscape
        modal: true
        anchors.centerIn: parent
        width: Math.min(parent.width - 20, 600)
        height: Math.min(implicitHeight, parent.height - Theme.popupScreenEdgeMargin * 2)

        ColumnLayout {
            anchors.fill: parent
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: qsTr("Send installed plugins to people nearby, install plugins they send you, check for updates, and switch plugins on or off.")
                font: Theme.defaultFont
                color: Theme.mainTextColor
                wrapMode: Text.Wrap
            }

            ListView {
                id: pluginList
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: contentHeight
                Layout.minimumHeight: Math.min(contentHeight, 150)
                clip: true
                model: pluginsModel
                flickableDirection: Flickable.VerticalFlick
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {}

                delegate: Item {
                    width: ListView.view.width
                    height: entry.implicitHeight + 14

                    ColumnLayout {
                        id: entry
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Image {
                                Layout.preferredWidth: 28
                                Layout.preferredHeight: 28
                                source: plugin._iconUrl(picon)
                                sourceSize.width: 56
                                sourceSize.height: 56
                                fillMode: Image.PreserveAspectFit
                                opacity: status === Image.Ready ? 1 : 0
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                Label {
                                    Layout.fillWidth: true
                                    text: pname + (pversion ? "  " + pversion : "")
                                    font.pointSize: Theme.defaultFont.pointSize
                                    font.bold: true
                                    color: Theme.mainTextColor
                                    wrapMode: Text.Wrap
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: [pauthor, pself ? qsTr("this plugin") : ""]
                                          .filter(function(s) { return s !== "" }).join(" · ")
                                    font: Theme.tipFont
                                    color: Theme.secondaryTextColor
                                    wrapMode: Text.Wrap
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: pstatus
                                    font.pointSize: Theme.tipFont.pointSize
                                    font.bold: pupdate
                                    color: pupdate ? Theme.mainColor : Theme.secondaryTextColor
                                    wrapMode: Text.Wrap
                                }
                            }
                            Switch {
                                visible: !pself
                                checked: pon
                                onToggled: plugin.setPluginOn(pid, checked)
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Button {
                                Layout.fillWidth: true
                                text: qsTr("Send zip…")
                                font: Theme.tipFont
                                onClicked: plugin.sharePlugin(index)
                            }
                            Button {
                                Layout.fillWidth: true
                                text: qsTr("QR link…")
                                font: Theme.tipFont
                                onClicked: plugin.openLink(index)
                            }
                            Button {
                                id: moreButton
                                visible: !pself
                                Layout.preferredWidth: Math.max(implicitHeight, 48)
                                text: "⋮"
                                font.pointSize: Theme.defaultFont.pointSize
                                font.bold: true
                                onClicked: plugin.openPluginMenu(index, moreButton)
                            }
                        }
                        Button {
                            Layout.fillWidth: true
                            visible: pupdate
                            text: platest ? qsTr("Update to %1").arg(platest) : qsTr("Update")
                            font: Theme.tipFont
                            enabled: !plugin._busy
                            onClicked: plugin.updatePlugin(index)
                        }
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: Theme.secondaryTextColor
                        opacity: 0.25
                    }
                }
            }

            // ⋮ of a plugin; one shared menu, as the list is rebuilt often.
            Menu {
                id: pluginMenu
                property string pid: ""
                property string pname: ""
                property string pversion: ""
                property bool   pconfig: false

                MenuItem {
                    text: qsTr("Plugin settings…")
                    font: Theme.defaultFont
                    enabled: pluginMenu.pconfig
                    onTriggered: plugin.openPluginSettings(pluginMenu.pid)
                }
                MenuItem {
                    text: qsTr("Uninstall…")
                    font: Theme.defaultFont
                    enabled: !plugin._busy
                    onTriggered: plugin.askUninstall(pluginMenu.pid, pluginMenu.pname, pluginMenu.pversion)
                }
            }

            Label {
                Layout.fillWidth: true
                visible: pluginsModel.count === 0
                text: plugin._hasPluginManager ? qsTr("No installed plugins found.") : qsTr("This QField version doesn't let plugins see the installed plugins.")
                font: Theme.defaultFont
                color: Theme.secondaryTextColor
                wrapMode: Text.Wrap
            }

            Label {
                id: statusLabel
                Layout.fillWidth: true
                visible: text !== ""
                font: Theme.tipFont
                color: Theme.mainTextColor
                wrapMode: Text.Wrap
            }
            ProgressBar {
                id: installProgress
                Layout.fillWidth: true
                visible: plugin._busy
                from: 0
                to: 1
                indeterminate: value <= 0
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Button {
                    Layout.fillWidth: true
                    text: plugin._checking ? qsTr("Checking…") : qsTr("Check for updates")
                    font: Theme.tipFont
                    enabled: !plugin._checking && !plugin._busy && pluginsModel.count > 0
                    onClicked: plugin.checkForUpdates()
                }
                Button {
                    Layout.fillWidth: true
                    text: qsTr("Install from ZIP…")
                    font: Theme.tipFont
                    enabled: plugin._hasPluginManager && !plugin._busy
                    onClicked: plugin.installFromZip()
                }
            }
            Label {
                Layout.fillWidth: true
                text: qsTr("Installing from a zip works without signal; Quick Share saves received files in Download › Quick Share. Checking for updates needs signal. Plugins can read and change your projects — install only plugins from people you trust.")
                font: Theme.tipFont
                color: Theme.secondaryTextColor
                wrapMode: Text.Wrap
            }
        }
    }
    Dialog {
        id: uninstallDialog
        parent: mainWindow.contentItem
        title: qsTr("Uninstall plugin")
        standardButtons: Dialog.Yes | Dialog.Cancel
        closePolicy: Popup.CloseOnEscape
        modal: true
        anchors.centerIn: parent
        width: Math.min(parent.width - 40, 480)

        property string pid: ""
        property string pname: ""

        Label {
            width: uninstallDialog.availableWidth
            text: qsTr("Delete %1 from this phone? Its settings stay in QField, so they come back if it is installed again.").arg(uninstallDialog.pname)
            font: Theme.defaultFont
            color: Theme.mainTextColor
            wrapMode: Text.Wrap
        }

        onAccepted: plugin.uninstallPlugin(pid)
    }

    Dialog {
        id: linkDialog
        parent: mainWindow.contentItem
        title: qsTr("Install link")
        standardButtons: Dialog.Close
        closePolicy: Popup.CloseOnEscape
        modal: true
        anchors.centerIn: parent
        width: Math.min(parent.width - 20, 560)
        height: Math.min(implicitHeight, parent.height - Theme.popupScreenEdgeMargin * 2)

        property string pid: ""
        property string pname: ""
        property bool   premote: false
        property bool   edited: false   // typed by the user (other links are kept once checked)

        // aboutToHide, not closed: closed comes after the closing animation,
        // when the dialog may already be showing another plugin.
        onAboutToHide: {
            if (plugin._linkXhr) { var x = plugin._linkXhr; plugin._linkXhr = null; x.abort() }
            linkTimeout.stop()
            if (edited && (plugin._isWebLink(linkField.text) || linkField.text.trim() === "")) plugin._saveLink(pid, linkField.text)
        }

        Flickable {
            anchors.fill: parent
            contentHeight: linkColumn.implicitHeight
            implicitHeight: linkColumn.implicitHeight
            clip: true
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: linkColumn
                width: parent.width
                spacing: 6

                Label {
                    Layout.fillWidth: true
                    text: qsTr("Someone with signal can install %1 by scanning this QR code of its download link.").arg(linkDialog.pname)
                    font: Theme.defaultFont
                    color: Theme.mainTextColor
                    wrapMode: Text.Wrap
                }
                Label {
                    Layout.fillWidth: true
                    visible: linkDialog.premote
                    text: qsTr("%1 is in QField's own plugin list, so it can also be installed from Settings → Plugins → Available Plugins.").arg(linkDialog.pname)
                    font: Theme.tipFont
                    color: Theme.secondaryTextColor
                    wrapMode: Text.Wrap
                }
                TextField {
                    id: linkField
                    Layout.fillWidth: true
                    // QField's style floats this above the text once there is one
                    placeholderText: qsTr("Download link of the plugin's zip")
                    font: Theme.tipFont
                    selectByMouse: true
                    inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
                    onTextEdited: { linkStatus.text = ""; linkDialog.edited = true }
                }
                Button {
                    Layout.fillWidth: true
                    text: qsTr("Check link")
                    font: Theme.tipFont
                    enabled: plugin._isWebLink(linkField.text)
                    onClicked: plugin.checkLink(linkField.text)
                }
                Label {
                    id: linkStatus
                    Layout.fillWidth: true
                    visible: text !== ""
                    font: Theme.tipFont
                    color: Theme.mainTextColor
                    wrapMode: Text.Wrap
                }
                Rectangle {
                    // White surround: the quiet zone scanners need, also in dark mode
                    readonly property real side: Math.min(linkColumn.width, mainWindow.height * 0.4)
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: side
                    Layout.preferredHeight: side
                    visible: plugin._isWebLink(linkField.text)
                    color: "white"
                    Image {
                        id: qrImage
                        anchors.fill: parent
                        anchors.margins: parent.width * 0.06
                        fillMode: Image.PreserveAspectFit
                        smooth: false
                        cache: false
                        sourceSize.width:  Math.round(width * Screen.devicePixelRatio)
                        sourceSize.height: Math.round(height * Screen.devicePixelRatio)
                        source: linkDialog.visible && parent.visible
                                ? "image://barcode/?text=" + encodeURIComponent(linkField.text.trim())
                                : ""
                    }
                    Label {
                        anchors.centerIn: parent
                        width: parent.width - 20
                        visible: qrImage.status === Image.Error
                        text: qsTr("This QField version can't draw QR codes.")
                        color: "black"
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                    }
                }
                Label {
                    Layout.fillWidth: true
                    text: qsTr("On the other phone: QField → Settings → Plugins → Install plugin from URL → tap the QR icon in the box and point the camera at this code.")
                    font: Theme.tipFont
                    color: Theme.secondaryTextColor
                    wrapMode: Text.Wrap
                }
            }
        }
    }
}