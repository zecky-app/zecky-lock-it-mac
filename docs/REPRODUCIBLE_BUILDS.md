# Reproducible builds: the Go Max helpers and the YubiKey libraries

Written 30 Nov 2026 for issue #10, from what was measured that day on the
owner's Mac (macOS 27.2.1, Xcode 27.2 27B52, Apple clang 21.0.0, cmake 4.4.5,
pkg-config 3.0.11, perl 5.34.1). The plan below is not built yet; target:
the NU8 node update. Until then the pins in
`ZeckyLockIt/GoMaxNode.swift` and `FIDO/lib.sha256` stay as they are.

Why it matters: every Genuine node answer is covered by the CDHash Apple
attests, and Lock it's code pins its helpers by a signer-independent
fingerprint (`scripts/nested-code-pins.py`). So an answer proves the node ran
the files Zecky pinned. Tying those files to their source needs anyone to be
able to rebuild them to the same fingerprint.

## Done (30 Nov 2026, build 17)

zakurad, zainod and arti are built by `scripts/build-helpers.sh` and reproduce:
on the owner's Mac each was built twice, in `~/zecky-build-A` and
`~/zecky-build-B` (arti also in `~/zecky-build-C`), and the builds gave the same file. Those files are the
pins in `GoMax/bin.sha256`, `GoMax/arti.sha256` and `ZeckyLockIt/GoMaxNode.swift`.

| Program | Source | Rust | SHA-256 (after `strip -S` and `fix-uuid.py`) |
|---|---|---|---|
| zakurad 1.11.0 | zakura-core/zakura `5f14163830e7ba206fc3bbf087907541a69991f9`, `--features sprout` | 1.100.1 (`20ddd017`), Xcode 27.3 | `01c404aba6302a3f3a6654e60160c342982703d9d6b9867b6b4599f1a282ec4d` (build 26, two folders, 23 Dec 2026) |
| zainod | umbriel-sys/zaino `daf93adb955dee6ad62e40df4d5da5a32a72d161` (zainod-0.12.0) + `GoMax/zaino-patches/` (macOS build fix, side tips, subtree roots on a pruned node), `SOURCE_DATE_EPOCH` = commit time | 1.96.0 (`ac68faa2`) | `86cf88de2ce64402be4ac8353e1546c1ae0e3ad95b302f3797f4bfd820302ec3` (build 24, two folders, 18 Dec 2026) |
| arti 2.9.0 | crates.io `arti@2.9.0` (crate sha256 `b82ab0706dc491be86057cea8831ac6ad373654cee6647399a4fa0c58d96fd5a`), `cargo install --locked`, `--features onion-service-cli-extra,onion-service-service`, `LZMA_API_STATIC=1` | 1.100.0 (`0ef1bc38`) | `bc7271cabb7df6ad3792a563ad1b6fdd60084cda9657179df94e13bb59914b31` (build 24, two folders) |

All three built 11 Dec 2026 in `~/zb21` and in
`~/zecky-build-21-second-folder` (4 and 28 characters): the same files.

### Any folder, any user name (11 Dec 2026)

Before, the same code built in a folder of another length gave another
SHA-256. Compared byte for byte, two zakurad 1.9.3 builds (folders of 11
and 23 characters) differed in 48 bytes only: the 16-byte `LC_UUID`, which
Apple's linker derives from the link including object file paths (their
length follows the build folder and the user name's home folder), and the
32-byte hash of the first page in the linker's ad-hoc signature, which holds
that UUID. Code and data were the same. The earlier pins were only compared
in folders of equal length (`zecky-build-A`, `-B`), so a rebuild elsewhere
would not have matched: the claim above held for those folders only.
`ld -reproducible` did not change it. Now `build-helpers.sh`, after
`strip -S`, removes the signature, sets `LC_UUID` from the program's own
content (`scripts/fix-uuid.py`: UUID zeroed, file hashed, the first 16 bytes
of that SHA-256 as UUID), and signs ad-hoc again under the program's name.
Tested: three zakurad builds in folders of 3, 15 and 37 characters, then all
three programs in two folders: one SHA-256 each. `gomax-helpers.sh`'s own
`strip -S` leaves these files unchanged (the pins equal the builds). Not
yet tried under another user name or on a second Mac.

Built with Xcode 27.2 (27B52), Apple clang 21.0.0, macOS 27.2.1, cmake
4.4.5. Rebuilding: `scripts/build-helpers.sh zakurad|zainod|arti <empty folder>`
needs the exact Rust version installed (`rustup toolchain install 1.100.1`,
`1.96.0`, `1.100.0`). arti's features come from cargo's own record of the
earlier install (`.crates2.json`); its dependency versions in the earlier
file equal the crate's Cargo.lock. Not yet tried on a second Mac.

`scripts/fido-objects.py` (step 5) lists a SHA-256 per object in the three
YubiKey libraries, per architecture, with the SDK and minimum macOS each
object records; `--diff A B` compares two saved lists. On this Mac's pinned
libraries: 2,120 entries; the C objects record SDK 27.2, minimum 13.0; 60
OpenSSL assembly objects record SDK 0.0.0 (no SDK written by the
assembler). On a second Mac:
`scripts/fido-objects.py > mine.txt`, then `--diff` against this Mac's list.

One command checks everything on another Mac:
`scripts/build-helpers.sh all <empty folder>` builds the three helpers and
the YubiKey libraries, compares each with the pins (by file, and the helpers
also by the fingerprint Lock it checks), compares the libraries object by
object against `FIDO/objects.txt`, and writes `report.txt`. On the owner's
Mac on 30 Nov 2026 (in `~/zecky-build-D`): all six SAME, 0 of 2,120 objects
different.

Still open: a second Mac, for the helpers and the YubiKey libraries.
The table below is what was measured before this, kept as the record.

## What was measured (30 Nov 2026, before the script)

| Program | How the pinned file was built | Rebuilt to the pin? | What blocks it |
|---|---|---|---|
| zakurad 1.9.0 | `cargo install --git … --tag v1.9.0 --features sprout` as in NODE_UPDATES.md, `$HOME` remapped to `/build`, rustc 1.100.1 (`20ddd017`), then `strip -S` (in `gomax-helpers.sh`) | No, but proven to be the same code | `cargo install` builds in a random `/var/folders/…/T/cargo-installXXXXXX` folder. After `strip -S`, 5 such paths remain (4 from rocksdb's `__FILE__`, 1 from zakura-rpc's generated code). Two rebuilds (A, B) differ from each other and from the pin; with the pin's folder name and `LC_UUID` put in, both give exactly the pin `6900c23d…`. |
| zainod (feat/nu7 `aaf8122` + 2 patches) | a fixed checkout, `~/rockit-proto/src/zaino` (seen as `/build/rockit-proto/src/zaino`), rustc 1.96.0 (commit `ac68faa2`, checked 30 Nov 2026 with `rustc +1.96.0 -vV`; the version Zaino's `rust-toolchain.toml` pins), then `strip -S` | Not tried yet | The patches are in the Rock it repository (`zaino/patches/`), not linked from Lock it; the exact build command is not written down. |
| arti 2.8.0 | rustc 1.100.0 (`0ef1bc38`), `LZMA_API_STATIC=1`, then `strip -S` | Not tried yet | No build command, features or source written down. |
| libfido2, libcbor, libcrypto | `scripts/build-fido.sh` (`ZERO_AR_DATE=1`, `SOURCE_DATE_EPOCH`, prefix maps, `--prefix=/zecky-fido`) | **Yes**, from another folder: all three `.a` and all 2,120 objects equal the pins; archive headers zeroed (date, uid, gid) | Nothing on this Mac. A second Mac (Xcode 27.2) got other hashes; cause unknown: cmake, perl, pkg-config or macOS version are candidates, not measured. |

`strip -S` is part of every helper's pin but was written down nowhere as a
build step: a rebuild without it cannot match.

## The plan

One script, `scripts/build-helpers.sh`, builds all three helpers the same
way, records every version, and prints the fingerprints. Each step below is
tested by building twice in two different folders: both must give the same
fingerprint.

### 1. A fixed build folder and complete path remapping

- Source checked out with git at a fixed commit (not `cargo install --git`),
  into any folder `$SRC`; build output in `$SRC/target`.
- Every path that can end up in a file is mapped to a neutral name:
  - Rust: `--remap-path-prefix=$SRC=/zecky/src`,
    `--remap-path-prefix=$CARGO_HOME=/zecky/cargo`,
    `--remap-path-prefix=$SRC/target=/zecky/target`;
  - C and C++ (rocksdb, built by the `cc` crate): the same three as
    `-ffile-prefix-map` in `CFLAGS` and `CXXFLAGS`.
  - The `$HOME`-only remap of today is dropped: it missed the random folder.
- Built with `cargo +<version> build --locked --release`.
- Then `strip -S`, as an explicit step, with the Xcode version recorded.
- Checked after the build: no `/Users/`, `/var/folders/` or `/private/`
  path left (`strings`), as `gomax-helpers.sh` now checks for `$HOME` only.

### 2. zakurad

- `git clone https://github.com/zakura-core/zakura`, checkout the release
  commit (v1.9.0: `78aecf4bb194228c1c6c636383ce4ca105e4a090`; tags are
  lightweight and unsigned, so the commit is what counts).
- Zakura's `rust-toolchain.toml` says `stable`, which moves: the exact rustc
  is chosen per release and recorded (today 1.100.1).
- `cargo +1.100.1 build --locked --release -p zakura --bin zakurad --features sprout`.

### 3. zainod

- The two patches move into this repository (`GoMax/zaino-patches/`, with
  their SHA-256), so Lock it's source holds everything it ships. Rock it
  keeps its copy. (Alternative: a fork at a fixed commit; one place is
  simpler.)
- `git clone https://github.com/zingolabs/zaino`, checkout `aaf8122`,
  `git apply` both patches, build with the toolchain its
  `rust-toolchain.toml` pins (1.96.0), `cargo build --locked --release --bin zainod`.

### 4. arti 2.8.0

- Source: the `arti-v2.8.0` tag of the Tor Project's arti repository, at
  its commit.
- Features and toolchain: first found by rebuilding until the pinned file
  is matched (rustc 1.100.0 is known from the binary; `LZMA_API_STATIC=1`
  from ATTESTED_STATEMENTS.md). If it cannot be matched, a new pin is made
  with the documented build and recorded.

### 5. The YubiKey libraries

- `build-fido.sh` stays as it is: it reproduces on this Mac from another
  folder. `ZERO_AR_DATE=1` was already set.
- Add the versions that may matter (cmake, perl, pkg-config, macOS) to the
  header of `FIDO/lib.sha256` when it is next written.
- Add `scripts/fido-objects.py`: the SHA-256 of every object in each
  archive, per architecture, so a second Mac's mismatch can be located to
  the object (and to its `LC_BUILD_VERSION`, which records the SDK).

### 6. Recorded per release

For every build that ships helpers or libraries, `BUILD_LIST.md` gets a
line: rustc per program, Xcode and its build number, macOS, and for FIDO
cmake, perl and pkg-config.

## Done when

- Two builds of each helper in two different folders give the same
  fingerprint, and that fingerprint is the pin.
- A second Mac rebuilds the same pins from the documented steps.
- Lock it's pins, this file and NODE_UPDATES.md name the same commits and
  versions.
