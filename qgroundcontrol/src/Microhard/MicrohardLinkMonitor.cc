#include "MicrohardLinkMonitor.h"
#include "MicrohardSettings.h"
#include "QGCLoggingCategory.h"
#include "SettingsManager.h"
#include "Fact.h"

#include <QtCore/QApplicationStatic>
#include <QtCore/QCoreApplication>
#include <QtCore/QDateTime>
#include <QtCore/QRegularExpression>
#include <QtNetwork/QTcpSocket>

QGC_LOGGING_CATEGORY(MicrohardLinkMonitorLog, "Microhard.LinkMonitor")

// ---------------------------------------------------------------------------
// MicrohardTelnetClient
// ---------------------------------------------------------------------------

MicrohardTelnetClient::MicrohardTelnetClient(const QString& logName, QObject* parent)
    : QObject(parent)
    , _logName(logName)
{
    _pollTimer.setInterval(_pollIntervalMs);
    connect(&_pollTimer, &QTimer::timeout, this, &MicrohardTelnetClient::_onPollTick);

    _reconnectTimer.setSingleShot(true);
    connect(&_reconnectTimer, &QTimer::timeout, this, [this]() {
        if (_started) {
            _openSocket();
        }
    });

    _connectTimeoutTimer.setSingleShot(true);
    _connectTimeoutTimer.setInterval(kConnectTimeoutMs);
    connect(&_connectTimeoutTimer, &QTimer::timeout, this, [this]() {
        if (_state == State::Connecting) {
            qCDebug(MicrohardLinkMonitorLog) << _logName << "connect timeout to" << _host;
            _teardownSocket();
            _scheduleReconnect(kReconnectMs);
        }
    });
}

MicrohardTelnetClient::~MicrohardTelnetClient()
{
    stop();
}

void MicrohardTelnetClient::configure(const QString& host, quint16 port, const QString& username, const QString& password, int pollIntervalMs)
{
    _host = host;
    _port = port;
    _username = username;
    _password = password;
    _pollIntervalMs = qMax(250, pollIntervalMs);
    _pollTimer.setInterval(_pollIntervalMs);
}

void MicrohardTelnetClient::start()
{
    if (_started) {
        return;
    }
    _started = true;
    _openSocket();
}

void MicrohardTelnetClient::stop()
{
    _started = false;
    _reconnectTimer.stop();
    _teardownSocket();
}

void MicrohardTelnetClient::_openSocket()
{
    _teardownSocket();

    if (_host.isEmpty() || _port == 0) {
        return;
    }

    _socket = new QTcpSocket(this);
    connect(_socket, &QTcpSocket::connected, this, &MicrohardTelnetClient::_onConnected);
    connect(_socket, &QTcpSocket::readyRead, this, &MicrohardTelnetClient::_onReadyRead);
    connect(_socket, &QTcpSocket::disconnected, this, &MicrohardTelnetClient::_onSocketClosed);
    connect(_socket, &QTcpSocket::errorOccurred, this, [this](QAbstractSocket::SocketError) { _onSocketClosed(); });

    _buffer.clear();
    _iacSubnegotiation = false;
    _setState(State::Connecting);
    _connectTimeoutTimer.start();
    qCDebug(MicrohardLinkMonitorLog) << _logName << "connecting to" << _host << ":" << _port;
    _socket->connectToHost(_host, _port);
}

void MicrohardTelnetClient::_teardownSocket()
{
    _connectTimeoutTimer.stop();
    _pollTimer.stop();
    if (_socket) {
        _socket->disconnect(this);
        _socket->abort();
        _socket->deleteLater();
        _socket = nullptr;
    }
    _setState(State::Idle);
}

void MicrohardTelnetClient::_scheduleReconnect(int delayMs)
{
    if (_started && !_reconnectTimer.isActive()) {
        _reconnectTimer.start(delayMs);
    }
}

void MicrohardTelnetClient::_setState(State state)
{
    if (_state == state) {
        return;
    }
    const bool wasLoggedIn = loggedIn();
    _state = state;
    if (wasLoggedIn != loggedIn()) {
        emit loggedInChanged();
    }
}

void MicrohardTelnetClient::_sendLine(const QByteArray& line)
{
    if (_socket && _socket->state() == QAbstractSocket::ConnectedState) {
        _socket->write(line + "\r\n");
    }
}

void MicrohardTelnetClient::_onConnected()
{
    _connectTimeoutTimer.stop();
    _setState(State::WaitLogin);
}

void MicrohardTelnetClient::_onSocketClosed()
{
    if (!_socket) {
        return;
    }
    qCDebug(MicrohardLinkMonitorLog) << _logName << "session closed:" << _socket->errorString();
    _teardownSocket();
    _scheduleReconnect(kReconnectMs);
}

void MicrohardTelnetClient::_onPollTick()
{
    if (_state == State::Polling) {
        _sendLine(QByteArrayLiteral("AT+MWSTATUS"));
    }
}

/// Removes telnet IAC command/negotiation sequences so prompt matching sees clean text.
QByteArray MicrohardTelnetClient::_stripTelnetControl(const QByteArray& in)
{
    static constexpr quint8 IAC = 255, SB = 250, SE = 240, WILL = 251, DONT = 254;

    QByteArray out;
    out.reserve(in.size());
    for (int i = 0; i < in.size(); i++) {
        const quint8 c = static_cast<quint8>(in.at(i));
        if (_iacSubnegotiation) {
            if (c == SE) {
                _iacSubnegotiation = false;
            }
            continue;
        }
        if (c == IAC && (i + 1) < in.size()) {
            const quint8 cmd = static_cast<quint8>(in.at(i + 1));
            if (cmd == SB) {
                _iacSubnegotiation = true;
                i++;
            } else if (cmd >= WILL && cmd <= DONT) {
                i += 2;     // IAC WILL/WONT/DO/DONT <option>
            } else {
                i++;        // two-byte IAC command
            }
            continue;
        }
        out.append(static_cast<char>(c));
    }
    return out;
}

void MicrohardTelnetClient::_onReadyRead()
{
    if (!_socket) {
        return;
    }
    _buffer.append(_stripTelnetControl(_socket->readAll()));
    if (_buffer.size() > kMaxBufferBytes) {
        _buffer = _buffer.right(kMaxBufferBytes / 2);
    }
    _processBuffer();
}

void MicrohardTelnetClient::_processBuffer()
{
    const QString text = QString::fromLatin1(_buffer);

    switch (_state) {
    case State::WaitLogin:
        if (text.contains(QStringLiteral("login:"), Qt::CaseInsensitive)) {
            _buffer.clear();
            _sendLine(_username.toLatin1());
            _setState(State::WaitPassword);
        }
        break;

    case State::WaitPassword:
        if (text.contains(QStringLiteral("password:"), Qt::CaseInsensitive)) {
            _buffer.clear();
            _sendLine(_password.toLatin1());
            _setState(State::Polling);
            qCDebug(MicrohardLinkMonitorLog) << _logName << "logged in, polling every" << _pollIntervalMs << "ms";
            _pollTimer.start();
            _onPollTick();  // first reading right away
        }
        break;

    case State::Polling: {
        // A fresh login prompt while polling means the credentials were rejected.
        static const QRegularExpression loginPromptRe(QStringLiteral("login:\\s*$"), QRegularExpression::CaseInsensitiveOption);
        if (text.contains(QStringLiteral("incorrect"), Qt::CaseInsensitive) || loginPromptRe.match(text).hasMatch()) {
            qCWarning(MicrohardLinkMonitorLog) << _logName << "authentication failed for" << _host;
            _teardownSocket();
            _scheduleReconnect(kAuthRetryMs);
            return;
        }

        // Parse every complete "SNR (dB) : NN" occurrence, then drop the consumed text.
        static const QRegularExpression snrRe(QStringLiteral("SNR\\s*\\(dB\\)\\s*:\\s*(-?\\d+)"));
        qsizetype lastEnd = -1;
        QRegularExpressionMatchIterator it = snrRe.globalMatch(text);
        while (it.hasNext()) {
            const QRegularExpressionMatch match = it.next();
            lastEnd = match.capturedEnd();
            emit snrUpdated(match.captured(1).toInt());
        }
        if (lastEnd >= 0) {
            _buffer.remove(0, lastEnd);
        } else if (text.contains(QStringLiteral("OK")) || text.contains(QStringLiteral("ERROR"))) {
            // Completed response with no SNR line (no RF connection): discard it.
            _buffer.clear();
        }
        break;
    }

    case State::Idle:
    case State::Connecting:
        break;
    }
}

// ---------------------------------------------------------------------------
// MicrohardLinkMonitor
// ---------------------------------------------------------------------------

Q_APPLICATION_STATIC(MicrohardLinkMonitor, _microhardLinkMonitorInstance);

MicrohardLinkMonitor* MicrohardLinkMonitor::instance()
{
    return _microhardLinkMonitorInstance();
}

MicrohardLinkMonitor::MicrohardLinkMonitor(QObject* parent)
    : QObject(parent)
{
    qCDebug(MicrohardLinkMonitorLog) << "MicrohardLinkMonitor created";

    _groundClient = new MicrohardTelnetClient(QStringLiteral("GroundRadio"), this);
    _airClient    = new MicrohardTelnetClient(QStringLiteral("AirRadio"), this);

    connect(_groundClient, &MicrohardTelnetClient::snrUpdated, this, [this](int snrDb) {
        _downlinkSnrDb = snrDb;
        _downlinkLastMs = QDateTime::currentMSecsSinceEpoch();
        _refresh();
    });
    connect(_airClient, &MicrohardTelnetClient::snrUpdated, this, [this](int snrDb) {
        _uplinkSnrDb = snrDb;
        _uplinkLastMs = QDateTime::currentMSecsSinceEpoch();
        _refresh();
    });
    connect(_groundClient, &MicrohardTelnetClient::loggedInChanged, this, &MicrohardLinkMonitor::_refresh);
    connect(_airClient,    &MicrohardTelnetClient::loggedInChanged, this, &MicrohardLinkMonitor::_refresh);

    MicrohardSettings* settings = SettingsManager::instance()->microhardSettings();
    if (settings) {
        auto connectSetting = [this](Fact* fact) {
            if (fact) {
                connect(fact, &Fact::rawValueChanged, this, &MicrohardLinkMonitor::_applySettings);
            }
        };
        connectSetting(settings->linkMonitorEnabled());
        connectSetting(settings->groundRadioHost());
        connectSetting(settings->airRadioHost());
        connectSetting(settings->telnetPort());
        connectSetting(settings->username());
        connectSetting(settings->password());
        connectSetting(settings->pollIntervalMs());
    }

    _refreshTimer.setInterval(1000);
    connect(&_refreshTimer, &QTimer::timeout, this, &MicrohardLinkMonitor::_refresh);
    _refreshTimer.start();

    QTimer::singleShot(0, this, &MicrohardLinkMonitor::_applySettings);

    connect(qApp, &QCoreApplication::aboutToQuit, this, &MicrohardLinkMonitor::_stopAll, Qt::QueuedConnection);
}

MicrohardLinkMonitor::~MicrohardLinkMonitor()
{
    _stopAll();
}

void MicrohardLinkMonitor::_stopAll()
{
    _refreshTimer.stop();
    if (_groundClient) {
        _groundClient->stop();
    }
    if (_airClient) {
        _airClient->stop();
    }
}

void MicrohardLinkMonitor::_applySettings()
{
    MicrohardSettings* settings = SettingsManager::instance()->microhardSettings();
    if (!settings) {
        return;
    }

    _groundClient->stop();
    _airClient->stop();

    const bool    enabled  = settings->linkMonitorEnabled()->rawValue().toBool();
    const quint16 port     = static_cast<quint16>(settings->telnetPort()->rawValue().toUInt());
    const QString username = settings->username()->rawValue().toString();
    const QString password = settings->password()->rawValue().toString();
    _pollIntervalMs        = settings->pollIntervalMs()->rawValue().toInt();

    _groundClient->configure(settings->groundRadioHost()->rawValue().toString(), port, username, password, _pollIntervalMs);
    _airClient->configure(settings->airRadioHost()->rawValue().toString(), port, username, password, _pollIntervalMs);

    if (enabled) {
        _groundClient->start();
        _airClient->start();
    }
    _refresh();
}

int MicrohardLinkMonitor::_staleThresholdMs() const
{
    return qMax(5000, 3 * _pollIntervalMs);
}

void MicrohardLinkMonitor::_refresh()
{
    const qint64 nowMs = QDateTime::currentMSecsSinceEpoch();
    const int staleMs = _staleThresholdMs();

    const bool linkConnected = _groundClient->loggedIn() || _airClient->loggedIn();
    const bool downlinkValid = _groundClient->loggedIn() && _downlinkLastMs > 0 && (nowMs - _downlinkLastMs) <= staleMs;
    const bool uplinkValid   = _airClient->loggedIn() && _uplinkLastMs > 0 && (nowMs - _uplinkLastMs) <= staleMs;

    if (linkConnected != _linkConnected || downlinkValid != _downlinkSnrValid || uplinkValid != _uplinkSnrValid) {
        _linkConnected = linkConnected;
        _downlinkSnrValid = downlinkValid;
        _uplinkSnrValid = uplinkValid;
        emit statusChanged();
    } else if (linkConnected) {
        // Values refresh continuously while connected; let QML re-read them.
        emit statusChanged();
    }
}
