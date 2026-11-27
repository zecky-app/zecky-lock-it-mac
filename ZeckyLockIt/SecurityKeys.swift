import AppKit
import AuthenticationServices
import CryptoKit
import Foundation
import IOKit.hid
@_implementationOnly import CFido2

// Security keys (FIDO2, such as a YubiKey) as key ④ to release, as on the
// iPhone (Lock it 0.0.19). Pairing and checking go through Apple's own
// security key window. Nothing is sent anywhere: the key is plugged in or
// held to the Mac, and its answer is checked here against the public key
// saved when pairing.

// MARK: - The answer checks (WebAuthn), kept free of UI so they are tested

enum WebAuthn {
    /// The name keys are registered under. Must match zecky.app's
    /// apple-app-site-association (webcredentials).
    static let relyingParty = "zecky.app"

    struct DataError: Error, CustomStringConvertible { let description: String }
    private static func fail(_ why: String) -> DataError { DataError(description: why) }

    private static let userPresent: UInt8 = 0x01
    private static let attested: UInt8 = 0x40

    // A small CBOR reader: just what a security key's answers use.
    indirect enum Cbor: Equatable {
        case int(Int), bytes(Data), text(String), array([Cbor]), map([(Cbor, Cbor)]), bool(Bool), null
        static func == (a: Cbor, b: Cbor) -> Bool {
            switch (a, b) {
            case let (.int(x), .int(y)): return x == y
            case let (.bytes(x), .bytes(y)): return x == y
            case let (.text(x), .text(y)): return x == y
            case let (.bool(x), .bool(y)): return x == y
            case (.null, .null): return true
            default: return false
            }
        }
        subscript(key: Cbor) -> Cbor? {
            if case .map(let pairs) = self { return pairs.first { $0.0 == key }?.1 }
            return nil
        }
    }

    static func readCbor(_ bytes: [UInt8], at start: Int = 0, depth: Int = 0) throws -> (Cbor, Int) {
        guard depth <= 8 else { throw fail("CBOR nested too deep") }
        var pos = start
        func take(_ n: Int) throws -> ArraySlice<UInt8> {
            guard n >= 0, pos + n <= bytes.count else { throw fail("CBOR ends early") }
            defer { pos += n }
            return bytes[pos..<pos + n]
        }
        let head = try take(1).first!
        let major = head >> 5, info = head & 0x1f
        var arg = 0
        switch info {
        case 0..<24: arg = Int(info)
        case 24: arg = Int(try take(1).first!)
        case 25: let b = Array(try take(2)); arg = Int(b[0]) << 8 | Int(b[1])
        case 26: let b = Array(try take(4)); arg = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
        default: throw fail("CBOR value not supported")
        }
        switch major {
        case 0: return (.int(arg), pos)
        case 1: return (.int(-1 - arg), pos)
        case 2: return (.bytes(Data(try take(arg))), pos)
        case 3: return (.text(String(decoding: try take(arg), as: UTF8.self)), pos)
        case 4:
            var list: [Cbor] = []
            for _ in 0..<arg { let (item, next) = try readCbor(bytes, at: pos, depth: depth + 1); list.append(item); pos = next }
            return (.array(list), pos)
        case 5:
            var pairs: [(Cbor, Cbor)] = []
            for _ in 0..<arg {
                let (k, a) = try readCbor(bytes, at: pos, depth: depth + 1)
                let (v, b) = try readCbor(bytes, at: a, depth: depth + 1)
                pairs.append((k, v)); pos = b
            }
            return (.map(pairs), pos)
        case 7:
            if info == 20 { return (.bool(false), pos) }
            if info == 21 { return (.bool(true), pos) }
            if info == 22 { return (.null, pos) }
            throw fail("CBOR value not supported")
        default: throw fail("CBOR value not supported")
        }
    }

    struct AuthData {
        let rpIdHash: Data
        let flags: UInt8
        let signCount: UInt32
        var credentialId: Data?
        /// Uncompressed P-256 public key: 0x04, x, y (65 bytes).
        var publicKey: Data?
    }

    static func parseAuthData(_ data: Data) throws -> AuthData {
        let b = [UInt8](data)
        guard b.count >= 37 else { throw fail("Key data too short") }
        let count = UInt32(b[33]) << 24 | UInt32(b[34]) << 16 | UInt32(b[35]) << 8 | UInt32(b[36])
        var auth = AuthData(rpIdHash: Data(b[0..<32]), flags: b[32], signCount: count)
        guard b[32] & attested != 0 else { return auth }
        guard b.count >= 55 else { throw fail("Key data too short") }
        let idLength = Int(b[53]) << 8 | Int(b[54])
        let idEnd = 55 + idLength
        guard idLength > 0, idEnd <= b.count else { throw fail("Key ID missing") }
        auth.credentialId = Data(b[55..<idEnd])
        let (cose, _) = try readCbor(b, at: idEnd)
        guard cose[.int(1)] == .int(2), cose[.int(3)] == .int(-7), cose[.int(-1)] == .int(1),
              case .bytes(let x)? = cose[.int(-2)], case .bytes(let y)? = cose[.int(-3)],
              x.count == 32, y.count == 32 else { throw fail("This kind of key is not supported") }
        auth.publicKey = Data([0x04]) + x + y
        return auth
    }

    private static func checkClientData(_ json: Data, type: String, challenge: Data) throws {
        guard let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { throw fail("Key answer not readable") }
        guard obj["type"] as? String == type else { throw fail("Key answer is of the wrong kind") }
        guard let c = obj["challenge"] as? String, let got = base64URL(c) else { throw fail("Key answer has no challenge") }
        guard got == challenge else { throw fail("Key answer is for another request") }
    }

    private static func checkRp(_ auth: AuthData) throws {
        guard auth.rpIdHash == Data(SHA256.hash(data: Data(relyingParty.utf8))) else { throw fail("Key answer is for another app or site") }
        guard auth.flags & userPresent != 0 else { throw fail("The key was not touched") }
    }

    static func base64URL(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t.append("=") }
        return Data(base64Encoded: t)
    }

    struct Paired: Codable, Equatable {
        var id: Data
        var publicKey: Data
        var signCount: UInt32
    }

    /// Checks a new key's answer and returns what Lock it keeps of it.
    static func readRegistration(credentialId: Data, attestationObject: Data, clientDataJSON: Data, challenge: Data) throws -> Paired {
        try checkClientData(clientDataJSON, type: "webauthn.create", challenge: challenge)
        let (att, _) = try readCbor([UInt8](attestationObject))
        guard case .bytes(let authBytes)? = att[.text("authData")] else { throw fail("Key answer not readable") }
        let auth = try parseAuthData(authBytes)
        try checkRp(auth)
        guard let id = auth.credentialId, let key = auth.publicKey else { throw fail("Key ID missing") }
        guard id == credentialId else { throw fail("Key ID does not match") }
        return Paired(id: id, publicKey: key, signCount: auth.signCount)
    }

    /// Checks a key's answer at release: everything, including the ES256
    /// signature over authenticatorData + SHA-256(clientDataJSON). Returns
    /// the paired key it came from and its new counter.
    static func readAssertion(credentialId: Data, authenticatorData: Data, clientDataJSON: Data, signature: Data,
                              challenge: Data, keys: [Paired]) throws -> (Paired, UInt32) {
        guard let key = keys.first(where: { $0.id == credentialId }) else { throw fail("This is not one of your keys") }
        try checkClientData(clientDataJSON, type: "webauthn.get", challenge: challenge)
        let auth = try parseAuthData(authenticatorData)
        try checkRp(auth)
        // Keys count their uses; a count that goes backwards means a copied key.
        if auth.signCount != 0 || key.signCount != 0, auth.signCount <= key.signCount { throw fail("This key may have been copied") }
        let pub = try P256.Signing.PublicKey(x963Representation: key.publicKey)
        let sig = try P256.Signing.ECDSASignature(derRepresentation: signature)
        var message = authenticatorData
        message.append(contentsOf: SHA256.hash(data: clientDataJSON))
        guard pub.isValidSignature(sig, for: message) else { throw fail("This key did not answer correctly") }
        return (key, auth.signCount)
    }
}

// MARK: - The saved keys

enum SecurityKeys {
    enum Role: String, Codable { case main, backup }

    struct Key: Codable, Equatable, Identifiable {
        var paired: WebAuthn.Paired
        var role: Role
        var added: Date
        var id: Data { paired.id }
    }

    /// "Lost my keys", while its 48 hours run.
    struct Removal: Codable, Equatable { var startedAt: Date; var startHeight: Int }

    struct State: Codable, Equatable {
        var keys: [Key] = []
        var phraseNeedsKey = false
        var removal: Removal?
        /// Highest block height seen while fully synced (iPhone re-check R1).
        var heightSeen = 0
    }

    enum Failure: Error, CustomStringConvertible {
        case cancelled, duplicate, none, wrong(String), unreadable, failed(String)
        var description: String {
            switch self {
            case .cancelled: return "No key was used."
            case .duplicate: return "This key is already added."
            case .none: return "No security key is added."
            case .wrong(let why): return "\(why). Nothing was sent."
            case .unreadable: return "Lock it could not read your security keys. Nothing was shown or sent. Quit Lock it and open it again; if it stays like this, restore from your 24 words."
            case .failed(let why): return why
            }
        }
    }

    private static let service = "app.zecky.lockit.mac.seckeys"

    /// Reads the saved state. Anything unreadable throws instead of counting
    /// as "no keys" (iPhone re-check R2): a damaged entry never switches
    /// the keys off.
    static func load() throws -> State {
        guard let data = try KeyStore.read(service: service) else { return State() }
        guard let state = try? JSONDecoder().decode(State.self, from: data) else { throw Failure.unreadable }
        return state
    }

    private static func save(_ state: State) throws {
        if state.keys.isEmpty { try KeyStore.delete(service: service); return }
        try KeyStore.save(try JSONEncoder().encode(state), service: service)
    }

    static func erase() {
        try? KeyStore.delete(service: service)
        try? KeyStore.delete(service: heightService)
    }

    /// The highest height seen while synced, in its own small item: it
    /// changes with every block, and the key list is never rewritten that
    /// often (iPhone audit C-06). Its presence also marks that keys were set
    /// up: if it is there but the key list is gone, Lock it fails closed.
    private static let heightService = "app.zecky.lockit.mac.seckeysheight"
    private static var heightItem: Int? {
        guard let data = try? KeyStore.read(service: heightService) else { return nil }
        return Int(String(decoding: data, as: UTF8.self))
    }
    static var heightSeen: Int { max(heightItem ?? 0, (try? load().heightSeen) ?? 0) }

    /// Fails closed: an unreadable entry, or a height marker without a key
    /// list, counts as "keys present" (iPhone re-check R2).
    static var hasKeys: Bool {
        guard let state = try? load() else { return true }
        return !state.keys.isEmpty || heightItem != nil
    }
    static var keys: [Key] { (try? load().keys) ?? [] }

    // MARK: Asking a key

    @MainActor
    static func check() async throws {
        let state = try load()
        guard !state.keys.isEmpty else { throw heightItem != nil ? Failure.unreadable : Failure.none }
        let challenge = randomBytes(32)
        let answer = try await KeyRequest.assert(challenge: challenge, ids: state.keys.map(\.id))
        let found: (WebAuthn.Paired, UInt32)
        do {
            found = try WebAuthn.readAssertion(credentialId: answer.credentialId, authenticatorData: answer.authenticatorData,
                                               clientDataJSON: answer.clientDataJSON, signature: answer.signature,
                                               challenge: challenge, keys: state.keys.map(\.paired))
        } catch { throw Failure.wrong(String(describing: error)) }
        var next = try load()
        if let i = next.keys.firstIndex(where: { $0.id == found.0.id }) { next.keys[i].paired.signCount = found.1 }
        try save(next)
    }

    /// Adds a key. With keys already paired, one of them is asked first:
    /// otherwise someone could add their own key and use it to remove yours.
    /// The first key is guarded by the owner check on the screen.
    @MainActor
    static func add(role: Role) async throws {
        let current = try load()
        guard current.removal == nil else { throw Failure.failed("Cancel the key removal first, or wait until it is done.") }
        if !current.keys.isEmpty { try await check() }
        let challenge = randomBytes(32)
        let userId = randomBytes(16) // random: nothing about you is on the key
        let answer = try await KeyRequest.register(challenge: challenge, userId: userId)
        let paired: WebAuthn.Paired
        do {
            paired = try WebAuthn.readRegistration(credentialId: answer.credentialId, attestationObject: answer.attestationObject,
                                                   clientDataJSON: answer.clientDataJSON, challenge: challenge)
        } catch { throw Failure.wrong(String(describing: error)) }
        var next = try load()
        guard !next.keys.contains(where: { $0.id == paired.id }) else { throw Failure.duplicate }
        next.keys.append(Key(paired: paired, role: role, added: Date()))
        try save(next)
        LockLog.add(.keys, role == .main ? "Security key added" : "Backup security key added")
    }

    /// Removes one key, after a tap of any paired key.
    @MainActor
    static func remove(_ id: Data) async throws {
        try await check()
        var next = try load()
        next.keys.removeAll { $0.id == id }
        if next.keys.count < LockRules.phraseKeyMinKeys { next.phraseNeedsKey = false }
        if next.keys.isEmpty {
            erase()
            LockLog.add(.keys, "Security key removed")
            return
        }
        try save(next)
        LockLog.add(.keys, "Security key removed")
    }

    @MainActor
    static func setPhraseNeedsKey(_ on: Bool) async throws {
        var next = try load()
        if on {
            guard next.keys.count >= LockRules.phraseKeyMinKeys else { throw Failure.failed("Add a backup key first.") }
        } else {
            try await check()
            next = try load()
        }
        next.phraseNeedsKey = on
        try save(next)
        LockLog.add(.keys, on ? "Security key for the recovery phrase: on" : "Security key for the recovery phrase: off")
    }

    static var phraseNeedsKey: Bool { (try? load().phraseNeedsKey) ?? true }

    // MARK: "Lost my keys"

    /// Remembers the highest height seen while fully synced, so a server
    /// that reports a lower one cannot shorten a removal (R1).
    static func noteSyncedHeight(_ height: Int) {
        guard height > 0, (try? load().keys.isEmpty == false) == true, height > (heightItem ?? 0) else { return }
        try? KeyStore.save(Data(String(height).utf8), service: heightService)
    }

    static var removal: Removal? { try? load().removal }

    static func startRemoval(syncedHeight: Int) throws {
        var s = try load()
        guard let start = LockRules.removalStartHeight(synced: syncedHeight, seen: heightSeen) else {
            throw Failure.failed(syncedHeight <= 0
                ? "Wait until Lock it is up to date, then try again."
                : "This server is behind what Lock it has seen before. Switch back to your usual server, then try again.")
        }
        s.removal = Removal(startedAt: Date(), startHeight: start)
        try save(s)
        LockLog.add(.keys, "Lost my keys: removal of all security keys started (48 hours)")
    }

    /// Changing the server while a removal runs starts the 48 hours again (R1).
    static func restartRemovalIfRunning() {
        guard var s = try? load(), let r = s.removal else { return }
        s.removal = Removal(startedAt: Date(), startHeight: max(r.startHeight, heightSeen))
        try? save(s)
    }

    @MainActor
    static func cancelRemoval() async throws {
        try await check()
        var s = try load()
        s.removal = nil
        try save(s)
        LockLog.add(.keys, "Lost my keys: removal cancelled")
    }

    /// Finishes the removal once both the network and the clock show 48
    /// hours, and only on one of the built-in public servers over TLS: a
    /// server of one's own could report blocks that do not exist (iPhone
    /// audit C-28).
    static func finishRemovalIfDue(syncedHeight: Int) -> Bool {
        guard Server.isBuiltIn,
              let s = try? load(), LockRules.removalDue(s.removal, now: Date(), networkHeight: syncedHeight) else { return false }
        erase()
        LockLog.add(.keys, "Lost my keys: all security keys removed after 48 hours")
        return true
    }

    static func randomBytes(_ n: Int) -> Data {
        var b = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
        return Data(b)
    }
}

// MARK: - Apple's security key window

@MainActor
final class KeyRequest: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    struct Registration { let credentialId: Data; let attestationObject: Data; let clientDataJSON: Data }
    struct Assertion { let credentialId: Data; let authenticatorData: Data; let clientDataJSON: Data; let signature: Data }

    private var continuation: CheckedContinuation<ASAuthorization, Error>?
    private var controller: ASAuthorizationController?
    private static var current: KeyRequest?

    private static func run(_ request: ASAuthorizationRequest) async throws -> ASAuthorization {
        let handler = KeyRequest()
        current = handler
        defer { current = nil }
        return try await withCheckedThrowingContinuation { c in
            handler.continuation = c
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = handler
            controller.presentationContextProvider = handler
            handler.controller = controller
            controller.performRequests()
        }
    }

    static func register(challenge: Data, userId: Data) async throws -> Registration {
        let provider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: WebAuthn.relyingParty)
        let request = provider.createCredentialRegistrationRequest(challenge: challenge, displayName: "Zecky Lock it",
                                                                    name: "Zecky Lock it", userID: userId)
        request.credentialParameters = [ASAuthorizationPublicKeyCredentialParameters(algorithm: .ES256)]
        request.residentKeyPreference = .discouraged
        request.userVerificationPreference = .discouraged
        request.attestationPreference = .none
        let auth = try await run(request)
        guard let c = auth.credential as? ASAuthorizationSecurityKeyPublicKeyCredentialRegistration,
              let attestation = c.rawAttestationObject else { throw SecurityKeys.Failure.failed("Unexpected answer from the security key.") }
        return Registration(credentialId: c.credentialID, attestationObject: attestation, clientDataJSON: c.rawClientDataJSON)
    }

    static func assert(challenge: Data, ids: [Data]) async throws -> Assertion {
        let provider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: WebAuthn.relyingParty)
        let request = provider.createCredentialAssertionRequest(challenge: challenge)
        request.allowedCredentials = ids.map {
            ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(
                credentialID: $0, transports: ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport.allSupported)
        }
        request.userVerificationPreference = .discouraged
        let auth = try await run(request)
        guard let c = auth.credential as? ASAuthorizationSecurityKeyPublicKeyCredentialAssertion,
              let data = c.rawAuthenticatorData, let sig = c.signature
        else { throw SecurityKeys.Failure.failed("Unexpected answer from the security key.") }
        return Assertion(credentialId: c.credentialID, authenticatorData: data, clientDataJSON: c.rawClientDataJSON, signature: sig)
    }

    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated { NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor() }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        MainActor.assumeIsolated { continuation?.resume(returning: authorization); continuation = nil }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        MainActor.assumeIsolated {
            let cancelled = (error as? ASAuthorizationError)?.code == .canceled
            continuation?.resume(throwing: cancelled ? SecurityKeys.Failure.cancelled
                                                     : SecurityKeys.Failure.failed("The key could not be read: \(error.localizedDescription)"))
            continuation = nil
        }
    }
}

#if DEBUG

/// The same read-only check, through libfido2 (debug builds only): proves
/// the pinned library is linked and talks to the key from the sandbox.
enum FidoLibProbe {
    static func run() async -> String {
        await withCheckedContinuation { c in
            Thread { c.resume(returning: probe()) }.start()
        }
    }

    private static func text(_ r: Int32) -> String { String(cString: fido_strerr(r)) }

    private static func strings(_ p: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, _ n: Int) -> [String] {
        guard let p else { return [] }
        return (0..<n).compactMap { p[$0].map { String(cString: $0) } }
    }

    private static func probe() -> String {
        fido_init(0)
        var lines = ["libfido2 (pinned 1.17.0)"]
        guard let list = fido_dev_info_new(8) else { return "libfido2: no memory for the device list" }
        var listRef: OpaquePointer? = list
        defer { fido_dev_info_free(&listRef, 8) }
        var found = 0
        var r = fido_dev_info_manifest(list, 8, &found)
        guard r == FIDO_OK, found > 0, let info = fido_dev_info_ptr(list, 0), let path = fido_dev_info_path(info) else {
            return (lines + ["No FIDO key found (\(text(r)))."]).joined(separator: "\n")
        }
        if let product = fido_dev_info_product_string(info) { lines.append("Key: \(String(cString: product))") }
        guard let dev = fido_dev_new() else { return "libfido2: no memory for the device" }
        var devRef: OpaquePointer? = dev
        defer { fido_dev_free(&devRef) }
        r = fido_dev_open(dev, path)
        guard r == FIDO_OK else { return (lines + ["Opening the key failed: \(text(r))"]).joined(separator: "\n") }
        defer { fido_dev_close(dev) }
        lines.append("Opening the key: OK")
        guard let ci = fido_cbor_info_new() else { return "libfido2: no memory for the info" }
        var ciRef: OpaquePointer? = ci
        defer { fido_cbor_info_free(&ciRef) }
        r = fido_dev_get_cbor_info(dev, ci)
        guard r == FIDO_OK else { return (lines + ["GetInfo failed: \(text(r))"]).joined(separator: "\n") }
        lines.append("Versions: " + strings(fido_cbor_info_versions_ptr(ci), fido_cbor_info_versions_len(ci)).joined(separator: ", "))
        let ext = strings(fido_cbor_info_extensions_ptr(ci), fido_cbor_info_extensions_len(ci))
        lines.append("Extensions: " + ext.joined(separator: ", "))
        lines.append("hmac-secret: " + (ext.contains("hmac-secret") ? "yes" : "NO"))
        lines.append("largeBlobKey: " + (ext.contains("largeBlobKey") ? "yes" : "NO"))
        let names = strings(fido_cbor_info_options_name_ptr(ci), fido_cbor_info_options_len(ci))
        if let values = fido_cbor_info_options_value_ptr(ci) {
            lines.append("Options: " + names.enumerated().map { "\($0.element)=\(values[$0.offset])" }.joined(separator: ", "))
        }
        lines.append("Large blob storage: \(fido_cbor_info_maxlargeblob(ci)) bytes")
        let fw = fido_cbor_info_fwversion(ci)
        lines.append("Firmware: \(fw >> 16).\(fw >> 8 & 0xFF).\(fw & 0xFF)")
        return lines.joined(separator: "\n")
    }
}

// MARK: - FIDO key probe (debug builds only, read-only)

/// Finds a FIDO key over USB and reads what it supports (CTAP2
/// authenticatorGetInfo). It never writes to the key and asks for no PIN.
/// It answers whether a sandboxed Lock it may talk to a key directly
/// (docs/passphrase.md, 6.2) and what the key reports (hmac-secret,
/// largeBlob, firmware). Plain IOKit HID, no new libraries.
enum FidoProbe {
    static func run() async -> String {
        await withCheckedContinuation { c in
            Thread { c.resume(returning: probe()) }.start()
        }
    }

    private final class Inbox {
        var packets: [[UInt8]] = []
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    }

    private static func probe() -> String {
        var lines: [String] = []
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [kIOHIDPrimaryUsagePageKey: 0xF1D0, kIOHIDPrimaryUsageKey: 0x01]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        let opened = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        lines.append("HID manager: " + (opened == kIOReturnSuccess ? "open" : String(format: "refused 0x%08x", opened)))
        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, let device = devices.first else {
            lines.append("No FIDO key found. Plug in the YubiKey and try again.")
            return lines.joined(separator: "\n")
        }
        let name = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "?"
        let version = IOHIDDeviceGetProperty(device, kIOHIDVersionNumberKey as CFString) as? Int ?? 0
        lines.append("Key: \(name), USB version 0x\(String(version, radix: 16))")
        let status = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard status == kIOReturnSuccess else {
            lines.append(String(format: "Opening the key was refused: 0x%08x (sandbox or privacy setting)", status))
            return lines.joined(separator: "\n")
        }
        defer { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        lines.append("Opening the key: OK")

        let inbox = Inbox()
        defer { inbox.buffer.deallocate() }
        IOHIDDeviceRegisterInputReportCallback(device, inbox.buffer, 64, { context, _, _, _, _, report, length in
            guard let context else { return }
            let box = Unmanaged<Inbox>.fromOpaque(context).takeUnretainedValue()
            box.packets.append(Array(UnsafeBufferPointer(start: report, count: length)))
        }, Unmanaged.passUnretained(inbox).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        defer { IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue) }

        do {
            // CTAPHID_INIT on the broadcast channel, then GetInfo on ours.
            let nonce = (0..<8).map { _ in UInt8.random(in: 0...255) }
            try send(device, cid: 0xFFFF_FFFF, cmd: 0x86, payload: nonce)
            let initReply = try receive(inbox, cid: 0xFFFF_FFFF)
            guard initReply.payload.count >= 17, Array(initReply.payload[0..<8]) == nonce else { throw ProbeError("INIT answer did not match") }
            let cid = initReply.payload[8..<12].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            try send(device, cid: cid, cmd: 0x90, payload: [0x04])
            let info = try receive(inbox, cid: cid)
            guard let first = info.payload.first else { throw ProbeError("empty GetInfo answer") }
            guard first == 0 else { throw ProbeError(String(format: "GetInfo status 0x%02x", first)) }
            let (map, _) = try WebAuthn.readCbor(Array(info.payload.dropFirst()))
            lines.append(contentsOf: describe(map))
        } catch {
            lines.append("Talking to the key failed: \(error)")
        }
        return lines.joined(separator: "\n")
    }

    struct ProbeError: Error, CustomStringConvertible { let description: String; init(_ d: String) { description = d } }

    private static func send(_ device: IOHIDDevice, cid: UInt32, cmd: UInt8, payload: [UInt8]) throws {
        var packets: [[UInt8]] = []
        let head = [UInt8(cid >> 24 & 0xFF), UInt8(cid >> 16 & 0xFF), UInt8(cid >> 8 & 0xFF), UInt8(cid & 0xFF)]
        var rest = payload[...]
        packets.append(head + [cmd, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)] + rest.prefix(57))
        rest = rest.dropFirst(57)
        var seq: UInt8 = 0
        while !rest.isEmpty {
            packets.append(head + [seq] + rest.prefix(59)); rest = rest.dropFirst(59); seq += 1
        }
        for var packet in packets {
            packet += [UInt8](repeating: 0, count: 64 - packet.count)
            let r = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, packet, packet.count)
            guard r == kIOReturnSuccess else { throw ProbeError(String(format: "sending refused 0x%08x", r)) }
        }
    }

    private static func receive(_ inbox: Inbox, cid: UInt32, timeout: TimeInterval = 5) throws -> (cmd: UInt8, payload: [UInt8]) {
        let until = Date().addingTimeInterval(timeout)
        var cmd: UInt8 = 0, total = -1
        var data: [UInt8] = []
        while Date() < until {
            CFRunLoopRunInMode(.defaultMode, 0.05, true)
            while !inbox.packets.isEmpty {
                let p = inbox.packets.removeFirst()
                guard p.count >= 7 else { continue }
                let pc = p[0..<4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                guard pc == cid else { continue }
                if p[4] & 0x80 != 0 {
                    if p[4] == 0xBB { continue } // keepalive
                    cmd = p[4]; total = Int(p[5]) << 8 | Int(p[6])
                    data = Array(p[7...])
                } else if total >= 0 {
                    data += p[5...]
                }
                if total >= 0 && data.count >= total {
                    if cmd == 0xBF { throw ProbeError(String(format: "key error 0x%02x", data.first ?? 0)) }
                    return (cmd, Array(data.prefix(total)))
                }
            }
        }
        throw ProbeError("no answer from the key within \(Int(timeout)) s")
    }

    private static func describe(_ map: WebAuthn.Cbor) -> [String] {
        var out: [String] = []
        func texts(_ key: Int) -> [String] {
            if case .array(let a)? = map[.int(key)] { return a.compactMap { if case .text(let t) = $0 { return t }; return nil } }
            return []
        }
        out.append("Versions: " + texts(1).joined(separator: ", "))
        let ext = texts(2)
        out.append("Extensions: " + ext.joined(separator: ", "))
        out.append("hmac-secret: " + (ext.contains("hmac-secret") ? "yes" : "NO"))
        out.append("largeBlobKey: " + (ext.contains("largeBlobKey") ? "yes" : "NO"))
        if case .map(let options)? = map[.int(4)] {
            let o = options.compactMap { pair -> String? in
                if case .text(let k) = pair.0, case .bool(let v) = pair.1 { return "\(k)=\(v)" }
                return nil
            }
            out.append("Options: " + o.joined(separator: ", "))
        }
        if case .int(let n)? = map[.int(11)] { out.append("Large blob storage: \(n) bytes") }
        if case .int(let n)? = map[.int(13)] { out.append("Minimum PIN length: \(n)") }
        if case .int(let f)? = map[.int(14)] { out.append("Firmware: \(f >> 16).\(f >> 8 & 0xFF).\(f & 0xFF)") }
        return out
    }
}
#endif

// MARK: - The 25th word on a YubiKey (docs/passphrase.md, sections 6 and 7)

/// The open format "words + YubiKey" v1, free of any library: the salt the
/// key computes with, the wrapping key, and the copy stored on the key.
/// Another wallet can check its own code against the test values in
/// ZeckyLockItTests (testTwentyFifthWordOnAKeyFormat).
enum KeyWordFormat {
    static let version: UInt8 = 1
    /// The PRF input; also the associated data of the copy.
    static let label = Data("zecky.app/25th-word/v1".utf8)
    static let info = Data("zecky 25th word wrap v1".utf8)

    /// hmac-secret salt1 = SHA-256("WebAuthn PRF" || 0x00 || label), as a
    /// browser derives it from a PRF input, so both routes agree.
    static var salt: Data {
        var d = Data("WebAuthn PRF".utf8); d.append(0); d.append(label)
        return Data(SHA256.hash(data: d))
    }

    /// The key result (32 bytes from the key) is input for a key, not the key.
    static func wrappingKey(keyResult: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: keyResult), salt: Data(),
                               info: info, outputByteCount: 32)
    }

    struct Failure: Error, CustomStringConvertible { let description: String }

    /// 0x01 || nonce (12) || ChaCha20-Poly1305(word, aad = label) || tag (16).
    static func wrap(_ word: String, keyResult: Data, nonce: ChaChaPoly.Nonce = ChaChaPoly.Nonce()) throws -> Data {
        let box = try ChaChaPoly.seal(Data(word.utf8), using: wrappingKey(keyResult: keyResult), nonce: nonce, authenticating: label)
        return Data([version]) + box.combined
    }

    /// The 25th word, or a plain failure when the key or the copy is wrong.
    static func unwrap(_ blob: Data, keyResult: Data) throws -> String {
        guard blob.count > 1 + 12 + 16, blob.first == version else { throw Failure(description: "This key holds no 25th word in a format Lock it knows.") }
        guard let box = try? ChaChaPoly.SealedBox(combined: blob.dropFirst()),
              let plain = try? ChaChaPoly.open(box, using: wrappingKey(keyResult: keyResult), authenticating: label),
              let word = String(data: plain, encoding: .utf8) else {
            throw Failure(description: "This key holds no 25th word for this wallet.")
        }
        return word
    }

    /// A 25th word made by Lock it: 6 words from the BIP39 English list
    /// (66 random bits), lowercase, one space between.
    static func makeWord(random: [UInt8]? = nil) throws -> String {
        let list = try Mnemonic.words.get()
        // Entropy.secure gives 16 to 32 bytes; the first 9 (66 bits used) are enough.
        let bytes = try random ?? Entropy.secure(16)
        guard bytes.count >= 9 else { throw Failure(description: "Not enough randomness for the 25th word.") }
        var bits: [Bool] = []
        for byte in bytes.prefix(9) { for i in (0..<8).reversed() { bits.append(byte >> i & 1 == 1) } }
        return (0..<6).map { w in
            list[bits[w * 11..<w * 11 + 11].reduce(0) { $0 << 1 | ($1 ? 1 : 0) }]
        }.joined(separator: " ")
    }
}

/// The YubiKey itself, through libfido2: set a PIN, keep a locked copy of
/// the 25th word on a key, read it back, remove it. Every call waits for the
/// key (and its touch), so it runs off the main thread. Nothing is logged.
enum KeyWordDevice {
    static let relyingParty = "zecky.app"

    struct Failure: Error, CustomStringConvertible { let description: String }

    /// What Lock it remembers about a key (no secrets): for Settings.
    struct Registered: Codable, Equatable {
        var credentialID: Data
        var userID: Data
        var added: Date
        /// Which wallet's 25th word, for the list in Settings. Not on the key.
        var walletName: String? = nil
    }

    private static func fail(_ what: String, _ r: Int32) -> Failure {
        if r == FIDO_ERR_PIN_INVALID { return Failure(description: "Wrong PIN. Nothing was changed.") }
        if r == FIDO_ERR_PIN_BLOCKED || r == FIDO_ERR_PIN_AUTH_BLOCKED {
            return Failure(description: "The key's PIN is blocked after too many wrong tries.")
        }
        if r == FIDO_ERR_ACTION_TIMEOUT || r == FIDO_ERR_USER_ACTION_TIMEOUT { return Failure(description: "The key was not touched in time.") }
        if r == FIDO_ERR_NO_CREDENTIALS { return Failure(description: "This key holds no 25th word for Lock it.") }
        return Failure(description: "\(what) failed: \(String(cString: fido_strerr(r))).")
    }

    /// Runs `body` on its own thread with the first FIDO key opened.
    static func withKey<T>(_ body: @escaping (OpaquePointer) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            Thread {
                do { c.resume(returning: try open(body)) } catch { c.resume(throwing: error) }
            }.start()
        }
    }

    private static func open<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        fido_init(0)
        guard let list = fido_dev_info_new(8) else { throw Failure(description: "No memory for the key list.") }
        var listRef: OpaquePointer? = list
        defer { fido_dev_info_free(&listRef, 8) }
        var found = 0
        let r = fido_dev_info_manifest(list, 8, &found)
        guard r == FIDO_OK, found > 0, let info = fido_dev_info_ptr(list, 0), let path = fido_dev_info_path(info) else {
            throw Failure(description: "No YubiKey found. Plug it in and try again.")
        }
        guard found == 1 else { throw Failure(description: "More than one security key is plugged in. Keep only one plugged in.") }
        guard let dev = fido_dev_new() else { throw Failure(description: "No memory for the key.") }
        var devRef: OpaquePointer? = dev
        defer { fido_dev_free(&devRef) }
        let o = fido_dev_open(dev, path)
        guard o == FIDO_OK else { throw fail("Opening the key", o) }
        defer { fido_dev_close(dev) }
        return try body(dev)
    }

    static func hasPin(_ dev: OpaquePointer) -> Bool { fido_dev_has_pin(dev) }

    static func setPin(_ dev: OpaquePointer, _ pin: String) throws {
        let r = fido_dev_set_pin(dev, pin, nil)
        guard r == FIDO_OK else { throw fail("Setting the PIN", r) }
    }

    /// What Settings shows about the key's PIN. No secrets.
    struct PinState: Equatable {
        var hasPin: Bool
        /// Wrong tries left before the key blocks its PIN (8 when unused).
        var triesLeft: Int?
        /// The shortest PIN this key accepts (4 on a YubiKey 5, 6 on FIPS keys).
        var minLength: Int
    }

    static func pinState() async throws -> PinState {
        try await withKey { dev in
            let has = fido_dev_has_pin(dev)
            var tries: Int32 = 0
            let left: Int? = has && fido_dev_get_retry_count(dev, &tries) == FIDO_OK ? Int(tries) : nil
            var minLength = 4
            if let info = fido_cbor_info_new() {
                var ref: OpaquePointer? = info
                defer { fido_cbor_info_free(&ref) }
                if fido_dev_get_cbor_info(dev, info) == FIDO_OK {
                    let m = fido_cbor_info_minpinlen(info)
                    if m >= 4 && m <= 63 { minLength = Int(m) }
                }
            }
            return PinState(hasPin: has, triesLeft: left, minLength: minLength)
        }
    }

    /// The rules a new key PIN must meet, in plain words (nil: fine).
    /// FIDO2: at least `minLength` characters, at most 63 bytes.
    static func pinProblem(_ pin: String, again: String, minLength: Int = 4) -> String? {
        if pin.isEmpty { return "Type a PIN." }
        if pin.count < minLength { return "At least \(minLength) digits or letters." }
        if pin.utf8.count > 63 { return "At most 63 characters." }
        if pin.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) {
            return "The PIN has an invisible character."
        }
        if again != pin { return "The two PINs are not the same." }
        return nil
    }

    /// Sets the first PIN on a key that has none. Never changes an existing PIN.
    static func setFirstPin(_ pin: String) async throws {
        try await withKey { dev in
            guard !fido_dev_has_pin(dev) else { throw Failure(description: "This key already has a PIN. Nothing was changed.") }
            try setPin(dev, pin)
        }
    }

    private static func randomBytes(_ n: Int) throws -> [UInt8] { try Entropy.secure(n) }

    /// One credential for zecky.app on this key, always behind the PIN
    /// (credProtect: UV required), with hmac-secret and largeBlobKey.
    private static func makeCredential(_ dev: OpaquePointer, pin: String) throws -> (id: Data, user: Data) {
        guard let cred = fido_cred_new() else { throw Failure(description: "No memory for the credential.") }
        var ref: OpaquePointer? = cred
        defer { fido_cred_free(&ref) }
        let user = try randomBytes(16), hash = try randomBytes(32)
        var r = fido_cred_set_type(cred, COSE_ES256)
        if r == FIDO_OK { r = fido_cred_set_clientdata_hash(cred, hash, hash.count) }
        if r == FIDO_OK { r = fido_cred_set_rp(cred, relyingParty, "Zecky Lock it") }
        if r == FIDO_OK { r = fido_cred_set_user(cred, user, user.count, "Lock it 25th word", "Zecky Lock it", nil) }
        if r == FIDO_OK { r = fido_cred_set_rk(cred, FIDO_OPT_TRUE) }
        if r == FIDO_OK { r = fido_cred_set_extensions(cred, FIDO_EXT_HMAC_SECRET | FIDO_EXT_LARGEBLOB_KEY | FIDO_EXT_CRED_PROTECT) }
        if r == FIDO_OK { r = fido_cred_set_prot(cred, FIDO_CRED_PROT_UV_REQUIRED) }
        guard r == FIDO_OK else { throw fail("Preparing the credential", r) }
        let made = fido_dev_make_cred(dev, cred, pin)
        guard made == FIDO_OK else { throw fail("Making the credential", made) }
        guard let id = fido_cred_id_ptr(cred), fido_cred_id_len(cred) > 0 else { throw Failure(description: "The key gave no credential.") }
        return (Data(bytes: id, count: fido_cred_id_len(cred)), Data(user))
    }

    /// For each zecky.app credential this key holds (or only `credential`):
    /// the key result (hmac-secret with the format's salt) and its largeBlobKey.
    private static func readSecrets(_ dev: OpaquePointer, pin: String, credential: Data? = nil) throws -> [(id: Data, user: Data, keyResult: Data, blobKey: Data)] {
        guard let a = fido_assert_new() else { throw Failure(description: "No memory for the check.") }
        var ref: OpaquePointer? = a
        defer { fido_assert_free(&ref) }
        let hash = try randomBytes(32), salt = [UInt8](KeyWordFormat.salt)
        var r = fido_assert_set_rp(a, relyingParty)
        if r == FIDO_OK { r = fido_assert_set_clientdata_hash(a, hash, hash.count) }
        if r == FIDO_OK, let credential { r = credential.withUnsafeBytes { fido_assert_allow_cred(a, $0.bindMemory(to: UInt8.self).baseAddress, credential.count) } }
        if r == FIDO_OK { r = fido_assert_set_extensions(a, FIDO_EXT_HMAC_SECRET | FIDO_EXT_LARGEBLOB_KEY) }
        if r == FIDO_OK { r = fido_assert_set_hmac_salt(a, salt, salt.count) }
        guard r == FIDO_OK else { throw fail("Preparing the check", r) }
        let got = fido_dev_get_assert(dev, a, pin)
        guard got == FIDO_OK else { throw fail("Reading the key", got) }
        var out: [(Data, Data, Data, Data)] = []
        for i in 0..<fido_assert_count(a) {
            // The PIN was used (UV): the key result is the one made with the PIN.
            guard fido_assert_flags(a, i) & 0x04 != 0 else { throw Failure(description: "The key answered without the PIN.") }
            guard let h = fido_assert_hmac_secret_ptr(a, i), fido_assert_hmac_secret_len(a, i) == 32,
                  let k = fido_assert_largeblob_key_ptr(a, i), fido_assert_largeblob_key_len(a, i) == 32 else { continue }
            let id = fido_assert_id_ptr(a, i).map { Data(bytes: $0, count: fido_assert_id_len(a, i)) } ?? Data()
            let user = fido_assert_user_id_ptr(a, i).map { Data(bytes: $0, count: fido_assert_user_id_len(a, i)) } ?? Data()
            out.append((id, user, Data(bytes: h, count: 32), Data(bytes: k, count: 32)))
        }
        return out
    }

    /// Puts a locked copy of `word` on the key (PIN and two touches), reads
    /// it back and checks it opens to the same word before saying done.
    static func store(_ word: String, pin: String, on dev: OpaquePointer) throws -> Registered {
        let made = try makeCredential(dev, pin: pin)
        guard let secrets = try readSecrets(dev, pin: pin, credential: made.id).first else {
            _ = fido_credman_del_dev_rk(dev, [UInt8](made.id), made.id.count, pin)
            throw Failure(description: "The key gave no secret for the new credential.")
        }
        let blob = try KeyWordFormat.wrap(word, keyResult: secrets.keyResult)
        let key = [UInt8](secrets.blobKey), bytes = [UInt8](blob)
        let r = fido_dev_largeblob_set(dev, key, key.count, bytes, bytes.count, pin)
        guard r == FIDO_OK else {
            _ = fido_credman_del_dev_rk(dev, [UInt8](made.id), made.id.count, pin)
            throw fail("Writing the copy to the key", r)
        }
        // Read back and open before trusting it.
        var out: UnsafeMutablePointer<UInt8>?
        var len = 0
        let g = fido_dev_largeblob_get(dev, key, key.count, &out, &len)
        defer { if let out { memset(out, 0, len); free(out) } }
        guard g == FIDO_OK, let out, try KeyWordFormat.unwrap(Data(bytes: out, count: len), keyResult: secrets.keyResult) == word else {
            throw Failure(description: "The copy on the key could not be read back. Remove this key in Settings and add it again.")
        }
        return Registered(credentialID: made.id, userID: made.user, added: Date())
    }

    /// One 25th word found on a key, with the entry that holds it.
    struct Found { let word: String; let registered: Registered }

    /// The 25th words this key holds for Lock it (PIN and one touch).
    static func read(pin: String, on dev: OpaquePointer) throws -> [Found] {
        var found: [Found] = []
        for s in try readSecrets(dev, pin: pin) {
            let key = [UInt8](s.blobKey)
            var out: UnsafeMutablePointer<UInt8>?
            var len = 0
            guard fido_dev_largeblob_get(dev, key, key.count, &out, &len) == FIDO_OK, let out else { continue }
            defer { memset(out, 0, len); free(out) }
            if let word = try? KeyWordFormat.unwrap(Data(bytes: out, count: len), keyResult: s.keyResult) {
                found.append(Found(word: word, registered: Registered(credentialID: s.id, userID: s.user, added: Date())))
            }
        }
        guard !found.isEmpty else { throw Failure(description: "This key holds no 25th word for Lock it.") }
        return found
    }

    /// The zecky.app entries on this key (PIN, no touch), via credential management.
    private static func entryIDs(_ dev: OpaquePointer, pin: String) throws -> [Data] {
        guard let rk = fido_credman_rk_new() else { throw Failure(description: "No memory for the key's list.") }
        var ref: OpaquePointer? = rk
        defer { fido_credman_rk_free(&ref) }
        let r = fido_credman_get_dev_rk(dev, relyingParty, rk, pin)
        if r == FIDO_ERR_NO_CREDENTIALS { return [] }
        guard r == FIDO_OK else { throw fail("Reading the key's list", r) }
        return (0..<fido_credman_rk_count(rk)).compactMap { i in
            guard let c = fido_credman_rk(rk, i), let id = fido_cred_id_ptr(c) else { return nil }
            return Data(bytes: id, count: fido_cred_id_len(c))
        }
    }

    /// Copies a 25th word to a spare key. Refuses the key it came from:
    /// a second copy on the same key is no spare.
    static func storeOnSpare(_ word: String, pin: String, notOn first: Data) async throws -> Registered {
        try await withKey { dev in
            guard fido_dev_has_pin(dev) else { throw Failure(description: "This key has no PIN yet. Set one above first.") }
            if try entryIDs(dev, pin: pin).contains(first) {
                throw Failure(description: "This is the key the word came from. Unplug it and plug in the spare.")
            }
            return try store(word, pin: pin, on: dev)
        }
    }

    /// Removes one 25th word's copy from the plugged-in key (PIN, touch).
    static func remove(_ registered: Registered, pin: String) async throws {
        try await withKey { dev in try remove(registered, pin: pin, on: dev) }
    }

    /// Reads from the one plugged-in key (PIN, touch once), off the main thread.
    static func read(pin: String) async throws -> [Found] {
        try await withKey { dev in
            guard fido_dev_has_pin(dev) else { throw Failure(description: "This key has no PIN, so it holds no 25th word for Lock it.") }
            return try read(pin: pin, on: dev)
        }
    }

    /// Removes the copy and its credential from the key (PIN and touch).
    static func remove(_ registered: Registered, pin: String, on dev: OpaquePointer) throws {
        if let s = try? readSecrets(dev, pin: pin, credential: registered.credentialID).first {
            let key = [UInt8](s.blobKey)
            _ = fido_dev_largeblob_remove(dev, key, key.count, pin)
        }
        let id = [UInt8](registered.credentialID)
        let r = fido_credman_del_dev_rk(dev, id, id.count, pin)
        guard r == FIDO_OK || r == FIDO_ERR_NO_CREDENTIALS else { throw fail("Removing the credential", r) }
    }
}

/// Which YubiKeys hold a copy of the 25th word: IDs and dates only, never a
/// secret. For the key list in Settings; erased with Erase everything.
enum KeyWordKeys {
    nonisolated static let key = "app.zecky.lockit.mac.keyWordKeys"
    static var all: [KeyWordDevice.Registered] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([KeyWordDevice.Registered].self, from: data)) ?? []
    }
    static func add(_ registered: KeyWordDevice.Registered) {
        var list = all
        list.removeAll { $0.credentialID == registered.credentialID }
        list.append(registered)
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }
    static func erase() { UserDefaults.standard.removeObject(forKey: key) }
    static func forget(_ credentialID: Data) {
        let list = all.filter { $0.credentialID != credentialID }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }
    static func name(of credentialID: Data) -> String? {
        all.first { $0.credentialID == credentialID }?.walletName
    }
}

extension KeyWordDevice {
    /// Store `word` on the one plugged-in key (PIN, touch twice), off the main thread.
    static func store(_ word: String, pin: String) async throws -> Registered {
        try await withKey { dev in
            guard fido_dev_has_pin(dev) else { throw Failure(description: "This key has no PIN yet. Set one in Settings › Security › YubiKey first.") }
            return try store(word, pin: pin, on: dev)
        }
    }
}
