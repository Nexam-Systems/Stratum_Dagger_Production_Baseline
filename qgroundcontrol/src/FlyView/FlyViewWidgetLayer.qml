import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import QtQuick.Effects

import QtLocation
import QtPositioning
import QtQuick.Window
import QtQml.Models

import QGroundControl
import QGroundControl.Controls
import QGroundControl.FactControls
import QGroundControl.FlyView
import QGroundControl.FlightMap
import QGroundControl.Viewer3D

// This is the ui overlay layer for the widgets/tools for Fly View
Item {
    id: _root

    property var    parentToolInsets
    property var    totalToolInsets:        _totalToolInsets
    property var    mapControl
    property var    engagementController    // STRATUM: forwarded to the Engage trigger
    property bool   cameraMaximized:        false   // STRATUM: video is the maximized window
    property bool panelExpanded: true
    readonly property real commandPanelWidth: Math.min(138, Math.max(122, width * 0.11))
    property alias previewSlot: toolStrip.previewSlot
    // KAN-59: holds can start on either edge. Prefer whichever panel currently has one.
    readonly property bool _leftHoldActive: leftMissionPanel.holdCommand !== ""
    readonly property real holdProgress: _leftHoldActive ? leftMissionPanel.holdProgress : toolStrip.holdProgress
    readonly property string holdCommand: _leftHoldActive ? leftMissionPanel.holdCommand : toolStrip.holdCommand
    readonly property bool holdComplete: _leftHoldActive ? leftMissionPanel.holdComplete : toolStrip.holdComplete
    readonly property color holdColor: _leftHoldActive ? leftMissionPanel.holdColor : toolStrip.holdColor     // KAN-53: hold bar colour (button colour once complete)

    function cancelMissionHolds() {
        if (leftMissionPanel)
            leftMissionPanel.cancelHolds()
        if (toolStrip)
            toolStrip.cancelHolds()
    }
    property var    standoffController              // STRATUM: forwarded to the dropper drop check
    property var    viewer3DScene                   // STRATUM KAN-59: loaded 3D scene, for center-on-vehicle
    property string standoffAutoEngageWarning: ""
    property var    _standoffParamObject: null

    // FactPanelController locks onto whichever vehicle is active when it is created.
    // The fly view outlives connect, so a controller created at startup would talk to
    // the offline vehicle and miss STDF_AUTO_ENG_EN. Create one at the moment of the write.
    Component {
        id: standoffParamComponent
        FactPanelController { }
    }

    function _freshStandoffParams() {
        if (_standoffParamObject) {
            _standoffParamObject.destroy()
            _standoffParamObject = null
        }
        _standoffParamObject = standoffParamComponent.createObject(_root)
        return _standoffParamObject
    }

    // Writes the firmware auto-engage parameters. The vehicle, not the GCS, changes mode.
    function _pushStandoffAutoEngage(enabled, seconds) {
        standoffAutoEngageWarning = ""
        var vehicle = _activeVehicle
        if (!vehicle || !vehicle.parameterManager || !vehicle.parameterManager.parametersReady) {
            standoffAutoEngageWarning = qsTr("Vehicle parameters are still loading. Auto engage was not sent.")
            return
        }
        var params = _freshStandoffParams()
        if (!params) {
            standoffAutoEngageWarning = qsTr("Could not reach the vehicle parameters. Auto engage was not sent.")
            return
        }
        // Current firmware names this STDF_ENG_AUTO_EN. Keep the older name as a fallback.
        var enableName = ""
        if (params.parameterExists(-1, "STDF_ENG_AUTO_EN"))
            enableName = "STDF_ENG_AUTO_EN"
        else if (params.parameterExists(-1, "STDF_AUTO_ENG_EN"))
            enableName = "STDF_AUTO_ENG_EN"
        if (!enabled) {
            if (enableName !== "")
                params.getParameterFact(-1, enableName).value = 0
            return
        }
        if (enableName === "") {
            standoffAutoEngageWarning = qsTr("STDF_ENG_AUTO_EN is not on this vehicle. Auto engage was not sent.")
            console.warn(standoffAutoEngageWarning)
            return
        }
        params.getParameterFact(-1, enableName).value = 1
        if (!params.parameterExists(-1, "STDF_ENG_TMR")) {
            standoffAutoEngageWarning = qsTr("STDF_ENG_TMR is not on this vehicle. The hold time was not sent.")
            console.warn(standoffAutoEngageWarning)
            return
        }
        params.getParameterFact(-1, "STDF_ENG_TMR").value = Math.max(0, Math.min(300, seconds))
    }

    property var    _activeVehicle:         QGroundControl.multiVehicleManager.activeVehicle
    property var    _planMasterController:  globals.planMasterControllerFlyView
    property var    _missionController:     _planMasterController.missionController
    property var    _geoFenceController:    _planMasterController.geoFenceController
    property var    _rallyPointController:  _planMasterController.rallyPointController
    property var    _guidedController:      globals.guidedControllerFlyView
    property real   _margins:               ScreenTools.defaultFontPixelWidth / 2
    property real   _toolsMargin:           ScreenTools.defaultFontPixelWidth * 0.75
    property rect   _centerViewport:        Qt.rect(0, 0, width, height)
    property real   _rightPanelWidth:       ScreenTools.defaultFontPixelWidth * 30
    property real   _layoutMargin:          ScreenTools.defaultFontPixelWidth * 0.75
    property bool   _layoutSpacing:         ScreenTools.defaultFontPixelWidth
    property bool   _showSingleVehicleUI:   true

    // STRATUM: AOP edit + standoff-entry actions were relocated to the top ribbon
    // (FlyViewToolBar). These functions keep the logic here (where the standoff panel
    // and the AOP map editor live) and are invoked from FlyView.qml's ribbon wiring.
    function startAOP() {
        cancelMissionHolds()
        standoffPanel.close()
        mapControl.startAOPEdit()
    }
    function toggleStandoff() {
        cancelMissionHolds()
        if (mapControl && mapControl._aopEditMode) mapControl.cancelAOPEdit()
        standoffPanel.toggle()
    }

    // STRATUM: opens the Set Standoff panel (if not already visible) and pre-fills
    // the target lat/lon fields with the coordinate the operator picked from the map
    // click menu. The panel's own textChanged handlers push the pending marker.
    function openStandoffWithTarget(coordinate) {
        if (!coordinate || !coordinate.isValid) {
            return
        }
        cancelMissionHolds()
        if (mapControl && mapControl._aopEditMode) mapControl.cancelAOPEdit()
        if (!standoffPanel.visible) {
            standoffPanel.open()
        }
        standoffLatField.text = coordinate.latitude.toFixed(7)
        standoffLonField.text = coordinate.longitude.toFixed(7)
        // STRATUM KAN-35: plot the fetched target as the blue pending marker straight away —
        // the same marker a standoff map-pick produces. Drive pick mode + the pending
        // coordinate explicitly (after setting the fields, so this value wins) so the pointer
        // reliably appears at the fetched location. The standoff panel's existing lifecycle
        // then takes over: cancelling clears the marker, reopening re-plots the retained
        // lat/lon, and "Set Standoff" fixes the engaged (red) marker.
        if (mapControl) {
            mapControl.startStandoffPick()
            mapControl.setStandoffPendingCoordinate(coordinate)
        }
    }

    on_ActiveVehicleChanged: {
        if (standoffPanel) standoffPanel.close()
        if (standoffLatField) standoffLatField.text = ""
        if (standoffLonField) standoffLonField.text = ""
    }
    onPanelExpandedChanged: if (!panelExpanded) {
        cancelMissionHolds()
        if (standoffPanel) standoffPanel.close()
    }

    function fetchCameraTarget() {
        const estimator = cameraTargetEstimatorComponent.createObject(_root)
        const estimate = estimator ? estimator.computeEstimate() : null
        if (estimator) {
            estimator.destroy()
        }
        const usable = estimate && (estimate.status === "VALID" || estimate.status === "DEGRADED")
                       && typeof estimate.latitude === "number" && typeof estimate.longitude === "number"
                       && isFinite(estimate.latitude) && isFinite(estimate.longitude)
        if (!usable) {
            QGroundControl.showMessageDialog(_root, qsTr("Fetch Target"),
                                             qsTr("Camera target estimate unavailable: %1")
                                                 .arg(estimate && estimate.reason ? estimate.reason : qsTr("no estimate")))
            return
        }
        openStandoffWithTarget(QtPositioning.coordinate(estimate.latitude, estimate.longitude))
    }

    Component {
        id: cameraTargetEstimatorComponent

        TargetGpsEstimate {
            visible:            false
            vehicle:            QGroundControl.multiVehicleManager.activeVehicle
            gimbalYawDegrees:   QGroundControl.videoManager.c12YawDegrees
            gimbalPitchDegrees: QGroundControl.videoManager.c12PitchDegrees
            gimbalRollDegrees:  QGroundControl.videoManager.c12RollDegrees
            gimbalTimestampMs:  QGroundControl.videoManager.c12AttitudeTimestampMs
        }
    }

    QGCPalette { id: qgcPal; colorGroupEnabled: true }

    // STRATUM: AOP edit-mode action bar. Shown only while defining the Area of
    // Operations. "Apply changes" is present only when a vehicle is connected,
    // because committing the boundary uploads it to the vehicle as an inclusion
    // geofence; with no vehicle the operator can still lay out and lock the AOP.
    Rectangle {
        id:                         aopEditBar
        visible:                    mapControl && mapControl._aopEditMode
        z:                          QGroundControl.zOrderTopMost
        anchors.horizontalCenter:   parent.horizontalCenter
        anchors.top:                parent.top
        anchors.topMargin:          _toolsMargin * 2
        radius:                     _margins
        color:                      qgcPal.window
        border.color:               qgcPal.groupBorder
        border.width:               1
        width:                      aopBarColumn.width + _toolsMargin * 4
        height:                     aopBarColumn.height + _toolsMargin * 2

        ColumnLayout {
            id:                 aopBarColumn
            anchors.centerIn:   parent
            spacing:            _toolsMargin

            RowLayout {
                id:                 aopBarRow
                Layout.alignment:   Qt.AlignHCenter
                spacing:            _toolsMargin * 2

                QGCLabel {
                    text:       qsTr("Defining Area of Operations")
                    font.bold:  true
                }

                QGCButton {
                    text:       qsTr("Cancel")
                    onClicked:  mapControl.cancelAOPEdit()
                }

                QGCButton {
                    text:       qsTr("Apply changes")
                    primary:    true
                    visible:    _activeVehicle !== null
                    onClicked:  mapControl.applyAOPEdit()
                }
            }

            // STRATUM: amber warning shown while no vehicle is connected. The AOP can
            // be laid out offline, but it only commits as an inclusion geofence once a
            // vehicle link exists - hence there is deliberately no Apply button above
            // until a vehicle connects. This bar tells the operator exactly that.
            Rectangle {
                id:                 aopNoVehicleWarning
                Layout.alignment:   Qt.AlignHCenter
                visible:            _activeVehicle === null
                width:              aopWarningLabel.width + _toolsMargin * 3
                height:             aopWarningLabel.height + _toolsMargin * 1.5
                radius:             _margins / 2
                color:              "#F2C200"

                QGCLabel {
                    id:                     aopWarningLabel
                    anchors.centerIn:       parent
                    width:                  ScreenTools.defaultFontPixelWidth * 42
                    wrapMode:               Text.WordWrap
                    horizontalAlignment:    Text.AlignHCenter
                    color:                  "black"
                    text:                   qsTr("No vehicle connected. This AOP is being laid out locally and will be uploaded as an inclusion geofence once a vehicle is connected.")
                }
            }

            // STRATUM: red warning shown when the last Apply was rejected because at
            // least one AOP vertex sat farther than the "Max AOP Distance" setting
            // (Application Settings -> General -> STRATUM Operational Limits) from the
            // enforcement anchor (vehicle home / vehicle / map centre).
            Rectangle {
                id:                 aopRangeRejectWarning
                Layout.alignment:   Qt.AlignHCenter
                visible:            mapControl && mapControl._aopRangeReject
                width:              aopRangeRejectLabel.width + _toolsMargin * 3
                height:             aopRangeRejectLabel.height + _toolsMargin * 1.5
                radius:             _margins / 2
                color:              qgcPal.lightTheme ? qgcPal.colorRed : "#EF5350"

                QGCLabel {
                    id:                     aopRangeRejectLabel
                    anchors.centerIn:       parent
                    width:                  ScreenTools.defaultFontPixelWidth * 46
                    wrapMode:               Text.WordWrap
                    horizontalAlignment:    Text.AlignHCenter
                    color:                  "white"
                    text:                   qsTr("Apply rejected: one or more AOP vertices are farther than the configured Max AOP Distance (%1 m). Pull the outer vertices inward and try again.")
                                                .arg(Math.round(QGroundControl.settingsManager.flyViewSettings.maxAOPDistance.rawValue))
                }
            }
        }
    }

    QGCToolInsets {
        id:                     _totalToolInsets
        leftEdgeTopInset:       leftMissionPanel.visible ? commandPanelWidth + _toolsMargin : 0
        leftEdgeCenterInset:    leftEdgeTopInset
        leftEdgeBottomInset:    Math.max(leftMissionPanel.visible ? commandPanelWidth + _toolsMargin : 0,
                                        virtualJoystickMultiTouch.visible ? virtualJoystickMultiTouch.leftEdgeBottomInset : parentToolInsets.leftEdgeBottomInset)
        rightEdgeTopInset:      toolStrip.visible ? commandPanelWidth + _toolsMargin : 0
        rightEdgeCenterInset:   rightEdgeTopInset
        rightEdgeBottomInset:   rightEdgeTopInset
        topEdgeLeftInset:       0
        topEdgeCenterInset:     mapScale.topEdgeCenterInset
        topEdgeRightInset:      0
        bottomEdgeLeftInset:    virtualJoystickMultiTouch.visible ? virtualJoystickMultiTouch.bottomEdgeLeftInset : parentToolInsets.bottomEdgeLeftInset
        bottomEdgeCenterInset:  0
        bottomEdgeRightInset:   virtualJoystickMultiTouch.visible ? virtualJoystickMultiTouch.bottomEdgeRightInset : 0
    }

    FlyViewTopRightPanel {
        id:                     topRightPanel
        anchors.top:            parent.top
        anchors.right:          toolStrip.left
        anchors.rightMargin:    _toolsMargin
        maximumHeight:          parent.height

        property real topEdgeRightInset:    height + _layoutMargin
        property real rightEdgeTopInset:    width + _layoutMargin
        property real rightEdgeCenterInset: rightEdgeTopInset
    }

    FlyViewTopRightColumnLayout {
        id:                 topRightColumnLayout
        parent:             toolStrip.additionalControlsSlot
        anchors.top:        parent.top
        anchors.left:       parent.left
        width:              parent.width
        spacing:            _layoutSpacing
        visible:           !topRightPanel.visible

        property real topEdgeRightInset:    childrenRect.height + _layoutMargin
        property real rightEdgeTopInset:    width + _layoutMargin
        property real rightEdgeCenterInset: rightEdgeTopInset
    }

    FlyViewBottomRightRowLayout {
        id:                 bottomRightRowLayout
        visible:            false
        anchors.bottom:     parent.bottom
        anchors.right:      parent.right
        spacing:            _layoutSpacing

        property real bottomEdgeRightInset:     height + _layoutMargin
        property real bottomEdgeCenterInset:    bottomEdgeRightInset
        property real rightEdgeBottomInset:     width + _layoutMargin
    }

    FlyViewMissionCompleteDialog {
        missionController:      _missionController
        geoFenceController:     _geoFenceController
        rallyPointController:   _rallyPointController
    }

    //-- Virtual Joystick
    Loader {
        id:                         virtualJoystickMultiTouch
        z:                          QGroundControl.zOrderTopMost + 1
        anchors.right:              parent.right
        height:                     Math.min(parent.height * 0.25, ScreenTools.defaultFontPixelWidth * 16)
        visible:                    _virtualJoystickEnabled && !QGroundControl.videoManager.fullScreen && !(_activeVehicle ? _activeVehicle.usingHighLatencyLink : false)
        anchors.bottom:             parent.bottom
        anchors.bottomMargin:       bottomLoaderMargin
        anchors.left:               parent.left
        anchors.leftMargin:         (leftMissionPanel.visible ? commandPanelWidth : 0) + _toolsMargin
        anchors.rightMargin:        commandPanelWidth + _toolsMargin
        source:                     "qrc:/qml/QGroundControl/FlyView/VirtualJoystick.qml"
        active:                     _virtualJoystickEnabled && !(_activeVehicle ? _activeVehicle.usingHighLatencyLink : false)

        property real bottomEdgeLeftInset:     parent.height-y
        property bool autoCenterThrottle:      QGroundControl.settingsManager.appSettings.virtualJoystickAutoCenterThrottle.rawValue
        property bool leftHandedMode:          QGroundControl.settingsManager.appSettings.virtualJoystickLeftHandedMode.rawValue
        property bool _virtualJoystickEnabled: QGroundControl.settingsManager.appSettings.virtualJoystick.rawValue
        property real bottomEdgeRightInset:    parent.height-y
        property var  _pipViewMargin:          _pipView.visible ? parentToolInsets.bottomEdgeLeftInset + ScreenTools.defaultFontPixelHeight * 2 :
                                               bottomRightRowLayout.height + ScreenTools.defaultFontPixelHeight * 1.5

        property var  bottomLoaderMargin:      _pipViewMargin >= parent.height / 2 ? parent.height / 2 : _pipViewMargin

        // Width is difficult to access directly hence this hack which may not work in all circumstances
        property real leftEdgeBottomInset:  visible ? bottomEdgeLeftInset + width/18 - ScreenTools.defaultFontPixelHeight*2 : 0
        property real rightEdgeBottomInset: visible ? bottomEdgeRightInset + width/18 - ScreenTools.defaultFontPixelHeight*2 : 0
        property real rootWidth:            _root.width
        property var  itemX:                virtualJoystickMultiTouch.x   // real X on screen

        onRootWidthChanged: virtualJoystickMultiTouch.status == Loader.Ready && visible ? virtualJoystickMultiTouch.item.uiTotalWidth = rootWidth : undefined
        onItemXChanged:     virtualJoystickMultiTouch.status == Loader.Ready && visible ? virtualJoystickMultiTouch.item.uiRealX = itemX : undefined

        //Loader status logic
        onLoaded: {
            if (virtualJoystickMultiTouch.visible) {
                virtualJoystickMultiTouch.item.calibration = true
                virtualJoystickMultiTouch.item.uiTotalWidth = rootWidth
                virtualJoystickMultiTouch.item.uiRealX = itemX
            } else {
                virtualJoystickMultiTouch.item.calibration = false
            }
        }
    }

    FlyViewToolStripActionList {
        id: missionActions
        engagementController: _root.engagementController
        cameraMaximized: _root.cameraMaximized
        standoffController: _root.standoffController
        rtlAbortGate: rtlAbortGate
        onDisplayPreFlightChecklist: {
            preFlightChecklistLoader.active = true
            preFlightChecklistLoader.item.open()
        }
        onDefineAOP: _root.startAOP()
        onSetStandoff: _root.toggleStandoff()
        onFetchCameraTarget: _root.fetchCameraTarget()
    }

    // KAN-59: first six mission commands on the left edge.
    RightMissionPanel {
        id:                     leftMissionPanel
        anchors.left:           parent.left
        anchors.leftMargin:     6 - _toolsMargin
        anchors.top:            parent.top
        anchors.bottom:         parent.bottom
        width:                  _root.commandPanelWidth
        commandSide:            "left"
        popupOpensRight:        true
        vehicle:                _root._activeVehicle
        guidedController:       _root._guidedController
        engagementController:   _root.engagementController
        cameraPrimary:          _root.cameraMaximized
        backgroundOpacity:      Math.max(0, Math.min(1, Number(QGroundControl.settingsManager.flyViewSettings.rightPanelOpacity.rawValue) / 100))
        rtlAbortGate:           rtlAbortGate
        contextActive:          _root.visible && _root.panelExpanded && !(_root.mapControl && _root.mapControl._aopEditMode) && !standoffPanel.visible
        actionModel:            missionActions.model
        z:                      QGroundControl.zOrderWidgets
        visible:                _root.panelExpanded
        onTakeoffRequested: _root._guidedController.showTakeoffDialog()
        onStandoffRequested: _root.toggleStandoff()
        onAopRequested: _root.startAOP()
        onFetchRequested: _root.fetchCameraTarget()
        // STRATUM: 2D/3D is not offered yet. Keep the buttons hidden even if the setting is on.
        showMapDimension:    false
        mapIs3D:             QGCViewer3DManager.displayMode === QGCViewer3DManager.View3D
        onMapDimensionToggled: {
            if (QGCViewer3DManager.displayMode === QGCViewer3DManager.View3D) {
                QGCViewer3DManager.setDisplayMode(QGCViewer3DManager.Map)
            } else if (mapControl) {
                QGCViewer3DManager.requestView3D(mapControl.center)
            }
        }
        onCenterVehicleRequested: {
            if (viewer3DScene && viewer3DScene.focusOnVehicle)
                viewer3DScene.focusOnVehicle()
        }
    }

    RightMissionPanel {
        id:                     toolStrip
        anchors.right:          parent.right
        anchors.rightMargin:    6 - _toolsMargin
        commandSide:            "right"
        anchors.top:            parent.top
        anchors.bottom:         parent.bottom
        width:                  _root.commandPanelWidth
        vehicle:                _root._activeVehicle
        guidedController:       _root._guidedController
        engagementController:    _root.engagementController
        cameraPrimary:           _root.cameraMaximized
        // STRATUM KAN-51: admin-set opacity (0-100 %) of the panel background and border.
        backgroundOpacity:       Math.max(0, Math.min(1, Number(QGroundControl.settingsManager.flyViewSettings.rightPanelOpacity.rawValue) / 100))
        rtlAbortGate:            rtlAbortGate
        contextActive:           _root.visible && _root.panelExpanded && !(_root.mapControl && _root.mapControl._aopEditMode) && !standoffPanel.visible
        actionModel:             missionActions.model
        z:                      QGroundControl.zOrderWidgets
        visible:                _root.panelExpanded
        onTakeoffRequested: _root._guidedController.showTakeoffDialog()
        onStandoffRequested: _root.toggleStandoff()
        onAopRequested: _root.startAOP()
        onFetchRequested: _root.fetchCameraTarget()
    }

    // STRATUM Issue #4 / Phase 0: battery-aware RTL Point-of-No-Return decision countdown.
    RTLPointOfNoReturnEstimator {
        id:      rtlPnrEstimator
        vehicle: _root._activeVehicle
    }

    // STRATUM Issue #42 / Block-1: Layer 1 RTL & Abort gating layered on the estimator.
    // Read-only -- computes rtlAllowed / abortAllowed that gray the controls; never commands.
    RTLAbortGate {
        id:        rtlAbortGate
        estimator: rtlPnrEstimator
        vehicle:   _root._activeVehicle
    }

    // STRATUM KAN-21: the RTL-PNR countdown clock and the abort-budget counter were
    // moved off the map onto the top status bar (StratumStatusBar). The estimator and
    // gate objects above stay here read-only so they can still gray the RTL / Abort
    // controls on the mission panel; only the on-map widget was removed.

    VehicleWarnings {
        anchors.centerIn:   parent
        z:                  QGroundControl.zOrderTopMost
    }

    // STRATUM: Standoff entry panel. Opened by the crimson "Set Standoff" strip
    // command; sits beside the strip (top-aligned with the button) rather than over
    // the map centre. The operator either types the target lat/lon or clicks the map
    // while the crosshair pick cursor is active (FlyViewMap._standoffPickMode) - both
    // paths fill the same fields, and the last writer wins. Commit goes through
    // StandoffController.beginStandoff, which sends the web-UI standoff contract
    // (cmd 31010 params + 31011 activate) to the bridge companion computer.
    Rectangle {
        id:                 standoffPanel
        visible:            false
        z:                  QGroundControl.zOrderTopMost
        anchors.right:      parent.right
        anchors.rightMargin: Math.min(toolStrip.width + _toolsMargin, Math.max(0, _root.width - width - _toolsMargin))
        // KAN-53: lined up with the Standoff button (top-aligned with the panel until it is opened),
        // and kept fully on screen.
        y:                  isNaN(_anchorCenterY) ? toolStrip.y
                                                  : Math.max(_toolsMargin, Math.min(_root.height - height - _toolsMargin, _anchorCenterY - height / 2))
        radius:             _margins
        color:              qgcPal.window
        border.color:       "#D11A35"
        border.width:       1
        width:              Math.min(_root.width - 12, standoffPanelGrid.implicitWidth + _toolsMargin * 4)
        height:             Math.min(_root.height, standoffPanelGrid.implicitHeight + _toolsMargin * 4)

        // The target typed or picked into the Lat / Lon fields, or an invalid coordinate. Read
        // straight from the fields: _updatePending() runs from their onTextChanged handlers, where a
        // binding such as _coordValid may not have been refreshed yet (the first map pick drew nothing).
        function _targetFromFields() {
            var lat = parseFloat(standoffLatField.text)
            var lon = parseFloat(standoffLonField.text)
            if (isNaN(lat) || isNaN(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
                return QtPositioning.coordinate()
            }
            return QtPositioning.coordinate(lat, lon)
        }
        property bool _coordValid: _targetFromFields().isValid

        // STRATUM: set when the last commit was rejected for being outside the AOP.
        property bool _aopReject: false

        // KAN-53: vertical centre (this layer's coordinates) of the Standoff button; NaN until opened.
        property real _anchorCenterY: NaN

        // STRATUM #98: single geometry/validation model for the panel. Fed straight from the
        // panel fields; limits come from Admin settings > Standoff limits.
        StandoffGeometry {
            id:              standoffGeometry
            targetLatitude:  parseFloat(standoffLatField.text)
            targetLongitude: parseFloat(standoffLonField.text)
            targetAltitude:  parseFloat(standoffAltitudeField.text)
            distance:        parseFloat(standoffDistanceField.text)
            height:          parseFloat(standoffHeightField.text)
            direction:       parseFloat(standoffDirectionField.text)
            gcsCoordinate:   QGroundControl.qgcPositionManger.gcsPosition
            function onChanged() { standoffPanel._applyFoundElevation() }
            function onTargetElevationFound(latitude, longitude, amslMeters) {
                var current = standoffPanel._targetFromFields()
                if (!current.isValid)
                    return
                if (Math.abs(current.latitude - latitude) > 1e-6 || Math.abs(current.longitude - longitude) > 1e-6)
                    return
                standoffAltitudeField.text = Number(amslMeters).toFixed(0)
            }
        }
        // Set Standoff is blocked until altitude, distance, height and direction are valid.
        // The link-range warning is deliberately NOT part of this: it never blocks the command.
        readonly property bool _inputsValid: standoffGeometry.altitudeError === ""
                                             && standoffGeometry.distanceError === ""
                                             && standoffGeometry.heightError === ""
                                             && standoffGeometry.directionError === ""

        // "--" when the value cannot be computed (missing input, no GCS position).
        function _fmtM(value, digits) {
            return isFinite(value) ? qsTr("%1 m").arg(value.toFixed(digits)) : "--"
        }

        function open() {
            standoffAutoEngageWarning = ""
            _anchorCenterY = toolStrip.standoffAnchorCenterY()
            visible = true
            if (mapControl) {
                mapControl.startStandoffPick()
                mapControl.setStandoffDraft(standoffGeometry)   // map draws the draft ring and slot from it
                if (!mapControl.standoffCmdController.awaitingAck) {
                    mapControl.standoffCmdController.clearRejected()   // never show a stale rejection on reopen
                }
                _updatePending()   // fields may still hold a valid target from last use
            }
        }
        function close() {
            visible = false
            if (mapControl) {
                mapControl.stopStandoffPick()
                mapControl.standoffCmdController.clearRejected()
            }
        }
        // Any edit after a rejection starts a fresh draft: the rejected marker goes away.
        function _inputEdited() {
            if (mapControl && mapControl.standoffCmdController.rejected) {
                mapControl.standoffCmdController.clearRejected()
            }
        }

        // Standoff acknowledged by the vehicle (or, on Dropper, sent): the panel's job is done.
        Connections {
            target: mapControl ? mapControl.standoffCmdController : null
            function onStandoffAccepted() { standoffPanel.close() }
        }
        function toggle() {
            if (visible) {
                close()
            } else {
                open()
            }
        }

        // STRATUM: single writer of the map's interim (blue) target marker. Runs on
        // every lat/lon edit - map picks land here too, since a pick writes the same
        // fields. An invalid pair clears the marker rather than leaving it stale.

        // Last lat/lon we asked the offline elevation tiles about. A new point clears AMSL
        // so a previous point's elevation cannot be sent for the new one.
        property string _elevationKey: ""

        readonly property bool _isDagger: QGroundControl.settingsManager.appSettings.stratumProfile.rawValue === 2
        readonly property real _homeAltitudeAmsl: {
            if (!_activeVehicle || _activeVehicle.homePositionState !== Vehicle.HomePositionConfirmed)
                return NaN
            var alt = _activeVehicle.homePosition.altitude
            return isFinite(alt) ? alt : NaN
        }
        readonly property real _commandedHeight: {
            // Read the notifying inputs so this updates when elevation or H changes.
            var _deps = standoffGeometry.targetAltitude + standoffGeometry.height
            return standoffGeometry.commandedHeightAboveHome(_homeAltitudeAmsl)
        }
        readonly property bool _heightReady: !_isDagger || isFinite(_commandedHeight)

        function _refreshTargetElevation() {
            var coordinate = _targetFromFields()
            if (!coordinate.isValid) {
                _elevationKey = ""
                standoffAltitudeField.text = ""
                return
            }
            var key = coordinate.latitude.toFixed(7) + "," + coordinate.longitude.toFixed(7)
            if (key === _elevationKey)
                return
            _elevationKey = key
            standoffAltitudeField.text = ""
            standoffGeometry.requestTargetElevation(coordinate.latitude, coordinate.longitude)
            _applyFoundElevation()
        }
        function _applyFoundElevation() {
            if (!isFinite(standoffGeometry.foundElevation))
                return
            var current = _targetFromFields()
            if (!current.isValid)
                return
            if (Math.abs(current.latitude - standoffGeometry.foundLatitude) > 1e-6)
                return
            if (Math.abs(current.longitude - standoffGeometry.foundLongitude) > 1e-6)
                return
            standoffAltitudeField.text = standoffGeometry.foundElevation.toFixed(0)
        }

        function _updatePending() {
            // A fresh target edit clears any prior AOP rejection.
            _aopReject = false
            _refreshTargetElevation()
            if (!mapControl) {
                return
            }
            const coordinate = _targetFromFields()
            if (coordinate.isValid) {
                if (!mapControl.isCoordinateInsideAOP(coordinate)) {
                    _aopReject = true
                    mapControl.setStandoffPendingCoordinate(QtPositioning.coordinate())
                    return
                }
                mapControl.setStandoffPendingCoordinate(coordinate)
            } else {
                mapControl.setStandoffPendingCoordinate(QtPositioning.coordinate())
            }
        }

        // Crosshair map pick -> fields.
        Connections {
            target: mapControl
            function onStandoffTargetPicked(coordinate) {
                standoffLatField.text = coordinate.latitude.toFixed(7)
                standoffLonField.text = coordinate.longitude.toFixed(7)
            }
            // Draft slot dragged on the map: only the direction changes. 0.1 degree resolution,
            // wrapped so 359.96 becomes 0.0 rather than the invalid 360.0.
            function onStandoffSlotDragged(bearing) {
                standoffDirectionField.text = ((Math.round(bearing * 10) / 10) % 360).toFixed(1)
            }
            // Draft ring edge dragged on the map: only the distance changes, whole metres,
            // kept inside the configured radius limits so a drag never makes the input invalid.
            function onStandoffRingDragged(distance) {
                var r = Math.round(distance)
                r = Math.min(standoffGeometry.maxDistance, Math.max(standoffGeometry.minDistance, r))
                standoffDistanceField.text = r.toString()
            }
        }

        DeadMouseArea { anchors.fill: parent }

        ScrollView {
            anchors.fill: parent
            anchors.margins: _toolsMargin * 2
            contentWidth: availableWidth
            clip: true

        GridLayout {
            id:                 standoffPanelGrid
            width:              parent.width
            columns:            2
            columnSpacing:      ScreenTools.defaultFontPixelWidth
            rowSpacing:         ScreenTools.defaultFontPixelHeight / 2

            QGCLabel {
                Layout.columnSpan:  2
                text:               qsTr("Set Standoff")
                font.bold:          true
            }

            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                wrapMode:            Text.WordWrap
                text:                qsTr("Enter the target position, or click the map with the crosshair cursor.")
            }

            QGCLabel { text: qsTr("Latitude") }
            QGCTextField {
                id:                    standoffLatField
                Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 16
                unitsLabel:            qsTr("deg")
                showUnits:             true
                inputMethodHints:      Qt.ImhFormattedNumbersOnly
                onTextChanged: {
                    standoffPanel._updatePending()
                    standoffPanel._inputEdited()
                }
            }

            QGCLabel { text: qsTr("Longitude") }
            QGCTextField {
                id:                    standoffLonField
                Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 16
                unitsLabel:            qsTr("deg")
                showUnits:             true
                inputMethodHints:      Qt.ImhFormattedNumbersOnly
                onTextChanged: {
                    standoffPanel._updatePending()
                    standoffPanel._inputEdited()
                }
            }

            QGCLabel { text: qsTr("Altitude (AMSL)") }
            QGCTextField {
                id:                    standoffAltitudeField
                Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 16
                unitsLabel:            qsTr("m")
                showUnits:             true
                inputMethodHints:      Qt.ImhFormattedNumbersOnly
                onTextChanged:         standoffPanel._inputEdited()
            }
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffGeometry.elevationPending
                wrapMode:            Text.WordWrap
                text:                qsTr("Reading elevation for this point…")
            }
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffGeometry.elevationFailed && standoffGeometry.altitudeError !== ""
                color:               qgcPal.lightTheme ? qgcPal.colorYellow : "#F2C200"
                wrapMode:            Text.WordWrap
                text:                qsTr("No offline elevation for this point. Enter Altitude (AMSL).")
            }

            // STRATUM: raw metres / km-h. Dropper sends these verbatim to the bridge.
            // Dagger sends height above home, calculated from this height and the elevations.
            QGCLabel { text: qsTr("Distance") }
            QGCTextField {
                id:                    standoffDistanceField
                Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 16
                text:                  "100"
                unitsLabel:            qsTr("m")
                showUnits:             true
                inputMethodHints:      Qt.ImhFormattedNumbersOnly
                onTextChanged:         standoffPanel._inputEdited()
            }

            QGCLabel { text: qsTr("Height above target") }
            QGCTextField {
                id:                    standoffHeightField
                Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 16
                text:                  "100"
                unitsLabel:            qsTr("m")
                showUnits:             true
                inputMethodHints:      Qt.ImhFormattedNumbersOnly
                onTextChanged:         standoffPanel._inputEdited()
            }

            QGCLabel { text: qsTr("Speed") }
            QGCTextField {
                id:                    standoffSpeedField
                Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 16
                text:                  "30"
                unitsLabel:            qsTr("km/h")
                showUnits:             true
                inputMethodHints:      Qt.ImhFormattedNumbersOnly
                onTextChanged:         standoffPanel._inputEdited()
            }

            QGCLabel { text: qsTr("Direction") }
            QGCTextField {
                id:                    standoffDirectionField
                Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 16
                text:                  "0"
                unitsLabel:            qsTr("deg")
                showUnits:             true
                inputMethodHints:      Qt.ImhFormattedNumbersOnly
                onTextChanged:         standoffPanel._inputEdited()
                // Compass bearing sent to the standoff contract: 0 = N, increasing clockwise.
                validator:             DoubleValidator { bottom: 0; top: 360; decimals: 1 }
            }

            Switch {
                id:                 standoffHoldToggle
                Layout.columnSpan:  2
                text:               qsTr("Auto Engage")
            }

            QGCLabel {
                text:    qsTr("Seconds to hold")
                enabled: standoffHoldToggle.checked
            }
            QGCTextField {
                id:                    standoffHoldSecondsField
                Layout.preferredWidth: ScreenTools.defaultFontPixelWidth * 16
                enabled:               standoffHoldToggle.checked
                text:                  "0"
                unitsLabel:            qsTr("s")
                showUnits:             true
                numericValuesOnly:     true
                inputMethodHints:      Qt.ImhDigitsOnly
                validator:             IntValidator { bottom: 0; top: 300 }
            }

            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffAutoEngageWarning !== ""
                color:               qgcPal.lightTheme ? qgcPal.colorRed : "#EF5350"
                wrapMode:            Text.WordWrap
                text:                standoffAutoEngageWarning
            }

            // STRATUM #98: input errors (configured limits, required fields).
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffGeometry.altitudeError !== ""
                color:               qgcPal.lightTheme ? qgcPal.colorRed : "#EF5350"
                wrapMode:            Text.WordWrap
                text:                standoffGeometry.altitudeError
            }
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffGeometry.distanceError !== ""
                color:               qgcPal.lightTheme ? qgcPal.colorRed : "#EF5350"
                wrapMode:            Text.WordWrap
                text:                standoffGeometry.distanceError
            }
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffGeometry.heightError !== ""
                color:               qgcPal.lightTheme ? qgcPal.colorRed : "#EF5350"
                wrapMode:            Text.WordWrap
                text:                standoffGeometry.heightError
            }
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffGeometry.directionError !== ""
                color:               qgcPal.lightTheme ? qgcPal.colorRed : "#EF5350"
                wrapMode:            Text.WordWrap
                text:                standoffGeometry.directionError
            }

            // STRATUM #98: derived standoff point, updated live as the inputs change.
            QGCLabel {
                Layout.columnSpan:  2
                visible:            standoffGeometry.slotCoordinate.isValid
                text:               qsTr("Standoff point")
                font.bold:          true
            }
            QGCLabel { visible: standoffGeometry.slotCoordinate.isValid; text: qsTr("Latitude") }
            QGCLabel {
                visible: standoffGeometry.slotCoordinate.isValid
                text:    standoffGeometry.slotCoordinate.isValid ? standoffGeometry.slotCoordinate.latitude.toFixed(7) : ""
            }
            QGCLabel { visible: standoffGeometry.slotCoordinate.isValid; text: qsTr("Longitude") }
            QGCLabel {
                visible: standoffGeometry.slotCoordinate.isValid
                text:    standoffGeometry.slotCoordinate.isValid ? standoffGeometry.slotCoordinate.longitude.toFixed(7) : ""
            }
            QGCLabel { visible: standoffGeometry.slotCoordinate.isValid; text: qsTr("Altitude (AMSL)") }
            QGCLabel {
                visible: standoffGeometry.slotCoordinate.isValid
                text:    standoffPanel._fmtM(standoffGeometry.slotAltitude, 1)
            }
            QGCLabel { visible: standoffGeometry.slotCoordinate.isValid; text: qsTr("Slant range") }
            QGCLabel {
                visible: standoffGeometry.slotCoordinate.isValid
                text:    standoffPanel._fmtM(standoffGeometry.slantRange, 1)
            }
            QGCLabel { visible: standoffGeometry.slotCoordinate.isValid; text: qsTr("Distance from GCS") }
            QGCLabel {
                visible: standoffGeometry.slotCoordinate.isValid
                text:    standoffPanel._fmtM(standoffGeometry.gcsDistanceToSlot, 0)
            }

            // STRATUM #98: warning only - never blocks Set Standoff.
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffGeometry.linkRangeExceeded
                color:               qgcPal.lightTheme ? qgcPal.colorYellow : "#F2C200"
                wrapMode:            Text.WordWrap
                text:                qsTr("Standoff point is %1 km from the GCS, beyond the %2 km link range limit. The command is not blocked.")
                                         .arg((standoffGeometry.gcsDistanceToSlot / 1000).toFixed(1))
                                         .arg((standoffGeometry.linkRangeLimit / 1000).toFixed(1))
            }

            // STRATUM: the command needs a vehicle; surface that instead of failing
            // silently inside beginStandoff.
            QGCLabel {
                Layout.columnSpan:  2
                visible:            !_activeVehicle
                color:              qgcPal.lightTheme ? qgcPal.colorYellow : "#F2C200"
                text:               qsTr("No vehicle connected.")
            }
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             _activeVehicle && standoffPanel._isDagger && !isFinite(standoffPanel._homeAltitudeAmsl)
                color:               qgcPal.lightTheme ? qgcPal.colorYellow : "#F2C200"
                wrapMode:            Text.WordWrap
                text:                qsTr("Home altitude is not known yet. Standoff height cannot be calculated until the vehicle reports home.")
            }
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffPanel._isDagger && isFinite(standoffPanel._commandedHeight)
                wrapMode:            Text.WordWrap
                text:                qsTr("Commanded height above home: %1 m").arg(standoffPanel._commandedHeight.toFixed(0))
            }

            // STRATUM: AOP rejection — the standoff target must lie inside the defined
            // Area of Operations (mirrors the web UI's isInsideAOP check).
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             standoffPanel._aopReject
                color:               qgcPal.lightTheme ? qgcPal.colorRed : "#EF5350"
                wrapMode:            Text.WordWrap
                text:                qsTr("Target is outside the defined AOP boundary — standoff rejected.")
            }

            // STRATUM #98: the command was sent; waiting for the vehicle's acknowledgement.
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             mapControl && mapControl.standoffCmdController.awaitingAck
                wrapMode:            Text.WordWrap
                text:                qsTr("Waiting for the vehicle to accept the standoff …")
            }

            // STRATUM #98: the vehicle rejected the command, or did not answer. The values above
            // are kept so they can be corrected; any edit starts a fresh draft.
            QGCLabel {
                Layout.columnSpan:   2
                Layout.maximumWidth: ScreenTools.defaultFontPixelWidth * 34
                visible:             mapControl && mapControl.standoffCmdController.rejected
                color:               qgcPal.lightTheme ? qgcPal.colorRed : "#EF5350"
                wrapMode:            Text.WordWrap
                text:                mapControl ? qsTr("Standoff rejected. %1\nYour values are kept - adjust them and try again.").arg(mapControl.standoffCmdController.rejectReason) : ""
            }

            RowLayout {
                Layout.columnSpan:  2
                Layout.alignment:   Qt.AlignRight
                spacing:            _toolsMargin

                QGCButton {
                    text:       qsTr("Cancel")
                    onClicked:  standoffPanel.close()
                }

                QGCHoldButton {
                    // KAN-53: hold for 1 second to confirm (the hold replaces a separate confirmation).
                    text:       qsTr("Hold to Set Standoff")
                    holdDuration: 1000
                    primary:    true
                    enabled:    standoffPanel._coordValid && !standoffPanel._aopReject && standoffPanel._inputsValid && _activeVehicle !== null
                                && standoffPanel._heightReady
                                && !(mapControl && mapControl.standoffCmdController.awaitingAck)
                    onHeld: {
                        if (!standoffPanel._inputsValid) {
                            return
                        }
                        var distance  = parseFloat(standoffDistanceField.text)
                        var height    = parseFloat(standoffHeightField.text)
                        // Dagger/PX4 adds home AMSL to the commanded height. Send H adjusted by
                        // (target elevation - home elevation) so the vehicle is actually H above
                        // the target, not H above the launch point. Dropper's bridge contract
                        // already takes height above the target, so that path is left unchanged.
                        if (standoffPanel._isDagger) {
                            if (!isFinite(standoffPanel._commandedHeight))
                                return
                            height = standoffPanel._commandedHeight
                        }
                        var speed     = parseFloat(standoffSpeedField.text)
                        var direction = parseFloat(standoffDirectionField.text)   // compass bearing deg, 0=N clockwise
                        if (isNaN(distance) || distance <= 0) { distance = 0 }
                        if (isNaN(height))                    { height   = 0 }
                        if (isNaN(speed)   || speed <= 0)     { speed    = 0 }
                        if (isNaN(direction))                 { direction = 0 }
                        direction = ((direction % 360) + 360) % 360
                        // Negative means auto-engage is off. The seconds are written to STDF_ENG_TMR;
                        // the firmware, not the GCS, switches to Engagement.
                        var holdSeconds = -1
                        if (standoffHoldToggle.checked) {
                            holdSeconds = parseInt(standoffHoldSecondsField.text, 10)
                            if (isNaN(holdSeconds) || holdSeconds < 0) {
                                holdSeconds = 0
                            }
                            if (holdSeconds > 300) {
                                holdSeconds = 300
                            }
                        }
                        var target = QtPositioning.coordinate(parseFloat(standoffLatField.text),
                                                              parseFloat(standoffLonField.text))
                        // AOP enforcement: reject a target outside the defined AOP boundary.
                        if (mapControl && !mapControl.isCoordinateInsideAOP(target)) {
                            standoffPanel._aopReject = true
                            return
                        }
                        standoffPanel._aopReject = false
                        // STRATUM: beginStandoff returns false when the request is refused up front
                        // (e.g. hold point beyond maxGoToLocationDistance); the panel stays open so
                        // the operator can adjust, and the rejection toast comes from Vehicle.cc.
                        // When it returns true the command was sent: the panel stays open while the
                        // vehicle's ACK is pending and closes itself on standoffAccepted; a rejection
                        // or timeout keeps the values here for correction.
                        if (mapControl.standoffCmdController.beginStandoff(distance, height, speed, direction, target, holdSeconds)) {
                            _root._pushStandoffAutoEngage(standoffHoldToggle.checked, holdSeconds < 0 ? 0 : holdSeconds)
                        }
                    }
                }
            }
        }
        }
    }

    MapScale {
        id:                 mapScale
        anchors.left:       parent.left
        anchors.leftMargin: _toolsMargin
        anchors.top:        parent.top
        mapControl:         _mapControl
        autoHide:           true
        visible:            !ScreenTools.isTinyScreen && QGroundControl.corePlugin.options.flyView.showMapScale && QGCViewer3DManager.displayMode !== QGCViewer3DManager.View3D && mapControl.pipState.state === mapControl.pipState.fullState

        property real topEdgeCenterInset: visible ? y + height : 0
    }

    Loader {
        id: preFlightChecklistLoader
        sourceComponent: preFlightChecklistPopup
        active: false
    }

    Component {
        id: preFlightChecklistPopup
        FlyViewPreFlightChecklistPopup {
        }
    }
}
