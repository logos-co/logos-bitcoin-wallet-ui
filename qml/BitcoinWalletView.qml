import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Logos.Controls
import Logos.Icons
import Logos.Layouts
import Logos.Theme
import "accountkit" as Accounts
import "accountkit/roster.js" as Roster
import "errors.js" as Errors

// The Bitcoin wallet: "Open a wallet", allowed in the Signer app, then Home, Send, Receive, Activity
// and Settings. No password field. Strings this view did not author render as PlainText.
Item {
    id: root
    objectName: "bitcoinWalletRoot"
    anchors.fill: parent

    Rectangle { anchors.fill: parent; color: Theme.palette.background }

    // The tabs' content column, capped and centred like the Ethereum, Keycard and Signer apps'.
    readonly property int columnWidth: 560
    // The account picker's width beside the title.
    readonly property int pickerWidth: 320
    // The design system's nested tokens, held as values: qmllint knows them only as QObjects.
    readonly property var radioTokens: Theme.controls.radio
    readonly property var itemLayoutTokens: Theme.layouts.itemLayout
    // What sits under a radio button's label starts where the label does.
    readonly property real choiceIndent: Theme.spacing.tiny + radioTokens.indicatorSize + Theme.spacing.small

    readonly property var backend: logos.module("bitcoin_wallet_ui")
    property bool ready: false

    Connections {
        target: logos
        function onViewModuleReadyChanged(moduleName, isReady) {
            if (moduleName === "bitcoin_wallet_ui") root.ready = isReady && root.backend !== null
        }
    }
    Component.onCompleted: root.ready = root.backend !== null && logos.isViewModuleReady("bitcoin_wallet_ui")

    function j(t, fb) { try { return JSON.parse(t && t.length ? t : fb) } catch (e) { return JSON.parse(fb) } }

    // ---- one error, one place ----
    // sendError and lastError stay set until the next action or success, and switchJson keeps the
    // last refusal. A sheet takes its own call's failure as that call answers and shows it itself;
    // the page's lines show only what the page did: never while a sheet is up, never an error
    // already on screen when a sheet opened or the tab changed, and never one a sheet showed.
    readonly property bool sheetUp: reviewSheet.visible || speedUpSheet.visible || birthdaySheet.visible || networkSheet.visible
                                    || forgetSheet.visible || gapLimitSheet.visible || descriptorsSheet.visible
    property string sendErrorSeen: ""
    property string lastErrorSeen: ""
    property string switchSeen: ""
    // The sheet whose call is in flight: "review", "speedUp" or "network"; "" for none.
    property string sheetActing: ""
    function errorsSeen() {
        root.sendErrorSeen = root.ready ? backend.sendError : ""
        root.lastErrorSeen = root.ready ? backend.lastError : ""
        root.switchSeen = root.ready ? backend.switchJson : ""
    }
    onSheetUpChanged: if (root.sheetUp) root.errorsSeen()
    // An action on the page itself: its answer shows on the page, even worded as the last one.
    function pageAction() { root.sendErrorSeen = ""; root.lastErrorSeen = ""; root.switchSeen = "" }
    readonly property string pageSendError: !ready || sheetUp || backend.sendError === sendErrorSeen ? "" : Errors.human(backend.sendError)
    // lastError gathers one line per failure: the page shows the lines it has not shown or seen,
    // and not the accounts error, which has its own line.
    readonly property string pageLastError: !ready || sheetUp ? "" : root.newLines(backend.lastError, lastErrorSeen)
    function newLines(now, seen) {
        var old = String(seen || "").split("\n"), acc = root.ready ? backend.accountsError : ""
        return String(now || "").split("\n").filter(function (l) { return l !== "" && old.indexOf(l) < 0 && l !== acc })
                                  .map(function (l) { return Errors.human(l) }).join("\n")
    }
    Connections {
        target: root.ready ? root.backend : null
        ignoreUnknownSignals: true
        function onSendErrorChanged() {
            var e = root.backend.sendError
            if (e === "") { root.sendErrorSeen = ""; return }
            if (root.sheetActing === "speedUp" && speedUpSheet.visible) {
                speedUpSheet.awaiting = false
                speedUpSheet.error = Errors.human(e)
            } else if (root.sheetActing === "review" && reviewSheet.visible) {
                reviewSheet.error = Errors.human(e)
            } else {
                return
            }
            root.sheetActing = ""
            root.sendErrorSeen = e
        }
        function onLastErrorChanged() {
            var e = root.backend.lastError
            if (e === "") { root.lastErrorSeen = ""; return }
            if (root.sheetActing !== "network" || !networkSheet.visible) return
            networkSheet.error = root.newLines(e, "")
            root.lastErrorSeen = e
        }
    }

    // ---- the wallet ----
    readonly property bool statusRead: ready && backend.statusJson !== ""
    readonly property var status: statusRead ? j(backend.statusJson, "{}") : ({})
    readonly property string walletState: status.state || ""
    readonly property bool walletOpen: walletState === "syncing" || walletState === "ready"
    readonly property bool awaitingKeys: walletState === "awaiting_open"
    readonly property bool opening: awaitingKeys || walletState === "opening" || pendingKind === "open" || pendingKind === "cancel"
    readonly property string openHandle: awaitingKeys ? (status.openHandle || "") : ""
    readonly property bool busy: ready && backend.busy === true
    readonly property string pendingKind: ready ? backend.pendingJobKind : ""
    readonly property var lastJob: ready ? j(backend.lastJobJson, "{}") : ({})
    readonly property var networks: ready ? j(backend.networksJson, "{}") : ({})
    readonly property string activeNetwork: networks.active || status.activeNetwork || ""
    // A switch queued behind a close, the last switch's outcome, and an open waiting for either.
    readonly property string pendingNetwork: networks.pending || ""
    readonly property var switchState: ready && backend.switchJson !== "" ? j(backend.switchJson, "{}") : ({})
    onSwitchStateChanged: {
        if (root.sheetActing !== "network" || !networkSheet.visible || root.switchState.state !== "refused") return
        var why = root.switchNote()
        if (why === "") return
        networkSheet.error = why
        root.switchSeen = backend.switchJson
    }
    readonly property var openQueued: ready && backend.openQueuedJson !== "" ? j(backend.openQueuedJson, "{}") : ({})
    // The network can be picked again as soon as no wallet is open or opening; a closing one queues it.
    readonly property bool canPickNetwork: ready && !walletOpen && !opening
    readonly property string displayedNetwork: (walletOpen || opening) && status.network ? status.network : activeNetwork
    readonly property var wallets: ready ? j(backend.walletsJson, "[]") : []
    readonly property var walletsOnNetwork: wallets.filter(function (w) { return !w.network || w.network === root.activeNetwork })
    readonly property var accounts: ready ? j(backend.accountsJson, "[]") : []
    readonly property bool accountsRead: ready && backend.accountsJson !== ""
    readonly property var accountsOnNetwork: accounts.filter(function (a) {
        return (a.family === "bitcoin" || a.family === "bitcoin_taproot")
                && a.chain === (root.displayedNetwork === "mainnet" ? "main" : "test")
    })
    // The picker's rows: signer_manager's roster, each account once with every signer holding it;
    // from an older manager, one row per account as accounts() lists them.
    readonly property var roster: ready ? j(backend.accountRosterJson, "[]") : []
    readonly property var accountEntries: roster.length
        ? Roster.select(roster, ["bitcoin", "bitcoin_taproot"], root.displayedNetwork === "mainnet" ? "main" : "test")
        : accountsOnNetwork.map(function (a) { return root.accountEntry(a) })
    function accountEntry(a) {
        var phrase = a.origin && a.origin.phrase
        var transport = { keystore_module: "keystore", keycard_module: "reader", keycard_shell_module: "usb",
                          qr_signer_module: "qr" }[a.signer] || "other"
        var presence = a.available !== true ? "absent" : transport === "keystore" ? "local"
                     : transport === "qr" ? "on_demand" : "connected"
        var e = { key: a.id, family: a.family, chain: a.chain, label: a.label,
                  holders: [{ signer: a.signer, accountId: a.id, kind: "", model: "", transport: transport,
                              presence: presence, available: a.available === true }] }
        if (phrase && phrase.id) e.wallet = { name: phrase.name || "" }
        return e
    }
    // The account a row opens: a holder's that already has a wallet on this network, else the
    // first holder's, which is the keystore's when it holds it.
    function homeAccount(e) {
        var id = Roster.homeId(e, walletsOnNetwork.map(function (w) { return w.group }))
        return accountsOnNetwork.filter(function (a) { return a.id === id })[0] || null
    }
    // One wallet at a time: while one is open, opening or closing, the picker shows it and is locked.
    readonly property bool accountLocked: walletOpen || opening || walletState === "closing" || pendingKind === "close"
    property string selectedAccountId: ""
    readonly property string accountId: accountLocked && status.group ? status.group : selectedAccountId
    readonly property var selectedAccount: accountsOnNetwork.filter(function (a) { return a.id === root.accountId })[0] || null
    function accountIndex() {
        for (var i = 0; i < accountsOnNetwork.length; i++) if (accountsOnNetwork[i].id === accountId) return i
        return -1
    }
    // The signer manager's `origin`, never a module name: a routed Keycard row names its seed wallet.
    function accountProvider(a) {
        if (!a) return "Bitcoin account"
        if (a.signer === "keystore_module") return "This device (Keystore)"
        if (!root.isKeycard(a)) return "Signer"
        var name = root.seedName(a)
        return "Keycard" + (name ? " · " + name : "")
    }
    function isKeycard(a) {
        var devices = a && a.origin && Array.isArray(a.origin.devices) ? a.origin.devices : []
        return devices.some(function (d) { return d.kind === "keycard" || d.kind === "keycard_shell" })
            || (!!a && (a.signer === "keycard_module" || a.signer === "keycard_shell_module"))
    }
    function seedName(a) { return a && a.origin && a.origin.phrase && a.origin.phrase.name ? String(a.origin.phrase.name) : "" }
    // A device signs by itself, so its wallet opens without it: only sending needs it.
    function isDevice(a) { return !!a && !!a.signer && a.signer !== "keystore_module" }
    function deviceName(a) { return root.isKeycard(a) ? "Keycard" : "The device" }
    function canOpenAccount(a) { return !!a && (a.available === true || root.isDevice(a)) }
    // Another holder of the same account that can sign now: then sending needs no particular device.
    function heldElsewhere(a) {
        var e = a ? root.roster[Roster.indexOf(root.roster, a.id)] : null
        return !!e && (e.holders || []).some(function (h) {
            return h.accountId !== a.id && (h.available === true || h.presence === "on_demand")
        })
    }
    function deviceAbsent(a) { return root.isDevice(a) && a.available !== true && !root.heldElsewhere(a) }
    function availabilityLine(a) {
        return !a || a.available === true ? "" : root.isDevice(a) ? " · " + root.deviceName(a) + " not connected" : " · unavailable"
    }
    // Why an unplugged device's row can't sign, inferred from its origin and family: the manager says no more.
    function signHint(a) {
        if (!root.deviceAbsent(a)) return ""
        if (!root.isKeycard(a)) return "Connect the device to sign"
        return "Insert " + (root.seedName(a) || "the Keycard") + " in a reader or connect a Keycard Shell to sign"
    }
    function taprootNote(a) { return root.isKeycard(a) && a.family === "bitcoin_taproot" ? "Taproot needs a Keycard with applet 4.0" : "" }
    // The one line under an unplugged device's row.
    function reasonLine(a) {
        var hint = root.signHint(a), tap = hint ? root.taprootNote(a) : ""
        return hint + (tap ? ". " + tap : "")
    }
    readonly property var openedAccount: walletOpen ? accounts.filter(function (a) { return a.id === root.status.group })[0] || null : null
    readonly property bool openedDeviceAbsent: deviceAbsent(openedAccount)
    // The open wallet goes by the roster's merged name, as its picker row does, not the opening holder's label.
    readonly property var openedEntry: walletOpen ? Roster.find(root.roster, root.status.group) : null
    readonly property string openedName: (openedEntry ? Roster.name(openedEntry) : "") || root.status.label || root.familyLabel(root.status.family)
    function accountTitle(a) { return a ? (a.label || "Wallet") + " · " + shortId(a.id) : "Select an account" }
    function selectAccount(a) {
        if (!root.canOpenAccount(a) || root.busy || root.accountLocked) return
        root.selectedAccountId = a.id
    }
    readonly property bool canOpenSelectedAccount: ready && statusRead && !busy && !accountLocked && !nodeSetupNeeded
        && status.unavailable !== true && backend.accountsError === "" && canOpenAccount(selectedAccount)
    // The wallet keeps each account's birthday itself: an account's first open on a network asks for it.
    function openedBefore(id) { return root.walletsOnNetwork.some(function (w) { return w.group === id }) }
    // An account opened before opens at once. A first open asks one thing, "Is this account new?":
    // new starts from today (quick, and nothing to miss); one with payments already picks a day or
    // "I don't know". Kept after a scan from the activation height missed payments through the node
    // in Logos (logos-bitcoin-wallet-core-module#39).
    function openSelectedAccount() {
        if (!canOpenSelectedAccount) return
        if (root.openedBefore(selectedAccount.id)) backend.selectAccount(selectedAccount.id, "")
        else birthdaySheet.askFirst(selectedAccount.id)
    }
    // The account picked to open next: it opens as soon as it can (after the open one has closed,
    // or once the node setup is saved).
    property string autoOpenId: ""
    function pickAccount(a) {
        if (!a || !root.canOpenAccount(a)) return
        root.pageAction()
        if (root.walletOpen && root.status.group === a.id) return
        root.autoOpenId = a.id
        if (root.walletOpen) { backend.closeWallet(); return }
        root.selectAccount(a)
        if (root.canOpenSelectedAccount) { root.autoOpenId = ""; root.openSelectedAccount() }
    }
    function tryAutoOpen() {
        if (canOpenSelectedAccount && autoOpenId !== "" && autoOpenId === selectedAccountId) {
            autoOpenId = ""
            openSelectedAccount()
        }
    }
    onAccountLockedChanged: {
        if (accountLocked) return
        if (networkAfterClose !== "") { var n = networkAfterClose; networkAfterClose = ""; Qt.callLater(function () { root.selectNetwork(n) }); return }
        if (autoOpenId !== "") { selectedAccountId = autoOpenId; Qt.callLater(tryAutoOpen) }
    }
    onCanOpenSelectedAccountChanged: Qt.callLater(tryAutoOpen)
    function todayUtc() { return new Date().toISOString().slice(0, 10) }
    // The backend asks the Keystore app, and reads the accounts again once it answers.
    function manageAccounts() { if (root.ready) backend.askAccountsManage() }
    // An ask that ended before the view connected is history, not news.
    property int accountsAskSeen: -1
    onAccountsAskChanged: {
        var a = root.accountsAsk
        if (a.n === undefined) return
        if (root.accountsAskSeen < 0) root.accountsAskSeen = root.askOpen(a) ? a.n - 1 : a.n
        if (a.n <= root.accountsAskSeen || root.askOpen(a)) return
        root.accountsAskSeen = a.n
        if (root.askFailed(a) && a.state !== "cancelled")
            root.notify("Keystore", "Open the Keystore app to create, restore or manage Bitcoin accounts.")
    }
    // The open account stays selected once it has closed, to open again.
    readonly property string openedAccountId: accountLocked ? (status.group || "") : ""
    onOpenedAccountIdChanged: {
        if (openedAccountId) selectedAccountId = openedAccountId
    }
    onAccountIdChanged: { if (accountPicker) accountPicker.syncIndex() }
    onAccountsOnNetworkChanged: {
        if (!root.accountsOnNetwork.some(function (a) { return a.id === root.selectedAccountId }))
            root.selectedAccountId = root.accountLocked && root.accountsOnNetwork.some(function (a) { return a.id === root.status.group }) ? root.status.group : ""
        if (accountPicker) accountPicker.syncIndex()
    }
    // Source settings apply when a wallet opens; while one is open, opening or closing they show but do not change.
    readonly property bool networkLocked: walletOpen || opening || walletState === "closing" || busy

    // ---- what the wallet holds ----
    readonly property bool balancesRead: ready && backend.balancesJson !== ""
    readonly property var balances: balancesRead ? j(backend.balancesJson, "{}") : ({})
    readonly property var tooSmall: balances.tooSmall || ({})
    // Coins found past the gap limit: apart from the balance; their confirmed part is spendable.
    readonly property var beyondGap: balances.beyondGap && typeof balances.beyondGap === "object" ? balances.beyondGap : ({})
    readonly property bool hasBeyondGap: balancesRead && isNum(beyondGap.sat) && Number(beyondGap.sat) > 0
    readonly property string beyondGapConfirmed: !hasBeyondGap ? "0" : isNum(beyondGap.confirmedSat) ? String(beyondGap.confirmedSat) : String(beyondGap.sat)
    readonly property string spendableSat: balancesRead && isNum(balances.confirmed)
                                           ? String(Number(balances.confirmed) + Number(beyondGapConfirmed)) : ""
    readonly property bool historyRead: ready && backend.historyJson !== ""
    readonly property var historyData: historyRead ? j(backend.historyJson, "{}") : ({})
    readonly property var historyRows: Array.isArray(historyData.rows) ? historyData.rows : []
    readonly property int historyPage: ready ? backend.historyPage : 0
    // Home lists these from the newest page only: it holds every unsettled row.
    readonly property var homeRows: historyPage === 0 ? historyRows : []
    readonly property var pendingRows: homeRows.filter(function (r) { return r.state === "pending" })
    // Reported by a server below the chain's start, where nothing could check them.
    readonly property var uncheckedRows: homeRows.filter(function (r) { return r.state === "unchecked" })
    readonly property var unconfirmedSends: homeRows.filter(function (r) { return root.canSpeedUp(r) })
    readonly property var receive: ready && backend.receiveJson !== "" ? j(backend.receiveJson, "{}") : ({})
    readonly property var feeRates: ready && backend.feeRatesJson !== "" ? j(backend.feeRatesJson, "{}") : ({})
    // Only an estimate counts: the core never offers the floor in its place.
    readonly property bool feesKnown: isNum(feeRates.normal) && Number(feeRates.normal) > 0 && feeRates.estimated !== false
    readonly property bool feesQuiet: feesKnown && Number(feeRates.fast) === Number(feeRates.normal) && Number(feeRates.slow) === Number(feeRates.normal)
    // Signet's relay floor, standing in where nothing estimates.
    readonly property bool feesFloor: feesKnown && feeRates.basis === "floor"
    function feeSourceNames() {
        var ids = Array.isArray(root.feeRates.sources) ? root.feeRates.sources : []
        return ids.map(function (id) { var s = root.sourceList.find(function (x) { return x.id === id }); return s && s.label ? s.label : root.viaName(id) }).join(", ")
    }
    function feeQuietLine() {
        var by = root.feeSourceNames()
        // Read off the servers' mempools, where their nodes had no estimate.
        if (by && root.feeRates.basis === "mempool")
            by = root.feeRates.sources.length > 1 ? "the mempools of " + by : by + "'s mempool"
        return "The network is quiet: every speed costs " + root.feeRates.normal + " sat/vB." + (by ? " Estimate from " + by + "." : "")
    }
    // New address at the gap limit hands back the first unused one: { unused, gapLimit }.
    readonly property var receiveGap: receive.gap && typeof receive.gap === "object" ? receive.gap : null
    // Every receive address revealed, newest first; change addresses are never listed.
    readonly property bool addressesRead: ready && backend.addressesJson !== ""
    readonly property var addressesInfo: addressesRead ? j(backend.addressesJson, "{}") : ({})
    readonly property var addressRows: (Array.isArray(addressesInfo.addresses) ? addressesInfo.addresses.slice() : [])
                                       .sort(function (a, b) { return b.index - a.index })
    readonly property var unusedRows: addressRows.filter(function (r) { return r.used !== true })
    readonly property var usedRows: addressRows.filter(function (r) { return r.used === true })
    readonly property int unusedCount: addressesRead ? (isNum(addressesInfo.unused) ? Number(addressesInfo.unused) : unusedRows.length)
                                                     : receiveGap && isNum(receiveGap.unused) ? Number(receiveGap.unused) : -1
    readonly property int gapShown: isNum(addressesInfo.gapLimit) ? Number(addressesInfo.gapLimit)
                                    : receiveGap && isNum(receiveGap.gapLimit) ? Number(receiveGap.gapLimit)
                                    : isNum(status.gapLimit) ? Number(status.gapLimit) : 0
    // As many unused as the gap limit: New address would only hand one of them back.
    readonly property bool atGap: unusedCount >= 0 && gapShown > 0 && unusedCount >= gapShown
    property bool showUsed: false
    property int labelIndex: -1
    property string labelDraft: ""
    property string labelNote: ""
    function addressState(r) {
        if (r.used === true) return isNum(r.receivedSat) && Number(r.receivedSat) > 0 ? "Received " + btcOf(r.receivedSat) + " BTC" : "Used"
        return r.index === receive.index ? "Shown" : "Unused"
    }
    function editLabel(r) { root.labelNote = ""; root.labelDraft = r.label || ""; root.labelIndex = r.index }
    function saveLabel(index, text) {
        root.labelNote = ""
        logos.watch(backend.setAddressLabel(index, text),
                    function (e) { if (e) root.labelNote = e; else root.labelIndex = -1 },
                    function () { root.labelNote = "The wallet backend did not answer." })
    }

    // ---- sources ----
    readonly property bool sourcesRead: ready && backend.sourcesJson !== ""
    readonly property var sourcesInfo: sourcesRead ? j(backend.sourcesJson, "{}") : ({})
    // The backend fills a network's defaults on its first pass; until then the list is not "none".
    readonly property bool sourcesConfigured: sourcesRead && sourcesInfo.configured !== false
    readonly property var sourceList: Array.isArray(sourcesInfo.sources) ? sourcesInfo.sources : []
    readonly property var health: ready ? j(backend.healthJson, "{}") : ({})
    // With a wallet open, its own view of its sources: the node module may list others.
    readonly property bool walletView: walletOpen && !!health.wallet
    readonly property var walletSources: walletView && Array.isArray(health.wallet.sources) ? health.wallet.sources : []
    // Servers the open wallet uses that the list lacks, such as a test chain's own.
    readonly property var walletOnlySources: walletSources.filter(function (w) {
        return !root.sourceList.some(function (s) { return s.id === w.id })
    })
    readonly property var exposure: ready ? j(backend.exposureJson, "{}") : ({})
    readonly property var exposureServers: Array.isArray(exposure.servers) ? exposure.servers : []
    readonly property var alerts: ready ? j(backend.alertsJson, "[]") : []
    // Kyoto naming a chain the checks refuse, and payments below the chain's start, have banners of their own.
    readonly property var authorityAlerts: alerts.filter(function (a) { return a.kind === "authority_suspect" })
    readonly property var uncheckedAlerts: alerts.filter(function (a) { return a.kind === "unchecked_anchor" })
    // Unchecked rows carry no reportedBy (the core keeps the held anchor's source to itself): one
    // alerting source names them.
    readonly property string uncheckedSource: {
        var seen = root.uncheckedAlerts.map(function (a) { return a.source || "" })
                                       .filter(function (x, i, all) { return x !== "" && all.indexOf(x) === i })
        return seen.length === 1 ? seen[0] : ""
    }
    function reporterOf(r) { return r.reportedBy || (r.state === "unchecked" ? root.uncheckedSource : "") }
    readonly property var sourceAlerts: alerts.filter(function (a) { return a.kind !== "authority_suspect" && a.kind !== "unchecked_anchor" })
    readonly property var withoutTor: Array.isArray(sourcesInfo.withoutTor) ? sourcesInfo.withoutTor : []
    readonly property var exposes: Array.isArray(sourcesInfo.exposes) ? sourcesInfo.exposes : []
    readonly property var chainSources: root.chainSourcesOf(sourceList)
    readonly property var chainOperators: root.operatorsOf(chainSources)
    readonly property bool serversDecideChain: chainSources.length > 0 && chainSources.every(function (s) { return s.kind === "electrum" })
    // The proxy setting: "tor" for the Tor that comes with Logos, a socks5h URL for the user's own.
    readonly property string proxySetting: sourcesInfo.proxy || ""
    readonly property bool ownTor: proxySetting.indexOf("socks5h://") === 0
    // The built-in Tor's { state, progress, detail, socks, answered } while it is the proxy, else null.
    readonly property var tor: health.tor || null
    readonly property bool torWaiting: tor !== null && tor.state !== "ready"
    // tor_module answered with its SOCKS port off: Bitcoin's connections have no way through Tor.
    readonly property bool torSocksOff: tor !== null && tor.answered === true && !tor.socks
    // Tor routes are down until the user acts: the port is off, Tor is blocked, or it did not start.
    readonly property bool torUnusable: tor !== null && (torSocksOff || (torWaiting && tor.state !== "connecting"))
    // "Use my own Tor" opened, before an address is saved.
    property bool ownTorOpen: false
    // How the newest ask to the Tor app, or the Bitcoin Node app, ended when it did not go through.
    readonly property string torNote: askFailed(torAsk) && torAsk.state !== "cancelled"
                                      ? (torAsk.error === "unavailable" ? "The Tor app is not installed."
                                         : torAsk.error === "unreachable" ? "Could not ask the Tor app. Try again."
                                         : "That request did not go through (" + torAsk.error + ").") : ""
    readonly property string nodeAppNote: askFailed(nodeAsk) && nodeAsk.state !== "cancelled"
                                          ? (nodeAsk.error === "unavailable" ? "The Bitcoin Node app is not installed."
                                             : nodeAsk.error === "unreachable" ? "Could not ask the Bitcoin Node app. Try again."
                                             : "That request did not go through (" + nodeAsk.error + ").") : ""
    // A failed server probe can explain why Kyoto is peerless too: both use this proxy.
    // Match a proxy connection failure, not a remote server refusing or timing out over Tor.
    readonly property var torFailureSource: sourceList.find(function (s) {
        var h = root.healthOf(s.id)
        return s.use === true && root.usesTor(s) && h && h.state === "unreachable"
               && /proxy server unreachable/i.test(String(h.error || ""))
    }) || null
    readonly property string torHelp: ownTor ? "Cannot reach your Tor at " + proxySetting + ". Start it, or change it under Which Tor."
                                             : "Cannot reach the Tor that comes with Logos. Open the Tor app, or use your own Tor under Which Tor."
    // Where the chain comes from, as the node module routes it: "peers", "node", "electrum" or "".
    // From what is switched on, a suspect source included: the choice stays while one misbehaves.
    readonly property string chainMode: {
        var on = sourceList.filter(function (s) { return s.use === true })
        var has = function (kind) { return on.some(function (s) { return s.kind === kind }) }
        return has("local") || has("rpc") ? "node" : has("kyoto") ? "peers" : has("electrum") ? "electrum" : ""
    }
    // The radio the user picked stays while its sources are not on yet, such as a node not added.
    property string chainPicked: ""
    readonly property string chainChoice: !networkLocked && chainPicked !== "" ? chainPicked : chainMode
    // The top choice: "node" or "public".
    readonly property string chainTop: chainChoice === "node" ? "node" : "public"
    // The public choice, kept by its switches while your node is on.
    readonly property string publicMode: chainChoice === "peers" || chainChoice === "electrum" ? chainChoice : publicModeOf(sourceList)
    readonly property var publicOptions: [
        { mode: "peers", label: "Bitcoin peers",
          note: "The default. Block filters from Bitcoin peers: your payments are found on this computer, and no server learns your addresses." },
        { mode: "electrum", label: "Electrum servers",
          note: "Faster. The servers switched on under Fees send the chain, checked here; servers with History on learn your addresses." }
    ]
    readonly property string sourcesNetwork: sourcesInfo.network || ""
    onSourcesNetworkChanged: { chainPicked = ""; nodePlacePicked = "" }
    readonly property var historyServers: sourceList.filter(function (s) { return s.kind === "electrum" && s.use === true && s.history === true })
    readonly property var pendingCandidates: sourceList.filter(function (s) { return s.kind === "electrum" && s.suspect !== true })
    readonly property var rpcList: sourceList.filter(function (s) { return s.kind === "rpc" })
    // Your node at an address, the one on or else the first: where it is decides Tor.
    readonly property var rpcInUse: nodePlace === "rpc" ? (rpcList.filter(function (s) { return s.use === true })[0] || rpcList[0] || null) : null
    readonly property string rpcPlace: rpcInUse ? (rpcInUse.lan === true ? "lan" : isOnion(rpcInUse) ? "onion" : "internet") : ""
    readonly property bool rpcUsesTor: rpcPlace === "onion" || (rpcPlace === "internet" && rpcInUse.tor === true)
    // Your node: "local" in Logos, "rpc" at an address. The user's pick, else the node on, else in Logos.
    property string nodePlacePicked: ""
    readonly property string nodePlace: {
        if (nodePlacePicked !== "") return nodePlacePicked
        var on = sourceList.filter(function (s) { return s.use === true && (s.kind === "local" || s.kind === "rpc") })[0]
        if (on) return on.kind
        return sourceList.some(function (s) { return s.kind === "local" }) ? "local" : "rpc"
    }
    // With your node on, where payments go: the node module's `sends`, absent from an older one.
    readonly property var sends: sourcesInfo.sends || health.sends || ({})
    readonly property string localSends: typeof sends.localSends === "string" ? sends.localSends : ""
    readonly property string sendsRecommended: sends.localSendsRecommended || "servers"
    readonly property var sendOperators: (Array.isArray(sends.sendServers) ? sends.sendServers : [])
        .map(function (s) { return s.operator || s.id }).filter(function (o, i, all) { return all.indexOf(o) === i })
    readonly property string sendsServersNote: "Electrum servers pass your payment to the network, reached over Tor: they don't learn your "
                                               + "IP address, and your node's peers don't see it leave your node first. They are the Electrum "
                                               + "servers switched on under Public sources, or the onion server Logos ships when none is."
    readonly property string sendsNodeNote: nodePlace === "local" && sendsRecommended === "node"
        ? "No server is contacted. The Bitcoin Node app sends it privately, over Tor, so its peers can't tell it came from your node."
        : nodePlace === "local"
        ? "No server is contacted, but your node passes it to its peers from this computer's IP address, so they can tell it came "
          + "from you. The Bitcoin Node app can send privately, over Tor."
        : "No server is contacted, but your node passes it to its peers from its own IP address, unless it is set to send privately over Tor."
    // Keep expanded rows open across source-health refreshes.
    property var expandedSources: []
    // What a settings call refused, shown where it was made ("proxy" or "sources").
    property string networkNote: ""
    property string networkNoteAt: ""
    onNetworkLockedChanged: { networkNote = ""; ownTorOpen = false }

    // ---- "Use Tor for": the node module's all, identifying or none, saved per network in Node before any account ----
    // Most private first; identifying stays the default.
    readonly property var torUseModes: ["all", "identifying", "none"]
    readonly property string torUse: {
        var m = sourcesInfo.torUse !== undefined ? sourcesInfo.torUse : health.torUse
        return torUseModes.indexOf(m) >= 0 ? m : ""
    }
    // True only from a node module that keeps the choice and has not been given it yet.
    readonly property bool torUseUnchosen: (sourcesInfo.torUseChosen !== undefined ? sourcesInfo.torUseChosen : health.torUseChosen) === false
    // Saved in Node: accounts open before the reads catch up. Each network asks anew.
    property bool torUseAnswered: false
    onActiveNetworkChanged: { torUseAnswered = false; nodeSetupNote = "" }
    // The network the shown setting belongs to.
    readonly property string torUseNetwork: sourcesInfo.network || activeNetwork
    // Opening waits for Node to be saved; never while a wallet is open, opening or closing.
    readonly property bool nodeSetupNeeded: statusRead && torUseUnchosen && !torUseAnswered && !networkLocked
    property bool torUseSending: false
    property string nodeSetupNote: ""
    // The Node sheet's words, shared with the Monero and Zcash wallets.
    readonly property string torUseIntro: "Your own node is the most private. Public sources are run by other people."
    function torUseNetworkLine() { return "For " + (root.torUseNetwork || "this network") + ". Each network has its own setting." }
    readonly property string ownNodeSummary: "Bitcoin Core, in Logos or at an address."
    readonly property string ownNodeNote: "<b>Benefits:</b> the wallet asks only your node, for the chain, your payments, fees and "
                                          + "payments before they confirm, so no one else learns your addresses or balance.<br><br>"
                                          + "<b>Costs:</b> about 30 GB of disk when pruned, over 770 GB when not, a first sync of "
                                          + "hours to days, and it must be running whenever you use the wallet. A pruned node asks its "
                                          + "peers for old blocks that hold your payments, so those peers learn which blocks they are.<br><br>"
                                          + (localSends !== ""
                                             ? "<b>Sending:</b> payments go as Sending payments says: through public Electrum servers over "
                                               + "Tor, or through your node, which passes them to its peers from its own IP address (over Tor "
                                               + "when the Bitcoin Node app sends privately)."
                                             : "<b>Sending:</b> payments go through your node, which passes them to its peers from its own "
                                               + "IP address, unless the Bitcoin Node app sends them over Tor.")
    readonly property string publicSummary: "Bitcoin nodes and servers run by other people. By default Bitcoin peers, which learn "
                                            + "none of your addresses, only which blocks the wallet fetches."
    readonly property string torUseTorIntro: "Tor hides your IP address, which can reveal where you are, from public sources, but "
                                             + "it is slower than a direct connection."
    readonly property string torUseEveryMode: "In every mode, anything on your own network is reached directly, and an onion "
                                              + "address only through Tor. Use Tor for doesn't apply to your own node."
    readonly property var torUseCopy: ({
        identifying: {
            label: "Only what identifies you",
            happens: "Block headers and filters, which are the same for everyone, come straight from Bitcoin nodes. The blocks "
                     + "that hold your payments, and the transactions you send, go over Tor, each through a new Tor connection.",
            pros: "Much faster than Everything, above all when restoring an old wallet. The nodes that send you the blocks "
                  + "with your payments don't see your IP address.",
            cons: "Your internet provider and the nodes you sync from can see that you use Bitcoin. Someone watching both your "
                  + "connection and the Tor side could try to match them by timing; the wallet waits a random time, up to a "
                  + "minute, before fetching each of those blocks to make that harder. Transactions you send go out at once."
        },
        all: {
            label: "Everything",
            happens: "Every connection goes through Tor, to Bitcoin nodes reachable only over Tor.",
            pros: "No node learns your IP address, and your internet provider can't see that you use Bitcoin.",
            cons: "The slowest choice. Restoring an old wallet can take many hours, and syncing stops while Tor is slow or down."
        },
        none: {
            label: "Nothing",
            happens: "Every connection is direct; Tor isn't used.",
            pros: "The fastest choice, and it works where Tor is blocked.",
            cons: "The nodes you get blocks from and send transactions to see your IP address together with your payments, which "
                  + "can tie your addresses to where you are. Your internet provider can see that you use Bitcoin."
        }
    })
    // With Electrum servers the node module treats every server alike: identifying is Everything.
    readonly property var torUseElectrumCopy: ({
        identifying: {
            label: "Only what identifies you",
            happens: "With Electrum servers this works like Everything: every request can tie your addresses to you, so every "
                     + "server is reached through Tor, each through its own Tor connection.",
            pros: "No server learns your IP address, and your internet provider can't see that you use Bitcoin.",
            cons: "As slow as Everything, and syncing stops while Tor is slow or down."
        },
        all: {
            label: "Everything",
            happens: "Every server is reached through Tor, each through its own Tor connection.",
            pros: "No server learns your IP address, and your internet provider can't see that you use Bitcoin.",
            cons: "Slower than a direct connection, and syncing stops while Tor is slow or down."
        },
        none: {
            label: "Nothing",
            happens: "Every server is reached directly; onion servers can't be used, and Tor isn't used.",
            pros: "The fastest choice, and it works where Tor is blocked.",
            cons: "Every server sees your IP address, and those with History on see it together with your addresses. Your "
                  + "internet provider can see that you use Bitcoin."
        }
    })
    function torUseCopyOf(mode, source) { return (source === "electrum" ? root.torUseElectrumCopy : root.torUseCopy)[mode] || ({}) }
    // Save keeps the checked mode, so a network's first save never weakens an existing routing.
    function saveNodeSetup() {
        root.nodeSetupNote = ""
        root.torUseSending = true
        logos.watch(backend.setTorUse(root.torUse !== "" ? root.torUse : "identifying"),
                    function (e) {
                        root.torUseSending = false
                        if (e) { root.nodeSetupNote = e; return }
                        root.torUseAnswered = true
                        networkSheet.close()
                    },
                    function () {
                        root.torUseSending = false
                        root.nodeSetupNote = "The wallet backend did not answer."
                    })
    }
    // While Kyoto's matched blocks wait for their Tor errands: nothing goes direct meanwhile.
    function kyotoTorLine(st) {
        var t = st && st.kyoto && typeof st.kyoto.tor === "object" ? st.kyoto.tor : null
        if (!t) return ""
        var n = Number(t.pending || 0)
        var blocks = n + (n === 1 ? " block" : " blocks") + " with your payments"
        if (t.waiting === true) return "Waiting for Tor" + (n > 0 ? ": " + blocks + " not fetched yet" : "")
        return n > 0 ? "Fetching " + blocks + " over Tor" : ""
    }

    // ---- the birthday, a reorg, and the local node's pruned gap ----
    readonly property var birthdayJob: ready && backend.birthdayJson !== "" ? j(backend.birthdayJson, "{}") : ({})
    readonly property bool needsBirthday: walletOpen && status.needsBirthday === true
    readonly property bool rescanning: walletOpen && isNum(status.rescanFrom)
    // The address gap limit: 20 unless the wallet says otherwise; a change is a job that rescans.
    readonly property int gapLimit: walletOpen && isNum(status.gapLimit) ? Number(status.gapLimit) : 20
    readonly property var gapLimitJob: ready && backend.gapLimitJson !== "" ? j(backend.gapLimitJson, "{}") : ({})
    property bool gapLimitAsked: false
    property int gapLimitWanted: 0
    onGapLimitJobChanged: {
        if (!root.gapLimitAsked || root.gapLimitJob.state === "pending") return
        root.gapLimitAsked = false
        if (root.gapLimitJob.state !== "done") return
        gapLimitField.text = ""
        root.notify("Gap limit set to " + (root.gapLimitJob.gapLimit || root.gapLimitWanted),
                    "It looks for payments again from block " + root.group(root.gapLimitJob.rescanFrom) + ".")
    }
    function gapLimitError(g) {
        if (!g || g.state !== "failed") return ""
        if (g.code === "invalid") return "The gap limit is a whole number from 20 to 1,000."
        if (g.code === "busy") return "The wallet is busy opening, rescanning or sending: try again once it settles."
        return "Not set: " + (g.error || "the wallet refused it")
    }
    function gapLimitOk(t) {
        var v = String(t || "").trim()
        return /^[0-9]+$/.test(v) && Number(v) >= 20 && Number(v) <= 1000
    }
    function setGapLimit(n) {
        root.gapLimitWanted = n
        root.gapLimitAsked = true
        backend.setGapLimit(JSON.stringify({ gapLimit: n }))
    }
    property bool birthdayAsked: false
    onBirthdayJobChanged: {
        if (!root.birthdayAsked) return
        // The sheet's own refusal, as it was given: gone on open, on Set and on close.
        if (root.birthdayJob.state === "failed") {
            root.birthdayAsked = false
            birthdaySheet.error = "Not set: " + (Errors.bare(root.birthdayJob.error) || "the wallet refused it")
            return
        }
        if (root.birthdayJob.state !== "done") return
        root.birthdayAsked = false
        birthdaySheet.close()
        root.notify("Birthday set", "It looks for payments again from block " + root.group(root.birthdayJob.rescanFrom) + ".")
    }
    readonly property var lastReorg: walletOpen && status.lastReorg && typeof status.lastReorg === "object" ? status.lastReorg : null
    function reanchored(txid) { return !!root.lastReorg && Array.isArray(root.lastReorg.moved) && root.lastReorg.moved.indexOf(txid) >= 0 }
    // Kyoto's and the node's figures; the chain's start (its checkpoint); one peer deciding it.
    readonly property var kyotoStatus: walletOpen && status.kyoto && typeof status.kyoto === "object" ? status.kyoto : ({})
    readonly property var nodeStatus: walletOpen && status.node && typeof status.node === "object" ? status.node : ({})
    readonly property var chainBase: walletOpen && status.authority && isNum(status.authority.base) ? Number(status.authority.base) : null
    readonly property bool onePeerDecides: kyotoStatus.onePeerDecides === true && (status.authority || {}).kind === "kyoto"
    readonly property var kyotoConflict: kyotoStatus.lastConflict && typeof kyotoStatus.lastConflict === "object" ? kyotoStatus.lastConflict : null
    // Once a read says nothing is unchecked, the alert's payments have been checked.
    readonly property bool uncheckedResolved: balancesRead && isNum(balances.unchecked) && Number(balances.unchecked) === 0
    // A scan from the birthday started over, wider, by the authority's count.
    function rescanPass(st) {
        var k = st && st.authority ? st.authority.kind : ""
        var r = k === "local_node" || k === "local" || k === "rpc_node" ? (st.node || {}).rescans : (k === "kyoto" ? (st.kyoto || {}).rescans : 0)
        return root.isNum(r) ? Number(r) : 0
    }
    readonly property var prunedGap: walletOpen && status.node && status.node.prunedGap && typeof status.node.prunedGap === "object"
                                     ? status.node.prunedGap : null
    readonly property var probe: ready && backend.probeJson !== "" ? j(backend.probeJson, "{}") : ({})
    // Kyoto's peers: the install's peer book (the curated list and peers learned), and your own, which replace it.
    readonly property var peerList: ready && backend.peerListJson !== "" ? j(backend.peerListJson, "{}") : ({})
    readonly property var ownPeers: Array.isArray(peerList.ownPeers) ? peerList.ownPeers : []
    readonly property var curated: peerList.list && typeof peerList.list === "object" ? peerList.list : ({})
    readonly property var peerCounts: peerList.counts && typeof peerList.counts === "object" ? peerList.counts : ({})
    function curatedLine() {
        var c = root.peerCounts
        var m = root.isNum(c.list) ? Number(c.list) : (Array.isArray(root.curated.peers) ? root.curated.peers.length : 0)
        var k = root.isNum(c.learned) ? Number(c.learned) : 0
        return (m + k) + ((m + k) === 1 ? " known peer: " : " known peers: ") + m + " from the curated list, " + k + " learned"
               + (root.isNum(c.okLast30d) ? " · " + c.okLast30d + " worked in the last 30 days" : "")
    }
    function curatedListNote() {
        return /^\s*provisional/i.test(String(root.curated.note || "")) ? "The curated list is provisional." : ""
    }
    property string ownPeersNote: ""
    function setOwnPeers(list, done) {
        root.ownPeersNote = ""
        logos.watch(backend.setOwnPeers(JSON.stringify(list)),
                    function (e) { root.ownPeersNote = e || ""; if (!e && done) done() },
                    function () { root.ownPeersNote = "The wallet backend did not answer." })
    }

    // ---- the send on screen ----
    readonly property string sendId: ready ? backend.sendRequestId : ""
    readonly property bool sendOpen: sendId !== ""
    readonly property var send: ready ? j(backend.sendStatusJson, "{}") : ({})
    readonly property string sendState: sendOpen ? (send.state || "") : ""
    readonly property bool sendLive: sendState === "preparing" || sendState === "awaiting_approval" || sendState === "committing"
    readonly property bool sendSettled: sendOpen && !sendLive
    // The app's own send: asked by its backend, or by the view before the backend became a module.
    readonly property bool ownSend: !send.requester || send.requester === "bitcoin_wallet_ui_backend" || send.requester === "bitcoin_wallet_ui"
    readonly property var summary: send.summary ? send.summary : null
    readonly property string approvalHandle: sendState === "awaiting_approval" ? (send.approvalHandle || "") : ""
    // The review before a request exists: what the form says, and the request it would make.
    property bool reviewDraft: false
    property var draft: null
    // The last request this view made, kept to ask again after an offer nobody acknowledged.
    property var lastRequest: null
    property string signerAskedFor: ""
    property string sendNote: ""
    onSendIdChanged: {
        root.sendNote = ""
        root.forgetNote = ""
        if (root.sendId !== "") {
            sendGoneTimer.stop()
            // A speed-up the sheet asked for is a send now: the review takes over.
            if (speedUpSheet.awaiting) speedUpSheet.close()
            root.reviewDraft = false
            if (root.walletOpen && !reviewSheet.visible) reviewSheet.open()
        } else if (!root.reviewDraft) {
            sendGoneTimer.restart()
        }
    }
    // A new request clears the settled send first; closing at once would make the review flicker.
    Timer { id: sendGoneTimer; interval: 600; onTriggered: if (root.sendId === "" && !root.reviewDraft) reviewSheet.close() }
    onApprovalHandleChanged: if (root.approvalHandle !== "" && root.ownSend && root.approvalHandle !== root.signerAskedFor
                                 && root.approvalHandle !== root.signingAsk.key) root.askSigner()
    property string lastSendState: ""
    onSendStateChanged: {
        // Read sendState itself: the bindings built on it may not have caught up inside this handler.
        var st = root.sendState
        if (root.rebuildAfterCancel !== null && st !== "" && st !== "preparing" && st !== "awaiting_approval" && st !== "committing") {
            var again = root.rebuildAfterCancel
            root.rebuildAfterCancel = null
            if (st === "cancelled") backend.requestSend(JSON.stringify(again))
        }
        if (root.sendState === "sent" && root.lastSendState !== "")
            root.notify(root.send.kind === "fee_bump" ? "Fee raised" : "Sent", "It shows in Activity, and confirms once mined.")
        root.lastSendState = root.sendState
    }

    // ---- other apps, asked by the backend through intents_module ----
    // The newest ask of each kind: { n, state: asking|waiting|refused|ok|error|cancelled, error?, key? }.
    readonly property var accountsAsk: ready ? j(backend.accountsAskJson, "{}") : ({})
    readonly property var openAsk: ready ? j(backend.openAskJson, "{}") : ({})
    readonly property var signingAsk: ready ? j(backend.signingAskJson, "{}") : ({})
    readonly property var torAsk: ready ? j(backend.torAskJson, "{}") : ({})
    readonly property var nodeAsk: ready ? j(backend.nodeAskJson, "{}") : ({})
    function askOpen(a) { return a.state === "asking" || a.state === "waiting" }
    function askFailed(a) { return a.state === "refused" || a.state === "error" || a.state === "cancelled" }

    // ---- the Signer app ----
    property string keysAskedFor: ""
    onOpenHandleChanged: if (root.openHandle !== "" && root.openHandle !== root.keysAskedFor
                             && root.openHandle !== root.openAsk.key) root.askKeys()
    // The person allows the open there, unlocking its wallet first if it is locked; this app
    // never sees a password.
    function askKeys() {
        var h = root.openHandle
        if (h === "" || !root.ready) return
        root.keysAskedFor = h
        backend.askOpenApproval(h)
    }
    // How the newest ask for the open on screen ended, when it did not go through.
    readonly property string keysNote: openHandle !== "" && openAsk.key === openHandle && askFailed(openAsk)
                                       ? keysNoteFor(openAsk.error) : ""
    function keysNoteFor(error) {
        if (error === "unavailable") return "The Signer app is not installed here. Install it, open it, and allow the request in its Wallets tab."
        if (error === "unreachable") return "Could not ask the Signer app. Ask again, or cancel."
        // Basecamp's prompt declined, or the Signer app left without deciding: both answer cancelled.
        if (error === "cancelled") return "The Signer app was not opened, or was left without a decision. Ask again, or cancel."
        if (error === "rejected") return "You declined in the Signer app."
        if (error === "bad_request") return "The Signer app no longer holds this request. Cancel, and open the wallet again."
        if (error === "timeout") return "The Signer app did not answer. Ask again, or cancel."
        return "That request did not go through (" + error + ")."
    }
    // The wallets still locked: their accounts show once the person unlocks them.
    readonly property var signerWallets: ready ? j(backend.signerWalletsJson, "[]") : []
    // The backend reads the accounts again once they are unlocked.
    function unlockWallets(seeds) { if (root.ready) backend.askUnlockWallets(JSON.stringify(seeds)) }
    // Advisory: send_status settles the send, whatever the signer app answers here.
    function askSigner() {
        var h = root.approvalHandle
        if (h === "" || !root.ready) return
        root.signerAskedFor = h
        backend.askSigningApproval(h)
    }
    readonly property string signerNote: approvalHandle !== "" && signingAsk.key === approvalHandle && askFailed(signingAsk)
                                         ? signerNoteFor(signingAsk.error) : ""
    function signerNoteFor(error) {
        if (error === "unavailable") return "The signer app is not installed here. Open it within 60 s to approve or reject this send, or cancel it."
        if (error === "unreachable") return "Could not ask the signer app. Open it again, or cancel the send."
        if (error === "cancelled") return "The signer app was not opened, or was left without a decision. Open it to approve or reject this send, or cancel it."
        if (error === "timeout") return "The signer app did not answer. Open it again, or cancel the send."
        return "Could not reach the signer app (" + error + ")."
    }

    // ---- jobs ----
    // The job already settled when the view connected is history, not news.
    property string handledJobId: ""
    property bool jobsPrimed: false
    function primeJobs() {
        if (root.jobsPrimed || !root.ready) return
        root.handledJobId = root.j(backend.lastJobJson, "{}").jobId || ""
        root.jobsPrimed = true
    }
    onReadyChanged: root.primeJobs()
    onLastJobChanged: {
        root.primeJobs()
        if (!lastJob.jobId || lastJob.jobId === root.handledJobId) return
        root.handledJobId = lastJob.jobId
        if (lastJob.kind === "open" && lastJob.state === "done") root.notify("Wallet open", "Its balance fills in as it syncs.")
        if (lastJob.kind === "cancel" && !lastJob.refused) root.notify("Not opened", "The request to the Signer app was withdrawn.")
        // A close that didn't happen (refused while a send goes out, or failed): what was waiting on
        // it lets go, or the next close from anywhere would open that account or switch networks.
        if (lastJob.kind === "close" && lastJob.state !== "done") { root.autoOpenId = ""; root.networkAfterClose = "" }
    }

    // 0 Home, 1 Send, 2 Receive, 3 Activity, 4 Settings. selectTab is the driver entry point.
    property int page: 0
    function selectTab(i) { root.page = i; tabs.currentIndex = i }
    // The picker's driver entry point: pick its i-th account as a click would, and only when a click
    // could (the picker enabled, the account one it offers). A test can't send `activated(int)`.
    function pickAccountAt(i) {
        var e = root.accountEntries[i]
        if (!e || !accountPicker.enabled || !root.canOpenAccount(root.homeAccount(e))) return
        root.pickAccount(root.homeAccount(e))
    }
    // Another network while a wallet is open: close it, then switch.
    property string networkAfterClose: ""
    function switchNetwork(network) {
        if (network === root.displayedNetwork) return
        if (root.canPickNetwork) { root.selectNetwork(network); return }
        if (root.walletOpen) { root.networkAfterClose = network; root.autoOpenId = ""; backend.closeWallet() }
    }
    function selectNetwork(network) {
        if (root.canPickNetwork) backend.setActiveNetwork(network)
    }
    function switchNote() {
        if (root.pendingNetwork !== "") return "Switching to " + root.pendingNetwork + " when the wallet has closed"
        if (root.switchState.state !== "refused") return ""
        // Each reason shows only while it still holds, so a stale one never lingers.
        var c = root.switchState.code || ""
        if (c === "wallet_open" && root.walletOpen) return "Close the wallet before switching networks."
        if (c === "send_open" && root.walletState !== "no_wallet")
            return "A send is still open: approve, reject or cancel it, then switch networks."
        if (c === "busy" && root.opening) return "A wallet is opening: let it open, or cancel it, then switch networks."
        return ""
    }
    // Scrolls the sources sheet to its "end" or "top", as a person would; a driver entry point, as selectTab is.
    function scrollSources(where) {
        const f = networkSheet.scrollViewItem.contentItem as Flickable
        if (f) f.contentY = where === "end" ? Math.max(0, f.contentHeight - f.height) : 0
    }
    function closeSheets() {
        reviewSheet.close(); speedUpSheet.close(); forgetSheet.close(); networkSheet.close(); descriptorsSheet.close(); birthdaySheet.close()
        gapLimitSheet.close()
    }
    // Public descriptors, shown on Settings until it is left or the wallet closes.
    property var shownDescriptors: null
    property string descriptorsNote: ""
    onWalletOpenChanged: {
        root.shownDescriptors = null
        root.closeSheets()
        root.openTx = ""
        root.labelIndex = -1
        root.showUsed = false
        root.recipientCheck = ({})
        if (sendTo.text.trim() !== "") recipientCheckTimer.restart()
        if (root.walletOpen) root.selectTab(0)
    }
    // Another tab: an error already on screen is not carried to it. A refused switch stays: it holds on every tab.
    onPageChanged: {
        if (root.page !== 4) root.shownDescriptors = null
        root.sendErrorSeen = root.ready ? backend.sendError : ""
        root.lastErrorSeen = root.ready ? backend.lastError : ""
    }
    function notify(title, message) { toast.show(title, message) }

    // ================= pure helpers: the state tests drive these =================
    function isNum(v) { return v !== undefined && v !== null && v !== "" && isFinite(Number(v)) }
    function group(n) {
        if (!root.isNum(n)) return "—"
        var neg = Number(n) < 0
        var s = String(Math.floor(Math.abs(Number(n)))), out = ""
        while (s.length > 3) { out = "," + s.slice(-3) + out; s = s.slice(0, -3) }
        return (neg ? "-" : "") + s + out
    }
    // Satoshis as BTC, exact (integers stay below 2^53), trailing zeros trimmed: 60000 -> "0.0006".
    function btcOf(sat) {
        if (!root.isNum(sat)) return "—"
        var n = Math.round(Number(sat)), neg = n < 0
        n = Math.abs(n)
        var frac = String(n % 100000000)
        while (frac.length < 8) frac = "0" + frac
        frac = frac.replace(/0+$/, "")
        return (neg ? "-" : "") + Math.floor(n / 100000000) + (frac ? "." + frac : "")
    }
    function satsText(sat) {
        if (!root.isNum(sat)) return "—"
        return root.group(sat) + (Number(sat) === 1 ? " sat" : " sats")
    }
    // What the user typed as a whole number of satoshis, or "" when it is no amount.
    function satFromInput(text, unit) {
        var t = (text || "").trim()
        if (unit === "sat") {
            if (!/^[0-9]{1,16}$/.test(t)) return ""
            var s = t.replace(/^0+/, "")
            return s === "" || Number(s) > 2100000000000000 ? "" : s
        }
        var m = /^([0-9]{0,8})(?:\.([0-9]{0,8}))?$/.exec(t)
        if (!m || (m[1] === "" && (m[2] === undefined || m[2] === ""))) return ""
        var frac = m[2] || ""
        while (frac.length < 8) frac = frac + "0"
        var sat = Number(m[1] || "0") * 100000000 + Number(frac)
        return sat > 0 && sat <= 2100000000000000 ? String(sat) : ""
    }
    function ageText(secs) {
        if (!root.isNum(secs) || Number(secs) < 0) return ""
        var n = Number(secs)
        if (n < 60) return "under a minute"
        var m = Math.floor(n / 60)
        if (m < 60) return m + " min"
        var h = Math.floor(m / 60)
        if (h < 48) return h + (h === 1 ? " hour" : " hours")
        var d = Math.floor(h / 24)
        return d + (d === 1 ? " day" : " days")
    }
    // A wallet_status() reply's sync state. Never "synced" with no agreeing source, nor with a
    // tip older than an hour: a peerless chain looks complete exactly when it is stale.
    function syncState(st) {
        var s = st && st.state ? st.state : ""
        if (st && st.unavailable) return "unavailable"
        if (s === "awaiting_open") return "keys"
        if (s === "opening") return "opening"
        if (s === "closing") return "closing"
        if (s === "failed") return "failed"
        if (s !== "syncing" && s !== "ready") return ""
        var a = st.authority || {}
        var peers = root.isNum(a.peers) ? Number(a.peers) : 0
        if (peers <= 0 && root.chainSources.length > 0
                && root.chainSources.every(function (source) { return root.usesTor(source) })
                && (a.kind === "kyoto" || a.kind === "electrum_headers")) {
            if (root.torFailureSource || root.torUnusable) return "tor_blocked"
            if (root.torWaiting) return "tor_connecting"
        }
        // A header download: how far it read, not "can't confirm the chain" or a stale tip.
        if (a.headers && typeof a.headers === "object") return "headers"
        if (!root.isNum(a.height)) return peers > 0 ? "headers" : "connecting"
        // Last session's chain before any source answered this open: no news, not "none agrees".
        if (peers <= 0 && a.asked === false) return "connecting"
        if (peers <= 0) return root.kyotoDialling(st) ? "connecting" : "isolated"
        // The wallet's chain follows the headers; under Kyoto, its scan of filters says whether
        // payments were checked, a block or two behind the tip being the newest block's catch-up.
        var scan = root.kyotoScan(st)
        var tip = st.walletTip
        // Under a node, the wallet's chain follows the node's headers at once while its scan of the
        // node's filters can still be far behind (a scan from the activation height takes a while):
        // only the core's `synced` says the scan reached the tip (logos-bitcoin-wallet-core-module#39).
        var caughtUp = scan !== null ? scan.at !== null && scan.at + 2 >= scan.tip
                     : root.isNodeKind(a.kind) && "synced" in st ? st.synced === true
                     : root.isNum(tip) ? Number(tip) >= Number(a.height) : st.synced === true
        // Regtest's blocks come when someone mines one: its tip age says nothing.
        if (st.network === "regtest") return caughtUp ? "local" : "syncing"
        // Mid-scan, Kyoto's newer headers reach the chain with its next update: till then the tip
        // only looks old. Peers with nothing newer, or a finished scan, still read as a stall.
        var ahead = scan !== null && !caughtUp && root.isNum((st.kyoto || {}).headers) && Number(st.kyoto.headers) > scan.tip
        // The open's first catch-up, while news keeps coming (the core's `catchingUp`), is no stall yet.
        if (root.isNum(a.tipAgeSecs) && Number(a.tipAgeSecs) > 3600 && !ahead) return a.catchingUp === true ? "catching_up" : "stalled"
        return caughtUp ? "synced" : "syncing"
    }
    // A Kyoto start whose dials are still out; it stops once they have all failed.
    function kyotoDialling(st) {
        var a = st && st.authority ? st.authority : {}
        return a.kind === "kyoto" && !!st.kyoto && st.kyoto.running === true && !(Number(a.peers) > 0)
    }
    // Where the sync line's bar counts a rescan, the rescan pane leaves the figure to it.
    function syncLineCounts(st) {
        var s = root.syncState(st)
        return s === "syncing" || s === "headers"
    }
    function isNodeKind(k) { return k === "local_node" || k === "local" || k === "rpc_node" || k === "rpc" }
    // The history line's source, named as the chain line names it.
    function historyName(id) {
        if (id === "kyoto") return "Bitcoin peers"
        if (root.isNodeKind(id)) return "your node"
        return root.sourceLabel(id)
    }
    function historyLine(id) {
        if (id === "kyoto") return "Payments found on this device, through block filters"
        if (root.isNodeKind(id)) return "Payments found through your node"
        return "Payments looked up at " + root.historyName(id)
    }
    function sourceLabel(id) {
        var s = root.sourceList.concat(root.walletSources).filter(function (x) { return x.id === id })[0]
        return s && s.label ? s.label : String(id || "")
    }
    // Who decides the chain, as the sync line names it: "8 Bitcoin peers", "your node".
    function authorityName(st) {
        var a = st && st.authority ? st.authority : {}
        var n = root.isNum(a.peers) ? Number(a.peers) : 0
        if (a.kind === "kyoto") return n + (n === 1 ? " Bitcoin peer" : " Bitcoin peers")
        if (a.kind === "electrum_headers") return n + (n === 1 ? " Electrum server" : " Electrum servers")
        if (root.isNodeKind(a.kind)) return "your node"
        return ""
    }
    function noAnswer(st) {
        var k = st && st.authority ? st.authority.kind : ""
        if (k === "kyoto") return "no peer answered"
        if (k === "electrum_headers") return "no server answered"
        if (root.isNodeKind(k)) return "your node didn't answer"
        return "no source answered"
    }
    function syncLabel(st) {
        var label = root.syncStateLabel(st)
        var s = root.syncState(st), name = root.authorityName(st)
        var named = s === "stalled" || s === "catching_up" || s === "syncing" || s === "local" || s === "synced"
        return named && name !== "" ? label + " · from " + name : label
    }
    function syncStateLabel(st) {
        var a = st && st.authority ? st.authority : {}
        var age = root.ageText(a.tipAgeSecs)
        var h = root.group(a.height)
        switch (root.syncState(st)) {
        case "unavailable": return "The wallet backend is not answering"
        case "keys": return "Waiting for the Signer app"
        case "opening": return "Opening the wallet…"
        case "closing": return "Closing…"
        case "failed": return "Failed" + (st.lastError ? ": " + st.lastError : "")
        case "tor_blocked": return (root.torUnusable ? root.torLine() : "Cannot reach Tor") + " · the wallet cannot connect to its chain sources"
        case "tor_connecting": return root.torLine() + " · the wallet reaches its chain sources once Tor is ready"
        case "connecting": return "Connecting to the chain's sources…" + (root.isNum(a.height) ? " · last known block " + h : "")
        case "headers": {
            var filters = root.kyotoFilterShare(st)
            if (filters !== null) return "Checking block filters… " + filters + "%"
            var est = root.estimatedTip(st)
            var about = root.isNum((a.headers || {}).target) ? null : root.headersShare(a.headers, a.base, est)
            return "Reading the chain's headers…" + root.headersRead(a.headers, est) + (about !== null ? " · about " + about + "%" : "")
        }
        case "isolated": return "Can't confirm the chain · " + root.noAnswer(st) + " · last block " + h + (age ? ", " + age + " old" : "")
        case "stalled": return "Stalled · block " + h + ", tip " + age + " old"
        case "catching_up": {
            var best = root.sourcesBest(st)
            return "Catching up · block " + h + (best !== null && best > Number(a.height) ? " of " + root.group(best) : ", tip " + age + " old")
        }
        case "syncing": {
            var scan = root.kyotoScan(st)
            if (scan !== null) return root.scanLine(scan)
            // A node's filter scan says no height of its own yet: say what it does and from where.
            if (root.isNodeKind(a.kind) && !root.isNum(st.syncPercent))
                return "Checking blocks for your payments, from block " + root.group(root.isNum(st.rescanFrom) ? st.rescanFrom : (st.birthday || 0))
                       + " to " + h + ". Payments show once it reaches them."
            return "Syncing" + (root.isNum(st.syncPercent) ? " " + st.syncPercent + "%" : "")
                   + (root.isNum(st.walletTip) ? " · block " + root.group(st.walletTip) + " of " + h
                                               : " · the chain is at block " + h)
        }
        case "local": return "Local chain · block " + h
        case "synced": return "Synchronized · block " + h
        }
        return ""
    }
    // The best height Kyoto's peers or the node showed, where the core says; null otherwise.
    function sourcesBest(st) {
        var a = st && st.authority ? st.authority : {}
        var src = a.kind === "kyoto" ? st.kyoto : root.isNodeKind(a.kind) ? st.node : null
        return src && typeof src === "object" && root.isNum(src.headers) ? Number(src.headers) : null
    }
    // A header download's progress: "84,000 of 157,000", or Kyoto's own height against the core's
    // estimate of the tip ("block 712,000 of about 973,900"), its peers' tips being unknown.
    function headersRead(p, est) {
        if (!p || typeof p !== "object" || !root.isNum(p.have)) return ""
        if (root.isNum(p.target)) return " " + root.group(p.have) + " of " + root.group(p.target)
        return root.isNum(est) && Number(est) > Number(p.have) ? " block " + root.group(p.have) + " of about " + root.group(est)
                                                               : " block " + root.group(p.have)
    }
    // A target's share counts from genesis, as before; an estimate's from where the chain starts.
    function headersShare(p, base, est) {
        if (!p || typeof p !== "object" || !root.isNum(p.have)) return null
        if (root.isNum(p.target) && Number(p.target) > 0) return Math.min(99, Math.floor(Number(p.have) * 100 / Number(p.target)))
        if (!root.isNum(est) || !root.isNum(base) || Number(est) <= Number(base)) return null
        return Math.max(0, Math.min(99, Math.floor((Number(p.have) - Number(base)) * 100 / (Number(est) - Number(base)))))
    }
    // Kyoto's scan of block filters for the wallet: the last block checked, as the core stored it,
    // and its share from the scan's start. Null unless Kyoto feeds the history and says how far.
    function kyotoScan(st) {
        var a = st && st.authority ? st.authority : {}
        var k = st && st.kyoto && typeof st.kyoto === "object" ? st.kyoto : null
        if (a.kind !== "kyoto" || !k || !("scanned" in k) || !root.isNum(a.height)) return null
        var tip = Number(a.height)
        var from = root.isNum(st.rescanFrom) ? Number(st.rescanFrom) : root.isNum(st.birthday) ? Number(st.birthday) : 0
        var at = root.isNum(k.scanned) ? Number(k.scanned) : null
        var share = at === null || tip <= from ? null : Math.max(0, Math.min(99, Math.floor((at - from) * 100 / (tip - from))))
        // Filter headers are the first quarter of Kyoto's progress.
        var headers = k.phase === "filter_headers" && root.isNum(k.progress) && Number(k.progress) > 0 ? Math.min(99, Math.floor(Number(k.progress) * 400)) : null
        return { at: at, from: from, tip: tip, share: share, filterHeaders: k.phase === "filter_headers", filterHeaderShare: headers }
    }
    // A start fetches every filter header first: a long while on the same block, said so.
    function scanLine(scan) {
        var line = scan.at === null ? "Checking block filters from block " + root.group(scan.from) + "…"
                 : "Checking block filters… block " + root.group(scan.at) + " of " + root.group(scan.tip)
                   + (scan.share !== null ? " · " + scan.share + "%" : "")
        return line + (scan.filterHeaders ? " · fetching filter headers" + (scan.filterHeaderShare !== null ? " " + scan.filterHeaderShare + "%" : "") : "")
    }
    function estimatedTip(st) {
        var k = st && st.kyoto && typeof st.kyoto === "object" ? st.kyoto : {}
        return root.isNum(k.estimatedTip) ? Number(k.estimatedTip) : null
    }
    // Kyoto's first sync checking block filters before the chain has a tip: its own share of them.
    function kyotoFilterShare(st) {
        var k = st && st.kyoto && typeof st.kyoto === "object" ? st.kyoto : {}
        return root.isNum(k.progress) && Number(k.progress) > 0 ? Math.min(99, Math.floor(Number(k.progress) * 100)) : null
    }
    // The header phase's bar: filters once Kyoto checks them, else headers; null = indeterminate.
    function headerPhaseShare(st) {
        var filters = root.kyotoFilterShare(st)
        if (filters !== null) return filters
        var a = st && st.authority ? st.authority : {}
        return root.headersShare(a.headers, a.base, root.estimatedTip(st))
    }
    function syncChip(st) {
        var a = st && st.authority ? st.authority : {}
        var estimated = !root.isNum((a.headers || {}).target)
        var share = root.headersShare(a.headers, a.base, root.estimatedTip(st))
        var filters = root.kyotoFilterShare(st)
        switch (root.syncState(st)) {
        case "unavailable": return "Not answering"
        case "closing": return "Closing…"
        case "failed": return "Failed"
        case "tor_blocked": return "Tor unavailable"
        case "tor_connecting": return "Tor " + (root.tor.progress || 0) + "%"
        case "headers": return filters !== null ? "Filters " + filters + "%"
                             : share !== null ? "Headers " + (estimated ? "~" : "") + share + "%"
                             : (st.authority.headers ? "Reading headers…" : "Connecting…")
        case "connecting": return "Connecting…"
        case "isolated": return "No answer"
        case "stalled": return "Stalled"
        case "catching_up": return "Catching up"
        case "syncing": {
            var scan = root.kyotoScan(st)
            if (scan !== null) return scan.share !== null ? "Filters " + scan.share + "%" : "Checking filters…"
            if (root.isNodeKind(a.kind) && !root.isNum(st.syncPercent)) return "Scanning…"
            return "Syncing" + (root.isNum(st.syncPercent) ? " " + st.syncPercent + "%" : "")
        }
        case "local": return "Local chain"
        case "synced": return "Synced"
        }
        return ""
    }
    function syncColor(st) {
        var s = root.syncState(st)
        if (s === "synced" || s === "local") return Theme.palette.success
        if (s === "isolated" || s === "stalled" || s === "failed" || s === "unavailable" || s === "tor_blocked") return Theme.palette.error
        if (s === "tor_connecting") return Theme.palette.warning
        return Theme.palette.textSecondary
    }
    // A pruned gap's blocks, from its first to the prune height.
    function gapBlocks(g) {
        if (!g || !root.isNum(g.from)) return "older blocks"
        return root.isNum(g.below) && Number(g.below) - 1 > Number(g.from)
               ? "blocks " + root.group(g.from) + "–" + root.group(Number(g.below) - 1) : "block " + root.group(g.from)
    }

    // What a send came to: its errorCode, else its text. An unknown send given up is "forgotten".
    function sendOutcome(s) {
        var st = s && s.state ? s.state : ""
        if (st === "") return ""
        if (st === "preparing" || st === "awaiting_approval" || st === "committing") return "live"
        if (st === "sent") return "sent"
        if (st === "unknown") return s.abandoned === true ? "forgotten" : "unknown"
        var code = s.errorCode || "", text = String(s.error || "")
        if (code === "expired" || (code === "" && /^expired/.test(text))) return "expired"
        if (code === "rejected" || (code === "" && /^rejected/.test(text))) return "rejected"
        if (st === "cancelled" || code === "cancelled") return "cancelled"
        return "failed"
    }
    function sendHeadline(s) {
        switch (root.sendOutcome(s)) {
        case "live":
            if (s.cancelling) return "Cancelling…"
            if (s.state === "preparing") return "Building the transaction…"
            if (s.state === "committing") return "Approved · broadcasting…"
            return s.approval === "rendered" || s.approval === "signing" ? "The signer app is showing it"
                                                                         : "Approve it in the signer app"
        case "sent": return s.kind === "fee_bump" ? "Fee raised" : "Sent"
        case "unknown": return "The outcome is unknown: it may have left"
        case "forgotten": return "Forgotten"
        case "expired": return "Nobody approved it within 60 s"
        case "rejected": return "Rejected in the signer app"
        case "cancelled": return "Cancelled"
        }
        var code = s && s.errorCode ? s.errorCode : ""
        if (root.deviceFailed(s)) return root.deviceName(root.openedAccount) + " could not sign: it is not connected"
        if (code === "insufficient_funds") return "Not enough confirmed bitcoin for this and its fee"
        if (root.dustFailed(s)) return "The amount is too small for this address"
        if (code === "no_route") return "No source can broadcast it"
        if (code === "not_sent") return "Not sent: no peer took it over Tor"
        if (code === "busy") return "The wallet was busy"
        if (code === "refused") return "A source refused the transaction"
        if (code === "no_wallet") return "The wallet closed before it was sent"
        if (code === "signer_unavailable") return "The signer could not be reached"
        if (code === "invalid") return "The request was not valid"
        if (code === "coins_changed") return "The wallet's coins changed while it waited"
        if (code === "core_lost") return "The wallet core stopped answering"
        if (code === "backend_restarted") return "The wallet backend restarted"
        return "The send failed"
    }
    // Too small for the address: the core's code, or an older core's library text.
    function dustFailed(s) {
        var code = s && s.errorCode ? s.errorCode : ""
        return root.sendOutcome(s) === "failed" && (code === "dust" || ((code === "" || code === "failed") && /dust limit/i.test(String(s.error || ""))))
    }
    // A failure from the open wallet's device while it is unplugged: say to connect it, not that it failed.
    function deviceFailed(s) {
        if (!s || !root.openedDeviceAbsent || root.sendOutcome(s) !== "failed") return false
        return s.errorCode === "signer_unavailable" || String(s.error || "").indexOf(root.openedAccount.signer + ":") === 0
    }
    // The backend's own words under the headline, unless the headline already says it all.
    function sendDetail(s) {
        var o = root.sendOutcome(s)
        if (root.deviceFailed(s)) return "Nothing went out. " + root.signHint(root.openedAccount) + ", then try again."
        if (o === "expired") return "The signer app never showed the request, so it expired. Ask again to send it once more."
        if (o === "unknown") return "Rebroadcast it, or replace it with a higher fee. Do not pay again from other coins while it could still confirm."
        if (o === "forgotten") return "Its coins are spendable again. If it still confirms, a later send from those coins fails; "
                                      + "if a later send confirms first, it replaces this one."
        if (o === "rejected" || o === "live" || o === "sent" || o === "cancelled") return ""
        var code = s.errorCode || ""
        if (code === "coins_changed") return "A coin it spent is no longer the wallet's to spend. Nothing went out: try again."
        if (code === "core_lost") return "It stopped before the send was approved, so nothing went out: try again."
        if (code === "backend_restarted") return "The wallet core no longer has this send, and nothing went out: try again."
        if (code === "busy") return "Nothing went out: try again in a moment."
        if (code === "not_sent") return /Tor can't be reached/.test(String(s.error || "")) ? "Nothing went out: Tor can't be reached. Try again once it connects."
                                                                                       : "Nothing went out: the peers tried over Tor didn't take it in time. Try again."
        if (root.dustFailed(s)) return code === "dust" ? String(s.error || "") : "The amount is below the smallest this address can receive."
        return String(s.error || "")
    }
    // A failure worth repeating as it was: the same request, a new approval.
    function canRetry(s) {
        var o = root.sendOutcome(s)
        if (root.deviceFailed(s)) return true
        if (o === "expired") return true
        return o === "failed" && ["coins_changed", "core_lost", "backend_restarted", "busy", "signer_unavailable", "not_sent"].indexOf(s.errorCode || "") >= 0
    }
    // What the backend offers for an unknown send; a backend without `offer` offers all three.
    function offers(s, what) {
        if (!s || s.state !== "unknown" || s.abandoned === true) return false
        return Array.isArray(s.offer) ? s.offer.indexOf(what) >= 0 : true
    }
    // The lane: Build, Approve in Signer, Broadcast, Sent; past the last stage once sent.
    function sendStage(s) {
        var st = s && s.state ? s.state : ""
        if (st === "preparing") return 0
        if (st === "awaiting_approval") return 1
        if (st === "committing" || st === "unknown") return 2
        if (st === "sent") return 4
        if (s && s.txid && s.broadcast) return 2
        // Failed once the signer approved it: at Broadcast, not at Approve.
        if (s && (s.sawSettled === true || s.sawBroadcasting === true)) return 2
        return s && s.summary ? 1 : 0
    }
    function speedUpRate(row) {
        var fast = Number(root.feeRates.fast || 0)
        return Math.max(2, Math.ceil(fast))
    }
    function canSpeedUp(r) {
        return r && r.state === "sent" && r.intent !== "receive" && !r.replacedBy
    }

    // What each transaction was for: the wallet core decides it from the transaction itself.
    function intentLine(r) {
        var fee = root.isNum(r.feeSat) ? " · fee " + root.satsText(r.feeSat) : ""
        var amount = root.btcOf(r.amountSat) + " BTC"
        if (r.intent === "send") return "−" + amount + fee
        if (r.intent === "self") return amount + " to yourself" + fee
        if (r.intent === "combine") return (r.coins || 0) + " coins combined" + fee
        if (r.intent === "fee_bump") return "Fee raised to " + (root.isNum(r.feeSat) ? root.satsText(r.feeSat) : "—")
        if (r.intent === "receive") return "+" + amount
        return amount
    }
    function rowState(r) {
        if (r.state === "confirmed") {
            var n = Number(r.confirmations || 0)
            return n >= 6 ? "confirmed" : (n === 1 ? "1 confirmation" : n + " confirmations")
        }
        if (r.state === "waiting") return "waiting for the wallet's chain"
        if (r.state === "unchecked") return "Reported by " + (root.reporterOf(r) || "a server") + ", not checked"
        if (r.state === "pending") return "pending" + (r.reportedBy ? " · reported by " + r.reportedBy : "")
        if (r.state === "sent") return "sent · not confirmed"
        if (r.state === "replaced") return "replaced"
        return r.state || ""
    }
    // The confirming block, and the reorg that moved the payment there.
    function blockLine(r) {
        var hash = r.blockHash || ""
        if (!root.reanchored(r.txid)) return hash
        var d = root.isNum(root.lastReorg.depth) ? Number(root.lastReorg.depth) : 0
        return "Moved to a new block by a reorg" + (d > 0 ? " of " + d + (d === 1 ? " block" : " blocks") : "")
               + ": re-anchored at height " + root.group(r.height) + ", block " + hash
    }
    function rowStateColor(r) {
        if (r.state === "confirmed") return Theme.palette.success
        if (r.state === "replaced") return Theme.palette.textTertiary
        return Theme.palette.warning
    }
    function whenOf(t) { return root.isNum(t) && Number(t) > 0 ? new Date(Number(t) * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat) : "" }
    function shortId(s) { return s && s.length > 20 ? s.slice(0, 10) + "…" + s.slice(-8) : (s || "") }
    function familyLabel(f) {
        if (f === "bitcoin") return "Native segwit"
        if (f === "bitcoin_taproot") return "Taproot"
        return f || "—"
    }

    // Sources that define the chain, as the node module routes them: the local node, else
    // Kyoto, else every Electrum server in use. Suspect sources are not routed.
    function chainSourcesOf(list) {
        var on = list.filter(function (s) { return s.use === true && s.suspect !== true })
        var local = on.filter(function (s) { return s.kind === "local" })
        if (local.length) return local
        var rpc = on.filter(function (s) { return s.kind === "rpc" })
        if (rpc.length) return rpc
        var kyoto = on.filter(function (s) { return s.kind === "kyoto" })
        if (kyoto.length) return kyoto
        return on.filter(function (s) { return s.kind === "electrum" })
    }
    // Operators, not hosts: hosts of one operator count once.
    function operatorsOf(list) {
        var seen = [], out = []
        list.forEach(function (s) {
            var k = String(s.operator || "").toLowerCase()
            if (k !== "" && seen.indexOf(k) < 0) { seen.push(k); out.push(s.operator) }
        })
        return out
    }
    function kindLabel(k) {
        if (k === "kyoto") return "Kyoto"
        if (k === "electrum") return "Electrum"
        if (k === "rpc") return "Bitcoin Core RPC"
        if (k === "local") return "Your node"
        return k || ""
    }
    function isServer(s) { return s.kind === "electrum" || s.kind === "rpc" }
    function isNodeSource(id) { return id === "local" || root.sourceList.some(function (s) { return s.id === id && (s.kind === "local" || s.kind === "rpc") }) }
    function usesTor(s) { return s.kind !== "local" && !s.lan && (s.route === "tor" || s.route === "onion") }
    function sourceDescription(s) {
        if (s.kind === "kyoto") return "Downloads block filters and matching blocks from Bitcoin peers; scans for your payments on this device without sending your addresses."
        if (s.kind === "electrum") return "A wallet server for fees. With History on, it also looks up your payments. Supplies the chain while Electrum servers are chosen."
        // Your node is described once, under Your own node.
        return ""
    }
    function isOnion(s) { return /\.onion(:[0-9]+)?(\/|$)/i.test(String(s.url || "").replace(/^[a-z]+:\/\//i, "")) }
    function routeText(s) {
        if (s.kind === "local") return "over Logos IPC"
        if (s.lan) return "reached directly, on your network"
        if (root.isOnion(s)) return "an onion service, always through Tor"
        return s.route === "direct" ? "without Tor" : "through Tor"
    }
    function healthOf(id) {
        var list = Array.isArray(root.health.sources) ? root.health.sources : []
        for (var i = 0; i < list.length; i++) if (list[i] && list[i].id === id) return list[i]
        return null
    }
    // The open wallet's own view of a source: { state, history, suspect, ... }.
    function walletViewOf(id) {
        var w = root.health.wallet && Array.isArray(root.health.wallet.sources) ? root.health.wallet.sources : []
        for (var i = 0; i < w.length; i++) if (w[i] && w[i].id === id) return w[i]
        return null
    }
    function healthLine(s) {
        var w = root.walletViewOf(s.id)
        var h = root.healthOf(s.id)
        var parts = []
        if (s.kind === "rpc" && h && h.serverVersion) parts.push(h.serverVersion)
        if (w && (w.state === "stale" || w.state === "failing" || w.state === "down")) parts.push(w.state === "stale" ? "behind" : w.state)
        if (!h) parts.push("not checked yet")
        else if (h.state === "ok") parts.push((root.isNum(h.rttMs) ? h.rttMs + " ms" : "reachable") + (root.isNum(h.tipHeight) ? " · block " + root.group(h.tipHeight) : ""))
        else if (h.state === "unreachable") parts.push("unreachable" + (h.error ? ": " + h.error : ""))
        else if (h.state === "wrong_network") parts.push("on another network")
        else if (h.state === "no_route") parts.push("no route" + (h.error ? ": " + h.error : ""))
        else if (h.state === "no_peers") parts.push(h.error ? h.error : "no peer to dial")
        else if (h.state === "not_probed") parts.push(s.kind === "kyoto" && root.isNum(h.peers) ? h.peers + " known peers · not a connection count" : "not probed here")
        else parts.push("not checked yet")
        return parts.join(" · ")
    }
    function walletSourceLine(w) {
        var parts = [w.suspect === true ? "suspect" + (w.suspectReason ? ": " + w.suspectReason : "")
                     : w.state === "stale" ? "behind" : (w.state || "unknown")]
        if (w.encrypted === false) parts.push("not encrypted")
        if (w.state !== "ok" && w.suspect !== true && w.error) parts.push(w.error)
        return parts.join(" · ")
    }
    function torLine() {
        var t = root.tor
        if (!t) return ""
        if (root.torSocksOff) return "Tor is off for apps"
        if (t.state === "ready") return "Connected to Tor"
        if (t.state === "connecting") return "Connecting to Tor… " + (t.progress || 0) + "%"
        if (t.answered !== true) return "Tor is not available"
        return t.state === "blocked" ? "Tor can't connect" : "Tor could not start"
    }
    function torColor() {
        if (root.torSocksOff) return Theme.palette.error
        if (!root.torWaiting) return Theme.palette.success
        return root.tor.state === "connecting" ? Theme.palette.warning : Theme.palette.error
    }
    // What stops the built-in Tor, and what the user can do about it.
    function torTrouble() {
        var t = root.tor
        if (!t) return ""
        if (root.torSocksOff)
            return "The Tor app has its connections for apps turned off, so nothing reaches Tor. Turn it on in the Tor app, "
                   + "or use your own Tor under Which Tor."
        if (t.answered !== true)
            return "The Tor that comes with Logos is not answering. Sources that need Tor are not reached until it does."
        return (t.detail ? t.detail + ". " : "") + "Sources that need Tor are not reached until it can. The app keeps trying. "
               + "If Tor is blocked on this network, use your own Tor with a bridge, or choose Nothing under Use Tor for."
    }
    // The built-in Tor has its own app.
    function manageTor() { if (root.ready) backend.askTorManage() }
    // The node in Logos has its own app.
    function manageNode() { if (root.ready) backend.askNodeConfigure(root.sourcesNetwork || root.activeNetwork) }
    function alertTitle(a) {
        if (a.kind === "suspect") return "A source is suspect"
        if (a.kind === "authority_behind") return "Your wallet may be behind"
        if (a.kind === "anchor_mismatch") return "A source reported a payment on another chain"
        if (a.kind === "authority_suspect") return "Kyoto's peers named a chain the wallet refuses"
        if (a.kind === "unchecked_anchor") return "Payments older than this wallet's chain"
        return "A source needs attention"
    }
    // The tip watch's alert in words that follow who decides the chain.
    function alertMessage(a) {
        if (a.kind !== "authority_behind") return (a.source || "") + ": " + (a.detail || "")
        // Your node, asked alone, judges itself: the detail is its own report.
        if (root.isNodeSource(a.source)) {
            var d = String(a.detail || "your node may be behind")
            return d.charAt(0).toUpperCase() + d.slice(1) + "; it may be cut off from the network."
        }
        var k = root.status.authority ? root.status.authority.kind : ""
        var who = root.isNodeKind(k) ? "your node" : k === "electrum_headers" ? "the Electrum servers" : "your peers"
        return root.sourceLabel(a.source) + " has seen blocks " + who + (who === "your node" ? " hasn't" : " haven't")
               + " sent for 30 minutes; " + who + " may be cut off from the network."
    }
    // A settings SLOT's reply: "" or the refusal, shown at `at`; `refused` runs on a refusal, `done` otherwise.
    function networkCall(reply, at, refused, done) {
        root.networkNote = ""
        logos.watch(reply,
                    function (e) {
                        root.networkNoteAt = at
                        root.networkNote = e || ""
                        if (e && refused) refused()
                        if (!e && done) done()
                    },
                    function () {
                        root.networkNoteAt = at
                        root.networkNote = "The wallet backend did not answer."
                        if (refused) refused()
                    })
    }
    function setSource(id, changes) { root.networkCall(backend.setSource(id, JSON.stringify(changes)), "sources") }
    // [{ id, changes }] one after another, stopping at the first refusal.
    function setSourcesInOrder(steps, refused) {
        if (steps.length === 0) return
        root.networkCall(backend.setSource(steps[0].id, JSON.stringify(steps[0].changes)), "sources", refused,
                         function () { root.setSourcesInOrder(steps.slice(1), refused) })
    }
    function sourcesOn(kind) { return root.sourceList.filter(function (s) { return s.kind === kind && s.use === true }) }
    function turnOff(list) { return list.map(function (s) { return { id: s.id, changes: { use: false } } }) }
    function nodeTarget() {
        var list = root.sourceList.filter(function (s) { return s.kind === root.nodePlace })
        return list.filter(function (s) { return s.use === true })[0] || list[0] || null
    }
    // "peers" or "electrum" from the public switches alone, whether or not your node is on.
    function publicModeOf(list) {
        var on = function (kind) { return list.some(function (s) { return s.kind === kind && s.use === true }) }
        return on("kyoto") ? "peers" : on("electrum") ? "electrum" : ""
    }
    // The radio is the state. Your node turns only the other node off: the engine asks it alone and
    // keeps the public switches for a switch back. Public sources turn the nodes off.
    function chooseChain(mode) {
        root.chainPicked = mode
        var nodes = root.sourcesOn("local").concat(root.sourcesOn("rpc"))
        var kyotoOn = root.sourceList.filter(function (s) { return s.kind === "kyoto" && s.use !== true })
                                     .map(function (s) { return { id: s.id, changes: { use: true } } })
        var steps = []
        if (mode === "node") {
            var target = root.nodeTarget()
            if (!target) return
            steps = root.turnOff(nodes.filter(function (s) { return s.id !== target.id }))
                    .concat(target.use === true ? [] : [{ id: target.id, changes: { use: true } }])
        } else if (mode === "public") {
            // What was on before your node; Bitcoin peers when nothing was.
            steps = (root.publicModeOf(root.sourceList) === "" ? kyotoOn : []).concat(root.turnOff(nodes))
        } else if (mode === "peers") {
            steps = kyotoOn.concat(root.turnOff(nodes))
        } else {
            steps = root.turnOff(root.sourcesOn("kyoto")).concat(root.turnOff(nodes))
        }
        root.setSourcesInOrder(steps, function () { root.chainPicked = "" })
    }
    function pickNodePlace(place) {
        root.nodePlacePicked = place
        if (root.chainChoice === "node") root.chooseChain("node")
    }
    // The node in Logos: missing on this network, its state from the open wallet, else from its health.
    // "In Logos" is this network's chain source, but the chain isn't coming from it: the node is
    // stopped or still syncing. The Bitcoin Node app owns starting it, so the wallet sends people there.
    // The chain should come from the node in Logos and doesn't (yet).
    readonly property bool localNodeExpected: walletOpen && chainMode === "node" && nodePlace === "local"
                                              && !isNodeKind((status.authority || {}).kind)
                                              && syncState(status) !== "synced" && syncState(status) !== "local"
    // The node's state isn't known yet (the first health read after an open or a switch). A backend
    // that never passes localNode on (before bitcoin_wallet_backend#15) says so with a health read
    // that has none: then the generic warning stands, as before.
    readonly property bool localNodeChecking: localNodeExpected && localNodePhase === ""
                                              && !(health && health.sources && !("localNode" in health))
    // Something the person must know or do: the node isn't running, failed, is on its way, or runs
    // another network. A running node the wallet is still connecting to is the normal sync line.
    readonly property bool localNodeIdle: localNodeExpected && !localNodeChecking && localNodePhase !== "running"
    // The node runs and the core hasn't taken it as the chain yet (it asks it on a timer after an
    // open): connecting, said calmly, not the core's "no server answered" from before.
    readonly property bool localNodeConnecting: localNodeExpected && localNodePhase === "running"
    // The node in Logos as the node module sees it (bitcoind_module's status), from a backend that
    // passes it on; null from an older one, and the wallet then can't tell stopped from syncing.
    readonly property var localNode: health && health.localNode && typeof health.localNode === "object" ? health.localNode : null
    readonly property var localNodeStatus: localNode && localNode.status && typeof localNode.status === "object" ? localNode.status : null
    // "failed", "stopped", "starting", "syncing", "wrong_network", "running" or "" (not known).
    readonly property string localNodePhase: {
        if (!localNode) return ""
        var st = localNodeStatus
        if (st && st.state === "failed") return "failed"
        // "flushing": a stop writing its cache, which can take a while mid-sync. Still stopping.
        if (!st || !st.state || st.state === "stopped" || st.state === "stopping" || st.state === "flushing") return "stopped"
        if (st.state === "starting") return "starting"
        if (localNode.available !== true) {
            // Another network only when the node says which and it isn't this one; otherwise it
            // is on its way.
            var here = root.status.network || root.activeNetwork
            return st.network && here && st.network !== here ? "wrong_network" : "starting"
        }
        return st.initialSync === true || (isNum(st.headers) && isNum(st.blocks) && Number(st.blocks) < Number(st.headers)) ? "syncing" : "running"
    }
    function localNodeTitle() {
        switch (root.localNodePhase) {
        case "failed": return "Your node failed to start"
        case "stopped": return "Your node isn't running"
        case "starting": return "Your node is starting"
        case "syncing": return "Your node is syncing"
        case "wrong_network": return "Your node runs another network"
        }
        return "Your node isn't serving the chain"
    }
    function localNodeMessage() {
        var net = root.status.network || "this network", st = root.localNodeStatus || {}
        switch (root.localNodePhase) {
        case "failed": return (st.lastError ? st.lastError + "\n" : "")
                              + "Starting it again won't help until the cause is fixed. The Bitcoin Node app shows its state and log."
        case "stopped": return "This wallet reads " + net + " from the Bitcoin node in Logos. Start it in the Bitcoin Node app; the balance catches up once it is synced."
                               + (st.lastError ? "\nLast error: " + st.lastError : "")
        case "starting": return "It reads its blocks from disk first. The balance catches up once it is synced."
        case "syncing": {
            var share = root.isNum(st.verificationProgress) && Number(st.verificationProgress) >= 0 ? Math.floor(Number(st.verificationProgress) * 100) : null
            return "Block " + root.group(st.blocks) + (root.isNum(st.headers) && Number(st.headers) > 0 ? " of " + root.group(st.headers) : "")
                   + (share !== null ? " (" + share + "%)" : "") + ". The balance catches up once it is synced."
        }
        case "wrong_network": return "It runs " + (st.network || "another network") + "; this wallet is on " + net
                                     + ". One node runs at a time: switch it in the Bitcoin Node app."
        }
        return "This wallet reads " + net + " from the Bitcoin node in Logos, and it isn't answering: it is stopped, or still syncing. "
               + "Start it or watch its sync in the Bitcoin Node app; the balance catches up once it is synced."
    }
    function localNodeChip() {
        switch (root.localNodePhase) {
        case "failed": return "Node failed"
        case "stopped": return "Node stopped"
        // On its way, the network and a number say enough; the block below says it is the node.
        case "starting": return "Starting"
        case "syncing": {
            var p = (root.localNodeStatus || {}).verificationProgress
            return root.isNum(p) && Number(p) >= 0 ? Math.floor(Number(p) * 100) + "%" : "Syncing"
        }
        case "wrong_network": return "Node on " + ((root.localNodeStatus || {}).network || "another network")
        }
        return "Node not ready"
    }
    // The balance as of the last block the wallet checked, while its chain isn't current.
    readonly property bool balanceStale: walletOpen && isNum((status.authority || {}).height)
                                         && syncState(status) !== "synced" && syncState(status) !== "local"
    function localNodeLine() {
        var s = root.sourceList.filter(function (x) { return x.kind === "local" })[0]
        if (!s) return "The node in Logos is not available on this network."
        var n = root.walletOpen && root.status.node && root.isNodeKind((root.status.authority || {}).kind) ? root.status.node : null
        if (n && root.isNum(n.blocks)) return n.synced === true ? "Synced, at block " + root.group(n.blocks)
                                                                : "Syncing: block " + root.group(n.blocks) + " of " + root.group(n.headers)
        // The node module's own view of it, where the backend passes it on: no "not probed here".
        if (root.localNodePhase === "running") return "Running" + (root.isNum((root.localNodeStatus || {}).blocks) ? ", at block " + root.group(root.localNodeStatus.blocks) : "")
        if (root.localNodePhase !== "") return root.localNodeChip()
        return s.use === true ? root.healthLine(s) : "It must be running and synced whenever you use the wallet."
    }
    // A typed address's host, without scheme, login, port or path.
    function hostOf(address) {
        var a = String(address || "").trim().toLowerCase().replace(/^[a-z][a-z0-9+.-]*:\/\//, "").replace(/^[^@\/]*@/, "").split(/[\/?#]/)[0]
        if (a.charAt(0) === "[") return a.slice(1, a.indexOf("]") > 0 ? a.indexOf("]") : a.length)
        return (a.match(/:/g) || []).length > 1 ? a : a.split(":")[0]
    }
    // "lan", "onion" or "internet", by the node module's rules; it decides again once the node is added.
    function addressPlace(address) {
        var h = root.hostOf(address)
        if (h === "") return ""
        if (/\.onion$/.test(h)) return "onion"
        if (h === "localhost" || /\.(local|lan|home\.arpa|internal)$/.test(h)) return "lan"
        var v4 = h.match(/^(\d+)\.(\d+)\.(\d+)\.(\d+)$/)
        if (v4) {
            var a = Number(v4[1]), b = Number(v4[2])
            return a === 127 || a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168)
                   || (a === 100 && b >= 64 && b <= 127) || (a === 169 && b === 254) ? "lan" : "internet"
        }
        if (h.indexOf(":") >= 0) return h === "::1" || /^f[cd]/.test(h) || /^fe[89ab]/.test(h) ? "lan" : "internet"
        return "internet"
    }
    function placeLine(place) {
        if (place === "lan") return "Reached directly. Tor can't reach your network."
        if (place === "onion") return "Always reached through Tor."
        return ""
    }
    function feeSourceLine() {
        if (root.chainMode === "node") return "From your node."
        var all = root.sourcesOn("electrum").filter(function (s) { return s.suspect !== true })
        // With Nothing, the node module gives an onion server no route.
        var on = all.filter(function (s) { return root.torUse !== "none" || !root.isOnion(s) })
        if (on.length) return "From " + on.map(function (s) { return s.label || s.id }).join(", ") + "."
        if (root.sourcesNetwork === "signet" && root.chainMode === "peers") return "The lowest rate peers relay: signet has no useful fee estimates."
        if (all.length) return "No server gives fees: onion servers aren't reached with Use Tor for Nothing, so you give a rate of your own when you send."
        return "No server gives fees: you give a rate of your own when you send."
    }
    function pendingLine() {
        var names = root.historyServers.map(function (s) { return s.label || s.id }).join(", ")
        var learn = root.historyServers.length === 1 ? ", which learns your addresses." : ", which learn your addresses."
        if (root.chainChoice === "node") return "Your node shows them, privately: there is nothing to turn on."
        if (root.chainChoice === "electrum")
            return names ? "Your payments, confirmed or not, are looked up at " + names + learn
                         : "With Electrum servers, the wallet finds payments only at a server with History on, which learns your addresses."
        if (names) return "Shown through " + names + learn
        return "Bitcoin peers don't share unconfirmed payments. Turn this on to see incoming payments before they confirm; the server you pick learns your addresses."
    }
    function startPending(id) { root.setSource(id, { use: true, history: true }) }
    function stopPending() {
        root.setSourcesInOrder(root.historyServers.map(function (s) { return { id: s.id, changes: { history: false } } }))
    }
    // One node is on at a time: the other goes off first.
    function useNode(id) {
        var steps = root.sourceList.filter(function (s) { return s.id !== id && s.use === true && (s.kind === "local" || s.kind === "rpc") })
                                   .map(function (s) { return { id: s.id, changes: { use: false } } })
        root.setSourcesInOrder(steps.concat([{ id: id, changes: { use: true } }]))
    }
    // Plain text outside Tor, by the node module's word or the open wallet's.
    function notEncrypted(s) {
        if (s.encrypted === false) return true
        var w = root.walletViewOf(s.id)
        return !!w && w.encrypted === false
    }
    function isTls(s) { return /^(ssl|https):\/\//i.test(String(s.url || "")) }
    // A TLS server's certificate: from its row, its health, or the probe just run.
    function certOf(s) {
        if (s.certificate && s.certificate.certSha256) return s.certificate
        var h = root.healthOf(s.id)
        if (h && h.certificate && h.certificate.certSha256) return h.certificate
        if (root.probe.sourceId === s.id && root.probe.certificate && root.probe.certificate.certSha256) return root.probe.certificate
        return null
    }
    function fingerprint(hex) {
        var h = String(hex || "").replace(/:/g, "").toUpperCase()
        var out = []
        for (var i = 0; i < h.length; i += 2) out.push(h.substr(i, 2))
        return out.join(":")
    }
    function certText(c) {
        if (!c) return ""
        var day = function (t) { return t ? String(t).slice(0, 10) : "?" }
        return "Subject " + (c.subject || "—") + ", issued by " + (c.issuer || "—")
               + "\nValid " + day(c.notBefore) + " to " + day(c.notAfter)
               + "\nSHA-256 " + root.fingerprint(c.certSha256)
    }

    // ---- the Send form ----
    property var recipientCheck: ({})
    readonly property string recipientText: sendTo.text.trim()
    readonly property bool recipientChecked: recipientCheck.text !== undefined && recipientCheck.text === recipientText
    readonly property bool recipientValid: recipientChecked && recipientCheck.valid === true
    property string amountUnit: "btc"
    property bool sendMax: false
    // The amount typed before Send max went on, put back when it goes off.
    property string amountBeforeMax: ""
    function amountInUnit(sat) { return amountUnit === "sat" ? satsText(sat) : btcOf(sat) + " BTC" }
    function maxInField() { return spendableSat === "" ? "" : amountUnit === "sat" ? spendableSat : btcOf(spendableSat) }
    function setSendMax(on) {
        if (on === sendMax) return
        if (on) { amountBeforeMax = sendAmount.text; sendMax = true; sendAmount.text = maxInField() }
        else { sendMax = false; sendAmount.text = amountBeforeMax; amountBeforeMax = "" }
    }
    onSpendableSatChanged: if (sendMax) sendAmount.text = maxInField()
    // Another account open: Send starts afresh, so another account's amount or Send max never carries over.
    readonly property string sendAccount: walletOpen ? (status.group || "") : ""
    onSendAccountChanged: if (!sendLive) { sendMax = false; amountBeforeMax = ""; sendAmount.text = ""; sendTo.text = "" }
    // More than the confirmed coins: said under the amount, and Review waits, rather than the
    // build failing after Review. What is waiting for a block is named, since it will be spendable.
    readonly property string incomingSat: balancesRead && isNum(balances.pending) ? String(balances.pending) : "0"
    readonly property bool overSpendable: spendableSat !== ""
        && (sendMax ? Number(spendableSat) <= 0 : amountSat !== "" && Number(amountSat) > Number(spendableSat))
    function overSpendableLine() {
        var waiting = Number(incomingSat) > 0 ? btcOf(incomingSat) + " BTC is waiting for a block and can be sent once it confirms." : ""
        if (Number(spendableSat) <= 0) return "Nothing confirmed to send yet." + (waiting ? " " + waiting : "")
        return "More than the " + btcOf(spendableSat) + " BTC confirmed." + (waiting ? " " + waiting : "")
    }
    property string feeChoice: "normal"
    readonly property string amountSat: satFromInput(sendAmount.text, amountUnit)
    readonly property real chosenRate: feeChoice === "custom" ? Number(feeCustom.text) : Number(feeRates[feeChoice] || 0)
    readonly property bool rateOk: isFinite(chosenRate) && chosenRate > 0 && chosenRate <= 100000
    // Payments go out through the node in Logos ("Through your node"): while it isn't serving the
    // chain a send would be approved in the Signer and then fail to broadcast, so Send waits for it.
    readonly property bool sendsThroughNode: (localSends || sendsRecommended) === "node"
    readonly property bool sendWaitsForNode: localNodeIdle && sendsThroughNode
    readonly property bool canReview: ready && walletOpen && !sendLive && sendOutcome(send) !== "unknown" && !sendWaitsForNode && !overSpendable
                                      && recipientValid && (sendMax || amountSat !== "") && rateOk && !belowDust
    // The least the recipient can receive, from its check; "" from a core that doesn't say.
    readonly property string dustSat: recipientValid && isNum(recipientCheck.dustSat) ? String(recipientCheck.dustSat) : ""
    // About what Send max pays: the spendable coins less a one-coin fee, a vbyte under the estimate
    // so that nothing the core would build is refused here. More coins cost more.
    readonly property real sendMaxLeft: spendableSat === "" || !rateOk ? NaN
                                        : Number(spendableSat) - chosenRate * (estimateVsize(status.family, recipientCheck.type, true) - 1)
    readonly property bool belowDust: dustSat !== "" && (sendMax ? Number(spendableSat) > 0 && sendMaxLeft < Number(dustSat)
                                                                 : amountSat !== "" && Number(amountSat) < Number(dustSat))
    function dustLine() {
        if (!root.belowDust) return ""
        var least = "The smallest amount this address can receive is " + root.satsText(root.dustSat) + "."
        if (!root.sendMax) return least
        return (root.sendMaxLeft >= 1 ? "After the fee, about " + root.satsText(Math.floor(root.sendMaxLeft)) + " would be left. "
                                      : "The fee would take all of it. ") + least
    }
    function checkRecipient() {
        var t = root.recipientText
        if (t === "" || !root.ready || !root.walletOpen) return
        logos.watch(backend.addressValid(t),
                    function (v) {
                        var r = root.j(v, "{}")
                        if (r.ok !== true) r = { failed: true, reason: r.error || "" }
                        r.text = t
                        root.recipientCheck = r
                        // A payment request names its amount: it fills an empty amount field.
                        if (r.valid === true && root.isNum(r.amountSat) && Number(r.amountSat) > 0 && sendAmount.text.trim() === "" && !root.sendMax) {
                            root.amountUnit = "btc"
                            sendAmount.text = root.btcOf(r.amountSat)
                        }
                    },
                    function () { root.recipientCheck = { text: t, failed: true } })
    }
    function recipientLine(c) {
        if (!c || c.text === undefined) return ""
        if (c.failed) return "Could not check this address" + (c.reason ? ": " + c.reason : ".")
        if (c.valid !== true) return c.reason ? c.reason : "This is not a Bitcoin address on " + (root.displayedNetwork || "this network") + "."
        return ""
    }
    function typeLabel(t) {
        if (t === "p2wpkh") return "native segwit"
        if (t === "p2tr") return "taproot"
        if (t === "p2pkh") return "legacy"
        if (t === "p2sh") return "script"
        if (t === "p2wsh") return "segwit script"
        return t || ""
    }
    // The request the form makes: amounts as exact satoshis, the rate the review showed.
    function buildRequest(address, amountSatText, max, rate) {
        var r = { address: address }
        if (!max) r.amountSat = amountSatText
        var req = { recipients: [r], feeRate: rate }
        if (max) req.sendMax = true
        return req
    }
    // A rough size for a payment from one coin, so the review can say about what the fee is.
    function estimateVsize(family, recipientType, max) {
        var input = family === "bitcoin_taproot" ? 57.5 : 68
        var change = family === "bitcoin_taproot" ? 43 : 31
        var out = recipientType === "p2tr" || recipientType === "p2wsh" ? 43 : (recipientType === "p2pkh" ? 34 : (recipientType === "p2sh" ? 32 : 31))
        return Math.ceil(10.5 + input + out + (max ? 0 : change))
    }
    function review() {
        if (!root.canReview) return
        if (root.sendSettled) backend.dismissSend()
        var address = root.recipientCheck.address || root.recipientText
        root.draft = { address: address, type: root.recipientCheck.type || "", sendMax: root.sendMax,
                       amountSat: root.sendMax ? "" : root.amountSat, rate: root.chosenRate, choice: root.feeChoice,
                       request: root.buildRequest(address, root.amountSat, root.sendMax, root.chosenRate) }
        root.reviewDraft = true
        reviewSheet.open()
    }
    // A call the review makes: a refusal shows in the review, as it was given.
    function reviewActs() { reviewSheet.error = ""; root.sheetActing = "review" }
    function approveInSigner() {
        if (!root.draft) return
        root.reviewActs()
        root.lastRequest = { send: root.draft.request }
        backend.requestSend(JSON.stringify(root.draft.request))
    }
    // Asks again after an offer nobody acknowledged: the same request, a new approval.
    function askAgain() {
        var r = root.lastRequest
        if (!r) return
        root.reviewActs()
        if (r.bump) backend.requestFeeBump(r.bump.txid, r.bump.rate)
        else backend.requestSend(JSON.stringify(r.send))
    }
    function speedUp(txid, rate) {
        root.lastRequest = { bump: { txid: txid, rate: rate } }
        backend.requestFeeBump(txid, rate)
    }
    // Done on a settled send is local: the backend refuses to cancel a final send, and a refusal
    // must not leave the form wedged behind it.
    // The summary's warnings of a kind, or of every other kind.
    function warningsOf(kind, same) {
        var w = root.summary && Array.isArray(root.summary.warnings) ? root.summary.warnings : []
        return w.filter(function (x) { return (x.kind === kind) === same && x.kind !== "beyond_gap_inputs" })
    }
    // The review's warning that some inputs were found beyond the gap limit, said in one line.
    function beyondGapInputs(sum) {
        var w = sum && Array.isArray(sum.warnings) ? sum.warnings.filter(function (x) { return x.kind === "beyond_gap_inputs" }) : []
        return w.length ? w[0] : null
    }
    function beyondGapInputsLine(w) {
        if (!w) return ""
        var n = Number(w.count || 0)
        return (n === 1 ? "1 coin it spends" : n + " coins it spends") + (root.isNum(w.sat) ? ", " + root.btcOf(w.sat) + " BTC," : "")
               + (n === 1 ? " was" : " were") + " found beyond the gap limit."
    }
    // A broadcast route, as a person would name it.
    function viaName(v) { return v === "local" ? "your node" : (v === "kyoto" ? "Kyoto's peers" : (v || "")) }
    function warningText(w) {
        if (w.kind === "change_too_small")
            return "Its " + root.satsText(w.amountSat) + " would cost about " + root.satsText(w.costToSpendSat)
                   + " to spend at this fee rate." + (root.canAddChangeToFee ? " Add it to the fee to send without it." : "")
        if (w.kind === "change_to_fee")
            return root.satsText(w.amountSat) + " of change would have cost about " + root.satsText(w.costToSpendSat)
                   + " to spend, so it is part of the fee and no change comes back."
        return String(w.message || w.kind || "")
    }
    // Too-small change into the fee: the open send is withdrawn, then the same request asks again with it.
    readonly property bool canAddChangeToFee: root.ownSend && root.sendLive && !!root.lastRequest && !!root.lastRequest.send
                                             && root.send.kind !== "fee_bump" && !root.send.cancelling
    property var rebuildAfterCancel: null
    function addChangeToFee() {
        var r = root.lastRequest
        if (!r || !r.send) return
        var req = JSON.parse(JSON.stringify(r.send))
        req.smallChangeToFee = true
        root.lastRequest = { send: req }
        root.reviewActs()
        if (root.sendLive) { root.rebuildAfterCancel = req; backend.cancelSend() }
        else backend.requestSend(JSON.stringify(req))
    }
    function finishSend() {
        var s = root.sendState
        backend.dismissSend()
        reviewSheet.close()
        if (s === "sent" && root.send.kind !== "fee_bump") { sendTo.text = ""; root.sendMax = false; root.amountBeforeMax = ""; sendAmount.text = "" }
    }
    property string forgetTxid: ""
    // The backend's note says what forgetting does; it shows in the sheet once it has.
    property string forgetNote: ""
    function forget(txid) {
        root.sendNote = ""
        root.forgetNote = ""
        logos.watch(backend.abandonSend(txid),
                    function (v) {
                        var r = root.j(v, "{}")
                        if (r.ok !== true) { root.sendNote = r.error || "The wallet backend did not answer."; return }
                        root.forgetNote = r.note || "Its coins are spendable again."
                        root.notify("Payment forgotten", "Its coins are spendable again.")
                    },
                    function () { root.sendNote = "The wallet backend did not answer." })
    }

    // Activity's expanded row, by txid.
    property string openTx: ""

    component SourceCard: LogosFrame {
        id: sourceRow
        required property var modelData
        readonly property bool expanded: root.expandedSources.indexOf(modelData.id) >= 0
        objectName: "sourceCard_" + modelData.id
        readonly property bool server: root.isServer(modelData)
        readonly property bool onion: root.isOnion(modelData)
        readonly property bool direct: modelData.route === "direct" && !modelData.lan && modelData.kind !== "local"
        Layout.fillWidth: true
        contentItem: ColumnLayout {
            spacing: Theme.spacing.tiny
            // The name, then what it is and its switch: under the name where the line is short of room.
            LogosItemLayout {
                Layout.fillWidth: true
                LogosText { wrapMode: Text.Wrap; textFormat: Text.PlainText; text: modelData.label || modelData.id || "" }
                meta: [
                // Operators matter for servers: Kyoto's peers and your node have none to compare.
                LogosText { visible: sourceRow.server && text !== "" && text !== (modelData.label || ""); textFormat: Text.PlainText
                            color: Theme.palette.textTertiary; text: modelData.operator || "" },

                LogosBadge { objectName: "sourceEnabled_" + modelData.id
                             text: modelData.use === true ? "Enabled" : "Disabled"
                             color: modelData.use === true ? Theme.palette.success : Theme.palette.textTertiary },
                LogosBadge { objectName: "lanBadge_" + modelData.id; visible: modelData.lan === true && modelData.kind !== "local"
                             text: "Your network"; color: Theme.palette.textSecondary },
                LogosBadge { objectName: "withoutTorBadge_" + modelData.id; visible: sourceRow.direct && modelData.use === true
                             text: "Direct"; color: Theme.palette.textSecondary },
                LogosBadge { objectName: "suspectBadge_" + modelData.id; visible: modelData.suspect === true
                             text: "Suspect"; color: Theme.palette.error },
                LogosBadge { objectName: "notEncryptedBadge_" + modelData.id; visible: root.notEncrypted(modelData)
                             text: "Not encrypted"; color: Theme.palette.warning },
                LogosBadge { objectName: "pinnedBadge_" + modelData.id; visible: !!modelData.certSha256
                             text: "Pinned"; color: Theme.palette.textSecondary },

                // Your node's radio is the state: an address has a switch only beside another address.
                LogosSwitch {
                    objectName: "useSwitch_" + modelData.id
                    visible: !root.networkLocked && modelData.kind !== "local" && (modelData.kind !== "rpc" || root.rpcList.length > 1)
                    text: "Use"
                    checkable: false
                    checked: modelData.use === true
                    enabled: root.ready
                    onClicked: modelData.use !== true && (modelData.kind === "local" || modelData.kind === "rpc")
                               ? root.useNode(modelData.id) : root.setSource(modelData.id, { use: !(modelData.use === true) })
                },
                LogosButton {
                    objectName: "sourceDetails_" + modelData.id
                    text: sourceRow.expanded ? "Hide details" : "Details"
                    onClicked: root.expandedSources = sourceRow.expanded
                               ? root.expandedSources.filter(function (id) { return id !== modelData.id })
                               : root.expandedSources.concat([modelData.id])
                }
                ]
            }
            LogosText { objectName: "sourceHealth_" + modelData.id
                        visible: modelData.use === true || modelData.kind === "rpc"; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere
                        textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                        text: modelData.use === true || modelData.kind === "rpc" ? root.healthLine(modelData) : "" }
            LogosText { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText
                        font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textTertiary
                        text: (modelData.url || "") + " · " + root.routeText(modelData) }
            ColumnLayout {
                objectName: "sourceOptions_" + modelData.id
                Layout.fillWidth: true
                visible: sourceRow.expanded
                spacing: Theme.spacing.small
                LogosText { visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText
                            color: Theme.palette.textSecondary; text: root.sourceDescription(modelData) }
                // Its switches and actions, on more lines where they don't fit one.
                Flow {
                    Layout.fillWidth: true
                    spacing: Theme.spacing.small
                    LogosSwitch {
                        objectName: "historySwitch_" + modelData.id
                        visible: !root.networkLocked && sourceRow.server && modelData.kind !== "rpc"
                        text: "History"
                        checkable: false
                        checked: modelData.history === true
                        enabled: root.ready
                        onClicked: root.setSource(modelData.id, { history: !(modelData.history === true) })
                    }
                    LogosSwitch {
                        id: torSwitch
                        objectName: "torSwitch_" + modelData.id
                        // Your node's Tor is under its address; a public source's means nothing under Nothing.
                        visible: !root.networkLocked && modelData.kind !== "local" && modelData.kind !== "rpc" && modelData.lan !== true
                                 && !sourceRow.onion && root.torUse !== "none"
                        text: "Tor"
                        checkable: false
                        checked: modelData.tor === true
                        enabled: root.ready
                        onClicked: root.setSource(modelData.id, { tor: !(modelData.tor === true) })
                    }
                    LogosButton {
                        objectName: "clearSuspect_" + modelData.id
                        visible: modelData.suspect === true
                        text: "Clear"
                        enabled: root.ready
                        onClicked: root.networkCall(backend.clearSuspect(modelData.id), "sources")
                    }
                    LogosButton {
                        objectName: "checkRpc_" + modelData.id
                        visible: modelData.kind === "rpc"
                        text: "Check connection"
                        enabled: root.ready
                        onClicked: backend.probeSource(modelData.id)
                    }
                    LogosButton {
                        objectName: "probeSource_" + modelData.id
                        visible: root.isTls(modelData) && !modelData.certSha256 && !root.certOf(modelData)
                                 && !(root.probe.sourceId === modelData.id && root.probe.state === "probing")
                        text: "Check certificate"
                        enabled: root.ready
                        onClicked: backend.probeSource(modelData.id)
                    }
                    LogosButton {
                        objectName: "removeSource_" + modelData.id
                        visible: !root.networkLocked && sourceRow.server
                        text: "Remove"
                        enabled: root.ready
                        onClicked: root.networkCall(backend.removeSource(modelData.id), "sources")
                    }
                }
                LogosText { visible: sourceRow.server && modelData.kind !== "rpc"; Layout.fillWidth: true; wrapMode: Text.Wrap
                            font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textTertiary
                            text: "History looks up your payments. Tor is optional and hides your IP, but not your queries." }
                // Off, the node module routes Kyoto directly with no split: Nothing, whatever Use Tor for says.
                LogosText { objectName: modelData.kind === "kyoto" ? "kyotoTorNote" : ""
                            visible: modelData.kind === "kyoto" && torSwitch.visible; Layout.fillWidth: true; wrapMode: Text.Wrap
                            font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textTertiary
                            text: "With Tor off, Kyoto takes everything directly, as with Nothing: the blocks with your payments "
                                  + "and your sends too." }
                LogosText { objectName: modelData.kind === "kyoto" ? "kyotoConflictLine" : ""
                            visible: modelData.kind === "kyoto" && root.kyotoConflict !== null
                            Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                            font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                            text: root.kyotoConflict ? "Peers that disagreed were set aside at " + root.whenOf(root.kyotoConflict.at) : "" }
                // Only Kyoto's row lists peers: one pane, not a hidden copy under every source.
                Loader {
                    active: modelData.kind === "kyoto"
                    visible: active
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spacing.tiny
                    sourceComponent: ColumnLayout {
                        objectName: "ownPeersPane"
                        spacing: Theme.spacing.tiny
                        LogosText { text: "Your own peers"; font.weight: Theme.typography.weightMedium }
                        LogosText { objectName: "curatedLine"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                    font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary; text: root.curatedLine() }
                        LogosText { objectName: "curatedListNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                    text: root.curatedListNote() }
                        LogosText { objectName: "peerBookLine"; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText
                                    color: Theme.palette.textSecondary
                                    text: "The wallet learns working peers from the peers it already uses; if too few work, it asks a "
                                          + "few of Bitcoin Core's built-in onion nodes for more." }
                        LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                    text: "A peer of your own replaces all of these: Kyoto then connects to your peers alone, "
                                          + "directly when they are on your network, otherwise through Tor." }
                        Repeater {
                            model: root.ownPeers
                            RowLayout {
                                Layout.fillWidth: true
                                LogosText { objectName: "ownPeer_" + modelData; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere
                                            textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; text: modelData }
                                LogosButton { objectName: "removeOwnPeer_" + modelData; visible: !root.networkLocked; text: "Remove"
                                              enabled: root.ready
                                              onClicked: root.setOwnPeers(root.ownPeers.filter(function (p) { return p !== modelData })) }
                            }
                        }
                        LogosText { objectName: "ownPeersRoute"; visible: root.ownPeers.length > 0; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                    // Direct also when Kyoto's Tor is off, whatever the peers.
                                    text: root.peerList.route !== "direct" ? "Kyoto reaches them through Tor."
                                          : (root.peerList.kyotoTor === false ? "Kyoto reaches them directly: its Tor is off."
                                                                              : "Kyoto reaches them directly, on your network.") }
                        RowLayout {
                            visible: !root.networkLocked
                            Layout.fillWidth: true
                            LogosTextField { id: ownPeerField; objectName: "ownPeerField"; Layout.fillWidth: true
                                             placeholderText: "host:port, such as 192.168.1.20:8333" }
                            LogosButton { objectName: "addOwnPeerButton"; text: "Add"
                                          enabled: root.ready && ownPeerField.text.trim() !== "" && root.ownPeers.length < 64
                                          onClicked: root.setOwnPeers(root.ownPeers.concat([ownPeerField.text.trim()]),
                                                                      function () { ownPeerField.text = "" }) }
                        }
                        LogosButton { objectName: "useCuratedButton"; visible: !root.networkLocked && root.ownPeers.length > 0
                                      text: "Use the known peers again"; enabled: root.ready; onClicked: root.setOwnPeers([]) }
                        LogosText { objectName: "ownPeersLocked"; visible: root.networkLocked; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                    text: "Kyoto's peers change only while no wallet is open, like the other source settings." }
                        LogosText { objectName: "ownPeersNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.warning; text: root.ownPeersNote }
                    }
                }
                // A pinned certificate, or one to look at before trusting it: untrusted, or just probed.
                ColumnLayout {
                    id: certPane
                    objectName: "certPane_" + modelData.id
                    readonly property var cert: root.certOf(modelData)
                    readonly property bool pinned: !!modelData.certSha256
                    readonly property bool mine: root.probe.sourceId === modelData.id
                    visible: pinned || (mine && root.probe.state !== "done") || (!!cert && (cert.trusted === false || mine))
                    Layout.fillWidth: true
                    spacing: Theme.spacing.tiny
                    LogosText { objectName: "certProbing_" + modelData.id; visible: certPane.mine && root.probe.state === "probing"
                                font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary; text: "Checking the server…" }
                    LogosText { objectName: "certProbeError_" + modelData.id; visible: certPane.mine && root.probe.state === "failed"
                                Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                color: Theme.palette.warning; text: "Could not check it: " + (root.probe.error || "") }
                    RowLayout {
                        visible: certPane.pinned
                        Layout.fillWidth: true
                        LogosText { objectName: "certPin_" + modelData.id; Layout.fillWidth: true; Layout.preferredWidth: 1
                                    wrapMode: Text.WrapAnywhere; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                    text: "Pinned certificate, SHA-256 " + root.fingerprint(modelData.certSha256) }
                        LogosButton { objectName: "removePin_" + modelData.id; visible: !root.networkLocked; text: "Remove pin"
                                      enabled: root.ready; onClicked: root.setSource(modelData.id, { certSha256: null }) }
                    }
                    LogosText { objectName: "certDetails_" + modelData.id; visible: !certPane.pinned && !!certPane.cert
                                Layout.fillWidth: true; wrapMode: Text.WrapAnywhere; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                text: root.certText(certPane.cert) }
                    LogosText { visible: !certPane.pinned && !!certPane.cert; Layout.fillWidth: true; wrapMode: Text.Wrap
                                font.pixelSize: Theme.typography.secondaryText; color: certPane.cert && certPane.cert.trusted === false ? Theme.palette.warning : Theme.palette.textSecondary
                                text: certPane.cert && certPane.cert.trusted === false
                                      ? "No authority this computer trusts signed it. Compare the fingerprint with the one its operator gives you before you trust it."
                                      : "An authority this computer trusts signed it. Trusting it pins it: from then on only this certificate is accepted." }
                    LogosButton { objectName: "trustCert_" + modelData.id; visible: !certPane.pinned && !!certPane.cert && !root.networkLocked
                                  text: "Trust this certificate"; enabled: root.ready
                                  onClicked: root.setSource(modelData.id, { certSha256: certPane.cert.certSha256 }) }
                    LogosText { objectName: "pinLocked_" + modelData.id; visible: root.networkLocked && (certPane.pinned || !!certPane.cert)
                                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                text: "Pins change only while no wallet is open, like the other source settings: close the wallet to trust or remove one." }
                }
            }
        }
    }

    component SourceList: ColumnLayout {
        required property var entries
        spacing: Theme.spacing.small
        Repeater {
            model: entries
            SourceCard {}
        }
    }

    // An "i" beside a choice; its dialog holds the explanation, one paragraph per line.
    // The notes go in the dialog's scrolling body, which a phone's sheet fits to the screen; on a
    // desktop the dialog keeps inside the window, as a sheet does. LogosInfoButton offers only
    // dialogContentItem, which replaces that body, so this reaches its dialog through dialogItem.
    component ChoiceInfo: LogosInfoButton {
        id: choiceInfo
        property var lines: []   // [{ name: objectName, text: StyledText }]
        dialogItem.height: Math.min(dialogItem.implicitHeight, Overlay.overlay ? Overlay.overlay.height - 2 * Theme.spacing.xxlarge
                                                                                : dialogItem.implicitHeight)
        dialogItem.body: ColumnLayout {
            spacing: Theme.spacing.medium
            Repeater {
                model: choiceInfo.lines
                LogosText {
                    required property var modelData
                    objectName: modelData.name || ""
                    Layout.fillWidth: true; Layout.preferredWidth: 1; wrapMode: Text.Wrap; textFormat: Text.StyledText
                    color: Theme.palette.textSecondary; text: modelData.text || ""
                }
            }
        }
    }

    // A radio button whose label wraps, where the line is short of room.
    // Its label wraps where the line is short; it takes no more than its text, so a tap on the
    // empty rest of a line a layout stretches it across picks nothing.
    component Choice: LogosRadioButton {
        Layout.fillWidth: true
        Layout.maximumWidth: Math.ceil(implicitWidth)
        labelItem.wrapMode: Text.Wrap
    }

    // One "Sending payments" route under Your own node: its tag and "i" under it where they don't fit.
    component SendsOption: LogosItemLayout {
        id: sendsOption
        property string via: ""
        property string label: ""
        property string note: ""
        Layout.fillWidth: true
        // As wide as its parts: the tag and "i" stay beside the label, and go under it where the line is short.
        Layout.maximumWidth: Math.ceil(implicitWidth)
        spacing: Theme.spacing.small
        Choice { objectName: "localSends_" + sendsOption.via; checkable: false; checked: root.localSends === sendsOption.via
                 enabled: root.ready && !root.networkLocked; text: sendsOption.label
                 onClicked: if (!checked) root.networkCall(backend.setLocalSends(sendsOption.via), "sends") }
        meta: [
            LogosBadge { objectName: "localSendsRecommended_" + sendsOption.via; visible: root.sendsRecommended === sendsOption.via
                         text: "Recommended"; color: Theme.palette.success },
            ChoiceInfo { objectName: "localSendsInfo_" + sendsOption.via; title: sendsOption.label
                         lines: [{ name: "localSendsNote_" + sendsOption.via, text: sendsOption.note }] }
        ]
    }

    // One "Use Tor for" option: its label and tags; what happens, pros and cons behind its "i".
    component TorUseOption: LogosItemLayout {
        id: option
        property string prefix: ""
        property string mode: ""
        property bool checked: false
        property bool choosable: true
        // "peers" or "electrum": the descriptions fit the public source chosen.
        property string source: "peers"
        signal picked()
        readonly property var copy: root.torUseCopyOf(mode, source)
        Layout.fillWidth: true
        // As wide as its parts: the tag and "i" stay beside the label, and go under it where the line is short.
        Layout.maximumWidth: Math.ceil(implicitWidth)
        spacing: Theme.spacing.small
        Choice { objectName: option.prefix + option.mode; checkable: false; checked: option.checked
                 enabled: option.choosable; text: option.copy.label || ""; onClicked: option.picked() }
        meta: [
            LogosBadge { objectName: option.prefix + "recommended_" + option.mode; visible: option.mode === "identifying"
                         text: "Recommended"; color: Theme.palette.success },
            ChoiceInfo {
                objectName: option.prefix + "info_" + option.mode
                title: option.copy.label || ""
                lines: [["What happens", "happens_", option.copy.happens], ["Pros", "pros_", option.copy.pros], ["Cons", "cons_", option.copy.cons]]
                       .map(function (l) { return { name: option.prefix + l[1] + option.mode, text: "<b>" + l[0] + ":</b> " + (l[2] || "") } })
            }
        ]
    }

    // Which Tor: the one that comes with Logos, with its state, or one you run. Shown only where Tor is used.
    component WhichTorChoice: ColumnLayout {
        id: which
        property string prefix: ""
        Layout.fillWidth: true
        Layout.topMargin: Theme.spacing.small
        spacing: Theme.spacing.tiny
        LogosText { text: "Which Tor"; font.weight: Theme.typography.weightBold }
        LogosItemLayout {
            Layout.fillWidth: true
            // As wide as its parts: its state and Manage Tor stay beside it, and go under it where the line is short.
            Layout.maximumWidth: Math.ceil(implicitWidth)
            spacing: Theme.spacing.small
            Choice { objectName: which.prefix + "whichTor_builtIn"; checkable: false
                     checked: root.proxySetting === "tor" && !root.ownTorOpen; enabled: root.ready && !root.networkLocked
                     text: "The Tor that comes with Logos"
                     onClicked: { root.ownTorOpen = false; if (root.proxySetting !== "tor") root.networkCall(backend.setProxy("tor"), "proxy") } }
            meta: [
                LogosBadge { objectName: which.prefix + "torBadge"; visible: root.tor !== null; text: root.torLine(); color: root.torColor() },
                LogosLink { objectName: which.prefix + "manageTorLink"; visible: root.proxySetting === "tor"
                            text: "Manage Tor…"; underline: false; onActivated: root.manageTor() }
            ]
        }
        LogosText { objectName: which.prefix + "torNote"; visible: text !== ""; Layout.fillWidth: true; textFormat: Text.PlainText
                    wrapMode: Text.Wrap; color: Theme.palette.error; text: root.torNote }
        LogosProgressBar {
            objectName: which.prefix + "torProgress"
            Layout.fillWidth: true
            visible: root.tor !== null && root.tor.state === "connecting" && !root.torSocksOff
            value: root.tor ? (root.tor.progress || 0) / 100 : 0
        }
        LogosNotice {
            objectName: which.prefix + "torTroubleNotice"
            Layout.fillWidth: true
            severity: LogosNotice.Warning
            shown: root.torUnusable
            title: shown ? root.torLine() : ""
            message: shown ? root.torTrouble() : ""
        }
        Choice { objectName: which.prefix + "whichTor_own"; checkable: false; checked: root.ownTor || root.ownTorOpen
                 enabled: root.ready && !root.networkLocked; text: "Your own Tor"; onClicked: root.ownTorOpen = true }
        ColumnLayout {
            objectName: which.prefix + "ownTorPane"
            Layout.fillWidth: true
            Layout.leftMargin: root.choiceIndent
            visible: root.ownTor || root.ownTorOpen
            spacing: Theme.spacing.tiny
            LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                        text: "A Tor you already run, by its SOCKS address: a system Tor at socks5h://127.0.0.1:9050, Tor Browser at "
                              + "socks5h://127.0.0.1:9150. Give an IP address, not a name. While it is not running, nothing set "
                              + "to go through Tor is reached; nothing falls back to a direct connection." }
            RowLayout {
                Layout.fillWidth: true
                LogosTextField { id: proxyField; objectName: which.prefix + "proxyField"; Layout.fillWidth: true; readOnly: root.networkLocked
                                 placeholderText: "socks5h://127.0.0.1:9050"; text: root.ownTor ? root.proxySetting : "" }
                LogosButton {
                    objectName: which.prefix + "saveProxyButton"; text: "Use it"
                    visible: !root.networkLocked
                    enabled: root.ready && proxyField.text.trim() !== "" && proxyField.text.trim() !== root.proxySetting
                    onClicked: root.networkCall(backend.setProxy(proxyField.text.trim()), "proxy")
                }
            }
        }
        LogosNotice {
            objectName: which.prefix + "proxyNote"
            Layout.fillWidth: true
            severity: LogosNotice.Error
            shown: root.networkNote !== "" && root.networkNoteAt === "proxy"
            message: shown ? root.networkNote : ""
        }
        LogosNotice {
            objectName: which.prefix + "torSettingsNotice"
            Layout.fillWidth: true
            severity: LogosNotice.Error
            shown: root.torFailureSource !== null && !root.torUnusable
            title: root.ownTor ? "Cannot reach your Tor" : "Cannot reach Tor"
            message: root.torHelp
        }
    }

    // ================= the sources pane: Settings, and the sheet before a wallet opens =================
    Component {
        id: networkPane
        ColumnLayout {
            id: pane
            spacing: Theme.spacing.small
            // In the Network sheet, or on Settings: an action's refusal shows where it was taken.
            readonly property bool inSheet: parent === networkSheetLoader
            function acting() {
                if (pane.inSheet) { networkSheet.error = ""; root.sheetActing = "network" }
                else root.pageAction()
            }

            // The fields clear at once, so a reply arriving later never wipes the next server typed in.
            // An added server opens the Electrum list under Fees, where its row is.
            function addSource() {
                var address = addSourceAddress.text.trim(), name = addSourceName.text.trim()
                addSourceAddress.text = ""
                addSourceName.text = ""
                root.networkCall(backend.addSource(address, "electrum", name), "sources", function () {
                    if (addSourceAddress.text === "" && addSourceName.text === "") {
                        addSourceAddress.text = address
                        addSourceName.text = name
                    }
                }, function () { feeServersToggle.expanded = true })
            }

            // The networks, on more lines where they don't fit one.
            Flow {
                objectName: "networkChoice"
                Layout.fillWidth: true
                spacing: Theme.spacing.medium
                LogosText { height: root.radioTokens.indicatorSize + 2 * Theme.spacing.tiny; verticalAlignment: Text.AlignVCenter
                            text: "Network"; color: Theme.palette.textSecondary }
                Repeater {
                    model: root.networks.networks || []
                    delegate: LogosRadioButton {
                        required property string modelData
                        objectName: "networkOption_" + modelData
                        text: modelData
                        checkable: false
                        checked: root.displayedNetwork === modelData
                        enabled: root.ready && !root.opening && !root.busy
                        onClicked: { pane.acting(); root.switchNetwork(modelData) }
                    }
                }
            }
            LogosNotice {
                objectName: "networkLockedNotice"
                Layout.fillWidth: true
                shown: root.networkLocked
                message: "These settings apply when a wallet opens. Close the wallet to change them; picking it again opens it."
                actions: [ LogosButton { objectName: "closeWalletButton"; visible: root.walletOpen; text: "Close wallet"
                                         enabled: root.ready && !root.busy; onClicked: { pane.acting(); backend.closeWallet() } } ]
            }
            LogosNotice {
                objectName: "networkSheetError"
                Layout.fillWidth: true
                severity: LogosNotice.Error
                shown: pane.inSheet && message !== ""
                message: pane.inSheet ? networkSheet.error : ""
            }

            // One decision, top to bottom: your own node, or public sources and everything under them.
            RowLayout {
                Layout.fillWidth: true
                LogosText { objectName: "chainHeading"; Layout.fillWidth: true; wrapMode: Text.Wrap; text: "Where the wallet gets Bitcoin's chain"
                            font.pixelSize: Theme.typography.subtitleText; font.weight: Theme.typography.weightBold }
                LogosInfoButton {
                    objectName: "privacyInfo"
                    title: "What each choice reveals"
                    text: "Your own node: the wallet asks only it, so no one else learns your addresses or balance.\n\n"
                          + "Through Tor, built in or your own: sources see a Tor address, never this computer's. Each server "
                          + "gets its own Tor connection, so servers cannot tie their requests together by your address. It is "
                          + "slower. With Only what identifies you, block headers and filters still come directly from Bitcoin "
                          + "peers, so they and your internet provider can see that you use Bitcoin.\n\n"
                          + "Tor hides where requests come from, not what they ask: a server with History on still learns "
                          + "this wallet's addresses. Bitcoin peers learn none of them, only which blocks the wallet fetches.\n\n"
                          + "Without Tor, a server sees this computer's IP address and can tie it to the wallet's addresses, "
                          + "to the transactions it sends, and to when you are online.\n\n"
                          + "A source on your own network is reached directly, so no one outside your network sees the requests."
                }
            }
            LogosText { objectName: "chainNetworkLine"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                        color: Theme.palette.textSecondary; text: root.torUseNetworkLine() }
            LogosText { objectName: "torUseIntro"; Layout.fillWidth: true; wrapMode: Text.Wrap
                        color: Theme.palette.textSecondary; text: root.torUseIntro }
            LogosNotice {
                objectName: "nodeSetupSheetNotice"
                Layout.fillWidth: true
                shown: root.nodeSetupNeeded
                title: "Not saved for " + (root.torUseNetwork || "this network") + " yet"
                message: "Accounts open on " + (root.torUseNetwork || "this network") + " once you save. Check where the "
                         + "wallet gets the chain and what to use Tor for, then press Save."
            }
            LogosNotice {
                objectName: "nodeSetupNote"
                Layout.fillWidth: true
                severity: LogosNotice.Error
                shown: root.nodeSetupNote !== ""
                message: root.nodeSetupNote
            }
            LogosNotice {
                objectName: "sourcesNote"
                Layout.fillWidth: true
                severity: LogosNotice.Error
                shown: root.networkNote !== "" && root.networkNoteAt === "sources"
                message: shown ? root.networkNote : ""
            }
            LogosText { objectName: "sourcesEmpty"; visible: root.sourceList.length === 0; Layout.fillWidth: true; wrapMode: Text.Wrap
                        color: Theme.palette.textSecondary
                        text: !root.sourcesRead ? "Reading the sources…"
                              : !root.sourcesConfigured ? "Setting up the sources for " + (root.sourcesInfo.network || "this network") + "…"
                              : "No sources on this network yet: add a server of your own." }

            // ---- Your own node ----
            LogosItemLayout {
                objectName: "ownNodeOption"
                visible: root.sourcesRead
                Layout.fillWidth: true
                // As wide as its parts: the tag and "i" stay beside the label, and go under it where the line is short.
                Layout.maximumWidth: Math.ceil(implicitWidth)
                spacing: Theme.spacing.small
                Choice { objectName: "chainChoice_node"; checkable: false; checked: root.chainTop === "node"
                         enabled: root.ready && !root.networkLocked; text: "Your own node"; onClicked: root.chooseChain("node") }
                meta: [
                    LogosBadge { objectName: "ownNodeBadge"; text: "Most private"; color: Theme.palette.success },
                    ChoiceInfo { objectName: "ownNodeInfo"; title: "Your own node"; lines: [{ name: "ownNodeNote", text: root.ownNodeNote }] }
                ]
            }
            LogosText { visible: root.sourcesRead; Layout.fillWidth: true; Layout.leftMargin: root.choiceIndent; wrapMode: Text.Wrap
                        color: Theme.palette.textSecondary; text: root.ownNodeSummary }
            ColumnLayout {
                objectName: "ownNodePane"
                visible: root.sourcesRead && root.chainTop === "node"
                Layout.fillWidth: true
                Layout.leftMargin: root.choiceIndent
                spacing: Theme.spacing.small
                Flow {
                    objectName: "nodePlaceChoice"
                    Layout.fillWidth: true
                    spacing: Theme.spacing.medium
                    LogosRadioButton { objectName: "nodePlace_local"; checkable: false; checked: root.nodePlace === "local"
                                       enabled: root.ready && !root.networkLocked; text: "In Logos"; onClicked: root.pickNodePlace("local") }
                    LogosRadioButton { objectName: "nodePlace_rpc"; checkable: false; checked: root.nodePlace === "rpc"
                                       enabled: root.ready && !root.networkLocked; text: "At an address"; onClicked: root.pickNodePlace("rpc") }
                }
                // In Logos: the wallet's traffic never leaves this computer, so no Tor here.
                ColumnLayout {
                    objectName: "localNodePane"
                    visible: root.nodePlace === "local"
                    Layout.fillWidth: true
                    spacing: Theme.spacing.tiny
                    // The Bitcoin Node app starts the node: say so here, and on mainnet what its first sync costs.
                    LogosText { objectName: "localNodeCostNote"; Layout.fillWidth: true; wrapMode: Text.Wrap
                                color: (root.sourcesNetwork || root.displayedNetwork) === "mainnet" ? Theme.palette.warning : Theme.palette.textSecondary
                                text: (root.sourcesNetwork || root.displayedNetwork) === "mainnet"
                                      ? "You start it in the Bitcoin Node app. On mainnet its first sync checks the whole chain: many hours, and about 2 GB of disk."
                                      : "You start it in the Bitcoin Node app; the wallet reads the chain from it once it is synced." }
                    // The node's state beside the button, or under it where it doesn't fit.
                    Flow {
                        id: openNodeFlow
                        Layout.fillWidth: true
                        spacing: Theme.spacing.small
                        LogosButton { id: openNodeAppButton; objectName: "openNodeAppButton"; text: "Open Bitcoin Node…"; enabled: root.ready; onClicked: root.manageNode() }
                        LogosText { objectName: "localNodeState"; width: Math.min(implicitWidth, openNodeFlow.width)
                                    height: Math.max(implicitHeight, openNodeAppButton.height); verticalAlignment: Text.AlignVCenter
                                    wrapMode: Text.Wrap; textFormat: Text.PlainText
                                    color: Theme.palette.textSecondary; text: root.localNodeLine() }
                    }
                    LogosText { objectName: "nodeAppNote"; visible: text !== ""; Layout.fillWidth: true; textFormat: Text.PlainText
                                wrapMode: Text.Wrap; color: Theme.palette.error; text: root.nodeAppNote }
                    LogosText { objectName: "localNodePeersLine"; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText
                                color: Theme.palette.textTertiary
                                text: "The node's own connections to other Bitcoin nodes are set in the Bitcoin Node app, which can send them through Tor." }
                }
                // At an address: the address decides Tor.
                ColumnLayout {
                    objectName: "rpcNodePane"
                    visible: root.nodePlace === "rpc"
                    Layout.fillWidth: true
                    spacing: Theme.spacing.small
                    SourceList { objectName: "rpcSources"; Layout.fillWidth: true; entries: root.rpcList }
                    LogosText { objectName: "rpcRouteLine"; visible: !!root.rpcInUse && root.rpcPlace !== "internet"
                                Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                                text: root.placeLine(root.rpcPlace) }
                    LogosSwitch { objectName: "rpcTorSwitch"; visible: !!root.rpcInUse && root.rpcPlace === "internet"
                                  text: "Reach it through Tor"; checkable: false; checked: !!root.rpcInUse && root.rpcInUse.tor === true
                                  enabled: root.ready && !root.networkLocked
                                  onClicked: root.setSource(root.rpcInUse.id, { tor: !(root.rpcInUse.tor === true) }) }
                    LogosText { visible: !!root.rpcInUse && root.rpcPlace === "internet" && root.rpcInUse.tor !== true
                                Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textTertiary
                                text: "Its network sees this computer reaching your node." }
                    LogosFrame {
                        Layout.fillWidth: true
                        visible: !root.networkLocked
                        contentItem: ColumnLayout {
                            id: rpcForm
                            readonly property string place: root.addressPlace(rpcAddress.text)
                            LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; text: root.rpcList.length > 0 ? "Use another address" : "Your node's address"
                                        font.weight: Theme.typography.weightBold }
                            LogosTextField { id: rpcAddress; objectName: "rpcAddress"; Layout.fillWidth: true
                                             placeholderText: "http://192.168.1.20:8332 or https://node.example" }
                            LogosText { objectName: "rpcAddressLine"; visible: rpcForm.place === "lan" || rpcForm.place === "onion"
                                        Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                        text: root.placeLine(rpcForm.place) }
                            LogosSwitch { id: rpcAddTor; objectName: "rpcAddTorSwitch"; property bool on: true
                                          visible: rpcForm.place === "internet"; text: "Reach it through Tor"
                                          checkable: false; checked: on; onClicked: on = !on }
                            LogosText { visible: rpcForm.place === "internet"; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText
                                        color: Theme.palette.textTertiary
                                        text: rpcAddTor.on ? "Otherwise its network sees this computer reaching your node."
                                                           : "Its network sees this computer reaching your node." }
                            LogosTextField { id: rpcName; objectName: "rpcName"; Layout.fillWidth: true; placeholderText: "Name (optional)" }
                            // The login's two fields side by side, or one under the other where they don't fit.
                            LogosItemLayout {
                                Layout.fillWidth: true
                                minimumContentWidth: rpcUser.implicitWidth
                                LogosTextField { id: rpcUser; objectName: "rpcUser"; placeholderText: "RPC username (optional)" }
                                meta: [ LogosTextField { id: rpcPass; objectName: "rpcPass"; Layout.fillWidth: true; placeholderText: "RPC password (optional)"; echoMode: TextInput.Password } ]
                            }
                            // Why Add and use is off, once something else is typed: it needs the address.
                            LogosText { objectName: "addRpcHint"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                        font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                        text: rpcAddress.text.trim() === "" && (rpcName.text.trim() !== "" || rpcUser.text !== "" || rpcPass.text !== "")
                                              ? "Type your node's address too." : "" }
                            LogosButton {
                                objectName: "addRpcButton"
                                text: "Add and use"
                                enabled: root.ready && rpcAddress.text.trim() !== ""
                                onClicked: {
                                    var place = rpcForm.place
                                    var address = rpcAddress.text.trim(), name = rpcName.text.trim()
                                    var user = rpcUser.text, pass = rpcPass.text
                                    rpcPass.text = ""
                                    root.networkCall(backend.addRpcSource(address, user, pass, name, place === "onion" || (place === "internet" && rpcAddTor.on)),
                                                     "sources", null, function () { rpcAddress.text = ""; rpcName.text = "" })
                                }
                            }
                        }
                    }
                    WhichTorChoice { id: nodeWhichTor; prefix: "node_"
                                     visible: root.rpcUsesTor || (!root.networkLocked && (rpcForm.place === "onion" || (rpcForm.place === "internet" && rpcAddTor.on))) }
                }
                // Where payments go out, with your node on.
                ColumnLayout {
                    objectName: "localSendsPane"
                    visible: root.localSends !== ""
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spacing.small
                    spacing: Theme.spacing.tiny
                    LogosText { text: "Sending payments"; font.weight: Theme.typography.weightBold }
                    SendsOption { via: "servers"; label: "Through public servers, over Tor"; note: root.sendsServersNote }
                    LogosText { objectName: "localSendsServersLine"; visible: root.localSends === "servers"
                                Layout.fillWidth: true; Layout.leftMargin: root.choiceIndent; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textTertiary
                                text: root.sendOperators.length > 0 ? "Through " + root.sendOperators.join(" or ") + "."
                                      : "No Electrum server is on for " + (root.sourcesNetwork || "this network") + ", so your node sends them itself." }
                    // One Which Tor: the one under your node's address when that is shown.
                    WhichTorChoice { prefix: "sends_"; Layout.leftMargin: root.choiceIndent
                                     visible: root.localSends === "servers" && root.sendOperators.length > 0
                                              && !(root.nodePlace === "rpc" && nodeWhichTor.visible) }
                    SendsOption { via: "node"; label: "Through your node"; note: root.sendsNodeNote }
                    LogosNotice {
                        objectName: "localSendsNotice"
                        Layout.fillWidth: true
                        severity: LogosNotice.Error
                        shown: root.networkNote !== "" && root.networkNoteAt === "sends"
                        message: shown ? root.networkNote : ""
                    }
                }
            }

            // ---- Public sources ----
            RowLayout {
                objectName: "publicOption"
                visible: root.sourcesRead
                Layout.fillWidth: true
                Layout.topMargin: Theme.spacing.small
                Choice { objectName: "chainChoice_public"; checkable: false; checked: root.chainTop === "public"
                         enabled: root.ready && !root.networkLocked; text: "Public sources"; onClicked: root.chooseChain("public") }
                LogosInfoButton {
                    objectName: "operatorsInfo"
                    title: "How public sources work"
                    text: "Bitcoin peers and Electrum servers."
                    dialogWidth: 700
                    dialogContentItem: ScrollView {
                        id: sourceHelpScroll
                        objectName: "sourceHelpScroll"
                        implicitHeight: Math.max(120, Math.min(540, root.height - 180))
                        // Down only: the text wraps at the dialog's width.
                        contentWidth: availableWidth
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        ColumnLayout {
                            id: sourceHelpColumn
                            width: sourceHelpScroll.availableWidth - sourceHelpScroll.effectiveScrollBarWidth
                            spacing: Theme.spacing.large
                            Repeater {
                                model: [
                                    { heading: "Bitcoin peers", body: "The default. The wallet downloads block filters from Bitcoin peers and finds your payments on this computer, so no server learns your addresses. Peers don't share payments before they confirm." },
                                    { heading: "Electrum servers", body: "Wallet servers. One gives fees by default. With History on, a server looks up your payments, confirmed or not, and learns your addresses. With Electrum servers chosen, the servers decide the chain." },
                                    { heading: "Who runs a server", body: "Blockstream and others each run several servers. A server's regular and onion addresses reach the same people, and count once." },
                                    { heading: "Advanced settings", body: "History looks up your payments. Tor hides your IP from a server, but not what you ask; onion addresses need it. Peers of your own, custom servers, certificates and the connection record are under Details or Advanced." }
                                ]
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spacing.small
                                    LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap
                                                text: modelData.heading; font.weight: Theme.typography.weightBold }
                                    LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap
                                                text: modelData.body; color: Theme.palette.textSecondary }
                                }
                            }
                        }
                    }
                }
            }
            LogosText { visible: root.sourcesRead; Layout.fillWidth: true; Layout.leftMargin: root.choiceIndent; wrapMode: Text.Wrap
                        color: Theme.palette.textSecondary; text: root.publicSummary }
            ColumnLayout {
                objectName: "publicPane"
                visible: root.sourcesRead && root.chainTop === "public"
                Layout.fillWidth: true
                Layout.leftMargin: root.choiceIndent
                spacing: Theme.spacing.small
                Repeater {
                    model: root.sourceList.length > 0 ? root.publicOptions : []
                    RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: Theme.spacing.small
                        // Its "i" stays beside the label, which wraps where the line is short.
                        Choice { objectName: "chainChoice_" + modelData.mode; checkable: false; Layout.maximumWidth: Math.ceil(implicitWidth)
                                 checked: root.publicMode === modelData.mode; enabled: root.ready && !root.networkLocked
                                 text: modelData.label; onClicked: root.chooseChain(modelData.mode) }
                        ChoiceInfo { objectName: "chainInfo_" + modelData.mode; title: modelData.label
                                     lines: [{ name: "chainNote_" + modelData.mode, text: modelData.note }] }
                        Item { Layout.fillWidth: true }
                    }
                }
                LogosNotice {
                    objectName: "noChainNotice"
                    Layout.fillWidth: true
                    severity: LogosNotice.Warning
                    shown: root.sourcesConfigured && root.chainSources.length === 0
                    message: root.publicMode === "electrum" ? "Turn on at least one Electrum server, under Fees."
                             : "Choose Bitcoin peers or Electrum servers."
                }
                LogosNotice {
                    objectName: "oneOperatorNotice"
                    Layout.fillWidth: true
                    // Kyoto below its quorum (testnet4) is the same risk: one peer alone decides.
                    shown: root.onePeerDecides || (root.sourcesConfigured && root.serversDecideChain && root.chainOperators.length === 1)
                    title: root.onePeerDecides ? "One peer decides this wallet's chain" : ""
                    message: !shown ? ""
                             : root.onePeerDecides
                               ? "Only one Bitcoin peer could be reached, so its headers and filters have nothing to check them "
                                 + "against. Add peers of your own under Advanced settings, or turn on a server run by someone else."
                               : "Bitcoin peers are off, so the Electrum servers in use decide the chain, and "
                                 + root.chainOperators[0] + " runs them all: nothing checks them. Turn on Bitcoin peers, or a server run by someone else."
                }

                // Changed only while no account is open. Absent from an older node module.
                ColumnLayout {
                    id: torUseSettings
                    objectName: "torUseSettings"
                    visible: root.torUse !== ""
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spacing.small
                    spacing: Theme.spacing.small
                    LogosText { text: "Use Tor for"; font.weight: Theme.typography.weightBold }
                    LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary; text: root.torUseTorIntro }
                    Repeater {
                        model: root.torUseModes
                        TorUseOption {
                            required property string modelData
                            prefix: "torUse_"
                            mode: modelData
                            source: root.publicMode === "electrum" ? "electrum" : "peers"
                            checked: root.torUse === modelData
                            choosable: root.ready && !root.networkLocked
                            onPicked: {
                                if (modelData !== root.torUse)
                                    root.networkCall(backend.setTorUse(modelData), "torUse", null, function () { root.torUseAnswered = true })
                            }
                        }
                    }
                    LogosText { objectName: "torUseEveryMode"; Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText
                                color: Theme.palette.textTertiary; text: root.torUseEveryMode }
                    LogosText { objectName: "torUseLocked"; visible: root.networkLocked; Layout.fillWidth: true; wrapMode: Text.Wrap
                                color: Theme.palette.textSecondary; text: "Close your open accounts to change this." }
                    LogosNotice {
                        objectName: "torUseNote"
                        Layout.fillWidth: true
                        severity: LogosNotice.Error
                        shown: root.networkNote !== "" && root.networkNoteAt === "torUse"
                        message: shown ? root.networkNote : ""
                    }
                }
                WhichTorChoice { visible: root.torUse !== "none" }
                LogosText { objectName: "whichTorScope"; visible: root.torUse !== "none"; Layout.fillWidth: true; wrapMode: Text.Wrap
                            font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textTertiary; text: "Which Tor is one setting for every network." }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spacing.medium
                    LogosText { objectName: "feesHeading"; text: "Fees"; font.pixelSize: Theme.typography.subtitleText; font.weight: Theme.typography.weightBold }
                    Item { Layout.fillWidth: true }
                    LogosButton { id: feeServersToggle; objectName: "feeServersButton"; property bool expanded: false
                                  visible: root.publicMode !== "electrum"; text: expanded ? "Hide" : "Change"; onClicked: expanded = !expanded }
                }
                LogosText { objectName: "feeSourceLine"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                            color: Theme.palette.textSecondary; text: root.feeSourceLine() }
                // One list of Electrum servers: under Fees, open while they decide the chain.
                ColumnLayout {
                    objectName: "electrumPane"
                    Layout.fillWidth: true
                    visible: root.publicMode === "electrum" || feeServersToggle.expanded
                    spacing: Theme.spacing.small
                    LogosText { objectName: "electrumHeading"; text: "Electrum servers"; font.weight: Theme.typography.weightBold }
                    LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                                text: "Wallet servers. Every one switched on gives fees, and decides the chain while Electrum servers are chosen." }
                    SourceList { objectName: "electrumSources"; Layout.fillWidth: true; entries: root.sourceList.filter(function (s) { return s.kind === "electrum" }) }
                    LogosText { visible: !root.sourceList.some(function (s) { return s.kind === "electrum" }); Layout.fillWidth: true
                                wrapMode: Text.Wrap; text: "No Electrum servers on this network."; color: Theme.palette.textTertiary }
                }

                LogosText { objectName: "pendingHeading"; Layout.fillWidth: true; wrapMode: Text.Wrap
                            text: "Payments before they confirm"; font.pixelSize: Theme.typography.subtitleText
                            font.weight: Theme.typography.weightBold; Layout.topMargin: Theme.spacing.medium }
                LogosText { objectName: "pendingLine"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                            color: Theme.palette.textSecondary; text: root.pendingLine() }
                RowLayout {
                    objectName: "pendingChoice"
                    Layout.fillWidth: true
                    visible: !root.networkLocked && (root.historyServers.length > 0 || root.pendingCandidates.length > 0)
                    LogosSwitch {
                        id: pendingSwitch
                        objectName: "pendingSwitch"
                        text: "Show them"
                        checkable: false
                        checked: root.historyServers.length > 0
                        enabled: root.ready && (checked || (pendingServerChoice.currentIndex >= 0 && pendingServerChoice.currentIndex < root.pendingCandidates.length))
                        onClicked: checked ? root.stopPending() : root.startPending(root.pendingCandidates[pendingServerChoice.currentIndex].id)
                    }
                    LogosComboBox {
                        id: pendingServerChoice
                        objectName: "pendingServerChoice"
                        visible: !pendingSwitch.checked
                        Layout.fillWidth: true
                        model: root.pendingCandidates.map(function (s) { return s.label || s.id })
                    }
                }

                LogosButton {
                    id: advancedToggle
                    objectName: "advancedSourcesButton"
                    Layout.topMargin: Theme.spacing.medium
                    property bool expanded: false
                    text: expanded ? "Hide advanced settings" : "Advanced settings"
                    onClicked: expanded = !expanded
                }
                ColumnLayout {
                    objectName: "advancedSourcesPane"
                    Layout.fillWidth: true
                    visible: advancedToggle.expanded
                    spacing: Theme.spacing.small
                    LogosText { text: "Bitcoin peers"; font.pixelSize: Theme.typography.subtitleText }
                    LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                                text: "The default onion peers need Tor. Details lists the peers, and takes peers of your own." }
                    SourceList { Layout.fillWidth: true; entries: root.sourceList.filter(function (s) { return s.kind === "kyoto" && !s.lan }) }
                    ColumnLayout {
                        objectName: "addSourcePane"
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spacing.small
                        visible: !root.networkLocked
                        spacing: Theme.spacing.tiny
                        LogosText { text: "Add a custom server"; font.weight: Theme.typography.weightMedium }
                        LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                                    text: "An Electrum server you run or trust: an address like 192.168.1.20:50001 or electrs.lan, "
                                          + "or ssl://host:port. Servers on your own network are reached directly, without Tor. It joins the Electrum servers under Fees." }
                        // The address, then its name and Add: under it where the line is short of room.
                        LogosItemLayout {
                            Layout.fillWidth: true
                            minimumContentWidth: addSourceAddress.implicitWidth
                            LogosTextField { id: addSourceAddress; objectName: "addSourceAddress"
                                             placeholderText: "192.168.1.20:50001" }
                            meta: [
                                LogosTextField { id: addSourceName; objectName: "addSourceName"; Layout.fillWidth: true
                                                 Layout.minimumWidth: root.itemLayoutTokens.minimumContentWidth
                                                 placeholderText: "Name (optional)" },
                                LogosButton { objectName: "addSourceButton"; text: "Add"
                                              enabled: root.ready && addSourceAddress.text.trim() !== ""; onClicked: pane.addSource() }
                            ]
                        }
                        // Why Add is off, once a name is typed: it needs the address.
                        LogosText { objectName: "addSourceHint"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                    text: addSourceName.text.trim() !== "" && addSourceAddress.text.trim() === "" ? "Type the server's address too." : "" }
                    }
                    ColumnLayout {
                        objectName: "exposurePane"
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spacing.small
                        spacing: Theme.spacing.tiny
                        LogosText { text: "Connection record"; font.pixelSize: Theme.typography.subtitleText }
                        LogosText { objectName: "exposureEmpty"; Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                                    visible: root.exposureServers.length === 0
                                    text: root.walletOpen ? "No server has been asked about this wallet's addresses."
                                                          : "The record is kept with each wallet, and shows once one is open." }
                        Repeater {
                            model: root.exposureServers
                            LogosText {
                                Layout.fillWidth: true; wrapMode: Text.WrapAnywhere; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                text: (modelData.url || modelData.source || "") + " (" + (modelData.operator || "") + ") · "
                                      + (modelData.role || "history") + " since " + root.whenOf(modelData.since)
                                      + (modelData.last ? ", last " + root.whenOf(modelData.last) : "")
                            }
                        }
                        LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText
                                    visible: root.exposes.length > 0
                                    text: "With History on, " + root.exposes.map(function (e) { return e.id }).join(", ")
                                          + (root.exposes.length === 1 ? " learns" : " learn") + " every address of a wallet you open." }
                    }
                }
            }
            ColumnLayout {
                objectName: "walletSourcesPane"
                visible: root.walletOnlySources.length > 0
                Layout.fillWidth: true
                Layout.topMargin: Theme.spacing.small
                spacing: Theme.spacing.tiny
                LogosText { text: "The open wallet's servers"; font.weight: Theme.typography.weightMedium }
                LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                            text: "Set for this network outside the list above, such as a test chain's own. The open wallet uses these." }
                Repeater {
                    model: root.walletOnlySources
                    // Its name and address, its state at the end; under them where the line is short of room.
                    LogosItemLayout {
                        Layout.fillWidth: true
                        RowLayout {
                            LogosText { textFormat: Text.PlainText; text: modelData.id; font.weight: Theme.typography.weightMedium
                                        Layout.fillWidth: true; Layout.maximumWidth: Math.ceil(implicitWidth); elide: Text.ElideRight }
                            LogosText { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText
                                        color: Theme.palette.textTertiary; text: modelData.url || "" }
                        }
                        meta: [
                            LogosText { objectName: "walletSourceState_" + modelData.id; textFormat: Text.PlainText; wrapMode: Text.Wrap
                                        color: modelData.suspect === true ? Theme.palette.error
                                               : (modelData.state === "ok" ? Theme.palette.success : Theme.palette.warning)
                                        text: root.walletSourceLine(modelData) }
                        ]
                    }
                }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent; anchors.margins: Theme.pageMargin(root.width); spacing: Theme.spacing.medium

        // The sync state as the chip says it, kept as its own item so it has a name to read.
        LogosText { id: syncChipText; objectName: "syncChip"; visible: false; textFormat: Text.PlainText
                    text: root.ready ? root.syncChip(root.status) : "Connecting…" }

        // Top bar, as in the Ethereum wallet: title + description (help at the title) on the left;
        // the accounts button, the account picker and the network chip on the right, or under the
        // title where the line is short of room.
        LogosItemLayout {
            id: header
            objectName: "walletHeader"
            Layout.fillWidth: true
            minimumContentWidth: titleRow.implicitWidth

            ColumnLayout {
                spacing: Theme.spacing.tiny
                RowLayout {
                    id: titleRow
                    Layout.fillWidth: true
                    spacing: Theme.spacing.small
                    LogosText { objectName: "walletTitle"; text: "Bitcoin Wallet"; color: Theme.palette.text; font.pixelSize: Theme.typography.titleText; font.weight: Theme.typography.weightBold }
                    LogosInfoButton {
                        objectName: "walletHelp"
                        title: "Bitcoin Wallet"
                        Accessible.name: "Help: Bitcoin Wallet"
                        text: "Hold, send and receive Bitcoin. Accounts come from your signer apps (Keystore, Keycard or a Keycard Shell); this app never holds their keys. "
                              + "It reads Bitcoin's chain from your own node or from public sources, set per network under the network chip."
                    }
                    Item { Layout.fillWidth: true }
                }
                LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; text: "Your Bitcoin accounts, payments and activity."
                            color: Theme.palette.textSecondary; font.pixelSize: Theme.typography.secondaryText }
            }

            meta: [
            LogosIconButton {
                id: accountsButton
                objectName: "manageAccountsButton"
                Layout.alignment: Qt.AlignVCenter
                flat: true
                size: Theme.size.controlSmall
                iconSize: Theme.size.iconSmall
                iconSource: LogosIcons.grid
                iconColor: isActive ? Theme.palette.text : Theme.palette.textTertiary
                Accessible.name: "Accounts"
                ToolTip.text: "Accounts"
                ToolTip.visible: hovered
                ToolTip.delay: 400
                onClicked: root.manageAccounts()
            },

            // The compact picker shared with the Ethereum wallet. Picking an account opens it; picking
            // another while one is open closes that one first.
            Accounts.CompactAccountPicker {
                id: accountPicker
                objectName: "accountPicker"
                visible: root.ready && root.accountEntries.length > 0
                // Its own width beside the title; under it, the rest of the accounts button's line, and
                // the network chip on the next.
                Layout.preferredWidth: root.pickerWidth
                Layout.minimumWidth: Math.min(implicitWidth, header.width - accountsButton.width - header.spacing)
                Layout.fillWidth: true
                entries: root.accountEntries
                currentKey: root.accountId
                placeholder: !root.accountsRead ? "Loading accounts…" : "Select an account"
                canPick: function (entry) { return root.canOpenAccount(root.homeAccount(entry)) }
                enabled: root.accountsRead && backend.accountsError === "" && root.accountEntries.length > 0
                         && !root.busy && !root.opening && root.walletState !== "closing" && root.pendingKind !== "close"
                lockedWallets: Roster.lockedWallets(root.signerWallets)
                Accessible.name: "Bitcoin account: " + displayText
                onPicked: function (entry) { root.pickAccount(root.homeAccount(entry)) }
                onUnlock: function (seeds) { root.unlockWallets(seeds) }
                Connections {
                    target: accountPicker.popup
                    function onOpened() { if (root.ready) backend.refresh() }
                }
            },

            // The network and its sync state, as one chip: it opens Node (network, chain source, Tor).
            // Green = real coins, orange = a test network. The sync detail is in the tooltip.
            LogosBadge {
                id: networkChip
                objectName: "networkChip"
                visible: root.ready
                signal clicked()
                onClicked: networkSheet.open()
                text: (root.displayedNetwork || "—") + (root.localNodeChecking ? " · Checking node…" : root.localNodeConnecting ? " · Connecting…" : root.localNodeIdle ? " · " + root.localNodeChip() : root.walletOpen ? " · " + syncChipText.text : "")
                // While the node in Logos is what's missing, its own state sets the colour: red when
                // something must be fixed (stopped, failed), yellow while it is on its way.
                color: root.localNodeChecking || root.localNodeConnecting ? Theme.palette.textSecondary
                       : root.localNodeIdle
                       ? (root.localNodePhase === "starting" || root.localNodePhase === "syncing" || root.localNodePhase === "wrong_network"
                          ? Theme.palette.warning : Theme.palette.error)
                       : root.walletOpen && root.syncState(root.status) !== "synced" && root.syncState(root.status) !== "local"
                       ? root.syncColor(root.status)
                       : root.displayedNetwork === "mainnet" ? Theme.palette.success : Theme.palette.accentOrange
                HoverHandler { id: networkChipHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: networkChip.clicked() }
                ToolTip.visible: networkChipHover.hovered && root.walletOpen
                ToolTip.text: root.syncLabel(root.status) + (root.status.historyServer ? "\n" + root.historyLine(root.status.historyServer) : "")
                ToolTip.delay: 400
            }
            ]
        }

        // Fully locked only: one unlock block per device app, as in the Ethereum wallet, so a Keycard
        // wallet sends the person to the Keycard app (the kit's LockedBanner names only "the Signer
        // app"). Once an account is unlocked, the locked wallets live in the picker's dropdown.
        Repeater {
            objectName: "accountsLockedByDevice"
            model: root.ready && root.accountEntries.length === 0
                   ? Roster.lockedByDevice(Roster.lockedWallets(root.signerWallets)) : []
            delegate: LogosNotice {
                required property var modelData
                readonly property string deviceKey: modelData.device.replace(/\s+/g, "")
                objectName: "accountsLocked_" + deviceKey
                Layout.fillWidth: true
                title: modelData.count === 1 ? "1 " + modelData.device + " wallet is locked"
                                             : modelData.count + " " + modelData.device + " wallets are locked"
                message: modelData.hint
                actions: [
                    LogosButton {
                        objectName: "accountsUnlock_" + deviceKey
                        variant: LogosButton.Variant.Primary
                        text: "Unlock"
                        onClicked: root.unlockWallets(modelData.seeds)
                    }
                ]
            }
        }

        LogosText { objectName: "deviceAbsentNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                    textFormat: Text.PlainText; color: Theme.palette.textSecondary
                    text: root.deviceAbsent(root.selectedAccount)
                          ? root.deviceName(root.selectedAccount) + " not connected · you can view this wallet; sending needs the device" : "" }
        LogosText { objectName: "deviceReasonLine"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                    textFormat: Text.PlainText; color: Theme.palette.textSecondary
                    text: root.reasonLine(root.selectedAccount) }
        LogosText { objectName: "accountsErrorLine"; Layout.fillWidth: true; wrapMode: Text.Wrap
                    textFormat: Text.PlainText; color: Theme.palette.warning
                    visible: text !== ""
                    text: root.ready ? Errors.human(backend.accountsError) : "" }

        // Under the status on every page: a refused switch can race a wallet another app opens.
        LogosText { objectName: "switchNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    color: root.pendingNetwork !== "" ? Theme.palette.textSecondary : Theme.palette.warning
                    text: !root.ready || root.sheetUp || (root.pendingNetwork === "" && backend.switchJson === root.switchSeen)
                          ? "" : root.switchNote() }
        LogosText { objectName: "openQueuedNote"; visible: !!root.openQueued.error; Layout.fillWidth: true; wrapMode: Text.Wrap
                    textFormat: Text.PlainText; color: Theme.palette.textSecondary
                    text: root.openQueued.network ? "Opening on " + root.openQueued.network + " once the switch applies…"
                                                  : "Opening once the last wallet has closed…" }

        LogosNotice {
            objectName: "errorNotice"
            Layout.fillWidth: true
            severity: LogosNotice.Error
            closable: true
            shown: false
            message: root.pageLastError
            onMessageChanged: shown = message.length > 0
            Component.onCompleted: shown = message.length > 0
        }
        LogosNotice {
            objectName: "torConnectionNotice"
            Layout.fillWidth: true
            severity: LogosNotice.Error
            shown: root.torFailureSource !== null || root.torUnusable
            title: root.torUnusable ? root.torLine() : (root.ownTor ? "Cannot reach your Tor" : "Cannot reach Tor")
            message: root.torUnusable ? root.torTrouble() : root.torHelp
            actions: [
                LogosButton {
                    objectName: "manageTorButton"
                    visible: root.proxySetting === "tor"
                    text: "Manage Tor…"
                    onClicked: root.manageTor()
                },
                LogosButton {
                    objectName: "torSourcesButton"
                    text: "Node"
                    onClicked: { if (root.walletOpen) root.selectTab(4); else networkSheet.open() }
                },
                LogosButton {
                    objectName: "retryTorButton"
                    visible: root.torFailureSource !== null
                    text: root.probe.state === "probing" ? "Checking…" : "Check connection"
                    enabled: root.ready && root.probe.state !== "probing"
                    onClicked: { if (root.torFailureSource) backend.probeSource(root.torFailureSource.id) }
                }
            ]
        }
        LogosNotice {
            objectName: "unavailableNotice"
            Layout.fillWidth: true
            severity: LogosNotice.Warning
            shown: root.status.unavailable === true
            title: "The wallet backend is not answering"
            message: shown ? String(root.status.error || "") : ""
        }
        LogosNotice {
            objectName: "authoritySuspectBanner"
            Layout.fillWidth: true
            severity: LogosNotice.Error
            shown: root.walletOpen && root.authorityAlerts.length > 0
            title: shown ? root.alertTitle(root.authorityAlerts[0]) : ""
            message: shown ? "The wallet refused it and keeps the chain it checked: nothing on the refused chain counts. "
                             + "If this repeats, Kyoto's peers may be lying to it. Check its peers in Settings, or turn on a server."
                             + (root.authorityAlerts[0].detail ? "\n" + root.authorityAlerts[0].detail : "") : ""
            actions: [
                LogosButton { objectName: "authorityAlertSourcesButton"; text: "Node"; onClicked: root.selectTab(4) },
                LogosButton { objectName: "dismissAuthorityAlertButton"; text: "Dismiss"; onClicked: backend.dismissAlerts() }
            ]
        }
        LogosNotice {
            objectName: "uncheckedBanner"
            Layout.fillWidth: true
            severity: LogosNotice.Warning
            shown: root.walletOpen && root.uncheckedAlerts.length > 0 && !root.uncheckedResolved
            title: "Payments older than this wallet's chain"
            message: shown ? "A server reported payments older than where this wallet's chain starts"
                             + (root.chainBase !== null ? ", block " + root.group(root.chainBase) : "")
                             + ". Nothing could check them, so they are not counted as confirmed. "
                             + "Setting an earlier birthday lets Kyoto check them."
                             + (root.uncheckedAlerts[0].detail ? "\n" + (root.uncheckedAlerts[0].source || "") + ": " + root.uncheckedAlerts[0].detail : "") : ""
            actions: [
                LogosButton { objectName: "uncheckedBirthdayButton"; text: "Set an earlier birthday"
                              enabled: root.ready && !root.busy; onClicked: birthdaySheet.open() },
                LogosButton { objectName: "dismissUncheckedButton"; text: "Dismiss"; onClicked: backend.dismissAlerts() }
            ]
        }
        LogosNotice {
            objectName: "alertBanner"
            Layout.fillWidth: true
            severity: LogosNotice.Warning
            shown: root.walletOpen && root.sourceAlerts.length > 0
            title: shown ? root.alertTitle(root.sourceAlerts[0]) : ""
            message: shown ? root.alertMessage(root.sourceAlerts[0])
                             + (root.sourceAlerts.length > 1 ? "\n" + (root.sourceAlerts.length - 1) + " earlier alert" + (root.sourceAlerts.length > 2 ? "s" : "") : "") : ""
            actions: [
                LogosButton { objectName: "alertSourcesButton"; text: "Node"; onClicked: root.selectTab(4) },
                LogosButton { objectName: "dismissAlertsButton"; text: "Dismiss"; onClicked: backend.dismissAlerts() }
            ]
        }
        // Above the tabs: it stays until the payment is settled or forgotten.
        LogosNotice {
            objectName: "sendUnknownBanner"
            Layout.fillWidth: true
            severity: LogosNotice.Warning
            shown: root.sendOutcome(root.send) === "unknown"
            title: "A payment's outcome is unknown"
            message: "It may have left. Rebroadcast it, or speed it up with a higher fee; do not pay again from other coins while it could still confirm."
            actions: [ LogosButton { objectName: "showUnknownButton"; text: "Show"; onClicked: reviewSheet.open() } ]
        }
        LogosNotice {
            objectName: "sendWaitingBanner"
            Layout.fillWidth: true
            severity: LogosNotice.Info
            shown: root.walletOpen && root.sendOpen && root.sendOutcome(root.send) !== "unknown" && !reviewSheet.visible
            title: root.sendLive ? (root.ownSend ? "A send is waiting for the signer app" : "A send another app asked for is waiting")
                                 : "A send has settled"
            message: root.sendHeadline(root.send)
            actions: [ LogosButton { objectName: "showReviewButton"; text: "Show"; onClicked: reviewSheet.open() } ]
        }

        // ================= NO WALLET OPEN =================
        ColumnLayout {
            objectName: "openPage"
            visible: root.ready && !root.walletOpen
            Layout.fillWidth: true; Layout.fillHeight: true
            spacing: Theme.spacing.small

            // A network's first visit: Node is the one place this is set, and accounts wait for it.
            LogosNotice {
                objectName: "nodeSetupNotice"
                Layout.fillWidth: true
                shown: root.nodeSetupNeeded
                title: "Set up Node for " + (root.torUseNetwork || "this network")
                message: "Before an account opens on " + (root.torUseNetwork || "this network") + ", choose where the wallet "
                         + "gets Bitcoin's chain and what to use Tor for. Each network has its own setting."
                actions: [ LogosButton { objectName: "nodeSetupButton"; text: "Open Node"; variant: LogosButton.Variant.Primary
                                         enabled: root.ready; onClicked: networkSheet.open() } ]
            }

            // While the person decides in the Signer app.
            LogosFrame {
                objectName: "keysWaitPanel"
                visible: root.opening
                Layout.fillWidth: true
                contentItem: ColumnLayout {
                    spacing: Theme.spacing.small
                    RowLayout {
                        LogosSpinner { Layout.preferredWidth: Theme.size.iconMedium; Layout.preferredHeight: Theme.size.iconMedium; running: root.opening }
                        LogosText { objectName: "keysWaitTitle"; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    font.pixelSize: Theme.typography.subtitleText; textFormat: Text.PlainText
                                    text: root.pendingKind === "cancel" ? "Withdrawing the request…"
                                          : root.walletState === "opening" ? "Opening the wallet…"
                                          : (root.awaitingKeys ? "Waiting for the Signer app" : "Asking the Signer app…") }
                    }
                    LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                                text: "Allow opening the selected account in the Signer app; it unlocks the wallet first if it is locked. Passwords and recovery phrases stay there." }
                    LogosText { objectName: "keysNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                textFormat: Text.PlainText; color: Theme.palette.warning; text: root.keysNote }
                    RowLayout {
                        spacing: Theme.spacing.small
                        LogosButton { objectName: "askKeysAgainButton"; text: "Ask again"; visible: root.openHandle !== ""
                                      enabled: root.ready; onClicked: root.askKeys() }
                        LogosButton { objectName: "cancelOpenButton"; text: root.pendingKind === "cancel" ? "Cancelling…" : "Cancel"
                                      enabled: root.ready && root.pendingKind !== "cancel"; onClicked: backend.closeWallet() }
                    }
                }
            }

            ColumnLayout {
                objectName: "openForm"
                visible: !root.opening
                Layout.fillWidth: true
                spacing: Theme.spacing.small
                LogosText {
                    objectName: "pickAccountHint"
                    visible: root.accountEntries.length > 0 && !root.nodeSetupNeeded
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spacing.xxlarge
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    color: Theme.palette.textSecondary
                    text: "Pick an account at the top to open it."
                }
                // No account on this network, and nothing locked to unlock: say where accounts come from.
                ColumnLayout {
                    objectName: "noWalletsState"
                    visible: root.accountsRead && root.accountEntries.length === 0
                             && Roster.lockedWallets(root.signerWallets).length === 0 && !root.nodeSetupNeeded
                    Layout.fillWidth: true
                    Layout.topMargin: Theme.spacing.xxlarge
                    spacing: Theme.spacing.small
                    LogosText { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                                text: "No Bitcoin accounts on " + (root.displayedNetwork || "this network")
                                font.pixelSize: Theme.typography.subtitleText; font.weight: Theme.typography.weightBold }
                    LogosText { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap
                                color: Theme.palette.textSecondary
                                text: "Add Bitcoin accounts in the Keystore or Keycard app, and they show up here." }
                }

                Item { Layout.fillHeight: true }
            }
            // Holds the page at the top while the form is hidden.
            Item { visible: root.opening; Layout.fillHeight: true }
        }

        // ================= A WALLET IS OPEN =================
        LogosTabBar {
            id: tabs
            objectName: "walletTabs"
            visible: root.walletOpen
            Layout.fillWidth: true
            // Not bound to root.page: a click assigns currentIndex and would break the binding.
            onCurrentIndexChanged: root.selectTab(currentIndex)
            LogosTabButton { text: "Balance" }
            LogosTabButton { text: "Send" }
            LogosTabButton { text: "Receive" }
            LogosTabButton { text: "Activity" }
            LogosTabButton { text: "Settings" }
        }

        StackLayout {
            visible: root.walletOpen
            Layout.fillWidth: true; Layout.fillHeight: true
            currentIndex: root.page

            // Home
            ScrollView {
                id: homeScroll
                clip: true
                contentWidth: availableWidth
                ColumnLayout {
                    // The content column, capped at columnWidth and centred.
                    readonly property real room: homeScroll.availableWidth - homeScroll.effectiveScrollBarWidth
                    width: Math.min(root.columnWidth, room)
                    x: (room - width) / 2
                    spacing: Theme.spacing.medium

                    LogosStatCard {
                        objectName: "confirmedCard"
                        Layout.fillWidth: true
                        label: "Confirmed balance"
                        value: root.balancesRead ? root.btcOf(root.balances.confirmed) + " BTC" : "— BTC"
                        caption: !root.balancesRead ? "Read once the wallet has synced"
                                 : root.balanceStale ? "As of block " + root.group(root.status.authority.height)
                                                       + (root.ageText(root.status.authority.tipAgeSecs) ? ", " + root.ageText(root.status.authority.tipAgeSecs) + " ago" : "")
                                                       + ". It catches up once the chain does."
                                 : root.hasBeyondGap ? "Confirmed on the wallet's own chain. Send spends this and the coins found beyond "
                                                       + "the gap limit: " + root.btcOf(root.spendableSat) + " BTC in all."
                                 : "Confirmed on the wallet's own chain. Send spends only this."
                        valueFontSizeMode: Text.HorizontalFit
                        labelTrailing: [
                            LogosInfoButton {
                                title: "Confirmed"
                                text: "Payments in blocks of the chain the wallet checked itself. What a server reports and the "
                                      + "wallet has not checked shows apart, below, and is not spent."
                            }
                        ]
                    }

                    BalanceRow {
                        objectName: "beyondGapRow"
                        visible: root.hasBeyondGap
                        title: "Found beyond your " + root.gapLimit + "-address gap limit"
                        amount: root.btcOf(root.beyondGap.sat) + " BTC"
                        // Spendable once confirmed, as any coin: the confirmed part is what Send counts.
                        note: (Number(root.beyondGap.count || 0) === 1 ? "1 coin" : (root.beyondGap.count || 0) + " coins")
                              + (root.beyondGapConfirmed === String(root.beyondGap.sat) ? ", yours and spendable: Send counts them."
                                 : ", yours: " + root.btcOf(root.beyondGapConfirmed) + " BTC of it is confirmed and spendable, and Send counts that.")
                        info: "These coins are yours, and you can spend them. Other wallets that use a gap limit of "
                              + root.gapLimit + " won't show them. Raising the gap limit in Settings makes them part "
                              + "of the normal balance."
                    }
                    BalanceRow {
                        objectName: "waitingRow"
                        visible: root.balancesRead && Number(root.balances.waiting || 0) > 0
                        title: "Waiting for the wallet's chain"
                        amount: root.btcOf(root.balances.waiting) + " BTC"
                        note: "A server reports these payments confirmed, in blocks the wallet's chain has not reached. "
                              + "They count once it does."
                    }
                    BalanceRow {
                        objectName: "uncheckedRow"
                        visible: root.balancesRead && Number(root.balances.unchecked || 0) > 0
                        title: "Reported, not checked"
                        amount: root.btcOf(root.balances.unchecked) + " BTC"
                        note: "A server reports these payments in blocks older than where this wallet's chain starts"
                              + (root.chainBase !== null ? " (block " + root.group(root.chainBase) + ")" : "")
                              + ", so nothing here could check them. They are not in the confirmed balance; an earlier "
                              + "birthday lets Kyoto check them."
                              + root.uncheckedRows.map(function (r) {
                                    return "\n+" + root.btcOf(r.amountSat) + " BTC" + (root.reporterOf(r) ? ", reported by " + root.reporterOf(r) : "")
                                }).join("")
                    }
                    BalanceRow {
                        objectName: "pendingRow"
                        visible: root.balancesRead && Number(root.balances.pending || 0) > 0
                        title: "Pending"
                        amount: root.btcOf(root.balances.pending) + " BTC"
                        // Your node checks a payment before it takes it into its mempool; a server's report can't be checked.
                        readonly property bool byNode: root.pendingRows.length > 0 && root.pendingRows.every(function (r) { return root.isNodeKind(r.reportedBy) })
                        note: (byNode ? "Seen by your node, waiting for a block. It counts once a block confirms it."
                                      : "Seen in a server's mempool, waiting for a block. Nothing here can check it until a block confirms it.")
                              + root.pendingRows.map(function (r) {
                                    return "\n+" + root.btcOf(r.amountSat) + " BTC"
                                           + (r.reportedBy && !root.isNodeKind(r.reportedBy) ? ", reported by " + root.sourceLabel(r.reportedBy) : "")
                                }).join("")
                    }
                    // What a send not confirmed yet means for the balance: the change it brings back. The
                    // transaction itself, and Speed up, are in Activity.
                    BalanceRow {
                        objectName: "sentRow"
                        // Only when change comes back: a send without change changes nothing still to come.
                        visible: root.balancesRead && Number(root.balances.sent || 0) > 0
                        title: "Change on its way back"
                        amount: root.balancesRead && Number(root.balances.sent || 0) > 0 ? root.btcOf(root.balances.sent) + " BTC" : ""
                        note: (root.unconfirmedSends.length > 1 ? "From " + root.unconfirmedSends.length + " sends" : "From a send")
                              + " not confirmed yet. It counts once confirmed."
                        extra: LogosButton {
                            objectName: "sentRowActivity"
                            compact: true
                            text: "Show in Activity"
                            onClicked: root.selectTab(3)
                        }
                    }
                    BalanceRow {
                        objectName: "immatureRow"
                        visible: root.balancesRead && Number(root.balances.immature || 0) > 0
                        title: "Mined, not spendable yet"
                        amount: root.btcOf(root.balances.immature) + " BTC"
                        note: "Newly mined coins become spendable after 100 confirmations."
                    }
                    BalanceRow {
                        objectName: "tooSmallRow"
                        visible: root.balancesRead && Number(root.tooSmall.count || 0) > 0
                        title: "Too small to spend"
                        amount: (root.tooSmall.count || 0) + (Number(root.tooSmall.count) === 1 ? " coin, " : " coins, ")
                                + root.btcOf(root.tooSmall.sat) + " BTC"
                        note: "Each is worth less than it costs to spend at today's fee rate"
                              + (root.feesKnown ? " (" + root.feeRates.normal + " sat/vB)" : "")
                              + ". They stay in your balance, and sends leave them out until fees come down."
                    }

                    LogosNotice {
                        objectName: "localNodeIdleNotice"
                        Layout.fillWidth: true
                        severity: root.localNodePhase === "syncing" || root.localNodePhase === "starting" ? LogosNotice.Info : LogosNotice.Warning
                        shown: root.localNodeIdle
                        title: root.localNodeTitle()
                        message: root.localNodeMessage()
                                 + (root.nodeAppNote ? "\n" + root.nodeAppNote : "")
                        actions: [ LogosButton { objectName: "openNodeFromBalance"; text: "Open Bitcoin Node"
                                                 variant: LogosButton.Variant.Primary; enabled: root.ready
                                                 onClicked: root.manageNode() } ]
                    }
                    LogosFrame {
                      objectName: "syncCard"
                      Layout.fillWidth: true
                      // Synced needs no block here: the network chip says it, with the block in its tooltip.
                      visible: !root.localNodeIdle && !root.localNodeChecking && (root.syncState(root.status) !== "synced" || root.rescanning || !!root.status.lastError
                               || (!!root.prunedGap && !!root.prunedGap.via) || root.kyotoTorLine(root.status) !== ""
                               || ((root.status.authority || {}).kind === "rpc_node" && Number(root.nodeStatus.pendingScanRemaining || 0) > 0))
                      contentItem: ColumnLayout {
                        spacing: Theme.spacing.tiny
                        LogosText { objectName: "syncLine"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                    visible: root.syncState(root.status) !== "synced"
                                    color: root.localNodeConnecting ? Theme.palette.textSecondary : root.syncColor(root.status)
                                    text: root.localNodeConnecting ? "Connecting to your node…" + (root.isNum((root.localNodeStatus || {}).blocks) ? " It is at block " + root.group(root.localNodeStatus.blocks) + "." : "")
                                                                   : root.syncLabel(root.status) }
                        LogosProgressBar {
                            objectName: "headersProgress"
                            Layout.fillWidth: true
                            readonly property var share: root.headerPhaseShare(root.status)
                            visible: root.syncState(root.status) === "headers"
                            indeterminate: share === null
                            value: share === null ? 0 : share / 100
                        }
                        LogosProgressBar {
                            objectName: "syncProgress"
                            Layout.fillWidth: true
                            readonly property var scan: root.kyotoScan(root.status)
                            readonly property var share: scan !== null ? scan.share
                                                         : root.isNum(root.status.syncPercent) ? Number(root.status.syncPercent) : null
                            visible: root.syncState(root.status) === "syncing"
                            indeterminate: share === null
                            value: share === null ? 0 : share / 100
                        }
                        LogosText { objectName: "kyotoTorLine"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                    color: root.kyotoStatus.tor && root.kyotoStatus.tor.waiting === true ? Theme.palette.warning : Theme.palette.textSecondary
                                    text: root.kyotoTorLine(root.status) }
                        LogosText { objectName: "historyLine"; visible: !!root.status.historyServer && root.syncState(root.status) !== "synced"; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                    text: root.historyLine(root.status.historyServer) }
                        LogosText { visible: !!root.status.lastError && !root.localNodeConnecting; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.warning
                                    text: "Last sync error: " + (root.status.lastError || "") }
                        LogosText { objectName: "rpcPendingScanLine"; visible: (root.status.authority || {}).kind === "rpc_node" && Number(root.nodeStatus.pendingScanRemaining || 0) > 0
                                    Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                    color: Theme.palette.textSecondary
                                    text: "Checking pending transactions: " + root.group(root.nodeStatus.pendingScanRemaining) + " remaining" }
                        // A pruned node's gap that another source covers, or has covered.
                        LogosText { objectName: "prunedGapLine"; visible: !!root.prunedGap && !!root.prunedGap.via
                                    Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                    color: Theme.palette.textSecondary
                                    text: root.prunedGap ? (root.prunedGap.resolved === true ? "Older blocks scanned via " : "Older blocks via ")
                                                           + root.prunedGap.via + " (" + root.gapBlocks(root.prunedGap) + ")" : "" }
                        ColumnLayout {
                            objectName: "rescanPane"
                            visible: root.rescanning
                            Layout.fillWidth: true
                            spacing: Theme.spacing.tiny
                            LogosText { objectName: "rescanLine"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                        font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                        // A server's full scan has no height to count: no share then.
                                        text: (root.rescanPass(root.status) > 0
                                               ? "Rescanning with a wider address range (pass " + root.rescanPass(root.status) + ")"
                                               : "Rescanning from block " + root.group(root.status.rescanFrom))
                                              + (root.syncLineCounts(root.status) ? ""
                                                 : root.isNum(root.status.syncPercent) ? " · " + root.status.syncPercent + "%"
                                                 : (root.rescanPass(root.status) > 0 ? "" : "…")) }
                            LogosProgressBar { objectName: "rescanProgress"; Layout.fillWidth: true
                                               visible: !root.syncLineCounts(root.status)
                                               indeterminate: !root.isNum(root.status.syncPercent)
                                               value: root.isNum(root.status.syncPercent) ? Number(root.status.syncPercent) / 100 : 0 }
                        }
                      }
                    }
                    LogosNotice {
                        objectName: "prunedGapNotice"
                        Layout.fillWidth: true
                        severity: LogosNotice.Warning
                        shown: !!root.prunedGap && !root.prunedGap.via && root.prunedGap.resolved !== true
                        title: "Your node no longer holds some blocks"
                        message: shown ? "It pruned " + root.gapBlocks(root.prunedGap) + ", which may hold this wallet's payments, and "
                                         + "your node is asked alone. To scan them, choose Public sources in Settings until they are scanned." : ""
                    }
                    LogosNotice {
                        objectName: "needsBirthdayHomeNotice"
                        Layout.fillWidth: true
                        shown: root.needsBirthday && !root.rescanning
                        title: "When was this account first used?"
                        message: "It has no birthday, so it looks for payments from the block where its kind of "
                                 + "address began. That finds every payment but takes longer; a birthday lets it start later."
                        actions: [ LogosButton { objectName: "setBirthdayButton"; text: "Set the account's birthday"
                                                 enabled: root.ready && !root.busy; onClicked: birthdaySheet.open() } ]
                    }
                }
            }

            // Send
            ScrollView {
                id: sendScroll
                clip: true
                contentWidth: availableWidth
                ColumnLayout {
                    // The content column, capped at columnWidth and centred.
                    readonly property real room: sendScroll.availableWidth - sendScroll.effectiveScrollBarWidth
                    width: Math.min(root.columnWidth, room)
                    x: (room - width) / 2
                    spacing: Theme.spacing.small

                    LogosNotice {
                        objectName: "sendNodeNotice"
                        Layout.fillWidth: true
                        severity: root.sendWaitsForNode ? LogosNotice.Warning : LogosNotice.Info
                        shown: root.localNodeIdle
                        title: root.sendWaitsForNode ? "Sending waits for your node" : root.localNodeTitle()
                        message: root.sendWaitsForNode
                                 ? "Payments go out through your node, and it isn't serving the chain yet ("
                                   + root.localNodeChip().toLowerCase() + "). Send once it is synced, or choose public servers over Tor in the Network sheet."
                                 : "The chain isn't current, so the balance may be behind. Payments still go out through public servers over Tor."
                        actions: [ LogosButton { objectName: "openNodeFromSend"; text: "Open Bitcoin Node"; enabled: root.ready
                                                 onClicked: root.manageNode() } ]
                    }
                    LogosText {
                        objectName: "sendDeviceNote"
                        visible: root.openedDeviceAbsent
                        Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                        color: Theme.palette.warning
                        text: root.openedDeviceAbsent ? root.deviceName(root.openedAccount) + " not connected. "
                                        + root.reasonLine(root.openedAccount) + ". You can view this wallet; sending needs it." : ""
                    }
                    LogosFrame {
                        objectName: "sendRecipientCard"
                        Layout.fillWidth: true
                        contentItem: ColumnLayout {
                        spacing: Theme.spacing.small
                        LogosText { text: "Recipient"; font.weight: Theme.typography.weightBold }
                    RowLayout {
                        Layout.fillWidth: true
                        LogosTextField {
                            id: sendTo
                            objectName: "sendRecipientField"
                            Layout.fillWidth: true
                            enabled: !root.sendLive
                            placeholderText: "A Bitcoin address, or a bitcoin: payment request"
                            onTextChanged: recipientCheckTimer.restart()
                        }
                        // Checked once typing pauses, not on every keystroke.
                        Timer { id: recipientCheckTimer; interval: 300; onTriggered: root.checkRecipient() }
                        LogosBadge {
                            objectName: "recipientBadge"
                            visible: root.recipientChecked && !root.recipientCheck.failed
                            text: root.recipientValid ? root.typeLabel(root.recipientCheck.type) || "address" : "not valid"
                            color: root.recipientValid ? Theme.palette.success : Theme.palette.error
                        }
                    }
                    LogosText { objectName: "recipientNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                textFormat: Text.PlainText; color: Theme.palette.error
                                text: root.recipientChecked ? root.recipientLine(root.recipientCheck) : "" }
                    LogosText { visible: root.recipientValid && root.isNum(root.recipientCheck.amountSat)
                                Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; color: Theme.palette.textSecondary
                                text: "The payment request asks for " + root.btcOf(root.recipientCheck.amountSat) + " BTC." }

                        }
                    }
                    LogosFrame {
                        objectName: "sendAmountCard"
                        Layout.fillWidth: true
                        contentItem: ColumnLayout {
                        spacing: Theme.spacing.small
                        LogosText { text: "Amount"; font.weight: Theme.typography.weightBold }
                    RowLayout {
                        Layout.fillWidth: true
                        LogosTextField {
                            id: sendAmount
                            objectName: "sendAmountField"
                            Layout.fillWidth: true
                            enabled: !root.sendLive
                            // Editable under Send max too: an amount other than the max turns Send max off.
                            onTextChanged: if (root.sendMax && text !== root.maxInField()) { root.sendMax = false; root.amountBeforeMax = "" }
                            placeholderText: root.amountUnit === "sat" ? "0" : "0.0"
                            validator: RegularExpressionValidator {
                                regularExpression: root.amountUnit === "sat" ? /^[0-9]{0,16}$/ : /^[0-9]{0,8}\.?[0-9]{0,8}$/
                            }
                        }
                        LogosComboBox {
                            id: unitBox
                            objectName: "amountUnitBox"
                            // As tall as the amount field beside it.
                            Layout.preferredHeight: sendAmount.height
                            model: ["BTC", "sats"]
                            currentIndex: root.amountUnit === "sat" ? 1 : 0
                            enabled: !root.sendLive
                            onActivated: {
                                var sat = root.amountSat
                                root.amountUnit = currentIndex === 1 ? "sat" : "btc"
                                // The amount keeps its value across units: exact, no rounding.
                                sendAmount.text = sat === "" ? "" : (root.amountUnit === "sat" ? sat : root.btcOf(sat))
                            }
                        }
                    }
                    // Everything spendable, what it comes to, on a line of its own. On, the amount goes into
                    // the field (the fee still comes out of it); off, the amount typed before comes back.
                    LogosSwitch {
                        objectName: "sendMaxSwitch"
                        text: "Send max" + (root.spendableSat !== "" ? ": " + root.amountInUnit(root.spendableSat) : "")
                        checkable: false
                        checked: root.sendMax
                        enabled: !root.sendLive
                        onClicked: root.setSendMax(!root.sendMax)
                    }
                    LogosText {
                        objectName: "overSpendableNote"
                        visible: root.overSpendable
                        Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                        color: Theme.palette.error
                        text: root.overSpendable ? root.overSpendableLine() : ""
                    }
                    LogosText {
                        objectName: "amountNote"
                        visible: text !== ""
                        Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                        color: Theme.palette.textTertiary
                        text: root.sendMax ? "Everything spendable goes, less the fee: coins too small to spend stay behind."
                              : root.amountSat === "" ? (sendAmount.text.trim() === "" ? "" : "Enter an amount above zero, with at most 8 decimals in BTC.")
                              : (root.amountUnit === "sat" ? "= " + root.btcOf(root.amountSat) + " BTC" : "= " + root.satsText(root.amountSat))
                    }
                    LogosText { objectName: "dustNote"; visible: root.belowDust; Layout.fillWidth: true; wrapMode: Text.Wrap
                                textFormat: Text.PlainText; color: Theme.palette.error; text: root.dustLine() }

                        }
                    }
                    LogosFrame {
                        objectName: "sendFeeCard"
                        Layout.fillWidth: true
                        contentItem: ColumnLayout {
                        spacing: Theme.spacing.small
                        LogosText { text: "Fee"; font.weight: Theme.typography.weightBold }
                    LogosText { objectName: "feeUnknownNote"; visible: !root.feesKnown; Layout.fillWidth: true; wrapMode: Text.Wrap
                                color: Theme.palette.textTertiary; text: "Fee estimate not available yet. Give a rate of your own, in sat/vB." }
                    LogosText { objectName: "feeQuietNote"; visible: root.feesQuiet && !root.feesFloor; Layout.fillWidth: true; wrapMode: Text.Wrap
                                textFormat: Text.PlainText; color: Theme.palette.textTertiary; text: root.feesQuiet ? root.feeQuietLine() : "" }
                    LogosText { objectName: "feeFloorNote"; visible: root.feesFloor; Layout.fillWidth: true; wrapMode: Text.Wrap
                                color: Theme.palette.textTertiary; text: "Fees: the lowest rate peers relay (signet has no useful fee estimates)." }
                    ColumnLayout {
                        spacing: Theme.spacing.tiny
                        LogosRadioButton { objectName: "feeFast"; visible: root.feesKnown; checkable: false; checked: root.feeChoice === "fast"
                                           text: "Fast · " + root.feeRates.fast + " sat/vB"; onClicked: root.feeChoice = "fast" }
                        LogosRadioButton { objectName: "feeNormal"; visible: root.feesKnown; checkable: false; checked: root.feeChoice === "normal"
                                           text: "Normal · " + root.feeRates.normal + " sat/vB"; onClicked: root.feeChoice = "normal" }
                        LogosRadioButton { objectName: "feeSlow"; visible: root.feesKnown; checkable: false; checked: root.feeChoice === "slow"
                                           text: "Slow · " + root.feeRates.slow + " sat/vB"; onClicked: root.feeChoice = "slow" }
                        LogosRadioButton { objectName: "feeCustomChoice"; checkable: false; checked: root.feeChoice === "custom" || !root.feesKnown
                                           text: "Custom"; onClicked: root.feeChoice = "custom" }
                        LogosTextField {
                            id: feeCustom
                            objectName: "feeCustomField"
                            visible: root.feeChoice === "custom" || !root.feesKnown
                            // A field's own width, or the line's where that is less.
                            Layout.fillWidth: true
                            Layout.maximumWidth: Math.ceil(implicitWidth)
                            placeholderText: "sat/vB"
                            validator: RegularExpressionValidator { regularExpression: /^[0-9]{0,6}(\.[0-9]{0,2})?$/ }
                        }
                    }
                    // Without an estimate only a rate of one's own can go.
                    Binding { target: root; property: "feeChoice"; value: "custom"; when: root.walletOpen && !root.feesKnown }

                        }
                    }
                    LogosNotice {
                        objectName: "sendErrorNotice"
                        Layout.fillWidth: true
                        severity: LogosNotice.Error
                        shown: message.length > 0
                        message: root.pageSendError
                    }
                    LogosText { visible: root.sendOutcome(root.send) === "unknown"; Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.warning
                                text: "A payment's outcome is unknown. Settle it first: rebroadcast it, speed it up, or forget it." }
                    LogosButton {
                        objectName: "reviewButton"
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.spacing.small
                        text: "Review"
                        variant: LogosButton.Variant.Primary
                        enabled: root.canReview
                        onClicked: root.review()
                    }
                }
            }

            // Receive
            ScrollView {
                id: receiveScroll
                clip: true
                contentWidth: availableWidth
                ColumnLayout {
                    // The content column, capped at columnWidth and centred.
                    readonly property real room: receiveScroll.availableWidth - receiveScroll.effectiveScrollBarWidth
                    width: Math.min(root.columnWidth, room)
                    x: (room - width) / 2
                    spacing: Theme.spacing.small
                    // The address to give: its QR, and the address with its copy button right beside it.
                    LogosFrame {
                        objectName: "receiveCard"
                        Layout.fillWidth: true
                        contentItem: ColumnLayout {
                            id: receiveCardColumn
                            spacing: Theme.spacing.small
                            QrMatrix { objectName: "receiveQr"; Layout.alignment: Qt.AlignHCenter; room: receiveCardColumn.width
                                       qr: root.ready ? root.parseQr(backend.receiveQrJson) : null }
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: Theme.spacing.tiny
                                // As wide as the address itself, the copy button right after it, the pair centred.
                                // Elided in the middle only when the column is narrower than the address.
                                LogosText {
                                    objectName: "receiveAddress"
                                    Layout.maximumWidth: receiveCardColumn.width - receiveAddressCopy.width - Theme.spacing.tiny
                                    textFormat: Text.PlainText
                                    elide: Text.ElideMiddle
                                    font.family: Theme.typography.mono
                                    text: root.receive.address || "—"
                                }
                                LogosCopyButton {
                                    id: receiveAddressCopy
                                    objectName: "receiveAddressCopy"
                                    visible: !!root.receive.address
                                    value: root.receive.address || ""
                                    ToolTip.text: "Copy address"; ToolTip.visible: hovered; ToolTip.delay: 400
                                    onCopied: root.notify("Address copied", "")
                                }
                            }
                            LogosText { visible: root.isNum(root.receive.index); Layout.alignment: Qt.AlignHCenter
                                        color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText
                                        textFormat: Text.PlainText; text: "Receive address #" + root.receive.index }
                            LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; horizontalAlignment: Text.AlignHCenter
                                        color: Theme.palette.textSecondary; font.pixelSize: Theme.typography.secondaryText
                                        text: "Use a new address for each payment: every one pays into this wallet, and using each "
                                              + "once keeps your payments apart on-chain." }
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: Theme.spacing.small
                                LogosButton {
                                    objectName: "newAddressButton"
                                    visible: !root.atGap
                                    text: "New address"
                                    enabled: root.ready && root.walletOpen
                                    onClicked: backend.newAddress()
                                }
                                LogosText { objectName: "receiveUnusedCount"; visible: root.unusedCount >= 0 && root.gapShown > 0
                                            textFormat: Text.PlainText; color: Theme.palette.textSecondary
                                            text: root.unusedCount + " of " + root.gapShown + " unused" }
                            }
                            LogosText { objectName: "receiveAtGapNote"; visible: root.atGap; Layout.fillWidth: true; wrapMode: Text.Wrap
                                        horizontalAlignment: Text.AlignHCenter
                                        textFormat: Text.PlainText; color: Theme.palette.warning
                                        text: "Pay into one of these first, or raise the gap limit in Settings." }
                        }
                    }

                    // A payment request: the address with an amount, as one bitcoin: link.
                    LogosFrame {
                        objectName: "receiveRequestCard"
                        Layout.fillWidth: true
                        contentItem: ColumnLayout {
                            spacing: Theme.spacing.small
                            LogosText { text: "Ask for an amount"; font.weight: Theme.typography.weightBold }
                            RowLayout {
                                Layout.fillWidth: true
                                LogosTextField {
                                    id: receiveAmount
                                    objectName: "receiveAmountField"
                                    Layout.fillWidth: true
                                    placeholderText: "0.0 BTC (optional)"
                                    validator: RegularExpressionValidator { regularExpression: /^[0-9]{0,8}\.?[0-9]{0,8}$/ }
                                    onTextChanged: receiveAmountTimer.restart()
                                }
                                Timer { id: receiveAmountTimer; interval: 400; onTriggered: if (root.ready) backend.setReceiveAmount(receiveAmount.text.trim()) }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                visible: !!root.receive.uri
                                spacing: Theme.spacing.tiny
                                LogosSelectableText {
                                    objectName: "receiveUri"
                                    // Its own width, or the line's less the copy button, wrapping there.
                                    Layout.fillWidth: true
                                    Layout.maximumWidth: Math.ceil(implicitWidth)
                                    wrapMode: TextEdit.WrapAnywhere
                                    font.family: Theme.typography.mono
                                    font.pixelSize: Theme.typography.secondaryText
                                    text: root.receive.uri || ""
                                }
                                LogosCopyButton {
                                    id: receiveUriCopy
                                    objectName: "receiveUriCopy"
                                    value: root.receive.uri || ""
                                    ToolTip.text: "Copy payment request"; ToolTip.visible: hovered; ToolTip.delay: 400
                                    onCopied: root.notify("Payment request copied", "")
                                }
                                Item { Layout.fillWidth: true }
                            }
                        }
                    }

                    // Every receive address, unused first; used ones behind a button.
                    LogosFrame {
                        objectName: "receiveListCard"
                        visible: root.addressesRead
                        Layout.fillWidth: true
                        contentItem: ColumnLayout {
                            spacing: Theme.spacing.small
                            LogosText { objectName: "receiveListTitle"; text: "Your receive addresses"; font.weight: Theme.typography.weightBold }
                            Repeater { model: root.unusedRows; AddressRow {} }
                            LogosButton {
                                objectName: "showUsedButton"
                                visible: root.usedRows.length > 0
                                text: root.showUsed ? "Hide used" : "Show used (" + root.usedRows.length + ")"
                                onClicked: root.showUsed = !root.showUsed
                            }
                            LogosText { objectName: "usedNote"; visible: root.showUsed && root.usedRows.length > 0; Layout.fillWidth: true
                                        wrapMode: Text.Wrap; textFormat: Text.PlainText; color: Theme.palette.textSecondary; font.pixelSize: Theme.typography.secondaryText
                                        text: "Reusing an address that was paid links your payments to each other on-chain." }
                            Repeater { model: root.showUsed ? root.usedRows : []; AddressRow {} }
                        }
                    }
                }
            }

            // Activity: one page of history, newest first, a card per transaction; a card opens into its detail.
            Item {
                ColumnLayout {
                    anchors { top: parent.top; bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
                    width: Math.min(root.columnWidth, parent.width)
                    spacing: Theme.spacing.small
                    // The page, and its buttons at the end: under it where the line is short of room.
                    LogosItemLayout {
                        Layout.fillWidth: true
                        LogosText { textFormat: Text.PlainText; color: Theme.palette.textSecondary
                                    text: root.historyRead && (root.historyPage > 0 || root.historyRows.length >= (root.historyData.pageSize || 50))
                                          ? "Page " + (root.historyPage + 1) : "" }
                        meta: [
                            LogosButton { objectName: "historyNewerButton"; text: "Newer"; visible: root.historyPage > 0
                                          onClicked: backend.showHistoryPage(root.historyPage - 1) },
                            LogosButton { objectName: "historyOlderButton"; text: "Older"
                                          visible: root.historyRows.length > 0 && root.historyRows.length >= (root.historyData.pageSize || 50)
                                          onClicked: backend.showHistoryPage(root.historyPage + 1) },
                            LogosButton { objectName: "historyRefreshButton"; text: "Refresh"; compact: true
                                          enabled: root.ready; onClicked: backend.refreshHistory() }
                        ]
                    }
                    LogosText { objectName: "historyEmpty"; visible: root.historyRead && root.historyRows.length === 0
                                Layout.alignment: Qt.AlignHCenter; Layout.topMargin: Theme.spacing.xxlarge
                                color: Theme.palette.textSecondary
                                text: root.historyPage === 0 ? "No transactions yet" : "No older transactions" }
                    LogosText { visible: !root.historyRead; Layout.alignment: Qt.AlignHCenter; color: Theme.palette.textSecondary; text: "Loading…" }
                    ListView {
                        objectName: "historyList"
                        Layout.fillWidth: true; Layout.fillHeight: true
                        clip: true
                        spacing: Theme.spacing.small
                        model: root.historyRows
                        delegate: LogosFrame {
                            id: txRow
                            objectName: "historyCard_" + modelData.txid
                            width: ListView.view.width
                            readonly property bool open: root.openTx === modelData.txid
                            HoverHandler { cursorShape: Qt.PointingHandCursor }
                            TapHandler { onTapped: root.openTx = (txRow.open ? "" : modelData.txid) }
                            contentItem: ColumnLayout {
                            spacing: Theme.spacing.tiny
                            // Line 1: what it did (with its amount) and its state, as a tag.
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spacing.small
                                LogosText { objectName: "historyIntent_" + modelData.txid; textFormat: Text.PlainText
                                            Layout.fillWidth: true; elide: Text.ElideRight
                                            font.weight: Theme.typography.weightMedium
                                            color: modelData.intent === "receive" ? Theme.palette.success : Theme.palette.text
                                            text: root.intentLine(modelData) }
                                LogosText { objectName: "historyState_" + modelData.txid; textFormat: Text.PlainText
                                            font.weight: Theme.typography.weightBold; font.pixelSize: Theme.typography.secondaryText
                                            color: root.rowStateColor(modelData); text: root.rowState(modelData) }
                            }
                            // Line 2: when and its id; what else to know and its actions at the right, or
                            // under them where the line is short of room.
                            LogosItemLayout {
                                id: txLine
                                Layout.fillWidth: true
                                spacing: Theme.spacing.small
                                minimumContentWidth: txWhen.implicitWidth + txLine.spacing + txId.implicitWidth
                                RowLayout {
                                    spacing: txLine.spacing
                                    LogosText { id: txWhen; textFormat: Text.PlainText; color: Theme.palette.textSecondary; font.pixelSize: Theme.typography.secondaryText
                                                text: root.whenOf(modelData.time) }
                                    LogosText { id: txId; textFormat: Text.PlainText; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText
                                                Layout.fillWidth: true; Layout.maximumWidth: Math.ceil(implicitWidth); elide: Text.ElideRight
                                                font.family: Theme.typography.mono; text: root.shortId(modelData.txid) }
                                    Item { Layout.fillWidth: true }
                                }
                                meta: [
                                LogosText { objectName: "historyBeyondGap_" + modelData.txid; visible: modelData.beyondGap === true
                                            textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; font.weight: Theme.typography.weightBold
                                            color: Theme.palette.textTertiary; text: "Beyond the gap limit" },
                                // A reorg moved it: confirmed again, in another block at this height.
                                LogosText { objectName: "historyReanchored_" + modelData.txid; visible: root.reanchored(modelData.txid)
                                            textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.warning
                                            wrapMode: Text.Wrap; text: "re-anchored at height " + root.group(modelData.height) },
                                LogosButton { objectName: "speedUp_" + modelData.txid; visible: root.canSpeedUp(modelData); compact: true
                                              text: "Speed up"; enabled: root.ready && !root.sendLive
                                              onClicked: speedUpSheet.ask(modelData) },
                                LogosButton { objectName: "details_" + modelData.txid; compact: true; text: txRow.open ? "Hide" : "Details"
                                              onClicked: root.openTx = (txRow.open ? "" : modelData.txid) }
                                ]
                            }
                            Rectangle { visible: txRow.open; Layout.fillWidth: true; Layout.topMargin: Theme.spacing.tiny
                                        implicitHeight: Theme.size.borderWidth; color: Theme.palette.borderTertiaryMuted }
                            GridLayout {
                                objectName: "historyDetail_" + modelData.txid
                                visible: txRow.open
                                columns: 2; columnSpacing: Theme.spacing.medium; rowSpacing: Theme.spacing.tiny
                                Layout.fillWidth: true
                                LogosText { text: "Status"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                                LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                            text: root.isNum(modelData.height) ? root.rowState(modelData) + " · block " + root.group(modelData.height)
                                                                                : root.rowState(modelData) }
                                LogosText { visible: modelData.intent !== "combine"; text: "Amount"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                                LogosText { visible: modelData.intent !== "combine"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                            text: root.btcOf(modelData.amountSat) + " BTC (" + root.satsText(modelData.amountSat) + ")" }
                                LogosText { text: "Fee"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                                LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                            text: root.isNum(modelData.feeSat) ? root.satsText(modelData.feeSat) : "—" }
                                LogosText { visible: (modelData.counterparties || []).length > 0; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText
                                            text: modelData.intent === "self" ? "To your addresses" : "Paid to" }
                                LogosText { objectName: "historyPaid_" + modelData.txid
                                            visible: (modelData.counterparties || []).length > 0; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                            wrapMode: Text.WrapAnywhere; Layout.fillWidth: true
                                            text: (modelData.counterparties || []).join("\n") }
                                LogosText { visible: !!modelData.replaces; text: "Replaces"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                                LogosText { visible: !!modelData.replaces; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                            wrapMode: Text.WrapAnywhere; Layout.fillWidth: true; text: modelData.replaces || "" }
                                LogosText { visible: !!modelData.replacedBy; text: "Replaced by"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                                LogosText { visible: !!modelData.replacedBy; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                            wrapMode: Text.WrapAnywhere; Layout.fillWidth: true; text: modelData.replacedBy || "" }
                                LogosText { visible: !!modelData.blockHash; text: "Block"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                                LogosText { objectName: "historyBlock_" + modelData.txid; visible: !!modelData.blockHash
                                            textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true
                                            text: root.blockLine(modelData) }
                                LogosText { visible: !!modelData.confirmedVia; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText
                                            text: modelData.state === "unchecked" ? "Spent by" : "Confirmed through" }
                                LogosText { objectName: "historyVia_" + modelData.txid; visible: !!modelData.confirmedVia
                                            textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; wrapMode: Text.WrapAnywhere; Layout.fillWidth: true
                                            text: !modelData.confirmedVia ? ""
                                                  : modelData.state === "unchecked" ? modelData.confirmedVia + ", confirmed; this one's own block is not checked"
                                                  : modelData.confirmedVia + ", a later transaction that spends it" }
                                LogosText { visible: !!modelData.reportedBy; text: "Reported by"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                                LogosText { visible: !!modelData.reportedBy; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere
                                            textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                            text: modelData.reportedBy || "" }
                                LogosText { text: "Transaction ID"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spacing.tiny
                                    LogosText { objectName: "historyTxid_" + modelData.txid; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                                                font.family: Theme.typography.mono; Layout.fillWidth: true; Layout.maximumWidth: Math.ceil(implicitWidth)
                                                elide: Text.ElideMiddle; text: modelData.txid }
                                    LogosCopyButton { objectName: "historyTxidCopy_" + modelData.txid; value: modelData.txid
                                                      ToolTip.text: "Copy transaction ID"; ToolTip.visible: hovered; ToolTip.delay: 400
                                                      onCopied: root.notify("Transaction ID copied", "") }
                                    Item { Layout.fillWidth: true }
                                }
                            }
                            }
                        }
                    }
                }
            }

            // Settings
            ScrollView {
                id: settingsScroll
                clip: true
                contentWidth: availableWidth
                ColumnLayout {
                    // The content column, capped at columnWidth and centred.
                    readonly property real room: settingsScroll.availableWidth - settingsScroll.effectiveScrollBarWidth
                    width: Math.min(root.columnWidth, room)
                    x: (room - width) / 2
                    spacing: Theme.spacing.small

                    LogosFrame {
                      objectName: "settingsWalletCard"
                      Layout.fillWidth: true
                      contentItem: ColumnLayout {
                      spacing: Theme.spacing.small
                    LogosText { text: "Wallet"; font.weight: Theme.typography.weightBold }
                    GridLayout {
                        columns: 2; columnSpacing: Theme.spacing.medium; rowSpacing: Theme.spacing.tiny
                        Layout.fillWidth: true
                        LogosText { text: "Name"; color: Theme.palette.textSecondary }
                        LogosText { objectName: "walletName"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: root.openedName }
                        LogosText { text: "Addresses"; color: Theme.palette.textSecondary }
                        LogosText { objectName: "walletFamily"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: root.familyLabel(root.status.family) }
                        LogosText { text: "Network"; color: Theme.palette.textSecondary }
                        LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: (root.status.network || "—") + " · switch it with the network chip" }
                        LogosText { text: "Wallet id"; color: Theme.palette.textSecondary }
                        LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: root.shortId(root.status.group) || "—" }
                        LogosText { text: "Scans from"; color: Theme.palette.textSecondary }
                        LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                    text: root.isNum(root.status.birthday) ? "block " + root.group(root.status.birthday) : "—" }
                        LogosText { text: "Chain starts at"; color: Theme.palette.textSecondary }
                        LogosText { objectName: "walletChainBase"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                    text: root.chainBase !== null ? "block " + root.group(root.chainBase) : "—" }
                        LogosText { text: "Address gap limit"; color: Theme.palette.textSecondary }
                        LogosText { objectName: "walletGapLimit"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; text: root.gapLimit + " addresses" }
                    }
                    ColumnLayout {
                        objectName: "gapLimitPane"
                        Layout.fillWidth: true
                        spacing: Theme.spacing.tiny
                        LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                    text: "A restore stops looking after this many unused addresses in a row, so coins past it are "
                                          + "invisible to wallets that use the same limit." }
                        RowLayout {
                            Layout.fillWidth: true
                            // A field's own width, or the line's less the button where that is less.
                            LogosTextField { id: gapLimitField; objectName: "gapLimitField"; Layout.fillWidth: true; Layout.maximumWidth: Math.ceil(implicitWidth)
                                             placeholderText: "20 to 1,000" }
                            // Raising asks first: the rescan downloads more.
                            LogosButton { objectName: "gapLimitButton"; text: "Change"
                                          enabled: root.ready && !root.busy && root.gapLimitOk(gapLimitField.text)
                                                   && Number(gapLimitField.text.trim()) !== root.gapLimit
                                          onClicked: {
                                              var n = Number(gapLimitField.text.trim())
                                              if (n > root.gapLimit) gapLimitSheet.ask(n)
                                              else root.setGapLimit(n)
                                          } }
                            Item { Layout.fillWidth: true }
                        }
                        LogosText { objectName: "gapLimitNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                    textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.warning
                                    text: gapLimitField.text.trim() !== "" && !root.gapLimitOk(gapLimitField.text)
                                          ? "A whole number from 20 to 1,000." : root.gapLimitError(root.gapLimitJob) }
                    }
                      }
                    }
                    LogosNotice {
                        objectName: "needsBirthdayNotice"
                        Layout.fillWidth: true
                        shown: root.needsBirthday
                        message: "Nothing said when this account was first used, so it scans from the block where its "
                                 + "kind of address began. Nothing is missed, but the first sync takes longer."
                        actions: [ LogosButton { objectName: "setBirthdaySettingsButton"; text: "Set the account's birthday"
                                                 enabled: root.ready && !root.busy; onClicked: birthdaySheet.open() } ]
                    }
                    LogosFrame {
                      objectName: "settingsAccountCard"
                      Layout.fillWidth: true
                      contentItem: ColumnLayout {
                      spacing: Theme.spacing.small
                      LogosText { text: "Birthday and descriptors"; font.weight: Theme.typography.weightBold }
                      LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                                  text: "The birthday is where its scan for payments starts. The descriptors let another wallet watch this one." }
                    Flow {
                        Layout.fillWidth: true
                        spacing: Theme.spacing.small
                        LogosButton { objectName: "changeBirthdayButton"; text: "Change the birthday…"; visible: !root.needsBirthday
                                      enabled: root.ready && !root.busy && !root.rescanning; onClicked: birthdaySheet.open() }
                        LogosButton { objectName: "showDescriptorsButton"; text: "Show descriptors…"; enabled: root.ready
                                      onClicked: descriptorsSheet.open() }
                    }
                    LogosText { objectName: "descriptorsNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                                textFormat: Text.PlainText; color: Theme.palette.error; text: root.descriptorsNote }
                      }
                    }
                    LogosFrame {
                        objectName: "descriptorPanel"
                        visible: root.shownDescriptors !== null
                        Layout.fillWidth: true
                        contentItem: ColumnLayout {
                            spacing: Theme.spacing.small
                            LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.warning
                                        text: "Anyone with these descriptors sees every address and payment of this wallet, past and future. They cannot spend." }
                            LogosText { text: "Receive"; color: Theme.palette.textSecondary; font.pixelSize: Theme.typography.secondaryText }
                            LogosSelectableText { objectName: "descriptorExternal"; Layout.fillWidth: true
                                                  wrapMode: TextEdit.WrapAnywhere; text: root.shownDescriptors ? (root.shownDescriptors.external || "") : "" }
                            LogosText { text: "Change"; color: Theme.palette.textSecondary; font.pixelSize: Theme.typography.secondaryText }
                            LogosSelectableText { Layout.fillWidth: true; wrapMode: TextEdit.WrapAnywhere
                                                  text: root.shownDescriptors ? (root.shownDescriptors.internal || "") : "" }
                            RowLayout {
                                LogosButton { objectName: "hideDescriptorsButton"; text: "Hide"; onClicked: root.shownDescriptors = null }
                            }
                        }
                    }

                    LogosFrame {
                      objectName: "settingsNodeCard"
                      Layout.fillWidth: true
                      contentItem: ColumnLayout {
                      spacing: Theme.spacing.small
                      LogosText { text: "Network and node"; font.weight: Theme.typography.weightBold }
                      Loader {
                        Layout.fillWidth: true
                        active: root.walletOpen
                        sourceComponent: networkPane
                      }
                      }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }

    // ── one balance row on Home: what it is, how much, and what it means ──
    component BalanceRow: LogosFrame {
        id: row
        property string title: ""
        property string amount: ""
        property string note: ""
        property string info: ""
        property alias extra: extraHolder.data
        Layout.fillWidth: true
        contentItem: ColumnLayout {
            spacing: Theme.spacing.tiny
            // What it is, and the amount at the end of its line, or under it where the title would
            // otherwise wrap.
            LogosItemLayout {
                Layout.fillWidth: true
                minimumContentWidth: rowTitleLine.implicitWidth
                RowLayout {
                    id: rowTitleLine
                    LogosText { Layout.fillWidth: true; Layout.maximumWidth: Math.ceil(implicitWidth); wrapMode: Text.Wrap
                                text: row.title; font.weight: Theme.typography.weightMedium }
                    LogosInfoButton { objectName: row.objectName + "Info"; visible: row.info !== ""; title: row.title; text: row.info }
                    Item { Layout.fillWidth: true }
                }
                meta: [ LogosText { objectName: row.objectName + "Amount"; textFormat: Text.PlainText; wrapMode: Text.Wrap; text: row.amount } ]
            }
            LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                        color: Theme.palette.textSecondary; text: row.note }
            ColumnLayout { id: extraHolder; Layout.fillWidth: true; spacing: Theme.spacing.tiny }
        }
    }

    // A receive address on Receive; used ones dimmed. The label editor opens in place.
    component AddressRow: ColumnLayout {
        id: addrRow
        Layout.topMargin: Theme.spacing.tiny
        required property var modelData
        readonly property int idx: modelData.index
        readonly property bool shown: modelData.used !== true && idx === root.receive.index
        readonly property bool editing: root.labelIndex === idx
        objectName: "receiveRow_" + idx
        Layout.fillWidth: true
        spacing: Theme.spacing.tiny
        opacity: modelData.used === true ? 0.6 : 1
        onEditingChanged: if (editing) { labelField.text = root.labelDraft; labelField.textInput.forceActiveFocus() }
        // Line 1: its number and label, its state at the right. Line 2: the address, its copy button
        // beside it, then the row's actions.
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spacing.small
            LogosText { objectName: "receiveRowIndex_" + addrRow.idx; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                        color: Theme.palette.textTertiary; text: "#" + addrRow.idx }
            LogosText { objectName: "receiveRowLabel_" + addrRow.idx; textFormat: Text.PlainText; Layout.fillWidth: true
                        elide: Text.ElideRight; color: addrRow.modelData.label ? Theme.palette.text : Theme.palette.textTertiary
                        text: addrRow.modelData.label || "No label" }
            LogosText { objectName: "receiveRowState_" + addrRow.idx; textFormat: Text.PlainText
                        font.pixelSize: Theme.typography.secondaryText; font.weight: Theme.typography.weightBold
                        color: addrRow.shown ? Theme.palette.success : Theme.palette.textSecondary; text: root.addressState(addrRow.modelData) }
        }
        LogosItemLayout {
            Layout.fillWidth: true
            spacing: Theme.spacing.small
            RowLayout {
                spacing: Theme.spacing.tiny
                LogosText { objectName: "receiveRowAddress_" + addrRow.idx; textFormat: Text.PlainText; font.pixelSize: Theme.typography.secondaryText
                            font.family: Theme.typography.mono
                            Layout.fillWidth: true; Layout.maximumWidth: Math.min(300, Math.ceil(implicitWidth)); elide: Text.ElideMiddle; text: addrRow.modelData.address || "" }
                LogosCopyButton { objectName: "receiveRowCopy_" + addrRow.idx; value: addrRow.modelData.address || ""
                                  ToolTip.text: "Copy address"; ToolTip.visible: hovered; ToolTip.delay: 400
                                  onCopied: root.notify("Address copied", "") }
                Item { Layout.fillWidth: true }
            }
            meta: [
                LogosButton { objectName: "receiveRowShow_" + addrRow.idx; visible: addrRow.modelData.used !== true && !addrRow.shown
                              compact: true; text: "Show"; enabled: root.ready && root.walletOpen; onClicked: backend.showAddress(addrRow.idx) },
                LogosButton { objectName: "receiveRowLabelButton_" + addrRow.idx; visible: !addrRow.editing; compact: true; text: "Label"
                              enabled: root.ready && root.walletOpen; onClicked: root.editLabel(addrRow.modelData) }
            ]
        }
        // The field, then its buttons: under it where the line is short of room.
        LogosItemLayout {
            objectName: "labelEditor_" + addrRow.idx
            visible: addrRow.editing
            Layout.fillWidth: true
            spacing: Theme.spacing.small
            LogosTextField {
                id: labelField
                objectName: "labelField_" + addrRow.idx
                Layout.fillWidth: true
                placeholderText: "Who or what it is for"
                onTextChanged: if (addrRow.editing) root.labelDraft = text
                // A list read again rebuilds the rows: the draft carries over.
                Component.onCompleted: { textInput.maximumLength = 64; if (addrRow.editing) text = root.labelDraft }
            }
            meta: [
            LogosButton { objectName: "saveLabelButton_" + addrRow.idx; compact: true; text: "Save"; variant: LogosButton.Variant.Primary
                          onClicked: root.saveLabel(addrRow.idx, root.labelDraft) },
            LogosButton { objectName: "clearLabelButton_" + addrRow.idx; compact: true; text: "Clear"; onClicked: root.saveLabel(addrRow.idx, "") },
            LogosButton { objectName: "cancelLabelButton_" + addrRow.idx; compact: true; text: "Cancel"; onClicked: root.labelIndex = -1 }
            ]
        }
        LogosText { objectName: "labelNote_" + addrRow.idx; visible: addrRow.editing && root.labelNote !== ""; Layout.fillWidth: true
                    wrapMode: Text.Wrap; textFormat: Text.PlainText; color: Theme.palette.error; text: root.labelNote }
    }

    // ── QR codes: rectangles from a qrcodegen matrix (the sandbox refuses data: URIs and Canvas) ──
    function parseQr(s) { try { return s ? JSON.parse(s) : null } catch (e) { return null } }
    // A contrast target, not a themed surface: the two literal colours stay literal.
    component QrMatrix: Rectangle {
        id: qrBox
        property var qr: null
        // At most its full size, and no wider than the room it is given.
        property real room: side
        readonly property int side: 264
        readonly property int quiet: 4
        readonly property int cell: qr ? Math.max(1, Math.floor(Math.min(side, room) / (qr.size + quiet * 2))) : 0
        function runs(q) {
            const out = []
            for (let y = 0; y < q.size; y++) {
                let x = 0
                while (x < q.size) {
                    if (q.bits.charAt(y * q.size + x) !== "1") { x++; continue }
                    const start = x
                    while (x < q.size && q.bits.charAt(y * q.size + x) === "1") x++
                    out.push([start, y, x - start])
                }
            }
            return out
        }
        visible: !!qr
        color: "#ffffff"
        Layout.preferredWidth: qr ? cell * (qr.size + quiet * 2) : 0
        Layout.preferredHeight: Layout.preferredWidth
        Repeater {
            model: qrBox.qr ? qrBox.runs(qrBox.qr) : []
            Rectangle {
                required property var modelData
                x: (modelData[0] + qrBox.quiet) * qrBox.cell
                y: (modelData[1] + qrBox.quiet) * qrBox.cell
                width: modelData[2] * qrBox.cell
                height: qrBox.cell
                color: "#000000"
            }
        }
    }

    property string family: "bitcoin"
    // Bech32's human-readable part on the network shown.
    readonly property string hrp: displayedNetwork === "mainnet" ? "bc" : (displayedNetwork === "regtest" ? "bcrt" : "tb")
    function openWallet(params) {
        root.pageAction()
        backend.openWallet(JSON.stringify(params))
    }

    LogosToast {
        id: toast
        objectName: "toast"
        z: 10
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.spacing.large
        width: Math.min(parent.width - 2 * Theme.pageMargin(parent.width), root.columnWidth)
        severity: LogosNotice.Success
    }

    // ── sheets: outside the layout, so a closed one reserves no space. Titles stay literal. ──

    // The review: first what the form says, then, once requested, what the wallet built while the
    // signer app shows its own description. Only an explicit choice closes it.
    LogosDialog {
        id: reviewSheet
        objectName: "reviewSheet"
        title: root.reviewDraft ? "Review send" : (root.send.kind === "fee_bump" ? "Speed up" : "Send")
        preferredWidth: 680
        closePolicy: Popup.NoAutoClose
        // Its own refusal, taken as its call answered (onSendErrorChanged); never the live sendError.
        property string error: ""
        onOpened: { error = ""; root.sendNote = ""; if (root.sheetActing === "review") root.sheetActing = "" }
        onClosed: { error = ""; root.sendNote = ""; if (root.sheetActing === "review") root.sheetActing = "" }
        body: ColumnLayout {
            id: reviewCol
            // Clear of the scroll bar, which the dialog draws over its body.
            Layout.rightMargin: reviewSheet.scrollViewItem.effectiveScrollBarWidth
            spacing: Theme.spacing.small

            // ---- before the request ----
            ColumnLayout {
                objectName: "reviewDraftPane"
                visible: root.reviewDraft && !!root.draft
                Layout.fillWidth: true
                spacing: Theme.spacing.small
                GridLayout {
                    columns: 2; columnSpacing: Theme.spacing.medium; rowSpacing: Theme.spacing.tiny
                    Layout.fillWidth: true
                    LogosText { text: "To"; color: Theme.palette.textTertiary }
                    LogosText { objectName: "draftAddress"; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere; textFormat: Text.PlainText
                                text: root.draft ? root.draft.address + (root.draft.type ? " (" + root.typeLabel(root.draft.type) + ")" : "") : "" }
                    LogosText { text: "Amount"; color: Theme.palette.textTertiary }
                    LogosText { objectName: "draftAmount"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; font.weight: Theme.typography.weightBold
                                text: !root.draft ? "" : root.draft.sendMax ? "Everything spendable, less the fee"
                                      : root.btcOf(root.draft.amountSat) + " BTC (" + root.satsText(root.draft.amountSat) + ")" }
                    LogosText { text: "Fee"; color: Theme.palette.textTertiary }
                    LogosText { objectName: "draftFee"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                text: !root.draft ? "" : root.draft.rate + " sat/vB, about "
                                      + root.satsText(Math.ceil(root.draft.rate * root.estimateVsize(root.status.family, root.draft.type, root.draft.sendMax)))
                                      + " for a payment from one coin" }
                    LogosText { text: "Change"; color: Theme.palette.textTertiary }
                    LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                text: root.draft && root.draft.sendMax ? "none" : "what the spent coins hold beyond this returns to this wallet" }
                }
                LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                            text: "Approve in Signer builds the transaction from confirmed coins, shows its exact fee, change and any "
                                  + "warning here, and asks the signer app. You approve or reject it there, on its own description; "
                                  + "it must be acknowledged within 60 s." }
            }

            // ---- once requested ----
            LogosStageLane {
                objectName: "sendStageLane"
                visible: !root.reviewDraft && root.sendOpen
                Layout.fillWidth: true
                currentIndex: root.sendStage(root.send)
                busy: root.sendLive
                failed: ["failed", "cancelled", "unknown"].indexOf(root.sendState) >= 0
                stages: [
                    LogosStage { label: "Build"; busyLabel: "Building…" },
                    LogosStage { label: "Approve in Signer"; busyLabel: "Waiting for the signer…" },
                    LogosStage { label: "Broadcast"; busyLabel: "Broadcasting…" },
                    LogosStage { label: "Sent" }
                ]
            }
            LogosText {
                objectName: "sendHeadline"
                visible: !root.reviewDraft && root.sendOpen
                Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                font.pixelSize: Theme.typography.subtitleText
                color: ["failed", "cancelled"].indexOf(root.sendState) >= 0 ? Theme.palette.error
                       : root.sendOutcome(root.send) === "unknown" ? Theme.palette.warning : Theme.palette.text
                text: root.sendHeadline(root.send)
            }
            LogosText { objectName: "sendDetail"; visible: !root.reviewDraft && text !== ""
                        && !(root.forgetNote !== "" && root.sendOutcome(root.send) === "forgotten"); Layout.fillWidth: true
                        wrapMode: Text.Wrap; textFormat: Text.PlainText; color: Theme.palette.textSecondary
                        text: root.sendOpen ? root.sendDetail(root.send) : "" }
            LogosText { visible: !root.reviewDraft && root.sendOpen && !root.ownSend; Layout.fillWidth: true; wrapMode: Text.Wrap
                        textFormat: Text.PlainText; color: Theme.palette.warning
                        text: "Requested by " + (root.send.requester || "") + ". Approve or reject it in the signer app." }
            LogosText { objectName: "signerNote"; visible: !root.reviewDraft && text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                        textFormat: Text.PlainText; color: Theme.palette.warning
                        text: root.sendState === "awaiting_approval" ? root.signerNote : "" }
            LogosText { objectName: "deviceSignNote"; visible: !root.reviewDraft && text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                        textFormat: Text.PlainText; color: Theme.palette.warning
                        text: root.sendLive && root.openedDeviceAbsent ? root.signHint(root.openedAccount) + " this payment."
                              + (root.taprootNote(root.openedAccount) ? " " + root.taprootNote(root.openedAccount) + "." : "") : "" }

            ColumnLayout {
                objectName: "summaryPane"
                visible: !root.reviewDraft && !!root.summary
                Layout.fillWidth: true
                spacing: Theme.spacing.small
                Repeater {
                    model: root.summary ? (root.summary.recipients || []) : []
                    RowLayout {
                        Layout.fillWidth: true
                        LogosText { Layout.fillWidth: true; wrapMode: Text.WrapAnywhere; textFormat: Text.PlainText
                                    font.pixelSize: Theme.typography.secondaryText; text: modelData.address || "" }
                        LogosText { objectName: "summaryRecipientAmount"; Layout.alignment: Qt.AlignTop; textFormat: Text.PlainText; font.weight: Theme.typography.weightBold
                                    text: root.btcOf(modelData.amountSat) + " BTC" }
                    }
                }
                GridLayout {
                    columns: 2; columnSpacing: Theme.spacing.medium; rowSpacing: Theme.spacing.tiny
                    Layout.fillWidth: true
                    LogosText { text: "Fee"; color: Theme.palette.textTertiary }
                    LogosText { objectName: "summaryFee"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                text: root.summary ? root.satsText(root.summary.feeSat)
                                                     + (root.isNum(root.summary.feeRate) ? " · " + root.summary.feeRate + " sat/vB" : "")
                                                     + (root.isNum(root.summary.vsize) ? " · " + root.summary.vsize + " vB" : "") : "" }
                    LogosText { text: "Change"; color: Theme.palette.textTertiary }
                    LogosText { objectName: "summaryChange"; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere; textFormat: Text.PlainText
                                text: !root.summary ? "" : (root.summary.change || []).length === 0 ? "none"
                                      : (root.summary.change || []).map(function (c) { return root.btcOf(c.amountSat) + " BTC to " + c.address }).join("\n") }
                    LogosText { text: "Spends"; color: Theme.palette.textTertiary }
                    LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                text: root.summary ? (root.summary.inputs || 0) + ((root.summary.inputs || 0) === 1 ? " coin, " : " coins, ")
                                                     + root.btcOf(root.summary.inputSat) + " BTC" : "" }
                    LogosText { text: "Leaves the wallet"; color: Theme.palette.textTertiary }
                    LogosText { objectName: "summaryTotal"; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                                text: root.summary ? root.btcOf(root.summary.totalSat) + " BTC, fee included" : "" }
                    LogosText { visible: !!root.summary && !!root.summary.replaces; text: "Replaces"; color: Theme.palette.textTertiary }
                    LogosText { visible: !!root.summary && !!root.summary.replaces; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere
                                textFormat: Text.PlainText; text: root.summary ? (root.summary.replaces || "") : "" }
                }
                // Too-small change, with its way out; the other warnings say what they say.
                Repeater {
                    model: root.warningsOf("change_too_small", true)
                    LogosNotice {
                        objectName: "changeTooSmallNotice"
                        Layout.fillWidth: true
                        severity: LogosNotice.Warning
                        title: "The change is too small to spend"
                        message: root.warningText(modelData)
                        actions: [
                            LogosButton {
                                objectName: "addChangeToFeeButton"
                                visible: root.canAddChangeToFee
                                text: "Add it to the fee (+" + root.satsText(modelData.amountSat) + ")"
                                enabled: root.ready && root.rebuildAfterCancel === null
                                onClicked: root.addChangeToFee()
                            }
                        ]
                    }
                }
                LogosText { objectName: "reviewBeyondGap"; visible: text !== ""
                            Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                            font.pixelSize: Theme.typography.secondaryText; color: Theme.palette.textSecondary
                            text: root.beyondGapInputsLine(root.beyondGapInputs(root.summary)) }
                Repeater {
                    model: root.warningsOf("change_too_small", false)
                    LogosNotice {
                        objectName: modelData.kind === "change_to_fee" ? "changeToFeeNotice" : "summaryWarning"
                        Layout.fillWidth: true
                        severity: modelData.kind === "change_to_fee" ? LogosNotice.Info : LogosNotice.Warning
                        title: modelData.kind === "change_to_fee" ? "The change went to the fee" : "Warning"
                        message: root.warningText(modelData)
                    }
                }
            }
            ColumnLayout {
                visible: !root.reviewDraft && !!root.send.txid && (root.sendState === "sent" || root.sendState === "unknown" || root.sendState === "committing")
                Layout.fillWidth: true
                spacing: Theme.spacing.tiny
                LogosText { text: "Transaction ID"; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText }
                LogosCopyableText { objectName: "sendTxid"; Layout.fillWidth: true; text: root.send.txid || ""; copyText: root.send.txid || ""
                                    onCopied: root.notify("Transaction ID copied", "") }
                // An unknown send's `via` is the last source tried, which may or may not have taken it.
                LogosText { objectName: "sendVia"; visible: !!root.send.via; Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText; color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText
                            text: root.sendState === "unknown" ? "Last tried: " + root.viaName(root.send.via) + ", which may or may not have taken it"
                                  : "Broadcast through " + root.viaName(root.send.via) + (root.send.broadcast === "seen" ? ", and seen by the network" : "") }
            }
            LogosText { objectName: "forgetNote"; visible: text !== "" && root.sendOutcome(root.send) === "forgotten"
                        Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                        color: Theme.palette.textSecondary; text: root.forgetNote }
            LogosText { objectName: "sendNote"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                        textFormat: Text.PlainText; color: Theme.palette.error; text: root.sendNote }
            LogosNotice {
                objectName: "reviewError"
                Layout.fillWidth: true
                severity: LogosNotice.Error
                shown: message.length > 0
                message: reviewSheet.error
            }
        }
        leftActions: [
            LogosButton { objectName: "backButton"; text: "Back"; visible: root.reviewDraft
                          onClicked: { root.reviewDraft = false; reviewSheet.close() } },
            LogosButton { objectName: "cancelSendButton"; text: "Cancel send"
                          visible: !root.reviewDraft && (root.sendState === "preparing" || root.sendState === "awaiting_approval") && !root.send.cancelling
                          onClicked: { root.reviewActs(); backend.cancelSend() } },
            LogosButton { objectName: "hideReviewButton"; text: "Hide"; visible: !root.reviewDraft && (root.sendLive || root.sendOutcome(root.send) === "unknown")
                          onClicked: reviewSheet.close() }
        ]
        rightActions: [
            LogosButton { objectName: "approveInSignerButton"; text: "Approve in Signer"; variant: LogosButton.Variant.Primary
                          visible: root.reviewDraft; enabled: root.ready && root.walletOpen && !root.sendLive
                          onClicked: root.approveInSigner() },
            LogosButton { objectName: "askSignerButton"; text: root.ownSend ? "Open the signer again" : "Open the signer app"
                          visible: !root.reviewDraft && root.sendState === "awaiting_approval" && !root.send.cancelling
                          onClicked: root.askSigner() },
            LogosButton { objectName: "askAgainButton"; variant: LogosButton.Variant.Primary
                          text: root.sendOutcome(root.send) === "expired" ? "Ask again" : "Try again"
                          visible: !root.reviewDraft && root.canRetry(root.send) && root.ownSend && !!root.lastRequest
                          onClicked: root.askAgain() },
            LogosButton { objectName: "forgetPaymentButton"; text: "Forget this payment…"
                          visible: !root.reviewDraft && root.offers(root.send, "abandon_send") && !!root.send.txid
                          onClicked: { root.forgetTxid = root.send.txid; forgetSheet.open() } },
            LogosButton { objectName: "speedUpUnknownButton"; text: "Speed up…"
                          visible: !root.reviewDraft && root.offers(root.send, "request_fee_bump") && !!root.send.txid
                          onClicked: speedUpSheet.ask({ txid: root.send.txid, feeSat: root.summary ? root.summary.feeSat : "" }) },
            LogosButton { objectName: "rebroadcastButton"; text: "Rebroadcast"; variant: LogosButton.Variant.Primary
                          visible: !root.reviewDraft && root.offers(root.send, "rebroadcast")
                          onClicked: { root.reviewActs(); backend.rebroadcast(); root.notify("Broadcast again", "It shows as sent once a source has seen it.") } },
            LogosButton { objectName: "doneSendButton"; text: "Done"; visible: !root.reviewDraft && root.sendSettled
                          onClicked: root.finishSend() }
        ]
    }

    // Speed up: replace an unconfirmed send with a higher fee (RBF), approved like any send.
    LogosDialog {
        id: speedUpSheet
        objectName: "speedUpSheet"
        title: "Speed up"
        property var row: null
        // Waiting for the request's answer: a new send closes the sheet, a refusal shows here.
        property bool awaiting: false
        property string error: ""
        // The rate it suggested: a hint only once the person has changed it.
        property string suggested: ""
        function ask(r) {
            speedUpSheet.row = r
            speedUpSheet.suggested = String(root.speedUpRate(r))
            speedUpRate.text = speedUpSheet.suggested
            speedUpSheet.open()
        }
        onOpened: { awaiting = false; error = "" }
        onClosed: { awaiting = false; error = ""; if (root.sheetActing === "speedUp") root.sheetActing = "" }
        preferredWidth: root.columnWidth
        body: ColumnLayout {
            Layout.rightMargin: speedUpSheet.scrollViewItem.effectiveScrollBarWidth
            spacing: Theme.spacing.small
            LogosText { Layout.fillWidth: true; wrapMode: Text.Wrap; textFormat: Text.PlainText
                        text: speedUpSheet.row ? "Replaces " + root.shortId(speedUpSheet.row.txid)
                                                 + (root.isNum(speedUpSheet.row.feeSat) ? ", whose fee is " + root.satsText(speedUpSheet.row.feeSat) : "")
                                                 + ", with the same payment at a higher fee rate. Whichever confirms first counts; the other never can." : "" }
            // The rate beside its label; today's fast rate beside it, or under it where the line is short.
            LogosItemLayout {
                id: speedUpRateLine
                Layout.fillWidth: true
                minimumContentWidth: speedUpRateLabel.implicitWidth + speedUpRateLine.spacing + root.itemLayoutTokens.minimumContentWidth
                RowLayout {
                    spacing: speedUpRateLine.spacing
                    LogosText { id: speedUpRateLabel; text: "New fee rate"; color: Theme.palette.textSecondary }
                    LogosTextField { id: speedUpRate; objectName: "speedUpRateField"; Layout.fillWidth: true; Layout.maximumWidth: Math.ceil(implicitWidth)
                                     placeholderText: "sat/vB"
                                     validator: RegularExpressionValidator { regularExpression: /^[0-9]{0,6}(\.[0-9]{0,2})?$/ } }
                    Item { Layout.fillWidth: true }
                }
                meta: [ LogosText { visible: root.feesKnown; color: Theme.palette.textTertiary; textFormat: Text.PlainText; wrapMode: Text.Wrap
                                    text: "fast is " + root.feeRates.fast + " sat/vB now" } ]
            }
            // Why Approve is off: a rate typed that is no rate, or a send still open.
            LogosText { objectName: "speedUpHint"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                        color: Theme.palette.textSecondary
                        text: speedUpRate.text !== speedUpSheet.suggested && !(Number(speedUpRate.text) > 0) ? "Give a fee rate above 0 sat/vB."
                              : root.sendLive && !speedUpSheet.awaiting ? "Another send is still open: settle it first." : "" }
            LogosText { objectName: "speedUpError"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                        textFormat: Text.PlainText; color: Theme.palette.error; text: speedUpSheet.error }
        }
        leftActions: [ LogosButton { text: "Cancel"; onClicked: speedUpSheet.close() } ]
        rightActions: [
            LogosButton { objectName: "confirmSpeedUpButton"; text: speedUpSheet.awaiting ? "Asking…" : "Approve in Signer"
                          variant: LogosButton.Variant.Primary
                          enabled: root.ready && !root.sendLive && !speedUpSheet.awaiting && !!speedUpSheet.row && Number(speedUpRate.text) > 0
                          onClicked: {
                              speedUpSheet.error = ""
                              speedUpSheet.awaiting = true
                              root.sheetActing = "speedUp"
                              root.speedUp(speedUpSheet.row.txid, Number(speedUpRate.text))
                          } }
        ]
    }

    LogosDialog {
        id: birthdaySheet
        objectName: "birthdaySheet"
        // The account a first open asks about, or "" to set the open wallet's.
        property string opening: ""
        function askFirst(id) { birthdaySheet.opening = id; birthdaySheet.open() }
        // A first open starts with one question; "It has payments already…" opens the day choice.
        property bool older: false
        readonly property bool compact: opening !== "" && !older
        title: compact ? "Is this account new?" : opening ? "When was this account first used?" : "The account's birthday"
        property bool unknown: false
        property bool isNew: false
        readonly property bool dateOk: /^\d{4}-\d{2}-\d{2}$/.test(birthdayDate.text.trim())
        readonly property bool pending: !opening && root.birthdayJob.state === "pending"
        // Its own refusal, taken as its job answered (onBirthdayJobChanged).
        property string error: ""
        onOpened: { birthdaySheet.older = false; birthdaySheet.unknown = false; birthdaySheet.isNew = false; birthdayDate.text = ""; birthdayOnDay.checked = true; root.birthdayAsked = false; birthdaySheet.error = "" }
        onClosed: { birthdaySheet.opening = ""; birthdaySheet.error = "" }
        preferredWidth: root.columnWidth
        body: ColumnLayout {
            Layout.rightMargin: birthdaySheet.scrollViewItem.effectiveScrollBarWidth
            spacing: Theme.spacing.small
            LogosText { objectName: "birthdayIntro"; Layout.fillWidth: true; wrapMode: Text.Wrap; color: Theme.palette.textSecondary
                        text: birthdaySheet.compact
                              ? "A new account only needs to look for payments from today, which is quick."
                              : birthdaySheet.opening
                              ? "It looks for payments from about two days before that day, so its first sync skips the years "
                                + "before. A day after its first payment would hide the ones before it."
                              : "The day this account was first used. It looks for payments from about two days before it. "
                                + "A day after its first payment would hide the ones before, so the wallet refuses it." }
            ColumnLayout {
                objectName: "firstOpenChoice"
                visible: birthdaySheet.compact
                Layout.fillWidth: true
                spacing: Theme.spacing.small
                LogosButton { objectName: "firstOpenNew"; Layout.fillWidth: true; variant: LogosButton.Variant.Primary
                              text: "It's new: start from today"; enabled: root.ready && root.canOpenSelectedAccount
                              onClicked: { backend.selectAccount(birthdaySheet.opening, root.todayUtc()); birthdaySheet.close() } }
                LogosButton { objectName: "firstOpenOlder"; Layout.fillWidth: true
                              text: "It has payments already…"; onClicked: birthdaySheet.older = true }
            }
            ButtonGroup { id: birthdayGroup }
            Choice { id: birthdayOnDay; objectName: "birthdayOnDay"; ButtonGroup.group: birthdayGroup; checked: true
                               visible: !birthdaySheet.compact
                               text: "It was first used on"
                               onCheckedChanged: if (checked) { birthdaySheet.unknown = false; birthdaySheet.isNew = false } }
            LogosTextField { id: birthdayDate; objectName: "birthdayDateField"; Layout.fillWidth: true; Layout.maximumWidth: Math.ceil(implicitWidth)
                             visible: !birthdaySheet.compact
                             enabled: !birthdaySheet.unknown && !birthdaySheet.isNew; placeholderText: "YYYY-MM-DD" }
            Choice { objectName: "birthdayNew"; ButtonGroup.group: birthdayGroup; visible: birthdaySheet.opening !== "" && !birthdaySheet.compact
                               text: "It's new: nothing was sent to it before today"
                               onCheckedChanged: if (checked) { birthdaySheet.isNew = true; birthdaySheet.unknown = false } }
            Choice { objectName: "birthdayUnknown"; ButtonGroup.group: birthdayGroup; visible: !birthdaySheet.compact
                               text: "I don't know: look from where this kind of address began, which takes longer"
                               onCheckedChanged: if (checked) { birthdaySheet.unknown = true; birthdaySheet.isNew = false } }
            // Why Open or Set is off, once a day is typed.
            LogosText { objectName: "birthdayHint"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                        color: Theme.palette.textSecondary
                        text: !birthdaySheet.compact && !birthdaySheet.unknown && !birthdaySheet.isNew && birthdayDate.text.trim() !== ""
                              && !birthdaySheet.dateOk ? "Type the day as YYYY-MM-DD, such as 2024-04-20." : "" }
            LogosText { objectName: "birthdayError"; visible: text !== ""; Layout.fillWidth: true; wrapMode: Text.Wrap
                        textFormat: Text.PlainText; color: Theme.palette.error; text: birthdaySheet.error }
        }
        leftActions: [ LogosButton { text: "Cancel"; onClicked: birthdaySheet.close() } ]
        rightActions: [
            LogosButton {
                objectName: "confirmBirthdayButton"
                visible: !birthdaySheet.compact
                text: birthdaySheet.opening ? "Open" : birthdaySheet.pending ? "Setting…" : "Set"
                variant: LogosButton.Variant.Primary
                enabled: root.ready && (birthdaySheet.opening ? root.canOpenSelectedAccount : root.walletOpen && !birthdaySheet.pending)
                         && (birthdaySheet.unknown || birthdaySheet.isNew || birthdaySheet.dateOk)
                // Height 0 is "from the start": the core scans from where the wallet's kind of address began.
                // Not knowing at a first open gives none, so the wallet asks again once it is open.
                onClicked: {
                    if (birthdaySheet.opening) {
                        backend.selectAccount(birthdaySheet.opening, birthdaySheet.unknown ? ""
                                              : birthdaySheet.isNew ? root.todayUtc() : birthdayDate.text.trim())
                        birthdaySheet.close()
                        return
                    }
                    birthdaySheet.error = ""
                    root.birthdayAsked = true
                    backend.setBirthday(JSON.stringify(birthdaySheet.unknown ? { height: 0 } : { date: birthdayDate.text.trim() }))
                }
            }
        ]
    }

    LogosWarningDialog {
        id: forgetSheet
        objectName: "forgetSheet"
        title: "Forget this payment?"
        preferredWidth: root.columnWidth
        message: "Its coins become spendable again. If the payment did go out, a later send from those coins may fail, "
                 + "or be replaced by this one when it confirms."
        leftActions: [ LogosButton { objectName: "keepWaitingButton"; text: "Keep waiting"; onClicked: forgetSheet.close() } ]
        rightActions: [
            LogosButton { objectName: "confirmForgetButton"; text: "Forget it"
                          onClicked: { forgetSheet.close(); root.forget(root.forgetTxid) } }
        ]
    }

    LogosWarningDialog {
        id: gapLimitSheet
        objectName: "gapLimitSheet"
        property int wanted: 0
        function ask(n) { gapLimitSheet.wanted = n; gapLimitSheet.open() }
        title: "Raise the gap limit to " + gapLimitSheet.wanted + "?"
        preferredWidth: root.columnWidth
        message: "The wallet scans again from its birthday"
                 + (root.isNum(root.status.birthday) ? ", block " + root.group(root.status.birthday) : "")
                 + ", watching " + gapLimitSheet.wanted + " unused addresses past the last one used. That downloads more."
                 // Kyoto's filters and your node learn no address; a server does.
                 + (root.status.historyServer && ["kyoto", "local_node", "rpc_node", "local"].indexOf(root.status.historyServer) < 0
                    ? " Your history server, " + root.historyName(root.status.historyServer) + ", will be asked about more addresses." : "")
        leftActions: [ LogosButton { objectName: "keepGapLimitButton"; text: "Cancel"; onClicked: gapLimitSheet.close() } ]
        rightActions: [
            LogosButton { objectName: "confirmGapLimitButton"; text: "Raise and rescan"
                          onClicked: { gapLimitSheet.close(); root.setGapLimit(gapLimitSheet.wanted) } }
        ]
    }

    LogosWarningDialog {
        id: descriptorsSheet
        objectName: "descriptorsSheet"
        title: "Show descriptors?"
        preferredWidth: root.columnWidth
        message: "They describe every address of this wallet. Anyone who has them can see all its payments, past and future, "
                 + "and link them to you. They cannot spend. Check that nobody can see your screen."
        leftActions: [ LogosButton { text: "Cancel"; onClicked: descriptorsSheet.close() } ]
        rightActions: [
            LogosButton {
                objectName: "confirmDescriptorsButton"; text: "Show"
                onClicked: {
                    descriptorsSheet.close()
                    root.descriptorsNote = ""
                    logos.watch(backend.descriptors(),
                                function (v) {
                                    var r = root.j(v, "{}")
                                    // Lands only if the user is still on Settings with this wallet open.
                                    if (r.ok === true && root.walletOpen && root.page === 4) root.shownDescriptors = r
                                    else if (r.ok !== true) root.descriptorsNote = r.error || "The wallet backend did not answer."
                                },
                                function () { root.descriptorsNote = "The wallet backend did not answer." })
                }
            }
        ]
    }

    // The first-run screen: what the recommended setup is, in one line, and one primary action.
    Component {
        id: quickSetupPane
        ColumnLayout {
            spacing: Theme.spacing.small
            Item { Layout.preferredHeight: Theme.spacing.large }
            LogosText {
                Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
                text: "Connect to " + (root.torUseNetwork || "this network")
                font.pixelSize: Theme.typography.subtitleText; font.weight: Theme.typography.weightBold
            }
            LogosText {
                Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap
                color: Theme.palette.textSecondary
                text: "Recommended: public Bitcoin peers, with Tor for anything that identifies you. "
                      + "No one learns your addresses, and there is nothing to set up."
            }
            LogosNotice {
                objectName: "quickSetupNote"
                Layout.fillWidth: true
                severity: LogosNotice.Error
                shown: root.nodeSetupNote !== ""
                title: "Couldn't save"
                message: root.nodeSetupNote
            }
            LogosButton {
                objectName: "quickSetupRecommended"
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: Theme.spacing.small
                variant: LogosButton.Variant.Primary
                text: root.torUseSending ? "Connecting…" : "Use recommended"
                enabled: root.ready && !root.torUseSending
                onClicked: root.saveNodeSetup()
            }
            LogosButton {
                objectName: "quickSetupCustomise"
                Layout.alignment: Qt.AlignHCenter
                text: "Customise…"
                enabled: !root.torUseSending
                onClicked: networkSheet.customising = true
            }
            LogosText {
                Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.WordWrap
                color: Theme.palette.textTertiary; font.pixelSize: Theme.typography.secondaryText
                text: "Your own node, Electrum servers, Tor and fees are under Customise. You can change them any time."
            }
            Item { Layout.preferredHeight: Theme.spacing.medium }
        }
    }

    LogosDialog {
        id: networkSheet
        objectName: "networkSheet"
        title: networkSheet.quick ? "" : "Network"
        preferredWidth: networkSheet.quick ? 480 : 760
        // First visit to a network: one decision (the recommended setup) before the full settings,
        // which Customise opens. Once saved, the sheet is the full settings, as before.
        property bool customising: false
        readonly property bool quick: root.nodeSetupNeeded && !customising
        // A refusal of what was asked here (a network switch, Close wallet), taken as it answered.
        property string error: ""
        function clearNotes() {
            networkSheet.error = ""
            root.networkNote = ""
            root.nodeSetupNote = ""
            root.ownPeersNote = ""
            if (root.sheetActing === "network") root.sheetActing = ""
        }
        onOpened: { customising = false; clearNotes(); if (root.ready) backend.refreshSources() }
        onClosed: clearNotes()
        body: Loader {
            id: networkSheetLoader
            // Clear of the scroll bar, which the dialog draws over its body: it would take the clicks
            // meant for the right edge.
            Layout.rightMargin: networkSheet.scrollViewItem.effectiveScrollBarWidth
            active: networkSheet.visible
            sourceComponent: networkSheet.quick ? quickSetupPane : networkPane
        }
        // On a network's first visit, Save stores the checked choice; accounts open after it. The
        // first question answers with its own buttons: no footer, as the dialog keeps one for any
        // action it holds, shown or not.
        readonly property LogosButton doneButton: LogosButton {
            objectName: "networkSheetDone"
            text: !root.nodeSetupNeeded ? "Done" : root.torUseSending ? "Saving…" : "Save"
            variant: root.nodeSetupNeeded ? LogosButton.Variant.Primary : LogosButton.Variant.Secondary
            enabled: !root.nodeSetupNeeded || (root.ready && !root.torUseSending)
            onClicked: root.nodeSetupNeeded ? root.saveNodeSetup() : networkSheet.close()
        }
        rightActions: networkSheet.quick ? [] : [networkSheet.doneButton]
    }
}
