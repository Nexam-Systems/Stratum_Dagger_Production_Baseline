#pragma once

#include <QtCore/QObject>
#include <QtCore/QPointer>
#include <QtCore/qcontainerfwd.h>

#include "Viewer3DTileInfo.h"

struct QGCCacheTile;
class QNetworkAccessManager;
class QNetworkReply;
class QTimer;

class Viewer3DTileReply : public QObject
{
    Q_OBJECT

public:
    using TileInfo_t = Viewer3DTileInfo;

    explicit Viewer3DTileReply(int zoomLevel, int tileX, int tileY, int mapId, const QString &mapType, QNetworkAccessManager *networkManager, QObject *parent = nullptr);
    ~Viewer3DTileReply();

signals:
    void tileDone(TileInfo_t);
    void tileEmpty(TileInfo_t);
    void tileGiveUp(TileInfo_t);

private:
    void _prepareDownload();
    void _onRequestFinished();
    void _onRequestError();
    void _onTimeout();
    void _onCacheHit(QGCCacheTile *tile);
    void _onCacheMiss();
    void _disconnectReply();
    bool _isBingEmptyTile() const;

    static constexpr int kTimeoutMs   = 10000;
    static constexpr int kMaxRetries  = 5;

    QNetworkAccessManager *_networkManager = nullptr;
    // STRATUM KAN-55: QPointer, not a raw pointer. The QNetworkReply is parented to the
    // network manager, which is an earlier-created sibling child of Viewer3DTileQuery.
    // When the query is destroyed (deleteLater after the texture completes), QObject
    // deletes children in creation order: the manager - and with it every QNetworkReply -
    // dies before the Viewer3DTileReply children, whose destructors then called
    // _reply->abort() through a dangling pointer (virtual call through freed memory ->
    // CFG fast-fail, captured in crash dump STRATUM.exe.15552.dmp). QPointer nulls
    // automatically when the reply is deleted out from under us.
    QPointer<QNetworkReply> _reply;
    QTimer *_timeoutTimer = nullptr;

    TileInfo_t _tile;
    int _timeoutCounter = 0;

    static QByteArray _bingNoTileImage;
};
