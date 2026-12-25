import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One window in the list: a tick, its icon, the app over the window's title,
// and a button at the end.
Item {
  id: row

  property string mark: ""
  property color markColor: Commons.Color.popups.text
  property string icon: ""
  property string title: ""
  property string hint: ""
  property bool clickable: false
  property string action: ""
  property bool actionEnabled: true

  signal clicked()
  signal acted()

  height: Style.space(42)

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  Rectangle {
    anchors.fill: parent
    radius: Style.cornerRadius
    color: Commons.Color.popups.text
    opacity: mouse.containsMouse && row.clickable ? 0.08 : 0
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    enabled: row.clickable
    cursorShape: Qt.PointingHandCursor
    onClicked: row.clicked()
  }

  Label {
    id: markLabel
    elide: Text.ElideNone
    anchors.left: parent.left
    anchors.leftMargin: Style.spacing.sm
    anchors.verticalCenter: parent.verticalCenter
    text: row.mark
    color: row.markColor
    font.pixelSize: Style.font.heading
  }

  Image {
    id: iconImage
    visible: row.icon !== ""
    width: visible ? Style.space(24) : 0
    height: Style.space(24)
    anchors.left: markLabel.right
    anchors.leftMargin: row.mark !== "" ? Style.spacing.lg : 0
    anchors.verticalCenter: parent.verticalCenter
    // An icon theme can name a file that is not there.
    property string broken: ""
    source: broken !== "" && broken === row.icon ? Quickshell.iconPath("application-x-executable", true) : row.icon
    onStatusChanged: if (status === Image.Error) broken = row.icon
    sourceSize: Qt.size(48, 48)
    fillMode: Image.PreserveAspectFit
    asynchronous: true
  }

  Button {
    id: button
    visible: row.action !== ""
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    text: row.action
    bordered: true
    fontSize: Style.font.caption
    enabled: row.actionEnabled
    opacity: enabled ? 1 : 0.4
    foreground: Commons.Color.popups.text
    onClicked: row.acted()
  }

  Column {
    anchors.left: iconImage.right
    anchors.leftMargin: Style.spacing.xl
    anchors.right: button.visible ? button.left : parent.right
    anchors.rightMargin: Style.spacing.sm
    anchors.verticalCenter: parent.verticalCenter

    Label { width: parent.width; text: row.title }
    Label {
      width: parent.width
      visible: text !== ""
      text: row.hint
      font.pixelSize: Style.font.caption
      opacity: 0.65
    }
  }
}
