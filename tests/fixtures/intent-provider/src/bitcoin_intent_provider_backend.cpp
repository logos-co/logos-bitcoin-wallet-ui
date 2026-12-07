#include "bitcoin_intent_provider_backend.h"

#include "logos_sdk.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTimer>

namespace {
const QString kIntents = QStringLiteral("intents_module");
constexpr int kCallMs = 10000;
}

void BitcoinIntentProviderBackend::setAnswer(QString intent, QString error) {
    m_answers.insert(intent, error);
}

QString BitcoinIntentProviderBackend::deliver(const QString& dispatch, const QString& intent,
                                              const QString& paramsJson, const QString& requester) {
    QJsonArray delivered = QJsonDocument::fromJson(deliveredJson().toUtf8()).array();
    const int index = int(delivered.size());
    delivered.append(QJsonObject{{"intent", intent},
                                 {"params", QJsonDocument::fromJson(paramsJson.toUtf8()).object()},
                                 {"requester", requester},
                                 {"answered", QJsonValue::Null}});
    setDeliveredJson(QString::fromUtf8(QJsonDocument(delivered).toJson(QJsonDocument::Compact)));
    const QString error = m_answers.value(intent);
    if (error == QLatin1String("hold")) {
        m_held.append({dispatch, intent, index});
    } else {
        // Taken at once; answered after this call returns, as a real provider does.
        QTimer::singleShot(0, this, [this, dispatch, index, error] { answer(dispatch, index, error); });
    }
    return QStringLiteral("{\"ok\":true}");
}

void BitcoinIntentProviderBackend::release(QString intent, QString error) {
    for (int i = m_held.size() - 1; i >= 0; --i) {
        if (m_held[i].intent != intent) continue;
        const Held h = m_held.takeAt(i);
        answer(h.dispatch, h.index, error);
    }
}

void BitcoinIntentProviderBackend::answer(const QString& dispatch, int index, const QString& error) {
    QJsonArray delivered = QJsonDocument::fromJson(deliveredJson().toUtf8()).array();
    if (index < delivered.size()) {
        QJsonObject d = delivered.at(index).toObject();
        d.insert("answered", error);
        delivered.replace(index, d);
        setDeliveredJson(QString::fromUtf8(QJsonDocument(delivered).toJson(QJsonDocument::Compact)));
    }
    // Whether intents_module took the answer: it refuses one to an ask the requester withdrew.
    modules().bind_intents(kIntents).respondAsync(dispatch, error.isEmpty(), QStringLiteral("{}"), error,
        [this, index](const QString& reply) {
            const bool taken = QJsonDocument::fromJson(reply.toUtf8()).object().value("ok").toBool();
            QTimer::singleShot(0, this, [this, index, taken] {
                QJsonArray delivered = QJsonDocument::fromJson(deliveredJson().toUtf8()).array();
                if (index >= delivered.size()) return;
                QJsonObject d = delivered.at(index).toObject();
                d.insert("taken", taken);
                delivered.replace(index, d);
                setDeliveredJson(QString::fromUtf8(QJsonDocument(delivered).toJson(QJsonDocument::Compact)));
            });
        },
        Timeout(kCallMs));
}
