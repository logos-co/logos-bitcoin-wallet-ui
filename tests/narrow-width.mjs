// At a phone's width, the screens before a wallet opens fit: nothing passes the view's right edge
// or the edge of the bordered box it sits in. The header's picker and network chip go under the
// title; the account dropdown is a sheet in a phone-wide window; the Network sheet, from its first
// question to every setting under Customise and Advanced, is a sheet across the bottom and fits;
// the notices the page can show fit with their buttons. Widened again: the desktop layout, and no
// sheets; a choice answers taps on itself, not on the rest of its line. Every test file shares one
// window, so this narrows the view itself.
// tests/narrow-width-open.mjs does the same with a wallet open. Run with `nix run .#ui-tests`.
import { resolve } from "node:path";

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

// What the app gets in a 390 px window beside Basecamp's sidebar.
const PHONE = 290;
const DESKTOP = 1100;

async function evalOnObject(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(`${objectName}: ${expression}: ${res.error}`);
  return res.result;
}
// Evaluated in the context of the view's root, so its ids resolve.
const evalOn = (app, expression) => evalOnObject(app, "bitcoinWalletRoot", expression);

async function waitUntil(app, expression, description, timeout = 10000) {
  let last;
  await app.waitFor(async () => {
    last = await evalOn(app, expression);
    if (last !== true) throw new Error(`not yet: ${expression} (${last})`);
  }, { timeout, interval: 250, description });
}

// The view fills Basecamp's page: let go of that to narrow it, and take it again to widen it.
const setWidth = (app, width) => evalOn(app, width ? `root.anchors.fill = undefined; root.width = ${width}`
                                                   : "root.anchors.fill = root.parent");

// The outermost visible items whose right edge passes the view's, or the right edge of the bordered
// box they sit in (a card, a notice, a field), and the same inside every open popup. The tab bar
// is the design system's and scrolls its tabs; a list that scrolls sideways is said, not entered.
// A text that paints past its own box, neither wrapped, elided nor clipped, is said too.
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

// A dialog is a sheet no wider than the view, or centred and not one, as asked.
async function isSheet(app, dialog, sheet) {
  await waitUntil(app, `${dialog}.opened`, `${dialog} open`);
  const got = await evalOn(app, `${dialog}.sheet`);
  const width = await evalOn(app, `${dialog}.width`);
  const view = await evalOn(app, "root.width");
  if (got !== sheet) throw new Error(`${dialog}: sheet ${got} in a ${view} px view`);
  if (width > view + 1) throw new Error(`${dialog}: ${width} px wide in a ${view} px view`);
}

// A dropdown measures its window's overlay, so that is what is narrowed here.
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

test("narrow width: the view comes up asking for Node to be set up, with accounts listed", async (app) => {
  await waitUntil(app, "root.ready && root.walletState === 'no_wallet' && root.nodeSetupNeeded", "the open page", 60000);
  await waitUntil(app, "root.accountEntries.length > 0", "the accounts", 30000);
});

test("narrow width: at a phone's width the page fits, the picker and chip under the title", async (app) => {
  await setWidth(app, PHONE);
  await nothingPastTheEdge(app, "the open page");
  await waitUntil(app, "header.wrapped", "the picker under the title");
});

test("narrow width: the account dropdown is a sheet in a phone-wide window", async (app) => {
  await dropdownIsSheet(app, "accountPicker", 360, true);
});

// Shown here whatever the state, each with every button it can have: their bindings go, which no
// later test reads.
const NOTICES = ["errorNotice", "torConnectionNotice", "unavailableNotice", "authoritySuspectBanner", "uncheckedBanner",
                 "alertBanner", "sendUnknownBanner", "sendWaitingBanner"];
test("narrow width: the page's notices fit with their buttons", async (app) => {
  try {
    for (const n of NOTICES) await evalOnObject(app, n, "shown = true");
    await evalOnObject(app, "errorNotice", `message = "network: the wallet backend did not answer: timed out after 15 s while reading source_health"`);
    await evalOnObject(app, "retryTorButton", "visible = true");
    await evalOnObject(app, "manageTorButton", "visible = true");
    await nothingPastTheEdge(app, "every notice");
  } finally {
    for (const n of NOTICES) await evalOnObject(app, n, "shown = false");
  }
});

test("narrow width: the Network sheet's first question is a sheet, and fits", async (app) => {
  await evalOnObject(app, "nodeSetupButton", "clicked()");
  await waitUntil(app, "networkSheet.quick", "the first question");
  await isSheet(app, "networkSheet", true);
  await nothingPastTheEdge(app, "the first question");
  // It answers with its own buttons: no empty footer band under them.
  if (await evalOn(app, "networkSheet.footer.visible") !== false) throw new Error("the first question keeps an empty footer");
});

test("narrow width: every setting under Customise and Advanced fits", async (app) => {
  await evalOnObject(app, "quickSetupCustomise", "clicked()");
  await waitUntil(app, "!networkSheet.quick && root.sourcesRead", "the full settings", 30000);
  await waitUntil(app, "networkSheet.footer.visible && networkSheet.doneButton.visible", "Save in the footer");
  await nothingPastTheEdge(app, "the settings");
  await evalOnObject(app, "advancedSourcesButton", "clicked()");
  await evalOnObject(app, "feeServersButton", "clicked()");
  await evalOn(app, `root.expandedSources = root.sourceList.map(function (s) { return s.id })`);
  await nothingPastTheEdge(app, "every source's details");
  // Your own node, at an address: its form. Chosen here, saved or not.
  await evalOn(app, `root.chainPicked = "node"; root.nodePlacePicked = "rpc"`);
  await nothingPastTheEdge(app, "your own node's form");
  await evalOn(app, `root.nodePlacePicked = "local"`);
  await nothingPastTheEdge(app, "the node in Logos");
  await longNoteScrolls(app);
  await evalOn(app, `root.chainPicked = ""; root.nodePlacePicked = ""; networkSheet.close()`);
});

// A choice's note behind its "i" is in its dialog's scrolling body: on a short phone, a sheet that
// fits the screen and scrolls to the note's end. The dialog centres on the window's overlay, so
// that is what is made phone-sized.
async function longNoteScrolls(app) {
  const size = JSON.parse(await evalOnObject(app, "ownNodeInfo", "JSON.stringify({ w: Overlay.overlay.width, h: Overlay.overlay.height })"));
  await evalOnObject(app, "ownNodeInfo", "Overlay.overlay.width = 360; Overlay.overlay.height = 420");
  try {
    await evalOnObject(app, "ownNodeInfo", "open()");
    let got = "";
    await app.waitFor(async () => {
      got = await evalOnObject(app, "ownNodeInfo", `JSON.stringify((function () {
        var dlg = dialogItem, scroller = dlg.scrollViewItem, note = null;
        function find(it) {
          if (!it || note) return;
          if (it.objectName === "ownNodeNote") { note = it; return; }
          for (var i = 0; i < it.children.length; i++) find(it.children[i]);
          if (it.contentItem && it.contentItem !== it) find(it.contentItem);
        }
        find(scroller);
        return { opened: dlg.opened, sheet: dlg.sheet, inBody: note !== null && note.text.length > 400,
                 bottom: Math.round(dlg.y + dlg.height), screen: Math.round(dlg.parent.height),
                 reach: note ? Math.round(note.mapToItem(scroller.contentItem, 0, 0).y + note.height) : -1,
                 content: Math.round(scroller.contentHeight) };
      })())`);
      const r = JSON.parse(got);
      if (!r.opened || !r.sheet) throw new Error(got);
      if (!r.inBody) throw new Error(`the note is not in the dialog's scrolling body: ${got}`);
      if (r.bottom > r.screen + 1) throw new Error(`the sheet passes the screen's bottom: ${got}`);
      if (r.reach > r.content + 1) throw new Error(`the note's end can't be scrolled to: ${got}`);
    }, { timeout: 5000, interval: 250, description: "the long note in a scrolling sheet" });
    await evalOnObject(app, "ownNodeInfo", "close()");
  } finally {
    await evalOnObject(app, "ownNodeInfo", `Overlay.overlay.width = ${size.w}; Overlay.overlay.height = ${size.h}`);
  }
}

test("narrow width: the help dialogs fit", async (app) => {
  for (const b of ["walletHelp"]) {
    await evalOnObject(app, b, "open()");
    await app.waitFor(async () => {
      if (await evalOnObject(app, b, "opened") !== true) throw new Error("not open");
    }, { timeout: 5000, interval: 100, description: `${b}'s dialog` });
    await nothingPastTheEdge(app, `${b}'s dialog`);
    await evalOnObject(app, b, "close()");
  }
});

test("narrow width: widened again, the desktop layout, and no sheets", async (app) => {
  await setWidth(app, DESKTOP);
  await nothingPastTheEdge(app, "the open page");
  await waitUntil(app, "!header.wrapped", "the picker beside the title");
  await evalOnObject(app, "networkChip", "clicked()");
  await isSheet(app, "networkSheet", false);
  await evalOn(app, "networkSheet.close()");
  await dropdownIsSheet(app, "accountPicker", 0, false);
  await setWidth(app, 0);
});

// The Network sheet with every setting, on a desktop-wide view.
async function fullNetworkSheet(app) {
  await evalOnObject(app, "networkChip", "clicked()");
  await waitUntil(app, "networkSheet.opened", "the Network sheet");
  if (await evalOn(app, "networkSheet.quick") === true) await evalOnObject(app, "quickSetupCustomise", "clicked()");
  await waitUntil(app, "!networkSheet.quick && root.sourcesRead", "the full settings", 30000);
}
const boxOf = async (app, name) => JSON.parse(await evalOnObject(app, name,
  "(function () { var p = mapToItem(null, 0, 0); return JSON.stringify({ x: p.x, y: p.y, w: width, h: height, v: visible }) })()"));

// A layout stretches a choice across its line: a choice answers taps on itself only, and a tap on
// the empty rest of the line picks nothing.
test("desktop: a tap beside Public sources, on the empty rest of its line, picks nothing", async (app) => {
  await fullNetworkSheet(app);
  try {
    await evalOn(app, `root.chainPicked = "node"`);
    // In view first: a click lands where the choice is drawn, and the sheet's body scrolls.
    await evalOnObject(app, "chainChoice_public", `(function () {
      var me = null, kids = parent.children;
      for (var i = 0; i < kids.length; i++) if (kids[i].objectName === "chainChoice_public") me = kids[i];
      Theme.scrollIntoView(me, networkSheet.scrollViewItem);
      return me !== null;
    })()`);
    // A probe over the line past the choice's text and its "i", short of the line's end, on top of
    // the line (the sheet is in the window's overlay): a click at its centre reaches whatever is
    // under it, as a person's tap would.
    // The line is the column the option sits in; the probe goes on the nearest item that is no
    // layout, so nothing moves it.
    const line = await evalOnObject(app, "chainChoice_public", `(function () {
      var row = parent; while (row && row.objectName !== "publicOption") row = row.parent;
      var column = row.parent, host = column;
      while (host && /^QQuick(Row|Column|Grid)Layout/.test(String(host))) host = host.parent;
      var p = mapToItem(host, 0, 0);
      var from = p.x + Math.ceil(implicitWidth) + 64, to = column.mapToItem(host, column.width, 0).x - 40;
      var probe = Qt.createQmlObject('import QtQuick; Item { objectName: "publicLineProbe" }', host, "publicLineProbe");
      probe.x = from; probe.y = p.y; probe.z = 1000; probe.width = Math.max(0, to - from); probe.height = height;
      return JSON.stringify({ choice: Math.round(width), text: Math.ceil(implicitWidth), line: Math.round(column.width), probe: Math.round(probe.width) });
    })()`);
    if (JSON.parse(line).probe < 80) throw new Error(`no empty rest of the line to tap: ${line}`);
    const probe = ((await app.findByProperty("objectName", "publicLineProbe")).matches ?? [])[0];
    await app.inspector.send("click", { objectId: probe.id });
    await new Promise((r) => setTimeout(r, 500));
    if (await evalOn(app, "root.chainPicked") !== "node") throw new Error(`a tap beside the choice picked Public sources: ${line}`);
    // The choice itself still picks it.
    const choice = ((await app.findByProperty("objectName", "chainChoice_public")).matches ?? [])[0];
    await app.inspector.send("click", { objectId: choice.id });
    await waitUntil(app, `root.chainPicked === "public"`, "Public sources picked by its choice", 3000);
  } finally {
    const probes = (await app.findByProperty("objectName", "publicLineProbe")).matches ?? [];
    for (const p of probes) await app.inspector.send("evaluate", { objectId: p.id, expression: "destroy(); true" });
    await evalOn(app, `root.chainPicked = ""; root.nodePlacePicked = ""; networkSheet.close()`);
  }
});

// On a desktop a choice's tag and "i" sit right after its label, as before the phone-width work.
test("desktop: a choice's tag and its i sit right after its label", async (app) => {
  await fullNetworkSheet(app);
  try {
    const lines = [["chainChoice_node", "ownNodeBadge", "ownNodeInfo"],
                   ["torUse_identifying", "torUse_recommended_identifying", "torUse_info_identifying"],
                   ["whichTor_builtIn", "torBadge", "manageTorLink"]];
    let checked = 0;
    for (const parts of lines) {
      const boxes = [];
      for (const n of parts) boxes.push(await boxOf(app, n));
      const shown = boxes.map((b, k) => [parts[k], b]).filter(([, b]) => b.v);
      for (let k = 1; k < shown.length; ++k) {
        const [a, pa] = shown[k - 1], [b, pb] = shown[k];
        const gap = pb.x - (pa.x + pa.w);
        if (gap < 0 || gap > 16 || Math.abs((pb.y + pb.h / 2) - (pa.y + pa.h / 2)) > pa.h)
          throw new Error(`${b} is not right after ${a}: ${JSON.stringify({ [a]: pa, [b]: pb })}`);
        ++checked;
      }
    }
    if (checked < 4) throw new Error(`only ${checked} pairs shown`);
  } finally {
    await evalOn(app, "networkSheet.close()");
  }
});

// The help on public sources kept its height: 540 px of text in a tall window, scrolling.
test("desktop: the help on public sources keeps its height", async (app) => {
  await fullNetworkSheet(app);
  try {
    await evalOnObject(app, "operatorsInfo", "open()");
    let got = "";
    await app.waitFor(async () => {
      const h = await evalOnObject(app, "sourceHelpScroll", "Math.round(height)");
      got = JSON.stringify({ h, want: await evalOn(app, "Math.max(120, Math.min(540, root.height - 180))") });
      const r = JSON.parse(got);
      if (Math.abs(r.h - r.want) > 1) throw new Error(got);
    }, { timeout: 5000, interval: 250, description: "the help's height" });
    await evalOnObject(app, "operatorsInfo", "close()");
  } finally {
    await evalOn(app, "networkSheet.close()");
  }
});

run();
