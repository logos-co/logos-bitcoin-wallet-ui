#pragma once

#include <set>
#include <string>
#include <utility>
#include <vector>

// The asks an app's backend sends through intents_module, one kind at a time: only the newest of
// a kind counts, and each ends once, as refused, ok, error or cancelled. Plain C++, so
// tests/ask_book_test.cpp drives it alone; the backend makes the calls and shows the states.
class AskBook {
public:
    struct Ask {
        int n = 0;                    // this kind's asks so far
        std::string state;            // "" (none yet), asking, waiting, refused, ok, error or cancelled
        std::string error;            // why it did not go through
        std::string key;              // what it asked about, such as a handle
        std::string handle, receipt;  // intents_module's, while it holds the ask
    };
    // An ask intents_module holds that nobody waits for any more: the backend cancels it there, so
    // its provider's late answer is dropped.
    struct Withdraw {
        std::string handle, receipt;
    };

    explicit AskBook(int kinds) : m_asks(kinds) {}

    const Ask &at(int kind) const { return m_asks[kind]; }

    // A new ask of `kind`, about `key`: its number. The older one of the kind, if intents_module
    // holds it, goes into `withdraw`. Once closed, the ask ends at once as an error, unavailable.
    int ask(int kind, const std::string &key, std::vector<Withdraw> &withdraw);

    // intents_module's reply to request() for ask `n`, one per request made: the call failed
    // (`callOk` false: no intents_module, unreachable), it refused (`taken` false, with `error`), or
    // it took the ask.
    // False, changing nothing, when `n` is no longer the kind's newest or the book is closed; a
    // taken one then goes into `withdraw`. False, and nothing to withdraw, for a request not made.
    bool requested(int kind, int n, bool callOk, bool taken, const std::string &handle,
                   const std::string &receipt, const std::string &error, std::vector<Withdraw> &withdraw);

    // The result of ask `n`: settled ok, or with `error` (cancelled, or any other). False when it is
    // no longer the kind's newest, no longer waiting, or the book is closed: an ask ends once, and
    // nothing follows from one ending while the backend unloads.
    bool settled(int kind, int n, bool ok, const std::string &error);

    // What the kind's ask is about (its key) is no longer `current`, such as an open or a send's
    // approval that ended: an ask still asking or waiting ends as cancelled, and what intents_module
    // holds goes into `withdraw`; a reply to its request is withdrawn as it arrives. True when it
    // ended; never once the book is closed.
    bool lapsed(int kind, const std::string &current, std::vector<Withdraw> &withdraw);

    // intents_module no longer knows ask `n` (unknown_handle): it ends as failed.
    bool forgotten(int kind, int n) { return settled(kind, n, false, "failed"); }

    // intents_module started over, or went away for good: every ask it held ends as failed. The
    // kinds that ended; none once the book is closed.
    std::vector<int> restarted();

    // The backend unloads: every ask intents_module holds is withdrawn, and nothing more is asked.
    std::vector<Withdraw> close();
    bool closed() const { return m_closed; }
    // Requests made whose reply hasn't come: unloading waits for them, to withdraw what they open.
    int requesting() const { return int(m_requesting.size()); }

    // The kind of the ask intents_module holds under `handle`; -1 for none.
    int kindOf(const std::string &handle) const;
    // Whether any ask waits for its result.
    bool waiting() const;

private:
    void end(Ask &a, const std::string &state, const std::string &error);

    std::vector<Ask> m_asks;
    bool m_closed = false;
    std::set<std::pair<int, int>> m_requesting;  // (kind, n)
};
