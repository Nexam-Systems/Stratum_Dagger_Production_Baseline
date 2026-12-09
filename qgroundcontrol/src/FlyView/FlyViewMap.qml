import QtQuick
import QtQuick.Controls
import QtLocation
import QtPositioning
import QtQuick.Dialogs
import QtQuick.Layouts

import QGroundControl
import QGroundControl.Controls
import QGroundControl.FlyView
import QGroundControl.FlightMap
import QGroundControl.PlanView

FlightMap {
    id:                         _root
    allowGCSLocationCenter:     true
    allowVehicleLocationCenter: !_keepVehicleCentered
    planView:                   false
    zoomLevel:                  QGroundControl.flightMapZoom
    center:                     QGroundControl.flightMapPosition

    property Item   pipView
    property Item   pipState:                   _pipState
    property var    rightPanelWidth
    property real   rightDockInset:             0       // width of the right control panel hovering over the map's right edge
    property real   leftDockInset:              0       // width of the left control panel hovering over the map's left edge
    property var    planMasterController
    property var    engagementController          // STRATUM: forwarded so a timed standoff hold can engage
    property bool   pipMode:                    false   // true: map is shown in a small pip mode
    property var    toolInsets                          // Insets for the center viewport area

    property var    _activeVehicle:             QGroundControl.multiVehicleManager.activeVehicle
    property var    _planMasterController:      planMasterController
    property var    _geoFenceController:        planMasterController.geoFenceController
    property var    _rallyPointController:      planMasterController.rallyPointController
    property var    _activeVehicleCoordinate:   _activeVehicle ? _activeVehicle.coordinate : QtPositioning.coordinate()
    property real   _toolButtonTopMargin:       parent.height - mainWindow.height + (ScreenTools.defaultFontPixelHeight / 2)
    property real   _toolsMargin:               ScreenTools.defaultFontPixelWidth * 0.75
    property var    _flyViewSettings:           QGroundControl.settingsManager.flyViewSettings
    property bool   _keepMapCenteredOnVehicle:  _flyViewSettings.keepMapCenteredOnVehicle.rawValue

    property bool   _disableVehicleTracking:    false
    property bool   _keepVehicleCentered:       pipMode ? true : false
    property bool   _saveZoomLevelSetting:      true

    // STRATUM: usable map viewport. The TOP is inset below the STRATUM command
    // toolbar. QGCMapPolygonVisuals anchors its editing toolbar (Basic / Circular /
    // Trace / Load KML-SHP) at centerViewport.top; with a full-height rect that top
    // is y=0, hiding those tools behind the toolbar overlay. Insetting fixes that and
    // also keeps any default-polygon reset inside the visible area. FlyViewMap (unlike
    // PlanView's editorMap) declares no centerViewport, so define one here.
    property real   _aopTopInset:               (toolInsets ? toolInsets.topEdgeCenterInset : 0) + ScreenTools.defaultFontPixelHeight
    property rect   centerViewport:             Qt.rect(leftDockInset, _aopTopInset, Math.max(0, width - rightDockInset - leftDockInset), height - _aopTopInset)

    // STRATUM: Area-Of-Operations (AOP) edit state. When true the inclusion
    // geofence polygon becomes interactive (draggable vertices, add/remove)
    // and the Apply/Cancel bar is shown. The AOP is a polygon inclusion fence.
    property bool   _aopEditMode:               false
    // STRATUM: latched true when the last Apply was rejected because an AOP vertex sat
    // farther than flyViewSettings.maxAOPDistance from the enforcement anchor. Consumed
    // by the edit-bar warning in FlyViewWidgetLayer.qml; cleared on the next Apply and
    // on cancel.
    property bool   _aopRangeReject:            false

    // STRATUM: Standoff target pick mode. Driven by the Set Standoff panel in
    // FlyViewWidgetLayer: while active the map cursor is a crosshair and a left
    // click reports the clicked coordinate through standoffTargetPicked() instead
    // of opening the guided-action menu. The panel owns the lifecycle via
    // startStandoffPick() / stopStandoffPick().
    property bool   _standoffPickMode:          false

    // STRATUM: standoff command controller, exposed so the widget-layer panel can
    // commit through beginStandoff().
    readonly property var standoffCmdController: standoffController

    // STRATUM: interim target while the Set Standoff panel is open. Fed by the panel
    // (map pick or valid manual lat/lon entry - the panel is the single writer) and
    // drawn as the draft target icon. Cleared when pick mode ends; on commit the
    // controller's _targetCoordinate takes over and the icon turns solid (active).
    property var    _standoffPendingCoordinate: QtPositioning.coordinate()

    // STRATUM #98: the Set Standoff panel's StandoffGeometry while the panel is open (null
    // otherwise); the map draws the draft ring and slot from it.
    property var    _standoffDraft:             null

    signal standoffTargetPicked(var coordinate)

    // STRATUM #98: the draft slot was dragged on the map; bearing is the new theta [deg true]
    // from the target. The panel writes it to its Direction field (R and H are unchanged).
    signal standoffSlotDragged(real bearing)

    // STRATUM #98: the draft ring edge was dragged on the map; distance is the new R [m] from
    // the target to the pointer. The panel clamps it to the configured limits and writes it to
    // its Distance field (theta and H are unchanged).
    signal standoffRingDragged(real distance)

    // STRATUM: emitted by the map-click "Set standoff here" menu item. Handled in
    // FlyView.qml by opening the Set Standoff panel pre-filled with the coordinate.
    signal setStandoffHereRequested(var coordinate)

    function startStandoffPick() { _standoffPickMode = true }
    function stopStandoffPick() {
        _standoffPickMode = false
        _standoffPendingCoordinate = QtPositioning.coordinate()
        _standoffDraft = null
    }
    function setStandoffPendingCoordinate(coordinate) {
        _standoffPendingCoordinate = coordinate
    }
    function setStandoffDraft(geometry) {
        _standoffDraft = geometry
    }

    // STRATUM: true when the fence model already holds an inclusion polygon with
    // enough vertices to be a real, visible area. A connected vehicle whose fence is
    // empty (or a zero-vertex placeholder) returns false, so we seed our own AOP
    // rather than leave the operator with the edit bar and no shape.
    function _hasUsableAOPPolygon() {
        if (!_geoFenceController) {
            return false
        }
        for (var i = 0; i < _geoFenceController.polygons.count; i++) {
            var poly = _geoFenceController.polygons.get(i)
            if (poly && poly.count >= 3) {
                return true
            }
        }
        return false
    }

    // STRATUM: AOP enforcement for coordinate-bearing commands (e.g. standoff). Mirrors
    // the web UI's isInsideAOP rejection: returns true if the coordinate is allowed —
    // either no usable AOP inclusion polygon is defined, or the coordinate falls inside
    // one. Returns false only when an AOP exists and the coordinate is outside all of it.
    function isCoordinateInsideAOP(coordinate) {
        if (!_geoFenceController || !coordinate || !coordinate.isValid) {
            return true
        }
        var haveAOP = false
        for (var i = 0; i < _geoFenceController.polygons.count; i++) {
            var poly = _geoFenceController.polygons.get(i)
            if (poly && poly.inclusion && poly.count >= 3) {
                haveAOP = true
                if (poly.containsCoordinate(coordinate)) {
                    return true
                }
            }
        }
        return !haveAOP
    }

    // STRATUM: seed the default AOP box from the map CENTRE using fixed metric
    // offsets, NOT pixel->coordinate conversion. toCoordinate() returns an invalid
    // coordinate whenever the 2D map is not the actively rendered surface (3D viewer
    // up) or not yet laid out, which collapses addInclusionPolygon() to a zero-area,
    // invisible polygon. The map centre is always valid while the map exists.
    function _seedAOPPolygon() {
        if (!_geoFenceController) {
            return false
        }
        var center = _root.center
        if (!center || !center.isValid) {
            console.log("STRATUM AOP: map centre invalid; cannot seed polygon")
            return false
        }
        var halfBox          = 750  // metres; addInclusionPolygon insets this ~0.75
        var topLeftCoord     = center.atDistanceAndAzimuth(halfBox, -90).atDistanceAndAzimuth(halfBox, 0)
        var bottomRightCoord = center.atDistanceAndAzimuth(halfBox, 90).atDistanceAndAzimuth(halfBox, 180)
        _geoFenceController.addInclusionPolygon(topLeftCoord, bottomRightCoord)
        return true
    }

    function _makeAOPPolygonsInteractive() {
        for (var i = 0; i < _geoFenceController.polygons.count; i++) {
            _geoFenceController.polygons.get(i).interactive = true
        }
    }

    // Enter AOP edit mode. Seed a default inclusion polygon unless the vehicle/plan
    // already holds a usable one, then make the fence polygons interactive.
    function startAOPEdit() {
        if (!_geoFenceController) {
            console.log("STRATUM AOP: no geoFenceController; cannot start edit")
            return
        }
        if (!_hasUsableAOPPolygon()) {
            _seedAOPPolygon()
        }
        _makeAOPPolygonsInteractive()
        _aopEditMode = true
        _aopRangeReject = false
    }

    // STRATUM: enforcement anchor for the max-AOP-distance check. Home wins when
    // it is valid, then the live vehicle coordinate, then the map centre as an offline
    // fallback. Returning an invalid coordinate disables the check entirely.
    function _aopRangeAnchor() {
        var v = QGroundControl.multiVehicleManager.activeVehicle
        if (v) {
            if (v.homePosition && v.homePosition.isValid) {
                return v.homePosition
            }
            if (v.coordinate && v.coordinate.isValid) {
                return v.coordinate
            }
        }
        if (_root.center && _root.center.isValid) {
            return _root.center
        }
        return QtPositioning.coordinate()
    }

    // STRATUM: returns true if every inclusion-polygon vertex sits within
    // flyViewSettings.maxAOPDistance metres of _aopRangeAnchor(). An invalid anchor
    // (no vehicle and no map centre) short-circuits to true so the check never blocks
    // a genuinely offline layout.
    function _aopVerticesWithinRange() {
        if (!_geoFenceController) {
            return true
        }
        var anchor = _aopRangeAnchor()
        if (!anchor.isValid) {
            return true
        }
        var maxMeters = QGroundControl.settingsManager.flyViewSettings.maxAOPDistance.rawValue
        for (var i = 0; i < _geoFenceController.polygons.count; i++) {
            var poly = _geoFenceController.polygons.get(i)
            if (!poly || !poly.inclusion) {
                continue
            }
            var path = poly.path
            for (var v = 0; v < path.length; v++) {
                var vertex = path[v]
                if (!vertex || !vertex.isValid) {
                    continue
                }
                if (anchor.distanceTo(vertex) > maxMeters) {
                    return false
                }
            }
        }
        return true
    }

    // Commit the AOP: lock the polygon and, when a vehicle is connected, upload
    // it as an inclusion geofence so the flight controller enforces the boundary.
    // With no vehicle the boundary is simply locked locally (planning only).
    function applyAOPEdit() {
        if (!_geoFenceController) {
            return
        }
        // STRATUM: reject the commit if any vertex is farther than
        // flyViewSettings.maxAOPDistance from the anchor. Do NOT drop interactivity
        // or leave edit mode - the operator must pull the offending vertex in.
        if (!_aopVerticesWithinRange()) {
            _aopRangeReject = true
            return
        }
        _aopRangeReject = false
        for (var i = 0; i < _geoFenceController.polygons.count; i++) {
            _geoFenceController.polygons.get(i).interactive = false
        }
        // STRATUM: leave edit mode and drop interactivity BEFORE the upload. If
        // sendToVehicle() ever fails (rejected geofence, no link), the view must
        // still unwind — otherwise _aopEditMode stays true and the map-click guard
        // permanently suppresses the guided-action ("Go here") panel.
        _aopEditMode = false
        if (QGroundControl.multiVehicleManager.activeVehicle) {
            _geoFenceController.sendToVehicle()
        }
    }

    // Abandon edits. If a vehicle is connected, restore the boundary it holds;
    // otherwise just drop interactivity and leave the local boundary untouched.
    function cancelAOPEdit() {
        _aopRangeReject = false
        if (!_geoFenceController) {
            _aopEditMode = false
            return
        }
        _geoFenceController.clearAllInteractive()
        _aopEditMode = false
        if (QGroundControl.multiVehicleManager.activeVehicle) {
            _geoFenceController.loadFromVehicle()
        }
    }

    // STRATUM: in the Fly view the GeoFenceController treats the CONNECTED vehicle as
    // the source of truth and rebuilds the polygon model from the vehicle on every
    // manager loadComplete (_setFenceFromManager -> clearAndDeleteContents). That
    // silently destroys the client-seeded AOP polygon, so once a vehicle is connected
    // the operator sees the edit bar but no shape. While AOP edit mode is active,
    // re-seed whenever the model loses its usable polygon. Deferred through a 0ms timer
    // so it runs AFTER the manager's clear+repopulate fully unwinds - this avoids
    // re-entrancy and lets a real vehicle-held fence win over our default seed.
    Connections {
        target: _geoFenceController ? _geoFenceController.polygons : null
        function onCountChanged() {
            if (_root._aopEditMode) {
                _aopReseedTimer.restart()
            }
        }
    }

    Timer {
        id:         _aopReseedTimer
        interval:   0
        repeat:     false
        onTriggered: {
            if (_root._aopEditMode && !_hasUsableAOPPolygon()) {
                if (_seedAOPPolygon()) {
                    _makeAOPPolygonsInteractive()
                }
            }
        }
    }

    function _adjustMapZoomForPipMode() {
        _saveZoomLevelSetting = false
        if (pipMode) {
            if (QGroundControl.flightMapZoom > 3) {
                zoomLevel = QGroundControl.flightMapZoom - 3
            }
        } else {
            zoomLevel = QGroundControl.flightMapZoom
        }
        _saveZoomLevelSetting = true
    }

    onPipModeChanged: _adjustMapZoomForPipMode()

    onVisibleChanged: {
        if (visible) {
            // Synchronize center position with Plan View
            center = QGroundControl.flightMapPosition
        }
    }

    onZoomLevelChanged: {
        if (_saveZoomLevelSetting) {
            QGroundControl.flightMapZoom = _root.zoomLevel
        }
    }
    onCenterChanged: {
        QGroundControl.flightMapPosition = _root.center
    }

    // We track whether the user has panned or not to correctly handle automatic map positioning
    onMapPanStart:  _disableVehicleTracking = true
    onMapPanStop:   panRecenterTimer.restart()

    function pointInRect(point, rect) {
        return point.x > rect.x &&
                point.x < rect.x + rect.width &&
                point.y > rect.y &&
                point.y < rect.y + rect.height;
    }

    property real _animatedLatitudeStart
    property real _animatedLatitudeStop
    property real _animatedLongitudeStart
    property real _animatedLongitudeStop
    property real animatedLatitude
    property real animatedLongitude

    onAnimatedLatitudeChanged: _root.center = QtPositioning.coordinate(animatedLatitude, animatedLongitude)
    onAnimatedLongitudeChanged: _root.center = QtPositioning.coordinate(animatedLatitude, animatedLongitude)

    NumberAnimation on animatedLatitude { id: animateLat; from: _animatedLatitudeStart; to: _animatedLatitudeStop; duration: 1000 }
    NumberAnimation on animatedLongitude { id: animateLong; from: _animatedLongitudeStart; to: _animatedLongitudeStop; duration: 1000 }

    function animatedMapRecenter(fromCoord, toCoord) {
        _animatedLatitudeStart = fromCoord.latitude
        _animatedLongitudeStart = fromCoord.longitude
        _animatedLatitudeStop = toCoord.latitude
        _animatedLongitudeStop = toCoord.longitude
        animateLat.start()
        animateLong.start()
    }

    // returns the rectangle formed by the four center insets
    // used for checking if vehicle is under ui, and as a target for recentering the view
    function _insetCenterRect() {
        return Qt.rect(toolInsets.leftEdgeCenterInset,
                       toolInsets.topEdgeCenterInset,
                       _root.width - toolInsets.leftEdgeCenterInset - toolInsets.rightEdgeCenterInset,
                       _root.height - toolInsets.topEdgeCenterInset - toolInsets.bottomEdgeCenterInset)
    }

    // returns the four rectangles formed by the 8 corner insets
    // used for detecting if the vehicle has flown under the instrument panel, virtual joystick etc
    function _insetCornerRects() {
        var rects = {
        "topleft":      Qt.rect(0,0,
                               toolInsets.leftEdgeTopInset,
                               toolInsets.topEdgeLeftInset),
        "topright":     Qt.rect(_root.width-toolInsets.rightEdgeTopInset,0,
                               toolInsets.rightEdgeTopInset,
                               toolInsets.topEdgeRightInset),
        "bottomleft":   Qt.rect(0,_root.height-toolInsets.bottomEdgeLeftInset,
                               toolInsets.leftEdgeBottomInset,
                               toolInsets.bottomEdgeLeftInset),
        "bottomright":  Qt.rect(_root.width-toolInsets.rightEdgeBottomInset,_root.height-toolInsets.bottomEdgeRightInset,
                               toolInsets.rightEdgeBottomInset,
                               toolInsets.bottomEdgeRightInset)}
        return rects
    }

    function recenterNeeded() {
        var vehiclePoint = _root.fromCoordinate(_activeVehicleCoordinate, false /* clipToViewport */)
        var centerRect = _insetCenterRect()
        //return !pointInRect(vehiclePoint,insetRect)

        // If we are outside the center inset rectangle, recenter
        if(!pointInRect(vehiclePoint, centerRect)){
            return true
        }

        // if we are inside the center inset rectangle
        // then additionally check if we are underneath one of the corner inset rectangles
        var cornerRects = _insetCornerRects()
        if(pointInRect(vehiclePoint, cornerRects["topleft"])){
            return true
        } else if(pointInRect(vehiclePoint, cornerRects["topright"])){
            return true
        } else if(pointInRect(vehiclePoint, cornerRects["bottomleft"])){
            return true
        } else if(pointInRect(vehiclePoint, cornerRects["bottomright"])){
            return true
        }

        // if we are inside the center inset rectangle, and not under any corner elements
        return false
    }

    function updateMapToVehiclePosition() {
        if (animateLat.running || animateLong.running) {
            return
        }
        // We let FlightMap handle first vehicle position
        if (!_keepMapCenteredOnVehicle && firstVehiclePositionReceived && _activeVehicleCoordinate.isValid && !_disableVehicleTracking) {
            if (_keepVehicleCentered) {
                _root.center = _activeVehicleCoordinate
            } else {
                if (firstVehiclePositionReceived && recenterNeeded()) {
                    // Move the map such that the vehicle is centered within the inset area
                    var vehiclePoint = _root.fromCoordinate(_activeVehicleCoordinate, false /* clipToViewport */)
                    var centerInsetRect = _insetCenterRect()
                    var centerInsetPoint = Qt.point(centerInsetRect.x + centerInsetRect.width / 2, centerInsetRect.y + centerInsetRect.height / 2)
                    var centerOffset = Qt.point((_root.width / 2) - centerInsetPoint.x, (_root.height / 2) - centerInsetPoint.y)
                    var vehicleOffsetPoint = Qt.point(vehiclePoint.x + centerOffset.x, vehiclePoint.y + centerOffset.y)
                    var vehicleOffsetCoord = _root.toCoordinate(vehicleOffsetPoint, false /* clipToViewport */)
                    animatedMapRecenter(_root.center, vehicleOffsetCoord)
                }
            }
        }
    }

    on_ActiveVehicleCoordinateChanged: {
        if (_keepMapCenteredOnVehicle && _activeVehicleCoordinate.isValid && !_disableVehicleTracking) {
            _root.center = _activeVehicleCoordinate
        }
    }

    PipState {
        id:         _pipState
        pipView:    _root.pipView
        isDark:     _isFullWindowItemDark
    }

    Timer {
        id:         panRecenterTimer
        interval:   10000
        running:    false
        onTriggered: {
            _disableVehicleTracking = false
            updateMapToVehiclePosition()
        }
    }

    Timer {
        interval:       500
        running:        true
        repeat:         true
        onTriggered:    updateMapToVehiclePosition()
    }

    QGCMapPalette { id: mapPal; lightColors: isSatelliteMap }

    Connections {
        target:                 _missionController
        ignoreUnknownSignals:   true
        function onNewItemsFromVehicle() {
            var visualItems = _missionController.visualItems
            if (visualItems && visualItems.count !== 1) {
                mapFitFunctions.fitMapViewportToMissionItems()
                firstVehiclePositionReceived = true
            }
        }
    }

    MapFitFunctions {
        id:                         mapFitFunctions // The name for this id cannot be changed without breaking references outside of this code. Beware!
        map:                        _root
        usePlannedHomePosition:     false
        planMasterController:       _planMasterController
    }

    ObstacleDistanceOverlayMap {
        id: obstacleDistance
        showText: !pipMode
    }

    // Add trajectory lines to the map
    MapPolyline {
        id:         trajectoryPolyline
        line.width: 3
        line.color: "red"
        z:          QGroundControl.zOrderTrajectoryLines
        visible:    !pipMode

        Connections {
            target:                 QGroundControl.multiVehicleManager
            function onActiveVehicleChanged(activeVehicle) {
                trajectoryPolyline.path = _activeVehicle ? _activeVehicle.trajectoryPoints.list() : []
            }
        }

        Connections {
            target:                             _activeVehicle ? _activeVehicle.trajectoryPoints : null
            function onPointAdded(coordinate) { trajectoryPolyline.addCoordinate(coordinate) }
            function onUpdateLastPoint(coordinate) { trajectoryPolyline.replaceCoordinate(trajectoryPolyline.pathLength() - 1, coordinate) }
            function onPointsCleared() { trajectoryPolyline.path = [] }
        }
    }

    // STRATUM: operator (GCS) situational awareness on the map.
    // Records the operator's movement, draws a tactical marker at the operator's
    // position, and shows a bearing/distance line from the operator to the active
    // vehicle. Populated by QGCPositionManager (same source as the base FlightMap
    // GCS icon), so nothing extra needs to be wired.
    property var  _gcsPosition:               QGroundControl.qgcPositionManger.gcsPosition
    property real _gcsHeading:                QGroundControl.qgcPositionManger.gcsHeading
    property var  _gcsTrail:                  []
    readonly property real _gcsTrailThresholdM: 2.0
    readonly property int  _gcsTrailMax:        5000

    // STRATUM KAN-56 (#97): separate position entities - Launch Point (latched by the
    // vehicle model at takeoff), Home/Recovery Point (HOME_POSITION only, with
    // pending/rejected states) and GCS/Operator Position (live GNSS or manual).
    readonly property var  _launchPoint:    _activeVehicle ? _activeVehicle.launchPoint : QtPositioning.coordinate()
    readonly property bool _hpPending:      _activeVehicle ? _activeVehicle.homePositionState === Vehicle.HomePositionPending : false
    readonly property bool _hpRejected:     _activeVehicle ? _activeVehicle.homePositionState === Vehicle.HomePositionRejected : false
    // While a set-home is pending, the H icon sits at the requested point (dashed+spinner).
    readonly property var  _hpDisplayCoord: (_hpPending && _activeVehicle && _activeVehicle.pendingHomePosition.isValid)
                                                ? _activeVehicle.pendingHomePosition
                                                : (_activeVehicle ? _activeVehicle.homePosition : QtPositioning.coordinate())
    readonly property real _lpHpThresholdM: _flyViewSettings.lpHpDivergenceThreshold.rawValue
    readonly property bool _lpValid:        _launchPoint && _launchPoint.isValid
    readonly property bool _hpValid:        _hpDisplayCoord && _hpDisplayCoord.isValid
    // LP ~= HP: render a single H circle with a small L badge instead of stacked icons.
    readonly property bool _lpHpMerged:     _lpValid && _hpValid && _launchPoint.distanceTo(_hpDisplayCoord) <= _lpHpThresholdM
    readonly property bool _lpHpDiverged:   _lpValid && _hpValid && _launchPoint.distanceTo(_hpDisplayCoord) > _lpHpThresholdM
    readonly property bool _opManualSource: QGroundControl.qgcPositionManger.gcsPositionManualSource
    readonly property bool _opStale:        QGroundControl.qgcPositionManger.gcsPositionStale && !_opManualSource
    property var _gcsLastUpdate: null

    function _fmtCoordLines(prefix, coord) {
        if (!coord || !coord.isValid) {
            return [prefix]
        }
        var lines = [prefix,
                     qsTr("Lat: %1").arg(coord.latitude.toFixed(7)),
                     qsTr("Lon: %1").arg(coord.longitude.toFixed(7))]
        if (!isNaN(coord.altitude)) {
            lines.push(qsTr("Alt AMSL: %1 m").arg(coord.altitude.toFixed(1)))
        }
        return lines
    }

    // STRATUM: seed the trail with the current position on load so the operator
    // marker appears immediately when the NMEA source produced a fix before the
    // map was created. Also logs the initial validity for field diagnostics.
    Component.onCompleted: {
        var p = QGroundControl.qgcPositionManger.gcsPosition
        console.log("STRATUM FlyViewMap: initial gcsPosition valid=", p && p.isValid,
                    "coord=", p ? p.latitude + "," + p.longitude : "null",
                    "heading=", _gcsHeading)
        if (p && p.isValid) {
            _gcsPosition = p
            _gcsTrail = [p]
            gcsTrailPolyline.path = _gcsTrail
        }
    }

    Connections {
        target: QGroundControl.qgcPositionManger
        function onGcsPositionChanged(gcsPosition) {
            _root._gcsPosition = gcsPosition
            _root._gcsLastUpdate = new Date()   // STRATUM KAN-56: info-card freshness
            if (!gcsPosition.isValid) {
                return
            }
            var trail = _root._gcsTrail
            if (trail.length > 0) {
                var last = trail[trail.length - 1]
                if (last.distanceTo(gcsPosition) < _root._gcsTrailThresholdM) {
                    return
                }
            }
            trail = trail.concat([gcsPosition])
            if (trail.length > _root._gcsTrailMax) {
                trail = trail.slice(trail.length - _root._gcsTrailMax)
            }
            _root._gcsTrail = trail
            gcsTrailPolyline.path = trail
        }
    }

    // Operator movement trail (accent cyan, dim).
    MapPolyline {
        id:         gcsTrailPolyline
        line.width: 2
        line.color: "#48D6FF"
        opacity:    0.55
        z:          QGroundControl.zOrderTrajectoryLines
        visible:    _root._gcsTrail.length >= 2 && !pipMode
    }

    // Bearing line: operator -> active vehicle (amber, distinguishes it from the
    // red trajectory and the green operator trail).
    MapPolyline {
        id:         gcsBearingLine
        line.width: 2
        line.color: "#F59E0B"
        opacity:    0.85
        z:          QGroundControl.zOrderTrajectoryLines
        visible:    !pipMode && _root._gcsPosition && _root._gcsPosition.isValid &&
                    _root._activeVehicleCoordinate && _root._activeVehicleCoordinate.isValid
        path:       visible ? [_root._gcsPosition, _root._activeVehicleCoordinate] : []
    }

    // STRATUM KAN-56 (#97): GCS/Operator Position marker - square with 'G' glyph
    // (purple). Solid outline = live GNSS, dashed outline = manual fixed entry,
    // grey with '!' badge = live source stale. The heading chevron was retired with
    // the ring marker; the operator trail and bearing line keep motion context.
    MapQuickItem {
        id:             gcsMarker
        coordinate:     _root._gcsPosition
        visible:        _root._gcsPosition && _root._gcsPosition.isValid && !pipMode
        anchorPoint.x:  sourceItem.width  / 2
        anchorPoint.y:  sourceItem.height / 2
        z:              QGroundControl.zOrderVehicles

        sourceItem: StratumPositionMarker {
            shape:          "square"
            glyph:          qsTr("G")
            markerColor:    "#A855F7"
            outlineDashed:  _root._opManualSource
            dimmed:         _root._opStale
            badgeText:      _root._opStale ? "!" : ""
            infoLines: {
                var lines = _root._fmtCoordLines(qsTr("GCS / Operator"), _root._gcsPosition)
                lines.push(qsTr("Source: %1").arg(_root._opManualSource ? qsTr("manual (fixed)") : qsTr("live GNSS")))
                if (_root._opStale) {
                    lines.push(qsTr("STALE - no GNSS update"))
                } else if (_root._gcsLastUpdate && !_root._opManualSource) {
                    lines.push(qsTr("Updated: %1").arg(Qt.formatTime(_root._gcsLastUpdate, "hh:mm:ss")))
                }
                return lines
            }
        }
    }

    // Bearing / distance chip anchored at midpoint of the operator->vehicle line.
    MapQuickItem {
        id:             gcsBearingChip
        visible:        gcsBearingLine.visible
        coordinate:     visible ? QtPositioning.coordinate(
                                    (_root._gcsPosition.latitude  + _root._activeVehicleCoordinate.latitude)  / 2,
                                    (_root._gcsPosition.longitude + _root._activeVehicleCoordinate.longitude) / 2)
                                : QtPositioning.coordinate()
        anchorPoint.x:  sourceItem.width  / 2
        anchorPoint.y:  sourceItem.height / 2
        z:              QGroundControl.zOrderVehicles

        sourceItem: Rectangle {
            color:          "#CC101418"
            border.color:   "#F59E0B"
            border.width:   1
            radius:         3
            implicitWidth:  chipRow.implicitWidth  + ScreenTools.defaultFontPixelWidth
            implicitHeight: chipRow.implicitHeight + (ScreenTools.defaultFontPixelHeight * 0.25)

            Row {
                id:                 chipRow
                anchors.centerIn:   parent
                spacing:            ScreenTools.defaultFontPixelWidth * 0.5

                QGCLabel {
                    text: {
                        if (!gcsBearingLine.visible) return ""
                        var az = _root._gcsPosition.azimuthTo(_root._activeVehicleCoordinate)
                        if (az < 0) az += 360
                        var s = Math.round(az).toString()
                        while (s.length < 3) s = "0" + s
                        return s + "\u00B0"
                    }
                    color:          "#F59E0B"
                    font.bold:      true
                    font.pointSize: ScreenTools.smallFontPointSize
                }
                QGCLabel {
                    text: {
                        if (!gcsBearingLine.visible) return ""
                        var d = _root._gcsPosition.distanceTo(_root._activeVehicleCoordinate)
                        if (d >= 1000) return (d / 1000).toFixed(2) + " km"
                        return Math.round(d) + " m"
                    }
                    color:          "#F1F4F7"
                    font.pointSize: ScreenTools.smallFontPointSize
                }
            }
        }
    }

    // STRATUM KAN-56 (#97): Launch Point marker - upward triangle with 'L' glyph
    // (coral). Shown once latched for the sortie; hidden before first takeoff and
    // hidden when it coincides with the Home/Recovery Point (merged H icon below).
    MapQuickItem {
        id:             launchPointMarker
        coordinate:     _root._lpValid ? _root._launchPoint : QtPositioning.coordinate()
        visible:        _root._lpValid && !_root._lpHpMerged && !pipMode
        anchorPoint.x:  sourceItem.width  / 2
        anchorPoint.y:  sourceItem.height / 2
        z:              QGroundControl.zOrderVehicles - 1

        sourceItem: StratumPositionMarker {
            shape:       "triangle"
            glyph:       qsTr("L")
            markerColor: "#FF7F50"
            infoLines: {
                var lines = _root._fmtCoordLines(qsTr("Launch Point"), _root._launchPoint)
                lines.push(qsTr("Latched at takeoff (this sortie)"))
                return lines
            }
        }
    }

    // STRATUM KAN-56 (#97): Home/Recovery Point marker - circle with 'H' glyph (teal,
    // the QGC/Mission Planner convention). Solid = confirmed by HOME_POSITION;
    // dashed + spinner = DO_SET_HOME pending (awaiting ack + read-back; a pre-arm set
    // stays pending until the autopilot applies it at arming); red outline = rejected.
    // When LP and HP coincide (within the divergence threshold) this single icon
    // carries a small 'L' badge instead of stacking two icons on the same point.
    MapQuickItem {
        id:             homePointMarker
        coordinate:     _root._hpValid ? _root._hpDisplayCoord : QtPositioning.coordinate()
        visible:        _root._hpValid && !pipMode
        anchorPoint.x:  sourceItem.width  / 2
        anchorPoint.y:  sourceItem.height / 2
        z:              QGroundControl.zOrderVehicles - 1

        sourceItem: StratumPositionMarker {
            shape:          "circle"
            glyph:          qsTr("H")
            markerColor:    "#14B8A6"
            outlineDashed:  _root._hpPending
            spinner:        _root._hpPending
            rejected:       _root._hpRejected
            badgeText:      _root._lpHpMerged ? qsTr("L") : ""
            infoLines: {
                var lines = _root._fmtCoordLines(qsTr("Home / Recovery Point"), _root._hpDisplayCoord)
                if (_root._hpPending) {
                    lines.push(qsTr("State: pending (awaiting vehicle)"))
                } else if (_root._hpRejected) {
                    lines.push(qsTr("State: set home REJECTED"))
                } else {
                    lines.push(qsTr("State: confirmed by vehicle"))
                }
                if (_root._lpHpMerged) {
                    lines.push(qsTr("Launch point coincides"))
                }
                return lines
            }
        }
    }

    // STRATUM KAN-56 (#97): LP -> HP divergence. When the recovery point differs from
    // the launch point by more than the configured threshold, connect the two icons
    // (QtLocation MapPolyline has no dash support, so a thin dimmed line stands in for
    // the dashed spec) and show a persistent divergence indicator at the midpoint.
    MapPolyline {
        id:         lpHpLine
        line.width: 1.5
        line.color: "#FF7F50"
        opacity:    0.6
        z:          QGroundControl.zOrderTrajectoryLines
        visible:    _root._lpHpDiverged && !pipMode
        path:       visible ? [_root._launchPoint, _root._hpDisplayCoord] : []
    }

    MapQuickItem {
        id:             lpHpDivergenceChip
        visible:        _root._lpHpDiverged && !pipMode
        coordinate:     visible ? QtPositioning.coordinate(
                                      (_root._launchPoint.latitude  + _root._hpDisplayCoord.latitude)  / 2,
                                      (_root._launchPoint.longitude + _root._hpDisplayCoord.longitude) / 2)
                                : QtPositioning.coordinate()
        anchorPoint.x:  sourceItem.width  / 2
        anchorPoint.y:  sourceItem.height / 2
        z:              QGroundControl.zOrderVehicles

        sourceItem: Rectangle {
            color:          "#CC101418"
            border.color:   "#F59E0B"
            border.width:   1
            radius:         3
            implicitWidth:  divergenceLabel.implicitWidth  + ScreenTools.defaultFontPixelWidth
            implicitHeight: divergenceLabel.implicitHeight + (ScreenTools.defaultFontPixelHeight * 0.25)

            QGCLabel {
                id:               divergenceLabel
                anchors.centerIn: parent
                text: {
                    if (!_root._lpHpDiverged) return ""
                    var d = _root._launchPoint.distanceTo(_root._hpDisplayCoord)
                    return qsTr("RECOVERY \u2260 LAUNCH (%1 m)").arg(Math.round(d))
                }
                color:          "#F59E0B"
                font.bold:      true
                font.pointSize: ScreenTools.smallFontPointSize
            }
        }
    }

    // Add the vehicles to the map
    MapItemView {
        model: QGroundControl.multiVehicleManager.vehicles
        delegate: VehicleMapItem {
            vehicle:        object
            coordinate:     object.coordinate
            map:            _root
            size:           pipMode ? ScreenTools.defaultFontPixelHeight : ScreenTools.defaultFontPixelHeight * 3
            // STRATUM #108: show the current flight mode on the vehicle while a standoff is active.
            modeBadgeText:  (standoffController._standoffActive && object === _activeVehicle) ? object.flightMode : ""
            z:              QGroundControl.zOrderVehicles
        }
    }
    // Add distance sensor view
    MapItemView{
        model: QGroundControl.multiVehicleManager.vehicles
        delegate: ProximityRadarMapView {
            vehicle:        object
            coordinate:     object.coordinate
            map:            _root
            z:              QGroundControl.zOrderVehicles
        }
    }
    // Add ADSB vehicles to the map
    MapItemView {
        model: QGroundControl.adsbVehicleManager.adsbVehicles
        delegate: VehicleMapItem {
            coordinate:     object.coordinate
            altitude:       object.altitude
            callsign:       object.callsign
            heading:        object.heading
            alert:          object.alert
            map:            _root
            size:           pipMode ? ScreenTools.defaultFontPixelHeight : ScreenTools.defaultFontPixelHeight * 2.5
            z:              QGroundControl.zOrderVehicles
        }
    }

    // Add the items associated with each vehicles flight plan to the map
    Repeater {
        model: QGroundControl.multiVehicleManager.vehicles

        PlanMapItems {
            map:                    _root
            largeMapView:           !pipMode
            planMasterController:   masterController
            vehicle:                _vehicle

            property var _vehicle: object

            PlanMasterController {
                id: masterController
                Component.onCompleted: startStaticActiveVehicle(object)
            }
        }
    }

    // Allow custom builds to add map items
    CustomMapItems {
        map:            _root
        largeMapView:   !pipMode
    }

    GeoFenceMapVisuals {
        id:                     geoFenceMapVisuals
        map:                    _root
        myGeoFenceController:   _geoFenceController
        // STRATUM: editable only while defining the AOP.
        interactive:            _root._aopEditMode
        planView:               false
        homePosition:           _activeVehicle && _activeVehicle.homePosition.isValid ? _activeVehicle.homePosition :  QtPositioning.coordinate()
    }

    // STRATUM: AOP highlight. GeoFenceMapVisuals draws the inclusion polygon
    // border but leaves its interior transparent. We add a translucent fill so
    // the defined area-of-operations reads as a highlighted zone. Bound to the
    // live polygon path, so it updates while the operator drags vertices.
    MapItemView {
        model: _geoFenceController ? _geoFenceController.polygons : null

        delegate: MapPolygon {
            path:           object.path
            color:          Qt.rgba(0.16, 0.55, 1, 0.10)
            border.width:   0
            z:              QGroundControl.zOrderMapItems - 1
            visible:        object.inclusion
        }
    }

    // Rally points on map
    MapItemView {
        model: _rallyPointController.points

        delegate: MapQuickItem {
            id:             itemIndicator
            anchorPoint.x:  sourceItem.anchorPointX
            anchorPoint.y:  sourceItem.anchorPointY
            coordinate:     object.coordinate
            z:              QGroundControl.zOrderMapItems

            sourceItem: MissionItemIndexLabel {
                id:         itemIndexLabel
                label:      qsTr("R", "rally point map item label")
            }
        }
    }

    // Camera trigger points
    MapItemView {
        model: _activeVehicle ? _activeVehicle.cameraTriggerPoints : 0

        delegate: CameraTriggerIndicator {
            coordinate:     object.coordinate
            z:              QGroundControl.zOrderTopMost
        }
    }

    // GoTo Location forward flight circle visuals
    QGCMapCircleVisuals {
        id:                 fwdFlightGotoMapCircle
        mapControl:         parent
        mapCircle:          _fwdFlightGotoMapCircle
        radiusLabelVisible: true
        visible:            gotoLocationItem.visible && _activeVehicle &&
                            _activeVehicle.inFwdFlight &&
                            !_activeVehicle.orbitActive

        property alias coordinate: _fwdFlightGotoMapCircle.center
        property alias radius: _fwdFlightGotoMapCircle.radius
        property alias clockwiseRotation: _fwdFlightGotoMapCircle.clockwiseRotation

        Component.onCompleted: {
            // Only allow editing the radius, not the position
            centerDragHandleVisible = false

            globals.guidedControllerFlyView.fwdFlightGotoMapCircle = this
        }

        Binding {
            target: _fwdFlightGotoMapCircle
            property: "center"
            value: gotoLocationItem.coordinate
        }

        function startLoiterRadiusEdit() {
            _fwdFlightGotoMapCircle.interactive = true
        }

        // Called when loiter edit is confirmed
        function actionConfirmed() {
            _fwdFlightGotoMapCircle.interactive = false
            _fwdFlightGotoMapCircle._commitRadius()
        }

        // Called when loiter edit is cancelled
        function actionCancelled() {
            _fwdFlightGotoMapCircle.interactive = false
            _fwdFlightGotoMapCircle._restoreRadius()
        }

        QGCMapCircle {
            id:                 _fwdFlightGotoMapCircle
            interactive:        false
            showRotation:       true
            clockwiseRotation:  true

            property real _defaultLoiterRadius: _flyViewSettings.forwardFlightGoToLocationLoiterRad.value
            property real _committedRadius;

            onCenterChanged: {
                radius.rawValue = _defaultLoiterRadius
                // Don't commit the radius in case this operation is undone
            }

            Component.onCompleted: {
                radius.rawValue = _defaultLoiterRadius
                _commitRadius()
            }

            function _commitRadius() {
                _committedRadius = radius.rawValue
            }

            function _restoreRadius() {
                radius.rawValue = _committedRadius
            }
        }
    }

    // GoTo Location visuals
    MapQuickItem {
        id:             gotoLocationItem
        visible:        false
        z:              QGroundControl.zOrderMapItems
        anchorPoint.x:  sourceItem.anchorPointX
        anchorPoint.y:  sourceItem.anchorPointY
        sourceItem: MissionItemIndexLabel {
            checked:    true
            index:      -1
            label:      qsTr("Go here", "Go to location waypoint")
        }

        property bool inGotoFlightMode: _activeVehicle ? _activeVehicle.flightMode === _activeVehicle.gotoFlightMode : false

        property var _committedCoordinate: null

        onInGotoFlightModeChanged: {
            if (!inGotoFlightMode && gotoLocationItem.visible) {
                // Hide goto indicator when vehicle falls out of guided mode
                hide()
            }
        }

        function show(coord) {
            gotoLocationItem.coordinate = coord
            gotoLocationItem.visible = true
        }

        function hide() {
            gotoLocationItem.visible = false
        }

        function actionConfirmed() {
            _commitCoordinate()

            // Commit the new radius which possibly changed
            fwdFlightGotoMapCircle.actionConfirmed()

            // We leave the indicator visible. The handling for onInGuidedModeChanged will hide it.
        }

        function actionCancelled() {
            _restoreCoordinate()

            // Also restore the loiter radius
            fwdFlightGotoMapCircle.actionCancelled()
        }

        function _commitCoordinate() {
            // Must deep copy
            _committedCoordinate = QtPositioning.coordinate(
                coordinate.latitude,
                coordinate.longitude
            );
        }

        function _restoreCoordinate() {
            if (_committedCoordinate) {
                coordinate = _committedCoordinate
            } else {
                hide()
            }
        }
    }

    // Orbit editing visuals
    QGCMapCircleVisuals {
        id:             orbitMapCircle
        mapControl:     parent
        mapCircle:      _mapCircle
        visible:        false

        property alias center:              _mapCircle.center
        property alias clockwiseRotation:   _mapCircle.clockwiseRotation
        readonly property real defaultRadius: 30

        Connections {
            target: QGroundControl.multiVehicleManager
            function onActiveVehicleChanged(activeVehicle) {
                if (!activeVehicle) {
                    orbitMapCircle.visible = false
                }
            }
        }

        function show(coord) {
            _mapCircle.radius.rawValue = defaultRadius
            orbitMapCircle.center = coord
            orbitMapCircle.visible = true
        }

        function hide() {
            orbitMapCircle.visible = false
        }

        function actionConfirmed() {
            // Live orbit status is handled by telemetry so we hide here and telemetry will show again.
            hide()
        }

        function actionCancelled() {
            hide()
        }

        function radius() {
            return _mapCircle.radius.rawValue
        }

        Component.onCompleted: globals.guidedControllerFlyView.orbitMapCircle = orbitMapCircle

        QGCMapCircle {
            id:                 _mapCircle
            interactive:        true
            radius.rawValue:    30
            showRotation:       true
            clockwiseRotation:  true
        }
    }

    // ROI Location visuals
    MapQuickItem {
        id:             roiLocationItem
        visible:        _activeVehicle && _activeVehicle.isROIEnabled
        z:              QGroundControl.zOrderMapItems
        anchorPoint.x:  sourceItem.anchorPointX
        anchorPoint.y:  sourceItem.anchorPointY

        Connections {
            target: _activeVehicle
            function onRoiCoordChanged(centerCoord) {
                roiLocationItem.show(centerCoord)
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: (position) => {
                position = Qt.point(position.x, position.y)
                var clickCoord = _root.toCoordinate(position, false /* clipToViewPort */)
                // For some strange reason using mainWindow in mapToItem doesn't work, so we use globals.parent instead which also gets us mainWindow
                position = mapToItem(globals.parent, position)
                var dropPanel = roiEditDropPanelComponent.createObject(mainWindow, { clickRect: Qt.rect(position.x, position.y, 0, 0) })
                dropPanel.open()
            }
        }

        sourceItem: MissionItemIndexLabel {
            checked:    true
            index:      -1
            label:      qsTr("ROI here", "Make this a Region Of Interest")
        }

        //-- Visibilty controlled by actual state
        function show(coord) {
            roiLocationItem.coordinate = coord
        }
    }

    // Orbit telemetry visuals
    QGCMapCircleVisuals {
        id:             orbitTelemetryCircle
        mapControl:     parent
        mapCircle:      _activeVehicle ? _activeVehicle.orbitMapCircle : null
        visible:        _activeVehicle ? _activeVehicle.orbitActive : false
    }

    MapQuickItem {
        id:             orbitCenterIndicator
        anchorPoint.x:  sourceItem.anchorPointX
        anchorPoint.y:  sourceItem.anchorPointY
        coordinate:     _activeVehicle ? _activeVehicle.orbitMapCircle.center : QtPositioning.coordinate()
        visible:        orbitTelemetryCircle.visible && !gotoLocationItem.visible

        sourceItem: MissionItemIndexLabel {
            checked:    true
            index:      -1
            label:      qsTr("Orbit", "Orbit waypoint")
        }
    }

    // STRATUM: standoff command controller. Sends the orbit params + activate commands
    // to the bridge (web UI contract) and owns the on-map standoff display state.
    StandoffController {
        id:                     standoffController
        guidedController:       globals.guidedControllerFlyView
        engagementController:   _root.engagementController
        slotCoordinate:         standoffActiveGeometry.slotCoordinate
    }

    // STRATUM #98: standoff geometry display - target, standoff ring and slot.
    //   DRAFT  - while the Set Standoff panel is open it hands us its StandoffGeometry
    //            (setStandoffDraft) and the map redraws it live as the operator edits.
    //   ACTIVE - once the vehicle accepts the command the committed values are drawn solid. The slot
    //            is "en route" until the vehicle holds on it (blue fill), see StandoffController.
    // The ring and slot come from StandoffGeometry (WGS-84 geodesic), so the slot sits exactly
    // on the drawn ring. Both are tied to the target, so they move with it.
    StandoffGeometry {
        id:                 standoffActiveGeometry
        targetLatitude:     standoffController._targetCoordinate.isValid ? standoffController._targetCoordinate.latitude : NaN
        targetLongitude:    standoffController._targetCoordinate.isValid ? standoffController._targetCoordinate.longitude : NaN
        distance:           standoffController._standoffDistance
        height:             standoffController._standoffHeight
        direction:          standoffController._standoffDirection
    }

    readonly property bool _standoffDraftRing:   _standoffDraft !== null && _standoffPendingCoordinate.isValid && _standoffDraftRingPath.length > 0
    readonly property bool _standoffDraftSlot:   _standoffDraftRing && _standoffDraft.slotCoordinate.isValid
    readonly property bool _standoffActiveRing:  standoffController._standoffActive && _standoffActiveRingPath.length > 0
    readonly property bool _standoffActiveSlot:  _standoffActiveRing && standoffActiveGeometry.slotCoordinate.isValid
    // Read once per change and shared by the ring pieces (361 coordinates each).
    readonly property var  _standoffDraftRingPath:  _standoffDraft ? _standoffDraft.ringPath : []
    readonly property var  _standoffActiveRingPath: standoffActiveGeometry.ringPath

    // One dash of the dashed ring: 3 degrees drawn, 2 degrees gap, 72 dashes per ring.
    component StandoffRingDash : MapPolyline {
        property var ring:      []       // StandoffGeometry.ringPath: one coordinate per degree
        property int dashIndex: 0
        line.width: 3
        line.color: "#D3D1C7"
        path:       ring.length > 0 ? ring.slice(dashIndex * 5, dashIndex * 5 + 4) : []
        z:          QGroundControl.zOrderMapItems + 2
    }

    // Dark outline under the dashes so the ring reads on any map. It is built from the same
    // 72-piece MapItemView as the dashes (full 5-degree pieces, so it is continuous) and must be
    // declared BEFORE the dash view: a separate MapPolyline is always drawn on top of a
    // MapItemView regardless of its z, which hid the dashes.
    component StandoffRingShadow : MapPolyline {
        property var ring:      []
        property int dashIndex: 0
        line.width: 5
        line.color: Qt.rgba(0, 0, 0, 0.55)
        path:       ring.length > 0 ? ring.slice(dashIndex * 5, dashIndex * 5 + 6) : []
        z:          QGroundControl.zOrderMapItems + 1
    }

    // Translucent red fill of the standoff area. Red (the target's colour) stays distinct from
    // the blue AOP highlight, and the low opacity keeps the map readable through it. Rough layers:
    // AOP fill (-1) < ring fill (0) < dark outline (+1) < dashes (+2) < target icon / label (+3)
    // < slot / handle (+4).
    component StandoffRingFill : MapPolygon {
        property var ring: []
        path:           ring
        color:          Qt.rgba(0.89, 0.29, 0.29, 0.22)
        border.width:   0
        z:              QGroundControl.zOrderMapItems
    }

    // Target crosshair icon with its ID label. A single target for now, so the ID is fixed.
    component StandoffTargetIcon : MapQuickItem {
        id:             targetIconRoot
        property string iconSource
        readonly property real _size: ScreenTools.defaultFontPixelHeight * 2.0

        anchorPoint.x:  _size / 2
        anchorPoint.y:  _size / 2     // icon centre sits exactly on the target
        z:              QGroundControl.zOrderMapItems + 3

        sourceItem: Item {
            width:  targetIconRoot._size
            height: targetIconRoot._size

            Image {
                id:                 targetIconImage
                anchors.fill:       parent
                source:             targetIconRoot.iconSource
                sourceSize.width:   targetIconRoot._size * 2   // crisp on hi-DPI displays
                sourceSize.height:  targetIconRoot._size * 2
                mipmap:             true
            }

            QGCMapLabel {
                anchors.left:           targetIconImage.right
                anchors.leftMargin:     ScreenTools.defaultFontPixelHeight * 0.2
                anchors.verticalCenter: targetIconImage.verticalCenter
                map:                    _root
                text:                   qsTr("TGT-01")
                font.pointSize:         ScreenTools.smallFontPointSize
            }
        }
    }

    // Slot pentagon on the ring, tip pointing at the target, with its bearing label. When
    // dragTarget (the target coordinate) is valid the slot can be dragged: a drag only reports
    // a new bearing from the target (dragged()), R and H are untouched.
    component StandoffSlotIcon : MapQuickItem {
        id:             slotIconRoot
        property string iconSource
        property real   slotBearing: 0                                // theta [deg true]
        property var    dragTarget:  QtPositioning.coordinate()
        readonly property real _size: ScreenTools.defaultFontPixelHeight * 2.0
        signal dragged(real bearing)

        anchorPoint.x:  _size / 2
        anchorPoint.y:  _size / 2     // icon centre sits exactly on the ring point
        z:              QGroundControl.zOrderMapItems + 4

        sourceItem: Item {
            width:  slotIconRoot._size
            height: slotIconRoot._size

            Image {
                id:                 slotIconImage
                anchors.fill:       parent
                source:             slotIconRoot.iconSource
                sourceSize.width:   slotIconRoot._size * 2
                sourceSize.height:  slotIconRoot._size * 2
                mipmap:             true
                // The icon tip points down; turning it by theta points it at the target.
                rotation:           slotIconRoot.slotBearing - _root.bearing
            }

            QGCMapLabel {
                anchors.left:           slotIconImage.right
                anchors.leftMargin:     ScreenTools.defaultFontPixelHeight * 0.2
                anchors.verticalCenter: slotIconImage.verticalCenter
                map:                    _root
                text:                   ("00" + (Math.round(slotIconRoot.slotBearing) % 360)).slice(-3) + "°"
                font.pointSize:         ScreenTools.smallFontPointSize
            }

            MouseArea {
                anchors.fill:       slotIconImage
                enabled:            slotIconRoot.dragTarget.isValid
                preventStealing:    true
                cursorShape:        enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onPositionChanged: (mouse) => {
                    if (!pressed) {
                        return
                    }
                    var point = mapToItem(_root, mouse.x, mouse.y)
                    var coordinate = _root.toCoordinate(Qt.point(point.x, point.y), false /* clipToViewPort */)
                    slotIconRoot.dragged(slotIconRoot.dragTarget.azimuthTo(coordinate))
                }
            }
        }
    }

    // "R <m> · +<m> AGL" label at the bottom (south point) of the ring.
    component StandoffRingLabel : MapQuickItem {
        property var  ring:       []
        property real ringRadius: 0
        property real ringHeight: NaN

        coordinate:     ring.length > 180 ? ring[180] : QtPositioning.coordinate()
        anchorPoint.x:  sourceItem.width / 2
        anchorPoint.y:  -ScreenTools.defaultFontPixelHeight * 0.7   // clear of the ring-edge drag handle
        z:              QGroundControl.zOrderMapItems + 3

        sourceItem: QGCMapLabel {
            map:            _root
            text:           qsTr("R %1 m · +%2 m AGL").arg(Math.round(ringRadius)).arg(isFinite(ringHeight) ? Math.round(ringHeight) : "--")
            font.pointSize: ScreenTools.smallFontPointSize
        }
    }

    // Grab handle on the draft ring edge. Dragging it changes R only (the distance from the
    // target to the pointer); the bearing and height are untouched. It sits opposite the slot.
    component StandoffRingHandle : MapQuickItem {
        id:             handleRoot
        property var    dragTarget:  QtPositioning.coordinate()
        readonly property real _size: ScreenTools.defaultFontPixelHeight * 1.1
        signal dragged(real distance)

        anchorPoint.x:  _size / 2
        anchorPoint.y:  _size / 2     // handle centre sits exactly on the ring
        z:              QGroundControl.zOrderMapItems + 4

        sourceItem: Item {
            width:  handleRoot._size
            height: handleRoot._size

            Rectangle {
                anchors.fill:   parent
                radius:         width / 2
                color:          "#D3D1C7"
                border.color:   Qt.rgba(0, 0, 0, 0.55)
                border.width:   2
            }

            MouseArea {
                anchors.fill:       parent
                enabled:            handleRoot.dragTarget.isValid
                preventStealing:    true
                cursorShape:        enabled ? Qt.SizeAllCursor : Qt.ArrowCursor
                onPositionChanged: (mouse) => {
                    if (!pressed) {
                        return
                    }
                    var point = mapToItem(_root, mouse.x, mouse.y)
                    var coordinate = _root.toCoordinate(Qt.point(point.x, point.y), false /* clipToViewPort */)
                    handleRoot.dragged(handleRoot.dragTarget.distanceTo(coordinate))
                }
            }
        }
    }

    // ---- DRAFT (Set Standoff panel open) ----
    StandoffRingFill {
        ring:       _root._standoffDraftRingPath
        visible:    _root._standoffDraftRing
    }
    MapItemView {       // dark under-stroke (declared before the dashes, see StandoffRingShadow)
        model:      _root._standoffDraftRing ? 72 : 0
        delegate:   StandoffRingShadow {
            ring:       _root._standoffDraftRingPath
            dashIndex:  index
        }
    }
    MapItemView {
        model:      _root._standoffDraftRing ? 72 : 0
        delegate:   StandoffRingDash {
            ring:       _root._standoffDraftRingPath
            dashIndex:  index
        }
    }
    StandoffRingLabel {
        visible:        _root._standoffDraftRing
        ring:           _root._standoffDraftRingPath
        ringRadius:     _root._standoffDraft ? _root._standoffDraft.distance : 0
        ringHeight:     _root._standoffDraft ? _root._standoffDraft.height : NaN
    }
    StandoffTargetIcon {
        coordinate:     _root._standoffPendingCoordinate
        visible:        _root._standoffPickMode && _root._standoffPendingCoordinate.isValid
        iconSource:     "/qmlimages/StandoffTargetDraft.svg"
    }
    StandoffSlotIcon {
        coordinate:     _root._standoffDraft ? _root._standoffDraft.slotCoordinate : QtPositioning.coordinate()
        visible:        _root._standoffDraftSlot
        // The vehicle rejected (or never answered) the command: the draft slot turns red with a cross.
        iconSource:     standoffController.rejected ? "/qmlimages/StandoffSlotRejected.svg" : "/qmlimages/StandoffSlotDraft.svg"
        slotBearing:    _root._standoffDraft ? _root._standoffDraft.direction : 0
        dragTarget:     _root._standoffPendingCoordinate
        onDragged:      (bearing) => _root.standoffSlotDragged(bearing)
    }
    StandoffRingHandle {
        // Ring point opposite the slot (one ring point per degree of bearing).
        coordinate:     _root._standoffDraftRingPath.length > 0
                            ? _root._standoffDraftRingPath[(Math.round(_root._standoffDraft && isFinite(_root._standoffDraft.direction) ? _root._standoffDraft.direction : 0) + 180) % 360]
                            : QtPositioning.coordinate()
        visible:        _root._standoffDraftRing
        dragTarget:     _root._standoffPendingCoordinate
        onDragged:      (distance) => _root.standoffRingDragged(distance)
    }

    // ---- ACTIVE (Set Standoff pressed) ----
    StandoffRingFill {
        ring:       _root._standoffActiveRingPath
        visible:    _root._standoffActiveRing
    }
    MapItemView {
        model:      _root._standoffActiveRing ? 72 : 0
        delegate:   StandoffRingShadow {
            ring:       _root._standoffActiveRingPath
            dashIndex:  index
        }
    }
    MapItemView {
        model:      _root._standoffActiveRing ? 72 : 0
        delegate:   StandoffRingDash {
            ring:       _root._standoffActiveRingPath
            dashIndex:  index
        }
    }
    StandoffRingLabel {
        visible:        _root._standoffActiveRing
        ring:           _root._standoffActiveRingPath
        ringRadius:     standoffController._standoffDistance
        ringHeight:     standoffController._standoffHeight
    }
    StandoffTargetIcon {
        coordinate:     standoffController._targetCoordinate
        visible:        standoffController._standoffActive && standoffController._targetCoordinate.isValid
        iconSource:     "/qmlimages/StandoffTargetActive.svg"
    }
    StandoffSlotIcon {
        coordinate:     standoffActiveGeometry.slotCoordinate
        visible:        _root._standoffActiveSlot
        iconSource:     standoffController.holding ? "/qmlimages/StandoffSlotHolding.svg" : "/qmlimages/StandoffSlotEnroute.svg"
        slotBearing:    standoffController._standoffDirection
    }

    // Planned path vehicle -> slot while en route: a thin dashed blue line. Redrawn from the
    // vehicle position (GLOBAL_POSITION_INT) as it moves; about one dash per 14 pixels. Not drawn
    // while holding, or when the vehicle has left Standoff / Hold for another mode.
    readonly property var  _standoffPathFrom:   _activeVehicleCoordinate
    readonly property var  _standoffPathTo:     standoffActiveGeometry.slotCoordinate
    readonly property real _standoffPathMeters: (_standoffPathFrom.isValid && _standoffPathTo.isValid) ? _standoffPathFrom.distanceTo(_standoffPathTo) : 0
    readonly property real _standoffPathAzimuth: _standoffPathMeters > 0 ? _standoffPathFrom.azimuthTo(_standoffPathTo) : 0
    // Hidden once the vehicle is on the slot (nothing left to draw).
    readonly property bool _standoffPathVisible: _standoffActiveSlot && !standoffController.holding && standoffController.inStandoffOrHold && _standoffPathMeters > 5
    readonly property real _metersPerPixel:     _standoffPathFrom.isValid ? 156543.03392 * Math.cos(_standoffPathFrom.latitude * Math.PI / 180) / Math.pow(2, zoomLevel) : 1
    readonly property int  _standoffPathDashes: _standoffPathVisible ? Math.max(1, Math.min(150, Math.round(_standoffPathMeters / (_metersPerPixel * 14)))) : 0

    component StandoffPathDash : MapPolyline {
        property int dashIndex: 0
        line.width: 2
        line.color: "#378ADD"
        // Draw 55% of each step; the rest is the gap.
        path: [
            _root._standoffPathFrom.atDistanceAndAzimuth(_root._standoffPathMeters * dashIndex / _root._standoffPathDashes, _root._standoffPathAzimuth),
            _root._standoffPathFrom.atDistanceAndAzimuth(_root._standoffPathMeters * (dashIndex + 0.55) / _root._standoffPathDashes, _root._standoffPathAzimuth)
        ]
        z: QGroundControl.zOrderMapItems + 2
    }
    MapItemView {
        model:      _root._standoffPathDashes
        delegate:   StandoffPathDash { dashIndex: index }
    }

    // STRATUM: XC25 fetched-target marker. Plotted on demand by the "Fetch Target"
    // tool-strip button (QGroundControl.targetFetch). A red reticle centred exactly
    // on the target coordinate; scales gently with map zoom.
    MapQuickItem {
        id:             xc25TargetMarker
        coordinate:     QGroundControl.targetFetch.targetCoordinate
        visible:        QGroundControl.targetFetch.targetValid && QGroundControl.targetFetch.targetCoordinate.isValid
        anchorPoint.x:  sourceItem.width  / 2
        anchorPoint.y:  sourceItem.height / 2
        z:              QGroundControl.zOrderMapItems + 2

        property real _zoomScale: Math.max(0.7, Math.min(1.8, Math.pow(1.25, _root.zoomLevel - 16)))
        property real _size:      ScreenTools.defaultFontPixelHeight * 2.6 * _zoomScale

        sourceItem: Item {
            width:  xc25TargetMarker._size
            height: xc25TargetMarker._size

            Image {
                anchors.fill:       parent
                source:             "/qmlimages/TargetLocation.svg"
                sourceSize.width:   width * 2
                fillMode:           Image.PreserveAspectFit
                mipmap:             true
                smooth:             true
            }

            QGCMapLabel {
                anchors.bottom:             parent.top
                anchors.bottomMargin:       ScreenTools.defaultFontPixelHeight * 0.1
                anchors.horizontalCenter:   parent.horizontalCenter
                map:                        _root
                text:                       qsTr("XC25 Target")
                font.pointSize:             ScreenTools.smallFontPointSize
            }
        }
    }

    QGCPopupDialogFactory {
        id: roiEditPositionDialogFactory

        dialogComponent: roiEditPositionDialogComponent
    }

    Component {
        id: roiEditPositionDialogComponent

        EditPositionDialog {
            title:                  qsTr("Edit ROI Position")
            coordinate:             roiLocationItem.coordinate
            onCoordinateChanged: {
                roiLocationItem.coordinate = coordinate
                _activeVehicle.guidedModeROI(coordinate)
            }
        }
    }

    Component {
        id: roiEditDropPanelComponent

        DropPanel {
            id: roiEditDropPanel

            sourceComponent: Component {
                ColumnLayout {
                    spacing: ScreenTools.defaultFontPixelWidth / 2

                    QGCButton {
                        Layout.fillWidth:   true
                        text:               qsTr("Cancel ROI")
                        onClicked: {
                            _activeVehicle.stopGuidedModeROI()
                            roiEditDropPanel.close()
                        }
                    }

                    QGCButton {
                        Layout.fillWidth:   true
                        text:               qsTr("Edit Position")
                        onClicked: {
                            roiEditPositionDialogFactory.open()
                            roiEditDropPanel.close()
                        }
                    }
                }
            }
        }
    }

    Component {
        id: mapClickDropPanelComponent

        DropPanel {
            id: mapClickDropPanel

            property var mapClickCoord

            sourceComponent: Component {
                ColumnLayout {
                    spacing: ScreenTools.defaultFontPixelWidth / 2

                    // STRATUM: the legacy guided map actions (Go to location, Orbit at
                    // location, ROI at location) are retired. The Standoff command now
                    // lives on the left tool strip ("Set Standoff" -> entry panel with
                    // manual lat/lon or crosshair map pick); this menu keeps only the
                    // remaining point-anchored utilities.
                    // STRATUM KAN-56 (#97): set-home confirmation is a 1-second
                    // press-and-hold (same interaction as the control-panel command
                    // buttons); the old slide-to-confirm path never showed its slider.
                    // Releasing early cancels. Vehicle.doSetHome runs the terrain
                    // altitude lookup (with offline fallback) and the map's H icon
                    // tracks pending -> confirmed/rejected via ack + HOME_POSITION.
                    QGCButton {
                        id:                 setHomeHoldButton
                        Layout.fillWidth:   true
                        visible:            globals.guidedControllerFlyView.showSetHome
                        text:               setHomeHoldTimer.running ? qsTr("Keep holding...") : qsTr("Set home here (hold)")

                        onPressed:  setHomeHoldTimer.restart()
                        onReleased: setHomeHoldTimer.stop()
                        onCanceled: setHomeHoldTimer.stop()

                        Rectangle {
                            anchors.left:   parent.left
                            anchors.top:    parent.top
                            anchors.bottom: parent.bottom
                            width:          parent.width * setHomeHoldProgress.progress
                            color:          "#5914B8A6"
                            visible:        setHomeHoldTimer.running
                        }

                        Item {
                            id: setHomeHoldProgress
                            property real progress: 0
                            NumberAnimation on progress {
                                running:  setHomeHoldTimer.running
                                from:     0
                                to:       1
                                duration: setHomeHoldTimer.interval
                            }
                        }

                        Timer {
                            id:       setHomeHoldTimer
                            interval: 1000
                            onTriggered: {
                                mapClickDropPanel.close()
                                _activeVehicle.doSetHome(mapClickCoord)
                            }
                        }
                    }

                    // STRATUM KAN-56 (#97): manual GCS/Operator Position from a map
                    // click (lat/lon; the AMSL altitude keeps the configured manual
                    // value, adjustable in Fly View settings). The square-G marker
                    // switches to a dashed outline while the manual source is active.
                    QGCButton {
                        Layout.fillWidth:   true
                        text:               qsTr("Set operator position here")
                        onClicked: {
                            mapClickDropPanel.close()
                            _flyViewSettings.opManualLatitude.rawValue  = mapClickCoord.latitude
                            _flyViewSettings.opManualLongitude.rawValue = mapClickCoord.longitude
                            _flyViewSettings.opManualSource.rawValue    = true
                        }
                    }

                    // STRATUM: opens the Set Standoff panel pre-filled with the clicked
                    // coordinate. Same entry surface as the ribbon's "Set Standoff" button.
                    QGCButton {
                        Layout.fillWidth:   true
                        text:               qsTr("Set standoff here")
                        onClicked: {
                            mapClickDropPanel.close()
                            _root.setStandoffHereRequested(mapClickCoord)
                        }
                    }

                    QGCButton {
                        Layout.fillWidth:   true
                        text:               qsTr("Set Heading")
                        visible:            globals.guidedControllerFlyView.showChangeHeading
                        onClicked: {
                            mapClickDropPanel.close()
                            globals.guidedControllerFlyView.confirmAction(globals.guidedControllerFlyView.actionChangeHeading, mapClickCoord)
                        }
                    }

                    ColumnLayout {
                        spacing: 0
                        QGCLabel { text: qsTr("Lat: %1").arg(mapClickCoord.latitude.toFixed(6)) }
                        QGCLabel { text: qsTr("Lon: %1").arg(mapClickCoord.longitude.toFixed(6)) }
                    }
                }
            }
        }
    }

    // KAN-58: countdown while the firmware station-keeps at the slot before Engagement.
    // Shown only after the vehicle reaches the slot, and only when auto-engage was set.
    Rectangle {
        id:                             autoEngageTimerBar
        anchors.bottom:                 parent.bottom
        anchors.bottomMargin:           ScreenTools.defaultFontPixelHeight * 3
        anchors.horizontalCenter:       parent.horizontalCenter
        anchors.horizontalCenterOffset: (leftDockInset - rightDockInset) / 2
        visible:                        standoffController.autoEngageCounting
        z:                              QGroundControl.zOrderTopMost
        radius:                         height / 2
        clip:                           true
        color:                          Qt.rgba(0, 0, 0, 0.75)
        border.color:                   "#3DDC97"
        width:                          Math.min(Math.max(0, _root.width - leftDockInset - rightDockInset) * 0.42, ScreenTools.defaultFontPixelWidth * 28)
        height:                         ScreenTools.defaultFontPixelHeight * 2.6

        Rectangle {
            width:  Math.max(0, parent.width * standoffController.autoEngageProgress)
            height: parent.height
            color:  "#3DDC97"
        }

        QGCLabel {
            anchors.centerIn: parent
            color:             "white"
            text:              standoffController.autoEngageSecondsRemaining > 0
                               ? qsTr("Auto engage %1s").arg(standoffController.autoEngageSecondsRemaining)
                               : qsTr("Engaging")
        }
    }

    // STRATUM #98: firmware STATUSTEXT shown right after the standoff is aborted (clears itself).
    Rectangle {
        anchors.top:                parent.top
        anchors.topMargin:          ScreenTools.defaultFontPixelHeight * 5
        anchors.horizontalCenter:   parent.horizontalCenter
        visible:                    standoffController.statusMessage !== ""
        z:                          QGroundControl.zOrderTopMost
        radius:                     ScreenTools.defaultFontPixelHeight / 3
        color:                      Qt.rgba(0, 0, 0, 0.75)
        border.color:               "#E24B4A"
        width:                      Math.min(_root.width * 0.8, bannerLabel.implicitWidth + ScreenTools.defaultFontPixelHeight * 2)
        height:                     bannerLabel.implicitHeight + ScreenTools.defaultFontPixelHeight

        QGCLabel {
            id:                 bannerLabel
            anchors.centerIn:   parent
            width:              parent.width - ScreenTools.defaultFontPixelHeight * 2
            wrapMode:           Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
            color:              "white"
            text:               qsTr("Standoff aborted: %1").arg(standoffController.statusMessage)
        }
    }

    onMapClicked: (position) => {
        // STRATUM: standoff pick mode wins the click. Report the coordinate to the
        // Set Standoff panel and suppress the guided-action menu entirely.
        if (_root._standoffPickMode) {
            _root.standoffTargetPicked(_root.toCoordinate(Qt.point(position.x, position.y), false /* clipToViewPort */))
            return
        }
        // STRATUM: while defining the AOP, map clicks belong to the polygon
        // editor (vertex add/drag); suppress the guided-action drop panel.
        if (_root._aopEditMode) {
            return
        }
        if (!globals.guidedControllerFlyView.guidedUIVisible &&
            (globals.guidedControllerFlyView.showGotoLocation || globals.guidedControllerFlyView.showOrbit ||
             globals.guidedControllerFlyView.showROI || globals.guidedControllerFlyView.showSetHome ||
             globals.guidedControllerFlyView.showSetEstimatorOrigin || _activeVehicle)) {

            position = Qt.point(position.x, position.y)
            var clickCoord = _root.toCoordinate(position, false /* clipToViewPort */)
            // For some strange reason using mainWindow in mapToItem doesn't work, so we use globals.parent instead which also gets us mainWindow
            position = _root.mapToItem(globals.parent, position)
            var dropPanel = mapClickDropPanelComponent.createObject(mainWindow, { mapClickCoord: clickCoord, clickRect: Qt.rect(position.x, position.y, 0, 0) })
            dropPanel.open()
        }
    }

    // STRATUM: crosshair cursor while the Set Standoff panel is picking a target.
    // acceptedButtons: NoButton keeps the area event-transparent, so clicks still
    // reach the map's own click handling; the area exists purely for the cursor.
    MouseArea {
        anchors.fill:    parent
        visible:         _root._standoffPickMode
        acceptedButtons: Qt.NoButton
        cursorShape:     Qt.CrossCursor
        z:               QGroundControl.zOrderTopMost
    }

    MapScale {
        id:                 mapScale
        anchors.margins:    _toolsMargin
        anchors.left:       parent.left
        anchors.top:        parent.top
        mapControl:         _root
        visible:            !ScreenTools.isTinyScreen && QGroundControl.corePlugin.options.flyView.showMapScale && mapControl.pipState.state === mapControl.pipState.windowState
    }

    // STRATUM: The AOP edit toolbar lives in FlyViewWidgetLayer.qml (vehicle-aware
    // "Apply changes" / "Cancel" bar). It was previously duplicated here as a second
    // top-center bar bound to the same _aopEditMode, producing two overlapping bars.
}
