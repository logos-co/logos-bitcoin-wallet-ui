# logos-bitcoin-wallet-ui

`bitcoin_wallet_ui`: the Bitcoin wallet app for Logos Basecamp, built on the Logos Design System.
It talks to `bitcoin_wallet_backend`, whose default custodian it is, and reads the account roster
from `signer_manager_module`. It takes no signing password and
holds no key material: wallets are created and restored in the keys app, each wallet is unlocked
and each open allowed in the Signer app, and every send is approved there.

- **Node first, per network:** while the node module's `torUseChosen` for the active network is
  false, the account start shows a notice, "Set up Node for signet", with **Open Node**, and Open
  waits: the first time, and again the first time the person switches to another network. Node is
  the one place this is set. On that first visit its button reads **Save** and a notice says the
  network's choice isn't saved yet. Save sends `set_tor_use(mode)` with the checked **Use Tor
  for**, the node module's current `torUse`: a fresh install's `identifying`, or an existing
  install's routing, so a first save never weakens it. Picking another mode saves it at once. A
  refusal shows in the sheet, which stays open. A node module without `torUseChosen` never asks,
  nor does an open, opening or closing wallet.
- **Account selector:** [logos-account-kit](https://github.com/logos-co/logos-account-kit)'s
  picker, vendored in `qml/accountkit`, over `signer_manager.roster()`. It lists each Bitcoin and
  Taproot account once, never once per signer, including accounts never opened in this app. Mainnet
  uses `chain: main`; test networks use `chain: test`. A row shows the account's name, script type and
  number, the wallet it comes from (name and master fingerprint), and every signer holding it, the
  keystore first, never a module. Picking a row selects the holder that already has a wallet on this
  network, else the first holder, which is the keystore's when it holds it; the wallet's database
  follows that holder. From an older manager without `roster()`, the rows are `accounts()`, one per
  holder, as before. A device account (any signer but the keystore) opens while its device is unplugged, since a device signs by
  itself and only sending needs it: its row says "Keycard not connected", with one line on what
  signing needs (a card in a reader or a Keycard Shell, and applet 4.0 for Taproot), and Send says
  the same. A failure while it is unplugged says to connect it, and can be asked again. An
  unavailable keystore account stays visible but cannot be selected. Names and availability refresh
  on `accounts_changed`, manual refresh and periodic reconciliation. A failed roster read keeps the
  current identity visible and disables selection until a successful refresh. The **Accounts** icon
  (the EVM wallet's) raises `evm.accounts.manage` for creation, restoration and management. One wallet is open at a
  time: picking another account while one is open closes the open one first, then opens the new
  one; while one is opening or closing the picker is locked. The picker is the account kit's
  `CompactAccountPicker`, as in the Ethereum wallet: one line, with the wallets still locked below
  its rows, grouped by the app that unlocks them.
- **Open an account:** pick it in the picker; there is no separate Open. The backend's
  `open_wallet` answers a job, and while `wallet_status` carries an `openHandle` the app raises
  `wallets.unlock` with `{ openHandle }` and shows "Waiting for the Signer app", with Ask again and
  Cancel. The Signer app unlocks the wallet first if it is locked, then asks to allow the open.
  Cancel closes the wallet, which withdraws the open.
- **Locked wallets:** a wallet still locked offers no accounts. The app reads the signer manager's
  `wallets()`. When every wallet is locked, it shows one block per device app that unlocks them
  (`Roster.lockedByDevice`: "1 Keycard wallet is locked … Unlock them in the Keycard app"), each
  with an Unlock that raises `wallets.unlock` with that device's `{ seeds }`. Once an account is
  unlocked, the locked wallets sit in the picker's dropdown instead, grouped by device. The manager's `wallets_changed` and `wallets_locked`
  read the accounts and the wallets again.
- **An unplugged device** says "sending needs the device" only when no other holder of the account
  (the keystore, a connected device, a QR wallet) can sign.
  - A network picked while the wallet closes waits for the close: "Switching to X when the wallet
    has closed" (`set_active_network`'s `pending`, also in `list_networks`). A refusal says why
    (`wallet_open`, `send_open` or `busy`). An open the backend answers `busy` meanwhile is asked
    again once the switch applies, so it never opens on the old network.
- **Layout:** as in the Ethereum wallet. A title row ("Bitcoin Wallet", its help, a line under it)
  with the Accounts icon, the picker and a network chip on the right; the tabs below; each tab's
  content a 560-wide column, centred, its parts in framed blocks. The chip names the network and
  its sync state ("signet · Synced", "signet · 3%"), its detail in the tooltip, and opens the
  **Network** sheet: the network itself, then where the chain comes from, Tor and fees. Picking
  another network while a wallet is open closes it first.
- **The node in Logos:** with "Your own node · In Logos" chosen and the chain not coming from it,
  Balance says why, from the node module's `local_node()` passed on in `source_health`'s
  `localNode` (bitcoin_wallet_backend): "Your node isn't running", "failed to start", "is
  starting", "is syncing" (block X of Y) or "runs another network" (only when the node names a
  network that isn't this one; a stop writing its cache, `flushing`, reads as stopped), with
  **Open Bitcoin Node** (`bitcoin.node.configure`). The wallet never starts it: the Bitcoin Node
  app does. While it waits on the node, the health is read every 5 s, so a start shows quickly.
- **Balance:** the confirmed balance, then rows for payments waiting for the wallet's chain, pending
  payments with the source that reported them, "Change on its way back" while a send's change is
  unconfirmed (the send itself, and Speed up, are in Activity), mined coins not yet mature, and
  coins too small to spend at today's fee rate. A busy read
  is "not read": the last read stays, and an empty amount shows as a dash, never as zero.
  - The sync line is one line: the state, the block, and where the chain comes from, such as
    "Synchronized · block N · from 8 Bitcoin peers", "… · from your node" or "… · from 3 Electrum
    servers". It never says "Synchronized" when no source agrees with the wallet's chain, nor when
    the tip is older than an hour; it says "Can't confirm the chain · no peer answered · last block
    N, 2 hours old" (or "no server answered", "your node didn't answer") or "Stalled" instead.
    Regtest reads "Local chain". A pruned node's gap reads
    "Older blocks via <source>", or a notice while nothing can scan it: your node is asked alone,
    so it points to Public sources until they are scanned. Until the open's first
    round of asking the chain's sources ends (`authority.asked` false), last session's chain reads
    "Connecting to the chain's sources… · last known block N", never "Can't confirm the chain": the
    chip waits for that answer too. So does a Kyoto start still
    dialling (`kyoto.running`, no peer yet): it reads "Can't confirm the chain" once its dials have
    failed and it stopped. There is no sources badge: the tip watch's alert says when the wallet
    may be behind. While the chain's headers
    come in (`authority.headers`), it reads "Reading the chain's headers… 84,000 of 157,000", or
    "… block 6,000" under Kyoto, whose peers' tip isn't known, and the chip "Headers 53%"; the
    server sending them counts as agreeing. A first sync from Kyoto's peers reads "… block 727,000
    of about 973,823 · about 49%" against the core's estimate of the tip (`kyoto.estimatedTip`),
    then "Checking block filters… 42%".
  - Under Kyoto, "Synchronized" waits for its scan of block filters (`kyoto.scanned`), not the
    headers the wallet's chain (`walletTip`) follows: until the scan is within two blocks of the
    tip, the line reads "Checking block filters… block 501,959 of 973,920 · 4%" (with "· fetching
    filter headers 12%" while a start fetches them first), the chip "Filters 4%", with a bar. Mid-scan,
    a tip older than an hour is not "Stalled" while Kyoto's best header (`kyoto.headers`) is past it:
    those headers reach the chain with the scan's next update. A core
    without `kyoto.scanned` keeps the old rule.
  - Nor is an old tip "Stalled" during the open's first catch-up (`authority.catchingUp`): after
    hours closed, Kyoto can take minutes to bring its first new header (6 on a mainnet reopen,
    2026-11-04). It reads "Catching up · block 974,439, tip 18 hours old", or "… block 974,439 of
    974,543" once Kyoto's peers or the node show a higher best header, and the chip "Catching up".
    The core ends it at its sources' best height, or after 10 minutes with nothing new: then
    "Stalled" again.
  - The history line says where payments are found: "Payments found on this device, through block
    filters" under Kyoto, "Payments found through your node", or "Payments looked up at <server>".
  - The core keeps each account's birthday. A first open asks one thing, "Is this account new?":
    **It's new: start from today** opens from today (quick, and nothing before it to miss);
    **It has payments already…** offers a day or "I don't know" (from where the account's kind of
    address began). It stays a question rather than "I don't know" by default while a scan from the
    activation height through the node in Logos can miss payments
    (logos-bitcoin-wallet-core-module#39). A wallet without one (`needsBirthday`) asks again: a day, or "I don't know" (`set_birthday`,
    a job; `{ height: 0 }` scans from where the wallet's kind of address began). Settings changes it.
    A refusal, such as a day after its first payment, shows with the core's reason; while
    `rescanFrom` holds, Balance reads "Rescanning from block H", with its share (`syncPercent`) and a bar
    only while the sync line has no bar of its own: one figure per rescan.
  - While Kyoto's matched blocks are fetched over Tor (`kyoto.tor`), a line under the authority says
    "Fetching N blocks with your payments over Tor", or "Waiting for Tor: N blocks with your
    payments not fetched yet" while Tor can't be reached; nothing goes direct meanwhile.
  - Source alerts show as a banner above the tabs; Kyoto naming a chain the checks refuse
    (`authority_suspect`) has a banner of its own. The tip watch's `authority_behind` reads "Your
    wallet may be behind: <server> has seen blocks your peers haven't sent for 30 minutes; your
    peers may be cut off from the network", with "the Electrum servers" in place of the peers when
    they decide the chain. Your own node, asked alone, raises it from its own report, with itself as
    the source: "Your node has had no new block for 120 minutes; it may be cut off from the network."
  - While the Tor that comes with Logos joins (`source_health.tor`), a peerless chain routed
    through Tor reads "Connecting to Tor… 40%" (chip "Tor 40%"), and health is read every 3 s. When
    its SOCKS port is off, Tor is blocked, or tor_module does not answer, Balance says which, with
    Manage Tor… (`tor.manage`).
  - An enabled source reporting `Proxy server unreachable` shows a Tor setup notice with the
    configured SOCKS address and a connection-check button. A peerless chain routed entirely
    through Tor reads "Tor unavailable" instead of "Connecting". Working peers and direct/local
    chain sources keep their own status. A successful health probe clears the notice.
  - Payments a server reported below where the wallet's chain starts (history state `unchecked`,
    `balances.unchecked`) show apart from the confirmed balance, as "Reported, not checked", and
    in Activity as "Reported by X, not checked", never as confirmed. The core leaves `reportedBy`
    empty on them, so X is the source of the `unchecked_anchor` alert when one source raised it.
    That alert has a banner of its own, whose "Set an earlier birthday" lets Kyoto check them; it
    goes once a read says nothing is unchecked.
  - A scan from the birthday started over wider (`kyoto.rescans`, `node.rescans`, by the
    authority's kind) reads "Rescanning with a wider address range (pass N)".
  - Coins found beyond the gap limit (`balances.beyondGap`: `count`, `sat`, `confirmedSat`) show on
    their own line, "Found beyond your N-address gap limit", outside the confirmed balance, with an
    info button: they are yours and spendable, wallets with a gap limit of N won't show them, and
    raising it makes them part of the normal balance. What Send can spend counts their confirmed
    part.
- **Send:** an address or a BIP21 URI, checked as you type with `address_valid`; the amount in BTC
  or sats (a URI's amount fills it); fast, normal or slow from `fee_rates`, or a custom sat/vB
  rate; and Send max, which takes coins found beyond the gap limit too. The presets need an
  estimate: while `fee_rates` has none (Kyoto alone, off signet) Send says "Fee estimate not available
  yet" and takes a rate of your own. Every level the same reads "The network is quiet: every speed
  costs N sat/vB", with the source the estimate came from, or "X's mempool" when the core read it
  off that server's mempool (`basis: "mempool"`). Signet's relay floor (`basis: "floor"`) reads
  "Fees: the lowest rate peers relay (signet has no useful fee estimates)." A review whose inputs
  include such coins (the `beyond_gap_inputs` warning) says so in one line.
  - An amount below the address's dust limit (`address_valid`'s `dustSat`: 294 sats native segwit,
    330 taproot) reads "The smallest amount this address can receive is 294 sats." under the
    amount, and Review stays off. So does Send max when the spendable coins less a one-coin fee are
    below it. A send the core refuses as dust (`errorCode` `dust`) says "The amount is too small for
    this address" with the core's sentence, never the library's text.
  - Review shows what the form says. Approve in Signer calls `request_send`; once `send_status`
    carries an `approvalHandle` the app raises `evm.signing.approve` with `{ handle }`. The review
    then shows the wallet's own summary: recipients, change, fee, what leaves the wallet, and
    warnings. Change too small to spend offers "Add it to the fee (+X sats)": the send is withdrawn
    and asked again with `smallChangeToFee`, and the review then says the change went to the fee.
  - It follows the send to a final state. Expired (`errorCode` `expired`) offers Ask again, the
    same request once more; rejected, cancelled and the other codes say what happened. Not sent
    (`not_sent`: no peer reached over Tor took it, so nothing went out) offers Try again. A send that
    fails after the signer approved it (`sawSettled`, `sawBroadcasting`) marks Broadcast, not
    Approve in Signer. An unknown
    outcome offers Rebroadcast, Speed up and Forget this payment (`abandon_send`, behind a
    confirmation), and a banner stays above the tabs until it is settled or forgotten; a review is
    refused meanwhile. A forgotten payment shows as Forgotten, with the backend's note.
  - Done on a settled send is local: the backend refuses to cancel a final send, and such a
    refusal must not leave the form wedged.
- **Receive:** a fresh address per request, with a BIP21 QR (an optional amount goes in the URI)
  drawn as rectangles. Copy the address or the payment request. An open shows the first unused
  address (`current_address`) and reveals none. Beside New address, "N of G unused" counts the
  unused addresses against the gap limit; once they reach it, "Pay into one of these first, or
  raise the gap limit in Settings." takes the button's place.
  - "Your receive addresses" (`receive_addresses`, read at open, after New address, after a label
    change and when the balances change; never change addresses) lists them newest first: `#index`,
    the label or "No label", the address shortened in the middle, and Unused, Shown (the one on
    screen) or "Received X BTC". Show puts an unused one and its QR on screen, keeping the amount.
  - Label opens an editor in the row: Save, Clear or Cancel, 64 characters at most
    (`set_address_label`). The label stays in the wallet's encrypted database, and a refusal is
    said under the field.
  - Addresses already paid wait behind "Show used (N)", dimmed, with a note that reusing one links
    your payments.
- **Activity:** one row per transaction saying what it was for: "−X · fee F", "X to yourself ·
  fee F", "N coins combined · fee F", "Fee raised to F" and "+X". Each shows its state, and an
  unconfirmed send has Speed up (`request_fee_bump`). Details list the addresses paid, what it
  replaces or was replaced by, the source that reported a pending payment, its block, the later
  transaction that confirms it (`confirmedVia`) and the txid.
  A payment a reorg moved (`lastReorg.moved`) reads "re-anchored at height H", and its details name
  the new block. A row found beyond the gap limit (`beyondGap`) carries a quiet "Beyond the gap
  limit".
- **Network:** a chip in the header names the network and its sync state, in green on mainnet and
  orange on the test networks. It opens the Network sheet, which picks the network (another one
  while a wallet is open closes that wallet first) and holds the chain's sources and Tor.
- **Errors:** a refusal shows where its action was taken, as the backend worded it less a leading
  machine code ("WrongSecret: "). The review, Speed up, the birthday and the Network sheet each keep
  their own call's refusal, cleared when they open, on their action and when they close; the page's
  lines (`sendError` on Send, `lastError` above the tabs, a refused switch) hide while a sheet is up
  and never repeat what a sheet said or what was on screen before a sheet opened or the tab changed.
- **Settings:** the wallet (with where its chain starts, `authority.base`), its public descriptors
  behind a privacy warning, and the Network pane, the one the header's chip opens as the Network
  sheet, with Close wallet in its notice while a wallet is open.
  - The address gap limit (`wallet_status.gapLimit`, 20 by default): a restore stops after this
    many unused addresses in a row, and coins past it are invisible to wallets with the same
    limit. `set_gap_limit` takes 20 to 1000 as a job; raising it asks first, since the wallet
    rescans from its birthday and downloads more, and an enabled history server is asked about
    more addresses. The rescan shows on Balance as a birthday's does; refusals (`invalid`, `busy`)
    are said in plain words.
  - **Where the wallet gets Bitcoin's chain**: one decision, top to bottom. The radio is the
    state, read from what is switched on (your node, else Kyoto, else the Electrum servers); there
    is no Use your node button, In use badge or Use without Tor list. A line names the network it
    applies to ("For signet. Each network has its own setting."), then "Your own node is the most
    private. Public sources are run by other people." The info button says what each choice
    reveals.
  - **Your own node** (Most private), its Benefits/Costs behind an "i". Choosing it turns the chosen
    node on and the other node off, and leaves Kyoto's and the servers' switches as they are: the
    node module then asks your node alone and keeps them for a switch back. Under it, **In Logos**
    or **At an address**:
    - In Logos: **Open Bitcoin Node…** (`bitcoin.node.configure`), the node's state, and a line
      that its own connections are set in the Bitcoin Node app. No Tor settings: the wallet's
      traffic never leaves the computer.
    - At an address: Bitcoin Core over RPC, with an optional login. The address decides Tor, by
      the node module's rules for your own network: on your network, "Reached directly. Tor can't
      reach your network."; an onion address, "Always reached through Tor." and Which Tor; elsewhere
      on the internet, a **Reach it through Tor** switch, on by default, and Which Tor while it is
      on. **Add and use** sends `addRpcSource(..., tor)`: the address is added on, with that Tor
      switch, and the other node off in the same `set_sources` write, then probed. An address
      already added has the same line or switch (`set_source` `tor`); a Use switch shows only
      beside a second address. Use Tor for does not apply to your own node.
    - **Sending payments**, once your node is on and the node module sends `sends`:
      **Through public servers, over Tor** (the Electrum servers switched on, else the onion server
      it ships; a line names their operators, and Which Tor shows unless the address's own does) or
      **Through your node**, each with an "i". Recommended follows `localSendsRecommended`: your
      node in Logos while the Bitcoin Node app sends privately, else the servers. A pick is stored
      at once (`setLocalSends`, the backend's `set_local_sends`); a refusal shows under it.
  - **Public sources** ("Bitcoin nodes and servers run by other people. By default Bitcoin peers,
    which learn none of your addresses, only which blocks the wallet fetches."). Choosing it turns your node off,
    which brings back the switches from before it; with nothing public on, it turns Kyoto on.
    Under it:
    - **Bitcoin peers** (the default: block filters, no server learns your addresses) or
      **Electrum servers** (faster; servers with History on learn your addresses), each note
      behind an "i". Bitcoin peers
      turns Kyoto on, Electrum servers turns it off; the servers keep their switches, for fees.
      The no-chain and one-operator notices sit under the choice.
    - **Use Tor for**, three options (`set_tor_use`) for this network, each with what
      happens, its pros and its cons behind an "i", worded for the public source chosen: with Electrum servers,
      Only what identifies you says it works like Everything. Under them, what holds in every mode:
      your own network direct, onion addresses only through Tor, your own node outside Use Tor for.
      It changes only while no account is open: with one open, opening or closing the options are
      off, with "Close your open accounts to change this."
    - **Which Tor**, unless Use Tor for is Nothing: **The Tor that comes with Logos** (the node
      module's default, `set_proxy("tor")`) with its state badge, join progress, what stops it and
      Manage Tor…, or **Your own Tor**, a `socks5h://` field with Use it. It is one setting for
      every network, and says so. The same choice shows under your node at an address when it goes
      through Tor.
    - **Fees**: from the Electrum servers switched on, else signet's relay floor under Bitcoin
      peers. **Change** opens the Electrum servers' list, which stays open while they decide the
      chain; adding a server opens it too.
    - **Payments before they confirm**: under Bitcoin peers, a switch that turns History on at the
      Electrum server picked (`set_source` `{ use, history }`); others with History on are its
      failover, and turning it off turns History off on each. Under Electrum servers a server with
      History on is how the wallet finds payments.
  - Compact provider rows show Enabled/Disabled, route and health, even while settings are
    locked. Details reveals History, Tor (hidden under Nothing, and for your node, whose Tor is
    under its address), certificates and removal. Expansion survives health refreshes. History and
    Tor changes apply without extra privacy confirmations.
  - The help popup explains Bitcoin peers, Electrum servers and who runs them.
  - **Advanced settings** holds Bitcoin peers' row (Kyoto, with peers of your own), the custom
    Electrum server form and the connection record; pins are in each row's Details. Onion
    addresses require Tor. Kyoto does not automatically hand the chain to Electrum when it cannot
    connect.
  - No-chain, unreachable-proxy and source-health errors remain visible. A server reached in
    plain text outside Tor is marked Not encrypted.
  - Under Kyoto, the install's peer book (`peer_list`'s `counts`): "N known peers: M from the
    curated list, K learned · L worked in the last 30 days", whether the curated list is
    provisional, and how it grows: the wallet learns working peers from the ones it
    uses, and asks a few of Bitcoin Core's built-in onion nodes for more if too few work. Your own
    peers (`set_own_peers`, at most 64) replace all of these, so Kyoto connects to them alone,
    directly on your network, otherwise through Tor; "Use the known peers again" sends `[]`.
  - A server you add is probed (`probe`), and a TLS certificate that no authority this computer
    trusts shows its subject, issuer, validity and SHA-256 fingerprint, with "Trust this
    certificate", which pins it (`set_source` `certSha256`). A pinned server shows its pin, with
    "Remove pin". Pins are locked while a wallet is open, like every source setting.
  - With a wallet open, servers it uses that the list lacks, such as a test chain's own, are
    listed with their state from the wallet's own view (`source_health`'s `wallet`); a server whose
    tip the watch finds behind reads "behind". Roles are not listed.
  - An unknown send names the source last tried, never one it was "broadcast through".
  - While a wallet is open, opening or closing, these settings show but do not change. A suspect
    mark can still be cleared.

## Secrets

Signing secrets never cross the view's interface (`src/bitcoin_wallet_ui.rep`). CI keeps the
signing-secret tripwire and permits only the masked RPC service password field. Optional RPC
credentials are submitted to the node module, never returned as view properties, and the field
is cleared on submission. They authenticate a node service, not a wallet or signer. The descriptors
are a SLOT's return value, shown on Settings and dropped when it is left.

## The backend's contract

`contracts/bitcoin_wallet_backend.lidl` is bitcoin_wallet_backend's published LIDL contract, named
by `dependency_overrides` in `metadata.json`: the generated client comes from it, so the app builds
without the backend's repository. Replace it with the backend's `nix build .#lidl` output when its
interface changes; this copy is from logos-bitcoin-wallet-backend 95b8f0c, plus `set_tor_use` and
`torUse`/`torUseChosen` in `sources()` and `source_health()`, `fee_rates`' signet floor
(logos-co/logos-bitcoin-wallet-backend#10), and `receive_addresses` and `set_address_label` as the
backend's `feat/receive-address-labels` generates them, ahead of the backend's release.
`contracts/signer_manager_module.lidl` supplies the account-read API (`accounts`, `roster`) and
the `accounts_changed` event; only public identity fields are copied into the view's account roster.
This copy is logos-signer-manager-module cd661b5's `nix build .#lidl` (#11, roster).

## Backend

The backend (`BitcoinWalletUiBackend`, `src/bitcoin_wallet_ui.rep`) runs as the core module
`bitcoin_wallet_ui_backend` (`"backend": "module"`), loaded when the app opens and callable only by
its view. It keeps nothing on disk: the wallets, sends and source settings are
`bitcoin_wallet_backend`'s, the accounts `signer_manager_module`'s.

`bitcoin_wallet_backend` lets only its custodians switch networks, open and close wallets, change
sources and rebroadcast, and knows them by caller name. Its release after 0.2.0 admits this
backend, `bitcoin_wallet_ui_backend`, by default; 0.2.0 knows only `bitcoin_wallet_ui`, the name
this backend had in ui-host, and refuses those calls (`not authorized`). Reads still work. A
`roles.json` saved on 0.2.0 names `bitcoin_wallet_ui`; the new `bitcoin_wallet_backend` reads it as
naming this backend and logs the file's path. A send asked under `bitcoin_wallet_ui` before the
upgrade is still the app's own: the view asks the signer app for it.

## Intents

The app **uses** `evm.accounts.manage` (Keystore account management), `wallets.unlock` (the Signer
app: unlock a wallet, allow an open), `evm.signing.approve` (the signer app), `tor.manage` (the
Tor app) and `bitcoin.node.configure` (the Bitcoin Node app). Their answers are advisory: `wallet_status` and
`send_status` settle what happened. `unavailable` is shown with what to do by hand.

The backend asks for them through `intents_module` (`askAccountsManage`, `askOpenApproval`,
`askUnlockWallets`, `askSigningApproval`, `askTorManage`, `askNodeConfigure` in
`src/bitcoin_wallet_ui.rep`); the view asks for none and answers none. Each kind reports its
newest ask in its `*AskJson`: `asking`, `waiting`, then `refused` (intents_module would not take
it), `ok`, `error` or `cancelled`, with the error and the handle asked about; a request call that
fails or times out ends as `unreachable`, worded "Could not ask …", not as a missing app. The view
words it: the notes under Waiting for the Signer app, the review, Manage Tor… and Open Bitcoin
Node, and the Keystore toast. A newer ask of a kind withdraws the older, whose late answer is
dropped; an ask for an open or a send's approval is withdrawn once that open or send ends, however
it ended, and ends as `cancelled`, so a Basecamp prompt still up for it is taken down. An answer
whose settled event is lost is read again every 15 s, and one intents_module no longer knows, or
held when it started over, ends as `failed`; unloading the backend waits for the requests still in
flight and withdraws what is still open, and an answer arriving meanwhile changes nothing
(`src/ask_book.*`, checked by `nix flake check`: `ask-book`).

Basecamp opens a request at once only just after a click in this app's screen. The asks for an
open's handle and a send's approval follow slow work (the open, the send being built), so one may
wait unseen: the screen says which app allows it ("Waiting for the Signer app", "Approve it in
the signer app"), and Ask again or Open the signer again asks from a click. The Signer app also
shows the open and the send itself. The intents are in
the backend's own `metadata.json`, which intents_module reads: `nix flake check` checks it, and
`ci/no-qml-intents.sh` (run in CI) that the view makes no intent call.

Their providers answer through `intents_module` from their backends' `deliver()`: the Keystore
and Keycard apps (`evm.accounts.manage`), the Signer app (`wallets.unlock`,
`evm.signing.approve`), the Tor app and the Bitcoin Node app. Releases of those that still answer
only on Basecamp's QML intent path don't answer this app: release them together.

## UI tests

`nix run .#ui-tests` runs `tests/*.mjs` in Basecamp's standalone mode, beside the doctests'
stand-ins for `bitcoin_wallet_backend` and `signer_manager_module` (the app's dependencies are
contracts, so nothing else would install them). `LOGOS_BASECAMP_DEV=<logos-basecamp-dev>` skips
building Basecamp.

- `backend-module.mjs`: the backend loads as a core module restricted to the app, reaches both
  modules, and `bitcoin_wallet_backend` takes the app's custodian calls, Sending payments among
  them (the stand-in keeps the real backend's gate).
- `intents.mjs`: each of the six asks goes from the backend through `intents_module` to
  `tests/fixtures/intent-provider`, which answers from `deliver()` as the test sets it, and the
  view shows how it ended; a newer ask withdraws the older. Basecamp opens a request only just
  after a click in the app's screen, so each ask follows a real click; one made with no click
  waits unseen, and Ask again opens it. `nix run .#ui-tests` installs the provider beside the app.
- `narrow-width.mjs`: at a phone's width the screens before a wallet opens fit, no text paints
  past its box, the Network sheet and the account dropdown are bottom sheets, and widened again
  nothing is; a choice's long note scrolls in its sheet on a short phone; a choice answers taps on
  itself, not on the rest of its line.
- `narrow-width-open.mjs`: the same with a wallet open, every tab, banner and sheet. It opens one
  first, which takes the custodian calls.

## Checks

```bash
nix build .#lgx
nix run .#ui-tests                                                             # tests/*.mjs, in Basecamp
qmllint -I <qt qml> -I <logos-design-system>/src/qml -W 0 --unqualified disable qml/*.qml
QT_QPA_PLATFORM=offscreen qml -I <qt qml> -I <logos-design-system>/src/qml ci/construct.qml   # VIEW-READY
QT_QPA_PLATFORM=offscreen qml -I <qt qml> -I <logos-design-system>/src/qml ci/states.qml      # STATES-OK
doctests/run.sh                                                                # all doctests
SPECS=basecamp-e2e OUT=/a/big/disk doctests/run.sh                             # the full-Basecamp e2e
SPECS=basecamp-e2e-kyoto OUT=/a/big/disk2 doctests/run.sh                      # ...with Kyoto deciding the chain
SPECS=basecamp-e2e-node OUT=/a/big/disk3 doctests/run.sh                       # ...with the local node
```

CI runs the three QML checks twice: against the design system Basecamp master ships, and against
Basecamp 0.4.0's (b632215), the oldest Basecamp the view supports.

`ci/states.qml` drives the pure sync, send and activity functions through every state a live
wallet will not hold on demand, then renders the view against a fake backend; that includes the
Node-first notice (shown only while not chosen and no wallet is open, Open waiting for it, fresh
versus existing preselection, the mode Save sends, a refusal keeping the sheet open, your own node
still storing the mode), the sheet's one
decision (your own node leaving the public switches alone, public sources bringing them back, the
address deciding Tor), the Settings choice locked while an account is open, and Receive's list: the
unused count, the gap note in New address's place, the label editor and the used toggle.

Two doctests open the app in Basecamp's standalone mode, offscreen:

- `wallet-ui-app.test.yaml` runs against `doctests/fixture-backend`, a scripted
  `bitcoin_wallet_backend` with the real backend's contract (its trait is copied verbatim) and
  nothing behind it (a fresh node store's "Use Tor for", chosen once at the start), and `doctests/fixture-manager`, a `signer_manager_module` whose `accounts`
  and `roster` answer a keystore wallet on each chain and a Keycard account with no card inserted: every flow,
  to every send outcome, a birthday refused and set, change added to the fee, a reorg, Kyoto as the
  authority and a chain it names that is refused, a TLS server's certificate pinned, a Kyoto peer of
  your own, a network switch queued behind a close with an open refused until it applies, the
  account picker live on an open wallet (picking another closes it, then opens that one) with an
  open past the picker refused, a payment
  reported below the chain's start until an earlier birthday checks it (with a wider pass), one peer
  deciding the chain on testnet4, and a coin past the 20-address gap limit that a small send spends
  and a gap limit of 30 takes into the balance. Each open shows last session's chain as connecting for
  its first 4 s, and the first open on a network then reads the chain's headers for 4 s; reopens show the first unused address again; testnet4's wallet already holds 20 unused
  ones and two paid after them, so the gap note takes New address's place there; labels are checked
  as the core checks them; Kyoto on testnet4 has no fee estimate and the Electrum server's
  under Kyoto on signet is a quiet network's. An amount below the address's dust limit keeps Review off. A send's
  fate is picked by its amount; the header of `sim.rs` says how.
- `real-backend-open.test.yaml` runs against the real backend, wallet core, node module, signer
  manager and keystore: the node module's sources, certificate pin and curated Kyoto list with a
  peer of your own, and an open up to the keys app's handle, withdrawn. Nothing can approve an open there, so sends are not reached.

`basecamp-e2e.test.yaml` runs the app in the full Basecamp bundle beside the real keys app and
signer app, on a regtest chain from the wallet core's chain script (bitcoind, two electrs and a
fork node): create and open in the keys app, receive, a send left unapproved until it expires and
then asked again, approvals, a fee bump, a rejection, a reorg, a restore from the phrase in a fresh
user dir, and two unknown outcomes, one rebroadcast and one forgotten. `doctests/e2e/drive.py`
drives the apps over Basecamp's QML inspector and the chain over the script, one phase per step,
since the phrase, addresses and txids can't be written into a static test. It generates its own
test passwords, and each Basecamp run gets its own HOME and user dir. `basecamp-e2e-kyoto` and
`basecamp-e2e-node` run open, receive, send, confirm and a reorg with Kyoto (the chain's three
filter-serving nodes as its peers, quorum 2) and with the local node (bitcoind_module and its app,
started on regtest from the node app) as the chain authority. The core takes the node module's
routes whenever it routes anything on regtest, so the driver switches off the node module's Kyoto,
its only regtest default, before each open: the chain's sources then come from the core's
`regtest.json`. The Kyoto spec then restores twice:
once opened with no birthday, so the wallet asks for one and gets it in the wallet
app; once with one of the chain's electrs as the only server, serving history, and a `regtest.json`
checkpoint above the first two payments, which it reports below the chain's start. A front that serves
no header range below the checkpoint (`doctests/e2e/electrum_front.py`) keeps the core from linking
them there, so they stay unchecked
until the banner's earlier birthday lets Kyoto check them. That restore opens with open_wallet's own birthday (the app
takes no block height, and a regtest day names none) and runs on Linux and macOS only. Last, user
A's wallet pays itself at receive index 72 while its gap limit is 100; at 20 the coin shows apart
and labelled, a raise to 80 takes it into the balance, and a reopen keeps 80.

On Windows the three e2e specs run as their emitted Windows leg (`doctest emit-smoke <spec>
--platform windows`) under Git Bash, with the Windows builds staged under `e2e/build` and the
chain on a Linux machine of the LAN behind logos-bitcoin-windows-tests' chainctl: `E2E_CHAIN_URL`
names it and `E2E_CHAIN_HOST` is the address the wallet dials. That repository's
`winvm/e2e-run.sh` runs one spec.

`src/qrcodegen.*` is Project Nayuki's QR Code generator (MIT License; notice in the files).
