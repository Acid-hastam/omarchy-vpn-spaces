import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "__PLUGIN_ID__"
  implicitWidth: root.vertical ? root.barSize : button.implicitWidth
  implicitHeight: root.vertical ? Math.max(root.barSize, button.implicitHeight) : button.implicitHeight

  property bool popupOpen: false
  property var profiles: []
  property var statuses: ({})
  property int activeCount: 0
  property int unknownCount: 0
  property bool probeTimedOut: false

  readonly property int maxProfiles: 16
  readonly property int maxStatusOutputBytes: 65536
  readonly property int perProfileOutputBytes: 4096
  readonly property int perProfileTimeoutSecs: 3
  readonly property int probeDeadlineMs: 6000
  readonly property string profilesPath: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/omarchy/vpn-spaces/profiles.json"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function close() {
    popupOpen = false
  }

  function safeSlug(raw) {
    var s = String(raw || "").trim().toLowerCase()
    return /^[a-z0-9][a-z0-9_-]{0,11}$/.test(s) ? s : ""
  }

  function parseProfiles(rawText) {
    try {
      var parsed = JSON.parse(String(rawText || "[]"))
      if (Array.isArray(parsed)) {
        var clean = []
        for (var i = 0; i < parsed.length && i < root.maxProfiles; i++) {
          var item = parsed[i]
          if (!item || typeof item !== "object") continue
          var slug = safeSlug(item.profile)
          if (!slug) continue
          clean.push({
            profile: slug,
            label: String(item.label || slug).slice(0, 24),
            menuLabel: String(item.menuLabel || item.label || slug).slice(0, 40)
          })
        }
        root.profiles = clean
        root.refreshStatuses()
        return
      }
    } catch (e) {}
    root.profiles = []
    root.statuses = ({})
    root.activeCount = 0
    root.unknownCount = 0
  }

  function markAllUnknown() {
    var nextMap = ({})
    var list = root.profiles || []
    for (var i = 0; i < list.length; i++) {
      nextMap[list[i].profile] = { state: "unknown", up: false, handshake_age_s: -1 }
    }
    root.statuses = nextMap
    root.activeCount = 0
    root.unknownCount = list.length
  }

  function refreshStatuses() {
    if (statusProbe.running) return
    if (!root.profiles || root.profiles.length === 0) {
      root.statuses = ({})
      root.activeCount = 0
      root.unknownCount = 0
      return
    }
    var slugs = []
    for (var i = 0; i < root.profiles.length; i++) slugs.push(root.profiles[i].profile)
    root.probeTimedOut = false
    // Bounded per-profile status probe:
    // - Never assumes a namespace file means a working WireGuard tunnel.
    // - Applies a hard deadline and byte cap per profile.
    // - Reports state="unknown" on any query failure, timeout, or empty output.
    var script =
      'set -o pipefail; ' +
      'for s in "$@"; do ' +
      '  ns="/var/run/netns/vpn-$s"; ' +
      '  if [ ! -e "$ns" ]; then ' +
      '    case "$s" in turkey) [ -e /var/run/netns/vpn-tr ] && ns=/var/run/netns/vpn-tr ;; germany) [ -e /var/run/netns/vpn-de ] && ns=/var/run/netns/vpn-de ;; esac; ' +
      '  fi; ' +
      '  if [ -e "$ns" ]; then ' +
      '    out=""; ' +
      '    if command -v timeout >/dev/null 2>&1; then ' +
      '      out=$(timeout -k 1 ' + root.perProfileTimeoutSecs + ' sudo -n /usr/local/bin/vpn-netns --profile "$s" status --json 2>/dev/null | head -c ' + root.perProfileOutputBytes + ' || true); ' +
      '    else ' +
      '      out=$(sudo -n /usr/local/bin/vpn-netns --profile "$s" status --json 2>/dev/null | head -c ' + root.perProfileOutputBytes + ' || true); ' +
      '    fi; ' +
      '    if [ -n "$out" ]; then ' +
      '      printf "%s\\n" "$out" | head -n 1; ' +
      '    else ' +
      '      printf "{\\"profile\\":\\"%s\\",\\"state\\":\\"unknown\\",\\"up\\":false,\\"handshake_age_s\\":-1}\\n" "$s"; ' +
      '    fi; ' +
      '  else ' +
      '    printf "{\\"profile\\":\\"%s\\",\\"state\\":\\"down\\",\\"up\\":false,\\"handshake_age_s\\":-1}\\n" "$s"; ' +
      '  fi; ' +
      'done | head -c ' + root.maxStatusOutputBytes
    statusProbe.command = ["bash", "-c", script, "bash"].concat(slugs)
    probeTimeoutTimer.restart()
    statusProbe.running = true
  }

  function runAction(action, slug) {
    var s = safeSlug(slug)
    if (!s || !root.bar) return
    if (action === "up" || action === "restart" || action === "down") {
      root.bar.run("sudo -n /usr/local/bin/vpn-netns --profile " + s + " " + action)
      actionRefreshTimer.restart()
    } else if (action === "ipinfo") {
      root.close()
      root.bar.run("xdg-terminal-exec -e bash -c 'sudo -n /usr/local/bin/vpn-netns --profile " + s + " exec-user \"$HOME/.local/bin/ip-info\"; echo; read -rp \"Press Enter to close...\" _'")
    }
  }

  function statusFor(slug) {
    var m = root.statuses || ({})
    return m[slug] || { state: "unknown", up: false, handshake_age_s: -1 }
  }

  function stateLabel(state) {
    if (state === "up") return strings.t("statusUp")
    if (state === "down") return strings.t("statusDown")
    if (state === "no-tunnel") return strings.t("statusNoTunnel")
    return strings.t("statusUnknown")
  }

  FileView {
    path: root.profilesPath
    watchChanges: true
    preload: true
    printErrors: false
    onLoaded: root.parseProfiles(text())
    onFileChanged: reload()
    onLoadFailed: {
      if (root.profiles.length === 0) {
        root.statuses = ({})
        root.activeCount = 0
        root.unknownCount = 0
      }
    }
  }

  function applyStatusOutput(rawText) {
    probeTimeoutTimer.stop()
    if (root.probeTimedOut) return

    var allowed = ({})
    var nextMap = ({})
    var list = root.profiles || []
    for (var p = 0; p < list.length; p++) {
      var pSlug = list[p].profile
      allowed[pSlug] = true
      // Fail closed: any missing or unparseable result stays "unknown".
      nextMap[pSlug] = { state: "unknown", up: false, handshake_age_s: -1 }
    }

    var bounded = String(rawText || "").slice(0, root.maxStatusOutputBytes)
    var lines = bounded.split("\n")
    var limit = Math.min(lines.length, root.maxProfiles * 2)
    for (var i = 0; i < limit; i++) {
      var line = lines[i].trim()
      if (!line || line.charAt(0) !== "{") continue
      try {
        var obj = JSON.parse(line)
        var slug = root.safeSlug(obj.profile)
        if (!slug || !allowed[slug]) continue
        var state = "unknown"
        if (obj.state === "unknown") {
          state = "unknown"
        } else if (obj.up === true) {
          state = "up"
        } else if (obj.netns_exists === true && obj.up === false) {
          state = "no-tunnel"
        } else if (obj.state === "down" || obj.up === false) {
          state = "down"
        }
        nextMap[slug] = {
          state: state,
          up: state === "up",
          handshake_age_s: typeof obj.handshake_age_s === "number" ? obj.handshake_age_s : -1
        }
      } catch (e) {}
    }

    var upCount = 0
    var unkCount = 0
    for (var k = 0; k < list.length; k++) {
      var st = nextMap[list[k].profile]
      if (st.state === "up") upCount++
      else if (st.state === "unknown" || st.state === "no-tunnel") unkCount++
    }
    root.statuses = nextMap
    root.activeCount = upCount
    root.unknownCount = unkCount
  }

  Process {
    id: statusProbe
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatusOutput(text)
    }
  }

  Timer {
    id: probeTimeoutTimer
    interval: root.probeDeadlineMs
    onTriggered: {
      if (statusProbe.running) {
        root.probeTimedOut = true
        statusProbe.running = false
        root.markAllUnknown()
      }
    }
  }

  Timer {
    id: actionRefreshTimer
    interval: 1200
    onTriggered: root.refreshStatuses()
  }

  Timer {
    id: popupPollTimer
    interval: root.popupOpen ? 4000 : 10000
    repeat: true
    running: root.profiles.length > 0
    onTriggered: root.refreshStatuses()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    active: root.activeCount > 0
    fixedWidth: root.vertical ? root.barSize : -1
    horizontalMargin: root.vertical ? 2 : 8.5
    verticalPadding: root.vertical ? 4 : 6
    text: {
      if (root.activeCount > 0) {
        var num = Commons.I18n.formatNumber(root.activeCount)
        return root.vertical ? ("\u{F0582}\n" + num) : ("\u{F0582} " + num)
      }
      if (root.unknownCount > 0) {
        return root.vertical ? "\u{F0582}\n?" : "\u{F0582} ?"
      }
      return "\u{F0582}"
    }
    tooltipText: {
      if (root.activeCount > 0 && root.unknownCount > 0)
        return strings.t("tooltipActiveUnknown")
          .arg(Commons.I18n.formatNumber(root.activeCount))
          .arg(Commons.I18n.formatNumber(root.unknownCount))
      if (root.activeCount > 0)
        return strings.tn("tooltipActive", root.activeCount).arg(Commons.I18n.formatNumber(root.activeCount))
      if (root.unknownCount > 0)
        return strings.tn("tooltipUnknown", root.unknownCount).arg(Commons.I18n.formatNumber(root.unknownCount))
      return strings.t("tooltipIdle")
    }
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.refreshStatuses()
      } else {
        root.popupOpen = !root.popupOpen
        if (root.popupOpen) root.refreshStatuses()
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(8)

      Row {
        width: parent.width
        spacing: Style.space(8)

        Text {
          width: parent.width - refreshBtn.implicitWidth - Style.space(8)
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }

        Button {
          id: refreshBtn
          text: strings.t("actionRefresh")
          onClicked: root.refreshStatuses()
        }
      }

      Text {
        visible: root.profiles.length === 0
        textFormat: Text.PlainText
        text: strings.t("noProfiles")
        color: Commons.Color.popups.text
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Repeater {
        model: root.profiles
        delegate: Rectangle {
          required property var modelData
          readonly property var st: root.statusFor(modelData.profile)
          readonly property string state: String(st.state || "unknown")
          readonly property bool isUp: state === "up"
          readonly property bool isDown: state === "down"
          readonly property bool isNsPresent: state === "up" || state === "no-tunnel" || state === "unknown"
          readonly property int hsAge: typeof st.handshake_age_s === "number" ? st.handshake_age_s : -1

          width: column.width
          height: rowCol.implicitHeight + Style.space(12)
          radius: Style.cornerRadius
          color: Util.alpha(Commons.Color.popups.text, 0.06)

          Column {
            id: rowCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(6)
            spacing: Style.space(4)

            Row {
              width: parent.width
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                text: modelData.label
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: true
              }

              Text {
                textFormat: Text.PlainText
                text: root.stateLabel(state)
                color: isUp ? Commons.Color.accent : Commons.Color.popups.text
                opacity: isUp ? 1.0 : (isDown ? 0.55 : 0.85)
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }
            }

            Text {
              visible: isUp || state === "no-tunnel" || state === "unknown"
              textFormat: Text.PlainText
              text: {
                if (state === "unknown") return strings.t("statusUnknownHint")
                if (state === "no-tunnel") return strings.t("statusNoTunnelHint")
                return hsAge >= 0
                  ? strings.t("handshakeAgo").arg(Commons.I18n.formatNumber(hsAge))
                  : strings.t("handshakeNone")
              }
              color: Commons.Color.popups.text
              opacity: 0.72
              font.family: Style.font.family
              font.pixelSize: Math.max(10, Style.font.body - 2)
            }

            Row {
              spacing: Style.space(6)

              Button {
                visible: isDown
                text: strings.t("actionUp")
                onClicked: root.runAction("up", modelData.profile)
              }
              Button {
                visible: isNsPresent
                text: strings.t("actionRestart")
                onClicked: root.runAction("restart", modelData.profile)
              }
              Button {
                visible: isNsPresent
                text: strings.t("actionDown")
                onClicked: root.runAction("down", modelData.profile)
              }
              Button {
                visible: isUp
                text: strings.t("actionIpInfo")
                onClicked: root.runAction("ipinfo", modelData.profile)
              }
            }
          }
        }
      }
    }
  }
}
