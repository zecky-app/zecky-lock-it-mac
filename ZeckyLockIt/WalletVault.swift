import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The wallet's secret part: phrase and birthday. Only ever held in memory
/// for as long as it is needed, never kept for the whole session.
struct StoredWallet: Codable, Equatable {
    var phrase: String
    var birthday: Int
    /// The 25th word (BIP39 passphrase), exactly as typed; nil for none.
    /// Sealed in the same box as the words. Wallets saved before it existed
    /// have no such field and read as nil (docs/passphrase.md).
    var passphrase: String? = nil

    /// The 64-byte BIP39 seed, with the 25th word when there is one. Every
    /// place that needs the seed goes through here, so none can forget it.
    func seed() throws -> [UInt8] {
        try Mnemonic.seed(from: phrase, passphrase: passphrase ?? "")
    }
}

/// The recovery phrase, sealed.
///
/// On a Mac with a Secure Enclave (Apple silicon, or Intel with a T2 chip)
/// the phrase is encrypted with a key that is created inside the Secure
/// Enclave and never leaves it. That key only works on this Mac, and only
/// after Touch ID or the Mac password. Without it the stored data is
/// unreadable, also for Zecky Lock it itself.
///
/// On a Mac without a Secure Enclave the phrase sits in a Keychain item that
/// itself requires Touch ID or the Mac password to be read.
///
/// Both are "this device only", never synced and never in a backup. The
/// birthday is stored next to it in the open: it is not a secret, and lets
/// the wallet start without unsealing anything.
enum WalletVault {
    private static let checkService = "app.zecky.lockit.mac.phrase-unconfirmed"
    /// The sealed phrase (Secure Enclave) and its key's wrapped form.
    private static let sealedService = "app.zecky.lockit.mac.sealed"
    /// The phrase behind Touch ID, on Macs without a Secure Enclave.
    private static let guardedService = "app.zecky.lockit.mac.guarded"
    /// Birthday and how the phrase is sealed. No secrets.
    private static let infoService = "app.zecky.lockit.mac.wallet-info"
    /// Domain separation for the key derivation. Never change.
    private static let sealInfo = Data("zecky-lockit-seal-v1".utf8)

    enum Kind: String, Codable { case secureEnclave, keychain }

    private struct Info: Codable { var birthday: Int; var kind: Kind; var hasCode: Bool?; var usesPassword: Bool? }
    /// The sealed phrase while a new code is checked, before it replaces the old seal.
    private static let stagingService = "app.zecky.lockit.mac.sealed-staging"
    /// Wrong codes in a row, and until when the next try has to wait.
    private static let triesService = "app.zecky.lockit.mac.code-tries"
    /// Wrong codes in a row, and the wait they set. The wait counts by the
    /// clock and by blocks, like the time lock, so moving this Mac's clock
    /// forward does not end it (audit WP2-04). An item from an earlier build
    /// has no `since`: it counts by the clock only, once.
    struct Tries: Codable {
        var count: Int
        var until: Date?
        var since: Date? = nil
        var wait: TimeInterval? = nil
        var height: Int? = nil

        /// When a new try may be made; nil when it may be made now.
        func waitEnds(now: Date, tip: Int) -> Date? {
            guard let until else { return nil }
            guard let since, let wait else { return until > now ? until : nil }
            if TimeLock.passed(wait, since: since, height: height, now: now, tip: tip) { return nil }
            return max(until, now.addingTimeInterval(TimeLock.blocksLeft(wait, height: height, tip: tip)))
        }

        /// From the third wrong code on, every try asks Touch ID or the Mac
        /// password again: the confirmation from unlocking is not reused.
        var needsFreshOwner: Bool { count >= 3 }
    }
    /// `key` opens with Touch ID or the Mac password; `codeKey` only with the
    /// code or Lock it password. With both, both are needed.
    private struct Sealed: Codable { var key: Data?; var codeKey: Data?; var ephemeral: Data; var box: Data }

    enum Failure: Error, CustomStringConvertible {
        case cancelled
        case unavailable
        case damaged
        case sealing(String)
        case codeNeeded
        case wrongCode(wait: Date?)
        case mustWait(until: Date)
        var description: String {
            switch self {
            case .codeNeeded: return "Turn in your Zecky code first."
            case .wrongCode(let wait):
                if let wait { return "That is not your Zecky code. Try again in \(WalletVault.waitText(until: wait))." }
                return "That is not your Zecky code."
            case .mustWait(let until): return "Too many wrong codes. Try again in \(WalletVault.waitText(until: until))."
            case .cancelled: return "Not confirmed, so the lock stayed closed."
            case .unavailable: return "This Mac has no password or Touch ID set up, so the recovery phrase cannot be sealed. Set a login password in System Settings first."
            case .sealing(let why): return "The seal could not be made, so nothing changed. (\(why))"
            case .damaged: return "The sealed recovery phrase could not be opened. Restore with your 24 words."
            }
        }
    }

    // MARK: Without unsealing

    /// True when a wallet is stored on this Mac, sealed or still open.
    static var exists: Bool { info != nil || legacyExists }

    /// The wallet's birthday block. Readable without Touch ID.
    static var birthday: Int? { info?.birthday ?? legacyBirthday }

    /// How the phrase is sealed on this Mac, for Settings.
    static var kind: Kind? { info?.kind }

    /// True when the lock has a 6-digit code on top of Touch ID.
    static var hasCode: Bool { info?.hasCode ?? false }

    /// True on a Mac without a login password, where the owner chose a
    /// Lock it password (10+ characters) as the only key.
    static var usesPassword: Bool { info?.usesPassword ?? false }

    /// A code or Lock it password has to be given before opening.
    static var needsSecret: Bool { hasCode || usesPassword }

    /// A code needs the Secure Enclave, so the chip itself checks it.
    static var canUseCode: Bool { kind == .secureEnclave && !usesPassword }

    static let minimumPassword = 10

    /// Until when a new code try has to wait, after wrong codes.
    static var waitUntil: Date? {
        var t = tries
        // Started before the height was known: the blocks count from the
        // first height seen after it.
        if t.until != nil, t.since != nil, t.height == nil, TimeLock.latestHeight > 0 {
            t.height = TimeLock.latestHeight
            try? KeyStore.save(try JSONEncoder().encode(t), service: triesService)
        }
        return t.waitEnds(now: Date(), tip: TimeLock.latestHeight)
    }

    static func waitText(until: Date) -> String {
        let seconds = max(1, Int(until.timeIntervalSinceNow.rounded(.up)))
        if seconds < 60 { return "\(seconds) seconds" }
        let minutes = (seconds + 59) / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    private static var info: Info? {
        guard let data = (try? KeyStore.read(service: infoService)) ?? nil else { return nil }
        return try? JSONDecoder().decode(Info.self, from: data)
    }

    // MARK: Seal

    /// Seals a new or restored wallet. Needs no Touch ID: only opening does.
    /// With `password` (a Mac without a login password), that password is
    /// the only key: the chip, or the Keychain, checks it.
    static func save(_ wallet: StoredWallet, password: String? = nil) throws {
        let plain = try JSONEncoder().encode(wallet)
        let mode: Extra = password.map { Extra.passwordOnly($0) } ?? Extra.none
        var kind: Kind = .keychain
        if SecureEnclave.isAvailable, let sealed = try? sealInEnclave(plain, mode: mode) {
            try KeyStore.save(sealed, service: sealedService)
            try? KeyStore.delete(service: guardedService)
            kind = .secureEnclave
        } else {
            try saveGuarded(plain, passwordOnly: password != nil)
            try? KeyStore.delete(service: sealedService)
        }
        let info = Info(birthday: wallet.birthday, kind: kind, hasCode: false, usesPassword: password != nil)
        try KeyStore.save(try JSONEncoder().encode(info), service: infoService)
        resetTries()
        if let password, (try? open(LAContext(), info: info, code: password)) != plain {
            throw Failure.damaged
        }
    }

    /// What the seal needs besides itself: nothing more than Touch ID, Touch
    /// ID and a code, or only a Lock it password. The secret is handed to
    /// the chip when its key is made, so macOS never asks for it itself.
    private enum Extra { case none, code(String), passwordOnly(String) }

    /// Seals with a fresh Secure Enclave key. With `code`, the key also needs
    /// the 6-digit code (an application password the chip checks itself).
    private static func sealInEnclave(_ plain: Data, mode: Extra) throws -> Data {
        var owner: SecureEnclave.P256.KeyAgreement.PrivateKey?
        var code: SecureEnclave.P256.KeyAgreement.PrivateKey?
        switch mode {
        case .none:
            owner = try enclaveKey([.privateKeyUsage, .userPresence])
        case .code(let secret):
            owner = try enclaveKey([.privateKeyUsage, .userPresence])
            code = try enclaveKey([.privateKeyUsage, .applicationPassword], secret: secret)
        case .passwordOnly(let secret):
            code = try enclaveKey([.privateKeyUsage, .applicationPassword], secret: secret)
        }
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let secrets = try [owner, code].compactMap { $0 }.map { try ephemeral.sharedSecretFromKeyAgreement(with: $0.publicKey) }
        let box = try AES.GCM.seal(plain, using: symmetricKey(secrets, ephemeral.publicKey))
        guard let combined = box.combined else { throw Failure.damaged }
        let sealed = Sealed(key: owner?.dataRepresentation, codeKey: code?.dataRepresentation,
                            ephemeral: ephemeral.publicKey.x963Representation, box: combined)
        return try JSONEncoder().encode(sealed)
    }

    private static func enclaveKey(_ flags: SecAccessControlCreateFlags, secret: String? = nil) throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error) else {
            throw Failure.sealing(error.map { String(describing: $0.takeRetainedValue()) } ?? "access control")
        }
        let context = LAContext()
        defer { context.invalidate() }
        if let secret { _ = context.setCredential(Data(secret.utf8), type: .applicationPassword) }
        do { return try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access, authenticationContext: context) }
        catch { throw Failure.sealing(String(describing: error)) }
    }

    /// One secret: the derivation the first sealed wallets used. Two: both
    /// go into the key, so neither alone opens the seal.
    private static func symmetricKey(_ secrets: [SharedSecret], _ ephemeral: P256.KeyAgreement.PublicKey) -> SymmetricKey {
        if secrets.count == 1 {
            return secrets[0].hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeral.x963Representation,
                                                      sharedInfo: sealInfo, outputByteCount: 32)
        }
        var material = Data()
        for secret in secrets { secret.withUnsafeBytes { material.append(contentsOf: $0) } }
        defer { material.resetBytes(in: 0..<material.count) }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: material), salt: ephemeral.x963Representation,
                                      info: sealInfo + Data("-2".utf8), outputByteCount: 32)
    }

    private static func saveGuarded(_ plain: Data, passwordOnly: Bool) throws {
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, passwordOnly ? .applicationPassword : .userPresence, nil
        ) else { throw Failure.unavailable }
        try KeyStore.save(plain, service: guardedService, access: access)
    }

    // MARK: Unseal

    /// Asks for Touch ID or the Mac password, then opens the phrase. With a
    /// code on the lock, `code` must be the 6 digits; the chip checks them.
    /// The caller uses the phrase and lets it go straight away.
    ///
    /// `fresh: false` may use the confirmation from unlocking Lock it (the
    /// session), so opening the lock right after needs no second prompt.
    /// Showing the words, erasing, changing the code and breaking the glass
    /// always ask fresh.
    static func unseal(reason: String, code: String? = nil, fresh: Bool = true) async throws -> StoredWallet {
        if needsSecret {
            guard code != nil else { throw Failure.codeNeeded }
            if let until = waitUntil { throw Failure.mustWait(until: until) }
        }
        let fresh = fresh || (needsSecret && tries.needsFreshOwner)
        let context: LAContext
        var own = true
        if usesPassword {
            context = LAContext()
        } else if !fresh, let session {
            context = session; own = false
        } else if !fresh {
            // No confirmation yet in this session: this one starts it, so
            // opening the lock does not ask again until Lock it locks.
            context = try await confirmOwner(reason: reason)
            session = context; own = false
        } else {
            context = try await confirmOwner(reason: reason)
        }
        defer { if own { context.invalidate() } }

        if let legacy = try legacyLoad() { return legacy }
        guard let info else { throw Failure.damaged }
        let plain = try open(context, info: info, code: code)
        guard let wallet = try? JSONDecoder().decode(StoredWallet.self, from: plain) else { throw Failure.damaged }
        return wallet
    }

    // MARK: Session

    /// The owner's confirmation from unlocking Lock it, kept until it locks
    /// again (launch, sleep, screen lock, 5 minutes away).
    private static var session: LAContext?

    /// Unlocking: Touch ID or the Mac password once, kept as the session.
    static func beginSession(reason: String) async throws {
        endSession()
        session = try await confirmOwner(reason: reason)
    }

    static func endSession() {
        session?.invalidate()
        session = nil
    }

    private static func confirmOwner(reason: String) async throws -> LAContext {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { throw Failure.unavailable }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { throw Failure.cancelled }
        } catch let failure as Failure { throw failure }
        catch { throw Failure.cancelled }
        return context
    }

    /// Opens the seal. With a code or Lock it password, that goes along as
    /// an application password the chip or Keychain checks; wrong ones count.
    private static func open(_ context: LAContext, info: Info, code: String?, service: String? = nil) throws -> Data {
        let secret = (info.hasCode ?? false) || (info.usesPassword ?? false)
        if secret {
            guard let code else { throw Failure.codeNeeded }
            _ = context.setCredential(Data(code.utf8), type: .applicationPassword)
        }
        do {
            let plain: Data
            switch info.kind {
            case .secureEnclave:
                plain = try openFromEnclave(context, service: service ?? sealedService)
            case .keychain:
                guard let data = try KeyStore.read(service: service ?? guardedService, context: context) else { throw Failure.damaged }
                plain = data
            }
            if secret { resetTries() }
            return plain
        } catch {
            // A cancelled Touch ID or password prompt is not a wrong code
            // (audit, 22 Nov 2026): it does not count towards the waits.
            if Self.isCancellation(error) { throw Failure.cancelled }
            if secret { throw Failure.wrongCode(wait: wrongTry()) }
            throw error
        }
    }

    /// The owner (or the system) cancelled the prompt: Touch ID's or the
    /// password's Cancel, the app or system ending it. Looks through
    /// wrapped errors too (the Secure Enclave key wraps LocalAuthentication's).
    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if case KeyStore.Failure.keychain(let status) = error { return status == errSecUserCanceled }
        if case Failure.cancelled = error { return true }
        var current: NSError? = error as NSError
        for _ in 0..<4 {
            guard let e = current else { break }
            if e.domain == LAError.errorDomain,
               [LAError.userCancel, .appCancel, .systemCancel].map(\.rawValue).contains(e.code) { return true }
            if e.domain == NSOSStatusErrorDomain, e.code == Int(errSecUserCanceled) { return true }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    // MARK: The code

    /// Puts a code on the lock, changes it, or removes it (`new` nil).
    /// One Touch ID. The phrase is sealed again under a new key, checked to
    /// open with the new code, and only then replaces the old seal.
    static func setCode(current: String?, new: String?) async throws {
        guard canUseCode else { throw Failure.sealing("a code needs this Mac's Secure Enclave") }
        if hasCode, let until = waitUntil { throw Failure.mustWait(until: until) }
        let reason = new == nil ? "remove the code from the lock" : (hasCode ? "change the code of the lock" : "put a code on the lock")
        let context = try await confirmOwner(reason: reason)
        defer { context.invalidate() }
        guard let info else { throw Failure.damaged }
        let plain = try open(context, info: info, code: current)

        let staged = try sealInEnclave(plain, mode: new.map { Extra.code($0) } ?? Extra.none)
        try KeyStore.save(staged, service: stagingService)
        _ = context.setCredential(new.map { Data($0.utf8) }, type: .applicationPassword)
        guard (try? openFromEnclave(context, service: stagingService)) == plain else {
            try? KeyStore.delete(service: stagingService)
            throw Failure.sealing("the new seal did not open with the new code")
        }
        try KeyStore.save(staged, service: sealedService)
        try? KeyStore.delete(service: stagingService)
        var updated = info
        updated.hasCode = new != nil
        LockLog.add(.code, new == nil ? "Code removed" : (info.hasCode == true ? "Code changed" : "Code put on the lock"))
        try KeyStore.save(try JSONEncoder().encode(updated), service: infoService)
        resetTries()
    }

    // MARK: Handing the lock to another wallet

    /// The lock passes to another wallet on this Mac (the one holding it is
    /// being erased): `wallet`'s words become the sealed ones. Same seal as
    /// before: Touch ID or the Mac password, and the Zecky code (`secret`)
    /// when the lock has one. One fresh Touch ID. The new seal is checked to
    /// open to the very same words before it replaces the old one.
    static func handOver(to wallet: StoredWallet, secret: String?) async throws {
        guard let info else { throw Failure.damaged }
        guard info.kind == .secureEnclave else {
            throw Failure.sealing("handing the lock over needs this Mac's Secure Enclave")
        }
        let mode: Extra
        if info.usesPassword == true {
            guard let secret else { throw Failure.codeNeeded }
            mode = .passwordOnly(secret)
        } else if info.hasCode == true {
            guard let secret else { throw Failure.codeNeeded }
            mode = .code(secret)
        } else {
            mode = .none
        }
        let plain = try JSONEncoder().encode(wallet)
        let context: LAContext
        if info.usesPassword == true { context = LAContext() } else { context = try await confirmOwner(reason: "hand the lock to another wallet") }
        defer { context.invalidate() }
        let staged = try sealInEnclave(plain, mode: mode)
        try KeyStore.save(staged, service: stagingService)
        if let secret, info.hasCode == true || info.usesPassword == true {
            _ = context.setCredential(Data(secret.utf8), type: .applicationPassword)
        }
        guard (try? openFromEnclave(context, service: stagingService)) == plain else {
            try? KeyStore.delete(service: stagingService)
            throw Failure.sealing("the new seal did not open to the same words")
        }
        try KeyStore.save(staged, service: sealedService)
        // From here the new words hold the lock, so nothing below may throw:
        // a throw would undo the key ring for words no longer on this Mac
        // (audit WP1-03). The birthday is a hint for restoring only.
        try? KeyStore.delete(service: stagingService)
        var updated = info
        updated.birthday = wallet.birthday
        if let data = try? JSONEncoder().encode(updated) { try? KeyStore.save(data, service: infoService) }
        resetTries()
        LockLog.add(.code, "The lock passed to another wallet")
    }

    /// An unreadable count is not "no wrong codes" (audit WP2-05): it counts
    /// as three, so Touch ID is asked every try and the next wrong code waits.
    private static var tries: Tries {
        switch KeyStore.setting(Tries.self, service: triesService) {
        case .unset: return Tries(count: 0, until: nil)
        case .unreadable: return Tries(count: 3, until: nil)
        case .value(let t): return t
        }
    }

    static let tryWaits: [TimeInterval] = [0, 0, 30, 60, 300, 900, 3600]

    /// The count after one more wrong code, and its wait: after 3 wrong
    /// codes each try waits longer, 30 s, 1 min, 5 min, 15 min, then an hour,
    /// by the clock and by blocks from `tip`.
    static func counted(_ before: Tries, now: Date, tip: Int) -> Tries {
        var t = before
        t.count += 1
        let wait = tryWaits[min(t.count - 1, tryWaits.count - 1)]
        t.until = wait > 0 ? now.addingTimeInterval(wait) : nil
        t.since = wait > 0 ? now : nil
        t.wait = wait > 0 ? wait : nil
        t.height = wait > 0 && tip > 0 ? tip : nil
        return t
    }

    private static func wrongTry() -> Date? {
        let now = Date(), tip = TimeLock.latestHeight
        let t = counted(tries, now: now, tip: tip)
        try? KeyStore.save(try JSONEncoder().encode(t), service: triesService)
        return t.waitEnds(now: now, tip: tip)
    }

    private static func resetTries() { try? KeyStore.delete(service: triesService) }

    private static func openFromEnclave(_ context: LAContext, service: String = sealedService) throws -> Data {
        guard let data = try KeyStore.read(service: service),
              let sealed = try? JSONDecoder().decode(Sealed.self, from: data) else { throw Failure.damaged }
        do {
            let ephemeral = try P256.KeyAgreement.PublicKey(x963Representation: sealed.ephemeral)
            let secrets = try [sealed.key, sealed.codeKey].compactMap { $0 }.map { blob in
                try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob, authenticationContext: context)
                    .sharedSecretFromKeyAgreement(with: ephemeral)
            }
            guard !secrets.isEmpty else { throw Failure.damaged }
            return try AES.GCM.open(try AES.GCM.SealedBox(combined: sealed.box), using: symmetricKey(secrets, ephemeral))
        } catch {
            throw Failure.damaged
        }
    }

    // MARK: From the first test builds

    /// Builds before sealing kept the phrase in an open Keychain item.
    /// Seals it, proves the seal opens to the very same words, and only
    /// then removes the open item. One Touch ID prompt, once.
    static func sealOlderWallet() async throws {
        guard let old = try legacyLoad() else { return }
        try save(old)
        let context = LAContext()
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                               localizedReason: "seal your recovery phrase in this Mac") else { throw Failure.cancelled }
        defer { context.invalidate() }
        let plain: Data
        switch info?.kind {
        case .secureEnclave: plain = try openFromEnclave(context)
        case .keychain:
            guard let data = try KeyStore.read(service: guardedService, context: context) else { throw Failure.damaged }
            plain = data
        case nil: throw Failure.damaged
        }
        guard (try? JSONDecoder().decode(StoredWallet.self, from: plain)) == old else { throw Failure.damaged }
        try KeyStore.delete(service: KeyStore.phraseService)
    }

    static var legacyExists: Bool { ((try? KeyStore.read(service: KeyStore.phraseService)) ?? nil) != nil }
    private static var legacyBirthday: Int? { (try? legacyLoad())??.birthday }
    private static func legacyLoad() throws -> StoredWallet? {
        guard let data = try KeyStore.read(service: KeyStore.phraseService) else { return nil }
        return try JSONDecoder().decode(StoredWallet.self, from: data)
    }

    // MARK: Erase

    /// Removes the sealed phrase and its key. Without them nothing can be
    /// opened again on this Mac; only the 24 words on paper bring it back.
    static func eraseAll() throws {
        try KeyStore.delete(service: sealedService)
        try KeyStore.delete(service: guardedService)
        try KeyStore.delete(service: infoService)
        try KeyStore.delete(service: KeyStore.phraseService)
        try KeyStore.delete(service: stagingService)
        resetTries()
        phraseUnconfirmed = false
    }

    /// True until the owner has shown they wrote the words down.
    static var phraseUnconfirmed: Bool {
        get { ((try? KeyStore.read(service: checkService)) ?? nil) != nil }
        set {
            if newValue { try? KeyStore.save(Data("unconfirmed".utf8), service: checkService) }
            else { try? KeyStore.delete(service: checkService) }
        }
    }
}

/// Overwrites secret bytes once they are no longer needed.
enum Wipe {
    static func bytes(_ bytes: inout [UInt8]) {
        bytes.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            memset_s(base, buffer.count, 0, buffer.count)
        }
        bytes.removeAll()
    }
}
