#include "ask_book.h"

int AskBook::ask(int kind, const std::string &key, std::vector<Withdraw> &withdraw) {
    Ask &a = m_asks[kind];
    if (!a.handle.empty()) withdraw.push_back({a.handle, a.receipt});
    ++a.n;
    a.key = key;
    a.handle.clear();
    a.receipt.clear();
    a.error.clear();
    a.state = "asking";
    if (m_closed) end(a, "error", "unavailable");
    else m_requesting.insert({kind, a.n});
    return a.n;
}

bool AskBook::requested(int kind, int n, bool callOk, bool taken, const std::string &handle,
                        const std::string &receipt, const std::string &error, std::vector<Withdraw> &withdraw) {
    if (!m_requesting.erase({kind, n})) return false;
    Ask &a = m_asks[kind];
    const bool took = callOk && taken && !handle.empty();
    if (n != a.n || a.state != "asking" || m_closed) {
        if (took) withdraw.push_back({handle, receipt});
        return false;
    }
    if (!callOk) {
        end(a, "error", "unreachable");
    } else if (!took) {
        end(a, "refused", error.empty() ? "failed" : error);
    } else {
        a.handle = handle;
        a.receipt = receipt;
        a.state = "waiting";
    }
    return true;
}

bool AskBook::settled(int kind, int n, bool ok, const std::string &error) {
    Ask &a = m_asks[kind];
    if (n != a.n || a.state != "waiting" || m_closed) return false;
    if (ok) end(a, "ok", "");
    else {
        const std::string e = error.empty() ? "failed" : error;
        end(a, e == "cancelled" ? "cancelled" : "error", e);
    }
    return true;
}

bool AskBook::lapsed(int kind, const std::string &current, std::vector<Withdraw> &withdraw) {
    Ask &a = m_asks[kind];
    if (m_closed || a.key.empty() || a.key == current || (a.state != "asking" && a.state != "waiting"))
        return false;
    if (!a.handle.empty()) withdraw.push_back({a.handle, a.receipt});
    end(a, "cancelled", "cancelled");
    return true;
}

std::vector<int> AskBook::restarted() {
    std::vector<int> ended;
    if (m_closed) return ended;
    for (int k = 0; k < int(m_asks.size()); ++k) {
        if (m_asks[k].state != "waiting") continue;
        end(m_asks[k], "error", "failed");
        ended.push_back(k);
    }
    return ended;
}

std::vector<AskBook::Withdraw> AskBook::close() {
    m_closed = true;
    std::vector<Withdraw> out;
    for (Ask &a : m_asks) {
        if (a.handle.empty()) continue;
        out.push_back({a.handle, a.receipt});
        a.handle.clear();
        a.receipt.clear();
    }
    return out;
}

int AskBook::kindOf(const std::string &handle) const {
    if (handle.empty()) return -1;
    for (int k = 0; k < int(m_asks.size()); ++k)
        if (m_asks[k].handle == handle) return k;
    return -1;
}

bool AskBook::waiting() const {
    for (const Ask &a : m_asks)
        if (a.state == "waiting") return true;
    return false;
}

void AskBook::end(Ask &a, const std::string &state, const std::string &error) {
    a.state = state;
    a.error = error;
    a.handle.clear();
    a.receipt.clear();
}
