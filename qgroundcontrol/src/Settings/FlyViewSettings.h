#pragma once

#include <QtQmlIntegration/QtQmlIntegration>

#include "SettingsGroup.h"

class FlyViewSettings : public SettingsGroup
{
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("")
public:
    FlyViewSettings(QObject* parent = nullptr);

    DEFINE_SETTING_NAME_GROUP()

    DEFINE_SETTINGFACT(guidedMinimumAltitude)
    DEFINE_SETTINGFACT(guidedMaximumAltitude)
    DEFINE_SETTINGFACT(showLogReplayStatusBar)
    DEFINE_SETTINGFACT(showAdditionalIndicatorsCompass)
    DEFINE_SETTINGFACT(lockNoseUpCompass)
    DEFINE_SETTINGFACT(maxGoToLocationDistance)
    DEFINE_SETTINGFACT(standoffMinDistance)
    DEFINE_SETTINGFACT(standoffMaxDistance)
    DEFINE_SETTINGFACT(standoffMinHeight)
    DEFINE_SETTINGFACT(standoffMaxHeight)
    DEFINE_SETTINGFACT(standoffLinkRangeLimit)
    DEFINE_SETTINGFACT(standoffHoldHorizontalTolerance)
    DEFINE_SETTINGFACT(standoffHoldVerticalTolerance)
    DEFINE_SETTINGFACT(standoffHoldDwellTime)
    DEFINE_SETTINGFACT(rightPanelOpacity)
    DEFINE_SETTINGFACT(maxAOPDistance)
    DEFINE_SETTINGFACT(forwardFlightGoToLocationLoiterRad)
    DEFINE_SETTINGFACT(goToLocationRequiresConfirmInGuided)
    DEFINE_SETTINGFACT(keepMapCenteredOnVehicle)
    DEFINE_SETTINGFACT(showSimpleCameraControl)
    DEFINE_SETTINGFACT(showObstacleDistanceOverlay)
    DEFINE_SETTINGFACT(instrumentQmlFile2)
    DEFINE_SETTINGFACT(requestControlAllowTakeover)
    DEFINE_SETTINGFACT(requestControlTimeout)
    DEFINE_SETTINGFACT(enableAutomaticMissionPopups)
    DEFINE_SETTINGFACT(lowBatteryRTLVoltage)

    // STRATUM KAN-56 (#97): separate position entities
    DEFINE_SETTINGFACT(launchPointMinAltitude)
    DEFINE_SETTINGFACT(lpHpDivergenceThreshold)
    DEFINE_SETTINGFACT(opStaleTimeoutSecs)
    DEFINE_SETTINGFACT(opManualSource)
    DEFINE_SETTINGFACT(opManualLatitude)
    DEFINE_SETTINGFACT(opManualLongitude)
    DEFINE_SETTINGFACT(opManualAltitudeAMSL)
};
