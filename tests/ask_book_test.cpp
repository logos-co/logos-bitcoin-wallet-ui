// The asks the backend sends through intents_module (src/ask_book.h), without Qt or Basecamp.
// Built and run by `nix build .#checks.<system>.ask-book`.
#include "ask_book.h"

#include <cstdio>
#include <string>
#include <vector>

static int failures = 0;
#define EXPECT(cond)                                                              \
    do {                                                                          \
        if (!(cond)) {                                                            \
            std::fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
            ++failures;                                                           \
        }                                                                         \
    } while (0)

using W = std::vector<AskBook::Withdraw>;

// An ask goes asking, waiting once intents_module took it, then ends once with its result.
static void an_ask_ends_once() {
    AskBook b(2);
    W w;
    const int n = b.ask(0, "h1", w);
    EXPECT(n == 1 && b.at(0).state == "asking" && b.at(0).key == "h1" && w.empty());
    EXPECT(b.requested(0, n, true, true, "d1", "r1", "", w) && b.at(0).state == "waiting");
    EXPECT(b.kindOf("d1") == 0 && b.waiting());
    EXPECT(b.settled(0, n, false, "cancelled") && b.at(0).state == "cancelled" && b.at(0).error == "cancelled");
    EXPECT(!b.settled(0, n, true, ""));  // a second answer changes nothing
    EXPECT(b.at(0).state == "cancelled" && b.kindOf("d1") == -1 && !b.waiting());
}

// intents_module refused it, or wasn't there to answer.
static void refused_or_unanswered() {
    AskBook b(1);
    W w;
    int n = b.ask(0, "", w);
    EXPECT(b.requested(0, n, true, false, "", "", "not_declared", w) && b.at(0).state == "refused" && b.at(0).error == "not_declared");
    n = b.ask(0, "", w);
    EXPECT(b.requested(0, n, true, false, "", "", "", w) && b.at(0).state == "refused" && b.at(0).error == "failed");
    // The call itself failed or timed out: nothing says the provider is missing.
    n = b.ask(0, "", w);
    EXPECT(b.requested(0, n, false, false, "", "", "", w) && b.at(0).state == "error" && b.at(0).error == "unreachable");
    EXPECT(w.empty());
}

// A newer ask withdraws the older one intents_module holds; the older's answer, early or late,
// changes nothing.
static void a_newer_ask_withdraws_the_older() {
    AskBook b(1);
    W w;
    const int first = b.ask(0, "", w);
    EXPECT(b.requested(0, first, true, true, "d1", "r1", "", w));
    const int second = b.ask(0, "", w);
    EXPECT(w.size() == 1 && w[0].handle == "d1" && w[0].receipt == "r1");
    EXPECT(!b.settled(0, first, true, ""));
    EXPECT(b.at(0).n == second && b.at(0).state == "asking");
    // Taken only after the newer ask: withdrawn as it arrives.
    w.clear();
    const int third = b.ask(0, "", w);
    EXPECT(w.empty());  // the second wasn't taken yet
    EXPECT(!b.requested(0, second, true, true, "d2", "r2", "", w) && w.size() == 1 && w[0].handle == "d2");
    EXPECT(b.at(0).n == third && b.at(0).state == "asking");
}

// The kinds are apart: one's answer never ends another.
static void kinds_are_apart() {
    AskBook b(2);
    W w;
    const int a = b.ask(0, "", w), c = b.ask(1, "", w);
    EXPECT(b.requested(0, a, true, true, "d1", "r1", "", w) && b.requested(1, c, true, true, "d2", "r2", "", w));
    EXPECT(b.kindOf("d2") == 1);
    EXPECT(b.settled(1, c, true, "") && b.at(1).state == "ok" && b.at(0).state == "waiting");
}

// intents_module started over: what it held ends as failed, and its answers are no use; an ask
// still waiting for its request call is answered by that call.
static void a_restart_fails_what_intents_module_held() {
    AskBook b(3);
    W w;
    const int a = b.ask(0, "", w), c = b.ask(1, "", w);
    b.ask(2, "", w);
    EXPECT(b.requested(0, a, true, true, "d1", "r1", "", w) && b.requested(1, c, true, true, "d2", "r2", "", w));
    EXPECT(b.settled(1, c, true, ""));
    const std::vector<int> ended = b.restarted();
    EXPECT(ended.size() == 1 && ended[0] == 0);
    EXPECT(b.at(0).state == "error" && b.at(0).error == "failed" && b.at(0).handle.empty());
    EXPECT(b.at(1).state == "ok" && b.at(2).state == "asking");
    EXPECT(!b.settled(0, a, true, ""));
    EXPECT(!b.waiting());
}

// intents_module no longer knows it.
static void a_forgotten_ask_fails() {
    AskBook b(1);
    W w;
    const int n = b.ask(0, "", w);
    EXPECT(b.requested(0, n, true, true, "d1", "r1", "", w));
    EXPECT(b.forgotten(0, n) && b.at(0).state == "error" && b.at(0).error == "failed");
}

// Unloading withdraws what intents_module holds; an answer arriving after is withdrawn too, and
// nothing more is asked.
static void closing_withdraws_everything() {
    AskBook b(2);
    W w;
    const int a = b.ask(0, "", w), c = b.ask(1, "", w);
    EXPECT(b.requested(0, a, true, true, "d1", "r1", "", w));
    const W out = b.close();
    EXPECT(out.size() == 1 && out[0].handle == "d1" && b.closed());
    EXPECT(!b.requested(1, c, true, true, "d2", "r2", "", w) && w.size() == 1 && w[0].handle == "d2");
    w.clear();
    b.ask(0, "", w);
    EXPECT(b.at(0).state == "error" && b.at(0).error == "unavailable" && w.empty());
}

// Each request made counts until its reply comes, replaced or not; unloading waits for them.
static void requests_count_until_answered() {
    AskBook b(2);
    W w;
    const int first = b.ask(0, "", w), second = b.ask(0, "", w), c = b.ask(1, "", w);
    EXPECT(b.requesting() == 3);
    EXPECT(!b.requested(0, first, true, true, "d1", "r1", "", w) && b.requesting() == 2);
    EXPECT(b.requested(1, c, false, false, "", "", "", w) && b.requesting() == 1);
    EXPECT(b.close().empty() && b.requesting() == 1);  // the newest is still in flight
    w.clear();
    EXPECT(!b.requested(0, second, true, true, "d2", "r2", "", w) && b.requesting() == 0);
    EXPECT(w.size() == 1 && w[0].handle == "d2");
    b.ask(0, "", w);  // closed: nothing is requested
    EXPECT(b.requesting() == 0);
}

// A reply for a request never made, or answered already, counts nothing off another in flight.
static void a_stray_reply_leaves_the_count() {
    AskBook b(1);
    W w;
    const int n = b.ask(0, "", w);
    b.close();
    b.ask(0, "", w);  // closed: ends at once, nothing requested
    EXPECT(!b.requested(0, n + 1, false, false, "", "", "", w) && b.requesting() == 1);
    EXPECT(!b.requested(0, n, true, true, "d1", "r1", "", w) && b.requesting() == 0 && w.size() == 1);
    EXPECT(!b.requested(0, n, true, true, "d1", "r1", "", w) && b.requesting() == 0 && w.size() == 1);
}

// A result read, or a restart, arriving while the backend unloads ends nothing, so nothing follows
// from it (such as reading the accounts again).
static void nothing_ends_once_closed() {
    AskBook b(2);
    W w;
    const int a = b.ask(0, "", w), c = b.ask(1, "", w);
    EXPECT(b.requested(0, a, true, true, "d1", "r1", "", w) && b.requested(1, c, true, true, "d2", "r2", "", w));
    b.close();
    EXPECT(!b.settled(0, a, true, "") && !b.forgotten(1, c));
    EXPECT(b.restarted().empty());
    EXPECT(b.at(0).state == "waiting" && b.at(1).state == "waiting");
}

// The open or send an ask is about ended: the ask ends as cancelled, and what intents_module holds,
// or takes later, is withdrawn. While it lasts, or for an ask about nothing, nothing changes.
static void an_ask_ends_with_what_it_is_about() {
    AskBook b(2);
    W w;
    int n = b.ask(0, "h1", w);
    EXPECT(b.requested(0, n, true, true, "d1", "r1", "", w));
    EXPECT(!b.lapsed(0, "h1", w) && b.at(0).state == "waiting" && w.empty());
    EXPECT(b.lapsed(0, "", w) && b.at(0).state == "cancelled" && b.kindOf("d1") == -1);
    EXPECT(w.size() == 1 && w[0].handle == "d1" && w[0].receipt == "r1");
    EXPECT(!b.lapsed(0, "", w) && !b.settled(0, n, true, ""));  // ended once
    // Ended while its request is in flight: the handle that comes back is withdrawn.
    w.clear();
    n = b.ask(0, "h2", w);
    EXPECT(b.lapsed(0, "h3", w) && b.at(0).state == "cancelled" && w.empty());
    EXPECT(!b.requested(0, n, true, true, "d2", "r2", "", w) && w.size() == 1 && w[0].handle == "d2");
    // An ask about nothing in particular, and a closed book, are left alone.
    w.clear();
    b.ask(1, "", w);
    EXPECT(!b.lapsed(1, "h4", w) && b.at(1).state == "asking");
    const int m = b.ask(0, "h5", w);
    EXPECT(b.requested(0, m, true, true, "d5", "r5", "", w));
    b.close();
    w.clear();
    EXPECT(!b.lapsed(0, "", w) && w.empty());
}

int main() {
    an_ask_ends_once();
    refused_or_unanswered();
    a_newer_ask_withdraws_the_older();
    kinds_are_apart();
    a_restart_fails_what_intents_module_held();
    a_forgotten_ask_fails();
    closing_withdraws_everything();
    requests_count_until_answered();
    a_stray_reply_leaves_the_count();
    nothing_ends_once_closed();
    an_ask_ends_with_what_it_is_about();
    if (failures) {
        std::fprintf(stderr, "%d failed\n", failures);
        return 1;
    }
    std::printf("ask book: all passed\n");
    return 0;
}
