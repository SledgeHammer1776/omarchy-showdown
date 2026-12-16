import QtQuick
import qs.Commons
import qs.Commons as Commons

// Showdown icon: three small overlapping playing cards that fan out and
// settle whenever a theme or background changes. Drawn with theme colors.
Item {
  id: icon

  property color color: Commons.Color.foreground
  property color accent: Commons.Color.accent
  property bool paused: false
  property bool pinned: false
  property bool holding: false
  property real cardWidth: Math.round(width * 0.46)
  property real cardHeight: Math.round(height * 0.62)

  implicitWidth: 18
  implicitHeight: 18

  function shuffle() {
    shuffleAnim.restart()
  }

  readonly property real dim: (paused || holding) && !pinned ? 0.55 : 1.0

  // back card
  Rectangle {
    id: back
    width: icon.cardWidth
    height: icon.cardHeight
    radius: Math.max(1, width * 0.16)
    color: Qt.alpha(icon.color, 0.35 * icon.dim)
    border.width: 1
    border.color: Qt.alpha(icon.color, 0.8 * icon.dim)
    anchors.centerIn: parent
    transformOrigin: Item.Bottom
    rotation: -22
    opacity: icon.dim
  }

  // middle card
  Rectangle {
    id: middle
    width: icon.cardWidth
    height: icon.cardHeight
    radius: Math.max(1, width * 0.16)
    color: Qt.alpha(icon.color, 0.55 * icon.dim)
    border.width: 1
    border.color: Qt.alpha(icon.color, 0.9 * icon.dim)
    anchors.centerIn: parent
    transformOrigin: Item.Bottom
    rotation: 0
  }

  // front card with a small accent pip
  Rectangle {
    id: front
    width: icon.cardWidth
    height: icon.cardHeight
    radius: Math.max(1, width * 0.16)
    color: Qt.alpha(icon.color, 0.9 * icon.dim)
    border.width: 1
    border.color: Qt.alpha(icon.color, icon.dim)
    anchors.centerIn: parent
    transformOrigin: Item.Bottom
    rotation: 22

    Rectangle {
      anchors.centerIn: parent
      width: Math.max(2, parent.width * 0.34)
      height: width
      radius: width / 2
      color: icon.accent
    }
  }

  // Pause badge: two small bars in the lower right.
  Row {
    visible: icon.paused && !icon.pinned
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    spacing: 1
    Rectangle { width: 2; height: Math.round(icon.height * 0.34); color: icon.accent }
    Rectangle { width: 2; height: Math.round(icon.height * 0.34); color: icon.accent }
  }

  // Pin badge: a small accent dot with a stem in the upper right.
  Item {
    visible: icon.pinned
    anchors.right: parent.right
    anchors.top: parent.top
    width: Math.round(icon.width * 0.34)
    height: width
    Rectangle {
      anchors.top: parent.top
      anchors.horizontalCenter: parent.horizontalCenter
      width: parent.width
      height: width
      radius: width / 2
      color: icon.accent
    }
  }

  SequentialAnimation {
    id: shuffleAnim
    ParallelAnimation {
      NumberAnimation { target: back; property: "rotation"; to: -48; duration: 140; easing.type: Easing.OutCubic }
      NumberAnimation { target: front; property: "rotation"; to: 48; duration: 140; easing.type: Easing.OutCubic }
      NumberAnimation { target: middle; property: "rotation"; to: -8; duration: 140; easing.type: Easing.OutCubic }
    }
    ParallelAnimation {
      NumberAnimation { target: back; property: "rotation"; to: 30; duration: 160; easing.type: Easing.InOutCubic }
      NumberAnimation { target: front; property: "rotation"; to: -30; duration: 160; easing.type: Easing.InOutCubic }
      NumberAnimation { target: middle; property: "rotation"; to: 10; duration: 160; easing.type: Easing.InOutCubic }
    }
    ParallelAnimation {
      NumberAnimation { target: back; property: "rotation"; to: -22; duration: 200; easing.type: Easing.OutBack }
      NumberAnimation { target: front; property: "rotation"; to: 22; duration: 200; easing.type: Easing.OutBack }
      NumberAnimation { target: middle; property: "rotation"; to: 0; duration: 200; easing.type: Easing.OutBack }
    }
  }
}
