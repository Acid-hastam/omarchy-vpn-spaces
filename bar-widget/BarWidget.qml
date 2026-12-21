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
        for (var i = 0; i < parsed.length && i < 16; i++) {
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
  }

  function refreshStatuses() {
    if (statusProbe.running) return
    if (!root.profiles || root.profiles.length === 0) {
      root.statuses = ({})
      root.activeCount = 0
      return
    }
    var slugs = []
    for (var i = 0; i < root.profiles.length; i++) slugs.push(root.profiles[i].profile)
    var script = 'for s in "$@"; do ' +
      'ns="/var/run/netns/vpn-$s"; ' +
      'if [ ! -e "$ns" ]; then ' +
      '  case "$s" in turkey) [ -e /var/run/netns/vpn-tr ] && ns=/var/run/netns/vpn-tr ;; germany) [ -e /var/run/netns/vpn-de ] && ns=/var/run/netns/vpn-de ;; esac; ' +
      'fi; ' +
      'if [ -e "$ns" ]; then ' +
      '  out=$(sudo -n /usr/local/bin/vpn-netns --profile "$s" status --json 2>/dev/null || true); ' +
      '  if [ -n "$out" ]; then printf "%s\\n" "$out"; ' +
      '  else printf "{\\"profile\\":\\"%s\\",\\"up\\":true,\\"handshake_age_s\\":-1}\\n" "$s"; fi; ' +
      'else printf "{\\"profile\\":\\"%s\\",\\"up\\":false,\\"handshake_age_s\\":-1}\\n" "$s"; fi; ' +
      'done'
    statusProbe.command = ["bash", "-c", script, "bash"].concat(slugs)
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
    return m[slug] || { up: false, handshake_age_s: -1 }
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
      }
    }
  }

  function applyStatusOutput(rawText) {
    var nextMap = ({})
    var upCount = 0
    var lines = String(rawText || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim()
      if (!line || line.charAt(0) !== "{") continue
      try {
        var obj = JSON.parse(line)
        var slug = root.safeSlug(obj.profile)
        if (!slug) continue
        var isUp = obj.up === true
        if (isUp) upCount++
        nextMap[slug] = {
          up: isUp,
          handshake_age_s: typeof obj.handshake_age_s === "number" ? obj.handshake_age_s : -1
        }
      } catch (e) {}
    }
    root.statuses = nextMap
    root.activeCount = upCount
  }

  Process {
    id: statusProbe
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatusOutput(text)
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
      if (root.activeCount <= 0) return "\u{F0582}"
      var num = Commons.I18n.formatNumber(root.activeCount)
      return root.vertical ? ("\u{F0582}\n" + num) : ("\u{F0582} " + num)
    }
    tooltipText: root.activeCount > 0
      ? strings.tn("tooltipActive", root.activeCount).arg(Commons.I18n.formatNumber(root.activeCount))
      : strings.t("tooltipIdle")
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
          readonly property bool isUp: st.up === true
          readonly property int hsAge: st.handshake_age_s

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
                text: isUp ? strings.t("statusUp") : strings.t("statusDown")
                color: isUp ? Commons.Color.accent : Commons.Color.popups.text
                opacity: isUp ? 1.0 : 0.55
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }
            }

            Text {
              visible: isUp
              textFormat: Text.PlainText
              text: hsAge >= 0
                ? strings.t("handshakeAgo").arg(Commons.I18n.formatNumber(hsAge))
                : strings.t("handshakeNone")
              color: Commons.Color.popups.text
              opacity: 0.72
              font.family: Style.font.family
              font.pixelSize: Math.max(10, Style.font.body - 2)
            }

            Row {
              spacing: Style.space(6)

              Button {
                visible: !isUp
                text: strings.t("actionUp")
                onClicked: root.runAction("up", modelData.profile)
              }
              Button {
                visible: isUp
                text: strings.t("actionRestart")
                onClicked: root.runAction("restart", modelData.profile)
              }
              Button {
                visible: isUp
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
