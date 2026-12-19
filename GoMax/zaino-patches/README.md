# Zaino patches for Go Max

The patches applied to Zaino before `zainod` is built for Go Max
(`scripts/build-helpers.sh zainod`, which checks `SHA256SUMS` first).

- Upstream: https://github.com/umbriel-sys/zaino (Apache-2.0, Zingo Labs and
  Umbriel Systems)
- Base: tag `zainod-0.12.0`, commit `daf93adb955dee6ad62e40df4d5da5a32a72d161`
  (16 Dec 2026)
- `SHA256SUMS`: `shasum -a 256 -c SHA256SUMS` in this folder.

| Patch | What it changes | Reported upstream |
|---|---|---|
| 0001-macos-drop-cache-noop | Zaino 0.12.0 does not compile on macOS: `drop_cache` calls `rustix::fs::fadvise`, which rustix leaves out on Apple platforms (build error, 17 Dec 2026). On Apple platforms the hint is skipped; nothing read or written changes. Other platforms keep the released code. Still on Umbriel's `dev` branch (2a962a5, 16 Dec). | Not yet |
| 0002-skip-unserved-side-tips | Zaino 0.12.0 never served wallets with Go Max's node: at start it seeds the "side tips" the node lists (abandoned forks), and Zakura lists one whose block it no longer serves ("validator lists the tip … but does not serve it", retried forever; 17 Dec 2026, after NU8). Such a tip is now skipped. Seeding only remembers forks for a later reorg; the best chain is unaffected. | Not yet |
| 0003-subtree-roots-on-pruned-node | GetSubtreeRoots looked up the block where each subtree completed and failed when the pruned node no longer had it (Sapling subtree 0: block 558,822), which stopped every new or restored wallet's sync (found by the Lock it Windows chat, 17 Dec 2026). Now the root and its height are sent with an empty completing block hash when the block is gone, as the Rock it patch did; the ECC SDK stores only the root and the height. | Not yet |

Each patch goes as soon as a Zaino release has its fix.

`retired-zingolabs/`: the two Rock it patches for Zingo Labs' Zaino
(`feat/nu7` at `aaf8122`), used up to build 22. Not applied any more; Zaino
0.12.0 is a new code base, and its "empty" index set asks the node directly.
