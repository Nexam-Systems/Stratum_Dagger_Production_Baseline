#pragma once

#include "SettingsGroup.h"

/// STRATUM KAN-54: Microhard link-quality monitor settings (Telnet polling of the
/// ground/air radios for uplink and downlink SNR shown on the top status bar).
class MicrohardSettings : public SettingsGroup
{
    Q_OBJECT

public:
    MicrohardSettings(QObject* parent = nullptr);

    DEFINE_SETTING_NAME_GROUP()

    DEFINE_SETTINGFACT(linkMonitorEnabled)
    DEFINE_SETTINGFACT(groundRadioHost)
    DEFINE_SETTINGFACT(airRadioHost)
    DEFINE_SETTINGFACT(telnetPort)
    DEFINE_SETTINGFACT(username)
    DEFINE_SETTINGFACT(password)
    DEFINE_SETTINGFACT(pollIntervalMs)
};
