# Build list: what is still open

Updated 29 Nov 2026, with build 16. Built and tested items leave the list;
what changed per build is in [CHANGELOG.md](CHANGELOG.md).

## Next (early December)

- **OpenSSL 3.5.10** (security release, due 1 Dec): rebuild libfido2,
  libcbor and OpenSSL with `scripts/build-fido.sh`, pin the new
  `FIDO/lib.sha256`, ship in the next build.
- **Value over Tor.** CoinGecko answers a home IP but not over Tor (seen 29
  Nov: no value with Tor sending on, value with it off). Test which price
  sources answer over Tor (CoinPaprika, Kraken, Coinbase), add them as
  fallbacks over Tor, and say "Price not available right now" instead of
  showing nothing; an older last price shown with its age. Never in the
  clear while Tor sending is on. Flip it has the same CoinGecko limit.

## December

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

- Restore tests on another Mac, with and without Go Max.
- A notarized download from zecky.app, with signed checksums and a "how to
  verify" page, next to TestFlight.
- The engine library and the two node programs reproducible from pinned
  sources.

## After 1.0

- Payment requests with a memo and a payment link; Lock it behind a payment
  service (CipherPay, BTCPay Server).
- More signing devices that sign over QR codes.
