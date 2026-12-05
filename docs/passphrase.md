# The 25th word (BIP39 passphrase), with an optional YubiKey

Design note, 26 Nov 2026. Status: proposal for owner review. Nothing here is
built yet. "Needs check" marks every point that is not yet tested; such points
stay out of the app and out of How Zecky works until they are.

Lock it for Mac first, Windows later, no mobile. Optional and off by default.

## 1. What it is, in plain words

- Today 24 words open a Lock it wallet. With a 25th word, the 24 words alone
  open a different, empty wallet. The real wallet needs both.
- The 25th word is not stored in the 24 words. Losing it means losing the
  Zcash in that wallet, for good. Nobody, including Zecky, can recover it.
- A 25th word makes a new wallet: other addresses, another seed fingerprint.
  An existing wallet cannot get one; you make a new wallet with a 25th word
  and send your Zcash to it.
- Optional YubiKey: Lock it makes a random 25th word and keeps a locked copy
  of it on each registered key (a main key and a spare). A key gives it back
  only after its PIN and a touch. The same word is shown once for paper, to
  keep apart from the 24 words.

Ways back to the wallet:

| You have                    | Restores in                                        |
|-----------------------------|----------------------------------------------------|
| 24 words + YubiKey          | Lock it                                            |
| 24 words + written 25th word| Lock it, and other wallets that take a BIP39 passphrase (Keystone, Cake Wallet: to be proven in the escape-route test) |
| 24 words alone              | An empty wallet, anywhere                          |

## 2. Today's code (step 1, read at 16e6d51)

- Seed: `Mnemonic.seed(from:passphrase:)`, PBKDF2-HMAC-SHA512, 2048 rounds,
  64 bytes; password = the normalised phrase in NFKD; salt = `"mnemonic" +
  passphrase` in NFKD (ZeckyLockIt/Mnemonic.swift:93-107). Standard BIP39.
- Every caller passes no passphrase (AppModel.swift:508, SendView.swift:158,
  HomeView.swift:1442, WalletEngine.swift:612, KeyRingVault.swift:55).
- The passphrase path is already proven against the official BIP39 vectors
  with passphrase "TREZOR" (WalletSelfTest.swift:10-34). A non-ASCII
  passphrase (where NFKD matters) is not tested yet: needs check.
- From the seed, the engine derives the standard ZIP 32 account 0
  (WalletEngine.swift:459, :615, :1015). Nothing Zecky-specific.
- The words are sealed as `StoredWallet { phrase, birthday }`
  (WalletVault.swift:8-11, :122-140): Secure Enclave key with Touch ID or the
  Mac password (and optionally the code), else a Keychain item behind Touch
  ID; this device only.

## 3. Derivation

- seed = BIP39(words, passphrase), exactly as today's `Mnemonic.seed`, with
  the 25th word as the passphrase. Then the usual ZIP 32 Zcash derivation.
- The 25th word is used exactly as typed: case and spaces count, no trimming,
  no lowercasing (unlike the 24 words, Mnemonic.swift:43-45). Only NFKD, as
  BIP39 says. Lock it warns about leading or trailing spaces before saving,
  because they are easy to miss on paper.
- Tests (step 4): the official vectors with "TREZOR" (exist), an official
  vector with a non-ASCII passphrase (to add), and "same words, other 25th
  word gives another account" and "empty 25th word gives today's wallet".

## 4. Daily use on this Mac

- The 25th word is sealed in the same box as the 24 words: `StoredWallet`
  gets an optional `passphrase` field. Older saved wallets have no such field
  and read exactly as before. Never in plain files, never in logs, never on
  the clipboard (the entry field does not offer paste of the 25th word, and
  Lock it never copies it).
- All five seed call sites go through one helper (`StoredWallet.seed()`), so
  none can forget the 25th word.
- Settings > Security > Recovery phrase shows the 24 words and, under them
  and apart, "25th word", behind the same lock as today. Proposal: also for a
  YubiKey-made word, because it is sealed on this Mac with the words anyway
  (owner to decide: "shown once" only, or always behind the lock).
- Extra wallets on the key ring: their box key comes from the main wallet's
  24 words (KeyRingVault.swift:53-58), and step 4 leaves that as it is, so the
  hand-over between wallets keeps working unchanged. Known limit: someone who
  has the main 24 words AND this Mac's Keychain (this device only, behind the
  Mac login) could open the extra wallets' words without the 25th word. Their
  funds are not behind the main 25th word anyway.
- An extra wallet can be restored with its own 25th word (Add a wallet >
  Restore). Its box then holds {words, 25th word} as JSON; a box with the
  words alone stays exactly as before (KeyRingVault plain/wallet(from:)).
- Step 4 (built 26 Nov, not yet owner-tested): typed 25th word for the main
  wallet at create and restore, and for an extra wallet at restore. Shown in the backup and in Settings >
  Recovery phrase, apart under the 24 words, behind the same lock.

## 5. Screens (plain words)

Create a wallet:
- "Add a 25th word?" Off by default. Choices: "No" / "Yes, with a YubiKey" /
  "Yes, type my own".
- Before either yes: "With a 25th word, your 24 words alone open an empty
  wallet. Lose the 25th word and the Zcash in this wallet is gone. Nobody can
  recover it, not even Zecky."
- Type my own: typed twice; shown as dots with an eye; a plain strength hint
  (length), no rules forced.
- YubiKey: Lock it makes the 25th word, puts a locked copy on the key (PIN +
  touch), then shows the word once for paper: "Write it on a different paper
  than your 24 words, and keep it in a different place." Then a check, as for
  the words.

Restore:
- "Does this wallet have a 25th word?" No / YubiKey / Type it.
- If the restored wallet turns out empty: "Empty? A different 25th word, or
  none, opens a different wallet. Check it, case and spaces count."

Backup (Settings): the 24 words; "25th word" apart below; the registered keys
(name, added on), "Add a spare key", "Remove a key".

## 6. YubiKey layer (step 5)

### 6.1 How the key gives back a secret: hmac-secret / PRF

- The key computes HMAC-SHA-256 over a salt with a secret that never leaves
  it; the result is 32 bytes, specific to that credential [Y1, Y3].
- CTAP 2.1 hmac-secret keeps two secrets per credential, `CredRandomWithUV`
  and `CredRandomWithoutUV`; salts and outputs are 32 bytes [C1 §12.5]. So
  the result depends on whether the PIN was used: Lock it always asks for
  the PIN (user verification required), so it always gets the same result.
  Needs check in our test: with and without PIN give different results.
- Firmware: hmac-secret from YubiKey 5 firmware 5.2 [Y4, Y5]; largeBlob from
  5.5 (1 KB on 5.5 and 5.6, 4 KB from 5.7) [Y5]; up to 25 discoverable
  credentials on the 5 Series [Y5].
- In the browser API this is the PRF extension; the browser hashes the salt
  first: SHA-256("WebAuthn PRF" || 0x00 || salt) [Y3]. Native code talking to
  the key directly must do its own domain separation [Y2, Y3].
- Each key, and each credential, gives a different result [Y1]. So each key
  wraps its own copy of the SAME random 25th word, as Yubico's guide does for
  a data key: one wrapped copy per authenticator [Y2]. Confirmed.
- Breez derives its wallet straight from the PRF result, with nothing stored
  [B1]. That ties a wallet to one credential. Lock it wraps instead, so a main
  key, a spare and the paper all lead to the same wallet.

### 6.2 macOS route: Apple's window, or talking to the key over USB

| | Apple AuthenticationServices | libfido2 over USB HID |
|---|---|---|
| Reuses SecurityKeys.swift | Yes (same provider, `zecky.app`) | No, new code |
| PRF for a security key | macOS 26.4+ only (Firefox's macOS code gates `prf` on the security-key request at 26.4 [F1]); needs check in Apple's SDK headers | Yes (hmac-secret) |
| largeBlob for a security key | Not offered (Firefox passes largeBlob only to platform passkeys [F1]; same in [E1]) | Yes (fw 5.5+) |
| Sandbox | Works today (SecurityKeys) | Needs a USB/HID entitlement: needs check which |
| Bound to | The relying party `zecky.app` and its associated-domain file | Any relying party name |
| New dependency | None | libfido2 (+ libcbor, a crypto library): needs licence and size check |

Tested 26 Nov 2026 (debug build, read-only probe, `FidoProbe` in
SecurityKeys.swift), YubiKey 5 firmware 5.7.1:
- Without an entitlement, the sandbox refuses to open the key
  (IOHIDManagerOpen and IOHIDDeviceOpen: 0xe00002e2, not permitted).
- With `com.apple.security.device.usb`, Lock it opens the key directly, with
  no macOS prompt, and CTAP2 GetInfo works.
- The key reports: FIDO_2_1; extensions hmac-secret, largeBlobKey, credBlob,
  credProtect, minPinLength; options rk, largeBlobs, pinUvAuthToken,
  credMgmt; large blob storage 4096 bytes; minimum PIN length 4;
  clientPin=false (no PIN set on this key yet: Lock it must help set one).
So direct USB works for a sandboxed Lock it with one standard entitlement,
for libfido2 and for a Swift CTAP2 client alike. Whether App Review and
TestFlight accept it for Lock it: needs check (it is a standard sandbox
entitlement).

Library (26 Nov, owner): libfido2 1.17.0 (Yubico, BSD-2), with libcbor
0.14.1 (MIT) and OpenSSL 3.5 LTS libcrypto (Apache-2.0), built by
scripts/build-fido.sh from pinned sources and checked by FIDO/lib.sha256.
Chosen over YubiKit (Yubico's Swift SDK) for its track record (OpenSSH,
systemd) and because it also runs on Windows. Built twice from scratch on
26 Nov: identical fingerprints (after fixing OpenSSL's build date and
install folder). Windows note: libfido2's Windows Hello path passes
hmac-secret and credProtect but not largeBlob (src/winhello.c:430-431), so
Windows needs its own route for the copy on the key: needs check.

Owner's choices (26 Nov): libfido2 + largeBlob,
a made 25th word of 6 BIP39 words, the 25th word shown behind the lock as for
the 24 words.

### 6.3 Where the locked copy lives (so words + key restore on a new Mac)

Options:
- A. On the key, in largeBlob (CTAP's own place for this: 32-byte
  largeBlobKey per discoverable credential [C1 §12.3], storage 1-4 KB [Y5]).
  One credential, one touch. Needs libfido2 (Apple does not offer largeBlob
  for security keys [F1]).
- B. On the key, in the credential's user handle (up to 64 bytes, returned
  when the credential is used). Works with Apple's window, but the user
  handle is fixed when the credential is made, before its PRF result exists;
  so it takes two credentials per key (one gives the PRF result, one holds
  the copy) and two touches. Clumsy, and needs check.
- C. Off the key (a file, iCloud). Then words + key alone cannot restore on a
  new Mac. Rejected: it breaks the goal.

Recommendation: A, libfido2 with largeBlob and hmac-secret, behind a
YubiKey 5 with firmware 5.5 or later. It is CTAP's intended place, one
credential, one touch, and another wallet can read it with any CTAP library.
Cost: a new dependency and a sandbox entitlement (needs check). Owner to
decide. If not A, then B on macOS 26.4+.

Windows note (later): Windows only lets administrators talk to FIDO keys
directly; ordinary apps go through Windows' own WebAuthn API. Which of
hmac-secret and largeBlob it passes to security keys: needs check.

### 6.4 The 25th word made by Lock it

- Decided (owner, 26 Nov 2026): 6 words from the BIP39 English list,
  lowercase, one space between: the first 66 bits of 16 bytes from
  `Entropy.secure`. Easy to write on paper and to type on a Keystone or in
  Cake Wallet. Built: `KeyWordFormat.makeWord`.
- It is one string, used as the BIP39 passphrase exactly as shown.

### 6.5 Wrapping

- PRF input (developer salt): UTF-8 "zecky.app/25th-word/v1". On the key
  (hmac-secret salt1): SHA-256("WebAuthn PRF" || 0x00 || that input), so
  browser-style and direct implementations get the same result [Y3].
- Wrapping key: HKDF-SHA-256, input = the 32-byte key result, salt = empty,
  info = "zecky 25th word wrap v1", 32 bytes out [Y2: the result is input
  keying material, not a key; info binds the purpose].
- Cipher: ChaCha20-Poly1305 (CryptoKit ChaChaPoly; also in Rust's RustCrypto
  for Windows), a fresh random 12-byte nonce for every write, associated
  data = "zecky.app/25th-word/v1".
- A wrong key or a damaged copy fails the tag check: Lock it then says "This
  key does not hold the 25th word of this wallet" and changes nothing.

### 6.6 PIN and touch

- Every use (create, unlock, restore, add a spare): PIN and touch. User
  verification "required". If the key has no PIN yet, Lock it sets a first
  PIN in Settings › Security › YubiKey (libfido2 `fido_dev_set_pin`; built
  and used on the owner's key, 26 Nov 2026). Lock it never changes an
  existing PIN.
- Daily unlocking of Lock it does not need the YubiKey: the 25th word is
  sealed on this Mac with the 24 words (section 4). The key is for restore,
  for adding a spare, and optionally for showing the 25th word again.

### 6.7 Keys: spare, lost, replaced

- Add a spare later: needs the 25th word in hand, from key 1 (PIN + touch) or
  from the paper; then the new key gets its own credential and its own copy.
- Lost key: "Remove a key" forgets it in Lock it. The lost key still holds a
  locked copy, behind its PIN. Yubico: after 3 wrong PINs in a row the key
  must be plugged in again; after 8 in a row the PIN is blocked and only a
  reset helps, which wipes the key's FIDO2 logins [Y4]. Someone with that key, its PIN AND the 24 words could open the
  wallet. Safest after a loss: make a new wallet and move the Zcash.
- Replace: add the new key, then remove the old one.
- Removing the copy from a key that is still here: delete its credential
  (PIN + touch).

## 7. Open spec: "words + YubiKey" v1

So another wallet can restore it with any CTAP 2.1 library:

- Relying party ID: "zecky.app". Discoverable credential (rk), user
  verification required, extensions hmac-secret and largeBlobKey.
- User: id = 16 random bytes, name = "Lock it 25th word", displayName =
  "Zecky Lock it".
- Key result: hmac-secret with salt1 = SHA-256("WebAuthn PRF" || 0x00 ||
  UTF-8 "zecky.app/25th-word/v1"), with PIN (UV). 32 bytes.
- Wrapping key: HKDF-SHA-256(ikm = key result, salt = empty, info =
  "zecky 25th word wrap v1", length 32).
- Stored in the credential's largeBlob entry:
  `0x01 (version) || nonce (12) || ChaCha20-Poly1305(25th word as UTF-8,
  aad = "zecky.app/25th-word/v1") || tag (16)`.
- The opened bytes are the BIP39 passphrase, as is. seed = BIP39(words, it);
  then ZIP 32 account 0, as any Zcash wallet does.
- Test vectors (`testTwentyFifthWordOnAKeyFormat`, also checked with
  Python's `cryptography` on 26 Nov 2026):
  - salt1 = `5937cbb7a9bae29589e6054a1b1b380e658a96e324f8149325ee554549d917b8`
  - key result 32 × 0x01 → wrapping key
    `52e08e7264e6210c6deb2b8a0d79d3ef8d795914b37a2c669ad9a54bbb7b6f39`
  - word "abandon ability able about above absent", nonce 12 × 0x02 → copy
    (68 bytes) `010202020202020202020202022552a8cdf8fc28fff8701385ef17b1e6e2ea62bd4721f93bf5977a7536d8f0fb5d40ffc6f26886d98e534c581d61d2e1112480b0cbd888`
  - made word from bytes 00..08: "abandon amount liar amount expire adjust";
    from 9 × 0xFF: "zoo zoo zoo zoo zoo zoo" (`testMadeTwentyFifthWord`).

## 7b. Escape-route test (26 Nov 2026, owner)

- Throwaway 24 words made in Cake Wallet (iPhone; its Zcash is on iPhone and
  Android only, not on the Mac). Restored in Cake with the passphrase
  "Test Word 25" (Advanced settings, a box to tick, then the field) and again
  without one: two different t1 addresses. Proven: the words alone open
  another wallet.
- The same words + "Test Word 25" restored in Lock it (Add a wallet >
  Restore). A payment sent to Cake's 25th-word wallet showed up in Lock it.
  Proven: Lock it and Cake derive the same wallet from words + 25th word.
- The t1 address shown differed between the two apps for the same wallet
  (Cake: probably address 0; Lock it: the transparent part of its current
  unified address; needs check). So comparing t1 addresses is not a test;
  a payment is.
- Keystone: not tested (owner chose to skip).

## 7c. YubiKey test (26–27 Nov 2026, owner, YubiKey 5 firmware 5.7.1, macOS, debug build)

On a TEST wallet on the key ring, no real Zcash:

| Route | Result |
|---|---|
| Set a first PIN in Lock it | worked; 8 tries shown |
| New wallet "Yes, with a YubiKey": 6 words, words 2 and 5 typed back, stored on the key | stored, read back, matches |
| Remove the wallet, restore with 24 words + YubiKey (PIN, touch) | same transparent address: same wallet |
| Check a key | showed the word by its first word and wallet name |
| Copy to a spare, with the same key plugged in | refused: "This is the key the word came from" |
| Remove from the key | removed; a second check found no 25th word |
| Remove the wallet, restore with 24 words + the 6 paper words typed | same transparent address: same wallet |

Tested since (owner, 1 Dec 2026, YubiKey 5): a second key. The 25th word
was copied to a spare key, and the wallet was restored with only the spare.

Not tested yet: another key brand, the release build (needs the USB
entitlement), Windows.
The shielded address differs after every restore by design (a fresh
diversified address); the transparent address is the fixed check.

## 8. Risks and how the texts say it

- Lose the 25th word (no paper, no key): the Zcash is gone. Said before
  turning it on, and again at the paper step.
- Keep the 25th word with the 24 words: no gain. Said at the paper step.
- A typo or wrong case at restore: a different, empty wallet, not an error.
  Said on the restore screen.
- A key without PIN, or a weak PIN: Lock it requires the PIN.
- Other wallets: the paper route depends on them taking a BIP39 passphrase;
  proven only after the escape-route test (step 3).
- No claim of "first" anywhere.
- A photo of the screen: Lock it asks macOS to keep the window out of
  screenshots and screen sharing (`sharingType = .none`; whether every capture
  tool honours it: needs check), but nothing stops a phone camera. The paper step says to write the
  words down, not photograph them.

## 9. How Zecky works: what changes (only once built and tested)

- "Your 24 words": a 25th word is optional; words alone then open an empty
  wallet; losing it means losing the Zcash.
- "Keys to the lock": the YubiKey here is a backup of the 25th word, not one
  of the lock's keys (that stays the security key as key 4).
- "On this Mac": the 25th word is sealed with the 24 words.

## Sources

- [Y1] Yubico, PRF extension: https://developers.yubico.com/WebAuthn/Concepts/PRF_Extension
- [Y2] Yubico, Developer's guide to deriving keys with PRF: https://developers.yubico.com/WebAuthn/Concepts/PRF_Extension/Developers_Guide_to_PRF.html
- [Y3] Yubico, CTAP2 hmac-secret deep dive: https://developers.yubico.com/WebAuthn/Concepts/PRF_Extension/CTAP2_HMAC_Secret_Deep_Dive.html
- [Y4] Yubico, Understanding YubiKey PINs: https://support.yubico.com/hc/en-us/articles/4402836718866
- [Y4] Yubico, PRF support on security keys: https://developers.yubico.com/Passkeys/Passkey_concepts/Security_key_capabilities/Pseudo-Random_Function_PRF_Support.html
- [Y5] Yubico, YubiKey 5 applications and firmware: https://docs.yubico.com/hardware/yubikey/yk-tech-manual/yk5-apps.html
- [C1] FIDO Alliance, CTAP 2.1 (RD 2021-03-09), §12.3 largeBlobKey, §12.5 hmac-secret: https://fidoalliance.org/specs/fido-v2.1-rd-20210309/fido-client-to-authenticator-protocol-v2.1-rd-20210309.html
- [F1] Firefox, dom/webauthn/MacOSWebAuthnService.mm: https://searchfox.org/firefox-main/source/dom/webauthn/MacOSWebAuthnService.mm
- [E1] vault12/electron-webauthn-mac (PRF and largeBlob for platform passkeys only): https://github.com/vault12/electron-webauthn-mac
- [B1] Breez SDK, passkeys (PRF, deterministic, no wrapping): https://sdk-doc-spark.breez.technology/guide/passkey.html
