import QtQuick

import QGroundControl
import QGroundControl.Controls

// STRATUM KAN-56 (#97): shape-coded position-entity map marker.
//
// Shape + letter glyph carry the meaning (distinguishable in monochrome, bright
// sunlight and under NVG filters); colour is a secondary cue only:
//   GCS/Operator  - square  'G' purple   (solid = live GNSS, dashed = manual, grey+! = stale)
//   Launch Point  - triangle 'L' coral   (shown once latched)
//   Home/Recovery - circle  'H' teal     (solid = confirmed, dashed+spinner = pending,
//                                         red outline = DO_SET_HOME rejected)
// The geometric centre of the shape is the geodetic point (anchor at centre).
// Tapping the marker toggles an info card (position, altitude AMSL, source, state).
Item {
    id: control

    width:  markerSize
    height: markerSize

    property string shape:          "circle"    // "circle" | "square" | "triangle"
    property string glyph:          "H"
    property color  markerColor:    "#14B8A6"
    property bool   outlineDashed:  false
    property bool   dimmed:         false       // stale: grey overrides markerColor
    property bool   rejected:       false       // red outline overrides markerColor
    property string badgeText:      ""          // small badge at lower right ("L", "!")
    property bool   spinner:        false       // pending: rotating arc at upper right
    property real   markerSize:     ScreenTools.defaultFontPixelHeight * 2.2
    property var    infoLines:      []          // ["label: value", ...] for the tap info card

    readonly property color _outline: rejected ? "#EF4444" : (dimmed ? "#9CA3AF" : markerColor)
    property bool _infoVisible: false

    onShapeChanged:         shapeCanvas.requestPaint()
    onOutlineDashedChanged: shapeCanvas.requestPaint()
    on_OutlineChanged:      shapeCanvas.requestPaint()

    Canvas {
        id:           shapeCanvas
        anchors.fill: parent

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            var w = width
            var h = height
            var inset = 3
            ctx.lineWidth   = 2.5
            ctx.strokeStyle = String(control._outline)
            ctx.fillStyle   = Qt.rgba(control._outline.r, control._outline.g, control._outline.b, 0.22)
            if (control.outlineDashed) {
                ctx.setLineDash([4, 3])
            }
            ctx.beginPath()
            if (control.shape === "square") {
                ctx.rect(inset, inset, w - 2 * inset, h - 2 * inset)
            } else if (control.shape === "triangle") {
                ctx.moveTo(w / 2,     inset)
                ctx.lineTo(w - inset, h - inset)
                ctx.lineTo(inset,     h - inset)
                ctx.closePath()
            } else {
                ctx.arc(w / 2, h / 2, (Math.min(w, h) / 2) - inset, 0, Math.PI * 2)
            }
            ctx.fill()
            ctx.stroke()
        }
        onWidthChanged:  requestPaint()
        onHeightChanged: requestPaint()
    }

    QGCLabel {
        anchors.horizontalCenter: parent.horizontalCenter
        // The visual centre of an upward triangle sits below the bounding-box centre.
        y:                        (control.shape === "triangle" ? parent.height * 0.38 : parent.height / 2) - height / 2
        text:                     control.glyph
        font.bold:                true
        font.pointSize:           ScreenTools.defaultFontPointSize
        color:                    control._outline
        style:                    Text.Outline
        styleColor:               "#000000"
    }

    // Lower-right badge: merged-icon "L" or stale "!"
    Rectangle {
        anchors.right:  parent.right
        anchors.bottom: parent.bottom
        anchors.margins: -2
        width:          control.markerSize * 0.42
        height:         width
        radius:         width / 2
        color:          "#101418"
        border.color:   control._outline
        border.width:   1
        visible:        control.badgeText !== ""

        QGCLabel {
            anchors.centerIn: parent
            text:             control.badgeText
            font.bold:        true
            font.pointSize:   ScreenTools.smallFontPointSize
            color:            control._outline
        }
    }

    // Upper-right pending spinner (rotating arc)
    Canvas {
        id:              spinnerCanvas
        anchors.left:    parent.right
        anchors.bottom:  parent.top
        anchors.margins: -control.markerSize * 0.3
        width:           control.markerSize * 0.5
        height:          width
        visible:         control.spinner

        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            ctx.lineWidth   = 2
            ctx.strokeStyle = String(control._outline)
            ctx.beginPath()
            ctx.arc(width / 2, height / 2, width / 2 - 2, 0, Math.PI * 1.4)
            ctx.stroke()
        }
        onVisibleChanged: requestPaint()

        RotationAnimation on rotation {
            running:  control.spinner && control.visible
            from:     0
            to:       360
            duration: 1200
            loops:    Animation.Infinite
        }
    }

    TapHandler {
        onTapped: control._infoVisible = !control._infoVisible
    }

    // Tap info card: position, altitude AMSL, source, last update / ack state
    Rectangle {
        anchors.top:              parent.bottom
        anchors.topMargin:        4
        anchors.horizontalCenter: parent.horizontalCenter
        width:                    infoColumn.width + ScreenTools.defaultFontPixelWidth * 2
        height:                   infoColumn.height + ScreenTools.defaultFontPixelHeight * 0.5
        radius:                   3
        color:                    "#E6101418"
        border.color:             control._outline
        border.width:             1
        visible:                  control._infoVisible && control.infoLines.length > 0

        Column {
            id:               infoColumn
            anchors.centerIn: parent
            spacing:          1

            Repeater {
                model: control.infoLines
                delegate: QGCLabel {
                    text:           modelData
                    font.pointSize: ScreenTools.smallFontPointSize
                    color:          "#F1F4F7"
                }
            }
        }
    }
}
