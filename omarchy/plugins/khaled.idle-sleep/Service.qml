import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string stayAwakeStateDir: home + "/.local/state/omarchy/indicators"
  readonly property string stayAwakeStatePath: stayAwakeStateDir + "/stay-awake"
  readonly property string pluginDir: manifest && manifest.__sourceDir
    ? String(manifest.__sourceDir)
    : home + "/.config/omarchy/plugins/khaled.idle-sleep"
  readonly property string guardScript: pluginDir + "/should-sleep.sh"
  readonly property string screensaverClass: "org.omarchy.screensaver"

  // Default: 60 minutes (3600s) of user inactivity before entering suspend-then-hibernate.
  // Retry every 5 minutes (300s) while an AI agent or background build is actively working.
  readonly property int firstIdleSeconds: 60
  readonly property int sleepTimeoutSeconds: 3600
  readonly property int retryIntervalSeconds: 300

  property bool stayAwake: false
  property bool stayAwakeStateLoaded: false
  readonly property bool idleEnabled: stayAwakeStateLoaded && !stayAwake

  property bool idledThisCycle: false
  property double idleStartedAtMs: 0
  property string lastEvent: "starting"
  property string lastEventAt: ""
  property string lastGuardReason: ""

  function nowIso() {
    return new Date().toISOString()
  }

  function logEvent(event, details) {
    var suffix = details === undefined || details === null || details === "" ? "" : ": " + String(details)
    root.lastEventAt = nowIso()
    root.lastEvent = event + suffix
    console.log("khaled.idle-sleep " + root.lastEventAt + " " + root.lastEvent)
  }

  function startIdleCycle(fromResume) {
    if (root.idledThisCycle) return
    root.idledThisCycle = true
    var alreadyElapsedMs = fromResume ? 0 : (root.firstIdleSeconds * 1000)
    root.idleStartedAtMs = Date.now() - alreadyElapsedMs
    var remainingMs = Math.max(1000, (root.sleepTimeoutSeconds * 1000) - alreadyElapsedMs)
    sleepTimer.interval = remainingMs
    sleepTimer.restart()
    retryTimer.stop()
    logEvent("idle-cycle-start", "sleepInSec=" + Math.round(remainingMs / 1000))
  }

  function cancelIdleCycle(reason) {
    if (!root.idledThisCycle && !sleepTimer.running && !retryTimer.running) return
    sleepTimer.stop()
    retryTimer.stop()
    screensaverLaunchGraceTimer.stop()
    root.idledThisCycle = false
    root.idleStartedAtMs = 0
    root.lastGuardReason = ""
    logEvent("idle-cycle-cancel", reason || "activity")
  }

  function handleIdleChanged() {
    if (!root.idleEnabled) return

    if (idleMonitor.isIdle) {
      startIdleCycle(false)
    } else {
      // Launching org.omarchy.screensaver can briefly pulse Wayland activity;
      // ignore that synthetic pulse during the 3s launch grace window.
      if (root.idledThisCycle && screensaverLaunchGraceTimer.running) {
        logEvent("idle-active-ignored", "screensaver launch grace")
        return
      }
      cancelIdleCycle("activity")
    }
  }

  function checkAndSleep(triggerSource) {
    if (!root.idleEnabled || !root.idledThisCycle) return
    if (guardProcess.running || sleepProcess.running) return
    logEvent("guard-check", triggerSource)
    guardOutput.lastText = ""
    guardProcess.command = ["bash", root.guardScript]
    guardProcess.running = true
  }

  function handleHyprlandEvent(event) {
    var name = String(event && event.name ? event.name : "")
    if (name !== "openwindow") return
    var raw = String(event && event.data ? event.data : "")
    var parts = raw.split(",")
    if (String(parts[2] || "") === root.screensaverClass) {
      screensaverLaunchGraceTimer.restart()
    }
  }

  function applyStayAwake(value) {
    var next = !!value
    var changed = !root.stayAwakeStateLoaded || root.stayAwake !== next
    root.stayAwake = next
    root.stayAwakeStateLoaded = true
    if (!changed) return

    logEvent("stay-awake", next ? "enabled" : "disabled")
    if (next) cancelIdleCycle("stay-awake")
    else Qt.callLater(root.handleIdleChanged)
  }

  function refreshStayAwakeState() {
    if (!stayAwakeStateProbe.running) stayAwakeStateProbe.running = true
  }

  function statusJson() {
    var elapsedSec = root.idledThisCycle && root.idleStartedAtMs > 0
      ? Math.max(0, Math.floor((Date.now() - root.idleStartedAtMs) / 1000))
      : 0
    return JSON.stringify({
      enabled: root.idleEnabled,
      stayAwake: root.stayAwake,
      idleMonitorIdle: idleMonitor.isIdle,
      inIdleCycle: root.idledThisCycle,
      idleElapsedSeconds: elapsedSec,
      sleepTimeoutSeconds: root.sleepTimeoutSeconds,
      retryIntervalSeconds: root.retryIntervalSeconds,
      timers: {
        sleep: sleepTimer.running,
        retry: retryTimer.running
      },
      lastGuardReason: root.lastGuardReason,
      lastEvent: root.lastEvent,
      lastEventAt: root.lastEventAt
    })
  }

  IdleMonitor {
    id: idleMonitor
    enabled: root.idleEnabled
    timeout: root.firstIdleSeconds
    respectInhibitors: true
    onIsIdleChanged: root.handleIdleChanged()
  }

  Timer {
    id: sleepTimer
    repeat: false
    onTriggered: root.checkAndSleep("sleep-timeout")
  }

  Timer {
    id: retryTimer
    interval: root.retryIntervalSeconds * 1000
    repeat: false
    onTriggered: root.checkAndSleep("busy-retry")
  }

  Timer {
    id: screensaverLaunchGraceTimer
    interval: 3000
    repeat: false
    onTriggered: {
      if (root.idledThisCycle && !idleMonitor.isIdle) {
        root.cancelIdleCycle("active-after-screensaver-grace")
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) { root.handleHyprlandEvent(event) }
  }

  QtObject {
    id: guardOutput
    property string lastText: ""
  }

  Process {
    id: guardProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: guardOutput.lastText = String(text || "").trim()
    }
    onExited: function(exitCode) {
      if (!root.idleEnabled || !root.idledThisCycle) return
      if (exitCode === 0) {
        root.lastGuardReason = "ready"
        root.logEvent("sleep-trigger", "systemctl suspend-then-hibernate")
        sleepProcess.command = ["systemctl", "suspend-then-hibernate"]
        sleepProcess.running = true
      } else {
        root.lastGuardReason = guardOutput.lastText || ("busy (code " + exitCode + ")")
        root.logEvent("sleep-deferred", root.lastGuardReason + "; retrying in " + root.retryIntervalSeconds + "s")
        retryTimer.restart()
      }
    }
  }

  Process {
    id: sleepProcess
    onExited: function(exitCode) {
      root.logEvent("sleep-finished", "exitCode=" + exitCode)
      sleepTimer.stop()
      retryTimer.stop()
      root.idledThisCycle = false
      root.idleStartedAtMs = 0
      // If the machine woke without user input (e.g. locked spurious wake) and
      // remains idle, start a fresh 60m countdown from wake time.
      if (root.idleEnabled && idleMonitor.isIdle) {
        root.startIdleCycle(true)
      }
    }
  }

  Process {
    id: stayAwakeStateProbe
    command: ["bash", "-c", "if [[ -f \"$HOME/.local/state/omarchy/indicators/stay-awake\" ]]; then echo yes; else echo no; fi"]
    stdout: SplitParser {
      onRead: function(line) { root.applyStayAwake(String(line).trim() === "yes") }
    }
    onExited: function() { stayAwakeStateDirWatcher.reload() }
  }

  FileView {
    id: stayAwakeStateDirWatcher
    path: root.stayAwakeStateDir
    watchChanges: true
    printErrors: false
    onFileChanged: root.refreshStayAwakeState()
  }

  Component.onCompleted: {
    logEvent("service-ready", "timeout=" + root.sleepTimeoutSeconds + "s")
    refreshStayAwakeState()
  }

  ShellIpc {
    target: "khaled.idle-sleep"

    function status(): string {
      return root.statusJson()
    }
  }
}
