import QtQuick
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls
import QGroundControl.FlyView

// STRATUM KAN-17 (test UI): unified top status bar. A borderless strip of divider-
// separated label/value cells (STRATUM wordmark, STATE, MODE, positions, ALT/GS/VS,
// GNSS, BATT, standoff distances, TIME at the far right) that reads as part of the
// toolbar ribbon. STATE / GNSS / BATT are clickable and open the standard QGC info
// drawers; the STRATUM wordmark hides the 7-tap admin entry. The NX logo button stays
// in FlyViewToolBar. All data comes from the active vehicle.
Item {
    id: root

    property var  vehicle
    property var  pendingTarget: null
    property var  designatedTarget: null
    property var  standoffController: null
    property bool videoLive: false
    property color ribbonTextColor: qgcPal.text

    // Standoff distance cells (moved into the ribbon's right region, KAN-17). Matches the
    // gating used by RTLDecisionCountdownPanel: only valid while standoff is active and the
    // target coordinate is valid. Values are shown in the app's horizontal distance units.
    readonly property var  _soHome:  (vehicle && vehicle.homePosition && vehicle.homePosition.isValid) ? vehicle.homePosition : null
    readonly property bool _soValid: !!_soHome && !!standoffController && standoffController._standoffActive === true
                                     && standoffController._targetCoordinate && standoffController._targetCoordinate.isValid
    readonly property real _homeStandoffM: _soValid ? _soHome.distanceTo(standoffController._targetCoordinate) : Number.NaN
    readonly property var  _vehCoord: (vehicle && vehicle.coordinate && vehicle.coordinate.isValid) ? vehicle.coordinate : null
    readonly property bool _vehSoValid: !!_vehCoord && !!standoffController && standoffController._standoffActive === true
                                        && standoffController._targetCoordinate && standoffController._targetCoordinate.isValid
    readonly property real _vehStandoffM: _vehSoValid ? _vehCoord.distanceTo(standoffController._targetCoordinate) : Number.NaN
    readonly property real _homeVehM: (_soHome && _vehCoord) ? _soHome.distanceTo(vehicle.coordinate) : Number.NaN

    readonly property var  _facts:  vehicle ? vehicle.vehicle : null
    readonly property var  _gps:    vehicle ? vehicle.gps : null
    readonly property var  _batt:   (vehicle && vehicle.batteries && vehicle.batteries.count > 0) ? vehicle.batteries.get(0) : null
    readonly property var  _thermal: vehicle ? vehicle.thermal : null
    readonly property bool _live:   !!vehicle && (!vehicle.vehicleLinkManager || !vehicle.vehicleLinkManager.communicationLost)
    readonly property var  _target: (pendingTarget && pendingTarget.isValid) ? pendingTarget : designatedTarget

    // Exposed as _activeVehicle so reused toolbar drawer pages (GPSIndicatorPage,
    // VehicleMessageList) resolve the active vehicle from this component's scope.
    readonly property var  _activeVehicle: vehicle

    // Theme-aware status-bar palette:
    //   - Normal theme:        cyan accent. Labels/dividers cyan, data values white.
    //   - High-contrast theme: neon-green accent. Labels white, data values green.
    //   - Light theme: dark cyan labels and dark values on white.
    // Status values (STATE / BATT) carry their own health colours in both themes.
    readonly property bool  _hc:         qgcPal.highContrast
    readonly property color _accent:     qgcPal.lightTheme ? qgcPal.brandingPurple : (_hc ? "#2EE62E" : "#79CBE8")
    readonly property color _labelColor: _hc ? qgcPal.text : _accent
    readonly property color _valueColor: _hc ? _accent : qgcPal.text
    readonly property color _dimColor:   qgcPal.lightTheme ? qgcPal.colorGrey : Qt.rgba(qgcPal.text.r, qgcPal.text.g, qgcPal.text.b, 0.55)

    // Larger, tightly-packed cell typography (KAN-17 feedback).
    readonly property real  _labelFontSize: ScreenTools.smallFontPointSize
    readonly property real  _valueFontSize: ScreenTools.defaultFontPointSize
    readonly property real  _cellPadding:   ScreenTools.defaultFontPixelWidth * 0.75

    QGCPalette { id: qgcPal; colorGroupEnabled: true }

    // Mission-lifecycle STATE classifier (KAN-18); theme colour mapped in _stateColor().
    StratumMissionState {
        id: missionState
        vehicle: root.vehicle
        standoffController: root.standoffController
    }

    // STRATUM KAN-26 (#63): GNSS quality classifier feeding the header badge. Fed from the
    // vehicle GPS facts; the 1 Hz tick below refreshes the sample age and runs an evaluation.
    // Presentation only — the badge never commands flight.
    property double _nowMs:     Date.now()
    property double _gnssLastMs: 0
    StratumGnssQuality {
        id: gnssQuality
        running:    false   // driven by the 1 Hz tick below so sampleAgeSec is fresh each evaluation
        connected:  root._live && !!root._gps
        fixType:    (root._gps && isFinite(Number(root._gps.lock.rawValue)))  ? Number(root._gps.lock.rawValue)  : 0
        satellites: (root._gps && isFinite(Number(root._gps.count.rawValue))) ? Number(root._gps.count.rawValue) : -1
        hdop:       (root._gps && root._gps.hdop) ? Number(root._gps.hdop.rawValue) : NaN
        ephM:       (root._gps && root._gps.horizontalAccuracy) ? Number(root._gps.horizontalAccuracy.rawValue) : NaN
        epvM:       (root._gps && root._gps.verticalAccuracy) ? Number(root._gps.verticalAccuracy.rawValue) : NaN
    }
    // A fresh GPS sample bumps the timestamp; stuck/stale values let the age grow -> BAD.
    Connections {
        target: root._gps ? root._gps.horizontalAccuracy : null
        ignoreUnknownSignals: true
        function onRawValueChanged() { root._gnssLastMs = Date.now() }
    }
    Connections {
        target: root._gps ? root._gps.count : null
        ignoreUnknownSignals: true
        function onRawValueChanged() { root._gnssLastMs = Date.now() }
    }
    Timer {
        interval: 1000; repeat: true; running: true
        onTriggered: {
            root._nowMs = Date.now()
            gnssQuality.sampleAgeSec = root._live ? Math.max(0, (root._nowMs - root._gnssLastMs) / 1000) : 999
            gnssQuality.evaluate()
        }
    }
    // Reset cached quality and counters when the active vehicle changes.
    onVehicleChanged: { root._gnssLastMs = 0; gnssQuality.reset() }

    // STRATUM KAN-21: the RTL-PNR countdown and the abort-budget counter were moved off
    // the map onto this top status bar. Read-only estimator + gate instances compute the
    // values straight from the active vehicle (no side effects, no commands); they mirror
    // the instances the fly-view widget layer uses to gray the RTL / Abort controls.
    RTLPointOfNoReturnEstimator {
        id:      rtlPnrEstimator
        vehicle: root.vehicle
    }
    RTLAbortGate {
        id:        rtlAbortGate
        estimator: rtlPnrEstimator
        vehicle:   root.vehicle
    }

    // Appear at takeoff: once airborne (or in the Takeoff mode), then keep counting.
    readonly property bool  _pnrStarted:  rtlPnrEstimator.airborne
                                 || (!!vehicle && vehicle.armed === true && vehicle.flightMode === qsTr("Takeoff"))
    readonly property int   _pnrSeconds:  rtlPnrEstimator.pnrCountdownSeconds
    readonly property bool  _pnrHasTimer: _pnrSeconds >= 0
    readonly property bool  _isDagger:    QGroundControl.settingsManager.appSettings.stratumProfile.rawValue === 2
    // Distinct amber stand-out colour so RTL PNR / ABORTS read apart from the cyan /
    // neon-green telemetry, in both the normal and high-contrast themes.
    readonly property color _standoutColor: qgcPal.lightTheme ? qgcPal.colorOrange : (_hc ? "#FFD54A" : "#FFB300")
    readonly property color _pnrColor: {
        if (rtlPnrEstimator.pnrStatus === "PNR_REACHED" || rtlPnrEstimator.batteryCritical) return qgcPal.colorRed
        if (!_pnrHasTimer)      return _standoutColor
        if (_pnrSeconds <= 60)  return qgcPal.colorRed
        if (_pnrSeconds <= 120) return qgcPal.colorOrange
        return _standoutColor
    }
    function _clock(seconds) {
        if (seconds === undefined || seconds < 0)
            return "--:--"
        var mm = Math.floor(seconds / 60)
        var ss = Math.floor(seconds % 60)
        return (mm < 10 ? "0" : "") + mm + ":" + (ss < 10 ? "0" : "") + ss
    }

    // STRATUM KAN-54: Microhard link quality polled over Telnet. UL = SNR measured at
    // the air radio (ground->air), DL = SNR measured at the ground radio (air->ground).
    // Cells show only while a radio Telnet session is up; a direction with no fresh
    // reading shows "--" rather than a stale value.
    readonly property var _mhMonitor: QGroundControl.microhardLinkMonitor
    function _snrText(db, valid) {
        return valid ? db + " dB" : "--"
    }
    function _snrColor(db, valid) {
        if (!valid)   return _dimColor
        if (db < 15)  return qgcPal.colorRed
        if (db < 25)  return qgcPal.colorOrange
        return _valueColor
    }

    function _avgTempText() {
        return _thermal && _thermal.freshCount > 0 && isFinite(_thermal.averageC)
               ? _thermal.averageC.toFixed(1) + " \u00b0C" : "--"
    }
    function _thermalColor(severity) {
        if (severity === 3) return qgcPal.colorRed
        if (severity === 2) return qgcPal.colorOrange
        if (severity === 1) return qgcPal.colorGreen
        return _dimColor
    }

    function _num(fact) {
        return (fact && isFinite(Number(fact.rawValue))) ? (Number(fact.value).toFixed(1) + " " + fact.units) : "--"
    }
    function _meters(fact) {
        return (fact && isFinite(Number(fact.rawValue))) ? (Number(fact.value).toFixed(2) + " m") : "--"
    }
    function _dist(meters) {
        if (meters === undefined || isNaN(meters))
            return "--"
        return QGroundControl.unitsConversion.metersToAppSettingsHorizontalDistanceUnits(meters).toFixed(0) + " " + QGroundControl.unitsConversion.appSettingsHorizontalDistanceUnitsString
    }
    function _coord(c) {
        return (c && c.isValid) ? (c.latitude.toFixed(6) + "\u00b0\n" + c.longitude.toFixed(6) + "\u00b0") : "--"
    }
    function _duration(fact) {
        if (!fact || !isFinite(Number(fact.rawValue)))
            return "--:--"
        var s = Math.max(0, Math.floor(Number(fact.rawValue)))
        return String(Math.floor(s / 60)).padStart(2, "0") + ":" + String(s % 60).padStart(2, "0")
    }
    function _uavName() {
        if (!vehicle)
            return "--"
        return "UAV-" + (vehicle.id < 10 ? "0" + vehicle.id : vehicle.id)
    }
    function _stateText() {
        // KAN-25 (#62): company-approved abbreviated STATE header labels.
        return missionState.headerText
    }
    function _stateColor() {
        switch (missionState.key) {
        case "DISCONNECTED":
        case "COMMS_LOST":
        case "ABORTING":       return qgcPal.colorRed
        case "NOT_READY":      return qgcPal.colorYellow
        case "ENGAGING":
        case "RTL":
        case "LANDING":        return qgcPal.colorOrange
        case "TRANSIT_STDOFF": return _accent
        default:               return qgcPal.colorGreen
        }
    }
    // KAN-26 (#63): GNSS badge colour (text still conveys the state, never colour alone).
    function _gnssColor(q) {
        switch (q) {
        case "BEST": return qgcPal.colorGreen
        case "GOOD": return qgcPal.colorOrange
        default:     return qgcPal.colorRed
        }
    }
    function _gnssReasonText(r) {
        switch (r) {
        case "VALID":           return qsTr("OK")
        case "BELOW_THRESHOLD": return qsTr("Below threshold")
        case "LOST_FIX":        return qsTr("No 3D fix")
        case "STALE":           return qsTr("Stale data")
        case "MISSING_FIELD":   return qsTr("Data unavailable")
        case "DISCONNECTED":    return qsTr("Disconnected")
        default:                return r
        }
    }
    function _gnssFixText() {
        if (!root._gps || !isFinite(Number(root._gps.lock.rawValue)))
            return qsTr("--")
        switch (Number(root._gps.lock.rawValue)) {
        case 0:
        case 1:  return qsTr("No Fix")
        case 2:  return qsTr("2D")
        case 3:  return qsTr("3D")
        case 4:  return qsTr("DGPS")
        case 5:  return qsTr("RTK Float")
        case 6:  return qsTr("RTK Fixed")
        default: return String(Number(root._gps.lock.rawValue))
        }
    }
    function _batteryText() {
        return (_batt && _batt.percentRemaining && isFinite(Number(_batt.percentRemaining.rawValue))) ? (Math.round(_batt.percentRemaining.rawValue) + "%") : "--"
    }
    function _batteryVoltage() {
        return (_batt && _batt.voltage && isFinite(Number(_batt.voltage.rawValue))) ? (Number(_batt.voltage.value).toFixed(1) + " V") : "--"
    }
    function _factText(fact, suffix, decimals) {
        if (!fact || !isFinite(Number(fact.rawValue)))
            return "--"
        var d = (decimals === undefined) ? 1 : decimals
        return Number(fact.rawValue).toFixed(d) + (suffix ? suffix : "")
    }
    function _battColor() {
        if (!_batt || !_batt.percentRemaining || !isFinite(Number(_batt.percentRemaining.rawValue)))
            return _valueColor
        var p = Number(_batt.percentRemaining.rawValue)
        if (p <= 15) return qgcPal.colorRed
        if (p <= 30) return qgcPal.colorOrange
        return qgcPal.colorGreen
    }

    // One label-over-value cell. Optionally clickable (opens an info drawer) with a
    // small down-chevron affordance, matching the chevron next to the NX menu mark.
    component Cell: Item {
        id: cell
        property string label: ""
        property string value: ""
        property color valueColor: root._valueColor
        property bool clickable: false
        property bool showChevron: false
        // Optional stable content width (in px). Numeric cells (ALT/GS/VS) use this so a
        // sign flip (negative GS/VS) or digit-count change cannot reflow the whole ribbon.
        property real minContentWidth: 0
        signal cellClicked()
        Layout.fillHeight: true
        Layout.fillWidth: true
        implicitWidth: Math.max(cellCol.implicitWidth, minContentWidth) + root._cellPadding * 2
        implicitHeight: cellCol.implicitHeight

        ColumnLayout {
            id: cellCol
            anchors.centerIn: parent
            spacing: 1
            QGCLabel {
                Layout.alignment: Qt.AlignHCenter
                text: cell.label
                color: root._labelColor
                font.pointSize: root._labelFontSize
            }
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 3
                QGCLabel {
                    horizontalAlignment: Text.AlignHCenter
                    text: cell.value
                    color: cell.valueColor
                    font.bold: true
                    font.pointSize: root._valueFontSize
                }
                QGCLabel {
                    visible: cell.showChevron
                    text: "\u25BE"
                    color: cell.valueColor
                    opacity: 0.85
                    font.pointSize: root._valueFontSize * 0.85
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            enabled: cell.clickable
            cursorShape: cell.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: cell.cellClicked()
        }
    }

    component Divider: Rectangle {
        Layout.preferredWidth: 1
        Layout.topMargin: 6
        Layout.bottomMargin: 6
        Layout.fillHeight: true
        color: root._accent
        opacity: 0.5
    }

    // STRATUM: no enclosing capsule/border -- the cells read as part of the same
    // toolbar ribbon rather than a separate floating pill. Just a transparent
    // container that supplies the inner margins for the cell row.
    Rectangle {
        id: frame
        anchors.fill: parent
        anchors.topMargin: 2
        anchors.bottomMargin: 3
        radius: 0
        color: "transparent"
        border.width: 0

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 0

            // STRATUM wordmark -- also the hidden admin entry: seven quick taps open
            // the password-protected admin settings dialog.
            Item {
                id: wordmarkCell
                Layout.fillHeight: true
                Layout.rightMargin: 6
                Layout.leftMargin: root._cellPadding
                implicitWidth: wordmarkCol.implicitWidth
                implicitHeight: wordmarkCol.implicitHeight

                property int  _tapCount: 0
                property real _firstTapMs: 0

                ColumnLayout {
                    id: wordmarkCol
                    anchors.centerIn: parent
                    spacing: 0
                    QGCLabel { text: "STRATUM"; color: root.ribbonTextColor; font.bold: true; font.pointSize: ScreenTools.mediumFontPointSize; font.letterSpacing: 2; Layout.alignment: Qt.AlignLeft }
                    QGCLabel { text: qsTr("Command & Control"); color: root.ribbonTextColor; font.bold: true; font.pointSize: ScreenTools.smallFontPointSize * 1.05; font.letterSpacing: 0.5; Layout.alignment: Qt.AlignLeft }
                    QGCLabel { text: "v" + QGroundControl.stratumVersion; color: root._dimColor; font.pointSize: ScreenTools.smallFontPointSize * 0.85; Layout.alignment: Qt.AlignLeft }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.ArrowCursor
                    onClicked: {
                        var nowMs = Date.now()
                        if (wordmarkCell._tapCount === 0 || (nowMs - wordmarkCell._firstTapMs) > 3000) {
                            wordmarkCell._tapCount = 1
                            wordmarkCell._firstTapMs = nowMs
                            return
                        }
                        wordmarkCell._tapCount += 1
                        if (wordmarkCell._tapCount >= 7) {
                            wordmarkCell._tapCount = 0
                            wordmarkCell._firstTapMs = 0
                            adminDialogFactory.open()
                        }
                    }
                }

                QGCPopupDialogFactory {
                    id:              adminDialogFactory
                    dialogComponent: adminDialogComponent
                }
                Component {
                    id: adminDialogComponent
                    AdminSettingsDialog { }
                }
            }

            Divider {}
            Cell {
                id: stateCell
                label: qsTr("STATE")
                value: root._stateText()
                valueColor: root._stateColor()
                clickable: true
                showChevron: true
                onCellClicked: mainWindow.showIndicatorDrawer(stateDrawerComponent, stateCell)
            }
            Divider {}
            Cell { label: qsTr("MODE");    value: vehicle ? vehicle.flightMode : "--" }
            Divider {}
            Cell { label: qsTr("UAV POS"); value: root._coord(vehicle ? vehicle.coordinate : null) }
            Divider {}
            Cell { label: qsTr("TGT POS"); value: root._coord(root._target) }
            Divider {}
            Cell { label: qsTr("ALT");     value: root._num(_facts ? _facts.altitudeRelative : null); minContentWidth: ScreenTools.defaultFontPixelWidth * 8 }
            Divider {}
            Cell { label: qsTr("GS");      value: root._num(_facts ? _facts.groundSpeed : null); minContentWidth: ScreenTools.defaultFontPixelWidth * 10 }
            Divider {}
            Cell { label: qsTr("VS");      value: root._num(_facts ? _facts.climbRate : null); minContentWidth: ScreenTools.defaultFontPixelWidth * 10 }
            Divider {}

            // GNSS cell: "GNSS" label over a horizontal HD / VACC / NSAT readout, using the
            // same label+value sizes and colours as the other cells (click -> GPS drawer).
            Item {
                id: gnssCell
                Layout.fillHeight: true
                Layout.fillWidth: true
                implicitWidth: gnssCol.implicitWidth + root._cellPadding * 2
                implicitHeight: gnssCol.implicitHeight

                ColumnLayout {
                    id: gnssCol
                    anchors.centerIn: parent
                    spacing: 1
                    QGCLabel {
                        Layout.alignment: Qt.AlignHCenter
                        text: qsTr("GNSS")
                        color: root._labelColor
                        font.pointSize: root._labelFontSize
                    }
                    // KAN-26 (#63): single BAD / GOOD / BEST quality badge replaces the stacked
                    // HACC / VACC / NSAT metrics. Text (not colour alone) always conveys the state;
                    // tap the cell for the underlying fix / NSAT / HDOP / EPH / EPV / age / reason.
                    QGCLabel {
                        Layout.alignment: Qt.AlignHCenter
                        text:           gnssQuality.quality
                        color:          root._gnssColor(gnssQuality.quality)
                        font.bold:      true
                        font.pointSize: root._valueFontSize
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mainWindow.showIndicatorDrawer(gnssDetailComponent, gnssCell)
                }
            }

            Divider {}

            // BATT cell: percentage (health colour) + pack voltage, shown directly on the
            // ribbon (LINK removed). Click opens the standard battery drawer.
            Item {
                id: battCell
                Layout.fillHeight: true
                Layout.fillWidth: true
                implicitWidth: battCol.implicitWidth + root._cellPadding * 2
                implicitHeight: battCol.implicitHeight

                ColumnLayout {
                    id: battCol
                    anchors.centerIn: parent
                    spacing: 1
                    QGCLabel {
                        Layout.alignment: Qt.AlignHCenter
                        text: qsTr("BATT")
                        color: root._labelColor
                        font.pointSize: root._labelFontSize
                    }
                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: root._cellPadding
                        QGCLabel { text: root._batteryText(); color: root._battColor(); font.bold: true; font.pointSize: root._valueFontSize }
                        QGCLabel { text: root._batteryVoltage(); color: root._valueColor; font.bold: true; font.pointSize: root._valueFontSize }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: mainWindow.showIndicatorDrawer(battDrawerComponent, battCell)
                }
            }

            // One cell for the four ESCs' average; color follows the worst motor.
            Divider {}
            Cell {
                id: motTempCell
                label: qsTr("AVG TEMP")
                value: root._avgTempText()
                valueColor: root._thermalColor(root._thermal ? root._thermal.severity : 0)
                clickable: true
                showChevron: true
                minContentWidth: ScreenTools.defaultFontPixelWidth * 7
                onCellClicked: mainWindow.showIndicatorDrawer(escTempDrawerComponent, motTempCell)
            }

            Divider {}
            Cell { label: qsTr("HOME\u2192STDF"); value: root._dist(root._homeStandoffM); minContentWidth: ScreenTools.defaultFontPixelWidth * 7 }
            Divider {}
            Cell { label: qsTr("VEH\u2192STDF");  value: root._dist(root._vehStandoffM); minContentWidth: ScreenTools.defaultFontPixelWidth * 7 }
            Divider {}
            Cell { label: qsTr("HOME\u2192VEH");  value: root._dist(root._homeVehM); minContentWidth: ScreenTools.defaultFontPixelWidth * 7 }

            // STRATUM KAN-54: Microhard uplink/downlink SNR, next to the RTL-PNR timer.
            Divider { visible: ulSnrCell.visible }
            Cell {
                id: ulSnrCell
                label: qsTr("UL SNR")
                value: root._snrText(root._mhMonitor ? root._mhMonitor.uplinkSnrDb : 0,
                                     root._mhMonitor ? root._mhMonitor.uplinkSnrValid : false)
                valueColor: root._snrColor(root._mhMonitor ? root._mhMonitor.uplinkSnrDb : 0,
                                           root._mhMonitor ? root._mhMonitor.uplinkSnrValid : false)
                visible: !!root._mhMonitor && root._mhMonitor.linkConnected
                minContentWidth: ScreenTools.defaultFontPixelWidth * 6
            }
            Divider { visible: dlSnrCell.visible }
            Cell {
                id: dlSnrCell
                label: qsTr("DL SNR")
                value: root._snrText(root._mhMonitor ? root._mhMonitor.downlinkSnrDb : 0,
                                     root._mhMonitor ? root._mhMonitor.downlinkSnrValid : false)
                valueColor: root._snrColor(root._mhMonitor ? root._mhMonitor.downlinkSnrDb : 0,
                                           root._mhMonitor ? root._mhMonitor.downlinkSnrValid : false)
                visible: !!root._mhMonitor && root._mhMonitor.linkConnected
                minContentWidth: ScreenTools.defaultFontPixelWidth * 6
            }

            // STRATUM KAN-21: RTL-PNR countdown, relocated from the map. Amber stand-out
            // colour (red/orange as the deadline nears) with a pulsing "heartbeat" glow.
            Divider { visible: pnrStatusCell.visible }
            Item {
                id: pnrStatusCell
                Layout.fillHeight: true
                Layout.fillWidth: true
                visible: root._pnrStarted
                implicitWidth: pnrCol.implicitWidth + root._cellPadding * 2
                implicitHeight: pnrCol.implicitHeight

                // Pulsing coloured halo behind the readout (heartbeat: fades out, returns).
                Rectangle {
                    anchors.centerIn: pnrCol
                    width:  pnrCol.implicitWidth + root._cellPadding * 2
                    height: pnrCol.implicitHeight + ScreenTools.defaultFontPixelHeight * 0.4
                    radius: 5
                    color:  Qt.rgba(root._pnrColor.r, root._pnrColor.g, root._pnrColor.b, 0.35)
                    border.width: 1
                    border.color: root._pnrColor
                    SequentialAnimation on opacity {
                        running: pnrStatusCell.visible
                        loops:   Animation.Infinite
                        NumberAnimation { from: 0.25; to: 1.0; duration: 750; easing.type: Easing.InOutSine }
                        NumberAnimation { from: 1.0; to: 0.25; duration: 750; easing.type: Easing.InOutSine }
                    }
                }

                ColumnLayout {
                    id: pnrCol
                    anchors.centerIn: parent
                    spacing: 1
                    QGCLabel {
                        Layout.alignment: Qt.AlignHCenter
                        text: qsTr("RTL PNR")
                        color: root._pnrColor
                        font.bold: true
                        font.pointSize: root._labelFontSize
                    }
                    QGCLabel {
                        Layout.alignment: Qt.AlignHCenter
                        text: root._clock(root._pnrSeconds)
                        color: root._pnrColor
                        font.bold: true
                        font.pointSize: root._valueFontSize
                    }
                }
            }

            // STRATUM KAN-21: remaining abort budget (Dagger only), relocated from the map.
            Divider { visible: abortsStatusCell.visible }
            Item {
                id: abortsStatusCell
                Layout.fillHeight: true
                Layout.fillWidth: true
                visible: root._pnrStarted && root._isDagger
                implicitWidth: abortsCol.implicitWidth + root._cellPadding * 2
                implicitHeight: abortsCol.implicitHeight

                readonly property color _abortColor: rtlAbortGate.abortsRemaining === 0 ? qgcPal.colorRed : root._standoutColor

                ColumnLayout {
                    id: abortsCol
                    anchors.centerIn: parent
                    spacing: 1
                    QGCLabel {
                        Layout.alignment: Qt.AlignHCenter
                        text: qsTr("ABORTS")
                        color: abortsStatusCell._abortColor
                        font.pointSize: root._labelFontSize
                    }
                    QGCLabel {
                        Layout.alignment: Qt.AlignHCenter
                        text: rtlAbortGate.abortsRemaining + "/" + rtlAbortGate.maxAborts
                        color: abortsStatusCell._abortColor
                        font.bold: true
                        font.pointSize: root._valueFontSize
                    }
                }
            }

            Divider {}
            Cell { label: qsTr("TIME");    value: root._duration(_facts ? _facts.flightTime : null) }
        }
    }

    // ---- Click-through info drawers (reuse the standard QGC indicator drawer) ----

    Component {
        id: stateDrawerComponent
        ToolIndicatorPage {
            showExpand: false
            contentComponent: ColumnLayout {
                spacing: ScreenTools.defaultFontPixelHeight / 2

                SettingsGroupLayout {
                    heading: qsTr("Vehicle State")

                    RowLayout {
                        spacing: ScreenTools.defaultFontPixelWidth
                        visible: root.vehicle
                        QGCDelayButton {
                            text: (root.vehicle && root.vehicle.armed) ? qsTr("Disarm") : qsTr("Arm")
                            onActivated: {
                                if (root.vehicle)
                                    root.vehicle.armed = !root.vehicle.armed
                                mainWindow.closeIndicatorDrawer()
                            }
                        }
                    }
                    QGCLabel {
                        visible: !root.vehicle
                        text:    qsTr("No vehicle connected")
                    }
                }

                SettingsGroupLayout {
                    heading: qsTr("Vehicle Messages")

                    QGCLabel {
                        Layout.fillWidth: true
                        wrapMode:         Text.WordWrap
                        color:            qgcPal.warningText
                        visible:          mainWindow.criticalWarningLog.length > 0
                        text:             mainWindow.criticalWarningLog
                    }
                    Loader {
                        id:              stateMsgLoader
                        active:          !!root.vehicle
                        sourceComponent: VehicleMessageList { visible: !noMessages }
                    }
                    QGCLabel {
                        text:    qsTr("No new vehicle messages")
                        visible: !stateMsgLoader.item || stateMsgLoader.item.noMessages
                    }
                }
            }
        }
    }

    // KAN-26 (#63): GNSS quality detail popover (opened by tapping the badge). Shows the raw
    // telemetry behind the badge plus the classification reason. Informational only.
    Component {
        id: gnssDetailComponent
        ToolIndicatorPage {
            showExpand: false
            contentComponent: SettingsGroupLayout {
                heading: qsTr("GNSS Quality")
                LabelledLabel { label: qsTr("Quality:");    labelText: gnssQuality.quality }
                LabelledLabel { label: qsTr("Reason:");     labelText: root._gnssReasonText(gnssQuality.reason) }
                LabelledLabel { label: qsTr("Fix:");        labelText: root._gnssFixText() }
                LabelledLabel { label: qsTr("Satellites:"); labelText: (root._gps && isFinite(Number(root._gps.count.rawValue))) ? String(Number(root._gps.count.rawValue)) : qsTr("--") }
                LabelledLabel { label: qsTr("HDOP:");       labelText: (root._gps && isFinite(Number(root._gps.hdop.rawValue))) ? Number(root._gps.hdop.rawValue).toFixed(2) : qsTr("--") }
                LabelledLabel { label: qsTr("EPH:");        labelText: root._meters(root._gps ? root._gps.horizontalAccuracy : null) }
                LabelledLabel { label: qsTr("EPV:");        labelText: root._meters(root._gps ? root._gps.verticalAccuracy : null) }
                LabelledLabel { label: qsTr("Age:");        labelText: root._live ? (gnssQuality.sampleAgeSec.toFixed(1) + " s") : qsTr("--") }
            }
        }
    }

    Component {
        id: battDrawerComponent
        ToolIndicatorPage {
            showExpand: false
            contentComponent: SettingsGroupLayout {
                heading: qsTr("Battery Status")
                LabelledLabel { label: qsTr("Charge:");   labelText: root._batteryText() }
                LabelledLabel { label: qsTr("Voltage:");  labelText: root._factText(root._batt ? root._batt.voltage : null, " V") }
                LabelledLabel { label: qsTr("Current:");  labelText: root._factText(root._batt ? root._batt.current : null, " A") }
                LabelledLabel { label: qsTr("Consumed:"); labelText: root._factText(root._batt ? root._batt.mahConsumed : null, " mAh", 0) }
            }
        }
    }

    Component {
        id: escTempDrawerComponent
        ToolIndicatorPage {
            showExpand: false
            contentComponent: SettingsGroupLayout {
                heading: qsTr("Motor Temperatures")

                Repeater {
                    model: 4
                    RowLayout {
                        required property int index
                        readonly property var reading: root._thermal && index < root._thermal.sensors.length
                                                       ? root._thermal.sensors[index] : null
                        Layout.fillWidth: true
                        spacing: ScreenTools.defaultFontPixelWidth * 2
                        QGCLabel {
                            text: reading ? reading.name : qsTr("Motor %1").arg(index + 1)
                            Layout.fillWidth: true
                        }
                        QGCLabel {
                            text: reading && isFinite(reading.temperatureC)
                                  ? reading.temperatureC.toFixed(2) + " \u00b0C" : qsTr("N/A")
                            color: root._thermalColor(reading ? reading.severity : 0)
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: ScreenTools.defaultFontPixelWidth * 2
                    QGCLabel { text: qsTr("Average:"); Layout.fillWidth: true }
                    QGCLabel {
                        text: root._avgTempText()
                        color: root._thermalColor(root._thermal ? root._thermal.severity : 0)
                    }
                }
            }
        }
    }
}
