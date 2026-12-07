// The backend asks other apps through intents_module, and the view shows how each ask ended. The
// fixture app bitcoin_intent_provider (tests/fixtures/intent-provider) provides the five intents as
// their real providers declare them and answers each from deliver() as set here; `nix run
// .#ui-tests` installs it beside the app, and each test picks it in Basecamp's chooser. Basecamp
// opens a request only just after a click in the asking app's screen, so every ask here follows a
// real click in the wallet's screen; an ask made long after one waits unseen, and the view's own
// button asks again from a click. The wallet opens and sends against the doctests' stand-ins, as
// tests/narrow-width-open.mjs does. Run with `nix run .#ui-tests`.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const BACKEND = "bitcoin_wallet_ui_backend";
const PROVIDER = "bitcoin_intent_provider";

function sessionLog() {
  const logs = join(process.env.BASECAMP_TEST_USER_DIR, "logs");
  const file = readdirSync(logs).filter((f) => /^basecamp_.*\.log$/.test(f)).sort().pop();
  if (!file) throw new Error(`no session log in ${logs}`);
  return readFileSync(join(logs, file), "utf8");
}

async function evalOnObject(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(`${objectName}: ${expression}: ${res.error}`);
  return res.result;
}
const wallet = (app, expression) => evalOnObject(app, "bitcoinWalletRoot", expression);
const provider = (app, expression) => evalOnObject(app, "provider.root", expression);
const click = (app, objectName) => evalOnObject(app, objectName, "clicked()");

// A person's click: real input on the object, which Basecamp sees in the screen it falls in.
async function press(app, match) {
  await app.inspector.send("click", { objectId: match.id });
}
async function visibleMatch(app, property, value) {
  const all = (await app.findByProperty(property, value)).matches ?? [];
  const m = all.find((x) => x.visible !== false);
  if (!m) throw new Error(`no visible ${property} ${value}`);
  return m;
}
const pressObject = async (app, objectName) => press(app, await visibleMatch(app, "objectName", objectName));
// The wallet in front, as a handoff raises its provider; Basecamp's sidebar lives in its own engine.
// A launcher click can go unheard while Basecamp raises another app: click again until it's in front.
async function showWallet(app) {
  const front = async () => await evalOnObject(app, "sidebar.app.bitcoin_wallet_ui", "backend.currentVisibleApp") === "bitcoin_wallet_ui";
  await app.waitFor(async () => {
    if (await front()) return;
    await pressObject(app, "sidebar.app.bitcoin_wallet_ui");
    await new Promise((r) => setTimeout(r, 750));
    if (!(await front())) throw new Error("not in front");
  }, { timeout: 15000, interval: 250, description: "the wallet in front" });
}
// Asked straight from a click in the wallet's screen: its title, which does nothing itself.
async function askFromClick(app, expression) {
  await showWallet(app);
  await pressObject(app, "walletTitle");
  await wallet(app, expression);
}
const chooserShown = async (app) => {
  const m = ((await app.findByProperty("objectName", "intentChooserConfirm")).matches ?? [])[0];
  return !!m && (await app.inspector.send("evaluate", { objectId: m.id, expression: "root.visible" })).result === true;
};

async function waitUntil(app, expression, description, timeout = 15000) {
  let last;
  await app.waitFor(async () => {
    last = await wallet(app, expression);
    if (last !== true) throw new Error(`not yet: ${expression} (${last})`);
  }, { timeout, interval: 250, description });
}

// How the provider answers the next deliveries of an intent: "" ok, "hold", or an error.
const answerWith = (app, intent, error) =>
  provider(app, `backend.setAnswer(${JSON.stringify(intent)}, ${JSON.stringify(error)})`);
const deliveries = async (app) => JSON.parse(await provider(app, "backend.deliveredJson"));

// The chooser for the intent offers the provider, and it is picked.
async function pickProvider(app, intent) {
  await app.waitFor(async () => {
    const s = JSON.parse(await evalOnObject(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, intent: d.intentName, offered: d.providers.map(function (p) { return p.moduleName }) })`));
    if (!s.visible || s.intent !== intent || !s.offered.includes(PROVIDER)) throw new Error(JSON.stringify(s));
  }, { timeout: 20000, interval: 250, description: `the chooser for ${intent} offering the provider` });
  await evalOnObject(app, "intentChooserConfirm", `d.answer("${PROVIDER}")`);
}

// The backend's report of an ask, once it has ended.
async function ended(app, prop) {
  let a = {};
  await app.waitFor(async () => {
    a = JSON.parse(await wallet(app, `root.backend.${prop}`));
    if (!a.state || a.state === "asking" || a.state === "waiting") throw new Error(JSON.stringify(a));
  }, { timeout: 20000, interval: 250, description: `${prop} to end` });
  return a;
}

// The newest delivery of an intent, from the wallet's backend.
async function delivered(app, intent, count) {
  let d = [];
  await app.waitFor(async () => {
    d = (await deliveries(app)).filter((x) => x.intent === intent);
    if (d.length < count) throw new Error(`${d.length} of ${count}`);
  }, { timeout: 20000, interval: 250, description: `${count} deliveries of ${intent}` });
  const last = d[d.length - 1];
  if (last.requester !== BACKEND) throw new Error(`${intent} came from ${last.requester}`);
  return last;
}

// The provider answers the ask it holds; intents_module refuses the answer, the ask being withdrawn.
async function releaseRefused(app, intent) {
  await provider(app, `backend.release(${JSON.stringify(intent)}, "")`);
  let last;
  await app.waitFor(async () => {
    last = (await deliveries(app)).filter((x) => x.intent === intent).pop();
    if (last.taken !== false) throw new Error(JSON.stringify(last));
  }, { timeout: 10000, interval: 250, description: `the withdrawn ${intent} ask's answer refused` });
  await answerWith(app, intent, "");
}

async function expectValue(app, expression, want, description) {
  let got;
  await app.waitFor(async () => {
    got = await wallet(app, expression);
    if (got !== want) throw new Error(JSON.stringify(got));
  }, { timeout: 10000, interval: 250, description });
}

test("intents: the wallet and the provider are up", async (app) => {
  await app.waitFor(async () => {
    if (await wallet(app, "root.ready && root.walletState === 'no_wallet'") !== true) throw new Error("the wallet");
    if (await provider(app, "ready") !== true) throw new Error("the provider");
  }, { timeout: 60000, interval: 500, description: "both views and their backends" });
});

test("intents: Manage Tor asks tor.manage, and the view says when it did not go through", async (app) => {
  await answerWith(app, "tor.manage", "failed");
  await askFromClick(app, "root.manageTor()");
  await pickProvider(app, "tor.manage");
  await delivered(app, "tor.manage", 1);
  const a = await ended(app, "torAskJson");
  if (a.state !== "error" || a.error !== "failed") throw new Error(JSON.stringify(a));
  await expectValue(app, "root.torNote", "That request did not go through (failed).", "the Tor note");
  await answerWith(app, "tor.manage", "");
  await askFromClick(app, "root.manageTor()");
  await pickProvider(app, "tor.manage");
  await delivered(app, "tor.manage", 2);
  const b = await ended(app, "torAskJson");
  if (b.state !== "ok" || b.n !== a.n + 1) throw new Error(JSON.stringify(b));
  await expectValue(app, "root.torNote", "", "no Tor note once it went through");
});

test("intents: a newer ask withdraws the older, whose late answer is dropped", async (app) => {
  await answerWith(app, "tor.manage", "hold");
  await askFromClick(app, "root.manageTor()");
  await pickProvider(app, "tor.manage");
  await delivered(app, "tor.manage", 3);
  const first = JSON.parse(await wallet(app, "root.backend.torAskJson"));
  if (first.state !== "waiting") throw new Error(`the first ask: ${JSON.stringify(first)}`);
  await askFromClick(app, "root.manageTor()");
  await pickProvider(app, "tor.manage");
  await delivered(app, "tor.manage", 4);
  // Both are answered: intents_module drops the older's answer, and the view hears only the newer.
  await provider(app, `backend.release("tor.manage", "failed")`);
  await app.waitFor(async () => {
    if (!sessionLog().includes(`dropped a response from ${PROVIDER}_backend`)) throw new Error("not dropped");
  }, { timeout: 10000, interval: 250, description: "the older ask's answer dropped" });
  const a = await ended(app, "torAskJson");
  if (a.n !== first.n + 1 || a.state !== "error" || a.error !== "failed") throw new Error(JSON.stringify(a));
  await answerWith(app, "tor.manage", "");
});

test("intents: Open Bitcoin Node asks bitcoin.node.configure for the network shown", async (app) => {
  const network = await wallet(app, "root.sourcesNetwork || root.activeNetwork");
  await answerWith(app, "bitcoin.node.configure", "bad_request");
  await askFromClick(app, "root.manageNode()");
  await pickProvider(app, "bitcoin.node.configure");
  const d = await delivered(app, "bitcoin.node.configure", 1);
  if (d.params.network !== network) throw new Error(`asked for ${JSON.stringify(d.params)}, not ${network}`);
  await ended(app, "nodeAskJson");
  await expectValue(app, "root.nodeAppNote", "That request did not go through (bad_request).", "the node note");
  await answerWith(app, "bitcoin.node.configure", "cancelled");
  await askFromClick(app, "root.manageNode()");
  await pickProvider(app, "bitcoin.node.configure");
  await delivered(app, "bitcoin.node.configure", 2);
  const a = await ended(app, "nodeAskJson");
  if (a.state !== "cancelled") throw new Error(JSON.stringify(a));
  await expectValue(app, "root.nodeAppNote", "", "nothing said when the person cancelled");
});

test("intents: managing accounts asks evm.accounts.manage, and says where when it can't", async (app) => {
  await answerWith(app, "evm.accounts.manage", "");
  await showWallet(app);
  await pressObject(app, "manageAccountsButton");
  await pickProvider(app, "evm.accounts.manage");
  await delivered(app, "evm.accounts.manage", 1);
  if ((await ended(app, "accountsAskJson")).state !== "ok") throw new Error("not ok");
  if (await evalOnObject(app, "toast", "shown && title === 'Keystore'") === true) throw new Error("a toast for an ask that went through");
  await answerWith(app, "evm.accounts.manage", "timeout");
  await showWallet(app);
  await pressObject(app, "manageAccountsButton");
  await pickProvider(app, "evm.accounts.manage");
  await delivered(app, "evm.accounts.manage", 2);
  await ended(app, "accountsAskJson");
  await app.waitFor(async () => {
    if (await evalOnObject(app, "toast", "shown && title === 'Keystore'") !== true) throw new Error("no toast");
  }, { timeout: 10000, interval: 250, description: "the toast naming the Keystore app" });
});

test("intents: Unlock asks wallets.unlock for those wallets", async (app) => {
  await answerWith(app, "wallets.unlock", "");
  await askFromClick(app, `root.unlockWallets(["s_1", "s_3"])`);
  await pickProvider(app, "wallets.unlock");
  const d = await delivered(app, "wallets.unlock", 1);
  if (JSON.stringify(d.params) !== JSON.stringify({ seeds: ["s_1", "s_3"] })) throw new Error(JSON.stringify(d.params));
  if ((await ended(app, "unlockAskJson")).state !== "ok") throw new Error("not ok");
});

// On signet, Node's recommended setup saved, then an account opened with no birthday: Open is a
// real click, and the backend asks for the open's handle once the open has one.
async function openAccount(app) {
  if (await wallet(app, "root.displayedNetwork") !== "signet") {
    await wallet(app, `root.selectNetwork("signet")`);
    await waitUntil(app, `root.displayedNetwork === "signet"`, "signet", 20000);
  }
  if (await wallet(app, "root.nodeSetupNeeded") === true) {
    await click(app, "nodeSetupButton");
    await waitUntil(app, "networkSheet.opened && networkSheet.quick", "the first question");
    await click(app, "quickSetupRecommended");
    await waitUntil(app, "!root.nodeSetupNeeded && !networkSheet.visible", "Node set up", 20000);
  }
  await waitUntil(app, "root.accountEntries.length > 0 && root.walletState === 'no_wallet'", "the accounts", 20000);
  await showWallet(app);
  await wallet(app, "root.pickAccountAt(0)");
  await waitUntil(app, "birthdaySheet.opened", "the first open's question");
  await click(app, "firstOpenOlder");
  await evalOnObject(app, "birthdayUnknown", "checked = true");
  await pressObject(app, "confirmBirthdayButton");
  await waitUntil(app, `root.openHandle !== ""`, "the open waiting for the Signer app", 20000);
}

// An ask the backend made after slow work is opened only if the click that led to it was recent.
// If Basecamp didn't open it, it waits unseen: the view's button asks again from a click.
async function openedOrAskAgain(app, intent, askJson, button) {
  for (let t = 0; t < 16; ++t) {
    if (await chooserShown(app)) break;
    await new Promise((r) => setTimeout(r, 250));
  }
  if (!(await chooserShown(app))) {
    const a = JSON.parse(await wallet(app, `root.backend.${askJson}`));
    if (a.state !== "waiting") throw new Error(`not waiting unseen: ${JSON.stringify(a)}`);
    await showWallet(app);
    await pressObject(app, button);
  }
  await pickProvider(app, intent);
}

test("intents: an open asks wallets.unlock for its handle; Ask again asks once more", async (app) => {
  await answerWith(app, "wallets.unlock", "cancelled");
  await openAccount(app);
  const handle = await wallet(app, "root.openHandle");
  await openedOrAskAgain(app, "wallets.unlock", "openAskJson", "askKeysAgainButton");
  const d = await delivered(app, "wallets.unlock", 2);
  if (JSON.stringify(d.params) !== JSON.stringify({ openHandle: handle })) throw new Error(JSON.stringify(d.params));
  const a = await ended(app, "openAskJson");
  if (a.state !== "cancelled" || a.key !== handle) throw new Error(JSON.stringify(a));
  await expectValue(app, "root.keysNote", "The Signer app was not opened, or was left without a decision. Ask again, or cancel.", "the keys note");
  await answerWith(app, "wallets.unlock", "");
  await showWallet(app);
  await pressObject(app, "askKeysAgainButton");
  await pickProvider(app, "wallets.unlock");
  await delivered(app, "wallets.unlock", 3);
  const b = await ended(app, "openAskJson");
  if (b.state !== "ok" || b.n !== a.n + 1) throw new Error(JSON.stringify(b));
  await expectValue(app, "root.keysNote", "", "no keys note once it went through");
});

// Asked with no click behind it, as after slow work: Basecamp doesn't open it, so it waits unseen.
// The screen still says which app allows it, and Ask again, a click, opens a new ask in its place.
test("intents: an ask Basecamp didn't open waits; the view names the Signer app, and Ask again opens it", async (app) => {
  await answerWith(app, "wallets.unlock", "");
  // Well clear of the last click.
  await new Promise((r) => setTimeout(r, 4000));
  if (await chooserShown(app)) throw new Error("a chooser still up");
  const before = (await deliveries(app)).filter((x) => x.intent === "wallets.unlock").length;
  await wallet(app, "root.askKeys()");
  await new Promise((r) => setTimeout(r, 3000));
  if (await chooserShown(app)) throw new Error("opened without a click");
  const a = JSON.parse(await wallet(app, "root.backend.openAskJson"));
  if (a.state !== "waiting") throw new Error(`not waiting: ${JSON.stringify(a)}`);
  if (await wallet(app, "root.keysNote") !== "") throw new Error("a note for an ask still waiting");
  if (await evalOnObject(app, "keysWaitTitle", "text") !== "Waiting for the Signer app")
    throw new Error("the wait for the Signer app is not on screen");
  if ((await deliveries(app)).filter((x) => x.intent === "wallets.unlock").length !== before) throw new Error("delivered without being opened");
  await showWallet(app);
  await pressObject(app, "askKeysAgainButton");
  await pickProvider(app, "wallets.unlock");
  await delivered(app, "wallets.unlock", before + 1);
  const b = await ended(app, "openAskJson");
  if (b.state !== "ok" || b.n !== a.n + 1) throw new Error(JSON.stringify(b));
  // The stand-in never approves a run's first open: withdraw it.
  await click(app, "cancelOpenButton");
  await waitUntil(app, `root.walletState === "no_wallet" && root.canOpenSelectedAccount`, "the open withdrawn", 30000);
});

// A send of `amount` BTC, reviewed and asked for: once it waits for approval, its handle.
async function startSend(app, amount) {
  await wallet(app, "root.selectTab(1)");
  await evalOnObject(app, "sendRecipientField", `text = "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"`);
  await evalOnObject(app, "sendAmountField", `text = "${amount}"`);
  await waitUntil(app, "root.canReview", "Review on", 20000);
  await click(app, "reviewButton");
  await waitUntil(app, "reviewSheet.opened", "the review");
  await showWallet(app);
  await pressObject(app, "approveInSignerButton");
  await waitUntil(app, `root.sendState === "awaiting_approval" && root.approvalHandle !== ""`, "waiting for the signer", 30000);
  return wallet(app, "root.approvalHandle");
}

// The provider holds the open's ask; the stand-in allows a run's later opens itself, after 4 s.
// The open ended elsewhere, so the backend withdraws the ask, and intents_module refuses the
// provider's late answer.
test("intents: a send waiting for approval asks evm.signing.approve for it", async (app) => {
  await answerWith(app, "wallets.unlock", "hold");
  const unlocks = (await deliveries(app)).filter((x) => x.intent === "wallets.unlock").length;
  await openAccount(app);
  const openHandle = await wallet(app, "root.openHandle");
  await openedOrAskAgain(app, "wallets.unlock", "openAskJson", "askKeysAgainButton");
  await delivered(app, "wallets.unlock", unlocks + 1);
  await waitUntil(app, "root.walletOpen", "the wallet open", 40000);
  const o = await ended(app, "openAskJson");
  if (o.state !== "cancelled" || o.key !== openHandle) throw new Error(`the open's ask: ${JSON.stringify(o)}`);
  await releaseRefused(app, "wallets.unlock");
  await waitUntil(app, `root.syncState(root.status) === "synced" || root.needsBirthday`, "the wallet synced", 60000);
  await answerWith(app, "evm.signing.approve", "timeout");
  const handle = await startSend(app, "0.0003");
  if (await wallet(app, `root.sendState === "awaiting_approval"`) !== true) throw new Error("no approval on screen");
  await openedOrAskAgain(app, "evm.signing.approve", "signingAskJson", "askSignerButton");
  const d = await delivered(app, "evm.signing.approve", 1);
  if (JSON.stringify(d.params) !== JSON.stringify({ handle })) throw new Error(JSON.stringify(d.params));
  await ended(app, "signingAskJson");
  await expectValue(app, "root.signerNote", "The signer app did not answer. Open it again, or cancel the send.", "the signer note");
  await answerWith(app, "evm.signing.approve", "");
  await showWallet(app);
  await pressObject(app, "askSignerButton");
  await pickProvider(app, "evm.signing.approve");
  await delivered(app, "evm.signing.approve", 2);
  if ((await ended(app, "signingAskJson")).state !== "ok") throw new Error("not ok");
  await expectValue(app, "root.signerNote", "", "no signer note once it went through");
  await click(app, "cancelSendButton");
  await waitUntil(app, "root.sendSettled", "the send cancelled", 30000);
  await click(app, "doneSendButton");
});

// Cancelled here while the provider still holds its ask: the backend withdraws the ask, and
// intents_module refuses the provider's late answer. 0.0005 BTC waits 8 s for approval at the stand-in.
test("intents: a send cancelled while its approval is asked for withdraws the ask", async (app) => {
  await answerWith(app, "evm.signing.approve", "hold");
  const asked = (await deliveries(app)).filter((x) => x.intent === "evm.signing.approve").length;
  const handle = await startSend(app, "0.0005");
  await openedOrAskAgain(app, "evm.signing.approve", "signingAskJson", "askSignerButton");
  await delivered(app, "evm.signing.approve", asked + 1);
  await click(app, "cancelSendButton");
  await waitUntil(app, "root.sendSettled", "the send cancelled", 30000);
  const a = await ended(app, "signingAskJson");
  if (a.state !== "cancelled" || a.key !== handle) throw new Error(JSON.stringify(a));
  await expectValue(app, "root.signerNote", "", "no signer note for a send that ended");
  await releaseRefused(app, "evm.signing.approve");
  await click(app, "doneSendButton");
});

run();
