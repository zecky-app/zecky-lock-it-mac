# Build list: what is still open

Updated 17 Dec 2026, with build 23. Built and tested items leave the list;
what changed per build is in [CHANGELOG.md](CHANGELOG.md).

## December

- **NU8: done in build 23 (17 Dec 2026, commit `1c711d4`, TestFlight).**
  Engine on the librustzcash NU8 releases (zecky-engine branch `nu8`,
  `9c06295`, 139 tests green): synced past 3,685,000 and a 0.001 ZEC send
  confirmed on Mainnet. Go Max on Zaino 0.12.0 with two patches (macOS
  build; side tips) and Zakura 1.10.0: Lock it reads from its own node
  again, Genuine node on. Left:
  - **Stuck sync in a long-running Lock it (17 Dec, build 22).** Open all
    night, it stopped at 3,684,915 with "RPC timed out before completing"
    (6:24, 7:23, 7:27, 8:26) while zec.rocks and eu.zec.rocks served the
    same blocks in under 0.3 s; quitting and opening Lock it cleared it.
    Most likely the Mac slept in the middle of a sync (about 03:40); not
    proven. Look at the engine's block stream after sleep. Meanwhile "quit
    and open again" is the first answer to a stuck report.
  - **Fixed for build 25 (commit `ee795b5`, 21 Dec, checked by hand): "Up
    to date" while Go Max catches up (19 Dec).** After
    a restart with Go Max on, Lock it stays on the node while the node
    catches up (it was a day behind) and says "Up to date · Go Max" until
    the node is at the tip; new payments show late. How Zecky works says
    "Until the node is up to date, Lock it keeps using your server": only
    true for older blocks (`GoMaxNode.swift:984-992`). Fix: while catching
    up, read from the server, back to the node once ready. In every build
    with Go Max; nothing is lost.
  - **Connection dropped while on Go Max (18 Dec, build 23).** Short drops
    every 7-40 minutes (6:55, 7:06, 7:09, 7:44, 8:23, 8:30) and one
    GetInfo timeout (7:42); each recovered by itself. Mac awake (Zakura
    logged every minute), node at the tip on NU8, Zaino silent (no warning,
    no restart). Cause hidden: "dropped" covers several engine errors
    (`SyncView.swift:34-38`). Build 24: show the engine's own words in
    small text under that line in Recent problems (no addresses). Patch
    0003 may also affect it: if the drops stop with build 24, say so.
    First words seen (Debug build 24, 11:24): `serviceFetchUTXOsFailed …
    unavailable (14): Transport became inactive`: the connection closed
    during the transparent-coins call. Zaino logged nothing and did not
    restart; the same call answers in 0.03-0.07 s by hand (three tries), so
    "slow call misses the engine's 10 s keep-alive ping" is not shown.
    Collect a few more drops with their words before changing anything.
  - **ERROR lines in the engine log:** about 200 for transparent-address
    lookups during a normal sync (Debug log, 17 Dec, build 22's engine);
    sync completes. Looks like loud request logging, not failures: needs
    check on the NU8 engine too.
  - **Report both Zaino patches to Umbriel Systems** (owner posts): the
    macOS build error (`fadvise`) and the unserved side tip
    (`seed_side_tips`). Drop each patch once a release has its fix.
  - **Go Max subtree roots: in build 24 (18 Dec).** Zaino patch 0003; zainod
    rebuilt twice, same file `86cf88de…`, pinned.
  - **Engine docs and release:** ZECKY.md NU8 section (still says
    "Planned"), tag `v4.0.0-zecky.6` and its SwiftPM release file, then
    `Package.swift`'s checksum and `docs/ENGINE.md` here. Until then
    LocalPackages holds the `nu8` build, pinned by `check-engine.sh`.
  - **The other apps need the NU8 engine:** Lock it iPhone and Android
    (Onwards), Rock it, Lock it Windows (handover sent 17 Dec).
  - NU8 phase 1 (height quorum) stays off: the engine knows NU8 now.
  - Post-quantum transparent addresses (Bonsai, ZIP 333): not built in;
    a later feature.
- **Zakura's next stop: block 3,773,636, around 11 Jan 2027.** Lock it runs
  1.11.1 (stable 1 Jan 2027, commit `283392b4`) from build 27; build 26 ran
  1.11.0 (stop 3,752,904, around 5 Jan); builds 24 and 25 ran 1.10.2 (stop
  3,728,739, around 29 Dec). 1.10.3 was a pre-release only. 1.11.1 upgrades
  the database in place to format 35.1.0, without checking history again.
- **Reproducible helpers** (issue #10): zakurad, zainod and arti. Found and
  fixed 11 Dec: Apple's linker put the build folder's path length into the
  program's ID (LC_UUID), so a rebuild in another folder differed by 48
  bytes; `scripts/fix-uuid.py` now sets that ID from the program's content.
  zakurad 1.9.3 same file in five folders, 1.10.0 in two; zainod and arti in
  two. Left: another user name and a second Mac. The 8 Dec mismatch of
  Zakura 1.9.0 (`25319316…` vs pin `51201bfa…`) fits this cause (pin built
  in a folder of another length); not re-run.
  See [REPRODUCIBLE_BUILDS.md](REPRODUCIBLE_BUILDS.md).
- **The 25th word on a YubiKey: announcement**, now that it is tested with
  two keys (owner, Dec 2026: copied to a spare, restored with only the
  spare): the open spec repo for other wallets and the forum post
  ([passphrase.md](passphrase.md)). Calm, no "first".
- **Windows: the 25th word and the YubiKey.** The typed 25th word as on Mac.
  For the copy on the key, first research a route: libfido2's Windows Hello
  path has no largeBlob. Same open format v1 as Mac.
- **Internal security review, round 1**: one work package at a time, keys
  and sending first. Its report is published with 0.6.0. It is not an
  outside audit.
  - **Mac, report at build 23 (17 Dec): all six P1 rows fixed for build 25**
    (21 Dec, 172 tests green): WP2-01 `cf7678c`, WP2-02 `0780437`, WP1-01
    `3f4b6c3`, WP3-02 `e686768`, ENG-01 + WP2-06 (Tor switch) `eaced0c`,
    NEW-01 written down `07ca77c`. Also four small P2 rows: WP2-06 (server)
    `a9969ed`, WP1-07 `c5d80b5`, WP7-02 `72da6fe`, WP1-02 `df076f4`.
  - Left from that report: the other P2 rows (WP2-03, WP2-04, WP2-05,
    WP1-03, WP4-01, WP4-02 + NEW-08, WP5-01, WP5-02, WP7-01, NEW-02,
    NEW-03, WP6-01, WP6-02 + NEW-05) and P3; see `Zecky review/round-01/
    mac/build-23/fix-list.md`.
- Polish: a first onion connection sometimes needs a second try (Tor's
  first start); the "Zcash arrived on your transparent address" alert can
  show on the lock screen with the amount and an extra OK button (since
  before build 21; needs check).

## Before 0.6.0 (target January 2027)

0.6.0 is a public, notarized download from zecky.app, next to TestFlight.
(1 Jan 2027: 0.6.0 reached TestFlight only, as build 26 on 23 Dec 2026;
notarization is still blocked at Apple. The public download comes with the
first notarized build, now 0.6.1 build 27.)
From 0.6.0 all Zecky apps share one version number, released and fixed
together (Lock it Mac, Lock it Windows, Rock it Umbrel, Rock it iPhone);
Go Max runs Zakura 1.11.0 (stable 23 Dec 2026, stop 3,752,904, about 5 Jan).
What it needs (owner, 21 Dec 2026), and nothing more:

1. **Hand checks:** a restore on another Mac, with and without Go Max; the
   same 24 words restored in another wallet; three wrong codes (WP2-04);
   erasing the wallet that holds the lock with two wallets (WP1-03).
2. **Acknowledgements** complete for what ships outside TestFlight: Arti,
   libfido2, libcbor, OpenSSL and URKit's fountain code (WP6-07).
3. **Wording:** How Zecky works says what a server can see, not "never your
   balance" (WP5-03).
4. **A published engine:** the zecky.6 release file on GitHub, with
   `Package.swift` and its checksum pointing at it instead of LocalPackages.
5. **The download:** notarized app, signed checksums, a short "how to
   verify" page on zecky.app, and a BLAKE3-bound release tag (as git-bolt's
   own tags) with one line on that page on how to check it.
6. **The review report** of round 1, read through for publishing (no
   addresses, onion names or other private details), published with 0.6.0.
7. At release time: the stable Zakura that moves the stop past 3,728,739:
   1.11.0 (stop 3,752,904), in the build from 23 Dec 2026.

Not needed for 0.6.0 (owner, 21 Dec 2026): NEW-01 steps 2–4 (no next upgrade
has a branch ID yet), the engine reproducible from source, the other P3
wording rows, NEW-04, Zero Indexer, the YubiKey announcement, Windows' 25th
word, the other apps on NU8, the polish items. The occasional connection
drop ("Transport became inactive") stays open; the wallet recovers by itself.

## After 0.6.0

- **The next network upgrade: how the safety net works (audit NEW-01,
  21 Dec 2026, no code yet).** Today the engine's safety net knows
  one branch ID only, NU8's (`ZeckyNextUpgrade.swift`, `decide`). Since
  build 23 the engine builds NU8 itself, so that net no longer fires. At an
  upgrade this engine does not know, every server on the new branch gives
  "mismatch" and syncing stops completely (`ValidateServerAction.swift`):
  safe for funds, but receiving stops too.
  Decision (21 Dec 2026):
  1. First choice: the Lock it build with the engine for that upgrade ships
     before activation, as with NU8 (build 23 on activation day).
  2. Once the upgrade has a published branch ID and height, the net is
     moved to it (replacing NU8's, still one named ID only, forward only):
     syncing and receiving go on, sending pauses with the upgrade's name in
     the text.
  3. Never "accept any unknown branch": an unknown branch keeps stopping.
  4. The NU8 phase 1 height check (`NU8Check`, off) gets the same name
     change, or is removed with step 2.
  The NU8 text "receiving keeps working" stays true only with step 1 or 2.

- **B: an erased wallet's older-block check keeps running (found 23 Dec
  2026, test account).** A wallet restored from a year started a check from
  block 3,172,501; erasing it left that check in the engine's scan queue,
  for no wallet. The queue is the Rust engine's, shared by all wallets, so
  the fix is an engine function ("drop ranges below the oldest birthday
  still on this Mac") through the FFI, never a write from Swift. With the
  next engine release (the next Zakura). Meanwhile harmless since 775a227:
  on a server the leftover check ends in minutes, and with "Stay on my
  node" the home screen says "Older blocks need a server".

- **Zero Indexer** (Shielded Labs, v0.2.0): findings 9 Dec 2026 (a shim
  plus a hub that batches every 60 blocks; Lock it receives on a Sapling
  receiver; the Ironwood move is single-shot). Open: an Ironwood move's
  expiry against the hub's 25-minute hold (needs check). Nothing decided.

- **Time capsule (idea, parked 17 Dec 2026).** Preferred: a capsule
  wallet, "watch now, spend later": the recipient gets the viewing key now,
  the 24 words stay sealed until a date (paper, Shamir 2 of 3, or drand
  time-lock encryption, experimental). Survives network upgrades because
  the capsule is the key, not a transaction. Also: a scheduled send (Lock
  it builds and signs on the date). Not a pre-signed transaction: it breaks
  at the next network upgrade. Aim at a date by the chain's own block time,
  never at a computed height. Needs check before anything: CHECKLOCKTIMEVERIFY
  in Zcash, drand ciphertext size in a 512-byte memo, drand's long-term
  guarantee, old pools after years (migration on opening).
- **Coinholder voting** (parked 3 Dec 2026; no vote open, the NU 7.1 poll
  closed 1 Dec): before the next vote, 1) check how voting works (balance
  proof only, or signing with the spending key), 2) bring the official
  voting code back into the engine with its own review, 3) new engine
  release and fingerprints, 4) a screen of its own, never mixed with
  sending.
- Payment requests with a memo and a payment link; Lock it behind a payment
  service (CipherPay, BTCPay Server).
- More signing devices that sign over QR codes.
- **Go Max as the server for phone wallets** (Zodl, Vizor, Cake, Zingo;
  findings 14 Dec). Tailscale first, as Rock it's Private address (all four
  wallets work with Rock it): a guide page with the one `tailscale serve`
  command, the address with copy and QR, never `tailscale funnel`. Onion
  optional, a second onion service of its own (not the Genuine node
  address), off by default, for wallets that accept an onion (needs check
  per wallet). Only Zaino's wallet port. Lines: "Your phone can sync
  through Go Max while this Mac is awake and Lock it is open." Older
  birthdays: sync once with a public server, then switch to Go Max.
  Payments the phone sends leave from the home IP through the node.
- **How much of the chain Go Max keeps**, chosen by the owner (like
  Bitcoin Core on Umbrel): from about a month to everything, with "wallets
  with a birthday after <date> can restore". Measure first: whether Zakura
  fetches old blocks again when the window grows, disk per month, and the
  size of a Zaino compact-block store instead.

## Before saying something is fixed

A standing routine, added after issues #9 and #10 (30 Nov 2026), which our
own tests had not caught:

1. Run every tool also in its bare form, without flags, as a newcomer would.
2. Test from the other side: what does another signer, another Mac or
   another wallet see? Simulate it in a test when it cannot be done for
   real.
3. Before calling a pin reproducible, rebuild it twice from the written
   steps, in two new folders whose paths differ in length, and compare.

## Build tools per release

| Build | zakurad | zainod | arti | Xcode | macOS | FIDO (cmake / perl / pkg-config) |
|---|---|---|---|---|---|---|
| 27 (1 Jan 2027, 0.6.1) | Zakura 1.11.1 `283392b4`, rustc 1.100.1, two folders (`~/zecky-build-27a`, `-27b`): same file `12d1197e…` | as 24 | as 24 | 27.3 (27C47) | 27.3.1 (26C91) | needs check |
| 26 (23 Dec 2026, 0.6.0) | Zakura 1.11.0 `5f141638`, rustc 1.100.1, two folders (`~/zecky-build-26a`, `-26b`): same file `01c404ab…` | as 24 | as 24 | 27.3 (27C47) | 27.2.1 (26B131) | needs check |
| 24 (19 Dec 2026) | Zakura 1.10.2 `7df154ad`, rustc 1.100.1, two folders (`~/zecky-build-24c`, `-24d`): same file `4a480c81…` | Zaino 0.12.0 `daf93adb` + 3 patches (macOS build, side tips, subtree roots), rustc 1.96.0, `SOURCE_DATE_EPOCH` = commit time, two folders (`~/zecky-build-24a`, `-24b`): same file `86cf88de…` | 2.9.0 (crates.io, sha256 `b82ab070…`), rustc 1.100.0, two folders (`~/zecky-build-24e`, `-24f`): same file `bc7271ca…` | 27.3 (27C47) | needs check | needs check |
| 23 (17 Dec 2026) | Zakura 1.10.0, rustc 1.100.1, rebuilt under Xcode 27.3, two folders of different length: same file `19c8b58a…` | Zaino 0.12.0 `daf93adb` + 2 patches (macOS build, side tips), rustc 1.96.0, `SOURCE_DATE_EPOCH` = commit time (mimalloc wrote the build time; without it two folders differed), two folders: same file `048c3981…` | 2.8.0, rustc 1.100.0, rebuilt, two folders: same file `9acf17fd…` | 27.3 (27C47); the 27.2 pins no longer match (owner, 17 Dec) | needs check | needs check |
| 22 (14 Dec 2026) | Zakura 1.10.0, rustc 1.100.1 (`20ddd017`), `build-helpers.sh` with fix-uuid, two folders of different length: same file `b56ca072…` | as 21 | as 21 | 27.2 (27B52) | 27.2.1 | as 18 |
| 21 (11 Dec 2026) | Zakura 1.9.3, rustc 1.100.1 (`20ddd017`), `build-helpers.sh` with fix-uuid, same file in five folders `9c2f2e5b…` | rebuilt with fix-uuid, two folders: `99700add…` | rebuilt with fix-uuid, two folders: `e95b62e6…` | 27.2 (27B52) | 27.2.1 | as 18 |
| 20 (8 Dec 2026) | Zakura 1.9.1, rustc 1.100.1 (`20ddd017`), `build-helpers.sh`, built twice: same file | as 17 | as 17 | 27.2 (27B52) | 27.2.1 | as 18 |
| 19 (7 Dec 2026) | as 17 | as 17 | as 17 | 27.2 (27B52) | 27.2.1 | as 18 |
| 18 (Dec 2026) | as 17 | as 17 | as 17 | 27.2 (27B52) | 27.2.1 | 4.4.5 / 5.34.1 / 3.0.11, OpenSSL 3.5.10 |
| 17 (30 Nov 2026) | Zakura 1.9.0, rustc 1.100.1 (`20ddd017`), `build-helpers.sh` | rustc 1.96.0 (`ac68faa2`), `build-helpers.sh` | 2.8.0, rustc 1.100.0 (`0ef1bc38`), `build-helpers.sh` | 27.2 (27B52) | 27.2.1 | 4.4.5 / 5.34.1 / 3.0.11 |
| 16 (29 Nov 2026) | Zakura 1.9.0, rustc 1.100.1 (`20ddd017`) | rustc 1.96.0 (`ac68faa2`) | 2.8.0, rustc 1.100.0 (`0ef1bc38`) | 27.2 (27B52) | 27.2.1 | 4.4.5 / 5.34.1 / 3.0.11 |

Read from the shipped files (rustc commit hashes in the binaries) and the
owner's Mac on 30 Nov 2026; the pinned FIDO libraries were rebuilt
identically with these versions that day.

