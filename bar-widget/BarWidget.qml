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
  property bool probeStreamDone: false
  property bool probeExited: false
  property bool probeExitOk: false
  property string probeOutput: ""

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

  function buildProbeScript() {
    return [
      "import json, os, re, selectors, subprocess, sys, time",
      "MAX_BYTES = " + root.perProfileOutputBytes,
      "TIMEOUT_S = " + root.perProfileTimeoutSecs + ".0",
      "MAX_PROFILES = " + root.maxProfiles,
      "LEGACY = {'turkey': 'vpn-tr', 'germany': 'vpn-de'}",
      "SLUG_RE = re.compile(r'^[a-z0-9][a-z0-9_-]{0,11}$')",
      "def emit(profile, state, up=False, hs=-1, ok=False):",
      "    hs_val = hs if isinstance(hs, int) and not isinstance(hs, bool) else -1",
      "    print(json.dumps({'profile': profile, 'state': state, 'up': bool(up), 'handshake_age_s': hs_val, 'probe_ok': bool(ok)}), flush=True)",
      "def kill_wait(proc):",
      "    proc.kill()",
      "    try: proc.wait(timeout=1.0)",
      "    except subprocess.TimeoutExpired: pass",
      "def probe_one(slug):",
      "    if not SLUG_RE.fullmatch(slug): return",
      "    ns = '/var/run/netns/vpn-' + slug",
      "    if not os.path.exists(ns) and slug in LEGACY:",
      "        leg = '/var/run/netns/' + LEGACY[slug]",
      "        if os.path.exists(leg): ns = leg",
      "    if not os.path.exists(ns):",
      "        emit(slug, 'down', False, -1, True); return",
      "    cmd = ['sudo', '-n', '/usr/local/bin/vpn-netns', '--profile', slug, 'status', '--json']",
      "    try: proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)",
      "    except OSError: emit(slug, 'unknown'); return",
      "    sel = selectors.DefaultSelector()",
      "    sel.register(proc.stdout, selectors.EVENT_READ)",
      "    buf = bytearray()",
      "    deadline = time.monotonic() + TIMEOUT_S",
      "    failed = False",
      "    try:",
      "        while True:",
      "            rem = deadline - time.monotonic()",
      "            if rem <= 0: failed = True; break",
      "            if not sel.select(rem): failed = True; break",
      "            chunk = os.read(proc.stdout.fileno(), MAX_BYTES + 1 - len(buf))",
      "            if not chunk: break",
      "            buf.extend(chunk)",
      "            if len(buf) > MAX_BYTES: failed = True; break",
      "    except OSError: failed = True",
      "    finally:",
      "        sel.close()",
      "        proc.stdout.close()",
      "    if failed:",
      "        kill_wait(proc); emit(slug, 'unknown'); return",
      "    rc = proc.poll()",
      "    if rc is None:",
      "        rem = deadline - time.monotonic()",
      "        if rem <= 0:",
      "            kill_wait(proc); emit(slug, 'unknown'); return",
      "        try: rc = proc.wait(timeout=rem)",
      "        except subprocess.TimeoutExpired:",
      "            kill_wait(proc); emit(slug, 'unknown'); return",
      "    try:",
      "        text = buf.decode('utf-8').strip()",
      "        obj = json.loads(text)",
      "    except (UnicodeDecodeError, ValueError):",
      "        emit(slug, 'unknown'); return",
      "    if not isinstance(obj, dict) or obj.get('profile') != slug or not isinstance(obj.get('up'), bool):",
      "        emit(slug, 'unknown'); return",
      "    if rc == 0 and obj['up'] is True:",
      "        emit(slug, 'up', True, obj.get('handshake_age_s', -1), True)",
      "    elif rc == 1 and obj['up'] is False:",
      "        emit(slug, 'no-tunnel', False, -1, True)",
      "    else:",
      "        emit(slug, 'unknown')",
      "for raw in sys.argv[1:MAX_PROFILES + 1]:",
      "    probe_one(raw.strip().lower())"
    ].join("\n")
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
    root.probeStreamDone = false
    root.probeExited = false
    root.probeExitOk = false
    root.probeOutput = ""
    // Run a direct (no-shell) bounded probe per profile that enforces:
    // - monotonic per-profile deadline (kills hung child),
    // - streaming byte limit (rejects oversized/truncated output),
    // - strict exit-code + JSON consistency (rc==0 for up, rc==1 for no-tunnel).
    statusProbe.command = ["python3", "-c", root.buildProbeScript()].concat(slugs)
    probeTimeoutTimer.restart()
    statusProbe.running = true
  }

  function maybeFinalizeProbe() {
    if (!root.probeStreamDone || !root.probeExited) return
    probeTimeoutTimer.stop()
    if (root.probeTimedOut || !root.probeExitOk || root.probeOutput.length > root.maxStatusOutputBytes) {
      root.markAllUnknown()
      return
    }
    root.applyStatusOutput(root.probeOutput)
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
    var allowed = ({})
    var nextMap = ({})
    var list = root.profiles || []
    for (var p = 0; p < list.length; p++) {
      var pSlug = list[p].profile
      allowed[pSlug] = true
      // Fail closed: any missing, rejected, or unparseable result stays "unknown".
      nextMap[pSlug] = { state: "unknown", up: false, handshake_age_s: -1 }
    }

    var text = String(rawText || "")
    if (text.length <= root.maxStatusOutputBytes) {
      var lines = text.split("\n")
      var limit = Math.min(lines.length, root.maxProfiles * 2)
      for (var i = 0; i < limit; i++) {
        var line = lines[i].trim()
        if (!line || line.charAt(0) !== "{") continue
        try {
          var obj = JSON.parse(line)
          var slug = root.safeSlug(obj.profile)
          if (!slug || !allowed[slug]) continue
          var state = "unknown"
          if (obj.probe_ok === true) {
            if (obj.state === "up" && obj.up === true) state = "up"
            else if (obj.state === "no-tunnel" && obj.up === false) state = "no-tunnel"
            else if (obj.state === "down" && obj.up === false) state = "down"
          }
          nextMap[slug] = {
            state: state,
            up: state === "up",
            handshake_age_s: typeof obj.handshake_age_s === "number" ? obj.handshake_age_s : -1
          }
        } catch (e) {}
      }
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
      onStreamFinished: {
        root.probeOutput = String(text || "").slice(0, root.maxStatusOutputBytes + 1)
        root.probeStreamDone = true
        root.maybeFinalizeProbe()
      }
    }
    onExited: function(exitCode, exitStatus) {
      root.probeExitOk = (exitCode === 0 && exitStatus === 0)
      root.probeExited = true
      root.maybeFinalizeProbe()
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
