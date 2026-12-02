#pragma once

#include <QtCore/QByteArray>
#include <QtCore/QObject>
#include <QtCore/QString>
#include <QtCore/QTimer>
#include <QtQmlIntegration/QtQmlIntegration>

class QTcpSocket;

/// STRATUM KAN-54: one Telnet session to a Microhard radio. Logs in through the
/// standard login/password prompts, then periodically issues AT+MWSTATUS and parses
/// the "SNR (dB)" line out of the Connection Info block. Reconnects automatically
/// whenever the socket drops or the radio becomes unreachable.
class MicrohardTelnetClient : public QObject
{
    Q_OBJECT

public:
    explicit MicrohardTelnetClient(const QString& logName, QObject* parent = nullptr);
    ~MicrohardTelnetClient() override;

    void configure(const QString& host, quint16 port, const QString& username, const QString& password, int pollIntervalMs);
    void start();
    void stop();

    bool loggedIn() const { return _state == State::Polling; }

signals:
    void snrUpdated(int snrDb);
    void loggedInChanged();

private slots:
    void _onConnected();
    void _onReadyRead();
    void _onSocketClosed();
    void _onPollTick();

private:
    enum class State { Idle, Connecting, WaitLogin, WaitPassword, Polling };

    void _openSocket();
    void _teardownSocket();
    void _scheduleReconnect(int delayMs);
    void _setState(State state);
    void _sendLine(const QByteArray& line);
    QByteArray _stripTelnetControl(const QByteArray& in);
    void _processBuffer();

    static constexpr int kReconnectMs      = 3000;   ///< retry cadence while the radio is unreachable
    static constexpr int kAuthRetryMs      = 10000;  ///< slower retry after a login failure
    static constexpr int kConnectTimeoutMs = 4000;
    static constexpr int kMaxBufferBytes   = 65536;

    QString     _logName;
    QString     _host;
    quint16     _port = 23;
    QString     _username;
    QString     _password;
    int         _pollIntervalMs = 1000;
    bool        _started = false;

    QTcpSocket* _socket = nullptr;
    QTimer      _pollTimer;
    QTimer      _reconnectTimer;
    QTimer      _connectTimeoutTimer;
    State       _state = State::Idle;
    QByteArray  _buffer;
    bool        _iacSubnegotiation = false;
};

/// STRATUM KAN-54: Microhard link-quality monitor. Owns two Telnet clients - one to the
/// ground radio and one to the air radio (reached across the RF link). Each radio reports
/// the SNR of what it receives, so:
///   - ground radio SNR = downlink quality (air -> ground)
///   - air radio SNR    = uplink quality   (ground -> air)
/// The top status bar shows both next to the RTL-PNR timer. Readings go invalid ("--")
/// when a radio stops answering; sessions reconnect automatically.
class MicrohardLinkMonitor : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("")
    Q_PROPERTY(bool linkConnected    READ linkConnected    NOTIFY statusChanged)
    Q_PROPERTY(int  uplinkSnrDb      READ uplinkSnrDb      NOTIFY statusChanged)
    Q_PROPERTY(bool uplinkSnrValid   READ uplinkSnrValid   NOTIFY statusChanged)
    Q_PROPERTY(int  downlinkSnrDb    READ downlinkSnrDb    NOTIFY statusChanged)
    Q_PROPERTY(bool downlinkSnrValid READ downlinkSnrValid NOTIFY statusChanged)

public:
    explicit MicrohardLinkMonitor(QObject* parent = nullptr);
    ~MicrohardLinkMonitor() override;

    static MicrohardLinkMonitor* instance();

    bool linkConnected() const    { return _linkConnected; }
    int  uplinkSnrDb() const      { return _uplinkSnrDb; }
    bool uplinkSnrValid() const   { return _uplinkSnrValid; }
    int  downlinkSnrDb() const    { return _downlinkSnrDb; }
    bool downlinkSnrValid() const { return _downlinkSnrValid; }

signals:
    void statusChanged();

private slots:
    void _applySettings();
    void _refresh();

private:
    void _stopAll();
    int  _staleThresholdMs() const;

    MicrohardTelnetClient* _groundClient = nullptr;    ///< downlink SNR source
    MicrohardTelnetClient* _airClient = nullptr;       ///< uplink SNR source

    QTimer _refreshTimer;                              ///< 1 Hz validity/staleness tick

    bool   _linkConnected = false;
    int    _uplinkSnrDb = 0;
    bool   _uplinkSnrValid = false;
    qint64 _uplinkLastMs = 0;
    int    _downlinkSnrDb = 0;
    bool   _downlinkSnrValid = false;
    qint64 _downlinkLastMs = 0;
    int    _pollIntervalMs = 1000;
};
