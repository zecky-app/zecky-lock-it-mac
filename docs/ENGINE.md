# The Zcash engine in Lock it for Mac

Lock it does not build its own cryptography. Keys, key derivation, proofs,
signatures and transaction building all come from the official Zcash core,
**librustzcash**, published by the Zcash developers. Lock it's own code only
connects to it.

| Part | Version | Source |
| --- | --- | --- |
| Zcash core (librustzcash crates) | NU8 releases: zcash_protocol 0.12.1, zcash_primitives 0.32.1, zcash_client_backend 0.26.0, zcash_client_sqlite 0.24.0, zcash_keys 0.18.1, zcash_address 0.15.1, orchard 0.17, sapling-crypto 0.10, pczt 0.11 | crates.io, pinned with checksums in the engine's Cargo.lock |
| Engine (libzcashlc + zcashlc.h) | Zecky engine **v4.0.0-zecky.7**, commit `8648c49` (branch `nu8`, signed tag; code of zecky.6, `9c06295`) | zecky-engine: the official zcash-swift-wallet-sdk 4.0.0 FFI, adapted to the NU8 crates; Swift-only additions for Tor sending, onion servers and the upgrade safety net (below) |
| Swift SDK (ZcashLightClientKit) | 4.0.0, from the same tag | the same repository, `Sources/` |
| Swift networking (gRPC-Swift, SwiftNIO, NIO-SSL, NIO-HTTP2, SQLite.swift) | exact versions in `Package.resolved` (committed) | Swift Package Manager |

Upgrades built into the engine: NU7 at mainnet height 3,543,405 (branch ID
`0x77190AD9`, 25-second blocks, ZIP 218) and NU8 at 3,685,000 (branch ID
`0x42E13092`). NU8 does not change the block spacing.

## How it gets into the app

The Xcode project uses the engine as a local Swift package at
`~/Documents/ZeckyEngine/zecky-engine` (next to this repository), checked
out at tag `v4.0.0-zecky.7` (commit `8648c49`, branch `nu8`): the code of
`v4.0.0-zecky.6` (`9c06295`) with `Package.swift` naming its release file.

SwiftPM downloads `libzcashlc-swiftpm.xcframework.zip` from that GitHub
release and refuses it unless its SHA-256 is the one `Package.swift` pins
(`3e5abc49…`). The engine folder must have no `LocalPackages`: SwiftPM
would use it instead. `scripts/check-engine.sh` checks the commit, the tag,
the URL and checksum in `Package.swift`, that `LocalPackages` is absent,
and the unpacked Mac library and header byte for byte.

The zip was made on the owner's Mac from the `make ffi-all` build of
zecky.6 (Xcode 27.3), the library Lock it builds 23 to 25 ran with.

What the engine adds to the upstream SDK, all in Swift (the Rust core is
the NU8 librustzcash): Tor for sending (`submitOverTor`), tree states and
server info over Tor (Genuine node, pairing), onion servers through Lock
it's own Arti, block streams that never reach past the server's tip, and
the upgrade safety net (`ZeckyNextUpgrade`; see BUILD_LIST, NEW-01).

## Checks

- Every build starts with `scripts/check-engine.sh`. It stops the build
  unless the engine is at `8648c49` (tag `v4.0.0-zecky.7`) without local
  changes or new files, without `LocalPackages`, its `Package.swift`
  names the release file and pins its checksum, and the unpacked files
  match:

| File | SHA-256 |
| --- | --- |
| macos-arm64_x86_64/libzcashlc.framework/libzcashlc | `df7b546a50fd6aabb44727914f91a19a6ccb05f58c52b060a958d5a88dc58648` |
| zcashlc.h (same as the iPhone release asset) | `1d9cada2baa1c0f3c7f8035422e1feecd9f0bd696ce7b07ea686313d2844a2dc` |

- `WalletSelfTest` (run by the tests) asks the linked engine for the branch
  IDs around NU7 and NU8 and expects the right ones.
- `NetworkUpgrade.engineKnowsNU7` is on; for the next network upgrade it is
  the switch that pauses sending while the engine does not know it.

The macOS framework uses the iPhone folder layout; the build step "Fix
libzcashlc layout for macOS" only rearranges and re-signs it, it does not
change the code.

## When updating the engine

1. In zecky-engine: bump the crates, `cargo test`, independent review of the
   FFI diff, reproducible rebuild on a Mac, release with the SwiftPM file.
2. Here: check out the new tag in `~/Documents/ZeckyEngine/zecky-engine`,
   update the tag, commit and fingerprints in `scripts/check-engine.sh` and
   this file.
3. Run the tests (Command-U) and `scripts/check.sh`; test on testnet, then one
   small mainnet send.

Opening a wallet with a newer engine can migrate its database one way; an
older build cannot open it afterwards (restore from the 24 words instead).

## History

- Until 5 Nov 2026: zcash-swift-wallet-sdk 3.0.0 (the Zcash team's own build),
  with sending paused 40 blocks before NU7.
- 6 Nov: Zecky engine v4.0.0-zecky.2 (commit 3a69cb0), the Mac slice from the
  same build run as the iPhone release, through LocalPackages.
- 7 Nov: v4.0.0-zecky.3, unpacked from its SwiftPM release file (checked by checksum) because the file is not downloadable yet.
- 7 Nov: v4.0.0-zecky.4 (commit 556a838): adds the read-only `scanOverview()` for the sync ring. No Rust change, so the library, header and release file are byte for byte those of zecky.3 (re-signed, tag commit now 5584ca7); LocalPackages stays as it is.
- 8 Nov: v4.0.0-zecky.5 (commit 52850f6): current mainnet checkpoints (every 2,500 blocks up to 3,550,000), so a new wallet starts scanning near its birthday instead of at 3,390,000. Package resources only; library, header and release file unchanged.
- 11 Nov to 11 Dec: Swift-only commits for Tor sending, tree states over Tor, pairing from the server's tree state, the NU8 safety net, block streams within the tip, and onion servers.
- 17 Dec: v4.0.0-zecky.6 (commit 9c06295, branch nu8): the NU8 releases of librustzcash; the header is byte for byte the same, the library is new. Lock it build 23.
- 21 Dec: v4.0.0-zecky.7 (commit 8648c49): the same code, with `Package.swift` naming its release file on GitHub (SwiftPM zip `3e5abc49…`). Lock it downloads the engine from here on.
