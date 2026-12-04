#pragma once

#include <QtCore/QObject>
#include <QtPositioning/QGeoCoordinate>
#include <QtPositioning/QGeoPositionInfo>
#include <QtPositioning/QGeoPositionInfoSource>
#include <QtQmlIntegration/QtQmlIntegration>

class QNmeaPositionInfoSource;
class QGCCompass;
class QTimer;

class QGCPositionManager : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("")

    Q_PROPERTY(QGeoCoordinate gcsPosition                   READ gcsPosition                    NOTIFY gcsPositionChanged)
    Q_PROPERTY(qreal          gcsHeading                    READ gcsHeading                     NOTIFY gcsHeadingChanged)
    Q_PROPERTY(qreal          gcsPositionHorizontalAccuracy READ gcsPositionHorizontalAccuracy  NOTIFY gcsPositionHorizontalAccuracyChanged)
    // STRATUM KAN-56 (#97): GCS/Operator Position source + staleness. The OP supports a
    // live source (GCS GNSS) and a manual surveyed entry (flyViewSettings.opManual*),
    // and is marked stale when the live source stops updating.
    Q_PROPERTY(bool           gcsPositionManualSource       READ gcsPositionManualSource        NOTIFY gcsPositionSourceChanged)
    Q_PROPERTY(bool           gcsPositionStale              READ gcsPositionStale               NOTIFY gcsPositionStaleChanged)

public:
    explicit QGCPositionManager(QObject *parent = nullptr);
    ~QGCPositionManager();

    /// Gets the singleton instance of AudioOutput.
    ///     @return The singleton instance.
    static QGCPositionManager *instance();

    void init();
    QGeoCoordinate gcsPosition() const { return _gcsPosition; }
    qreal gcsHeading() const { return _gcsHeading; }
    qreal gcsPositionHorizontalAccuracy() const { return _gcsPositionHorizontalAccuracy; }
    bool gcsPositionManualSource() const { return _manualSource; }      // STRATUM KAN-56
    bool gcsPositionStale() const { return _stale; }                    // STRATUM KAN-56
    QGeoPositionInfo geoPositionInfo() const { return _geoPositionInfo; }
    QGeoPositionInfoSource::Error gcsPositioningError() const { return _gcsPositioningError; }

    int updateInterval() const { return _updateInterval; }

    void setNmeaSourceDevice(QIODevice *device);

signals:
    void gcsPositionChanged(QGeoCoordinate gcsPosition);
    void gcsHeadingChanged(qreal gcsHeading);
    void positionInfoUpdated(QGeoPositionInfo update);
    void gcsPositionHorizontalAccuracyChanged(qreal gcsPositionHorizontalAccuracy);
    void gcsPositionSourceChanged();    // STRATUM KAN-56
    void gcsPositionStaleChanged();     // STRATUM KAN-56

private slots:
    void _positionUpdated(const QGeoPositionInfo &update);
    void _positionError(QGeoPositionInfoSource::Error gcsPositioningError);

private:
    enum QGCPositionSource {
        Simulated,
        InternalGPS,
        Log,
        NmeaGPS,
        ExternalGPS
    };

    void _setPositionSource(QGCPositionSource source);
    void _setupPositionSources();
    void _handlePermissionStatus(Qt::PermissionStatus permissionStatus);
    void _checkPermission();
    void _setGCSHeading(qreal newGCSHeading);
    void _setGCSPosition(const QGeoCoordinate &newGCSPosition);
    // STRATUM KAN-56 (#97)
    void _initOperatorSource();
    void _applyOperatorSource();
    void _setStale(bool stale);

    bool _usingPluginSource = false;
    int _updateInterval = 0;

    // STRATUM KAN-56 (#97)
    bool _manualSource = false;
    bool _stale = false;
    QGeoCoordinate _lastLivePosition;
    qreal _lastLiveHeading = qQNaN();
    QTimer *_staleTimer = nullptr;

    QGeoPositionInfo _geoPositionInfo;
    QGeoPositionInfoSource::Error  _gcsPositioningError = QGeoPositionInfoSource::NoError;

    QGeoCoordinate _gcsPosition;
    qreal _gcsHeading = qQNaN();
    qreal _gcsPositionHorizontalAccuracy = std::numeric_limits<qreal>::infinity();
    qreal _gcsPositionVerticalAccuracy = std::numeric_limits<qreal>::infinity();
    qreal _gcsPositionAccuracy = std::numeric_limits<qreal>::infinity();
    qreal _gcsDirectionAccuracy = std::numeric_limits<qreal>::infinity();

    QGeoPositionInfoSource *_currentSource = nullptr;
    QGeoPositionInfoSource *_defaultSource = nullptr;
    QNmeaPositionInfoSource *_nmeaSource = nullptr;
    QGeoPositionInfoSource *_simulatedSource = nullptr;

    QGCCompass *_compass = nullptr;

    static constexpr qreal kMinHorizonalAccuracyMeters = 100.;
    static constexpr qreal kMinVerticalAccuracyMeters = 10.;
    static constexpr qreal kMinDirectionAccuracyDegrees = 30.;
};
