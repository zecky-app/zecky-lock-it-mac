# Build list: what is still open

Updated 30 Nov 2026, with build 17. Built and tested items leave the list;
what changed per build is in [CHANGELOG.md](CHANGELOG.md).

## Next (early December)

- **OpenSSL 3.5.10** (security release, due 1 Dec): rebuild libfido2,
  libcbor and OpenSSL with `scripts/build-fido.sh`, pin the new
  `FIDO/lib.sha256`, ship in the next build.

## December

- **Reproducible helpers** (issue #10): zakurad, zainod and arti done in
  build 17 (`scripts/build-helpers.sh`, Zaino patches in
  `GoMax/zaino-patches/`, each built at least twice in different folders,
  same file). Left: a second Mac. Plan: [REPRODUCIBLE_BUILDS.md](REPRODUCIBLE_BUILDS.md).
- **Go Max page, calmer** (with the NU 7.1 update): the coming stop as one
  muted line, "Data use ›" and "Genuine node ›" as rows of their own, "How Go
  Max works" as a link to the chapter instead of a second copy.
- **Engine: a Tor circuit per price source**, so two price sources in one
  round never share an exit ([PRICE.md](PRICE.md)).
- **NU 7.1 node update**, before Zakura 1.9.0's stop at block 3,660,343
  (about 10 Dec): Lock it Mac, Lock it Windows and Rock it, and an engine
  update if the upgrade needs one. Waiting for Zakura's release with the
  activation heights. See [NODE_UPDATES.md](NODE_UPDATES.md).
- **The spare YubiKey** (owner's second key on order): copy the 25th word to
  the spare, restore with the spare. Then How Zecky works says "tested with
  two keys", and only then the announcement, the open spec repo for other
  wallets and the forum post ([passphrase.md](passphrase.md)).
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
| 17 (30 Nov 2026) | Zakura 1.9.0, rustc 1.100.1 (`20ddd017`), `build-helpers.sh` | rustc 1.96.0 (`ac68faa2`), `build-helpers.sh` | 2.8.0, rustc 1.100.0 (`0ef1bc38`), `build-helpers.sh` | 27.2 (27B52) | 27.2.1 | 4.4.5 / 5.34.1 / 3.0.11 |
| 16 (29 Nov 2026) | Zakura 1.9.0, rustc 1.100.1 (`20ddd017`) | rustc 1.96.0 (`ac68faa2`) | 2.8.0, rustc 1.100.0 (`0ef1bc38`) | 27.2 (27B52) | 27.2.1 | 4.4.5 / 5.34.1 / 3.0.11 |

Read from the shipped files (rustc commit hashes in the binaries) and the
owner's Mac on 30 Nov 2026; the pinned FIDO libraries were rebuilt
identically with these versions that day.

