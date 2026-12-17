# Build list: what is still open

Updated 17 Dec 2026, with build 23 in progress. Built and tested items leave the list;
what changed per build is in [CHANGELOG.md](CHANGELOG.md).

## December

- **NU8 is live on Mainnet since block 3,685,000 (17 Dec, early morning).**
  Seen on the owner's Mac, build 22: the safety net works on Mainnet. The
  engine passed the NU8 branch check and scanned the batch across NU8
  (3,684,924–3,685,024) without errors; Lock it is up to date on
  eu.zec.rocks. zec.rocks and eu.zec.rocks run lightwalletd 0.7.0 on Zebra
  8.0.0, branch `42e13092`; both served blocks 3,684,990–3,685,010 in
  under 0.3 s (grpcurl, 17 Dec). Go Max stopped: its Zaino refuses a chain
  past NU8 ("the light-wallet server keeps stopping"); Lock it fell back to
  the public server by itself.
  Left:
  - **Sending after NU8.** Waiting for zcash_client_backend and
    zcash_client_sqlite with NU8 (zcash_protocol 0.12.0, zcash_primitives
    0.32.0, zcash_keys 0.18.0, orchard 0.17.0 are out, 14 Dec). Then: engine
    on the final crates, a real send on Bonsai after NU8, build 23.
  - **Go Max after NU8: build 23.** Zaino 0.12.0 (umbriel-sys/zaino, tag
    `zainod-0.12.0`, 16 Dec; Zaino moved from Zingo Labs to Umbriel
    Systems) knows NU8. Settings rewritten for its layout (`kind =
    "zcash_rpc"`, `indexes.set = "empty"`). It does not compile on macOS
    as released (`fadvise`, Linux-only): our patch
    `GoMax/zaino-patches/0001-macos-drop-cache-noop.patch`. Zakura stays
    1.10.0. Left: build all three helpers twice under Xcode 27.3, new pins,
    ⌘U, Go Max on the owner's Mac past 3,685,000, Genuine node, wallet on
    its own node again. Whether more Linux-only spots follow the first:
    needs check (the compiler stopped at the first). Subtree roots ask the
    node one block hash per subtree (about 1,100): speed on Go Max needs
    check. Report the macOS build error upstream (owner posts).
  - **Stuck sync in a long-running Lock it (17 Dec).** The TestFlight copy,
    open all night, stopped at 3,684,915 with "RPC timed out before
    completing" (6:24, 7:23, 7:27, 8:26) while both servers answered fast;
    quitting and opening Lock it again cleared it. Most likely the Mac
    slept in the middle of a sync (about 03:40); not proven. Needs a look
    at the engine's block stream after sleep, and "quit and open again" as
    the first answer to a stuck report meanwhile.
  - The engine logs about 200 lines at ERROR for transparent-address
    lookups during a normal sync (Debug log, 17 Dec); sync completes. Looks
    like loud request logging, not failures: needs check.
  - NU8 phase 1 (the height from the node and a server quorum) can stay
    off: the height is now in zcash_protocol 0.12.0.
  - Engine, Mac, iPhone, Android, Windows and Rock it all need the NU8
    engine; notes sent to each chat.
- **Zakura's next stop: block 3,728,739, about 29 Dec.** 1.10.1 (15 Dec)
  is a pre-release (GitHub, checked 17 Dec): not shipped. Next node update with
  the release that moves the stop.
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
  and sending first. Its report is published with 1.0. It is not an
  outside audit.
- Polish: a first onion connection sometimes needs a second try (Tor's
  first start); the "Zcash arrived on your transparent address" alert can
  show on the lock screen with the amount and an extra OK button (since
  before build 21; needs check).

## Before 1.0 (target January 2027)

- **Zero Indexer** (Shielded Labs, v0.2.0): findings 9 Dec 2026 (a shim
  plus a hub that batches every 60 blocks; Lock it receives on a Sapling
  receiver; the Ironwood move is single-shot). Open: an Ironwood move's
  expiry against the hub's 25-minute hold (needs check). Nothing decided.

- Restore tests on another Mac, with and without Go Max.
- A notarized download from zecky.app, with signed checksums and a "how to
  verify" page, next to TestFlight.
- The engine library reproducible from pinned sources (the node programs
  are, see December).
- Before moving larger amounts: a restore of the same 24 words in another
  wallet.

## After 1.0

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
| 23 (in progress) | Zakura 1.10.0, rustc 1.100.1, rebuilt under Xcode 27.3, two folders of different length: same file `19c8b58a…` | Zaino 0.12.0 `daf93adb` + 2 patches (macOS build, side tips), rustc 1.96.0, `SOURCE_DATE_EPOCH` = commit time (mimalloc wrote the build time; without it two folders differed), two folders: same file `048c3981…` | 2.8.0, rustc 1.100.0, rebuilt, two folders: same file `9acf17fd…` | 27.3 (27C47); the 27.2 pins no longer match (owner, 17 Dec) | needs check | needs check |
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

