#pragma once

#include "logos_module_context.h"
#include "rep_bitcoin_intent_provider_source.h"

#include <QHash>
#include <QList>
#include <QString>

// Takes every delivery of the five intents, records it, and answers it through
// intents_module as setAnswer() says.
class BitcoinIntentProviderBackend : public BitcoinIntentProviderSimpleSource, public LogosModuleContext {
    Q_OBJECT
public:
    explicit BitcoinIntentProviderBackend(QObject* parent = nullptr)
        : BitcoinIntentProviderSimpleSource(parent) {}

    void setAnswer(QString intent, QString error) override;
    void release(QString intent, QString error) override;

    // intents_module's delivery; the generated glue lets no one else call it.
    QString deliver(const QString& dispatch, const QString& intent,
                    const QString& paramsJson, const QString& requester);

private:
    struct Held {
        QString dispatch;
        QString intent;
        int index;
    };
    void answer(const QString& dispatch, int index, const QString& error);

    QHash<QString, QString> m_answers;
    QList<Held> m_held;
};
