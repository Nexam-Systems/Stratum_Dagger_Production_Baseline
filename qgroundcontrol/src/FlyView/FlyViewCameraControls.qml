import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls

// STRATUM camera / gimbal control cluster. Self-contained: every button drives
// QGroundControl.videoManager.sendCameraAction() directly (the YunZhuo/Skydroid
// TOP protocol over UDP), mirroring the UAV-VAS web UI camera panel:
//   * TV / IR feed select
//   * Pan / Tilt cross (arrow glyphs, hold-to-move -> stop on release)
//   * Zoom - / +
//   * Track (toggle)
//   * False-colour palette
//
// Reused in two places (FlyViewDropperPanel camera section, and the maximized
// video overlay in FlyView) so the controls follow the camera when it is the
// maximized window and fold back into the dropper when the map is maximized.
Item {
    id: root

    // overlayMode: translucent card drawn over the live video (maximized camera).
    // Otherwise it renders flush for embedding inside the dropper panel.
    property bool overlayMode: false
    // compact: tighter spacing / fonts for the picture-in-picture / panel context.
    property bool compact: false
    // KAN-59: maximized camera lays the same controls out side by side along the bottom.
    property bool dockBottom: false
    signal motionStopped()
    function stopMotion() { motionStopped() }
    onVisibleChanged: if (!visible) stopMotion()
    onEnabledChanged: if (!enabled) stopMotion()
    // daggerMode: when true (Dagger airframe with C12), TV/IR toggle drives the
    // daggerC12TvRtspUrl / daggerC12IrRtspUrl settings instead of tvRtspUrl / irRtspUrl.
    property bool daggerMode: false

    // Emitted after every command so the host (dropper panel / overlay) can show feedback.
    signal statusMessage(string text)

    readonly property var _vs: QGroundControl.settingsManager.videoSettings
    readonly property bool _c12Active: _vs && _vs.daggerCamera.rawValue === 1
    // Profile-scoped URL pair. Kept as readonly properties so QML change-tracking follows
    // the daggerMode flag automatically.
    readonly property string _tvUrl: daggerMode ? _vs.daggerC12TvRtspUrl.rawValue : _vs.tvRtspUrl.rawValue
    readonly property string _irUrl: daggerMode ? _vs.daggerC12IrRtspUrl.rawValue : _vs.irRtspUrl.rawValue
    // Active feed is derived from which stored URL the live rtspUrl currently matches,
    // so the dropper panel and the video overlay always show the same TV/IR state.
    readonly property bool _feedIrActive: _irUrl !== "" && _vs.rtspUrl.rawValue === _irUrl
    readonly property bool _trackActive: QGroundControl.videoManager.c12TrackingActive

    // STRATUM #51: GCS stream-recording state (drives the Record/Stop button).
    readonly property bool _gcsRecording:  QGroundControl.videoManager.recording

    property double _nowMs: Date.now()

    readonly property var _vehicleFacts: QGroundControl.multiVehicleManager.activeVehicle
                                         ? QGroundControl.multiVehicleManager.activeVehicle.vehicle : null

    readonly property var _admin: QGroundControl.settingsManager.adminSettings
    readonly property int _c12MaxSpeed: {
        if (!_admin) return 100
        var raw = Number(_admin.c12GimbalMaxSpeed.rawValue)
        if (!isFinite(raw)) return 100
        return Math.max(1, Math.min(127, Math.round(raw)))
    }

    readonly property color _accent:    btnPal.lightTheme ? btnPal.brandingPurple : (btnPal.highContrast ? btnPal.buttonBorder : "#79CBE8")
    readonly property color _accentDim: btnPal.lightTheme ? btnPal.colorGrey : (btnPal.highContrast ? btnPal.text : "#BCD7E4")
    readonly property real  _btnHeight:  ScreenTools.defaultFontPixelHeight * (compact ? 1.9 : 2.3)
    readonly property real  _iconSize:   Math.round(_btnHeight * 0.45)
    readonly property real  _spacing:    ScreenTools.defaultFontPixelWidth * 0.7
    // Inner padding — only in overlay mode (the bordered card over the video).
    readonly property real  _pad:        overlayMode ? ScreenTools.defaultFontPixelWidth * 0.75 : 0

    // Include the padding so the content is never compressed / clipped by the border.
    implicitWidth:  contentColumn.implicitWidth + (_pad * 2)
    implicitHeight: contentColumn.implicitHeight + (_pad * 2)

    function _send(cameraAction) {
        const sent = QGroundControl.videoManager.sendCameraAction(cameraAction)
        if (!sent) {
            root.statusMessage(qsTr("Camera command failed"))
        }
        return sent
    }

    function _selectFeed(feed) {
        const url = (feed === "IR") ? _irUrl : _tvUrl
        if (!url) {
            root.statusMessage(qsTr("No %1 URL set — configure it in Application Settings ▸ Video").arg(feed))
            return
        }
        if (_vs.rtspUrl.rawValue !== url) {
            const vehicle = QGroundControl.multiVehicleManager.activeVehicle
            if (vehicle) {
                vehicle.sendTargetSelect(0, 0, 0, 0, 0)
                if (vehicle.targetTrack) {
                    vehicle.targetTrack.clear()
                }
            }
            if (root._c12Active) {
                QGroundControl.videoManager.stopC12Track()
            }
        }
        // Ensure the RTSP source is active, then point it at the chosen feed. Writing
        // rtspUrl restarts the stream (VideoManager listens on its rawValueChanged), so
        // the video swaps between the TV and IR URLs — matching the web UI TV/IR buttons.
        if (_vs.videoSource.rawValue !== _vs.rtspVideoSource) {
            _vs.videoSource.rawValue = _vs.rtspVideoSource
        }
        _vs.rtspUrl.rawValue = url
        root.statusMessage(qsTr("%1 feed selected").arg(feed))
    }

    function _toggleTrack() {
        if (QGroundControl.videoManager.c12TrackingActive) {
            if (!QGroundControl.videoManager.sendCameraAction("track-stop")) {
                root.statusMessage(qsTr("Tracking stop failed"))
                return
            }
            root.statusMessage(qsTr("✕ Tracking off"))
        } else {
            if (!QGroundControl.videoManager.sendCameraAction("track-center")) {
                root.statusMessage(qsTr("Tracking start failed"))
                return
            }
            root.statusMessage(qsTr("◎ Tracker locked on centre region"))
        }
    }

    function _fmtAngle(v) {
        return isFinite(v) ? Number(v).toFixed(1) : "--"
    }

    function _factAngle(fact) {
        return fact ? _fmtAngle(Number(fact.rawValue)) : "--"
    }

    function _gimbalStatusText() {
        const ts = Number(QGroundControl.videoManager.c12AttitudeTimestampMs)
        if (!isFinite(ts) || ts <= 0) {
            return qsTr("Gimbal: waiting for attitude stream")
        }
        const ageMs = Math.max(0, root._nowMs - ts)
        return ageMs < 1500 ? qsTr("Gimbal: live")
                            : qsTr("Gimbal: stale (%1 s)").arg((ageMs / 1000).toFixed(1))
    }

    // Single click: absolute gimbal pitch to -90° (straight down), yaw unchanged.
    function _lookDown() {
        const sent = QGroundControl.videoManager.setC12GimbalPitch(-90, root._c12MaxSpeed)
        root.statusMessage(sent ? qsTr("Gimbal pitch set to −90°") : qsTr("Look down command failed"))
    }

    QGCPalette { id: btnPal; colorGroupEnabled: true }

    // Icon (or short text) button with the content centred and a hover tooltip.
    component IconButton : Button {
        id: iconBtn
        property string tip: ""
        property string iconSource: ""
        property bool primary: false
        readonly property bool _highlight: enabled && (pressed || checked)
        readonly property color _fg: !enabled && btnPal.lightTheme ? btnPal.colorGrey
                                    : !enabled && btnPal.highContrast ? "#B5BDB0" : _highlight ? btnPal.buttonHighlightText
                                                : (primary ? btnPal.primaryButtonText : btnPal.buttonText)
        hoverEnabled: !ScreenTools.isMobile
        focusPolicy: Qt.ClickFocus
        padding: 0
        implicitHeight: root._btnHeight
        implicitWidth: root._btnHeight
        Layout.fillWidth: true
        Layout.preferredHeight: root._btnHeight
        ToolTip.visible: hovered && tip !== ""
        ToolTip.text: tip
        ToolTip.delay: 400
        Accessible.name: tip

        background: Rectangle {
            radius: ScreenTools.defaultBorderRadius
            border.width: btnPal.highContrast ? 2 : 1
            border.color: btnPal.buttonBorder
            color: btnPal.lightTheme && !iconBtn.enabled ? btnPal.windowShadeDark : iconBtn.primary ? btnPal.primaryButton : btnPal.button
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: btnPal.buttonHighlight
                opacity: iconBtn._highlight ? 1 : (iconBtn.enabled && iconBtn.hovered ? (btnPal.highContrast ? 0.12 : 0.4) : 0)
            }
        }

        contentItem: Item {
            QGCColoredImage {
                anchors.centerIn: parent
                visible: iconBtn.iconSource !== ""
                source: iconBtn.iconSource
                width: root._iconSize
                height: root._iconSize
                sourceSize.height: root._iconSize
                fillMode: Image.PreserveAspectFit
                color: iconBtn._fg
            }
            QGCLabel {
                anchors.centerIn: parent
                visible: iconBtn.iconSource === "" && iconBtn.text !== ""
                text: iconBtn.text
                color: iconBtn._fg
            }
        }
    }

    component SectionLabel : QGCLabel {
        color: root._accentDim
        font.pointSize: ScreenTools.smallFontPointSize
        font.bold: true
    }

    // Non-modal, draggable floating panel shown above the fly view so it does not
    // push the camera controls around. Body is loaded only while open.
    component FloatingPanel : Popup {
        id: panel
        property string title: ""
        property Component body: null
        property bool _placed: false
        modal: false
        focus: false
        closePolicy: Popup.CloseOnEscape
        padding: ScreenTools.defaultFontPixelWidth
        // Keeps the panel inside the window even when dragged or initially placed off-edge.
        margins: ScreenTools.defaultFontPixelWidth
        // Popups render in the window overlay layer; x/y are relative to the
        // controls card. First open places the panel beside the card, above it
        // when the cluster is docked along the bottom.
        onOpened: {
            if (!_placed) {
                if (root.dockBottom) {
                    x = 0
                    y = -(implicitHeight + ScreenTools.defaultFontPixelWidth * 2)
                } else {
                    x = -(implicitWidth + ScreenTools.defaultFontPixelWidth * 2)
                    y = 0
                }
                _placed = true
            }
        }
        background: Rectangle {
            color: btnPal.highContrast || btnPal.lightTheme ? btnPal.window : Qt.rgba(0.05, 0.06, 0.07, 0.94)
            radius: ScreenTools.defaultBorderRadius
            border.color: root._accent
            border.width: 1
        }
        contentItem: ColumnLayout {
            spacing: ScreenTools.defaultFontPixelHeight / 3

            Item {
                Layout.fillWidth: true
                implicitWidth: panelHeaderRow.implicitWidth
                implicitHeight: panelHeaderRow.implicitHeight

                MouseArea {
                    property point pressPos: Qt.point(0, 0)
                    anchors.fill: parent
                    cursorShape: Qt.SizeAllCursor
                    onPressed: (mouse) => { pressPos = Qt.point(mouse.x, mouse.y) }
                    onPositionChanged: (mouse) => {
                        panel.x += mouse.x - pressPos.x
                        panel.y += mouse.y - pressPos.y
                    }
                }

                RowLayout {
                    id: panelHeaderRow
                    anchors.fill: parent
                    QGCLabel {
                        Layout.fillWidth: true
                        text: panel.title
                        font.bold: true
                        color: root._accent
                    }
                    IconButton {
                        Layout.fillWidth: false
                        Layout.preferredWidth: root._btnHeight * 0.8
                        Layout.preferredHeight: root._btnHeight * 0.8
                        iconSource: "/InstrumentValueIcons/close.svg"
                        tip: qsTr("Close")
                        onClicked: panel.close()
                    }
                }
            }

            Loader {
                Layout.fillWidth: true
                active: panel.visible
                sourceComponent: panel.body
            }
        }
    }

    // Hold-to-move gimbal button: repeats the pan/tilt command while held, sends
    // "stop" on release (matches web UI camStart / camStop, 200 ms interval).
    component PtzButton : IconButton {
        id: ptzButton
        property string ptzAction
        onPressedChanged: {
            if (pressed) {
                root._send(ptzAction)
                ptzHoldTimer.restart()
            } else {
                ptzHoldTimer.stop()
                root._send("stop")
            }
        }
        Timer {
            id: ptzHoldTimer
            interval: 200
            repeat: true
            onTriggered: root._send(ptzButton.ptzAction)
        }
        Connections {
            target: root
            function onMotionStopped() {
                if (ptzHoldTimer.running) { ptzHoldTimer.stop(); root._send("stop") }
            }
        }
        Component.onDestruction: if (ptzHoldTimer.running) root._send("stop")
    }

    Timer {
        interval: 250
        repeat: true
        running: anglesPanel.visible
        onTriggered: root._nowMs = Date.now()
    }

    FloatingPanel {
        id: anglesPanel
        title: qsTr("Gimbal / UAV angles")
        body: Component {
            GridLayout {
                columns: 4
                columnSpacing: ScreenTools.defaultFontPixelWidth * 2
                rowSpacing: ScreenTools.defaultFontPixelHeight / 4

                QGCLabel { text: "" }
                QGCLabel { text: qsTr("Yaw°"); font.bold: true }
                QGCLabel { text: qsTr("Pitch°"); font.bold: true }
                QGCLabel { text: qsTr("Roll°"); font.bold: true }

                QGCLabel { text: qsTr("Gimbal"); color: root._accent }
                QGCLabel { font.family: ScreenTools.fixedFontFamily; text: root._fmtAngle(QGroundControl.videoManager.c12YawDegrees) }
                QGCLabel { font.family: ScreenTools.fixedFontFamily; text: root._fmtAngle(QGroundControl.videoManager.c12PitchDegrees) }
                QGCLabel { font.family: ScreenTools.fixedFontFamily; text: root._fmtAngle(QGroundControl.videoManager.c12RollDegrees) }

                QGCLabel { text: qsTr("UAV"); color: root._accent }
                QGCLabel { font.family: ScreenTools.fixedFontFamily; text: root._factAngle(root._vehicleFacts ? root._vehicleFacts.heading : null) }
                QGCLabel { font.family: ScreenTools.fixedFontFamily; text: root._factAngle(root._vehicleFacts ? root._vehicleFacts.pitch : null) }
                QGCLabel { font.family: ScreenTools.fixedFontFamily; text: root._factAngle(root._vehicleFacts ? root._vehicleFacts.roll : null) }

                QGCLabel {
                    Layout.columnSpan: 4
                    color: root._accentDim
                    font.pointSize: ScreenTools.smallFontPointSize
                    text: root._gimbalStatusText() + "   " + (root._vehicleFacts ? qsTr("UAV yaw = heading (0–360°)") : qsTr("UAV: no vehicle"))
                }
            }
        }
    }

    FloatingPanel {
        id: targetGpsPanel
        title: qsTr("Target GPS estimate")
        body: Component {
            TargetGpsEstimate {
                implicitWidth: ScreenTools.defaultFontPixelWidth * 55
                vehicle: QGroundControl.multiVehicleManager.activeVehicle
                gimbalYawDegrees: QGroundControl.videoManager.c12YawDegrees
                gimbalPitchDegrees: QGroundControl.videoManager.c12PitchDegrees
                gimbalRollDegrees: QGroundControl.videoManager.c12RollDegrees
                gimbalTimestampMs: QGroundControl.videoManager.c12AttitudeTimestampMs
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: root.overlayMode
        color: btnPal.highContrast || btnPal.lightTheme ? btnPal.window : Qt.rgba(0, 0, 0, 0.72)
        radius: ScreenTools.defaultBorderRadius
        border.color: root._accent
        border.width: 1
    }

    GridLayout {
        id: contentColumn
        anchors.fill: parent
        anchors.margins: root._pad
        columns: root.dockBottom ? 4 : 1
        columnSpacing: root._spacing
        rowSpacing: root._spacing

        // ---- Camera feed select: TV / IR -----------------------------------
        ColumnLayout {
            Layout.fillWidth: !root.dockBottom
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: root.dockBottom ? ScreenTools.defaultFontPixelWidth * 16 : -1
            spacing: root._spacing

        SectionLabel { text: qsTr("CAMERA") }

        RowLayout {
            Layout.fillWidth: true
            spacing: root._spacing

            IconButton {
                text: qsTr("TV")
                tip: qsTr("Daylight (TV) video feed")
                primary: !root._feedIrActive
                onClicked: root._selectFeed("TV")
            }
            IconButton {
                text: qsTr("IR")
                tip: qsTr("Thermal (IR) video feed")
                primary: root._feedIrActive
                onClicked: root._selectFeed("IR")
            }
        }

        // ---- Video feed on/off: hide the live stream when the operator doesn't want it ----
        RowLayout {
            Layout.fillWidth: true
            spacing: root._spacing

            Switch {
                id: feedToggle
                text: qsTr("Video feed")
                ToolTip.visible: hovered
                ToolTip.text: qsTr("Show / hide the live video stream")
                ToolTip.delay: 400
                // Bound to feedVisible: toggling it stops/resumes the RTSP receivers (dropping
                // network + decode load), and is independent of TV/IR switching so it never
                // auto-reverts.
                checked: QGroundControl.videoManager.feedVisible
                onToggled: {
                    QGroundControl.videoManager.feedVisible = checked
                    root.statusMessage(checked ? qsTr("Video feed on") : qsTr("Video feed off"))
                }
            }
        }

        }

        // ---- Gimbal: pan / tilt cross (hold-to-move) -----------------------
        ColumnLayout {
            Layout.fillWidth: !root.dockBottom
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: root.dockBottom ? root._btnHeight * 3 + root._spacing * 2 : -1
            spacing: root._spacing

        SectionLabel { text: qsTr("GIMBAL") }

        GridLayout {
            Layout.fillWidth: true
            columns: 3
            columnSpacing: root._spacing
            rowSpacing: root._spacing

            Item { Layout.fillWidth: true; Layout.preferredHeight: root._btnHeight }
            PtzButton { iconSource: "/InstrumentValueIcons/arrow-thick-up.svg"; tip: qsTr("Gimbal up (hold)"); ptzAction: "pan-up" }
            Item { Layout.fillWidth: true; Layout.preferredHeight: root._btnHeight }

            PtzButton { iconSource: "/InstrumentValueIcons/arrow-thick-left.svg"; tip: qsTr("Gimbal left (hold)"); ptzAction: "tilt-left" }
            IconButton {
                iconSource: "/InstrumentValueIcons/home.svg"
                tip: qsTr("Centre gimbal (return to home position)")
                onClicked: { if (root._send("center")) root.statusMessage(qsTr("Gimbal centred")) }
            }
            PtzButton { iconSource: "/InstrumentValueIcons/arrow-thick-right.svg"; tip: qsTr("Gimbal right (hold)"); ptzAction: "tilt-right" }

            IconButton {
                iconSource: "/InstrumentValueIcons/zoom-out.svg"
                tip: qsTr("Zoom out")
                onClicked: { if (root._send("zoom-out")) root.statusMessage(qsTr("Zoom out")) }
            }
            PtzButton { iconSource: "/InstrumentValueIcons/arrow-thick-down.svg"; tip: qsTr("Gimbal down (hold)"); ptzAction: "pan-down" }
            IconButton {
                iconSource: "/InstrumentValueIcons/zoom-in.svg"
                tip: qsTr("Zoom in")
                onClicked: { if (root._send("zoom-in")) root.statusMessage(qsTr("Zoom in")) }
            }
        }

        QGCLabel {
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            color: root._accentDim
            font.pointSize: ScreenTools.smallFontPointSize
            text: qsTr("Yaw %1°   Pitch %2°   Roll %3°")
                    .arg(root._fmtAngle(QGroundControl.videoManager.c12YawDegrees))
                    .arg(root._fmtAngle(QGroundControl.videoManager.c12PitchDegrees))
                    .arg(root._fmtAngle(QGroundControl.videoManager.c12RollDegrees))
        }

        }

        // ---- Tracking / media ----------------------------------------------
        ColumnLayout {
            Layout.fillWidth: !root.dockBottom
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: root.dockBottom ? ScreenTools.defaultFontPixelWidth * 18 : -1
            spacing: root._spacing

        SectionLabel { text: qsTr("TRACKING") }

        RowLayout {
            Layout.fillWidth: true
            spacing: root._spacing

            IconButton {
                iconSource: root._trackActive ? "/InstrumentValueIcons/close-outline.svg" : "/InstrumentValueIcons/target.svg"
                tip: root._trackActive ? qsTr("Stop tracking") : qsTr("Track target at frame centre")
                primary: root._trackActive
                onClicked: root._toggleTrack()
            }
            IconButton {
                iconSource: "/InstrumentValueIcons/arrow-base-down.svg"
                tip: qsTr("Look down — set gimbal pitch to −90°")
                onClicked: root._lookDown()
            }
        }

        // ---- GCS recording (STRATUM #51): record the live feed to Desktop\recording (MKV) ----
        SectionLabel { text: qsTr("RECORDING"); visible: root.daggerMode }
        QGCButton {
            visible: root.daggerMode
            Layout.fillWidth: true
            implicitHeight: root._btnHeight
            text: root._gcsRecording ? qsTr("⏹  Stop (GCS)") : qsTr("⬤  Record (GCS)")
            primary: root._gcsRecording
            onClicked: {
                if (QGroundControl.videoManager.recording) {
                    QGroundControl.videoManager.stopRecording()
                } else {
                    QGroundControl.videoManager.startFlightRecording()
                }
            }
        }

        }

        // ---- Tools: angles panel / target GPS / absolute angles ------------
        ColumnLayout {
            Layout.fillWidth: !root.dockBottom
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: root.dockBottom ? ScreenTools.defaultFontPixelWidth * 18 : -1
            spacing: root._spacing
        // Client build hides these operator-facing diagnostics; dev build keeps them.
        RowLayout {
            Layout.fillWidth: true
            spacing: root._spacing
            visible: QGroundControl.corePlugin.stratumDevBuild

            IconButton {
                iconSource: "/InstrumentValueIcons/dashboard.svg"
                tip: qsTr("Show gimbal and UAV yaw / pitch / roll panel")
                primary: anglesPanel.visible
                onClicked: anglesPanel.visible ? anglesPanel.close() : anglesPanel.open()
            }
            IconButton {
                visible: root._c12Active
                iconSource: "/InstrumentValueIcons/location.svg"
                tip: qsTr("Target GPS estimate")
                primary: targetGpsPanel.visible
                onClicked: targetGpsPanel.visible ? targetGpsPanel.close() : targetGpsPanel.open()
            }
        }

        // ---- AI ------------------------------------------------------------
        RowLayout {
            Layout.fillWidth: true
            spacing: root._spacing

            Switch {
                text: qsTr("AI")
                ToolTip.visible: hovered
                ToolTip.text: qsTr("Enable / disable on-camera AI detection")
                ToolTip.delay: 400
                checked: QGroundControl.videoManager.c12AiEnabled
                onClicked: {
                    var enabled = !QGroundControl.videoManager.c12AiEnabled
                    var sent = QGroundControl.videoManager.setC12AiEnabled(enabled)
                    checked = Qt.binding(function() { return QGroundControl.videoManager.c12AiEnabled })
                    root.statusMessage(sent
                        ? (enabled ? qsTr("AI enable command sent") : qsTr("AI disable command sent"))
                        : qsTr("AI command failed"))
                }
            }

        }

        // ---- False-colour palette -----------------------------------------
        RowLayout {
            Layout.fillWidth: true
            spacing: root._spacing

            QGCColoredImage {
                source: "/InstrumentValueIcons/color-palette.svg"
                color: root._accentDim
                Layout.preferredHeight: root._iconSize
                Layout.preferredWidth: root._iconSize
                sourceSize.height: root._iconSize
                fillMode: Image.PreserveAspectFit
                Layout.alignment: Qt.AlignVCenter

                HoverHandler { id: paletteIconHover }
                ToolTip.visible: paletteIconHover.hovered
                ToolTip.text: qsTr("Thermal false-colour palette")
                ToolTip.delay: 400
            }
            QGCComboBox {
                id: paletteCombo
                Layout.fillWidth: true
                textRole: "text"
                model: ListModel {
                    ListElement { text: qsTr("Normal");        code: "palette-off" }
                    ListElement { text: qsTr("White Hot");     code: "palette-01" }
                    ListElement { text: qsTr("Black Hot");     code: "palette-0b" }
                    ListElement { text: qsTr("Red Hot");       code: "palette-08" }
                    ListElement { text: qsTr("Iron Red");      code: "palette-04" }
                    ListElement { text: qsTr("Rainbow");       code: "palette-05" }
                    ListElement { text: qsTr("Glimmer Night"); code: "palette-06" }
                    ListElement { text: qsTr("Aurora");        code: "palette-07" }
                    ListElement { text: qsTr("Sepia");         code: "palette-03" }
                    ListElement { text: qsTr("Jungle");        code: "palette-09" }
                    ListElement { text: qsTr("Medical");       code: "palette-0a" }
                    ListElement { text: qsTr("Glory Hot");     code: "palette-0c" }
                }
                onActivated: (index) => {
                    const code = model.get(index).code
                    if (root._send(code)) {
                        root.statusMessage(qsTr("Palette: %1").arg(model.get(index).text))
                    }
                }
            }
        }
        }
    }

    // STRATUM #51: single status notification on record start/stop (no popups).
    Connections {
        target: QGroundControl.videoManager
        function onRecordingChanged() {
            root.statusMessage(QGroundControl.videoManager.recording
                ? qsTr("⬤ Recording started")
                : qsTr("■ Recording saved to Desktop\\recording"))
        }
    }
}
