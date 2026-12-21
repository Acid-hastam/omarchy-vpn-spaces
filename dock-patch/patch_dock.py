#!/usr/bin/env python3
"""Idempotently patch a cloned Omarchy dock plugin with dynamic VPN namespace buttons."""

from __future__ import annotations

import os
import re
import shutil
import sys
from pathlib import Path

MARKER = "// omarchy-vpn-spaces-managed"
TARGETS = ("Dock.qml", "AppGrid.qml", "DockWindow.qml")
TESTED_OMARCHY_PREFIX = "4."


def read_omarchy_version(omarchy_path: Path) -> str:
    vf = omarchy_path / "version"
    if vf.is_file():
        return vf.read_text(encoding="utf-8", errors="ignore").strip()
    return "unknown"


def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count == 1:
        return text.replace(old, new, 1)
    if count > 1:
        raise RuntimeError(f"Expected 1 occurrence for {label}, found {count} (Omarchy update changed layout)")
    # Flexible whitespace fallback: match token sequence with arbitrary horizontal/newline whitespace
    escaped_parts = [re.escape(part) for part in old.split()]
    if escaped_parts:
        pattern = r"\s+".join(escaped_parts)
        matches = list(re.finditer(pattern, text))
        if len(matches) == 1:
            m = matches[0]
            return text[: m.start()] + new + text[m.end() :]
        raise RuntimeError(
            f"Expected 1 occurrence for {label}, found 0 exact and {len(matches)} flexible matches "
            "(Omarchy dock QML may have changed — run 'omarchy-vpn-spaces doctor' after updating)"
        )
    raise RuntimeError(f"Expected 1 occurrence for {label}, found {count}")


def patch_dock_qml(text: str) -> str:
    text = f"{MARKER}\n{text}"

    text = replace_once(
        text,
        "  readonly property var appLibrary: shell ? shell.appLibrary : null\n"
        "  readonly property var dockConfig: shell && shell.shellConfig && shell.shellConfig.dock ? shell.shellConfig.dock : ({})\n"
        "  readonly property var defaultDockConfig: shell && shell.defaultsConfig && shell.defaultsConfig.dock ? shell.defaultsConfig.dock : ({})",
        "  LocalAppLibrary { id: localAppLibrary }\n"
        "  readonly property var appLibrary: (shell && shell.appLibrary) ? shell.appLibrary : localAppLibrary\n"
        "  property var localShellConfig: ({})\n"
        "  property var localDefaultsConfig: ({})\n"
        "  readonly property string vpnProfilesPath: (Quickshell.env(\"XDG_CONFIG_HOME\") || (Quickshell.env(\"HOME\") + \"/.config\")) + \"/omarchy/vpn-spaces/profiles.json\"\n"
        "  readonly property string vpnPinsPath: (Quickshell.env(\"XDG_STATE_HOME\") || (Quickshell.env(\"HOME\") + \"/.local/state\")) + \"/omarchy/dock-vpn-pins.json\"\n"
        "  property var vpnProfiles: []\n"
        "  property var vpnPinnedModes: ({})\n"
        "\n"
        "  FileView {\n"
        "    path: Quickshell.env(\"HOME\") + \"/.config/omarchy/shell.json\"\n"
        "    watchChanges: true\n"
        "    preload: true\n"
        "    printErrors: false\n"
        "    onLoaded: {\n"
        "      try {\n"
        "        var parsed = JSON.parse(String(text() || \"{}\"))\n"
        "        if (parsed && typeof parsed === \"object\") root.localShellConfig = parsed\n"
        "      } catch (e) {}\n"
        "    }\n"
        "    onFileChanged: reload()\n"
        "  }\n"
        "\n"
        "  FileView {\n"
        "    path: (Quickshell.env(\"OMARCHY_PATH\") || \"/usr/share/omarchy\") + \"/config/omarchy/shell.json\"\n"
        "    preload: true\n"
        "    printErrors: false\n"
        "    onLoaded: {\n"
        "      try {\n"
        "        var parsed = JSON.parse(String(text() || \"{}\"))\n"
        "        if (parsed && typeof parsed === \"object\") root.localDefaultsConfig = parsed\n"
        "      } catch (e) {}\n"
        "    }\n"
        "  }\n"
        "\n"
        "  FileView {\n"
        "    path: root.vpnProfilesPath\n"
        "    watchChanges: true\n"
        "    preload: true\n"
        "    printErrors: false\n"
        "    onLoaded: root.loadVpnProfiles(text())\n"
        "    onFileChanged: reload()\n"
        "    onLoadFailed: root.vpnProfiles = []\n"
        "  }\n"
        "\n"
        "  FileView {\n"
        "    path: root.vpnPinsPath\n"
        "    watchChanges: true\n"
        "    preload: true\n"
        "    printErrors: false\n"
        "    onLoaded: root.loadVpnPins(text())\n"
        "    onFileChanged: reload()\n"
        "    onLoadFailed: root.vpnPinnedModes = ({})\n"
        "  }\n"
        "\n"
        "  function loadVpnProfiles(rawText) {\n"
        "    try {\n"
        "      var parsed = JSON.parse(String(rawText || \"[]\"))\n"
        "      if (Array.isArray(parsed)) {\n"
        "        root.vpnProfiles = parsed.filter(function(p) { return p && p.id && p.profile })\n"
        "        return\n"
        "      }\n"
        "    } catch (e) {}\n"
        "    root.vpnProfiles = []\n"
        "  }\n"
        "\n"
        "  function profileSlugForMode(mode) {\n"
        "    var m = String(mode || \"\")\n"
        "    if (!m || m === \"novpn\") return \"\"\n"
        "    for (var i = 0; i < root.vpnProfiles.length; i++) {\n"
        "      if (root.vpnProfiles[i].id === m || root.vpnProfiles[i].profile === m) return String(root.vpnProfiles[i].profile)\n"
        "    }\n"
        "    if (m.indexOf(\"vpn-\") === 0) return m.slice(4)\n"
        "    return \"\"\n"
        "  }\n"
        "\n"
        "  function modeIdForSlug(slug) {\n"
        "    var s = String(slug || \"\")\n"
        "    if (!s || s === \"novpn\") return \"\"\n"
        "    for (var i = 0; i < root.vpnProfiles.length; i++) {\n"
        "      if (root.vpnProfiles[i].profile === s || root.vpnProfiles[i].id === s) return String(root.vpnProfiles[i].id)\n"
        "    }\n"
        "    return s.indexOf(\"vpn-\") === 0 ? s : (\"vpn-\" + s)\n"
        "  }\n"
        "\n"
        "  function loadVpnPins(rawText) {\n"
        "    try {\n"
        "      var parsed = JSON.parse(String(rawText || \"{}\"))\n"
        "      var map = ({})\n"
        "      if (parsed && typeof parsed === \"object\" && !Array.isArray(parsed)) {\n"
        "        for (var key in parsed) {\n"
        "          var slug = root.profileSlugForMode(parsed[key])\n"
        "          if (key && slug) map[String(key)] = root.modeIdForSlug(slug)\n"
        "        }\n"
        "        root.vpnPinnedModes = map\n"
        "        return\n"
        "      }\n"
        "    } catch (e) {}\n"
        "    root.vpnPinnedModes = ({})\n"
        "  }\n"
        "\n"
        "  function saveVpnPins(nextMap) {\n"
        "    root.vpnPinnedModes = nextMap\n"
        "    var json = JSON.stringify(nextMap) + \"\\n\"\n"
        "    Util.execArgv([\"bash\", \"-c\", 'mkdir -p \"$(dirname \"$1\")\" && printf \"%s\" \"$2\" > \"$1\"', \"bash\", root.vpnPinsPath, json])\n"
        "  }\n"
        "\n"
        "  function vpnModeForPin(key) {\n"
        "    var k = String(key || \"\")\n"
        "    if (!k) return \"\"\n"
        "    var map = root.vpnPinnedModes || ({})\n"
        "    return String(map[k] || map[k + \".desktop\"] || \"\")\n"
        "  }\n"
        "\n"
        "  function isVpnPinned(key) {\n"
        "    return root.vpnModeForPin(key) !== \"\"\n"
        "  }\n"
        "\n"
        "  function setVpnPinned(key, mode) {\n"
        "    var k = String(key || \"\")\n"
        "    if (!k) return\n"
        "    var slug = root.profileSlugForMode(mode)\n"
        "    var next = ({})\n"
        "    var current = root.vpnPinnedModes || ({})\n"
        "    for (var existing in current) {\n"
        "      if (existing !== k && existing !== k + \".desktop\") next[existing] = current[existing]\n"
        "    }\n"
        "    if (slug) next[k] = root.modeIdForSlug(slug)\n"
        "    root.saveVpnPins(next)\n"
        "  }\n"
        "\n"
        "  readonly property var dockConfig: (shell && shell.shellConfig && shell.shellConfig.dock)\n"
        "    ? shell.shellConfig.dock\n"
        "    : (localShellConfig && localShellConfig.dock ? localShellConfig.dock : ({}))\n"
        "  readonly property var defaultDockConfig: (shell && shell.defaultsConfig && shell.defaultsConfig.dock)\n"
        "    ? shell.defaultsConfig.dock\n"
        "    : (localDefaultsConfig && localDefaultsConfig.dock ? localDefaultsConfig.dock : ({}))",
        "Dock.qml config & VPN helpers",
    )

    text = replace_once(
        text,
        "  function entryForAppId(appId) {\n"
        "    var entry = DesktopEntries.heuristicLookup(appId)\n"
        "    if (entry) return entry\n"
        "    var id = DockModel.claimingEntryId(appId, root.terminalEntries) || DockModel.webAppEntryId(appId, root.webAppEntries)\n"
        "    return id ? DesktopEntries.byId(id) : null\n"
        "  }\n"
        "\n"
        "  // A pinned app that is not installed has nothing to launch, so it is left\n"
        "  // out until it is. Windows are matched to the desktop entry that claims them.\n"
        "  readonly property var items: {\n"
        "    var appsRevision = DesktopEntries.applications.values.length\n"
        "    var pinned = (root.pendingPins || DockModel.pinnedIds(dockConfig, defaultDockConfig)).filter(function(id) {\n"
        "      return !!DesktopEntries.byId(id)\n"
        "    })",
        "  function resolveDesktopEntry(id) {\n"
        "    var key = String(id || \"\")\n"
        "    if (!key) return null\n"
        "    return DesktopEntries.byId(key) || DesktopEntries.byId(key + \".desktop\") || null\n"
        "  }\n"
        "\n"
        "  function normalizePinnedKey(id) {\n"
        "    var entry = root.resolveDesktopEntry(id)\n"
        "    return entry ? String(entry.id || id) : String(id || \"\")\n"
        "  }\n"
        "\n"
        "  function entryForAppId(appId) {\n"
        "    var entry = DesktopEntries.heuristicLookup(appId)\n"
        "    if (entry) return entry\n"
        "    var id = DockModel.claimingEntryId(appId, root.terminalEntries) || DockModel.webAppEntryId(appId, root.webAppEntries)\n"
        "    return id ? root.resolveDesktopEntry(id) : null\n"
        "  }\n"
        "\n"
        "  // A pinned app that is not installed has nothing to launch, so it is left\n"
        "  // out until it is. Windows are matched to the desktop entry that claims them.\n"
        "  readonly property var items: {\n"
        "    var appsRevision = DesktopEntries.applications.values.length\n"
        "    var rawPinned = root.pendingPins || DockModel.pinnedIds(dockConfig, defaultDockConfig)\n"
        "    var pinned = []\n"
        "    for (var pi = 0; pi < rawPinned.length; pi++) {\n"
        "      var resolved = root.resolveDesktopEntry(rawPinned[pi])\n"
        "      if (resolved) pinned.push(String(resolved.id))\n"
        "    }",
        "Dock.qml desktop ID resolution",
    )

    text = replace_once(
        text,
        "  function entryFor(item) {\n"
        "    return item ? DesktopEntries.byId(item.key) : null\n"
        "  }",
        "  function entryFor(item) {\n"
        "    return item ? root.resolveDesktopEntry(item.key) : null\n"
        "  }",
        "Dock.qml entryFor",
    )

    text = replace_once(
        text,
        "  function launchEntry(entry) {\n"
        "    if (entry && root.appLibrary) root.appLibrary.launch(entry.id, entry.name)\n"
        "  }",
        "  function launchEntry(entry) {\n"
        "    if (!entry) return\n"
        "    var key = String(entry.id || \"\")\n"
        "    var slug = root.profileSlugForMode(root.vpnModeForPin(key))\n"
        "    if (slug) {\n"
        "      Util.execArgv([\"/usr/local/bin/vpn-launch\", \"--profile\", slug, key])\n"
        "      return\n"
        "    }\n"
        "    root.launchDirect(entry)\n"
        "  }\n"
        "\n"
        "  function launchDirect(entry) {\n"
        "    if (entry && root.appLibrary) root.appLibrary.launch(entry.id, entry.name)\n"
        "  }",
        "Dock.qml launchEntry",
    )

    text = replace_once(
        text,
        "  readonly property var pinnedKeys: root.pendingPins || DockModel.pinnedIds(root.dockConfig, root.defaultDockConfig)",
        "  readonly property var pinnedKeys: {\n"
        "    var raw = root.pendingPins || DockModel.pinnedIds(root.dockConfig, root.defaultDockConfig)\n"
        "    var out = []\n"
        "    for (var i = 0; i < raw.length; i++) out.push(root.normalizePinnedKey(raw[i]))\n"
        "    return out\n"
        "  }",
        "Dock.qml pinnedKeys",
    )

    text = replace_once(
        text,
        "  function setPinned(key, pinned) {\n"
        "    if (!key) return\n"
        "    if (pinned) {\n"
        "      root.placeAt(key, root.shownKeys().length)\n"
        "    } else {\n"
        "      root.pendingPins = root.pinnedKeys.filter(function(other) { return other !== key })\n"
        "      Util.execDetached(\"omarchy-dock unpin \" + Util.shellQuote(key))\n"
        "    }\n"
        "  }",
        "  function setPinned(key, pinned) {\n"
        "    root.setPinnedWithVpn(key, pinned, undefined)\n"
        "  }\n"
        "\n"
        "  function setPinnedWithVpn(key, pinned, vpnMode) {\n"
        "    if (!key) return\n"
        "    if (pinned) {\n"
        "      if (vpnMode !== undefined) root.setVpnPinned(key, vpnMode)\n"
        "      root.placeAt(key, root.shownKeys().length)\n"
        "    } else {\n"
        "      root.setVpnPinned(key, \"\")\n"
        "      root.pendingPins = root.pinnedKeys.filter(function(other) { return other !== key })\n"
        "      Util.execDetached(\"omarchy-dock unpin \" + Util.shellQuote(key))\n"
        "    }\n"
        "  }",
        "Dock.qml setPinnedWithVpn",
    )

    text = replace_once(
        text,
        "  function dropExternalDrag(screen, x, y, key) {\n"
        "    var target = root.dockOn(screen)\n"
        "    if (target) target.dropExternalDrag(x, y, key)\n"
        "    root.endExternalDrag()\n"
        "  }",
        "  function dropExternalDrag(screen, x, y, key, vpnMode) {\n"
        "    if (vpnMode !== undefined) root.setVpnPinned(key, vpnMode)\n"
        "    var target = root.dockOn(screen)\n"
        "    if (target) target.dropExternalDrag(x, y, key)\n"
        "    root.endExternalDrag()\n"
        "  }",
        "Dock.qml dropExternalDrag",
    )
    return text


def patch_appgrid_qml(text: str) -> str:
    text = f"{MARKER}\n{text}"

    text = replace_once(
        text,
        "  property string filterText: \"\"\n"
        "  property int selectedIndex: 0\n"
        "  property var apps: []",
        "  property string filterText: \"\"\n"
        "  property int selectedIndex: 0\n"
        "  property var apps: []\n"
        "  property string launchMode: \"novpn\"\n"
        "  readonly property var vpnProfiles: root.dock && Array.isArray(root.dock.vpnProfiles) ? root.dock.vpnProfiles : []\n"
        "  readonly property var routeOptions: {\n"
        "    var opts = [{ value: \"novpn\", label: \"No VPN\", icon: \"󰖟\", tooltip: \"Direct (No VPN) — Tab to cycle\" }]\n"
        "    for (var i = 0; i < root.vpnProfiles.length; i++) {\n"
        "      var p = root.vpnProfiles[i]\n"
        "      opts.push({ value: String(p.id), label: String(p.label || p.id), icon: \"󰖂\", tooltip: String(p.menuLabel || p.label || p.id) + \" — Tab to cycle\" })\n"
        "    }\n"
        "    return opts\n"
        "  }",
        "AppGrid.qml routeOptions",
    )

    text = replace_once(
        text,
        "  function dropDrag() {\n"
        "    var entry = root.dragEntry\n"
        "    if (entry && root.dock) root.dock.dropExternalDrag(panel.screen, root.dragPoint.x, root.dragPoint.y, String(entry.id || \"\"))\n"
        "    root.close()\n"
        "  }",
        "  function dropDrag() {\n"
        "    var entry = root.dragEntry\n"
        "    if (entry && root.dock) root.dock.dropExternalDrag(panel.screen, root.dragPoint.x, root.dragPoint.y, String(entry.id || \"\"), root.launchMode)\n"
        "    root.close()\n"
        "  }",
        "AppGrid.qml dropDrag",
    )

    text = replace_once(
        text,
        "  function launch(index) {\n"
        "    var entry = root.apps[index]\n"
        "    if (!entry || !root.appLibrary) return\n"
        "    root.close()\n"
        "    if (root.dock) root.dock.launchEntry(entry)\n"
        "    else root.appLibrary.launch(entry.id, root.appLibrary.entryName(entry))\n"
        "  }",
        "  function toggleLaunchMode() {\n"
        "    var opts = root.routeOptions\n"
        "    if (!opts || opts.length === 0) { root.launchMode = \"novpn\"; return }\n"
        "    var idx = -1\n"
        "    for (var i = 0; i < opts.length; i++) {\n"
        "      if (opts[i].value === root.launchMode) { idx = i; break }\n"
        "    }\n"
        "    root.launchMode = String(opts[(idx + 1) % opts.length].value)\n"
        "  }\n"
        "\n"
        "  function launchEntryWithMode(entry, mode) {\n"
        "    if (!entry || !root.appLibrary) return\n"
        "    var name = root.appLibrary.entryName(entry)\n"
        "    var slug = root.dock && typeof root.dock.profileSlugForMode === \"function\"\n"
        "      ? root.dock.profileSlugForMode(mode) : \"\"\n"
        "    if (slug) {\n"
        "      root.appLibrary.beginLaunchFeedback(name)\n"
        "      Util.execArgv([\"/usr/local/bin/vpn-launch\", \"--profile\", slug, String(entry.id)])\n"
        "      return\n"
        "    }\n"
        "    if (root.dock) root.dock.launchDirect(entry)\n"
        "    else root.appLibrary.launch(entry.id, name)\n"
        "  }\n"
        "\n"
        "  function launch(index) {\n"
        "    var entry = root.apps[index]\n"
        "    if (!entry || !root.appLibrary) return\n"
        "    var mode = root.launchMode\n"
        "    root.close()\n"
        "    root.launchEntryWithMode(entry, mode)\n"
        "  }",
        "AppGrid.qml launchEntryWithMode",
    )

    text = replace_once(
        text,
        "          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {\n"
        "            root.launch(root.selectedIndex)\n"
        "          } else if (event.text && event.text.length === 1 && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127) {",
        "          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {\n"
        "            root.launch(root.selectedIndex)\n"
        "          } else if (event.key === Qt.Key_Tab || ((event.modifiers & Qt.AltModifier) && event.key === Qt.Key_V)) {\n"
        "            root.toggleLaunchMode()\n"
        "          } else if (event.text && event.text.length === 1 && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127) {",
        "AppGrid.qml Tab/Alt+V hotkey",
    )

    text = replace_once(
        text,
        "        Rectangle {\n"
        "          x: root.cellGutter\n"
        "          width: parent.width - root.cellGutter * 2\n"
        "          height: root.headerHeight\n"
        "          radius: Style.cornerRadius\n"
        "          color: Util.alpha(Commons.Color.menu.text, 0.06)\n"
        "\n"
        "          Text {\n"
        "            anchors.left: parent.left\n"
        "            anchors.right: parent.right\n"
        "            anchors.leftMargin: Style.spacing.controlPaddingX\n"
        "            anchors.rightMargin: Style.spacing.controlPaddingX\n"
        "            anchors.verticalCenter: parent.verticalCenter\n"
        "            textFormat: Text.PlainText\n"
        "            text: root.filterText || Commons.I18n.t(\"dock.searchApps\")\n"
        "            color: Commons.Color.menu.text\n"
        "            opacity: root.filterText ? 1 : 0.58\n"
        "            font.family: Style.font.menuFamily\n"
        "            font.pixelSize: Style.font.heading\n"
        "            elide: Text.ElideRight\n"
        "          }\n"
        "        }",
        "        Row {\n"
        "          x: root.cellGutter\n"
        "          width: parent.width - root.cellGutter * 2\n"
        "          height: root.headerHeight\n"
        "          spacing: Style.spacing.md\n"
        "\n"
        "          Rectangle {\n"
        "            width: Math.max(Style.space(160), parent.width - routeGroup.width - parent.spacing)\n"
        "            height: root.headerHeight\n"
        "            radius: Style.cornerRadius\n"
        "            color: Util.alpha(Commons.Color.menu.text, 0.06)\n"
        "\n"
        "            Text {\n"
        "              anchors.left: parent.left\n"
        "              anchors.right: parent.right\n"
        "              anchors.leftMargin: Style.spacing.controlPaddingX\n"
        "              anchors.rightMargin: Style.spacing.controlPaddingX\n"
        "              anchors.verticalCenter: parent.verticalCenter\n"
        "              textFormat: Text.PlainText\n"
        "              text: root.filterText || Commons.I18n.t(\"dock.searchApps\")\n"
        "              color: Commons.Color.menu.text\n"
        "              opacity: root.filterText ? 1 : 0.58\n"
        "              font.family: Style.font.menuFamily\n"
        "              font.pixelSize: Style.font.heading\n"
        "              elide: Text.ElideRight\n"
        "            }\n"
        "          }\n"
        "\n"
        "          ButtonGroup {\n"
        "            id: routeGroup\n"
        "            y: Math.round((parent.height - height) / 2)\n"
        "            focusable: false\n"
        "            foreground: Commons.Color.menu.text\n"
        "            fontFamily: Style.font.menuFamily\n"
        "            fontSize: Style.font.body\n"
        "            value: root.launchMode\n"
        "            options: root.routeOptions\n"
        "            onChanged: function(value) {\n"
        "              root.launchMode = value\n"
        "              Qt.callLater(function() { keyCatcher.forceActiveFocus() })\n"
        "            }\n"
        "          }\n"
        "        }",
        "AppGrid.qml header ButtonGroup",
    )

    text = replace_once(
        text,
        "        MenuRow {\n"
        "          text: Commons.I18n.t(\"dock.open\")\n"
        "          onTriggered: {\n"
        "            var entry = menu.entry\n"
        "            root.close()\n"
        "            if (entry && root.dock) root.dock.launchEntry(entry)\n"
        "            else if (entry && root.appLibrary) root.appLibrary.launch(entry.id, root.appLibrary.entryName(entry))\n"
        "          }\n"
        "        }\n"
        "\n"
        "        MenuRow {\n"
        "          visible: !!root.dock\n"
        "          text: menu.pinned ? Commons.I18n.t(\"dock.removeFromDock\") : Commons.I18n.t(\"dock.keepInDock\")\n"
        "          onTriggered: {\n"
        "            if (root.dock && menu.entry) root.dock.setPinned(String(menu.entry.id || \"\"), !menu.pinned)\n"
        "            root.menuEntry = null\n"
        "          }\n"
        "        }",
        "        Repeater {\n"
        "          model: root.routeOptions\n"
        "          delegate: MenuRow {\n"
        "            required property var modelData\n"
        "            text: \"Open (\" + String(modelData.label) + \")\"\n"
        "            onTriggered: {\n"
        "              var entry = menu.entry\n"
        "              var mode = String(modelData.value)\n"
        "              root.close()\n"
        "              root.launchEntryWithMode(entry, mode)\n"
        "            }\n"
        "          }\n"
        "        }\n"
        "\n"
        "        MenuRow {\n"
        "          visible: !!root.dock\n"
        "          text: menu.pinned ? Commons.I18n.t(\"dock.removeFromDock\") : Commons.I18n.t(\"dock.keepInDock\")\n"
        "          onTriggered: {\n"
        "            if (root.dock && menu.entry) {\n"
        "              var key = String(menu.entry.id || \"\")\n"
        "              if (typeof root.dock.setPinnedWithVpn === \"function\")\n"
        "                root.dock.setPinnedWithVpn(key, !menu.pinned, root.launchMode)\n"
        "              else\n"
        "                root.dock.setPinned(key, !menu.pinned)\n"
        "            }\n"
        "            root.menuEntry = null\n"
        "          }\n"
        "        }",
        "AppGrid.qml context menu",
    )
    return text


def patch_dockwindow_qml(text: str) -> str:
    text = f"{MARKER}\n{text}"

    text = replace_once(
        text,
        "      PopupMenuRow {\n"
        "        visible: menu.hasEntry\n"
        "        text: menu.item && menu.item.pinned ? Commons.I18n.t(\"dock.removeFromDock\") : Commons.I18n.t(\"dock.keepInDock\")\n"
        "        onTriggered: {\n"
        "          window.dock.setPinned(menu.item.key, !menu.item.pinned)\n"
        "          window.closeMenu()\n"
        "        }\n"
        "      }",
        "      PopupMenuRow {\n"
        "        visible: menu.hasEntry\n"
        "        text: menu.item && menu.item.pinned ? Commons.I18n.t(\"dock.removeFromDock\") : Commons.I18n.t(\"dock.keepInDock\")\n"
        "        onTriggered: {\n"
        "          window.dock.setPinned(menu.item.key, !menu.item.pinned)\n"
        "          window.closeMenu()\n"
        "        }\n"
        "      }\n"
        "\n"
        "      Repeater {\n"
        "        model: window.dock && Array.isArray(window.dock.vpnProfiles) ? window.dock.vpnProfiles : []\n"
        "        delegate: PopupMenuRow {\n"
        "          required property var modelData\n"
        "          visible: menu.hasEntry && !!menu.item && !!menu.item.pinned\n"
        "          text: String(modelData.menuLabel || modelData.label || modelData.id)\n"
        "          checked: !!menu.item && !!window.dock && window.dock.vpnModeForPin(menu.item.key) === String(modelData.id)\n"
        "          onTriggered: {\n"
        "            if (menu.item && window.dock) {\n"
        "              var next = window.dock.vpnModeForPin(menu.item.key) === String(modelData.id) ? \"\" : String(modelData.id)\n"
        "              window.dock.setVpnPinned(menu.item.key, next)\n"
        "            }\n"
        "            window.closeMenu()\n"
        "          }\n"
        "        }\n"
        "      }",
        "DockWindow.qml context menu",
    )
    return text


def apply_patch(plugin_dir: Path, omarchy_path: Path, check_only: bool = False) -> None:
    omarchy_ver = read_omarchy_version(omarchy_path)
    if omarchy_ver != "unknown" and not omarchy_ver.startswith(TESTED_OMARCHY_PREFIX):
        print(
            f"[WARN] Omarchy version '{omarchy_ver}' differs from tested '{TESTED_OMARCHY_PREFIX}x' line.",
            file=sys.stderr,
        )

    app_search_js = omarchy_path / "shell" / "services" / "AppSearch.js"
    if not check_only and not app_search_js.is_file():
        raise FileNotFoundError(f"Missing required Omarchy file: {app_search_js}")

    local_lib = Path(__file__).resolve().parent / "LocalAppLibrary.qml"
    if not check_only and not local_lib.is_file():
        raise FileNotFoundError(f"Missing helper file: {local_lib}")

    backup_dir = plugin_dir / ".vpn-spaces-backup"
    patchers = {
        "Dock.qml": patch_dock_qml,
        "AppGrid.qml": patch_appgrid_qml,
        "DockWindow.qml": patch_dockwindow_qml,
    }

    # Build ALL patched outputs in memory first so a failure never leaves half-patched files.
    sources: dict[str, str] = {}
    patched_outputs: dict[str, str] = {}
    for fname, fn in patchers.items():
        fpath = plugin_dir / fname
        if not fpath.is_file():
            raise FileNotFoundError(f"Missing {fpath}")
        bpath = backup_dir / fname
        if bpath.is_file():
            source = bpath.read_text(encoding="utf-8")
        else:
            source = fpath.read_text(encoding="utf-8")
            if source.startswith(MARKER):
                raise RuntimeError(
                    f"{fpath} is already patched without a clean backup in {backup_dir}. "
                    "Re-clone omarchy.dock or restore originals first."
                )
        sources[fname] = source
        patched_outputs[fname] = fn(source)

    if check_only:
        print(f"OK: patch_dock.py matches all anchors in {plugin_dir} (Omarchy {omarchy_ver}).")
        return

    backup_dir.mkdir(parents=True, exist_ok=True)
    for fname, source in sources.items():
        bpath = backup_dir / fname
        if not bpath.is_file():
            bpath.write_text(source, encoding="utf-8")

    shutil.copy2(app_search_js, plugin_dir / "AppSearch.js")
    shutil.copy2(local_lib, plugin_dir / "LocalAppLibrary.qml")

    for fname, patched in patched_outputs.items():
        tmp_path = plugin_dir / f".{fname}.vpn-tmp"
        tmp_path.write_text(patched, encoding="utf-8")
        os.replace(tmp_path, plugin_dir / fname)


def restore_patch(plugin_dir: Path) -> None:
    backup_dir = plugin_dir / ".vpn-spaces-backup"
    if not backup_dir.is_dir():
        return
    for fname in TARGETS:
        bpath = backup_dir / fname
        if bpath.is_file():
            shutil.copy2(bpath, plugin_dir / fname)
    for extra in ("AppSearch.js", "LocalAppLibrary.qml"):
        epath = plugin_dir / extra
        if epath.is_file():
            epath.unlink()
    shutil.rmtree(backup_dir, ignore_errors=True)


def main() -> int:
    if len(sys.argv) < 2 or sys.argv[1] in {"-h", "--help"}:
        print("Usage: patch_dock.py [--restore|--check|--dry-run] <dock-plugin-dir> [omarchy-path]", file=sys.stderr)
        return 1

    restore = False
    check_only = False
    args = sys.argv[1:]
    if args[0] == "--restore":
        restore = True
        args = args[1:]
    elif args[0] in {"--check", "--dry-run"}:
        check_only = True
        args = args[1:]

    if not args:
        print("Missing <dock-plugin-dir>", file=sys.stderr)
        return 1

    plugin_dir = Path(args[0]).expanduser().resolve()
    omarchy_path = Path(args[1] if len(args) > 1 else os.environ.get("OMARCHY_PATH", "/usr/share/omarchy")).resolve()

    if restore:
        restore_patch(plugin_dir)
        return 0

    try:
        apply_patch(plugin_dir, omarchy_path, check_only=check_only)
    except Exception as exc:
        print(f"[ERROR] {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
