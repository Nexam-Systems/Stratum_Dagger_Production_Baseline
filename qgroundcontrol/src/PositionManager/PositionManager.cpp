#include "PositionManager.h"
#include "AppMessages.h"
#include "Fact.h"
#include "FlyViewSettings.h"
#include "QGCCorePlugin.h"
#include "SettingsManager.h"
#include "SimulatedPosition.h"
// #include "QGCSensors.h"
#include "QGCLoggingCategory.h"

#include <QtCore/QApplicationStatic>
#include <QtCore/QPermissions>
#include <QtCore/QTimer>
#include <QtPositioning/QNmeaPositionInfoSource>

QGC_LOGGING_CATEGORY(QGCPositionManagerLog, "PositionManager.QGCPositionManager")
// STRATUM KAN-56 (#97): operator-position part of the sortie record (source and
// staleness changes). Same category name as the Vehicle-side sortie log so one
// filter rule enables the full history.
QGC_LOGGING_CATEGORY(StratumSortieOpLog, "Stratum.Sortie")

Q_APPLICATION_STATIC(QGCPositionManager, _positionManager);

QGCPositionManager::QGCPositionManager(QObject *parent)
    : QObject(parent)
{
    qCDebug(QGCPositionManagerLog) << this;
}

QGCPositionManager::~QGCPositionManager()
{
    qCDebug(QGCPositionManagerLog) << this;
}

QGCPositionManager *QGCPositionManager::instance()
{
    return _positionManager();
}

void QGCPositionManager::init()
{
    _initOperatorSource();  // STRATUM KAN-56 (#97)

    if (QGC::runningUnitTests()) {
        _simulatedSource = new SimulatedPosition(this);
        _setPositionSource(QGCPositionSource::Simulated);
    } else {
        _checkPermission();
    }
}

// STRATUM KAN-56 (#97): wire the GCS/Operator Position source machinery. The OP has two
// sources - live GNSS and a manually entered fixed position (flyViewSettings.opManual*,
// persisted per GCS) - and the live source is marked stale when it stops updating for
// the configured timeout. Source changes are part of the sortie record.
void QGCPositionManager::_initOperatorSource()
{
    FlyViewSettings* flyViewSettings = SettingsManager::instance()->flyViewSettings();

    _staleTimer = new QTimer(this);
    _staleTimer->setSingleShot(true);
    connect(_staleTimer, &QTimer::timeout, this, [this]() {
        if (!_manualSource) {
            qCInfo(StratumSortieOpLog) << "Operator position stale: no live GNSS update within timeout";
            _setStale(true);
        }
    });

    connect(flyViewSettings->opManualSource(), &Fact::rawValueChanged, this, &QGCPositionManager::_applyOperatorSource);
    connect(flyViewSettings->opManualLatitude(), &Fact::rawValueChanged, this, &QGCPositionManager::_applyOperatorSource);
    connect(flyViewSettings->opManualLongitude(), &Fact::rawValueChanged, this, &QGCPositionManager::_applyOperatorSource);
    connect(flyViewSettings->opManualAltitudeAMSL(), &Fact::rawValueChanged, this, &QGCPositionManager::_applyOperatorSource);

    _applyOperatorSource();
}

void QGCPositionManager::_applyOperatorSource()
{
    FlyViewSettings* flyViewSettings = SettingsManager::instance()->flyViewSettings();
    const bool manual = flyViewSettings->opManualSource()->rawValue().toBool();

    if (manual != _manualSource) {
        _manualSource = manual;
        qCInfo(StratumSortieOpLog) << "Operator position source changed to" << (manual ? "manual (surveyed)" : "live GNSS");
        emit gcsPositionSourceChanged();
    }

    if (_manualSource) {
        const QGeoCoordinate manualCoord(flyViewSettings->opManualLatitude()->rawValue().toDouble(),
                                         flyViewSettings->opManualLongitude()->rawValue().toDouble(),
                                         flyViewSettings->opManualAltitudeAMSL()->rawValue().toDouble());
        // Treat the untouched default (0,0) as "not yet surveyed" rather than null island.
        const bool manualSet = manualCoord.isValid() &&
                               !(qFuzzyIsNull(manualCoord.latitude()) && qFuzzyIsNull(manualCoord.longitude()));
        _staleTimer->stop();
        _setStale(false);
        _setGCSHeading(qQNaN());
        _setGCSPosition(manualSet ? manualCoord : QGeoCoordinate());
    } else {
        // Back to live: restore the last live fix (if any) and let the stale timer decide
        // whether it is still fresh.
        _setGCSPosition(_lastLivePosition);
        _setGCSHeading(_lastLiveHeading);
        if (_lastLivePosition.isValid()) {
            _staleTimer->start(static_cast<int>(flyViewSettings->opStaleTimeoutSecs()->rawValue().toUInt()) * 1000);
        }
    }
}

void QGCPositionManager::_setStale(bool stale)
{
    if (_stale != stale) {
        _stale = stale;
        emit gcsPositionStaleChanged();
    }
}

void QGCPositionManager::_setupPositionSources()
{
    _defaultSource = QGCCorePlugin::instance()->createPositionSource(this);
    if (_defaultSource) {
        _usingPluginSource = true;
    } else {
        qCDebug(QGCPositionManagerLog) << Q_FUNC_INFO << QGeoPositionInfoSource::availableSources();

        _defaultSource = QGeoPositionInfoSource::createDefaultSource(this);
        if (!_defaultSource) {
            qCWarning(QGCPositionManagerLog) << Q_FUNC_INFO << "No default source available";
            return;
        }
    }

    _setPositionSource(QGCPositionSource::InternalGPS);
}

void QGCPositionManager::_handlePermissionStatus(Qt::PermissionStatus permissionStatus)
{
    if (permissionStatus == Qt::PermissionStatus::Granted) {
        _setupPositionSources();
    } else {
        qCWarning(QGCPositionManagerLog) << Q_FUNC_INFO << "Location Permission Denied";
    }
}

void QGCPositionManager::_checkPermission()
{
    QLocationPermission locationPermission;
    locationPermission.setAccuracy(QLocationPermission::Precise);

    const Qt::PermissionStatus permissionStatus = QCoreApplication::instance()->checkPermission(locationPermission);
    if (permissionStatus == Qt::PermissionStatus::Undetermined) {
        QCoreApplication::instance()->requestPermission(locationPermission, this, [this](const QPermission &permission) {
            _handlePermissionStatus(permission.status());
        });
    } else {
        _handlePermissionStatus(permissionStatus);
    }
}

void QGCPositionManager::setNmeaSourceDevice(QIODevice *device)
{
    if (_nmeaSource) {
        _nmeaSource->stopUpdates();
        (void) disconnect(_nmeaSource);

        if (_currentSource == _nmeaSource) {
            _currentSource = nullptr;
        }

        delete _nmeaSource;
        _nmeaSource = nullptr;
    }

    _nmeaSource = new QNmeaPositionInfoSource(QNmeaPositionInfoSource::RealTimeMode, this);
    _nmeaSource->setDevice(device);
    _nmeaSource->setUserEquivalentRangeError(5.1);
    _setPositionSource(QGCPositionManager::NmeaGPS);
}

void QGCPositionManager::_positionUpdated(const QGeoPositionInfo &update)
{
    _geoPositionInfo = update;
    _gcsPositioningError = QGeoPositionInfoSource::NoError;

    // STRATUM KAN-56 (#97): live fixes accumulate into _lastLivePosition; they drive the
    // published OP only while the live source is selected. Every live fix also refreshes
    // the staleness window.
    QGeoCoordinate newGCSPosition(_lastLivePosition);

    if (update.hasAttribute(QGeoPositionInfo::HorizontalAccuracy)) {
        if ((qAbs(update.coordinate().latitude()) > 0.001) && (qAbs(update.coordinate().longitude()) > 0.001)) {
            _gcsPositionHorizontalAccuracy = update.attribute(QGeoPositionInfo::HorizontalAccuracy);
            if (_gcsPositionHorizontalAccuracy <= kMinHorizonalAccuracyMeters) {
                newGCSPosition.setLatitude(update.coordinate().latitude());
                newGCSPosition.setLongitude(update.coordinate().longitude());
            }
            emit gcsPositionHorizontalAccuracyChanged(_gcsPositionHorizontalAccuracy);
        }
    }

    if (update.hasAttribute(QGeoPositionInfo::VerticalAccuracy)) {
        _gcsPositionVerticalAccuracy = update.attribute(QGeoPositionInfo::VerticalAccuracy);
        if (_gcsPositionVerticalAccuracy <= kMinVerticalAccuracyMeters) {
            newGCSPosition.setAltitude(update.coordinate().altitude());
        }
    }

    _gcsPositionAccuracy = sqrt(pow(_gcsPositionHorizontalAccuracy, 2) + pow(_gcsPositionVerticalAccuracy, 2));

    _lastLivePosition = newGCSPosition;
    if (_lastLivePosition.isValid() && _staleTimer) {
        _setStale(false);
        _staleTimer->start(static_cast<int>(SettingsManager::instance()->flyViewSettings()->opStaleTimeoutSecs()->rawValue().toUInt()) * 1000);
    }
    if (!_manualSource) {
        _setGCSPosition(newGCSPosition);
    }

    if (update.hasAttribute(QGeoPositionInfo::DirectionAccuracy)) {
        _gcsDirectionAccuracy = update.attribute(QGeoPositionInfo::DirectionAccuracy);
        if (_gcsDirectionAccuracy <= kMinDirectionAccuracyDegrees) {
            _lastLiveHeading = update.attribute(QGeoPositionInfo::Direction);
            if (!_manualSource) {
                _setGCSHeading(_lastLiveHeading);
            }
        }
    } else if (_usingPluginSource) {
        _lastLiveHeading = update.attribute(QGeoPositionInfo::Direction);
        if (!_manualSource) {
            _setGCSHeading(_lastLiveHeading);
        }
    }

    emit positionInfoUpdated(update);
}

void QGCPositionManager::_positionError(QGeoPositionInfoSource::Error gcsPositioningError)
{
    qCWarning(QGCPositionManagerLog) << Q_FUNC_INFO << "Positioning error:" << gcsPositioningError;
    _gcsPositioningError = gcsPositioningError;
}

void QGCPositionManager::_setGCSHeading(qreal newGCSHeading)
{
    if (newGCSHeading != _gcsHeading) {
        _gcsHeading = newGCSHeading;
        emit gcsHeadingChanged(_gcsHeading);
    }
}

void QGCPositionManager::_setGCSPosition(const QGeoCoordinate& newGCSPosition)
{
    if (newGCSPosition != _gcsPosition) {
        _gcsPosition = newGCSPosition;
        emit gcsPositionChanged(_gcsPosition);
    }
}

void QGCPositionManager::_setPositionSource(QGCPositionSource source)
{
    if (_currentSource != nullptr) {
        _currentSource->stopUpdates();
        (void) disconnect(_currentSource);

        _geoPositionInfo = QGeoPositionInfo();
        emit positionInfoUpdated(_geoPositionInfo);

        // STRATUM KAN-56 (#97): switching live sources invalidates the live fix, but a
        // manually surveyed operator position stays published.
        _lastLivePosition = QGeoCoordinate();
        _lastLiveHeading = qQNaN();
        if (!_manualSource) {
            _setGCSPosition(QGeoCoordinate());
            _setGCSHeading(qQNaN());
        }

        _gcsPositionHorizontalAccuracy = std::numeric_limits<qreal>::infinity();
        emit gcsPositionHorizontalAccuracyChanged(_gcsPositionHorizontalAccuracy);
    }

    switch (source) {
    case QGCPositionManager::Log:
        break;
    case QGCPositionManager::Simulated:
        _currentSource = _simulatedSource;
        break;
    case QGCPositionManager::NmeaGPS:
        _currentSource = _nmeaSource;
        break;
    case QGCPositionManager::InternalGPS:
        _currentSource = _defaultSource;
        break;
    case QGCPositionManager::ExternalGPS:
        break;
    default:
        _currentSource = _defaultSource;
        break;
    }

    if (_currentSource != nullptr) {
        _currentSource->setPreferredPositioningMethods(QGeoPositionInfoSource::SatellitePositioningMethods);
        _updateInterval = _currentSource->minimumUpdateInterval();
        #if !defined(Q_OS_DARWIN) && !defined(Q_OS_IOS)
            _currentSource->setUpdateInterval(_updateInterval);
        #endif

        (void) connect(_currentSource, &QGeoPositionInfoSource::positionUpdated, this, &QGCPositionManager::_positionUpdated);
        (void) connect(_currentSource, &QGeoPositionInfoSource::errorOccurred, this, &QGCPositionManager::_positionError);

        // (void) connect(QGCCompass::instance(), &QGCCompass::positionUpdated, this, &QGCPositionManager::_positionUpdated);

        _currentSource->startUpdates();
    }
}
