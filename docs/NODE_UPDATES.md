# Node updates: Zakura and Zaino across the Zecky products

Written 11 Nov 2026. Read this before changing the version of either program
in any product.

## Why this is a rhythm, not a one-time job

Every Zakura release stops following the chain at a fixed block height, about
45 days after it comes out (`EOS_PANIC_AFTER = 45` in
`crates/zakurad/src/components/sync/end_of_support.rs`). A node that is not
updated before that height halts. So a new node version is due roughly every
six weeks.

**Next stop: height 3,678,627, about 15 Dec 2026, 08:00 Amsterdam** (Zakura
v1.9.1, tag `v1.9.1`, commit `b685f9be`, 7 Dec 2026; checked 8 Dec 2026: no
NU8 in it at all, database format 32 as in 1.9.0, the new
`[mempool] reject_shielded_pools` is empty by default and Go Max leaves it
so). Lock it Mac runs v1.9.1 from build 20.

Before: height 3,660,343, about 10 Dec 2026 (Zakura v1.9.0,
`MAINNET_EOS_HEIGHT` in `crates/zakurad/src/components/sync/end_of_support.rs`,
checked 29 Nov 2026; `ESTIMATED_RELEASE_HEIGHT` 3,621,814). v1.8.5 to v1.8.9
stopped at 3,643,309 (about 5 Dec). Zakura's main moved the stop with its own
commit `4569ed0da` ("extend Mainnet support to December 10"), released in
v1.9.0. NU 7.1 (now planned as NU8) is on Zakura's main without activation heights and is not in
v1.9.0: another node update follows in December. Warnings start three days
before.

Both Lock it Mac (build 16) and Rock it (0.3.22) run v1.9.0 since 29 Nov 2026.
Next: the NU8 node update, once Zakura releases it with heights.

Not checked: whether Zaino has a stop date of its own.

## Sprout: build zakurad with `--features sprout` (17 Nov 2026)

Since v1.8.8 Zakura verifies Sprout JoinSplits only when built with the
`sprout` Cargo feature (PR #2466; v1.8.6 and v1.8.7 had it on by default,
v1.8.5 had no switch and always verified). The official Docker image of
v1.8.8 and v1.8.9 is built without it (`FEATURES="default-release-binaries"`).

A build without it only verifies pre-NU7 blocks above the last checkpoint
badly, by refusing them. With Zakura's checkpoints that range is empty on
mainnet (NU7 at 3,543,405, last checkpoint 3,565,551 in v1.8.8). But Go Max
syncs with `checkpoint_sync = false`, so it verifies every block since
Canopy itself, and a build without Sprout stops for good at the first
post-Canopy block with a Sprout JoinSplit. The error is retryable
(`SproutVerifierNotBuilt`), so the block is not recorded as invalid and a
Sprout build carries on from where it stopped.

Lock it Mac builds 9 and 10 shipped zakurad 1.8.8 without Sprout. A node
already past that point (synced with build 8 or older) is not affected.
Build 11 ships v1.8.9 with Sprout; a node stuck on build 10 carries on from
where it stopped (v1.8.8 never marks the database).

`scripts/check-sprout.sh` now refuses a zakurad without Sprout, in
`gomax-helpers.sh` and again in every Xcode build (`gomax-embed.sh`). It
looks for Zakura's Sprout Groth16 verifying key, which is compiled in only
with the feature (`GoMax/sprout-groth16.vk`, pinned by SHA-256).

v1.8.9 adds a trap (PR #2204): a build without Sprout marks the database at
the first Sprout commitments it skips, and a Sprout build then refuses that
database until its tip is past NU7 and the last checkpoint. So from v1.8.9
on, a node must have Sprout from its first block. v1.8.9 also moves the
database to format 31.0.0, which older releases cannot open.

## Versions (the one place they are written down)

| | Shipped now | Newest seen (11 Dec 2026) |
|---|---|---|
| Zakura | Lock it Mac: v1.11.1, commit `283392b4`, with `--features sprout`, from build 27 (0.6.1; stop 3,773,636, database format 35.1.0, upgraded in place; build 26: v1.11.0 `5f141638`, stop 3,752,904, database format 35; build 24 and 25: v1.10.2 `7df154ad`; builds 22 and 23: v1.10.0 `01625f5a`; build 21: v1.9.3 `99d73e90`; build 20: v1.9.1 `b685f9be`; builds 16 to 19: v1.9.0 `78aecf4b`; builds 11 to 15: v1.8.9 `23b79de`; builds 9 and 10: v1.8.8 without Sprout). Rock it: 0.3.22 (live 29 Nov 2026), official image `zakuracore/zakura:1.9.0@sha256:b866f34987aac997fcce522a91a6ab11cf92c8e5075cf64f222c648344c4d20e` (checkpoint sync, no Sprout needed); database format 32, upgraded in place on the owner's Umbrel with no resync. Before: 0.3.21 on the official 1.8.9 image | v1.10.0 (14 Dec 2026, final, NU8 on Mainnet at 3,685,000), shipped in build 22 |
| Zaino | zainod 0.12.0 (umbriel-sys/zaino, tag `zainod-0.12.0`, commit `daf93adb`, 16 Dec 2026) + one macOS build patch, from build 23 | Knows NU8 (branch `42e13092`, Mainnet 3,685,000); needs zebrad 8.0.0 or Zakura 1.10.0. Zaino moved from Zingo Labs to Umbriel Systems; Zingo Labs' own successor is Zingod |

Sources: github.com/zakura-core/zakura, github.com/umbriel-sys/zaino.

Where each product pins them:

| Product | Runs a node | Pinned in |
|---|---|---|
| Rock it (Umbrel) | yes | the Rock it repository (0.3.17 = Zakura 1.8.5) |
| Lock it Mac, Go Max | yes, bundled in the app | `GoMax/bin.sha256`, header of `scripts/gomax-helpers.sh` |
| Lock it Mac without Go Max, Lock it iPhone, Pocket | no | nothing to update; they only lose a server if they point at a node that stopped |
| Rock it iPhone | not looked at when this was written | |

Rock it and Lock it Mac ship the same two commits (exception, 16 Nov 2026: Lock it Mac build 9 took Zakura 1.8.8 before Rock it, and build 11 took 1.8.9, on the owner's call; 1.8.9 moves the database to format 31.0.0, so Rock it needs a Sprout build of its own before it follows). When this table changes,
both change, Rock it first.

## What 1.9.0 changes for Go Max (read in its code, 29 Nov 2026)

- Database format 31 → 32, one way. On the owner's Go Max data (29 Nov 2026)
  it opened, ran "old database version cleanup", caught up about 4,000
  blocks and reached the tip: no resync. Backup before: an APFS clone
  (`cp -cR`, Terminal needs Full Disk Access to read the container).
- Network: post-quantum node IDs, ML-KEM handshake, ML-DSA-signed discovery,
  v2 seeds, QUIC and the BPv1 block protocol are all part of P2P v2. On
  Mainnet the default stays `legacy` (`P2pStack::resolve`), and Go Max pins
  `p2p_stack = "legacy"`: none of it runs in Go Max. Seen with lsof: only
  127.0.0.1 listeners (8232 RPC, 8233 P2P, 8234 metrics; zainod 8137), no UDP.
- Config: every key Go Max writes still exists; the new ones are optional
  (`push_relayed_blocks` defaults to false).
- RPC for Zaino (feat/nu7 `aaf8122` + the two patches): no method removed
  (one added, `getminermeshinfo`); `getblockchaininfo` and verbose `getblock`
  gain an optional `nsmValueBalance`, which Zaino's lenient parser ignores.
  Zaino has no version check. Seen working: balance, history, "Up to date".
- Features: `sprout` unchanged. Needs Rust 1.97 or newer.
- Hash of our build (stripped by gomax-helpers): see `GoMax/bin.sha256`.

## What 1.8.9 changes for Go Max (read in its code, 17 Nov 2026)

- Database format 30 → 31: no data rewritten (`NoMigration`); Zakura renames
  `state/v30/mainnet` to `state/v31/mainnet` in place. One way: 1.8.8 cannot
  open it, so going back means a fresh sync. The data seal walks the whole
  folder, so the rename does not break it.
- Every config key Go Max writes is unchanged.
- Metrics: `zcash.net.in/out.bytes.total` unchanged. The endpoint now serves
  at most 16 connections and closes idle ones after 30 s; Lock it makes one
  short request at a time.
- RPC: `getblockchaininfo`, `getblock`, `z_gettreestate`, `getinfo` answer as
  before. `getblock`/`getblockheader` now report a state failure as -1 instead
  of "not found". Oversized blocks and transactions are refused before parsing.
- Peers: misbehaving peers are banned reliably; reconnects after a restart.
- Licenses and Rust version (1.97) unchanged.
- `getinfo` may show `"errors": "chain tip metrics channel closed"`. Harmless:
  Go Max does not switch on Zakura's health endpoint, so nothing receives
  those progress updates, and Zakura logs that once at start (same in 1.8.8).

Run on the owner's Go Max node, 17 Nov 2026: the 1.8.8 data opened under
1.8.9 without a resync, reached the tip (3,581,933, pruned, 15.9 GB), and
Lock it's own check over Tor answered Genuine ✓ with a chain fingerprint
(data seal intact after the folder rename, cross-check agreed). Sending and
receiving worked.

## What 1.8.6 changes (from its CHANGELOG, not yet run by us)

- Security: four limits on what misbehaving peers can make the node hold or occupy.
- Two fixes where header sync could shut the node down by mistake.
- RPC: admin methods refuse requests that carry a browser `Origin` header.
  Not checked against our open item (cookie on the control port).
- No mention of pruning or of the state format. Whether the synced data
  carries over is unverified until it is run.

## 1.9.2 and 1.9.3 (11 Dec 2026)

Update, same day: 1.9.3 goes into build 21 after all, on the owner's call
(security limits, and the one-way format 35 step done before the release
that moves the stop). Built in two folders to `9c2f2e5b…` (with the
LC_UUID fix, REPRODUCIBLE_BUILDS.md); the owner's Go Max data (backup
`~/zecky-gomax-backup-1.9.1-2026-12-11`) opened without a resync and
reached the tip. Found on that first start: the wallet engine gave up
("rpc timed out") while the node upgraded its database and never started
again; fixed in GoMaxNode.watchWallet. What follows was written before.


- v1.9.2 (pre-release, 10 Dec) and v1.9.3 (final, 11 Dec, 05:38 Amsterdam)
  keep the Mainnet stop at 3,678,627, the same as v1.9.1. Shipping them
  gives Go Max nothing. v1.9.2's header said "around December 13"; v1.9.3
  says "around December 15 (UTC)", which matches Lock it's own count
  (15 Dec, about 08:00 Amsterdam).
- Database format 35, one way: older nodes can't open it. The next release
  that moves the stop will almost certainly bring it: back up the owner's
  Go Max data before that day (APFS clone, as for 1.9.0).
- To check on the day of the next release (needs check, not tested):
  - Zaino and the seventh value pool (`fdldf`): tested 11 Dec 2026, fine
    for the wallet. v1.9.3 (built with Sprout, `865d26ba…`) opened an APFS
    clone of the owner's Go Max data without a resync (format 35) and lists
    `fdldf` on Mainnet. Our zainod (`aaf8122` + the two patches, ephemeral)
    on that clone, other ports: Lock it synced to the tip (3,665,910)
    through it, no problems, 0 "unknown value pool" in Zaino's log. Zaino
    only knows six pools in its own JSON-RPC `getblockchaininfo` and in its
    verbose-block conversion; neither is on the wallet's gRPC path. No
    Zaino patch needed.
  - Genuine node statements list the value pools (`AttestedStatement`):
    a new pool changes the statement, so nodes on different Zakura
    versions may stop agreeing.
  - v1.9.3 counts one fee action per 160 bytes of transparent input
    (ZIP 317 uses 150): most likely no effect on Lock it in; test it.
- Build 21: if a release that moves the stop is out by Saturday 12 Dec
  evening, it goes in; if not, build 21 ships that evening with v1.9.1 and
  the node follows in a bug-fix build when the release is out.

## Build 21: ship the day Zakura is out (written 10 Dec 2026)

Build 21 waits for the Zakura release after v1.9.1 (v1.9.1 stops at
3,678,627, about 15 Dec). It ships that day, a weekday too, and not before
Saturday 12 Dec. Everything else in it is committed beforehand: NU8 safety
net and text, NU8 phase 1 (off), onion servers (engine `cb36c5e`).

Ready before the day:
- Lock it and the engine committed, tests green (166 on 10 Dec).
- Dress rehearsal: `scripts/build-helpers.sh zakurad` on Zakura's current
  main, to see a new Rust version or Cargo feature before the day. Not a
  pin: main is not a release.
- This file's versions table up to date (done 10 Dec).

On the day, in order (the checklist below, steps 1 to 9):
1. Tag and commit of the new release, from github.com/zakura-core/zakura.
   Read its CHANGELOG for: NU8 heights (Testnet 4,726,000 is on main since
   8 Dec; a Mainnet height would make the NU8 safety net and Zaino's v7
   support matter), database format, `[mempool] reject_shielded_pools`
   (must stay empty by default: Go Max does not set it), Rust version,
   `[features]` (sprout).
2. `MAINNET_EOS_HEIGHT` from `end_of_support.rs` into
   `GoMaxSupport.releaseStopHeight` and the top of this file.
3. `COMMIT` and `RUST` in `scripts/build-helpers.sh`; two clean builds,
   both `sha256:` lines equal; `scripts/gomax-helpers.sh` to pin.
4. Run it on the owner's Go Max data: no resync, reaches the tip,
   Genuine node answers.
5. Tests, then by hand: receive; send over Tor and without; Go Max off
   and on; an onion server (Cake's) and back to Go Max; quit and reopen.
6. Acknowledgements (step 6b), About and How it works if a statement
   changed, CHANGELOG entry for build 21.
7. Build number 21, archive, `nested-code-pins.py`, TestFlight. Push only
   on the owner's "push".

Rock it: this file's rule is "Rock it first". Whether Rock it goes first
this time, or the same day, is the owner's call (open, 10 Dec 2026).

## The checklist, same every time

1. Read the CHANGELOG between the shipped and the new version. Note anything
   about pruning, the state format, RPC, config names and the stop height.
   Also compare `[features]` in `crates/zakurad/Cargo.toml` and
   `crates/zakura-consensus/Cargo.toml` between the two tags: a feature that
   leaves `default` drops out of our build without any error (Sprout, 1.8.8).
2. Read the new stop height from `end_of_support.rs`, write it at the top
   of this file, and set `GoMaxSupport.stopHeight` in `ZeckyLockIt/GoMax.swift`
   to it. Lock it's notice and its stop message follow that number.
3. Set the new commit and Rust version in `scripts/build-helpers.sh`, then
   build each program twice, in two new folders, and compare:

   ```
   scripts/build-helpers.sh zakurad ~/zecky-build-A
   scripts/build-helpers.sh zakurad ~/zecky-build-B
   ```

   (the same for zainod). Both `sha256:` lines must be equal. Then pin:
   `ZAKURAD=~/zecky-build-A/out/zakurad ZAINOD=~/zecky-build-A/out/zainod
   scripts/gomax-helpers.sh`, which also runs `check-sprout.sh`. The pin is
   of the file after `strip -S`. See
   [REPRODUCIBLE_BUILDS.md](REPRODUCIBLE_BUILDS.md).
   Rock it: build its image with `FEATURES="default-release-binaries,sprout"`
   if it syncs with `checkpoint_sync = false`.
4. Rock it on the owner's Umbrel first, with the owner's OK. Let it run for
   a few days.
5. Lock it Mac: run the new `zakurad` on the existing Go Max data. Watch for
   a resync, which would mean the data did not carry over.
6. `scripts/gomax-helpers.sh`, commit the new `GoMax/bin.sha256`, update the
   header of that script and the table above.
6b. Acknowledgements: update the version and commit in `scripts/notices.py` (go_max) and in `ZeckyLockIt/Acknowledgements.md`, and copy the new release's license files into `scripts/licenses/` if they changed. Both programs ship inside the app, so their licenses must travel with it.
7. Tests: `xcodebuild test`, then by hand: receive, send over Tor, send with
   Wi-Fi off, Go Max off and on, quit and reopen.
8. Update `SettingsView` (About, How Zecky works) if any statement changed.
9. New build number, TestFlight.

## The gap this leaves on Mac

On Umbrel an update is quick. On Mac the node is inside the app, so each node
update is an app build that has to pass TestFlight, later App Store review.
If a Zakura release is late, Go Max users can reach the stop height before
the update reaches them.

Built on 12 Nov 2026 (`GoMaxSupport`), not yet seen at a real stop:

- Two weeks of blocks before the stop: "Go Max needs an update before
  <date>" on the Go Max page and on the coin. No pop-up.
- At the stop: the programs are stopped, the node's data is kept, and the
  Go Max page opens once with the choice: the public server from before, or
  wait for the update. Lock it's server is not changed until the owner
  chooses. The choice is remembered until Go Max runs again.
- After the update Go Max starts by itself (it stays switched on) and Lock
  it goes back to the node once it is at the tip.

## Reminder

Three weeks before each stop date, check github.com/zakura-core/zakura for a
new release. For the 5 Dec 2026 stop that is 14 Nov 2026.
