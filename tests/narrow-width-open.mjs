// At a phone's width, with a wallet open, every tab fits: nothing passes the view's right edge or
// the edge of the bordered box it sits in, with every banner shown, a label being edited, a send
// typed, every activity row opened and the descriptors shown. Every sheet (the review at each of its
// stages, speed up, forget, the birthday, the gap limit, the descriptors and Network) is a sheet
// across the bottom and fits, and the amount's unit dropdown is a sheet in a phone-wide window.
// Widened again: no sheets. The wallet opens as the doctests open it, against their stand-ins
// (doctests/fixture-backend, which `nix run .#ui-tests` installs), on signet: Node is set up, the
// first open is withdrawn and the second approved. That takes bitcoin_wallet_backend's custodian
// calls. Every test file shares one window, so this narrows the view itself.
import { resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const PHONE = 290;
const DESKTOP = 1100;
const SHEETS = ["reviewSheet", "speedUpSheet", "forgetSheet", "birthdaySheet", "gapLimitSheet", "descriptorsSheet", "networkSheet"];

async function evalOnObject(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(`${objectName}: ${expression}: ${res.error}`);
  return res.result;
}
const evalOn = (app, expression) => evalOnObject(app, "bitcoinWalletRoot", expression);
const click = (app, objectName) => evalOnObject(app, objectName, "clicked()");

async function waitUntil(app, expression, description, timeout = 10000) {
  let last;
  await app.waitFor(async () => {
    last = await evalOn(app, expression);
    if (last !== true) throw new Error(`not yet: ${expression} (${last})`);
  }, { timeout, interval: 250, description });
}

const setWidth = (app, width) => evalOn(app, width ? `root.anchors.fill = undefined; root.width = ${width}`
                                                   : "root.anchors.fill = root.parent");

const PAST_THE_EDGE = `(function () {
  var out = [];
  function name(it) { return (it.objectName ? it.objectName + " " : "") + String(it).replace(/\\(0x.*$/, "").replace(/_QMLTYPE_\\d+/, ""); }
  function bordered(it) {
    if (it.border !== undefined && it.border !== null && it.border.width > 0) return true;
    var bg = it.background;
    return !!bg && bg.border !== undefined && bg.border !== null && bg.border.width > 0;
  }
  function walk(it, base, limit, box) {
    if (!it || !it.visible || it.width <= 0) return;
    var right = it.mapToItem(base, 0, 0).x + it.width;
    if (right > limit + 1) { out.push(name(it) + " to " + Math.round(right) + " past " + box + " at " + Math.round(limit)); return; }
    if (it.objectName === "walletTabs") return;
    if (it.contentWidth !== undefined && it.flickableDirection !== undefined && it.contentWidth > it.width + 1) {
      out.push(name(it) + " scrolls sideways"); return;
    }
    // A text whose box fits can still paint past it: neither wrapped nor elided, nor clipped.
    if (it.elide !== undefined && it.cursorPosition === undefined && it.text !== "" && !it.clip
        && it.elide === Text.ElideNone && it.contentWidth > it.width + 1) {
      out.push(name(it) + " '" + String(it.text).slice(0, 40) + "' paints " + Math.round(it.contentWidth) + " in " + Math.round(it.width)); return;
    }
    var inBox = bordered(it);
    for (var i = 0; i < it.children.length; i++) walk(it.children[i], base, inBox ? right : limit, inBox ? name(it) : box);
  }
  walk(root, root, root.width, "the view");
  var kids = root.Window.window.contentItem.children;
  for (var k = 0; k < kids.length; k++) {
    if (String(kids[k]).indexOf("QQuickOverlay") !== 0) continue;
    var popups = kids[k].children;
    for (var j = 0; j < popups.length; j++) {
      var p = popups[j];
      if (!p.visible || p.width <= 0 || p.opacity === 0) continue;
      for (var c = 0; c < p.children.length; c++) walk(p.children[c], p, p.width, "popup " + name(p));
    }
  }
  return JSON.stringify(out);
})()`;

async function nothingPastTheEdge(app, what) {
  let past = [];
  await app.waitFor(async () => {
    past = JSON.parse(await evalOn(app, PAST_THE_EDGE));
    if (past.length) throw new Error(past.join(", "));
  }, { timeout: 5000, interval: 250, description: `${what} inside the view` });
}

async function isSheet(app, dialog, sheet) {
  await waitUntil(app, `${dialog}.opened`, `${dialog} open`);
  const got = await evalOn(app, `${dialog}.sheet`);
  const width = await evalOn(app, `${dialog}.width`);
  const view = await evalOn(app, "root.width");
  if (got !== sheet) throw new Error(`${dialog}: sheet ${got} in a ${view} px view`);
  if (width > view + 1) throw new Error(`${dialog}: ${width} px wide in a ${view} px view`);
}
async function closed(app, dialog) {
  await evalOn(app, `${dialog}.close()`);
  await waitUntil(app, `!${dialog}.visible`, `${dialog} closed`);
}

async function dropdownIsSheet(app, objectName, overlayWidth, sheet) {
  const full = await evalOnObject(app, objectName, "Overlay.overlay.width");
  if (overlayWidth) await evalOnObject(app, objectName, `Overlay.overlay.width = ${overlayWidth}`);
  try {
    await evalOnObject(app, objectName, "popup.open()");
    await app.waitFor(async () => {
      if (await evalOnObject(app, objectName, "popup.opened") !== true) throw new Error("not open");
    }, { timeout: 5000, interval: 100, description: `${objectName} open` });
    const got = await evalOnObject(app, objectName, "sheet");
    if (got !== sheet) throw new Error(`${objectName}: sheet ${got}`);
  } finally {
    await evalOnObject(app, objectName, "popup.close()");
    if (overlayWidth) await evalOnObject(app, objectName, `Overlay.overlay.width = ${full}`);
  }
}

// Node's recommended setup, saved: a custodian call to bitcoin_wallet_backend. Its refusal ends here.
async function saveNodeSetup(app) {
  await click(app, "nodeSetupButton");
  await waitUntil(app, "networkSheet.opened && networkSheet.quick", "the first question");
  await click(app, "quickSetupRecommended");
  await app.waitFor(async () => {
    const note = await evalOn(app, "root.nodeSetupNote");
    if (note) throw new Error(`bitcoin_wallet_backend refused the setup: ${note}`);
    if (await evalOn(app, "!root.nodeSetupNeeded && !networkSheet.visible") !== true) throw new Error("not saved yet");
  }, { timeout: 20000, interval: 250, description: "Node set up" });
}

async function openWithoutBirthday(app) {
  await evalOn(app, "root.pickAccountAt(0)");
  await waitUntil(app, "birthdaySheet.opened", "the first open's question");
  await click(app, "firstOpenOlder");
  await evalOnObject(app, "birthdayUnknown", "checked = true");
  await click(app, "confirmBirthdayButton");
}

test("open: Node set up on signet and an account open", async (app) => {
  await waitUntil(app, "root.ready && root.walletState === 'no_wallet' && root.nodeSetupNeeded", "the open page", 60000);
  await saveNodeSetup(app);
  await evalOn(app, `root.selectNetwork("signet")`);
  await waitUntil(app, `root.displayedNetwork === "signet" && root.nodeSetupNeeded`, "signet", 20000);
  await saveNodeSetup(app);
  await waitUntil(app, "root.accountEntries.length > 0", "signet's accounts", 20000);
  // The stand-in never approves a run's first open: withdraw it, and open again.
  await openWithoutBirthday(app);
  await waitUntil(app, `root.openHandle !== ""`, "the open waiting for the keys", 20000);
  await click(app, "cancelOpenButton");
  await waitUntil(app, `root.walletState === "no_wallet" && root.canOpenSelectedAccount`, "the open withdrawn", 30000);
  await openWithoutBirthday(app);
  await waitUntil(app, "root.walletOpen", "the wallet open", 40000);
  await waitUntil(app, `root.syncState(root.status) === "synced" || root.needsBirthday`, "the wallet synced", 60000);
});

test("open: at a phone's width Balance fits, with every banner", async (app) => {
  await setWidth(app, PHONE);
  await evalOn(app, "root.selectTab(0)");
  await nothingPastTheEdge(app, "Balance");
  const banners = ["errorNotice", "unavailableNotice", "torConnectionNotice", "authoritySuspectBanner", "uncheckedBanner",
                   "alertBanner", "sendUnknownBanner", "sendWaitingBanner", "localNodeIdleNotice", "prunedGapNotice"];
  try {
    for (const b of banners) await evalOnObject(app, b, "shown = true");
    await nothingPastTheEdge(app, "Balance with every banner");
  } finally {
    for (const b of banners) await evalOnObject(app, b, "shown = false");
  }
});

test("open: Receive fits, with a label being edited", async (app) => {
  await evalOn(app, "root.selectTab(2)");
  await waitUntil(app, "root.addressesRead", "the addresses", 20000);
  await evalOnObject(app, "receiveAmountField", `text = "0.0015"`);
  await waitUntil(app, `(root.receive.uri || "").indexOf("amount=") > 0`, "the payment request", 10000);
  await evalOn(app, "root.editLabel(root.unusedRows[0])");
  await nothingPastTheEdge(app, "Receive");
  await evalOn(app, "root.labelIndex = -1");
});

test("open: Send fits, and its unit dropdown is a sheet in a phone-wide window", async (app) => {
  await evalOn(app, "root.selectTab(1)");
  await evalOnObject(app, "sendRecipientField", `text = "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"`);
  await evalOnObject(app, "sendAmountField", `text = "0.0003"`);
  await waitUntil(app, "root.canReview", "Review on", 20000);
  await evalOn(app, `root.feeChoice = "custom"`);
  await nothingPastTheEdge(app, "Send");
  await evalOn(app, `root.feeChoice = "normal"`);
  await dropdownIsSheet(app, "amountUnitBox", 360, true);
});

test("open: the review is a sheet at each of its stages, and fits", async (app) => {
  await click(app, "reviewButton");
  await isSheet(app, "reviewSheet", true);
  await nothingPastTheEdge(app, "the review");
  await click(app, "approveInSignerButton");
  await waitUntil(app, `root.sendState === "awaiting_approval"`, "waiting for the signer", 30000);
  await nothingPastTheEdge(app, "the review, waiting for the signer");
  await click(app, "cancelSendButton");
  await waitUntil(app, "root.sendSettled", "the send cancelled", 30000);
  await nothingPastTheEdge(app, "the cancelled send");
  await click(app, "doneSendButton");
  await waitUntil(app, "!reviewSheet.visible", "the review closed");
});

test("open: Activity fits with every row open, and speed up and forget are sheets", async (app) => {
  await evalOn(app, "root.selectTab(3)");
  await waitUntil(app, "root.historyRead && root.historyRows.length > 0", "the activity", 20000);
  await nothingPastTheEdge(app, "Activity");
  const ids = JSON.parse(await evalOn(app, "JSON.stringify(root.historyRows.map(function (r) { return r.txid }))"));
  for (const id of ids) {
    await evalOn(app, `root.openTx = ${JSON.stringify(id)}`);
    await nothingPastTheEdge(app, `transaction ${id.slice(0, 8)}…`);
  }
  await evalOn(app, `root.openTx = ""`);
  await evalOn(app, "speedUpSheet.ask(root.historyRows[0])");
  await isSheet(app, "speedUpSheet", true);
  await nothingPastTheEdge(app, "speed up");
  await closed(app, "speedUpSheet");
  await evalOn(app, "forgetSheet.open()");
  await isSheet(app, "forgetSheet", true);
  await nothingPastTheEdge(app, "forget");
  await closed(app, "forgetSheet");
});

test("open: Settings fits, its sheets too, and the descriptors shown", async (app) => {
  await evalOn(app, "root.selectTab(4)");
  await nothingPastTheEdge(app, "Settings");
  await evalOnObject(app, "gapLimitField", `text = "30"`);
  await click(app, "gapLimitButton");
  await isSheet(app, "gapLimitSheet", true);
  await nothingPastTheEdge(app, "the gap limit's question");
  await closed(app, "gapLimitSheet");
  await evalOnObject(app, "gapLimitField", `text = ""`);
  await evalOn(app, "birthdaySheet.open()");
  await isSheet(app, "birthdaySheet", true);
  await nothingPastTheEdge(app, "the birthday");
  await closed(app, "birthdaySheet");
  await click(app, "showDescriptorsButton");
  await isSheet(app, "descriptorsSheet", true);
  await nothingPastTheEdge(app, "the descriptors' warning");
  await click(app, "confirmDescriptorsButton");
  await waitUntil(app, "root.shownDescriptors !== null", "the descriptors", 15000);
  await nothingPastTheEdge(app, "Settings with the descriptors");
  await click(app, "networkChip");
  await isSheet(app, "networkSheet", true);
  await nothingPastTheEdge(app, "Network, with the wallet open");
  await closed(app, "networkSheet");
});

test("open: widened again, no sheets, and every tab fits", async (app) => {
  await setWidth(app, DESKTOP);
  for (let tab = 0; tab < 5; ++tab) {
    await evalOn(app, `root.selectTab(${tab})`);
    await nothingPastTheEdge(app, `tab ${tab}`);
  }
  for (const s of SHEETS) {
    await evalOn(app, `${s}.open()`);
    await isSheet(app, s, false);
    await closed(app, s);
  }
  await evalOn(app, "root.selectTab(1)");
  await dropdownIsSheet(app, "amountUnitBox", 0, false);
  await setWidth(app, 0);
});

// On a desktop a receive address in the list is cut in the middle at 300 px, as before.
test("open: on a desktop a listed receive address keeps its width", async (app) => {
  await evalOn(app, "root.selectTab(2)");
  let got = "";
  await app.waitFor(async () => {
    got = await evalOnObject(app, "receiveRowAddress_0", "JSON.stringify({ w: Math.round(width), full: Math.ceil(implicitWidth), cut: truncated })");
    const r = JSON.parse(got);
    if (r.full <= 300) throw new Error(`the address needs only ${r.full} px: ${got}`);
    if (r.w > 300 || !r.cut) throw new Error(`the address is not cut at 300 px: ${got}`);
  }, { timeout: 10000, interval: 250, description: "the first receive address" });
});

run();
