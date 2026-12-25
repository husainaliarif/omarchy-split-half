import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.husainaliarif.split-half"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("split-half.sh")).replace(/^file:\/\//, ""))

  property bool popupOpen: false
  // The focused monitor and the windows on it, most recently used first.
  property var monitor: null
  property var windows: []
  // The monitor a window can be sent to, or null with only one connected.
  property var next: null
  property bool canUndo: false
  property bool shortcutPending: false
  // Whether the last split is still as it was made, so its windows can swap.
  property bool placed: false
  // The addresses the user picked, newest first.
  property var picked: []
  property string message: ""
  property bool failed: false

  readonly property bool opened: popupOpen
  readonly property bool working: actProc.running
  readonly property bool portrait: !!monitor && monitor.portrait
  readonly property var layouts: ["half", "wide", "thirds", "quarters"]
  property var layoutChoice: undefined
  readonly property string layout: {
    var name = String(layoutChoice === undefined ? setting("layout", "half") : layoutChoice)
    return layouts.indexOf(name) >= 0 ? name : "half"
  }
  readonly property int need: placesIn(layout)
  // There are more windows than places, so the user can tick which ones to use.
  readonly property bool picking: windows.length > need
  readonly property bool listed: picking || (!!next && windows.length > 0)

  // The windows the layout will hold: the picked ones that are still here, then
  // the last used. Small helper windows, such as a file picker, come last.
  readonly property var chosen: choose(need)
  // The same windows in the order of their places. One that is further left,
  // or higher up, stays there.
  readonly property var places: arrange(chosen, layout)

  // Room an always-visible Omarchy dock takes: an icon, its padding and the gap.
  readonly property int dockRoom: Math.round(36 * Style.fontScale) + Style.spacing.md * 2 + Style.spacing.xs

  onSettingsChanged: layoutChoice = undefined

  function placesIn(name) { return name === "thirds" ? 3 : name === "quarters" ? 4 : 2 }

  function choose(count) {
    var list = picked.map(function(address) {
      return root.windows.find(function(item) { return item.address === address })
    }).filter(function(item) { return !!item })
    var rest = windows.filter(function(item) { return list.indexOf(item) < 0 })
    return list.concat(rest.filter(function(item) { return !item.helper }), rest.filter(function(item) { return item.helper })).slice(0, count)
  }

  function arrange(list, name) {
    var middle = function(item, axis) { return item.at[axis] + item.size[axis] / 2 }
    var along = function(axis) {
      return function(a, b) { return middle(a, axis) - middle(b, axis) || middle(a, 1 - axis) - middle(b, 1 - axis) }
    }
    if (name !== "quarters") return list.slice().sort(along(portrait ? 1 : 0))
    var rows = list.slice().sort(along(1))
    return rows.slice(0, 2).sort(along(0)).concat(rows.slice(2).sort(along(0)))
  }

  function setLayout(name) {
    if (working || name === layout) return
    layoutChoice = name
    say("", false)
    if (bar) bar.run("omarchy bar set " + moduleName + " layout " + name)
  }

  function split(name) {
    var list = arrange(choose(placesIn(name)), name)
    act(["split", name, String(dockRoom)].concat(list.map(function(item) { return item.address })))
  }

  // The keyboard shortcut: splits, or undoes the split when it still stands.
  // Too few windows for the chosen layout are split in half.
  function shortcut() {
    if (working || shortcutPending) return
    shortcutPending = true
    refresh()
  }

  function runShortcut() {
    shortcutPending = false
    if (placed) act(["undo"])
    else if (windows.length >= need) split(layout)
    else if (windows.length >= 2) split("half")
  }

  function open() {
    message = ""
    failed = false
    picked = []
    popupOpen = true
    refresh()
  }

  function close() { popupOpen = false }

  function toggle() {
    if (popupOpen) close()
    else open()
  }

  function refresh() {
    if (statusProc.running) again.restart()
    else statusProc.running = true
  }

  function say(text, bad) {
    message = text
    failed = bad
  }

  function errorText(name) {
    var known = ["hyprland", "windows", "room", "undo", "monitor"]
    return strings.t("error." + (known.indexOf(name) >= 0 ? name : "action"))
  }

  function showStatus(raw) {
    try {
      var result = JSON.parse(raw)
      if (!result.ok) { shortcutPending = false; say(errorText(result.error), true); return }
      monitor = result.monitor
      windows = result.windows
      next = result.next
      canUndo = result.undo
      placed = result.placed
      if (shortcutPending) Qt.callLater(runShortcut)
    } catch (e) {
      shortcutPending = false
      say(strings.t("error.hyprland"), true)
    }
  }

  function act(args) {
    if (working) return
    say("", false)
    actProc.kind = args[0]
    actProc.command = ["bash", script].concat(args)
    actProc.running = true
  }

  function showResult(kind, raw) {
    try {
      var result = JSON.parse(raw)
      if (!result.ok) say(errorText(result.error), true)
      else if (kind === "undo") say(strings.t("undone"), false)
      else if (kind === "swap") say(strings.t("swapped"), false)
      else if (kind === "send") say(strings.t("sent").arg(result.monitor), false)
      else if (!result.fits) say(strings.t("error.unequal"), true)
      else if (result.sizes.length !== 2 || result.sizes[0][0] !== result.sizes[1][0] || result.sizes[0][1] !== result.sizes[1][1]) say(strings.t("arranged"), false)
      else say(strings.t("done").arg(whole(result.sizes[0][0])).arg(whole(result.sizes[0][1])), false)
    } catch (e) {
      say(strings.t("error.action"), true)
    }
    refresh()
  }

  function pick(address) {
    if (working) return
    // The new pick comes first, and the window used longest ago makes way.
    picked = [address].concat(chosen.map(function(item) { return item.address })).slice(0, need)
    say("", false)
  }

  function whole(number) { return String(Math.round(number)) }
  function decimal(number, most) {
    var digits = 0
    while (digits < most && Math.abs(number - Number(number.toFixed(digits))) > 0.004) digits++
    return Commons.I18n.formatNumber(number, digits)
  }

  function entryFor(name) {
    var revision = DesktopEntries.applications.values.length
    return name ? DesktopEntries.byId(name) || DesktopEntries.heuristicLookup(name) : null
  }
  function appName(item) {
    var entry = entryFor(item.class)
    return (entry && entry.name) || item.class || item.title
  }
  function appIcon(item) {
    var entry = entryFor(item.class)
    var icon = entry ? String(entry.icon || "") : ""
    if (icon.charAt(0) === "/") return Util.fileUrl(icon)
    return (icon !== "" && Quickshell.iconPath(icon, true)) || Quickshell.iconPath("application-x-executable", true)
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: statusProc
    command: ["bash", root.script, "status"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.showStatus(text) }
  }

  Process {
    id: actProc
    property string kind: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.showResult(actProc.kind, text) }
  }

  // For a key: omarchy-shell io.github.husainaliarif.split-half toggle
  IpcHandler {
    target: root.moduleName
    function toggle(): string { root.shortcut(); return "ok" }
  }

  // Several events come at once when a window or a monitor comes or goes.
  Timer { id: again; interval: 120; onTriggered: root.refresh() }
  Connections {
    target: Hyprland
    enabled: root.popupOpen
    function onRawEvent(event) {
      if (/^(focusedmon|monitoradded|monitorremoved|configreloaded|workspace|openwindow|closewindow|movewindow|changefloatingmode|fullscreen)(v2)?$/.test(event.name)) again.restart()
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  // A fact about the monitor: its name on the left, the value on the right.
  component Fact: Item {
    id: fact
    property string name: ""
    property string value: ""
    width: parent ? parent.width : 0
    height: Math.max(nameLabel.implicitHeight, valueLabel.implicitHeight)
    Label { id: nameLabel; anchors.left: parent.left; text: fact.name; opacity: 0.65 }
    Label {
      id: valueLabel
      anchors.right: parent.right
      anchors.left: nameLabel.right
      anchors.leftMargin: Style.spacing.lg
      horizontalAlignment: Text.AlignRight
      text: fact.value
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰯌"
    tooltipText: {
      var now = Hyprland.focusedMonitor
      // The bar's own tooltip may read markup, and a monitor's name is not ours.
      return now ? strings.t("tooltip.monitor").arg(String(now.name).replace(/[<>&]/g, "")).arg(now.width).arg(now.height) : strings.t("tooltip")
    }
    onPressed: function(mouseButton) { if (mouseButton === Qt.LeftButton) root.toggle() }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(360))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.spacing.xl

      Column {
        width: parent.width
        spacing: Style.spacing.xs

        Label {
          width: parent.width
          text: !root.monitor ? strings.t("title")
            : root.monitor.model && root.monitor.model !== root.monitor.name ? root.monitor.model + " · " + root.monitor.name
            : root.monitor.name
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }
        Label {
          width: parent.width
          text: !root.monitor ? strings.t("loading")
            : root.monitor.diagonal > 0 ? strings.t("inches").arg(root.decimal(Number(root.monitor.diagonal.toFixed(1)), 1))
            : strings.t("pixels").arg(root.monitor.width).arg(root.monitor.height)
          font.pixelSize: Style.font.display
        }
      }

      Column {
        visible: !!root.monitor
        width: parent.width
        spacing: Style.spacing.sm

        Fact {
          name: strings.t("resolution")
          value: root.monitor ? strings.t("pixels").arg(root.monitor.width).arg(root.monitor.height) : ""
        }
        Fact {
          name: strings.t("refresh")
          value: root.monitor ? strings.t("refresh.value").arg(root.decimal(root.monitor.refresh, 2)) : ""
        }
        Fact {
          name: strings.t("scale")
          value: !root.monitor ? ""
            : root.monitor.scale === 1 ? strings.t("scale.value").arg(1)
            : strings.t("scale.looks").arg(root.decimal(root.monitor.scale, 2)).arg(root.monitor.logicalWidth).arg(root.monitor.logicalHeight)
        }
        Fact {
          name: strings.t("size")
          value: !root.monitor ? ""
            : root.monitor.diagonal > 0
            ? strings.t("size.value").arg(Commons.I18n.formatNumber(root.monitor.physicalWidth, 1)).arg(Commons.I18n.formatNumber(root.monitor.physicalHeight, 1))
            : strings.t("size.unknown")
        }
      }

      PanelSeparator { foreground: Commons.Color.popups.text }

      ButtonGroup {
        options: root.layouts.map(function(name) { return { value: name, label: strings.t("layout." + name) } })
        value: root.layout
        foreground: Commons.Color.popups.text
        onChanged: function(value) { root.setLayout(value) }
      }

      // The monitor in its own shape, with the window each place will hold.
      Item {
        id: sketch
        visible: !!root.monitor
        readonly property real shape: root.monitor ? root.monitor.width / root.monitor.height : 1
        width: parent.width
        height: Math.min(Style.space(170), width / shape)

        Item {
          id: screen
          readonly property real gap: Style.spacing.xs
          width: Math.min(sketch.width, sketch.height * sketch.shape)
          height: parent.height
          anchors.horizontalCenter: parent.horizontalCenter

          Repeater {
            model: root.need
            Rectangle {
              id: place
              required property int index
              readonly property var item: root.places.length > index ? root.places[index] : null
              // Where it starts and how much it takes, from 0 to 1, along the split.
              readonly property real start: root.layout === "wide" ? index * 0.7 : index / root.need
              readonly property real share: root.layout === "wide" ? (index === 0 ? 0.7 : 0.3) : 1 / root.need
              readonly property bool quarter: root.layout === "quarters"
              readonly property rect box: quarter ? Qt.rect(index % 2 / 2, Math.floor(index / 2) / 2, 0.5, 0.5)
                : root.portrait ? Qt.rect(0, start, 1, share) : Qt.rect(start, 0, share, 1)
              x: box.x * (screen.width + screen.gap)
              y: box.y * (screen.height + screen.gap)
              width: box.width * (screen.width + screen.gap) - screen.gap
              height: box.height * (screen.height + screen.gap) - screen.gap
              radius: Style.cornerRadius
              color: Qt.alpha(Commons.Color.popups.text, item ? 0.08 : 0.03)
              border.width: Style.normalBorderWidth
              border.color: item ? Commons.Color.accent : Qt.alpha(Commons.Color.popups.text, 0.25)

              Column {
                anchors.centerIn: parent
                width: parent.width - Style.spacing.md * 2
                spacing: Style.spacing.xs

                Image {
                  visible: !!place.item
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: Style.space(28)
                  height: width
                  source: place.item ? root.appIcon(place.item) : ""
                  sourceSize: Qt.size(64, 64)
                  fillMode: Image.PreserveAspectFit
                  asynchronous: true
                }
                Label {
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  text: place.item ? root.appName(place.item) : strings.t("free")
                  opacity: place.item ? 1 : 0.65
                }
              }
            }
          }
        }
      }

      Label { visible: root.listed; text: root.picking ? strings.tn("pick", root.need).arg(root.need) : strings.t("windows"); font.bold: true }

      Flickable {
        id: list
        visible: root.listed
        width: parent.width
        height: Math.min(rows.implicitHeight, Style.space(210))
        contentHeight: rows.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Column {
          id: rows
          width: list.width

          Repeater {
            model: root.listed ? root.windows : []
            ListRow {
              required property var modelData
              readonly property bool ticked: root.chosen.some(function(item) { return item.address === modelData.address })
              width: rows.width
              mark: !root.picking ? "" : ticked ? "󰄲" : "󰄱"
              markColor: ticked ? Commons.Color.accent : Commons.Color.popups.text
              icon: root.appIcon(modelData)
              title: root.appName(modelData)
              hint: modelData.title
              clickable: !ticked && !root.working
              onClicked: root.pick(modelData.address)
              action: root.next ? strings.t("send").arg(root.next.name) : ""
              actionEnabled: !root.working
              onActed: root.act(["send", modelData.address, String(root.dockRoom)])
            }
          }
        }
      }

      Label {
        width: parent.width
        visible: text !== ""
        text: root.message !== "" ? root.message : root.monitor && root.chosen.length < root.need
          ? strings.tn("need", root.need - root.chosen.length).arg(root.need - root.chosen.length) : ""
        color: root.failed ? Commons.Color.urgent : Commons.Color.popups.text
        wrapMode: Text.WordWrap
      }

      Row {
        anchors.right: parent.right
        spacing: Style.spacing.controlGap

        Button {
          visible: root.canUndo
          text: strings.t("undo")
          bordered: true
          enabled: !root.working
          opacity: enabled ? 1 : 0.4
          foreground: Commons.Color.popups.text
          onClicked: root.act(["undo"])
        }
        Button {
          visible: root.placed
          text: strings.t("swap")
          bordered: true
          enabled: !root.working
          opacity: enabled ? 1 : 0.4
          foreground: Commons.Color.popups.text
          onClicked: root.act(["swap"])
        }
        Button {
          text: strings.t(root.working && actProc.kind === "split" ? "splitting" : "split")
          bordered: true
          enabled: !root.working && root.chosen.length === root.need
          opacity: enabled ? 1 : 0.4
          foreground: Commons.Color.popups.text
          onClicked: root.split(root.layout)
        }
      }
    }
  }
}
