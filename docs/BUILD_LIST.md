# Build list: what is still open

Updated 3 Dec 2026, with build 18. Built and tested items leave the list;
what changed per build is in [CHANGELOG.md](CHANGELOG.md).

## December

- **NU8 phase 1** (ecosystem post, 6 Dec 2026: "ship the branch ID ASAP"):
  `BranchId::Nu8` (0x42E13092) with no activation height, and the height
  learned at send time from the own node plus a 2-of-3 quorum of public
  servers over Tor (allowlisted, forward-only, stateless). Findings so far:
  Nu8 is on librustzcash main (#3427, 3 Dec), not in a release (needs
  zcash_protocol 0.12 and matching crates, #3210). Zaino (our aaf8122 and
  dev) fills GetLightdInfo's upgradeName/upgradeHeight with the newest
  *active* upgrade, not the next pending one, so Zaino servers would not
  announce NU8 before it activates; the own node's getblockchaininfo lists
  pending upgrades. lightwalletd (zcash/lightwalletd main, common.go) does
  serve the next pending upgrade. Needs check: which public servers run
  which, and whether Zaino changes this. Engine, Mac, iPhone, Android and Windows.

- **Reproducible helpers** (issue #10): zakurad, zainod and arti done in
  build 17 (`scripts/build-helpers.sh`, Zaino patches in
  `GoMax/zaino-patches/`, each built at least twice in different folders,
  same file). Left: a second Mac. Plan: [REPRODUCIBLE_BUILDS.md](REPRODUCIBLE_BUILDS.md).
- **Zakura 1.9.0 rebuilt on 8 Dec gave `25319316…`, not its pin
  `51201bfa…`** (fingerprint differs too). 1.9.1 rebuilt twice the same
  day gave the same file both times. Needs check before claiming 1.9.0
  reproduced.
- **NU8 node update** (was "NU 7.1"): Lock it Mac, Lock it Windows and
  Rock it, and an engine update. Waiting for Zakura's release with NU8
  heights and for zcash_protocol 0.12. Prepared: the safety net (engine
  `cf72705`) and NU8 phase 1 behind a switch that stays off. See
  [NODE_UPDATES.md](NODE_UPDATES.md).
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

## Before 1.0 (target January 2027)

- **Look at Zero Indexer** (noted 30 Nov 2026, not read yet): described as
  "an attested front-end" that keeps a wallet's IP from being tied to what
  it sends or looks up (transaction broadcast, txid lookup). Check how it
  compares with Go Max over Tor, Genuine node and phone pairing (issue #8)
  before anything is decided. Link: https://t.co/yot1saD6Qk

- Restore tests on another Mac, with and without Go Max.
- A notarized download from zecky.app, with signed checksums and a "how to
  verify" page, next to TestFlight.
- The engine library and the two node programs reproducible from pinned
  sources.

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

## Before saying something is fixed

A standing routine, added after issues #9 and #10 (30 Nov 2026), which our
own tests had not caught:

1. Run every tool also in its bare form, without flags, as a newcomer would.
2. Test from the other side: what does another signer, another Mac or
   another wallet see? Simulate it in a test when it cannot be done for
   real.
3. Before calling a pin reproducible, rebuild it twice from the written
   steps, in two different folders, and compare.

## Build tools per release

| Build | zakurad | zainod | arti | Xcode | macOS | FIDO (cmake / perl / pkg-config) |
|---|---|---|---|---|---|---|
| 20 (8 Dec 2026) | Zakura 1.9.1, rustc 1.100.1 (`20ddd017`), `build-helpers.sh`, built twice: same file | as 17 | as 17 | 27.2 (27B52) | 27.2.1 | as 18 |
| 19 (7 Dec 2026) | as 17 | as 17 | as 17 | 27.2 (27B52) | 27.2.1 | as 18 |
| 18 (Dec 2026) | as 17 | as 17 | as 17 | 27.2 (27B52) | 27.2.1 | 4.4.5 / 5.34.1 / 3.0.11, OpenSSL 3.5.10 |
| 17 (30 Nov 2026) | Zakura 1.9.0, rustc 1.100.1 (`20ddd017`), `build-helpers.sh` | rustc 1.96.0 (`ac68faa2`), `build-helpers.sh` | 2.8.0, rustc 1.100.0 (`0ef1bc38`), `build-helpers.sh` | 27.2 (27B52) | 27.2.1 | 4.4.5 / 5.34.1 / 3.0.11 |
| 16 (29 Nov 2026) | Zakura 1.9.0, rustc 1.100.1 (`20ddd017`) | rustc 1.96.0 (`ac68faa2`) | 2.8.0, rustc 1.100.0 (`0ef1bc38`) | 27.2 (27B52) | 27.2.1 | 4.4.5 / 5.34.1 / 3.0.11 |

Read from the shipped files (rustc commit hashes in the binaries) and the
owner's Mac on 30 Nov 2026; the pinned FIDO libraries were rebuilt
identically with these versions that day.

