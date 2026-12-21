#!/bin/bash
# Static checks on the app's code, like the iPhone app's lint rules.
# Run from the repository root: scripts/check.sh
cd "$(dirname "$0")/../ZeckyLockIt" || exit 1
fail=0
bad() { echo "FAIL: $1"; fail=1; }

# Nothing is ever logged.
if grep -nE '\b(print|debugPrint|NSLog|os_log|dump)\(|Logger\(' *.swift; then bad "logging in the app"; fi

# Every Keychain write goes through KeyStore, this device only, never synced.
for f in $(grep -lE 'SecItem(Add|Update|CopyMatching|Delete)' *.swift); do
  [ "$f" = "KeyStore.swift" ] || bad "Keychain call outside KeyStore: $f"
done
if grep -nE 'kSecAttrSynchronizable as String: true|AfterFirstUnlock|kSecAttrAccessibleAlways|kSecAttrAccessibleWhenUnlocked[^T]' *.swift; then
  bad "weaker or synced Keychain protection"
fi

# The clipboard only for public things the owner copies or pastes on purpose,
# never for words or keys that spend:
#   ReceiveView       copy a receive address
#   SendView          paste a list of payments (address, amount, note)
#   SignerSheet       paste a signing device's viewing key; copy its address
#   AttestedStatement copy this node's onion address
clipboard_ok="ReceiveView.swift SendView.swift SignerSheet.swift AttestedStatement.swift"
for f in $(grep -l 'NSPasteboard' *.swift); do
  case " $clipboard_ok " in *" $f "*) ;; *) bad "clipboard used in $f";; esac
done
for f in $(grep -lE 'URLSession|URLRequest' *.swift); do [ "$f" = "PriceFeed.swift" ] || bad "web request in $f"; done
if grep -n 'NSSharingService' *.swift; then bad "sharing sheet in the app"; fi

# Programs and connections: only Lock it's own helpers, started from its
# bundle after their fingerprint check, and connections on this Mac only:
#   GoMaxNode          zakurad and zainod; their RPC and gRPC on 127.0.0.1
#   AttestedStatement  Arti for Genuine node; its SOCKS port on 127.0.0.1
#   WalletEngine       Arti for reading from an onion server (OnionGateway)
process_ok="GoMaxNode.swift AttestedStatement.swift WalletEngine.swift"
for f in $(grep -lE 'Process\(\)|NWConnection\(' *.swift); do
  case " $process_ok " in *" $f "*) ;; *) bad "program or connection outside Lock it's helpers: $f";; esac
done
if grep -n 'NWConnection(host' *.swift | grep -v '"127.0.0.1"'; then bad "a connection beyond this Mac"; fi
# A helper program only after its fingerprint check.
for f in $process_ok; do
  if grep -q 'Process()' "$f" && ! grep -qE 'verifiedHelper|NestedCode.check' "$f"; then bad "program started without its fingerprint check: $f"; fi
done

# The engine never logs.
grep -q 'loggingPolicy: .noLogging' *.swift || bad "engine logging is not switched off"

[ $fail -eq 0 ] && echo "All checks passed."
exit $fail
