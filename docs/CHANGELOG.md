# Changelog

Plain-words notes on what changed in Zecky Lock it for Mac, newest first.

## Build 27 (0.6.1, not released yet)

- **Go Max runs Zakura 1.11.1** (stable, 1 Jan 2027). Its node follows the
  chain up to block 3,773,636, about 11 January 2027. An existing node
  upgrades its database in place (format 35.1.0) without checking history
  again.
- **No false alarm while Go Max catches up.** With Stay on my node, the
  home screen said "Can't reach Go Max · Choose another server" while the
  wallet was only waiting for the node; it now says "Waiting for your node
  to catch up".
- **The node update date no longer slips while Go Max catches up.** After a
  long sleep the Go Max page showed the next Zakura as expected about two
  days late (Jan 7 instead of Jan 5); the questions before the stop could
  come late too. Lock it now counts from the last network height it knew,
  moved on by the clock.

## Build 26 (0.6.0, 23 Dec 2026)

From 0.6.0 every Zecky app shares one version number, released and fixed
together: Lock it for Mac, Lock it for Windows, Rock it for Umbrel and Rock
it for iPhone.

- **Go Max runs Zakura 1.11.0** (stable, 23 Dec 2026). Its node follows the
  chain up to block 3,752,904, about 5 January 2027; Lock it says so two
  weeks ahead, as before. Same database format as 1.10.2, so an existing
  node carries on without checking history again.

The rest of round 01 of Lock it's own security review (an internal review,
not an outside audit), and what the hand checks for the download found.

- **Only the disclaimer.** No more "in testing" or "small amounts" lines;
  the terms say that, like any software, Zecky may contain bugs.
- **Genuine node is no longer marked experimental.** Still off unless you
  switch it on; checked with Apple's App Attest in the Developer ID build.
- **Restore an extra wallet from its birthday block**, as on the first
  restore screen ("Enter the birthday block instead"), not only from a year.
- **Stay on my node really stays.** Older blocks your node no longer keeps
  wait for a server you pick; the home screen says "Older blocks need a
  server" instead of "Up to date". Waiting for the node, the status line
  says so, and which server Lock it fell back to when it did (NEW-02).
- **Erase everything can keep your Go Max node.** Ticked to remove by
  default; kept, only its checked blocks stay (public chain data), so it
  does not check history for hours again.
- **The lock stays closed when its settings can't be read**: an unreadable
  time lock, keys or address book keep it closed; break the glass starts
  them over, strict (WP2-05).
- **Wrong codes count blocks too**, and from the third wrong code Touch ID
  or your Mac password is asked on every try (WP2-04).
- **The time lock only counts blocks** from the built-in servers or Go Max;
  another server is no faster than the clock (WP2-03).
- **An interrupted handover of the lock** (erasing the wallet that holds
  it) is finished on the next opening (WP1-03).
- **Go Max is locked down further:** the node's RPC needs its cookie, and
  Lock it reads from Go Max and the onion gateway only once its own helper
  holds the port (WP4-01, WP4-02, NEW-08).
- **Switches in the Keychain:** sending over Tor, Genuine node and Go Max
  settings are kept in the Keychain (WP5-01).
- **Over Tor, payments never go through the server Lock it reads from**
  (WP5-02); a Tailscale address is used only while Tailscale runs (NEW-03);
  screen capture stays hidden while a hidden view is open (WP7-01).
- **How Zecky works says what a server sees**: this Mac's internet address,
  a transparent address and which payments are looked up (WP5-03).
- **Acknowledgements** now list Arti, libfido2, libcbor, OpenSSL and URKit
  (WP6-07).
- **Engine v4.0.0-zecky.7**, from its published release file, pinned by tag
  and checksum.

## Build 25 (0.2.0, 21 Dec 2026)

Fixes from Lock it's own security review (Claude vs Zecky, round 01, report
at build 23). An internal review, not an outside audit.

- **Break the glass always asks again.** Touch ID or your Mac password, and
  your code if you set one, every time, also with "Ask again when opening
  the lock" off (WP2-01).
- **An extra wallet's words only through Settings.** "Show its words…" on
  the key ring opens Settings › Recovery phrase for that wallet: the time
  lock, your security key if you chose one for the phrase, then Touch ID
  and your code, every time (WP2-02).
- **Every erase asks again.** Erasing one wallet asks Touch ID and checks
  your code before anything is removed; a wrong code erases nothing
  (WP1-01).
- **No crash on a bad QR code.** A multi-part QR whose lengths don't fit is
  ignored (WP3-02).
- **Tor sending and the server are yours to change.** Switching "Send
  payments over Tor" off, or choosing another server, asks Touch ID (and
  your code). With a payment still waiting for Tor, Lock it warns first
  (ENG-01, WP2-06).
- **Go Max: your server while the node catches up.** After a restart or a
  long sleep, Lock it reads from your server until the node is at the tip
  again, so "Up to date" is true; then it goes back to the node.
- **Smaller fixes.** The receipt shows every digit (the usual fee reads
  0.0001 ZEC); a new wallet's starting block is never above what the clock
  allows; a crash right after creating a wallet no longer skips the backup
  step (WP7-02, WP1-02, WP1-07).
- How Zecky works says all of this where it applies.

## Build 24 (0.2.0, 19 Dec 2026)

- **Go Max serves subtree roots from a pruned node.** Zaino 0.12.0 looked
  up the old block where each note-tree part (subtree) completed; the
  pruned node no longer has those blocks (the first one is block 558,822),
  so the request failed. Lock it's engine catches that and syncs block by
  block anyway (tested 17 Dec: payments arrive), but without the subtree
  shortcut that lets a wallet far behind spend earlier. Zaino patch 0003
  sends the root and its height without that block's hash, as the Rock it
  patch did; the engine stores only the root and the height. Found by the
  Lock it Windows chat, 17 Dec 2026 (there the failure stopped sync, so on
  Windows it is a bug fix).
- **Zakura 1.10.2 and Arti 2.9.0.** Go Max runs Zakura 1.10.2 (support for
  a possible shielded-pool freeze, no freeze height set; same last block
  3,728,739 as 1.10.0). The Tor inside Lock it (Genuine node, onion servers)
  is Arti 2.9.0. Both built twice in two folders: the same files.
- **Showing the words and the viewing key wait for the time lock.** With
  the time lock on, Settings shows the 24 words or the viewing key only
  once its wait is over, as opening the lock does; Break the glass on the
  home screen is the way round it (as on Lock it Windows, audit LW-01).
- **Recent problems names the cause.** "The connection to the Zcash server
  dropped for a moment" now has the engine's own words in small type under
  it: one line, anything that looks like an address, a key or an onion name left out,
  kept only while Lock it is open. Seen 18 Dec on Go Max: short drops every
  7-40 minutes with the node at the tip and Zaino silent; the next report
  shows which call broke off.

## Build 23 (0.2.0, 17 Dec 2026, NU8 update)

- **Sending works again on NU8.** The engine moved to the NU8 releases of
  librustzcash (zcash_client_backend 0.26.0, zcash_client_sqlite 0.24.0,
  zcash_protocol 0.12.1, 17 Dec 2026): engine commit `9c06295` (branch
  `nu8`), Mac library `df7b546a…`, header unchanged. It signs for NU8
  (0x42E13092) from block 3,685,000; the self-test and About check it.
  Go Max's Zaino served all 11 blocks of a range at the tip past NU8
  (grpcurl, 17 Dec), and Lock it moved to the node by itself.
  All 139 engine tests pass on the owner's Mac. Tested on Mainnet after
  NU8 (17 Dec): synced past 3,685,000, sent 0.001 ZEC and it confirmed.
- **The wallet database upgrades once, one way,** on the first start
  (zcash_client_sqlite 0.24). Build 22 and older cannot open it afterwards;
  the 24 words restore it in any version.
- **NU8 in the app:** the network card says "NU8 since block 3,685,000";
  How Zecky works says Lock it runs on NU8 (the old "if the network
  upgrades to NU8 before Lock it is updated" text is gone).
- Not in this build: post-quantum transparent addresses (Bonsai). Lock it
  does not create them; the engine treats only legacy transparent
  receivers as addresses.
- **Go Max wallet server: Zaino 0.12.0** (was Zingo Labs' `feat/nu7`
  branch at `aaf8122` with two Rock it patches). Zaino moved to Umbriel
  Systems (github.com/umbriel-sys/zaino); 0.12.0 (16 Dec 2026) knows NU8.
  The old one refused a chain past NU8 (tested 16 Dec on public testnet
  with Zakura 1.10.0: "upgrade Zaino"). Built from the release with two
  small patches of our own: 0.12.0 does not compile on macOS (a Linux-only
  cache hint, skipped on Macs; nothing read or written changes), and it
  never started serving with our node (an abandoned fork's tip that the
  node lists but no longer serves is now skipped). The two Rock it patches
  are gone. It still stores nothing and asks the node for
  every read (`indexes.set = "empty"`, through the node's JSON-RPC).
- Go Max node stays on **Zakura 1.10.0**: 1.10.1 (15 Dec) is a pre-release.
- **Acknowledgements** name Zaino 0.12.0 and Zakura 1.10.0 (they still
  said Zakura 1.9.1).
- **Reproducible helpers under Xcode 27.3:** zakurad `19c8b58a…`, zainod
  `048c3981…`, arti `9acf17fd…`, each the same file from two folders.
  zainod's build now takes the source commit's time (`SOURCE_DATE_EPOCH`):
  its mimalloc wrote the build time into the program.

## Build 22 (0.2.0, 14 Dec 2026, node update)

- **Go Max node: Zakura 1.10.0** (was 1.9.3). Its stop moves to block
  3,728,739 (about 29 Dec), so Go Max no longer stops on 15 Dec. 1.10.0
  schedules NU8 on Mainnet at block 3,685,000 (about 17 Dec, 04:15
  Amsterdam), the same height as librustzcash's zcash_protocol 0.12.0.
  Same database format as 1.9.3 (no upgrade step). Built twice in folders
  of different lengths to the same file (`b56ca072…`). Zaino unchanged:
  tested on a copy of the owner's Go Max data, it serves the wallet with
  1.10.0. Whether Zaino serves blocks after NU8 is being tested on testnet.
- **After NU8, sending waits** until Lock it's engine knows NU8 (the
  librustzcash wallet crates have no NU8 release yet). Receiving keeps
  working. The message names the block: "The Zcash network upgrades to NU8
  at block 3,685,000. …" when Go Max knows it (unit tests; on Mainnet
  only from NU8 on).

## Build 21 (0.2.0, 11 Dec 2026)

- **Go Max node: Zakura 1.9.3** (was 1.9.1). Its stop stays at block
  3,678,627 (about 15 Dec); the update that moves it follows when Zakura
  releases it. 1.9.3 brings security limits on what misbehaving peers can
  make the node hold, and moves the node's database to format 35 on the
  first start (a few minutes, no resync; one way: older versions can't open
  it). Tested 11 Dec on a copy of the owner's Go Max data and then on the
  data itself: no resync, at the tip. Zaino unchanged; it serves the wallet
  with 1.9.3's new seventh value pool (`fdldf`).
- **Go Max reconnects by itself.** If the wallet gave up while the node was
  still starting (such as during that database upgrade), it showed "Can't
  reach Go Max" until Lock it was opened again. Now, once the node is ready,
  the wallet is started on it again, at most once a minute. Nothing else is
  switched.
- **Go Max takes over again after you pick another server.** Choosing a
  server by hand while Go Max was on (for example an onion, then Default)
  left Lock it on that server until Go Max was switched off and on. Now Go
  Max takes over again within about a minute, as after a start. An onion
  you choose still stays.
- **Onion servers fail closed.** If Lock it's Tor gateway cannot start, an
  onion server is not reached at all, instead of its name being handed to
  macOS. Engine commit 39a0715, shown in About.
- **Reproducible in other folders.** Before, the build folder's path length
  changed 48 bytes of Zakura, Zaino and Arti (the program's ID set by Apple's
  linker, and its signature), so a rebuild in another folder did not match.
  The build now sets that ID from the program's own content. Tested on the
  owner's Mac: zakurad in five folders of different lengths, zainod and arti
  in two, the same file each time. Another user name or another Mac: not
  tried yet. See docs/REPRODUCIBLE_BUILDS.md.
- **Onion servers work** (GitHub #40). Pick a .onion server and Lock it
  starts its own Tor gateway (Arti 2.8) on this Mac, only while that
  server is chosen; the wallet reads the chain through it. Go Max does not
  replace an onion you picked. Sync shows "Tor, onion service". Slower
  than a direct server and the first connection can take a moment.
  Tested with a test onion and Cake's onion: about 3 seconds per 1,000
  blocks (direct: about 0.4).
- **Ready for NU8.** When the network upgrades to NU8 and this build
  doesn't know it yet, sending stops with: "The Zcash network upgrades to
  NU8. Sending waits for a Zecky update. Your Zcash is safe and receiving
  keeps working. Nothing was sent." With Go Max, the block number is added
  once the node knows it (unit tests only; no NU8 height on Mainnet yet).
  Tested on Zakura's NU8 test network (Bonsai) with a separate testnet
  build that does not ship: it stayed up to date through NU8 blocks, a
  faucet payment arrived, and sending stopped with this text.
- **Engine: block downloads stop at the server's tip.** The engine asked
  for up to 300 blocks past the tip; some servers refuse that and the
  wallet stalled at the tip (engine commit 444e384).
- Tested 10 Dec on Mainnet: Go Max up to date, sending with and without
  Tor, Seal it, genuine node check, quit and reopen.

## Build 20 (0.2.0, 8 Dec 2026, bug fix)

- **Go Max node: Zakura 1.9.1.** Its stop moves to block 3,678,627 (about
  15 Dec, 08:00 Amsterdam), so the question from build 19 no longer shows.
  The line "Node update follows" stays, with the new date. 1.9.1 has no
  NU8, no database change (no migration, no resync) and a new mempool
  setting that Go Max leaves off. Built with Sprout, twice in two folders:
  same file (`9bf5a7e2…`). Zaino and arti unchanged.
- **The status line says "Go Max"** when Lock it reads from the node on
  this Mac (it said "Rock it · this Mac", from when Go Max was called
  Rock it pruned). Your Rock it at home keeps its own name.

## Build 19 (0.2.0, 7 Dec 2026, bug fix)

- **Go Max before the node's stop.** Zakura 1.9.0 stops at block 3,660,343
  (about 10 Dec). Two days before (from block 3,653,431) Lock it asks once:
  may it read from a public server until the node update (that server sees
  this Mac's internet address; payments still leave over Tor), or should Go
  Max pause? If allowed, it moves about an hour before the stop (from block
  3,660,199), also right after the Mac wakes past that point; the status
  line says "Using a public server until your node update". Once the
  updated node runs and has caught up, Lock it goes back to it by itself.
  Not allowed: Go Max pauses at the stop and the wallet stays viewable.
  Never switched without an answer. Tested 7 Dec on one Mac with a test
  stop height: the question opened 6,900 blocks before it; with Allow,
  Lock it switched 140 blocks before it and stayed there; the answer was
  remembered on the next start; without the test height it went back to
  the node. Going back after a real node update: needs check on the day
  Zakura's next version is out.

## Build 18 (0.2.0, 5 Dec 2026)

- **Pay several recipients in one transaction.** Up to 50, all of them or
  none: Send › Several recipients, or Settings › Business › Pay several
  recipients. Type the rows, pick names from the address book, paste many
  addresses at once, set the same amount for each, or import a list (one
  payment per line: address, amount in ZEC, note). Every row is checked;
  the receipt shows each one, exact to the zat, before anything is sent.
  A ZIP-321 request for several recipients (address.2, amount.2, …), which
  build 17 refused, now opens the same screen and is paid in full or not at
  all. Tested on Mainnet: 3 recipients, and 10 recipients to another
  Zecky wallet, each in one transaction with every note intact; a long
  receipt scrolls in a fixed space so its buttons stay on screen.
- **Activity:** such a payment is one line ("Sent to 3 recipients") that
  opens to every recipient with amount and note; the CSV export has a row
  for each, with the fee on the first.
- **OpenSSL 3.5.10** (security release of 1 Dec 2026, 13 fixes, all rated
  Low) in the YubiKey libraries. Lock it only uses OpenSSL's libcrypto for
  the 25th word on a YubiKey, not its TLS, QUIC, CMS or SIV parts, where the
  fixes are. Rebuilt twice on the owner's Mac to the same libcrypto
  (`build-helpers.sh all`: all six SAME, 0 of 2,120 objects different);
  libfido2 and libcbor are unchanged. Tested with a YubiKey: PIN check and
  reading the 25th word.
- **Keys to the lock:** the texts now say that the security key is asked
  before each payment (not when the lock opens), and how to add a backup
  key: first a key you already added, then the new one. The 25th word on a
  YubiKey is now tested with two keys: copied to a spare, restored with
  only the spare.
- **Go Max:** the line about the node's coming stop now says what happens:
  "Node update follows. Zakura's next version is expected before Dec 10;
  Lock it will update your node when it's out." Zakura 1.9.0 stops at
  block 3,660,343 (about 10 Dec); the update ships the day it is out.
- **Settings › Business** is a calm list: Pay several recipients, Watch a
  wallet, Viewing key, Bookkeeping, each on its own page.

## Build 17 (0.2.0, 30 Nov 2026)

- **The value of your balance, also over Tor.** CoinGecko alone often
  refused requests from Tor (it allows a few calls per minute per address,
  and a Tor exit is shared), so no value showed with Tor sending on. Now,
  about every 15 minutes, Lock it asks two of CoinPaprika, Kraken, Coinbase
  and CoinGecko, picked at random, and shows a price only when they agree
  within 2%; a third decides a disagreement. The last agreed price stays,
  also after a restart, with a muted age once it is older than an hour; no
  error texts. Every Lock it asks the same question (all currencies), over
  Tor while Tor sending is on. Settings › Display says which two agreed and
  when. Spec: docs/PRICE.md, shared with Lock it Windows.
  The main cause was in Lock it itself: the engine's HTTP over Tor answers
  only once it is switched on, and Lock it never did. Since 22 Nov every
  price request over Tor was refused inside Lock it; nothing was sent in the
  clear. Now it is switched on before the first price over Tor (only for
  these requests; chain reading and sending are unchanged).
- **Go Max's helpers from public source, with a written build (issue
  #10).** zakurad, zainod and arti are now built by
  `scripts/build-helpers.sh` from a fixed source and Rust version, with
  every local path replaced, so anyone can rebuild them and compare with
  the pins. On the owner's Mac, builds in different folders gave the same
  file, and that file is what Lock it pins and runs; a second Mac is still
  to confirm it (`build-helpers.sh all`). The two Zaino patches are in this repository
  (`GoMax/zaino-patches/`). Same versions as build 16; only how they are
  built changed.
- **A calmer Go Max page.** The switch and how it is doing first, then
  one line with peers and disk use, the private line, and the node version
  as a muted line (gold only in its last three days). The rest is one click
  away: Data use, This computer, Genuine node, How Go Max works (now the Go
  Max chapter of How Zecky works, one text instead of two) and the logs.
- **Genuine node has its own page**, with one switch to answer checks,
  "Answer checks", for this Mac and over Tor together. "Other nodes" says plainly how a node is
  added ("None yet. Check a node by its address…"), and the block to ask
  for is labelled "block (optional)".
- **Genuine node (issue #9):** "Check another node" accepts an answer from
  another app ID only when its code is exactly this Lock it's code, and then
  says "same code, other signer". verify_statement.py refuses to run without
  --reference, --cdhash or --app-id.
- **Data use** no longer shows "Removed after check 0 MB" on a node that
  still keeps everything it downloaded.

## Build 16 (0.2.0, 29 Nov 2026)

- **Go Max runs Zakura 1.9.0.** Its node now follows the chain up to block
  3,660,343, about 10 Dec (1.8.9 stopped at 3,643,309, about 5 Dec). Your
  node's data carries over: on our test Mac it opened, moved to Zakura's new
  database format and caught up without starting again. The move is one
  way: an older Lock it cannot open that data again.
- **Private as before.** Zakura 1.9.0 brings a new peer-to-peer protocol
  (post-quantum handshake, QUIC). On Mainnet it stays off by default, and Go
  Max keeps the long-standing protocol: nothing new listens, everything stays
  on this Mac (127.0.0.1), nobody can connect in.
- **A further node update for NU 7.1 follows in December.**
- Genuine node: plain words when Tor closes before the other node answers.
- Under the hood: Zaino unchanged (feat/nu7 `aaf8122` + the two patches);
  checked against 1.9.0's RPC. zakurad fingerprints updated.

## Build 15 (0.2.0, 27 Nov 2026)

- **An optional 25th word.** When you create or add a wallet: "No", "Yes,
  type my own", or "Yes, with a YubiKey". With a 25th word, the 24 words
  alone open a different, empty wallet. It is the standard BIP39 passphrase:
  restoring in Cake Wallet with the same words and 25th word gave the same
  wallet. Restore asks "Does this wallet have a 25th word?".
- **The 25th word on a YubiKey.** Lock it makes it (6 words), you write it
  on paper and type words 2 and 5 back, then a locked copy goes on the key,
  behind its PIN, and is read back before the wallet is made. Restore with
  the 24 words plus the key, its PIN and a touch, or with the paper alone.
  Tested on a YubiKey 5 (firmware 5.7.1); a second key not yet.
- **Settings › Security › YubiKey**: set a first PIN on a key, check which
  25th words a key holds, copy one to a spare key, remove one from a key.
- **The 25th word is shown behind the lock**, under the 24 words, wherever
  the 24 words are shown.
- **How Zecky works** has a chapter on the 25th word.
- The Go Max button no longer shows the coming node stop: there is nothing
  to do. The Go Max page still says it.
- Under the hood: libfido2 1.17.0, libcbor 0.14.1 and OpenSSL 3.5.9, built
  from pinned sources by `scripts/build-fido.sh` and checked against
  `FIDO/lib.sha256` on every build. The sandbox now allows USB, for the key.
  The open format of the copy on the key is in `docs/passphrase.md`.

## Build 14 (0.2.0, 25 Nov 2026)

- **Keystone and Cupcake as signing devices.** Pair either one over QR
  codes; the keys stay on the device, Lock it writes the payment and the
  device signs it. Keystone needs its Cypherpunk firmware (Connect Software
  Wallet). The wallet's name says which device signs.
- **Pairing asks once: a new wallet, or one that already holds Zcash?** A new
  one is ready in seconds. For a used one, give the month it was first used,
  or "I don't know" (Keystone from December 2024, Cupcake from NU7), and its
  older payments fill in.
- **Watch a wallet from its viewing key.** "+" › Watch a wallet: paste or
  scan a `uview1…` key, name it, say since when it is used. Lock it shows
  its balance, payments and memos and can never spend from it. Receive shows
  its shielded address.
- **Export CSV** from Activity or Settings › Business: date (local time with
  its offset), direction, description, amount (what the receiver got), fee,
  status, block, memo and transaction ID. A memo never runs as a spreadsheet
  formula.
- **Settings › Business**: the watch-only wallets, your viewing key as text
  and QR code (after your keys, hidden from screenshots), and the export.
- **Sync stays honest while older blocks are checked.** Adding a wallet with
  an older start no longer holds up sending: each wallet can send once its
  own blocks are checked. Its balance says "may grow" meanwhile, the export
  says it may miss payments, and Sync shows the time left for older blocks.
  A pairing past the newest built-in checkpoint takes the server's exact
  tree state (engine `1aba422`), so it is ready in seconds.
- **Messages only for new payments.** Old payments found while checking
  older blocks go to Activity quietly; a payment that came while the Mac
  slept still gets its message. A watch-only wallet's message says
  "Received".
- **Removing a wallet asks for Touch ID or your code**, as showing its words
  does.
- **The value in your currency comes back over Tor**: the price retries
  patiently instead of staying empty.
- **Receive**: the code stays in place between Shielded and Transparent.
- **Camera**: Settings › Security shows whether Lock it may use it, with a
  link to System Settings. The permission text is plain.
- **Go Max**: the button on the home screen follows the switch (coin right
  while on). Tested: at the node's last block Lock it stops it, keeps its
  data and asks before reading from a public server.

## Earlier builds

- One lock for all wallets, now said plainly: the time lock and the keys to
  the lock apply to every wallet on this Mac (Settings says so), and with more
  than one wallet the "Really open the lock?" and time lock prompts name the
  wallet the lock opens for. (Tester feedback, 13 Nov.)
- Send, with more than one wallet behind the lock: the paying wallet is named
  under the amount ("… available in Donations"), as the first line of the
  receipt ("From", in gold) and on the button ("Send 0.01 ZEC from
  Donations"). With one wallet nothing changes. (Tester feedback, 13 Nov.)
- Go Max: during the first check of history the page no longer says "needs an
  update" weeks early. The node's own guess of the network height is only used
  once it is close to the newest block.
- Go Max: when the node stops while starting, the page shows one calm line
  ("Your wallet is fine"), a "Try again" button that waits half a minute and
  starts the node again, and "Still not working?" with the next steps.
- Wallets out of sight: right-click a wallet on the home screen and choose
  "Keep out of sight". It leaves the row and keeps syncing and receiving. A
  small gold star appears next to "+": click it to show those wallets again,
  click it once more to put them away. The main wallet always stays. This is
  tidiness, not secrecy: the star is there for anyone at the unlocked Mac,
  and a payment to a wallet out of sight shows only when you look at it.
- Sending over Tor (first build, in testing): payments leave over Tor, each
  on its own connection, to two public servers; with Go Max the wallet
  still reads from its own node. If Tor cannot connect the payment waits
  and the Send screen says so; it is never sent another way by itself.
  With your own node you can then choose "Send through my own node".
  Settings › Network › Sending switches it off. Needs the engine's
  tor-submit commit (ef8b055).
- Go Max (first build, in testing): the GO MAX button on the home screen
  (also Settings › Go Max) runs your own pruned
  Zcash node inside Lock it on this Mac. It checks every block since Canopy
  itself (about 20 GB of disk; the first check takes most of a day and
  downloads the chain once), and when it is up to date Lock it reads the
  chain from it instead of a server. Off switches back; Remove node deletes
  its data. Nothing accepts connections from outside this Mac.
- The line under the balance says how long your Zcash has been in the lock,
  in one unit only and never as a date: "Locked since today", "Locked for 3
  days", "for 2 weeks", "for 4 months", "for 1 year". A date ("1 week on Nov
  12") was read as an unlock date. An empty lock shows no line. Every wallet
  on the key ring has its own count. Same as Lock it iPhone.
- The count starts at the first payment in after the lock was last empty.
  Sending (any size) and receiving more do not reset it; locking in, the
  Ironwood move and payments to your own address count as nothing. It is
  worked out from the wallet history, so it comes back the same after a
  restore. It waits for the first full sync, and says "Locked on this Mac"
  when the history does not reach back to the start.
- Milestones: 1 week, every month of the first year, 1 year, then every year,
  each with its own name from Locked to Legend (4 years). The gold ring fills
  towards the next one and glows softly on the day you reach it. 1 week,
  1 year and every year after also engrave a line into the medallion. No
  notifications, badges or pop-ups.
- Click the line for the holding page: the milestone path, and highlights
  (received since then, stacking pace, payments in, largest payment in,
  longest before). The first time you open it on a milestone day, that
  milestone lights up once.
- Erase this wallet, in each wallet's menu on the key ring, removes only that
  wallet: a page shows its name, balance and address start, and Erase stays
  off until you type its name. Erasing the wallet that holds the lock passes
  the lock to the next wallet with words (same code and keys, checked before
  anything is removed). "This Mac" can be renamed. Settings now says plainly
  "Erase everything on this Mac".
- New wallets: the words show with a click and hide after 2 minutes; three
  words are asked back before the wallet is added. Key ring chips can be
  moved left or right.
- Sync details: the ring counts every block since the wallet birthday, so
  after a night closed it starts near the top (for example 99.6%) and moves
  to 100% instead of jumping from 0. One decimal, gliding between readings
  (not with Reduce Motion), 100% only when up to date, and the line under it
  says how many new blocks are left. The status line uses the same number.
- Engine v4.0.0-zecky.5: current checkpoints, so a new wallet (new,
  restored or Seal it) starts checking near its birthday instead of months
  of older blocks.
- Network: your own server is remembered when you switch to a public one.
- Send: "Fee included" works on a whole balance; the engine's not-enough
  message is shown in plain words.
- Seal it uses the same Send screen as the lock, with the address book;
  Send Zcash and Receive open the right part; amounts are read safely.
- "Receiving +… ›" shows for every wallet; the "still on its way" note on
  the Send screen clears by itself.
