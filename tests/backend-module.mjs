// The backend runs as the core module bitcoin_wallet_ui_backend ("backend": "module"): it is
// loaded and restricted to this app, it reaches bitcoin_wallet_backend and signer_manager_module
// (the doctests' stand-ins, which `nix run .#ui-tests` installs beside the app), and the view's
// intents still go out on Basecamp's QML path. Run with `nix run .#ui-tests`.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const APP = "bitcoin_wallet_ui";
const BACKEND = `${APP}_backend`;

function sessionLog() {
  const logs = join(process.env.BASECAMP_TEST_USER_DIR, "logs");
  const file = readdirSync(logs).filter((f) => /^basecamp_.*\.log$/.test(f)).sort().pop();
  if (!file) throw new Error(`no session log in ${logs}`);
  return readFileSync(join(logs, file), "utf8");
}

// Evaluated in the context of the view's root, so its ids resolve.
async function evalOn(app, expression) {
  const match = ((await app.findByProperty("objectName", "bitcoinWalletRoot")).matches ?? [])[0];
  if (!match) throw new Error("no bitcoinWalletRoot");
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(`${expression}: ${res.error}`);
  return res.result;
}

async function waitForValue(app, expression, expected, description, timeout = 15000) {
  let last;
  await app.waitFor(async () => {
    last = await evalOn(app, expression);
    if (last !== expected) throw new Error(`${expression}: ${JSON.stringify(last)}`);
  }, { timeout, interval: 250, description });
}

test("backend module: the view shows what bitcoin_wallet_backend answers", async (app) => {
  await waitForValue(app, "root.ready && root.statusRead && root.walletState", "no_wallet",
    "the backend to read the wallet's state", 60000);
});

test("backend module: signer_manager_module's accounts reach the view", async (app) => {
  await waitForValue(app, "root.accountsRead && root.accounts.length > 0", true, "the accounts", 30000);
});

test("backend module: loaded as a core module, restricted to the app", async () => {
  const log = sessionLog();
  const restricted = log.indexOf(`Restricted ${BACKEND} to ${APP}`);
  const loaded = log.indexOf(`Module loaded: ${BACKEND}`);
  if (restricted < 0) throw new Error("no restriction line in the session log");
  if (loaded < 0) throw new Error("no load line for the backend in the session log");
  if (restricted > loaded) throw new Error("the backend was loaded before its restriction");
});

test("backend module: no ui-host deprecation for the app", async () => {
  const hit = sessionLog().split("\n").find((l) => l.includes("DEPRECATED") && l.includes(APP));
  if (hit) throw new Error(`deprecation logged: ${hit}`);
});

test("backend module: no stopped panel", async (app) => {
  const res = await app.findByProperty("objectName", "appStopped.root");
  const shown = (res.matches ?? []).filter((m) => m.visible !== false);
  if (shown.length) throw new Error("the app's stopped panel is shown");
});

// Two clients for one dependency each mint a token, and the dependency keeps
// one per caller: the other's calls are refused.
test("backend module: no call refused for a stale token", async () => {
  const hit = sessionLog().split("\n").find((l) => /auth token not recognized|rejecting unauthorized call/.test(l));
  if (hit) throw new Error(`refused: ${hit}`);
});

// The view asks for its intents on Basecamp's QML path, where their released providers answer.
// None is installed here, so Basecamp answers unavailable, and the view says so.
test("backend module: the view's intents still go out on the QML path", async (app) => {
  await evalOn(app, "root.manageNode()");
  await waitForValue(app, "root.nodeAppNote", "The Bitcoin Node app is not installed.", "bitcoin.node.configure's answer");
  await evalOn(app, "root.manageTor()");
  await waitForValue(app, "root.torNote", "The Tor app is not installed.", "tor.manage's answer");
});

// bitcoin_wallet_backend lets only its custodians switch networks, open and close wallets and
// change sources, and knows them by caller name: by default bitcoin_wallet_ui_backend, this
// backend (logos-bitcoin-wallet-backend rust-lib/src/gate.rs, DEFAULT_CUSTODIAN; the stand-in
// keeps the same gate). 0.2.0's knew only bitcoin_wallet_ui, the name the backend had in ui-host.
test("backend module: bitcoin_wallet_backend takes the app's custodian calls", async (app) => {
  await evalOn(app, `root.backend.setActiveNetwork("signet")`);
  let sw = {};
  await app.waitFor(async () => {
    sw = JSON.parse((await evalOn(app, "root.backend.switchJson")) || "{}");
    if (sw.network !== "signet") throw new Error(JSON.stringify(sw));
  }, { timeout: 15000, interval: 250, description: "the switch's answer" });
  if (sw.state === "refused") throw new Error(`set_active_network refused: ${sw.error || sw.code}`);
  await waitForValue(app, "root.activeNetwork", "signet", "signet active");
});

// Sending payments under Your own node (set_local_sends) is a custodian call too, and the stand-in
// takes it as the real backend does.
test("backend module: Sending payments takes the app's pick", async (app) => {
  await waitForValue(app, "root.localSends", "servers", "the route before any pick", 20000);
  await evalOn(app, `root.networkCall(root.backend.setLocalSends("node"), "sends")`);
  await waitForValue(app, "root.localSends", "node", "the pick taken");
  const note = await evalOn(app, "root.networkNote");
  if (note) throw new Error(`set_local_sends refused: ${note}`);
});

run();
