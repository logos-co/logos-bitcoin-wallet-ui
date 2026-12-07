#include "bitcoin_wallet_ui_backend.h"

#include <QJsonDocument>
#include <QRegularExpression>
#include <QUrl>

#include "logos_sdk.h"
#include "qrcodegen.hpp"

namespace {
QJsonObject parse(const QString &s) { return QJsonDocument::fromJson(s.toUtf8()).object(); }
QString compact(const QJsonValue &v) {
    if (v.isArray()) return QString::fromUtf8(QJsonDocument(v.toArray()).toJson(QJsonDocument::Compact));
    if (v.isObject()) return QString::fromUtf8(QJsonDocument(v.toObject()).toJson(QJsonDocument::Compact));
    return {};
}
QString stripOk(const QString &reply) { QJsonObject o = parse(reply); o.remove("ok"); return compact(o); }
QString errorOf(const QJsonObject &o) { return o.value("error").toString(QStringLiteral("the wallet backend did not answer")); }

constexpr int kReadPollMs = 3000;
constexpr int kJobPollMs = 750;
constexpr int kSendPollMs = 700;
constexpr int kStaleReadMs = 15000;
constexpr int kSourcesPollMs = 15000;
constexpr int kHealthPollMs = 30000;
// While the wallet waits on the node in Logos (stopped, starting, syncing), so starting it in the
// Bitcoin Node app shows here within seconds, not after the next 30 s read.
constexpr int kNodeWaitPollMs = 5000;
// The wallet's own view of its sources fills in after it opens: read it every tick until then.
constexpr int kFreshHealthMs = 30000;
constexpr int kFeePollMs = 30000;
constexpr int kFeeRetryMs = 6000;
constexpr int kExposurePollMs = 30000;
constexpr int kHistoryMinGapMs = 10000;
constexpr int kUnsettledHistoryMs = 15000;
constexpr int kMaxAlerts = 10;
const QString kIntents = QStringLiteral("intents_module");
constexpr int kIntentCallMs = 10000;
// A waiting ask's result is read again this often, in case its settled event was lost.
constexpr int kAskPollMs = 15000;

bool liveSend(const QString &s) { return s == "preparing" || s == "awaiting_approval" || s == "committing"; }
bool readyState(const QString &s) { return s == "syncing" || s == "ready"; }
// The backend's OPEN_STATES: a wallet open, or being opened or closed, locks the source settings.
bool openState(const QString &s) {
    return s == "awaiting_open" || s == "opening" || readyState(s) || s == "closing";
}
bool due(const QElapsedTimer &t, int ms) { return !t.isValid() || t.elapsed() >= ms; }
// The node module answers a probe within 15 s; the backend waits 17.
constexpr int kProbeTimeoutMs = 25000;
}

quint64 BitcoinWalletUiBackend::begin(Read &r) {
    if (r.inFlight && r.age.isValid() && r.age.elapsed() < kStaleReadMs) {
        r.again = true;
        return 0;
    }
    r.inFlight = true;
    r.again = false;
    r.age.restart();
    return ++r.seq;
}

// True when the reply belongs to the read in flight; a reply for a read given up on is dropped.
bool BitcoinWalletUiBackend::finish(Read &r, quint64 seq) {
    if (seq != r.seq) return false;
    r.inFlight = false;
    return true;
}

void BitcoinWalletUiBackend::say(const QString &line) {
    const QString cur = lastError();
    if (cur.isEmpty()) { setLastError(line); return; }
    // A failure repeated by the poll is said once.
    if (cur.split(QLatin1Char('\n')).contains(line)) return;
    setLastError(cur + QLatin1Char('\n') + line);
}

bool BitcoinWalletUiBackend::ok(const QString &reply, const QString &context) {
    const QJsonObject o = parse(reply);
    if (o.value("ok").toBool()) return true;
    say(context.isEmpty() ? errorOf(o) : QStringLiteral("%1: %2").arg(context, errorOf(o)));
    return false;
}

QString BitcoinWalletUiBackend::walletState() const { return parse(statusJson()).value("state").toString(); }
bool BitcoinWalletUiBackend::walletReady() const { return readyState(walletState()); }
bool BitcoinWalletUiBackend::settingsLocked() const { return openState(walletState()) || hasJob("open"); }

qint64 BitcoinWalletUiBackend::walletTip() const {
    const QJsonValue t = parse(statusJson()).value("walletTip");
    return t.isDouble() ? t.toInteger() : -1;
}

bool BitcoinWalletUiBackend::hasJob(const QString &kind) const {
    for (const Job &j : m_jobs)
        if (j.kind == kind) return true;
    return false;
}

void BitcoinWalletUiBackend::clearAndRefresh() {
    setLastError({});
    refresh();
}

void BitcoinWalletUiBackend::onContextReady() {
    QObject::connect(&m_readPoll, &QTimer::timeout, [this] { poll(); });
    QObject::connect(&m_jobPoll, &QTimer::timeout, [this] { pollJobs(); });
    QObject::connect(&m_sendPoll, &QTimer::timeout, [this] { pollSend(); });
    // Subscribe, then reconcile. An event callback runs on the IPC read stack, so it only queues.
    auto &b = modules().bitcoin_wallet_backend;
    b.onWallet_state_changed([this](QString) { QTimer::singleShot(0, this, [this] { loadStatus(); }); });
    b.onSync_progress([this](QString) { QTimer::singleShot(0, this, [this] { loadStatus(); }); });
    b.onBalance_changed([this](QString payload) {
        QTimer::singleShot(0, this, [this, payload] {
            applyBalances(payload, m_epoch);
            readHistory(true);
        });
    });
    b.onJob_finished([this](QString id, QString) {
        QTimer::singleShot(0, this, [this, id] {
            for (const Job &j : m_jobs)
                if (j.id == id) { pollJobs(); return; }
        });
    });
    b.onSend_status_changed([this](QString id, QString state) {
        QTimer::singleShot(0, this, [this, id, state] {
            if (id == sendRequestId()) { pollSend(); return; }
            // A send asked for elsewhere, or before a reload, shows here unless one is on screen.
            const QString cur = parse(sendStatusJson()).value("state").toString();
            if ((sendRequestId().isEmpty() || !liveSend(cur)) && cur != "unknown"
                && (state == "preparing" || state == "awaiting_approval"))
                adoptSend(id);
        });
    });
    b.onSource_alert([this](QString payload) {
        QTimer::singleShot(0, this, [this, payload] {
            addAlert(payload);
            loadSources();
            loadHealth();
        });
    });
    modules().signer_manager_module.onAccounts_changed([this](int) {
        QTimer::singleShot(0, this, [this] { loadAccounts(); });
    });
    // A wallet unlocked or locked in the Signer app: its accounts, and the wallets listed, change.
    modules().signer_manager_module.onWallets_changed([this](QString) {
        QTimer::singleShot(0, this, [this] { loadAccounts(); loadRegistry(); });
    });
    modules().signer_manager_module.onWallets_locked([this](int) {
        QTimer::singleShot(0, this, [this] { loadAccounts(); loadRegistry(); loadStatus(); });
    });
    auto intents = modules().bind_intents(kIntents);
    intents.onSettled([this](QString handle) {
        QTimer::singleShot(0, this, [this, handle] {
            const int kind = m_asks.kindOf(handle.toStdString());
            if (kind >= 0) fetchAsk(kind);
        });
    });
    // intents_module started over (armed again), or went away for good: what it held is gone, and
    // would never settle.
    intents.onSubscriptionStatus([this](logos::SubStatus status, std::uint64_t generation) {
        if (!((status == logos::SubStatus::Armed && generation > 1) || status == logos::SubStatus::Abandoned)) return;
        QTimer::singleShot(0, this, [this] {
            for (int kind : m_asks.restarted()) askChanged(kind);
        });
    });
    QObject::connect(&m_askPoll, &QTimer::timeout, [this] {
        for (int k = 0; k < AskKinds; ++k) fetchAsk(k);
    });
    QObject::connect(this, &BitcoinWalletUiSimpleSource::statusJsonChanged, this, [this] { endLapsedAsks(); });
    QObject::connect(this, &BitcoinWalletUiSimpleSource::sendStatusJsonChanged, this, [this] { endLapsedAsks(); });
    m_readPoll.start(kReadPollMs);
    refresh();
    recoverSend();
}

// Does not clear lastError: it runs right after a failed job, and from events.
void BitcoinWalletUiBackend::refresh() {
    loadAccounts();
    loadRegistry();
    loadStatus();
    loadSources();
    loadHealth();
    if (walletReady()) {
        loadBalances();
        readHistory(true);
        loadFeeRates();
        loadExposure();
    }
}

void BitcoinWalletUiBackend::poll() {
    if (due(m_accountsAge, 15000)) loadAccounts();
    loadStatus();
    if (walletReady()) {
        loadBalances();
        if (due(m_feeAge, feeRatesJson().isEmpty() ? kFeeRetryMs : kFeePollMs)) loadFeeRates();
        if (due(m_exposureAge, kExposurePollMs)) loadExposure();
        // A list the busy core did not answer at open is asked for again.
        if (addressesJson().isEmpty()) loadAddresses();
        syncHistory();
    }
    // Until the backend has filled the network's defaults, the list is read again on every tick.
    const bool configured = parse(sourcesJson()).value("configured").toBool(true);
    if (due(m_sourcesAge, configured ? kSourcesPollMs : kReadPollMs)) loadSources();
    const bool fresh = walletReady() && m_readySince.isValid() && m_readySince.elapsed() < kFreshHealthMs;
    // While the built-in Tor joins, its progress is read every tick.
    const QJsonValue tor = parse(healthJson()).value("tor");
    const bool torJoining = tor.isObject() && tor.toObject().value("state").toString() != "ready";
    const QJsonValue node = parse(healthJson()).value("localNode");
    bool nodeWaiting = false;
    if (node.isObject()) {
        const QJsonObject n = node.toObject();
        const QJsonObject st = n.value("status").toObject();
        const QString state = st.value("state").toString();
        const bool behind = st.value("initialSync").toBool()
                            || st.value("blocks").toDouble(-1) < st.value("headers").toDouble(-1);
        nodeWaiting = !n.value("available").toBool() || state != QLatin1String("running") || behind;
    }
    if (due(m_healthAge, fresh || torJoining ? kReadPollMs : nodeWaiting ? kNodeWaitPollMs : kHealthPollMs)) loadHealth();
    // A switch queued behind a close, or an open waiting for it, is read every tick until it applies.
    if (!parse(networksJson()).value("pending").toString().isEmpty() || !m_openQueued.isEmpty()) loadRegistry();
    // A rebroadcast, or the history after a restart, can still turn an unknown outcome into sent.
    const QJsonObject send = parse(sendStatusJson());
    if (!m_sendPoll.isActive() && send.value("state").toString() == "unknown" && !send.value("abandoned").toBool()) pollSend();
}

// ---- status ----------------------------------------------------------------------------------

void BitcoinWalletUiBackend::loadStatus() {
    const quint64 seq = begin(m_statusRead);
    if (!seq) return;
    modules().bitcoin_wallet_backend.wallet_statusAsync([this, seq](QString r) {
        QTimer::singleShot(0, this, [this, seq, r] {
            if (!finish(m_statusRead, seq)) return;
            applyStatus(r);
            if (m_statusRead.again) loadStatus();
        });
    });
}

void BitcoinWalletUiBackend::applyStatus(const QString &reply) {
    const QJsonObject before = parse(statusJson());
    QJsonObject o = parse(reply);
    if (!o.value("ok").toBool()) {
        // Not answering is said where the status shows; the last answer stays, marked.
        QJsonObject kept = before.isEmpty() ? QJsonObject{{"state", "unavailable"}} : before;
        kept.insert("unavailable", true);
        kept.insert("error", errorOf(o));
        setStatusJson(compact(kept));
        return;
    }
    o.remove("ok");
    setStatusJson(compact(o));
    const QString was = before.value("state").toString(), now = o.value("state").toString();
    if (readyState(was) && !readyState(now)) {
        ++m_epoch;
        clearWalletReads();
    } else if (!readyState(was) && readyState(now)) {
        ++m_epoch;
        walletBecameReady();
    }
    const auto network = [](const QJsonObject &s) {
        const QString n = s.value("network").toString();
        return openState(s.value("state").toString()) && !n.isEmpty() ? n : s.value("activeNetwork").toString();
    };
    // The lock and the network the sources describe follow the wallet.
    if (openState(was) != openState(now) || network(before) != network(o)) {
        loadSources();
        loadHealth();
        loadRegistry();
    }
}

void BitcoinWalletUiBackend::walletBecameReady() {
    m_readySince.restart();
    loadHealth();
    loadBalances();
    readHistory(false);
    loadFeeRates();
    loadExposure();
    // Receive starts on the first unused address: an open reveals none.
    showCurrentAddress();
    loadAddresses();
}

// Nothing of a closed wallet may stay on screen for the next one.
void BitcoinWalletUiBackend::clearWalletReads() {
    setBalancesJson({});
    setHistoryJson({});
    setHistoryPage(0);
    m_historyTip = -1;
    m_historyUnsettled = false;
    m_historyAge.invalidate();
    m_receiveGap = {};
    setReceive({}, -1, {});
    setAddressesJson({});
    setFeeRatesJson({});
    m_feeAge.invalidate();
    setExposureJson({});
    m_exposureAge.invalidate();
    setAlertsJson(QStringLiteral("[]"));
    setBirthdayJson({});
    setGapLimitJson({});
    m_readySince.invalidate();
}

// signer_manager owns the roster; the wallet's disk registry is only historical metadata.
void BitcoinWalletUiBackend::loadAccounts() {
    const quint64 seq = begin(m_accountsRead);
    if (!seq) return;
    m_accountsAge.restart();
    // Which wallets are locked, by their public names only.
    modules().signer_manager_module.walletsAsync([this](QString r) {
        QTimer::singleShot(0, this, [this, r] {
            const auto o = parse(r);
            if (!o.value("ok").toBool() || !o.value("wallets").isArray()) return;
            QJsonArray rows;
            for (const auto &v : o.value("wallets").toArray()) {
                const auto w = v.toObject();
                QJsonObject row;
                for (const auto *key : {"seed", "name", "locked", "kinds"})
                    if (w.contains(QLatin1String(key))) row.insert(QLatin1String(key), w.value(QLatin1String(key)));
                rows.append(row);
            }
            setSignerWalletsJson(compact(rows));
        });
    });
    // The picker's rows. A failed read keeps the previous ones, and an older manager has none.
    modules().signer_manager_module.rosterAsync([this](QString r) {
        QTimer::singleShot(0, this, [this, r] {
            const auto o = parse(r);
            if (!o.value("ok").toBool() || !o.value("accounts").isArray()) return;
            QJsonArray rows;
            for (const auto &v : o.value("accounts").toArray()) {
                const auto family = v.toObject().value("family").toString();
                if (family == QLatin1String("bitcoin") || family == QLatin1String("bitcoin_taproot")) rows.append(v);
            }
            setAccountRosterJson(compact(rows));
        });
    });
    modules().signer_manager_module.accountsAsync([this, seq](QString r) {
        QTimer::singleShot(0, this, [this, seq, r] {
            if (!finish(m_accountsRead, seq)) return;
            const auto o = parse(r);
            if (!o.value("ok").toBool() || !o.value("accounts").isArray()) {
                setAccountsError(QStringLiteral("Accounts could not be loaded from signer manager. Refresh to try again."));
            } else {
                QJsonArray accounts;
                for (const auto &v : o.value("accounts").toArray()) {
                    const auto a = v.toObject();
                    const auto family = a.value("family").toString();
                    if (family != QLatin1String("bitcoin") && family != QLatin1String("bitcoin_taproot")) continue;
                    QJsonObject row;
                    // `origin` names the device kind and the seed wallet; the view shows that, never a module.
                    for (const auto *key : {"id", "family", "chain", "label", "signer", "available", "origin"})
                        if (a.contains(QLatin1String(key))) row.insert(QLatin1String(key), a.value(QLatin1String(key)));
                    if (!row.value("id").toString().isEmpty()) accounts.append(row);
                }
                setAccountsError({});
                setAccountsJson(compact(accounts));
            }
            if (m_accountsRead.again) loadAccounts();
        });
    });
}

void BitcoinWalletUiBackend::selectAccount(QString accountId, QString birthday) {
    if (!accountsError().isEmpty()) { say(accountsError()); return; }
    if (busy() || hasJob("open") || hasJob("close") || hasJob("cancel")) {
        say(QStringLiteral("Wait for the wallet to finish opening or closing.")); return;
    }
    const auto networks = parse(networksJson());
    const QString network = networks.value("active").toString();
    if (network.isEmpty() || !networks.value("pending").toString().isEmpty()) {
        say(QStringLiteral("Wait for the network switch to finish.")); return;
    }
    QJsonObject selected;
    for (const auto &v : QJsonDocument::fromJson(accountsJson().toUtf8()).array()) {
        const auto a = v.toObject();
        if (a.value("id").toString() == accountId) { selected = a; break; }
    }
    const QString chain = network == QLatin1String("mainnet") ? QStringLiteral("main") : QStringLiteral("test");
    // A device signs on its own screen, so its wallet opens while it is unplugged; only sending needs it.
    const QString signer = selected.value("signer").toString();
    const bool device = !signer.isEmpty() && signer != QLatin1String("keystore_module");
    if (selected.isEmpty() || (!selected.value("available").toBool() && !device) || selected.value("chain").toString() != chain) {
        say(QStringLiteral("That account is unavailable on this network. Refresh or manage it in Keystore.")); return;
    }
    QJsonObject params{{"group", accountId}, {"network", network}, {"label", selected.value("label").toString()}};
    // A first open's answer: a YYYY-MM-DD day, or none.
    if (!birthday.trimmed().isEmpty()) params["birthday"] = birthday.trimmed();
    openWallet(compact(params));
}

void BitcoinWalletUiBackend::loadRegistry() {
    auto &b = modules().bitcoin_wallet_backend;
    b.list_networksAsync([this](QString r) {
        QTimer::singleShot(0, this, [this, r] {
            if (!parse(r).value("ok").toBool()) return;
            const QString before = parse(networksJson()).value("active").toString();
            setNetworksJson(stripOk(r));
            // A queued switch that applied changes the network the sources and the peer list describe.
            if (parse(networksJson()).value("active").toString() != before) { loadSources(); loadHealth(); }
            retryQueuedOpen();
        });
    });
    const quint64 seq = begin(m_walletsRead);
    if (!seq) return;
    b.list_walletsAsync([this, seq](QString r) {
        QTimer::singleShot(0, this, [this, seq, r] {
            if (!finish(m_walletsRead, seq)) return;
            const QJsonObject o = parse(r);
            if (o.value("ok").toBool()) setWalletsJson(compact(o.value("wallets").toArray()));
            if (m_walletsRead.again) loadRegistry();
        });
    });
}

// ---- balances, history, fees -------------------------------------------------------------------

void BitcoinWalletUiBackend::loadBalances() {
    const quint64 seq = begin(m_balanceRead);
    if (!seq) return;
    const quint64 epoch = m_epoch;
    modules().bitcoin_wallet_backend.balancesAsync([this, seq, epoch](QString r) {
        QTimer::singleShot(0, this, [this, seq, epoch, r] {
            if (finish(m_balanceRead, seq)) applyBalances(r, epoch);
        });
    });
}

// A busy read is "not read", never zero: the last read stays on screen.
void BitcoinWalletUiBackend::applyBalances(const QString &reply, quint64 epoch) {
    if (epoch != m_epoch || !walletReady()) return;
    const QJsonObject o = parse(reply);
    if (!o.value("ok").toBool() || o.value("busy").toBool()) return;
    const QString was = balancesJson();
    setBalancesJson(stripOk(reply));
    // A payment marks its receive address used.
    if (!was.isEmpty() && was != balancesJson()) loadAddresses();
}

void BitcoinWalletUiBackend::refreshHistory() { readHistory(false); }

void BitcoinWalletUiBackend::showHistoryPage(int page) {
    setHistoryPage(page < 0 ? 0 : page);
    setHistoryJson({});
    readHistory(false);
}

// `quiet` is a re-read nobody asked for: it stays off the error line.
void BitcoinWalletUiBackend::readHistory(bool quiet) {
    if (!walletReady()) return;
    const quint64 seq = begin(m_historyRead);
    if (!seq) return;
    const quint64 epoch = m_epoch;
    const int page = historyPage();
    const qint64 tip = walletTip();
    modules().bitcoin_wallet_backend.historyAsync(page, [this, seq, epoch, page, tip, quiet](QString r) {
        QTimer::singleShot(0, this, [this, seq, epoch, page, tip, quiet, r] {
            if (!finish(m_historyRead, seq)) return;
            const bool again = m_historyRead.again;
            if (epoch == m_epoch && page == historyPage()) {
                QJsonObject o = parse(r);
                if (!o.value("ok").toBool()) {
                    if (!quiet) say(QStringLiteral("history: ") + errorOf(o));
                } else if (!o.value("busy").toBool()) {
                    o.remove("ok");
                    setHistoryJson(compact(o));
                    m_historyUnsettled = false;
                    for (const QJsonValue &row : o.value("rows").toArray()) {
                        const QString s = row.toObject().value("state").toString();
                        // An unchecked row confirms once an earlier birthday's rescan checks it.
                        if (s == "pending" || s == "waiting" || s == "sent" || s == "unchecked") { m_historyUnsettled = true; break; }
                    }
                    m_historyAge.restart();
                    m_historyTip = tip;
                }
            }
            if (again) readHistory(true);
        });
    });
}

// Re-read on a new wallet tip (at most every 10 s), and every 15 s while a row is unsettled:
// a payment can confirm, or a send be replaced, without the user doing anything.
void BitcoinWalletUiBackend::syncHistory() {
    const qint64 age = m_historyAge.isValid() ? m_historyAge.elapsed() : -1;
    const qint64 tip = walletTip();
    const bool tipDue = tip >= 0 && tip != m_historyTip && (age < 0 || age >= kHistoryMinGapMs);
    const bool unsettledDue = m_historyUnsettled && age >= kUnsettledHistoryMs;
    if (age < 0 || tipDue || unsettledDue) readHistory(true);
}

void BitcoinWalletUiBackend::loadFeeRates() {
    const quint64 seq = begin(m_feeRead);
    if (!seq) return;
    m_feeAge.restart();
    const quint64 epoch = m_epoch;
    modules().bitcoin_wallet_backend.fee_ratesAsync([this, seq, epoch](QString r) {
        QTimer::singleShot(0, this, [this, seq, epoch, r] {
            if (!finish(m_feeRead, seq) || epoch != m_epoch) return;
            // No estimate yet answers an error: the Send form then offers a rate of its own.
            if (parse(r).value("ok").toBool()) setFeeRatesJson(stripOk(r));
        });
    });
}

// ---- sources -----------------------------------------------------------------------------------

void BitcoinWalletUiBackend::refreshSources() {
    loadSources();
    loadHealth();
    if (walletReady()) loadExposure();
}

void BitcoinWalletUiBackend::loadSources() {
    const quint64 seq = begin(m_sourcesRead);
    if (!seq) return;
    m_sourcesAge.restart();
    modules().bitcoin_wallet_backend.sourcesAsync([this, seq](QString r) {
        QTimer::singleShot(0, this, [this, seq, r] {
            if (!finish(m_sourcesRead, seq)) return;
            if (parse(r).value("ok").toBool()) setSourcesJson(stripOk(r));
            loadPeerList();
            if (m_sourcesRead.again) loadSources();
        });
    });
}

// The network the sources pane describes: the open wallet's, else the active one.
QString BitcoinWalletUiBackend::sourcesNetwork() const {
    const QString n = parse(sourcesJson()).value("network").toString();
    return n.isEmpty() ? parse(networksJson()).value("active").toString() : n;
}

void BitcoinWalletUiBackend::loadPeerList() {
    const QString network = sourcesNetwork();
    QJsonObject params;
    if (!network.isEmpty()) params.insert("network", network);
    modules().bitcoin_wallet_backend.peer_listAsync(compact(params), [this, network](QString r) {
        QTimer::singleShot(0, this, [this, network, r] {
            if (network != sourcesNetwork()) return;
            if (parse(r).value("ok").toBool()) setPeerListJson(stripOk(r));
        });
    });
}

// Quiet: the health reply describes its own failures.
void BitcoinWalletUiBackend::loadHealth() {
    const quint64 seq = begin(m_healthRead);
    if (!seq) return;
    m_healthAge.restart();
    modules().bitcoin_wallet_backend.source_healthAsync([this, seq](QString r) {
        QTimer::singleShot(0, this, [this, seq, r] {
            if (!finish(m_healthRead, seq)) return;
            if (parse(r).value("ok").toBool()) setHealthJson(stripOk(r));
            if (m_healthRead.again) loadHealth();
        });
    });
}

void BitcoinWalletUiBackend::loadExposure() {
    const quint64 seq = begin(m_exposureRead);
    if (!seq) return;
    m_exposureAge.restart();
    const quint64 epoch = m_epoch;
    modules().bitcoin_wallet_backend.exposureAsync([this, seq, epoch](QString r) {
        QTimer::singleShot(0, this, [this, seq, epoch, r] {
            if (!finish(m_exposureRead, seq) || epoch != m_epoch) return;
            if (parse(r).value("ok").toBool()) setExposureJson(stripOk(r));
        });
    });
}

void BitcoinWalletUiBackend::addAlert(const QString &payload) {
    const QJsonObject a = parse(payload);
    if (a.isEmpty()) return;
    QJsonArray list = QJsonDocument::fromJson(alertsJson().toUtf8()).array();
    list.prepend(a);
    while (list.size() > kMaxAlerts) list.removeLast();
    setAlertsJson(compact(list));
}

void BitcoinWalletUiBackend::dismissAlerts() { setAlertsJson(QStringLiteral("[]")); }

namespace {
const QString kLocked = QStringLiteral("Close the wallet to change these settings.");
}

// Applies a reply that answers as get_sources, and returns its refusal, if any.
QString BitcoinWalletUiBackend::settingsReply(const QString &reply) {
    const QJsonObject o = parse(reply);
    loadHealth();
    if (!o.value("ok").toBool()) {
        loadSources();
        return errorOf(o);
    }
    if (o.contains("sources")) setSourcesJson(stripOk(reply));
    else loadSources();
    return {};
}

QString BitcoinWalletUiBackend::setSource(QString sourceId, QString changesJson) {
    if (settingsLocked()) return kLocked;
    return settingsReply(modules().bitcoin_wallet_backend.set_source(sourceId, changesJson));
}

QString BitcoinWalletUiBackend::setProxy(QString proxy) {
    if (settingsLocked()) return kLocked;
    return settingsReply(modules().bitcoin_wallet_backend.set_proxy(proxy.trimmed()));
}

QString BitcoinWalletUiBackend::setTorUse(QString mode) {
    if (settingsLocked()) return kLocked;
    const QString reply = modules().bitcoin_wallet_backend.set_tor_use(mode.trimmed());
    adoptTorUse(parse(reply));
    return settingsReply(reply);
}

// The choice shows at once: the reads that carry it follow.
void BitcoinWalletUiBackend::adoptTorUse(const QJsonObject &reply) {
    if (!reply.value("ok").toBool() || !reply.value("torUse").isString()) return;
    const auto patch = [&reply](const QString &json) {
        QJsonObject o = parse(json);
        o.insert("torUse", reply.value("torUse"));
        o.insert("torUseChosen", reply.value("torUseChosen").toBool(true));
        return compact(o);
    };
    if (!sourcesJson().isEmpty()) setSourcesJson(patch(sourcesJson()));
    if (!healthJson().isEmpty()) setHealthJson(patch(healthJson()));
}

QString BitcoinWalletUiBackend::setLocalSends(QString via) {
    if (settingsLocked()) return kLocked;
    const QString reply = modules().bitcoin_wallet_backend.set_local_sends(via.trimmed());
    adoptSends(parse(reply));
    return settingsReply(reply);
}

// The pick shows at once, as adoptTorUse does.
void BitcoinWalletUiBackend::adoptSends(const QJsonObject &reply) {
    if (!reply.value("ok").toBool() || !reply.value("localSends").isString()) return;
    QJsonObject sends;
    for (const char *k : {"localSends", "localSendsChosen", "localSendsRecommended", "sendServers"})
        sends.insert(QLatin1String(k), reply.value(QLatin1String(k)));
    const auto patch = [&sends](const QString &json) {
        QJsonObject o = parse(json);
        o.insert("sends", sends);
        return compact(o);
    };
    if (!sourcesJson().isEmpty()) setSourcesJson(patch(sourcesJson()));
    if (!healthJson().isEmpty()) setHealthJson(patch(healthJson()));
}

// Answers as peer_list; refused while a wallet is open, like every source setting.
QString BitcoinWalletUiBackend::setOwnPeers(QString peersJson) {
    if (settingsLocked()) return kLocked;
    const QJsonArray peers = QJsonDocument::fromJson(peersJson.toUtf8()).array();
    QJsonObject params{{"peers", peers}};
    if (const QString n = sourcesNetwork(); !n.isEmpty()) params.insert("network", n);
    const QJsonObject o = parse(modules().bitcoin_wallet_backend.set_own_peers(compact(params)));
    loadHealth();
    if (!o.value("ok").toBool()) return errorOf(o);
    QJsonObject list = o;
    list.remove("ok");
    setPeerListJson(compact(list));
    loadSources();
    return {};
}

QString BitcoinWalletUiBackend::clearSuspect(QString sourceId) {
    const QJsonObject o = parse(modules().bitcoin_wallet_backend.clear_suspect(sourceId));
    loadSources();
    loadHealth();
    if (o.value("ok").toBool()) return {};
    for (const char *part : {"node", "wallet"}) {
        const QString e = o.value(QLatin1String(part)).toObject().value("error").toString();
        if (!e.isEmpty()) return e;
    }
    return errorOf(o);
}

// The list as set_sources takes it, `edit` applied; the node module validates the result.
QString BitcoinWalletUiBackend::editSources(const std::function<QString(QJsonArray &)> &edit) {
    if (settingsLocked()) return kLocked;
    const QJsonObject current = parse(modules().bitcoin_wallet_backend.sources());
    if (!current.value("ok").toBool()) return errorOf(current);
    QJsonArray list;
    for (const QJsonValue &v : current.value("sources").toArray()) {
        const QJsonObject s = v.toObject();
        QJsonObject in;
        for (const char *key : {"id", "kind", "url", "operator", "label", "use", "history", "tor"})
            in.insert(QLatin1String(key), s.value(QLatin1String(key)));
        list.append(in);
    }
    if (const QString refused = edit(list); !refused.isEmpty()) return refused;
    return settingsReply(modules().bitcoin_wallet_backend.set_sources(compact(list)));
}

QString BitcoinWalletUiBackend::useDirectSource(QString sourceId) {
    // One validated write: do not leave Kyoto off with no replacement if a later edit fails.
    return editSources([&sourceId](QJsonArray &list) -> QString {
        bool found = false;
        for (const QJsonValue &v : list) {
            const QJsonObject s = v.toObject();
            if (s.value("id").toString() != sourceId) continue;
            const QUrl url(s.value("url").toString());
            found = s.value("kind").toString() == QLatin1String("electrum")
                    && url.scheme() == QLatin1String("ssl")
                    && !url.host().endsWith(QLatin1String(".onion"), Qt::CaseInsensitive);
        }
        if (!found) return QStringLiteral("Choose an Electrum server with a regular TLS address (ssl://host:port).");
        for (qsizetype i = 0; i < list.size(); ++i) {
            QJsonObject s = list.at(i).toObject();
            const bool selected = s.value("id").toString() == sourceId;
            s.insert(QStringLiteral("use"), selected);
            if (selected) {
                s.insert(QStringLiteral("tor"), false);
                s.insert(QStringLiteral("history"), true);
            }
            list.replace(i, s);
        }
        return {};
    });
}

QString BitcoinWalletUiBackend::addSource(QString address, QString kind, QString name) {
    return addServer(address, kind, name, {});
}

QString BitcoinWalletUiBackend::addRpcSource(QString address, QString rpcUser, QString rpcPass, QString name, bool tor) {
    if (rpcUser.isEmpty() && !rpcPass.isEmpty()) return QStringLiteral("Enter the RPC username as well as the password.");
    const QJsonObject credentials = rpcUser.isEmpty() ? QJsonObject{} : QJsonObject{{"username", rpcUser}, {"password", rpcPass}};
    return addServer(address, QStringLiteral("rpc"), name, credentials, tor);
}

QString BitcoinWalletUiBackend::addServer(QString address, QString kind, QString name, const QJsonObject &credentials, bool tor) {
    address = address.trimmed();
    name = name.trimmed();
    kind = kind.trimmed().toLower();
    if (kind != QLatin1String("electrum") && kind != QLatin1String("rpc"))
        return QStringLiteral("Choose an Electrum server or your node's address.");
    // The host only names the entry: the node module parses and normalizes the address itself.
    const QString host = QUrl(address.contains(QLatin1String("://")) ? address : QStringLiteral("tcp://") + address).host();
    if (host.isEmpty()) return QStringLiteral("Enter a server address, such as 192.168.1.20:50001 or electrs.lan.");
    if (name.size() > 128) return QStringLiteral("A name is at most 128 characters.");
    QString added;
    const QString refused = editSources([&](QJsonArray &list) {
        QString base = host;
        base.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9._-]")), QStringLiteral("-"));
        base.truncate(56);
        const auto taken = [&](const QString &id) {
            for (const QJsonValue &v : list)
                if (v.toObject().value("id").toString() == id) return true;
            return false;
        };
        QString id = base;
        for (int n = 2; taken(id); ++n) id = base + QLatin1Char('-') + QString::number(n);
        // Your node at an address is added as the node in use, with its own Tor switch; the other
        // node goes off in the same write. A server joins with Tor on.
        const bool rpc = kind == QLatin1String("rpc");
        if (rpc) {
            for (qsizetype i = 0; i < list.size(); ++i) {
                QJsonObject other = list.at(i).toObject();
                const QString k = other.value("kind").toString();
                if (k != QLatin1String("local") && k != QLatin1String("rpc")) continue;
                other.insert(QStringLiteral("use"), false);
                list.replace(i, other);
            }
        }
        QJsonObject s{{"id", id}, {"kind", kind}, {"url", address}, {"use", true}, {"history", false}, {"tor", !rpc || tor}};
        if (!credentials.isEmpty()) s.insert("credentials", credentials);
        if (!name.isEmpty()) s.insert("label", name);
        list.append(s);
        added = id;
        return QString();
    });
    // What the server presents, a TLS certificate above all, is shown before anything trusts it.
    if (refused.isEmpty() && !added.isEmpty()) probeSource(added);
    return refused;
}

QString BitcoinWalletUiBackend::removeSource(QString sourceId) {
    return editSources([&](QJsonArray &list) {
        for (qsizetype i = 0; i < list.size(); ++i) {
            if (list[i].toObject().value("id").toString() != sourceId) continue;
            list.removeAt(i);
            return QString();
        }
        return QStringLiteral("%1 is not in the list.").arg(sourceId);
    });
}

// A newer probe replaces the one on screen; the health read after it carries the certificate too.
void BitcoinWalletUiBackend::probeSource(QString sourceId) {
    sourceId = sourceId.trimmed();
    if (sourceId.isEmpty()) return;
    setProbeJson(compact(QJsonObject{{"sourceId", sourceId}, {"state", "probing"}}));
    modules().bitcoin_wallet_backend.probeAsync(compact(QJsonObject{{"source", sourceId}}), [this, sourceId](QString r) {
        QTimer::singleShot(0, this, [this, sourceId, r] {
            if (parse(probeJson()).value("sourceId").toString() != sourceId) return;
            const QJsonObject o = parse(r);
            if (!o.value("ok").toBool()) {
                setProbeJson(compact(QJsonObject{{"sourceId", sourceId}, {"state", "failed"}, {"error", errorOf(o)}}));
                return;
            }
            QJsonObject done{{"sourceId", sourceId}, {"state", "done"}};
            for (const QJsonValue &v : o.value("sources").toArray()) {
                const QJsonObject row = v.toObject();
                if (row.value("id").toString() != sourceId) continue;
                done.insert("row", row);
                if (row.value("certificate").isObject()) done.insert("certificate", row.value("certificate"));
            }
            setProbeJson(compact(done));
            loadHealth();
        });
    }, Timeout(kProbeTimeoutMs));
}

// Returned for display only: not a PROP, so no other replica receives it.
QString BitcoinWalletUiBackend::descriptors() { return modules().bitcoin_wallet_backend.descriptors(); }

// ---- receiving ---------------------------------------------------------------------------------

void BitcoinWalletUiBackend::newAddress() {
    if (!walletReady()) return;
    const QString r = modules().bitcoin_wallet_backend.receive_address();
    if (!ok(r, QStringLiteral("receive address"))) return;
    const QJsonObject o = parse(r);
    // At the gap limit the core hands back the first unused address instead, and the view says so.
    m_receiveGap = o.value("fresh").toBool(true) ? QJsonObject{}
                                                 : QJsonObject{{"unused", o.value("unused")}, {"gapLimit", o.value("gapLimit")}};
    setReceive(o.value("address").toString(), o.value("index").toInteger(-1), m_receiveAmount);
    loadAddresses();
}

void BitcoinWalletUiBackend::showCurrentAddress() {
    if (!walletReady()) return;
    const QString r = modules().bitcoin_wallet_backend.current_address();
    if (!ok(r, QStringLiteral("receive address"))) return;
    const QJsonObject o = parse(r);
    m_receiveGap = {};
    setReceive(o.value("address").toString(), o.value("index").toInteger(-1), m_receiveAmount);
}

void BitcoinWalletUiBackend::refreshAddresses() { loadAddresses(); }

// The receive addresses by index; a busy core's answer keeps the last list on screen.
void BitcoinWalletUiBackend::loadAddresses() {
    if (!walletReady()) return;
    const quint64 seq = begin(m_addressesRead);
    if (!seq) return;
    const quint64 epoch = m_epoch;
    modules().bitcoin_wallet_backend.receive_addressesAsync([this, seq, epoch](QString r) {
        QTimer::singleShot(0, this, [this, seq, epoch, r] {
            if (!finish(m_addressesRead, seq)) return;
            const QJsonObject o = parse(r);
            if (epoch == m_epoch && walletReady() && o.value("ok").toBool() && !o.value("busy").toBool())
                setAddressesJson(stripOk(r));
            if (m_addressesRead.again) loadAddresses();
        });
    });
}

// The row shows its new label at once; the read after confirms it.
QString BitcoinWalletUiBackend::setAddressLabel(int index, QString label) {
    if (!walletReady()) return QStringLiteral("no wallet is open");
    const QJsonObject params{{"index", index}, {"label", label}};
    const QJsonObject o = parse(modules().bitcoin_wallet_backend.set_address_label(compact(params)));
    if (!o.value("ok").toBool()) return errorOf(o);
    QJsonObject list = parse(addressesJson());
    QJsonArray rows = list.value("addresses").toArray();
    for (qsizetype i = 0; i < rows.size(); ++i) {
        QJsonObject row = rows.at(i).toObject();
        if (row.value("index").toInteger() != index) continue;
        row.insert("label", o.value("label"));
        rows.replace(i, row);
    }
    if (!list.isEmpty()) {
        list.insert("addresses", rows);
        setAddressesJson(compact(list));
    }
    loadAddresses();
    return {};
}

// Only an unused address is shown again: a paid one would link the payments.
void BitcoinWalletUiBackend::showAddress(int index) {
    if (!walletReady()) return;
    for (const QJsonValue &v : parse(addressesJson()).value("addresses").toArray()) {
        const QJsonObject row = v.toObject();
        if (row.value("index").toInteger() != index || row.value("used").toBool()) continue;
        m_receiveGap = {};
        setReceive(row.value("address").toString(), index, m_receiveAmount);
        return;
    }
}

void BitcoinWalletUiBackend::setReceiveAmount(QString amountBtc) {
    amountBtc = amountBtc.trimmed();
    static const QRegularExpression amount(QStringLiteral("^(?:\\d{1,8}(?:\\.\\d{0,8})?|\\.\\d{1,8})$"));
    if (!amount.match(amountBtc).hasMatch() || amountBtc.toDouble() <= 0) amountBtc.clear();
    setReceive(m_receiveAddress, m_receiveIndex, amountBtc);
}

void BitcoinWalletUiBackend::setReceive(const QString &address, qint64 index, const QString &amount) {
    m_receiveAddress = address;
    m_receiveIndex = index;
    m_receiveAmount = amount;
    if (address.isEmpty()) {
        setReceiveJson({});
        setReceiveQrJson({});
        return;
    }
    const QString uri = amount.isEmpty() ? QStringLiteral("bitcoin:") + address
                                         : QStringLiteral("bitcoin:%1?amount=%2").arg(address, amount);
    // BIP21 in capitals when it can be: a bech32 address then fits the QR's compact alphanumeric mode.
    static const QRegularExpression bech32(QStringLiteral("^(bc|tb|bcrt)1"), QRegularExpression::CaseInsensitiveOption);
    const QString qrText = amount.isEmpty() && bech32.match(address).hasMatch() ? uri.toUpper() : uri;
    QJsonObject o{{"address", address}, {"index", index}, {"uri", uri}, {"amount", amount}};
    if (!m_receiveGap.isEmpty()) o.insert("gap", m_receiveGap);
    setReceiveJson(compact(o));
    setReceiveQrJson(qrModulesJson(qrText));
}

// A module matrix, not an image: the ui_qml sandbox blocks data: URIs. nayuki's qrcodegen (MIT).
QString BitcoinWalletUiBackend::qrModulesJson(const QString &text) const {
    using qrcodegen::QrCode;
    const QrCode qr = QrCode::encodeText(text.toUtf8().constData(), QrCode::Ecc::MEDIUM);
    const int n = qr.getSize();
    QString bits;
    bits.reserve(n * n);
    for (int y = 0; y < n; ++y)
        for (int x = 0; x < n; ++x) bits += qr.getModule(x, y) ? QLatin1Char('1') : QLatin1Char('0');
    return compact(QJsonObject{{"size", n}, {"bits", bits}});
}

// { ok, valid, address, type, dustSat, amountSat?, reason? } on the wallet's network.
QString BitcoinWalletUiBackend::addressValid(QString text) {
    return modules().bitcoin_wallet_backend.address_valid(text.trimmed());
}

// ---- wallets -----------------------------------------------------------------------------------

// Queued while a close settles; a refusal's code says why (wallet_open, send_open, busy).
void BitcoinWalletUiBackend::setActiveNetwork(QString network) {
    setLastError({});
    const QJsonObject o = parse(modules().bitcoin_wallet_backend.set_active_network(network));
    if (!o.value("ok").toBool()) {
        const QString code = o.value("code").toString();
        setSwitchJson(compact(QJsonObject{{"network", network}, {"state", "refused"}, {"code", code}, {"error", errorOf(o)}}));
        if (code.isEmpty()) say(QStringLiteral("network: ") + errorOf(o));
        loadRegistry();
        loadStatus();
        return;
    }
    const bool queued = !o.value("pending").toString().isEmpty();
    setSwitchJson(compact(QJsonObject{{"network", network}, {"state", queued ? "queued" : "done"}}));
    loadRegistry();
    loadStatus();
    loadSources();
    loadHealth();
}

// open and close answer a job id and settle later.
void BitcoinWalletUiBackend::track(const QString &reply, const QString &kind) {
    if (!ok(reply, kind)) {
        // Refused before it became a job: said like a failed one, so whatever waits on it (an
        // account to open next, a network to switch to after a close) lets go.
        const QJsonObject o = parse(reply);
        setLastJobJson(compact(QJsonObject{{"jobId", QStringLiteral("refused-%1").arg(++m_refusals)},
                                           {"kind", kind}, {"state", QStringLiteral("failed")},
                                           {"error", errorOf(o)}, {"refused", true}}));
        return;
    }
    const QString id = parse(reply).value("jobId").toString();
    if (id.isEmpty()) { say(kind + QStringLiteral(": no job id returned")); return; }
    m_jobs.append({id, kind});
    setPendingJobKind(kind);
    setBusy(true);
    m_jobPoll.start(kJobPollMs);
    loadStatus();
}

void BitcoinWalletUiBackend::pollJobs() {
    QJsonObject settled;
    for (const Job &job : QList<Job>(m_jobs)) {
        const QString r = modules().bitcoin_wallet_backend.job_status(job.id);
        if (r.isEmpty()) continue;  // the call itself failed; ask again on the next tick
        const QJsonObject st = parse(r);
        // A job the backend does not know (it restarted) will never settle.
        const QString state = st.value("ok").toBool() ? st.value("state").toString() : QStringLiteral("failed");
        if (state != "done" && state != "failed" && state != "cancelled") continue;
        m_jobs.removeIf([&](const Job &j) { return j.id == job.id; });
        const QString error = st.value("error").toString();
        const bool withdrawn = job.kind == "open" && m_openCancelled && state != "done";
        if (job.kind == "gaplimit") {
            // Said in Settings, beside the limit asked for.
            QJsonObject g = st.value("result").toObject();
            g.insert("state", state == "done" ? QStringLiteral("done") : QStringLiteral("failed"));
            if (state != "done") {
                g.insert("error", error.isEmpty() ? state : error);
                g.insert("code", st.value("code").toString());
            }
            setGapLimitJson(compact(g));
            loadAddresses();
        } else if (job.kind == "birthday") {
            // Said in the birthday sheet, beside the date it refused.
            QJsonObject b = st.value("result").toObject();
            b.insert("state", state == "done" ? QStringLiteral("done") : QStringLiteral("failed"));
            if (state != "done") b.insert("error", error.isEmpty() ? state : error);
            setBirthdayJson(compact(b));
        } else if (state != "done" && !withdrawn) {
            say(job.kind + QStringLiteral(": ") + (error.isEmpty() ? state : error));
        }
        settled = QJsonObject{{"jobId", job.id}, {"kind", job.kind}, {"state", state}, {"error", error},
                              {"withdrawn", withdrawn}};
    }
    if (m_jobs.isEmpty()) {
        m_jobPoll.stop();
        setBusy(false);
        setPendingJobKind({});
        m_openCancelled = false;
    } else {
        setPendingJobKind(m_jobs.last().kind);
    }
    if (settled.isEmpty()) return;
    loadStatus();
    loadRegistry();
    setLastJobJson(compact(settled));
}

void BitcoinWalletUiBackend::openWallet(QString paramsJson) {
    setLastError({});
    if (hasJob("open") || hasJob("close") || hasJob("cancel")) { say(QStringLiteral("open: a wallet is opening or closing")); return; }
    // One wallet at a time: the person closes the open one first.
    if (walletReady()) { say(QStringLiteral("Close the open wallet before opening another.")); return; }
    m_openCancelled = false;
    const QString reply = modules().bitcoin_wallet_backend.open_wallet(paramsJson);
    const QJsonObject o = parse(reply);
    // Busy: a switch queued behind a close, or a close settling. Asked again once that applies, so an
    // open never lands on the old network; three answers of busy in a row are said instead.
    if (!o.value("ok").toBool() && o.value("code").toString() == QLatin1String("busy") && m_openTries < 3) {
        ++m_openTries;
        m_openQueued = paramsJson;
        setOpenQueuedJson(compact(QJsonObject{{"network", parse(networksJson()).value("pending").toString()}, {"error", errorOf(o)}}));
        loadRegistry();
        return;
    }
    m_openTries = 0;
    m_openQueued.clear();
    setOpenQueuedJson({});
    track(reply, QStringLiteral("open"));
}

void BitcoinWalletUiBackend::retryQueuedOpen() {
    if (m_openQueued.isEmpty()) return;
    const QJsonObject n = parse(networksJson());
    if (!n.value("pending").toString().isEmpty() || hasJob("close") || hasJob("cancel")) return;
    const QString s = walletState();
    if (s == QLatin1String("closing")) return;
    // A wallet opened meanwhile: there is nothing left to open.
    if (s != QLatin1String("no_wallet") && s != QLatin1String("failed")) {
        m_openQueued.clear();
        m_openTries = 0;
        setOpenQueuedJson({});
        return;
    }
    const QString params = m_openQueued;
    m_openQueued.clear();
    openWallet(params);
}

// Refusals carry code invalid or busy, at once or as the job's failure.
void BitcoinWalletUiBackend::setGapLimit(QString paramsJson) {
    if (hasJob("gaplimit")) return;
    const QJsonObject o = parse(modules().bitcoin_wallet_backend.set_gap_limit(paramsJson));
    const QString id = o.value("jobId").toString();
    if (!o.value("ok").toBool() || id.isEmpty()) {
        setGapLimitJson(compact(QJsonObject{{"state", "failed"}, {"code", o.value("code").toString()}, {"error", errorOf(o)}}));
        return;
    }
    setGapLimitJson(compact(QJsonObject{{"state", "pending"}, {"jobId", id}}));
    m_jobs.append({id, QStringLiteral("gaplimit")});
    setPendingJobKind(QStringLiteral("gaplimit"));
    setBusy(true);
    m_jobPoll.start(kJobPollMs);
}

// For a wallet restored without a birthday; a refusal says why, such as a day after its first payment.
void BitcoinWalletUiBackend::setBirthday(QString paramsJson) {
    if (hasJob("birthday")) return;
    const QString r = modules().bitcoin_wallet_backend.set_birthday(paramsJson);
    const QJsonObject o = parse(r);
    const QString id = o.value("jobId").toString();
    if (!o.value("ok").toBool() || id.isEmpty()) {
        setBirthdayJson(compact(QJsonObject{{"state", "failed"}, {"error", errorOf(o)}}));
        return;
    }
    setBirthdayJson(compact(QJsonObject{{"state", "pending"}, {"jobId", id}}));
    m_jobs.append({id, QStringLiteral("birthday")});
    setPendingJobKind(QStringLiteral("birthday"));
    setBusy(true);
    m_jobPoll.start(kJobPollMs);
}

// While the person still decides in the keys app, closing withdraws the open.
void BitcoinWalletUiBackend::closeWallet() {
    setLastError({});
    if (hasJob("close") || hasJob("cancel")) { say(QStringLiteral("close: already closing")); return; }
    const QString s = walletState();
    const bool withdraw = hasJob("open") || s == "awaiting_open" || s == "opening";
    if (withdraw) m_openCancelled = true;
    track(modules().bitcoin_wallet_backend.close_wallet(), withdraw ? QStringLiteral("cancel") : QStringLiteral("close"));
}

// ---- sends -------------------------------------------------------------------------------------

// A settled send on screen gives way to a new one; a live one does not.
bool BitcoinWalletUiBackend::clearSettledSend() {
    if (sendRequestId().isEmpty()) return true;
    if (liveSend(parse(sendStatusJson()).value("state").toString())) {
        setSendError(QStringLiteral("A send is already open: approve or reject it in the signer app, or cancel it."));
        return false;
    }
    dismissSend();
    return true;
}

void BitcoinWalletUiBackend::requestSend(QString requestJson) {
    setSendError({});
    if (!clearSettledSend()) return;
    startSend(modules().bitcoin_wallet_backend.request_send(requestJson));
}

void BitcoinWalletUiBackend::requestFeeBump(QString txid, double feeRate) {
    setSendError({});
    if (!clearSettledSend()) return;
    const QJsonObject r{{"txid", txid.trimmed()}, {"feeRate", feeRate}};
    startSend(modules().bitcoin_wallet_backend.request_fee_bump(compact(r)));
}

void BitcoinWalletUiBackend::startSend(const QString &reply) {
    const QJsonObject o = parse(reply);
    const QString id = o.value("requestId").toString();
    if (!o.value("ok").toBool() || id.isEmpty()) {
        setSendError(errorOf(o));
        return;
    }
    adoptSend(id);
}

void BitcoinWalletUiBackend::adoptSend(const QString &id) {
    m_sendPoll.stop();
    setSendError({});
    setSendRequestId(id);
    setSendStatusJson(compact(QJsonObject{{"requestId", id}, {"state", "preparing"}}));
    m_sendPoll.start(kSendPollMs);
    pollSend();
}

// After a reload, or a backend restart, pick an open send back up rather than leave it unseen;
// failing that, the newest payment whose outcome is unknown and not yet abandoned.
void BitcoinWalletUiBackend::recoverSend() {
    modules().bitcoin_wallet_backend.list_sendsAsync([this](QString r) {
        QTimer::singleShot(0, this, [this, r] {
            if (!sendRequestId().isEmpty()) return;
            QString unknown;
            for (const QJsonValue &v : parse(r).value("sends").toArray()) {
                const QJsonObject s = v.toObject();
                const QString state = s.value("state").toString();
                if (liveSend(state)) { adoptSend(s.value("requestId").toString()); return; }
                if (state == "unknown" && unknown.isEmpty()) unknown = s.value("requestId").toString();
            }
            if (unknown.isEmpty()) return;
            modules().bitcoin_wallet_backend.send_statusAsync(unknown, [this, unknown](QString st) {
                QTimer::singleShot(0, this, [this, unknown, st] {
                    const QJsonObject o = parse(st);
                    if (sendRequestId().isEmpty() && o.value("state").toString() == "unknown" && !o.value("abandoned").toBool())
                        adoptSend(unknown);
                });
            });
        });
    });
}

void BitcoinWalletUiBackend::pollSend() {
    const QString id = sendRequestId();
    if (id.isEmpty()) { m_sendPoll.stop(); return; }
    const quint64 seq = begin(m_sendRead);
    if (!seq) return;
    modules().bitcoin_wallet_backend.send_statusAsync(id, [this, seq, id](QString r) {
        QTimer::singleShot(0, this, [this, seq, id, r] {
            if (!finish(m_sendRead, seq) || id != sendRequestId()) return;
            applySendStatus(id, r);
        });
    });
}

void BitcoinWalletUiBackend::applySendStatus(const QString &id, const QString &reply) {
    QJsonObject o = parse(reply);
    if (reply.isEmpty()) return;  // the call itself failed; the poll asks again
    if (!o.value("ok").toBool()) {
        // The backend lost the send. Once it was going out, nobody can say whether it left.
        m_sendPoll.stop();
        const QString was = parse(sendStatusJson()).value("state").toString();
        if (liveSend(was))
            setSendStatusJson(compact(QJsonObject{{"requestId", id}, {"state", was == "committing" ? "unknown" : "failed"},
                                                  {"error", errorOf(o)}}));
        return;
    }
    o.remove("ok");
    setSendStatusJson(compact(o));
    const QString state = o.value("state").toString();
    if (liveSend(state)) {
        if (!m_sendPoll.isActive()) m_sendPoll.start(kSendPollMs);
        return;
    }
    m_sendPoll.stop();
    // An unknown outcome may have moved money too: Activity is where the answer shows.
    if (state == "sent" || state == "unknown") {
        loadBalances();
        readHistory(true);
    }
}

// The backend withdraws the approval request; the send settles once the core confirms.
void BitcoinWalletUiBackend::cancelSend() {
    const QString id = sendRequestId();
    if (id.isEmpty()) return;
    const QJsonObject o = parse(modules().bitcoin_wallet_backend.cancel_send(id));
    if (!o.value("ok").toBool()) setSendError(errorOf(o));
    pollSend();
}

// Local only: the backend keeps its record either way.
void BitcoinWalletUiBackend::dismissSend() {
    m_sendPoll.stop();
    setSendRequestId({});
    setSendStatusJson(QStringLiteral("{}"));
    setSendError({});
}

// Broadcasts the same transaction again; it turns sent once a source has seen it.
void BitcoinWalletUiBackend::rebroadcast() {
    const QString id = sendRequestId();
    if (id.isEmpty()) return;
    setSendError({});
    const QJsonObject o = parse(modules().bitcoin_wallet_backend.rebroadcast(id));
    if (!o.value("ok").toBool()) setSendError(errorOf(o));
    pollSend();
}

// The core frees the coins; the send stays unknown, marked abandoned, so it is read again.
QString BitcoinWalletUiBackend::abandonSend(QString txid) {
    const QString request = compact(QJsonObject{{"txid", txid.trimmed()}});
    const QString reply = modules().bitcoin_wallet_backend.abandon_send(request);
    const QJsonObject o = parse(reply);
    if (!o.value("ok").toBool()) return compact(QJsonObject{{"ok", false}, {"error", errorOf(o)}});
    pollSend();
    loadBalances();
    readHistory(true);
    return reply;
}

// ---- asks, through intents_module ------------------------------------------------------------
//
// Each ask goes to the app that provides its intent, which the person may first have to pick or
// open. The answer is advisory: wallet_status and send_status settle what happened. Only the
// newest ask of a kind counts: a newer one withdraws the older, and a late answer to the older is
// dropped. Every ask ends once, as refused, ok, error or cancelled.

void BitcoinWalletUiBackend::askAccountsManage() {
    ask(AccountsAsk, QStringLiteral("evm.accounts.manage"), {});
}

void BitcoinWalletUiBackend::askOpenApproval(QString openHandle) {
    ask(OpenAsk, QStringLiteral("wallets.unlock"), {{"openHandle", openHandle}}, openHandle);
    endLapsedAsks();  // asked about an open that already ended
}

void BitcoinWalletUiBackend::askUnlockWallets(QString walletIdsJson) {
    const QJsonArray ids = QJsonDocument::fromJson(walletIdsJson.toUtf8()).array();
    ask(UnlockAsk, QStringLiteral("wallets.unlock"), {{"seeds", ids}});
}

void BitcoinWalletUiBackend::askSigningApproval(QString approvalHandle) {
    ask(SigningAsk, QStringLiteral("evm.signing.approve"), {{"handle", approvalHandle}}, approvalHandle);
    endLapsedAsks();
}

// An ask about an open, or a send's approval, ends with it, however it ended (allowed, cancelled
// here or elsewhere, failed): intents_module drops it, so the provider is not left holding it.
void BitcoinWalletUiBackend::endLapsedAsks() {
    const QJsonObject status = parse(statusJson()), send = parse(sendStatusJson());
    const QString open = status.value("state").toString() == QLatin1String("awaiting_open")
        ? status.value("openHandle").toString() : QString();
    const QString approval = send.value("state").toString() == QLatin1String("awaiting_approval")
        ? send.value("approvalHandle").toString() : QString();
    std::vector<AskBook::Withdraw> gone;
    if (m_asks.lapsed(OpenAsk, open.toStdString(), gone)) askChanged(OpenAsk);
    if (m_asks.lapsed(SigningAsk, approval.toStdString(), gone)) askChanged(SigningAsk);
    withdraw(gone);
}

void BitcoinWalletUiBackend::askTorManage() {
    ask(TorAsk, QStringLiteral("tor.manage"), {});
}

void BitcoinWalletUiBackend::askNodeConfigure(QString network) {
    ask(NodeAsk, QStringLiteral("bitcoin.node.configure"), {{"network", network}});
}

void BitcoinWalletUiBackend::ask(AskKind kind, const QString &intent, const QJsonObject &params, const QString &key) {
    std::vector<AskBook::Withdraw> older;
    const int n = m_asks.ask(kind, key.toStdString(), older);
    withdraw(older);
    // No intents_module to ask yet: it ends as unreachable. Unloading, it has already ended.
    if (!isContextReady() && m_asks.at(kind).state == "asking") m_asks.requested(kind, n, false, false, {}, {}, {}, older);
    askChanged(kind);
    if (m_asks.at(kind).state != "asking") return;
    modules().bind_intents(kIntents).requestAsyncResult(intent, compact(params),
        [this, kind, n](logos::AsyncResult<QString> reply) {
            QTimer::singleShot(0, this, [this, kind, n, reply] {
                const QJsonObject r = parse(reply.value);
                std::vector<AskBook::Withdraw> late;
                const bool changed = m_asks.requested(kind, n, reply.ok(), r.value("ok").toBool(),
                                                      r.value("handle").toString().toStdString(),
                                                      r.value("receipt").toString().toStdString(),
                                                      r.value("error").toString().toStdString(), late);
                withdraw(late);  // replaced, or the backend unloading, while intents_module took it
                finishUnload();
                if (!changed) return;
                askChanged(kind);
                if (m_asks.at(kind).state != "waiting") return;
                if (!m_askPoll.isActive()) m_askPoll.start(kAskPollMs);
                fetchAsk(kind);  // it may have settled before this reply
            });
        },
        Timeout(kIntentCallMs));
}

void BitcoinWalletUiBackend::fetchAsk(int kind) {
    const AskBook::Ask &a = m_asks.at(kind);
    if (a.state != "waiting" || !isContextReady() || m_asks.closed()) return;
    const int n = a.n;
    modules().bind_intents(kIntents).resultAsyncResult(QString::fromStdString(a.handle), QString::fromStdString(a.receipt),
        [this, kind, n](logos::AsyncResult<QString> reply) {
            QTimer::singleShot(0, this, [this, kind, n, reply] {
                if (!reply.ok()) return;  // read again on the next poll
                const QJsonObject r = parse(reply.value);
                bool changed = false;
                // unknown_handle: intents_module started over, or dropped the result.
                if (!r.value("ok").toBool()) changed = m_asks.forgotten(kind, n);
                else if (r.value("state").toString() == QLatin1String("settled")) {
                    const QJsonObject result = r.value("result").toObject();
                    changed = m_asks.settled(kind, n, result.value("ok").toBool(),
                                             result.value("error").toString().toStdString());
                }
                if (changed) askChanged(kind);
            });
        },
        Timeout(kIntentCallMs));
}

// Publishes the kind's ask; once it ends, what follows from it.
void BitcoinWalletUiBackend::askChanged(int kind) {
    const AskBook::Ask &a = m_asks.at(kind);
    QJsonObject o{{"n", a.n}, {"state", QString::fromStdString(a.state)}};
    if (!a.error.empty()) o.insert("error", QString::fromStdString(a.error));
    if (!a.key.empty()) o.insert("key", QString::fromStdString(a.key));
    const QString json = compact(o);
    switch (kind) {
    case AccountsAsk: setAccountsAskJson(json); break;
    case OpenAsk: setOpenAskJson(json); break;
    case UnlockAsk: setUnlockAskJson(json); break;
    case SigningAsk: setSigningAskJson(json); break;
    case TorAsk: setTorAskJson(json); break;
    case NodeAsk: setNodeAskJson(json); break;
    default: break;
    }
    if (!m_asks.waiting()) m_askPoll.stop();
    if (a.state == "asking" || a.state == "waiting") return;
    // Accounts created, restored or unlocked there show here.
    if (kind == AccountsAsk || (kind == UnlockAsk && a.state == "ok")) refresh();
}

// intents_module drops the requests, and any answer their providers still send.
void BitcoinWalletUiBackend::withdraw(const std::vector<AskBook::Withdraw> &asks) {
    if (!isContextReady()) return;
    for (const AskBook::Withdraw &w : asks) {
        ++m_withdrawing;
        modules().bind_intents(kIntents).cancelAsync(QString::fromStdString(w.handle), QString::fromStdString(w.receipt),
            [this](QString) {
                QTimer::singleShot(0, this, [this] { --m_withdrawing; finishUnload(); });
            },
            Timeout(kIntentCallMs / 5));
    }
}

// Unloading ends once every request made has answered and what they opened is withdrawn.
void BitcoinWalletUiBackend::finishUnload() {
    if (!m_unloading || m_asks.requesting() > 0 || m_withdrawing > 0) return;
    m_unloading = false;
    unloadFinished();
}

LogosShutdown BitcoinWalletUiBackend::aboutToUnload() {
    m_askPoll.stop();
    withdraw(m_asks.close());
    if (m_asks.requesting() == 0 && m_withdrawing == 0) return LogosShutdown::Synchronous;
    m_unloading = true;
    return LogosShutdown::Asynchronous;
}
