import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Controls.Material.impl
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
// It also has QField's Install plugin from URL (with the QR scanner) and
// Clear remembered permissions.
// Updates: plugins from QField's own list use QField's update information;
// plugins whose homepage is a GitHub repository are compared with its latest
// release, whose zip is then installed (pluginManager.installFromUrl).
// GitHub Plugins tab: plugins on GitHub tagged qfield-plugin, with a release
// QField can install, that aren't in QField's own list. The list is built
// once a day on GitHub (tools/build_github_plugins.py, run by
// .github/workflows/github-plugins.yml), so the phone fetches one small file.
// It opens from QField → Settings → Plugins → the settings icon of Plugin
// Toolbox, and is laid out like that page.
Item {
    id: plugin

    property var mainWindow: iface.mainWindow()
    // Blue where QField's plugin page is green, so the page isn't mistaken
    // for QField's own: light blue buttons, and a blue for links, icons,
    // switches, tabs and text fields (lighter in the dark theme).
    readonly property color _buttonColor:     "#4fc3f7"
    readonly property color _buttonTextColor: "#01579b"
    readonly property color _accentColor: Theme.darkTheme ? "#4fc3f7" : "#0288d1"
    readonly property string version: "0.5.2"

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
        property string githubList: ""  // the GitHub Plugins list as last fetched: { generated, plugins }
        property real githubFetched: 0  // when it was fetched (ms since 1970)
    }

    // QField shows a settings icon next to plugins that have this function;
    // that is how the toolbox is opened.
    function configure() {
        openToolbox()
    }

    function openToolbox() {
        if (!_busy) statusLabel.text = ""
        refreshPlugins()
        if (tabBar.currentIndex === 1) fetchGithubList(false)
        toolboxDialog.open()
    }

    // QField's search bar draws a green frame while you type in it. Its parts
    // have no public names, so find the framed box and its text field.
    function _blueFrame(bar) {
        for (let i = 0; i < bar.children.length; i++) {
            const box = bar.children[i]
            if (!box || !box.border) continue
            let field = null
            for (let j = 0; j < box.children.length; j++)
                if (box.children[j] && box.children[j].placeholderText !== undefined) field = box.children[j]
            if (field) box.border.color = Qt.binding(() => bar.filterActive || field.activeFocus ? plugin._accentColor : "transparent")
        }
    }

    function _json(text) {
        try { var o = JSON.parse(text || "{}"); return o && typeof o === "object" ? o : {} } catch (e) { return {} }
    }

    // ── Installed plugins ────────────────────────────────────────────────────
    // QField's plugin model lists the installed plugins and, once fetched, the
    // ones in its online list; only installed, non-bundled ones are shown.
    ListModel { id: pluginsModel }
    // pid, pname, pversion, pauthor, pdescription, phomepage, picon, pon,
    // pconfig, premote, pself, pstatus (update line), pupdate (can update
    // here), platest

    Instantiator {
        id: pluginRows
        model: plugin._hasPluginManager ? pluginManager.pluginModel : null
        delegate: QtObject {
            property var uuid:      Uuid
            property var name:      Name
            property var version:   Version
            property var author:    Author
            property var description: Description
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
                        pauthor: String(o.author || ""), pdescription: String(o.description || ""),
                        phomepage: String(o.homepage || ""), picon: String(o.icon || ""),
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
        _rebuildGithubList()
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

    function openShareMenu(i, anchor) {
        shareMenu.row = i
        shareMenu.popup(anchor, anchor.width - shareMenu.width, anchor.height)
    }

    function openPluginSettings(pid) {
        if (!pid || pid === _selfId) return
        pluginManager.configureAppPlugin(pid)
    }

    function askUninstall(pid, name, version) {
        if (!pid || pid === _selfId) return
        if (_busy) { statusLabel.text = qsTr("Wait until the install has finished."); return }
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
        statusLabel.text = qsTr("Sending %1 as %2.zip. In the share sheet, choose Quick Share (works without signal), Bluetooth, WhatsApp, email… On the other phone: Plugin Toolbox → the arrow next to Install plugin from URL → Install plugin from ZIP (works without signal), or, with signal, the same in QField → Settings → Plugins.")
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
    property real   _installValue: 0     // its progress, 0 while unknown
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

    // ── Installing from a link (needs signal), typed or scanned ──────────────
    function openInstallUrl() {
        if (!_hasPluginManager) { statusLabel.text = qsTr("This QField version doesn't let plugins install plugins."); return }
        urlInput.text = ""
        installUrlDialog.open()
    }

    function installFromLink(url) {
        url = String(url || "").trim()
        if (!url || _busy || !_hasPluginManager) return
        var file = _urlFileName(url)
        var note = _zipId(file) === _selfId ? " " + qsTr("Plugin Toolbox switches off while it is replaced; if it doesn't come back, switch it on in QField → Settings → Plugins.") : ""
        _startInstall(qsTr("Downloading %1…").arg(file || url) + note, function() { pluginManager.installFromUrl(url) })
    }

    // QField's own code reader, as its Install plugin from URL uses: a
    // scanned web link is installed straight away.
    property var  _codeReader:  null
    property bool _urlScanning: false

    Connections {
        target: plugin._urlScanning ? plugin._codeReader : null
        ignoreUnknownSignals: true
        function onDecoded(string)  { plugin._onUrlDecoded(String(string), false) }
        function onAccepted(string) { plugin._onUrlDecoded(String(string), true) }   // its ✓ button
        function onClosed() { plugin._urlScanning = false }
    }

    function scanInstallUrl() {
        var reader = iface.findItemByObjectName("codeReader")
        if (!reader) { mainWindow.displayToast(qsTr("This QField version has no code reader")); return }
        _codeReader = reader
        _urlScanning = true
        reader.open()
    }

    function _onUrlDecoded(s, accepted) {
        s = s.trim()
        if (!/^https?:\/\//i.test(s)) {
            // Not a link: keep scanning; if accepted anyway, show it in the box.
            if (accepted) { _urlScanning = false; urlInput.text = s }
            return
        }
        _urlScanning = false
        try { _codeReader.close() } catch (e) {}
        urlInput.text = s
        installUrlDialog.accept()
    }

    // ── Permissions ──────────────────────────────────────────────────────────
    // QField forgets the Allow/Deny answers of the plugins that are switched
    // off; it asks again when one of them is switched on.
    function clearPermissions() {
        try {
            pluginManager.clearPluginPermissions()
        } catch (e) {
            statusLabel.text = qsTr("Could not clear the permissions: %1").arg(e)
            return
        }
        statusLabel.text = qsTr("Remembered permissions cleared for the plugins that are switched off. QField asks again when one is switched on.")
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
            statusLabel.text = qsTr("That's Plugin Toolbox itself, which can't replace itself from a zip while it runs. Install it with QField → Settings → Plugins → the arrow next to Install plugin from URL → Install plugin from ZIP (needs signal), or update it here with Check for updates.")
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
            if (progress > 0 && progress < 1) plugin._installValue = progress
        }
        function onInstallEnded(uuid, error) { plugin._installEnded(uuid, error) }
    }

    function _installEnded(uuid, error) {
        _busy = false
        _installValue = 0
        _githubDownloading = ""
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

    // ── GitHub Plugins tab ───────────────────────────────────────────────────
    // Plugins on GitHub tagged qfield-plugin with a release QField can install,
    // that aren't in QField's own list. The list is built once a day on GitHub,
    // so the phone fetches one small file; the last one is kept for use without
    // signal. Installing uses the release's zip, as Install plugin from URL does.
    readonly property string _githubListUrl: "https://raw.githubusercontent.com/TyHol/QField_plugin_toolbox/plugin-index/github_plugins.json"
    ListModel { id: githubModel }
    // gid, gname, gversion, gauthor, gdescription, gicon, gdownload, ghomepage,
    // gstate ("": not installed, "installed", "update", "other": installed under
    // another name), gstatus (the line under the description)
    property bool   _githubFetching: false
    property string _githubError: ""
    property string _githubDownloading: ""   // the plugin being installed from this tab
    property string _githubGenerated: ""     // the list's date
    property int    _githubCount: 0          // plugins in the list, whatever the search
    property var    _githubXhr: null

    // force: even if the list was fetched less than half an hour ago
    function fetchGithubList(force) {
        if (_githubFetching) return
        if (!force && toolboxSettings.githubList !== "" && Date.now() - toolboxSettings.githubFetched < 30 * 60 * 1000) return
        var xhr = new XMLHttpRequest()
        _githubXhr = xhr
        _githubFetching = true
        _githubError = ""
        githubTimeout.restart()
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE || xhr !== plugin._githubXhr) return
            plugin._githubDone(xhr.status, xhr.responseText)
        }
        xhr.open("GET", _githubListUrl)
        xhr.send()
    }

    function _githubDone(status, text) {
        githubTimeout.stop()
        _githubXhr = null
        _githubFetching = false
        var list = null
        if (status === 200) {
            try { list = JSON.parse(text) } catch (e) {}
        }
        if (list && Array.isArray(list.plugins)) {
            toolboxSettings.githubList = JSON.stringify({ generated: String(list.generated || ""), plugins: list.plugins })
            toolboxSettings.githubFetched = Date.now()
        } else {
            _githubError = status === 0 ? qsTr("Couldn't fetch the list — no connection?")
                         : status === 200 ? qsTr("Couldn't read the list.")
                         : qsTr("Couldn't fetch the list (HTTP %1).").arg(status)
        }
        _rebuildGithubList()
    }

    Timer {
        id: githubTimeout
        interval: 20000
        onTriggered: {
            var x = plugin._githubXhr
            if (!x) return
            plugin._githubDone(0, "")    // first, so the abort's answer is ignored
            try { x.abort() } catch (e) {}
        }
    }

    function _normHome(h) { return String(h || "").trim().toLowerCase().replace(/(\.git)?\/*$/, "") }
    function _esc(s) { return String(s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }

    // The list, filtered by the search, with what is installed already.
    function _rebuildGithubList() {
        var byId = {}, byHome = {}
        for (var i = 0; i < pluginsModel.count; i++) {
            var p = pluginsModel.get(i)
            var mine = { name: p.pname, version: p.pversion }
            byId[p.pid.toLowerCase()] = mine
            if (_githubRepo(p.phomepage)) byHome[_normHome(p.phomepage)] = mine
        }
        var stored = _json(toolboxSettings.githubList)
        var list = Array.isArray(stored.plugins) ? stored.plugins : []
        _githubGenerated = String(stored.generated || "").substring(0, 10)
        _githubCount = list.length
        var term = githubSearch.searchTerm.trim().toLowerCase()
        var rows = []
        for (var k = 0; k < list.length; k++) {
            var g = list[k]
            if (!g || !g.uuid || !g.download) continue
            if (term && [g.name, g.description, g.author, g.uuid].join(" ").toLowerCase().indexOf(term) < 0) continue
            var have = byId[String(g.uuid).toLowerCase()]
            var other = have ? null : byHome[_normHome(g.homepage)]
            var version = _cleanVersion(g.version)
            var state = "", status = ""
            if (have) {
                if (_compareVersions(have.version, version) === -1) {
                    state = "update"
                    status = qsTr("Update available: %1 (installed: %2)").arg(version).arg(have.version)
                } else {
                    state = "installed"
                    status = have.version ? qsTr("Installed, version %1").arg(have.version) : qsTr("Installed")
                }
            } else if (other) {
                state = "other"
                status = qsTr("Installed as %1. This release would install as a second copy (%2).").arg(other.name).arg(g.uuid)
            } else {
                status = [version ? qsTr("Version %1").arg(version) : "",
                          g.released ? qsTr("released %1").arg(g.released) : "",
                          g.stars > 0 ? "★ " + g.stars : ""].filter(function(t) { return t !== "" }).join(" · ")
            }
            rows.push({ gid: String(g.uuid), gname: String(g.name || g.uuid), gversion: version,
                        gauthor: String(g.author || ""), gdescription: String(g.description || ""),
                        gicon: String(g.icon || ""), gdownload: String(g.download),
                        ghomepage: String(g.homepage || ""), gstate: state, gstatus: status })
        }
        githubModel.clear()
        for (var r = 0; r < rows.length; r++) githubModel.append(rows[r])
    }

    // The QR code of a GitHub plugin's zip link, for another phone to scan.
    // No plugin id, so nothing typed in the dialog is saved: the list has the link.
    function openGithubLink(i) {
        var g = githubModel.get(i)
        if (!g) return
        linkDialog.pid = ""
        linkDialog.pname = g.gname
        linkDialog.premote = false
        linkDialog.edited = false
        linkField.text = g.gdownload
        linkStatus.text = g.gversion !== "" ? _releaseLinkStatus({ latest: g.gversion }) : ""
        linkDialog.open()
    }

    function installFromGithub(i) {
        var g = githubModel.get(i)
        if (!g || _busy || !_hasPluginManager) return
        _githubDownloading = g.gid
        installFromLink(g.gdownload)
        if (!_busy) _githubDownloading = ""
    }

    // ── The toolbox page ─────────────────────────────────────────────────────
    // Laid out like QField's own plugin page (QfPluginManagerSettings), which
    // it opens on top of.
    QfPopup {
        id: toolboxDialog
        parent: mainWindow.contentItem
        width: Math.min(500, mainWindow.width - Theme.popupScreenEdgeHorizontalMargin)
        height: mainWindow.height - 120
        x: (parent.width - width) / 2
        y: (parent.height - height) / 2
        closePolicy: Popup.CloseOnEscape
        focus: visible
        Material.accent: plugin._accentColor

        Page {
            width: parent.width
            height: parent.height
            padding: 5
            header: QfPageHeader {
                id: pageHeader
                title: qsTr("Plugin Toolbox")
                showBackButton: false
                showApplyButton: false
                showCancelButton: true
                backgroundFill: false
                busyIndicatorState: plugin._busy || plugin._checking ? "on" : "off"
                busyIndicatorValue: plugin._installValue
                onCancel: toolboxDialog.close()
            }

            ColumnLayout {
                width: parent.width
                height: parent.height
                spacing: 4

                // As on QField's plugin page; the second tab is Plugin Toolbox's own.
                QfTabBar {
                    id: tabBar
                    Layout.fillWidth: true
                    Layout.preferredHeight: defaultHeight
                    model: [qsTr("Local Plugins"), qsTr("GitHub Plugins")]
                    currentIndex: 0
                    onClicked: if (currentIndex === 1) plugin.fetchGithubList(false)
                    // QField's tab underline, in blue.
                    highlight: Item {
                        Rectangle {
                            height: 2
                            color: plugin._accentColor
                            radius: 4
                            width: parent.width
                            anchors.bottom: parent.bottom
                        }
                    }
                }

                QfSearchBar {
                    id: githubSearch
                    visible: tabBar.currentIndex === 1
                    Layout.fillWidth: true
                    Layout.preferredHeight: searchHeight
                    placeHolderText: qsTr("Search for plugin")
                    onSearchTermChanged: plugin._rebuildGithubList()
                    Component.onCompleted: plugin._blueFrame(githubSearch)
                }

                ListView {
                    id: pluginList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: tabBar.currentIndex === 0 && count > 0
                    leftMargin: 6
                    rightMargin: 8
                    clip: true
                    model: pluginsModel
                    flickableDirection: Flickable.VerticalFlick
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: QfScrollBar { verticalPadding: 15; color: plugin._accentColor }

                    // A row as in QField's plugin list (QfPluginItem), plus a
                    // share button and the update check's result.
                    delegate: Rectangle {
                        width: parent ? parent.width : 10
                        height: rowGrid.height + 10
                        color: "transparent"

                        GridLayout {
                            id: rowGrid
                            anchors.left: parent.left
                            anchors.right: parent.right
                            columns: 5
                            columnSpacing: 0
                            rowSpacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                Image {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    source: plugin._iconUrl(picon)
                                    fillMode: Image.PreserveAspectFit
                                    mipmap: true
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: pname
                                    font: Theme.defaultFont
                                    color: Theme.mainTextColor
                                    wrapMode: Text.WordWrap
                                }
                            }
                            // The plugin's settings; this page is Plugin Toolbox's own.
                            QfToolButton {
                                enabled: pconfig && pon && !pself
                                Layout.preferredWidth: enabled ? Theme.toolButtonSize : 0
                                iconSource: Theme.getThemeVectorIcon("ic_tune_white_24dp")
                                iconColor: Theme.mainTextColor
                                onClicked: plugin.openPluginSettings(pid)
                            }
                            // A newer version was found (the line below says which).
                            QfToolButton {
                                enabled: pupdate && !plugin._busy
                                Layout.preferredWidth: pupdate ? Theme.toolButtonSize : 0
                                iconSource: Theme.getThemeVectorIcon("ic_update_white_24dp")
                                iconColor: plugin._accentColor
                                onClicked: plugin.updatePlugin(index)
                            }
                            QfToolButton {
                                id: shareButton
                                Layout.preferredWidth: Theme.toolButtonSize
                                iconSource: Theme.getThemeVectorIcon("ic_share_black_24dp")
                                iconColor: Theme.mainTextColor
                                onClicked: plugin.openShareMenu(index, shareButton)
                            }
                            // Hidden, not removed, for Plugin Toolbox itself (it
                            // would be unloaded while its code runs), so the
                            // columns stay in place.
                            QfSwitch {
                                id: onSwitch
                                Layout.preferredWidth: implicitContentWidth
                                checked: pon
                                enabled: !pself
                                opacity: pself ? 0 : 1
                                onClicked: plugin.setPluginOn(pid, checked)
                                // QField's switch, blue instead of green.
                                indicator: SwitchIndicator {
                                    control: onSwitch
                                    x: onSwitch.leftPadding + (onSwitch.availableWidth - width) / 2
                                    y: onSwitch.topPadding + (onSwitch.availableHeight - height) / 2
                                    color: onSwitch.enabled ? (onSwitch.checked ? plugin._accentColor : Theme.controlBorderColor)
                                                            : (onSwitch.checked ? Theme.mainTextDisabledColor : Theme.controlBorderColor)
                                    border.color: onSwitch.enabled ? (onSwitch.checked ? plugin._accentColor : onSwitch.Material.switchUncheckedHandleColor)
                                                                   : (onSwitch.checked ? onSwitch.Material.switchDisabledCheckedTrackColor : onSwitch.Material.switchDisabledUncheckedTrackBorderColor)
                                }
                            }

                            ColumnLayout {
                                Layout.columnSpan: 4
                                Layout.fillWidth: true
                                Label {
                                    // "Authored by X · GitHub page", the link opening the plugin's homepage.
                                    readonly property bool hasHome: /^https?:\/\/\S+$/i.test(phomepage)
                                    Layout.fillWidth: true
                                    visible: pauthor !== "" || hasHome
                                    text: (pauthor !== "" ? qsTr("Authored by %1").arg(plugin._esc(pauthor)) : "")
                                          + (pauthor !== "" && hasHome ? " · " : "")
                                          + (hasHome ? "<a href='home'>" + (plugin._githubRepo(phomepage) ? qsTr("GitHub page") : qsTr("Homepage")) + "</a>" : "")
                                    textFormat: Text.StyledText
                                    linkColor: plugin._accentColor
                                    font: Theme.tipFont
                                    color: Theme.secondaryTextColor
                                    wrapMode: Text.WordWrap
                                    onLinkActivated: Qt.openUrlExternally(phomepage)
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: pdescription
                                    font: Theme.tipFont
                                    color: Theme.secondaryTextColor
                                    wrapMode: Text.WordWrap
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: pstatus
                                    font.pointSize: Theme.tipFont.pointSize
                                    font.bold: pupdate
                                    color: pupdate ? plugin._accentColor : Theme.secondaryTextColor
                                    wrapMode: Text.WordWrap
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: pself
                                          ? (pversion !== "" ? qsTr("Version %1 · this plugin").arg(pversion) : qsTr("This plugin"))
                                          : "<a href='delete'>" + (pversion !== "" ? qsTr("Uninstall version %1").arg(pversion) : qsTr("Uninstall plugin")) + "</a>"
                                    font: Theme.tipFont
                                    color: Theme.secondaryTextColor
                                    wrapMode: Text.WordWrap
                                    linkColor: plugin._accentColor
                                    onLinkActivated: plugin.askUninstall(pid, pname, pversion)
                                }
                            }
                        }
                    }
                }

                Label {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.margins: 20
                    visible: tabBar.currentIndex === 0 && pluginList.count === 0
                    text: plugin._hasPluginManager ? qsTr("No installed plugins found.") : qsTr("This QField version doesn't let plugins see the installed plugins.")
                    font: Theme.defaultFont
                    color: Theme.mainTextColor
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }

                ListView {
                    id: githubList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    visible: tabBar.currentIndex === 1 && count > 0
                    leftMargin: 6
                    rightMargin: 8
                    clip: true
                    model: githubModel
                    flickableDirection: Flickable.VerticalFlick
                    boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: QfScrollBar { verticalPadding: 15; color: plugin._accentColor }

                    // A row as in QField's Available Plugins list (QfPluginItem).
                    delegate: Rectangle {
                        width: parent ? parent.width : 10
                        height: githubGrid.height + 10
                        color: "transparent"

                        GridLayout {
                            id: githubGrid
                            anchors.left: parent.left
                            anchors.right: parent.right
                            columns: 2
                            columnSpacing: 0
                            rowSpacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                Image {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    source: plugin._iconUrl(gicon)
                                    fillMode: Image.PreserveAspectFit
                                    mipmap: true
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: gname
                                    textFormat: Text.PlainText
                                    font: Theme.defaultFont
                                    color: Theme.mainTextColor
                                    wrapMode: Text.WordWrap
                                }
                                // QR code of the zip's link, to show to another phone.
                                QfToolButton {
                                    Layout.preferredWidth: Theme.toolButtonSize
                                    Layout.preferredHeight: Theme.toolButtonSize
                                    iconSource: Theme.getThemeVectorIcon("ic_qr_code_black_24dp")
                                    iconColor: Theme.mainTextColor
                                    onClicked: plugin.openGithubLink(index)
                                }
                            }
                            // Install (or update), then a spinner while it downloads.
                            Item {
                                readonly property bool downloading: plugin._busy && plugin._githubDownloading === gid
                                readonly property bool canInstall: gstate === "" || gstate === "update"
                                Layout.preferredWidth: canInstall || downloading ? Theme.toolButtonSize : 0
                                Layout.preferredHeight: Theme.toolButtonSize
                                QfToolButton {
                                    anchors.fill: parent
                                    visible: parent.canInstall && !parent.downloading
                                    enabled: !plugin._busy
                                    iconSource: Theme.getThemeVectorIcon(gstate === "update" ? "ic_update_white_24dp" : "ic_download_white_24dp")
                                    iconColor: plugin._accentColor
                                    onClicked: plugin.installFromGithub(index)
                                }
                                BusyIndicator {
                                    anchors.fill: parent
                                    visible: running
                                    running: parent.downloading
                                }
                            }

                            ColumnLayout {
                                Layout.columnSpan: 2
                                Layout.fillWidth: true
                                Label {
                                    Layout.fillWidth: true
                                    text: (gauthor !== "" ? qsTr("Authored by %1").arg(plugin._esc(gauthor)) + " · " : "")
                                          + "<a href='home'>" + qsTr("GitHub page") + "</a>"
                                    font: Theme.tipFont
                                    color: Theme.secondaryTextColor
                                    wrapMode: Text.WordWrap
                                    linkColor: plugin._accentColor
                                    onLinkActivated: Qt.openUrlExternally(ghomepage)
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: gdescription
                                    textFormat: Text.PlainText
                                    font: Theme.tipFont
                                    color: Theme.secondaryTextColor
                                    wrapMode: Text.WordWrap
                                }
                                Label {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: gstatus
                                    textFormat: Text.PlainText
                                    font.pointSize: Theme.tipFont.pointSize
                                    font.bold: gstate === "update"
                                    color: gstate === "update" ? plugin._accentColor : Theme.secondaryTextColor
                                    wrapMode: Text.WordWrap
                                }
                            }
                        }
                    }
                }

                Label {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.margins: 20
                    visible: tabBar.currentIndex === 1 && githubList.count === 0
                    text: plugin._githubFetching ? qsTr("Fetching the list of plugins on GitHub…")
                        : plugin._githubError !== "" && plugin._githubCount === 0 ? plugin._githubError + " <a href='refresh'>" + qsTr("Try again") + "</a>"
                        : githubSearch.searchTerm.trim() !== "" ? qsTr("No plugin in the list matches your search.")
                        : qsTr("The list is empty.")
                    font: Theme.defaultFont
                    color: Theme.mainTextColor
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    linkColor: plugin._accentColor
                    onLinkActivated: plugin.fetchGithubList(true)
                }

                Label {
                    Layout.fillWidth: true
                    Layout.leftMargin: 6
                    Layout.rightMargin: 6
                    visible: tabBar.currentIndex === 1
                    text: qsTr("Plugins on GitHub tagged <i>qfield-plugin</i> that aren't in QField's own list. QField hasn't checked them: install only plugins from people you trust.")
                          + (plugin._githubGenerated !== "" ? " " + qsTr("List of %1.").arg(plugin._githubGenerated) : "")
                          + (plugin._githubError !== "" && plugin._githubCount > 0 ? " " + plugin._githubError : "")
                          + " " + (plugin._githubFetching ? qsTr("Fetching…") : "<a href='refresh'>" + qsTr("Refresh") + "</a>")
                    font: Theme.tipFont
                    color: Theme.secondaryTextColor
                    wrapMode: Text.WordWrap
                    linkColor: plugin._accentColor
                    onLinkActivated: plugin.fetchGithubList(true)
                }

                Label {
                    id: statusLabel
                    Layout.fillWidth: true
                    Layout.leftMargin: 6
                    Layout.rightMargin: 6
                    visible: text !== ""
                    font: Theme.tipFont
                    color: Theme.mainTextColor
                    wrapMode: Text.WordWrap
                }

                QfButton {
                    Layout.fillWidth: true
                    bgcolor: plugin._buttonColor
                    color: enabled ? plugin._buttonTextColor : Theme.mainTextDisabledColor
                    visible: tabBar.currentIndex === 0
                    text: plugin._checking ? qsTr("Checking…") : qsTr("Check for updates")
                    enabled: !plugin._checking && !plugin._busy && pluginsModel.count > 0
                    onClicked: plugin.checkForUpdates()
                }
                // As on QField's plugin page: its arrow opens the other ways.
                QfButton {
                    id: installUrlButton
                    Layout.fillWidth: true
                    bgcolor: plugin._buttonColor
                    color: enabled ? plugin._buttonTextColor : Theme.mainTextDisabledColor
                    dropdown: true
                    text: qsTr("Install plugin from URL")
                    enabled: plugin._hasPluginManager && !plugin._busy
                    onClicked: plugin.openInstallUrl()
                    onDropdownClicked: managementMenu.popup(installUrlButton, installUrlButton.width - managementMenu.width, 0)
                }
            }
        }

        // The share button of a plugin; one menu, as the list is rebuilt often.
        QfMenu {
            id: shareMenu
            property int row: -1

            MenuItem {
                text: qsTr("Send zip…")
                font: Theme.defaultFont
                height: 48
                leftPadding: Theme.menuItemLeftPadding
                onTriggered: plugin.sharePlugin(shareMenu.row)
            }
            MenuItem {
                text: qsTr("QR code of the download link…")
                font: Theme.defaultFont
                height: 48
                leftPadding: Theme.menuItemLeftPadding
                onTriggered: plugin.openLink(shareMenu.row)
            }
        }

        // The arrow of Install plugin from URL, as on QField's plugin page.
        QfMenu {
            id: managementMenu

            MenuItem {
                text: qsTr("Install plugin from ZIP")
                font: Theme.defaultFont
                height: 48
                leftPadding: Theme.menuItemLeftPadding
                enabled: plugin._hasPluginManager && !plugin._busy
                onTriggered: plugin.installFromZip()
            }
            MenuSeparator { width: parent.width }
            MenuItem {
                text: qsTr("Clear remembered permissions")
                font: Theme.defaultFont
                height: 48
                leftPadding: Theme.menuItemLeftPadding
                enabled: plugin._hasPluginManager
                onTriggered: plugin.clearPermissions()
            }
        }
    }
    QfDialog {
        id: installUrlDialog
        Material.accent: plugin._accentColor
        parent: mainWindow.contentItem
        title: qsTr("Install plugin from URL")
        standardButtons: Dialog.Ok | Dialog.Cancel
        closePolicy: Popup.CloseOnEscape
        width: Math.min(mainWindow.width - 40, 480)

        onAboutToShow: {
            var ok = standardButton(Dialog.Ok)
            if (ok) ok.enabled = Qt.binding(function() { return urlInput.text.trim() !== "" })
        }

        Column {
            width: installUrlDialog.availableWidth
            spacing: 10

            Label {
                width: parent.width
                text: qsTr("Type a URL below to download and install a plugin, or scan its QR code:")
                font: Theme.defaultFont
                color: Theme.mainTextColor
                wrapMode: Text.WordWrap
            }
            TextArea {
                id: urlInput
                width: parent.width
                rightPadding: scanUrlButton.width
                wrapMode: TextEdit.WrapAnywhere
                font: Theme.defaultFont
                inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText

                QfToolButton {
                    id: scanUrlButton
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    bgcolor: "transparent"
                    iconSource: Theme.getThemeVectorIcon("ic_qr_code_black_24dp")
                    iconColor: Theme.mainTextColor
                    onClicked: plugin.scanInstallUrl()
                }
            }
        }

        onAccepted: plugin.installFromLink(urlInput.text)
    }
    QfDialog {
        id: uninstallDialog
        Material.accent: plugin._accentColor
        parent: mainWindow.contentItem
        title: qsTr("Uninstall plugin")
        standardButtons: Dialog.Yes | Dialog.Cancel
        closePolicy: Popup.CloseOnEscape
        width: Math.min(mainWindow.width - 40, 480)

        property string pid: ""
        property string pname: ""

        Column {
            width: uninstallDialog.availableWidth

            Label {
                width: parent.width
                text: qsTr("Uninstall %1? Its settings stay in QField, so they come back if it is installed again.").arg(uninstallDialog.pname)
                font: Theme.defaultFont
                color: Theme.mainTextColor
                wrapMode: Text.WordWrap
            }
        }

        onAccepted: plugin.uninstallPlugin(pid)
    }
    Dialog {
        id: linkDialog
        Material.accent: plugin._accentColor
        parent: mainWindow.contentItem
        title: qsTr("Install link")
        standardButtons: Dialog.Close
        closePolicy: Popup.CloseOnEscape
        modal: true
        anchors.centerIn: parent
        width: Math.min(parent.width - 20, 560)
        height: Math.min(implicitHeight, parent.height - Theme.popupScreenEdgeVerticalMargin * 2)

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