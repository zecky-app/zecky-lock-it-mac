# Zaino patches for Go Max

The two patches applied to Zaino before `zainod` is built for Go Max. They
are the same files as in Zecky Rock it (`zaino/patches/`), kept here so Lock
it's source holds everything it ships.

- Upstream: https://github.com/zingolabs/zaino (Apache-2.0, ZingoLabs)
- Base: branch `feat/nu7`, commit `aaf8122a703704e05147d984f08ff82c789860ad`
  (Zaino 0.10.2 stops before NU7; NU7 support is not released yet)
- Checked 30 Nov 2026: both apply cleanly to that commit (`git apply --check`).
- `SHA256SUMS`: `shasum -a 256 -c SHA256SUMS` in this folder.

| Patch | What it changes | Reported upstream |
|---|---|---|
| 0001-subtree-roots-without-block-lookups | Subtree roots without a block download per root. Leaves `completing_block_hash` empty, which ECC-SDK wallets do not use, so it is not a general fix. | zingolabs/zaino#1665 |
| 0002-treestate-by-height-from-node | A tree state by height is asked straight from the node (one `z_gettreestate`). | zingolabs/zaino#1673 |

Zingo is working on this part of Zaino on branches not merged yet (Oct 2026,
from reading their commit history). These patches go as soon as a Zaino
release has their fix.

Built by `scripts/build-helpers.sh zainod`.
