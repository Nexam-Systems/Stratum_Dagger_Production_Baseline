#pragma once

#include <utility>

#include <QtCore/QObject>
#include <QtPositioning/QGeoCoordinate>
#include <QtQmlIntegration/QtQmlIntegration>

class Viewer3DMapProvider : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("Base class")

public:
    explicit Viewer3DMapProvider(QObject *parent = nullptr) : QObject(parent) {}

    virtual bool mapLoaded() const = 0;
    virtual QGeoCoordinate gpsRef() const = 0;
    virtual std::pair<QGeoCoordinate, QGeoCoordinate> mapBoundingBox() const = 0;

    /// STRATUM KAN-55: synthesize a tile-only region (no provider data file) centered on
    /// `center`, so the 3D view can render the map-tile ground plane out of the box.
    /// Providers that need a data file may ignore the request once real data is loaded.
    virtual void setStandaloneRegion(const QGeoCoordinate &center, double radiusMeters) { Q_UNUSED(center); Q_UNUSED(radiusMeters); }

signals:
    void gpsRefChanged(QGeoCoordinate newGpsRef, bool isRefSet);
    void mapChanged();
};
