import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "AppSearch.js" as AppSearch

// Self-contained desktop-application library for cloned dock plugin.
// Used when the scoped PluginShellApi does not expose shell.appLibrary.
Item {
  id: root

  readonly property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  readonly property string home: Quickshell.env("HOME")
  readonly property string userIconsPath: (Quickshell.env("XDG_DATA_HOME") || home + "/.local/share") + "/icons/"

  property var configuredHiddenEntryIds: ({})
  property var desktopHiddenEntryIds: ({})
  property var dockClickModes: ({})
  property var iconIndex: ({})
  property var pendingIconIndex: ({})
  property bool iconRescanQueued: false
  property bool desktopEntryRescanQueued: false
  property int themeRevision: 0
  property string lastLinksRevision: ""
  property bool iconsRevisionInitialized: false
  property var versions: ({})
  property var pendingVersions: ({})

  signal appsChanged()
  signal removalNeedsTerminal()

  function entryName(entry) {
    return AppSearch.entryName(entry)
  }

  function entrySubtext(entry) {
    return AppSearch.entrySubtext(entry)
  }

  function isHiddenEntry(entry) {
    var id = String((entry && entry.id) || "")
    return root.configuredHiddenEntryIds[id] === true || root.desktopHiddenEntryIds[id] === true
  }

  function sortedEntries(query) {
    var values = DesktopEntries.applications.values || []
    return AppSearch.sortedEntries(values, query, function(entry) { return root.isHiddenEntry(entry) })
  }

  function iconSource(icon) {
    var revision = root.themeRevision
    function indexedUrl(name) {
      var path = root.iconIndex && Object.prototype.hasOwnProperty.call(root.iconIndex, name) ? root.iconIndex[name] : ""
      return path ? Util.fileUrl(path) + (path.indexOf(root.userIconsPath) === 0 ? "?theme=" + revision : "") : ""
    }
    function lookup(name) {
      var value = String(name || "")
      if (value.length === 0) return ""
      if (value.indexOf("file://") === 0 || value.indexOf("image://") === 0) return value
      if (value.charAt(0) === "/") return Util.fileUrl(value)
      var found = indexedUrl(value)
      if (found) return found
      return Quickshell.iconPath(value, true)
    }
    var candidates = Array.isArray(icon) ? icon : [icon]
    for (var i = 0; i < candidates.length; i++) {
      var resolved = lookup(candidates[i])
      if (resolved.length > 0) return resolved
    }
    return indexedUrl("application-x-executable") || Quickshell.iconPath("application-x-executable", true)
  }

  function refreshIcons() {
    if (iconIndexScan.running) root.iconRescanQueued = true
    else iconIndexScan.running = true
  }

  function refreshDesktopEntries() {
    if (desktopEntryScan.running) root.desktopEntryRescanQueued = true
    else desktopEntryScan.running = true
  }

  function refreshVersions() {
    if (!versionScan.running) versionScan.running = true
  }

  function version(entry) {
    return String(root.versions[String((entry && entry.id) || "")] || "")
  }

  function beginLaunchFeedback(name) {
  }

  function terminalCommand(entry) {
    if (!entry || !entry.runInTerminal) return []
    return (entry.command || []).filter(function(word) { return !/^%[a-zA-Z]$/.test(String(word)) })
  }

  function launch(desktopId, name) {
    var id = String(desktopId || "")
    if (!id) return
    var entry = DesktopEntries.byId(id) || DesktopEntries.byId(id + ".desktop")
    var command = root.terminalCommand(entry)
    if (command.length > 0) {
      Util.execArgv(["omarchy-launch-tui"].concat(command))
      return
    }
    Util.execArgv(["uwsm-app", "--", "gtk-launch", "--", id + ".desktop"])
  }

  function remove(desktopId, name) {
    var id = String(desktopId || "")
    if (!id) return
    removal.createObject(root, {
      command: ["bash", "-lc", 'exec "$@"', "bash", root.omarchyPath + "/bin/omarchy-remove-launcher-entry", id, String(name || id)],
      running: true
    })
  }

  function normalizeDesktopId(id) {
    var value = String(id || "").trim()
    if (value.slice(-8) === ".desktop") value = value.slice(0, -8)
    return value
  }

  function loadConfiguredHides(rawText) {
    var next = ({})
    var lines = String(rawText || "").split(/\n/)
    for (var i = 0; i < lines.length; i++) {
      var id = root.normalizeDesktopId(lines[i])
      if (id.length > 0) next[id] = true
    }
    root.configuredHiddenEntryIds = next
    root.appsChanged()
  }

  function loadDesktopEntryScan(rawText) {
    var hidden = ({})
    var dockClicks = ({})
    var lines = String(rawText || "").split(/\n/)
    for (var i = 0; i < lines.length; i++) {
      var fields = lines[i].split("\t")
      var id = root.normalizeDesktopId(fields[fields.length - 1])
      if (id.length === 0) continue
      if (fields[0] === "hidden") hidden[id] = true
      else if (fields[0] === "dock-click") dockClicks[id] = fields[1]
    }
    root.desktopHiddenEntryIds = hidden
    root.dockClickModes = dockClicks
    root.appsChanged()
  }

  function dockClickMode(desktopId) {
    return root.dockClickModes[root.normalizeDesktopId(desktopId)] || ""
  }

  function iconIndexScanCommand() {
    return [
      'dirs=("$HOME/.icons" "${XDG_DATA_HOME:-$HOME/.local/share}/icons");',
      'IFS=":" read -ra xdg_dirs <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}";',
      'for d in "${xdg_dirs[@]}"; do [[ -n $d ]] && dirs+=("$d/icons"); done;',
      '{',
      '  for base in "${dirs[@]}"; do',
      '    [[ -d $base ]] && find "$base" \\( \\( -path "*/apps/*" -o -path "*/devices/*" \\) \\( -name "*.svg" -o -name "*.png" \\) -o \\( -path "*/mimetypes/*" -name "application-x-executable.png" \\) \\) 2>/dev/null;',
      '    echo;',
      '  done;',
      '  find /usr/share/pixmaps -maxdepth 1 \\( -name "*.svg" -o -name "*.png" \\) 2>/dev/null;',
      '} | awk \'',
      '!length { dir++; next }',
      '{',
      '  name = $0; sub(/^.*\\//, "", name); sub(/\\.[^.]+$/, "", name);',
      '  if (!length(name)) next;',
      '  is_png = !/\\.svg$/;',
      '  tier = ($0 ~ /\\/(Adwaita|AdwaitaLegacy|hicolor)\\//) ? 0 : ($0 ~ /\\/HighContrast\\//) ? 2 : 1;',
      '  sz = is_png && match($0, /\\/[0-9]+x[0-9]+[@\\/]/) ? substr($0, RSTART + 1) + 0 : 0;',
      '  if (!(name in best)) {',
      '    order[++count] = name;',
      '    best[name] = $0; best_png[name] = is_png; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = sz;',
      '  } else if (!is_png) {',
      '    if (best_png[name] || (dir == best_dir[name] && tier < best_tier[name])) { best[name] = $0; best_png[name] = 0; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = 0 }',
      '  } else if (best_png[name] && (dir < best_dir[name] || (dir == best_dir[name] && (tier < best_tier[name] || (tier == best_tier[name] && sz > best_sz[name]))))) {',
      '    best[name] = $0; best_png[name] = is_png; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = sz;',
      '  }',
      '}',
      'END {',
      '  for (i = 1; i <= count; i++) if (!best_png[order[i]]) print best[order[i]];',
      '  for (i = 1; i <= count; i++) if (best_png[order[i]]) print best[order[i]];',
      '}\''
    ].join(' ')
  }

  function indexIconLine(path) {
    var value = String(path || "").trim()
    if (value.length === 0) return
    var slash = value.lastIndexOf("/")
    var file = slash >= 0 ? value.slice(slash + 1) : value
    var dot = file.lastIndexOf(".")
    var name = dot > 0 ? file.slice(0, dot) : file
    if (name.length > 0 && root.pendingIconIndex[name] === undefined)
      root.pendingIconIndex[name] = value
  }

  function desktopEntryScanCommand() {
    var desktop = [Quickshell.env("XDG_CURRENT_DESKTOP"), Quickshell.env("XDG_SESSION_DESKTOP"), Quickshell.env("DESKTOP_SESSION")].filter(function(v) { return String(v || "").length > 0 }).join(":")
    var script = root.omarchyPath + "/shell/services/desktop-entries.sh"
    return Util.shellQuote(script) + " " + Util.shellQuote(desktop)
  }

  Component {
    id: removal
    Process {
      stdout: SplitParser {
        onRead: function(line) { if (line === "terminal") root.removalNeedsTerminal() }
      }
      onExited: destroy()
    }
  }

  QtObject {
    id: desktopEntryOutput
    property string text: ""
  }

  Process {
    id: desktopEntryScan
    command: ["bash", "-c", root.desktopEntryScanCommand()]
    stdout: SplitParser { onRead: function(line) { desktopEntryOutput.text += line + "\n" } }
    onStarted: desktopEntryOutput.text = ""
    onExited: {
      root.loadDesktopEntryScan(desktopEntryOutput.text)
      if (root.desktopEntryRescanQueued) {
        root.desktopEntryRescanQueued = false
        running = true
      }
    }
  }

  Process {
    id: iconIndexScan
    command: ["bash", "-c", root.iconIndexScanCommand()]
    stdout: SplitParser { onRead: function(line) { root.indexIconLine(line) } }
    onStarted: root.pendingIconIndex = ({})
    onExited: {
      root.iconIndex = root.pendingIconIndex
      if (root.iconRescanQueued) {
        root.iconRescanQueued = false
        running = true
      }
    }
  }

  Process {
    id: versionScan
    command: [root.omarchyPath + "/bin/omarchy-launch-versions"]
    stdout: SplitParser {
      onRead: function(line) {
        var tab = line.indexOf("\t")
        if (tab > 0) root.pendingVersions[line.slice(0, tab)] = line.slice(tab + 1)
      }
    }
    onStarted: root.pendingVersions = ({})
    onExited: root.versions = root.pendingVersions
  }

  Timer {
    id: iconIndexDebounce
    interval: 750
    onTriggered: root.refreshIcons()
  }

  FileView {
    path: root.home + "/.local/state/omarchy/current/icons.revision"
    watchChanges: true
    preload: true
    printErrors: false
    onFileChanged: reload()
    onLoadFailed: root.iconsRevisionInitialized = true
    onLoaded: {
      var parts = String(text() || "").trim().split(/\s+/)
      var linksRev = parts.length >= 2 ? parts[1] : ""
      if (!root.iconsRevisionInitialized) {
        root.iconsRevisionInitialized = true
        root.lastLinksRevision = linksRev
        return
      }
      root.themeRevision++
      if (linksRev === "" || linksRev !== root.lastLinksRevision || Object.keys(root.iconIndex).length === 0) {
        root.lastLinksRevision = linksRev
        root.refreshIcons()
      }
    }
  }

  FileView {
    path: root.omarchyPath + "/default/omarchy/launcher.hides"
    watchChanges: true
    printErrors: false
    onLoaded: root.loadConfiguredHides(text())
    onFileChanged: reload()
    onLoadFailed: root.loadConfiguredHides("")
  }

  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() {
      root.refreshDesktopEntries()
      iconIndexDebounce.restart()
      root.appsChanged()
    }
  }

  Component.onCompleted: {
    desktopEntryScan.running = true
    iconIndexScan.running = true
  }
}
