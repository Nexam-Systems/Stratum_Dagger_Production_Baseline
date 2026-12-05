#pragma once

#include <QtCore/QObject>
#include <QtPositioning/QGeoCoordinate>
#include <QtQmlIntegration/QtQmlIntegration>

class QVariant;
class Vehicle;
class Viewer3DMapProvider;

class Viewer3DManager : public QObject
{
    Q_OBJECT
    QML_NAMED_ELEMENT(QGCViewer3DManager)
    QML_SINGLETON
    Q_MOC_INCLUDE("Viewer3DMapProvider.h")

    Q_PROPERTY(Viewer3DMapProvider *mapProvider  READ mapProvider  CONSTANT)
    Q_PROPERTY(QGeoCoordinate       gpsRef      READ gpsRef       NOTIFY gpsRefChanged)
    Q_PROPERTY(DisplayMode          displayMode READ displayMode  NOTIFY displayModeChanged)

public:
    enum DisplayMode {
        Map,
        View3D,
    };
    Q_ENUM(DisplayMode)

    explicit Viewer3DManager(QObject *parent = nullptr);

    Viewer3DMapProvider *mapProvider() const { return _mapProvider; }
    QGeoCoordinate gpsRef() const { return _gpsRef; }
    DisplayMode displayMode() const { return _displayMode; }

    Q_INVOKABLE void setDisplayMode(DisplayMode mode);

    /// STRATUM KAN-55: enter the 3D view, synthesizing a tile-only region when no OSM
    /// file is loaded so the toggle works out of the box. The region is centered on the
    /// vehicle reference when available, otherwise on `fallbackCenter` (the 2D map center).
    Q_INVOKABLE void requestView3D(const QGeoCoordinate &fallbackCenter);

signals:
    void gpsRefChanged();
    void displayModeChanged();

private:
    enum class GpsRefSource {
        None,
        Map,
        Vehicle,
    };

    void _onGpsRefChanged(const QGeoCoordinate &newGpsRef, bool isRefSet);
    void _onActiveVehicleChanged(Vehicle *vehicle);
    void _onActiveVehicleCoordinateChanged(const QGeoCoordinate &newCoordinate);
    void _onEnabledChanged(const QVariant &value);

    Viewer3DMapProvider *_mapProvider = nullptr;
    Vehicle *_activeVehicle = nullptr;

    QGeoCoordinate _gpsRef;
    GpsRefSource _gpsRefSource = GpsRefSource::None;
    DisplayMode _displayMode = DisplayMode::Map;
};
