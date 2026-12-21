import Combine
import Foundation
import ZcashLightClientKit
import libzcashlc

/// The light-wallet server, over TLS. Same default and choices as the
/// iPhone app. The chosen server can name your own node (a home or Tailscale
/// address), so it is kept in the Keychain (this Mac only, never synced or
/// in a backup), not in the app's settings file (iPhone audit C-29).
/// Which Zcash network this build uses: mainnet, except in the DebugTestnet
/// configuration (scheme "ZeckyLockIt Testnet", bundle
/// app.zecky.lockit.testnet, its own container and keychain group), a
/// separate debug app for testing NU8 on Zakura's testnet fork (Bonsai).
/// ZECKY_TESTNET is set in no other configuration, so no release has it.
enum Chain {
    #if ZECKY_TESTNET
    static let isTestnet = true
    static let type: NetworkType = .testnet
    static let addressPrefix = "utest1"
    static let lightwalletdName = "test"
    /// Zcash Labs' resettable NU8 fork of public Testnet (Bonsai).
    static let testServer = (host: "nu8.valargroup.dev", port: 443)
    #else
    static let isTestnet = false
    static let type: NetworkType = .mainnet
    static let addressPrefix = "u1"
    static let lightwalletdName = "main"
    #endif
}

enum Server {
    static let defaultHost = "zec.rocks"
    static let presets: [(label: String, host: String)] = [
        ("Default", "zec.rocks"),
        ("Europe", "eu.zec.rocks"),
        ("North America", "na.zec.rocks"),
        ("South America", "sa.zec.rocks"),
        ("Asia Pacific", "ap.zec.rocks"),
    ]
    #if ZECKY_TESTNET
    // The testnet build reads from Bonsai only, whatever was chosen.
    static var host: String { Chain.testServer.host }
    static var port: Int { Chain.testServer.port }
    #else
    static var host: String { saved?.host ?? defaultHost }
    static var port: Int { saved?.port ?? 443 }
    #endif

    private struct Saved: Codable, Equatable { var host: String; var port: Int }
    private static let service = "app.zecky.lockit.mac.server"
    private static var loaded = false
    private static var cache: Saved?

    private static var saved: Saved? {
        if !loaded {
            loaded = true
            cache = (try? KeyStore.read(service: service)).flatMap { $0 }.flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
            // Once: move a server chosen by an earlier version out of the settings file.
            if let host = UserDefaults.standard.string(forKey: "server.host") {
                let port = UserDefaults.standard.integer(forKey: "server.port")
                if cache == nil { set(host: host, port: port == 0 ? 443 : port) }
                UserDefaults.standard.removeObject(forKey: "server.host")
                UserDefaults.standard.removeObject(forKey: "server.port")
            }
        }
        return cache
    }
    /// Public servers over TLS. Your own node (Rock it) on a private address
    /// (home network, this Mac, or Tailscale) without it: at home the traffic
    /// stays inside your network, and Tailscale encrypts it on the way.
    /// A server at a .onion address is reached as a Tor onion service,
    /// without TLS: Tor itself encrypts the connection end to end, and the
    /// address is the server's key.
    ///
    /// A Tailscale address (100.64/10) is reached without TLS only while
    /// Tailscale runs on this Mac: the same range is used by carrier-grade
    /// NAT, where the traffic would cross the carrier's network in plain
    /// text (audit NEW-03). Without it, Lock it does not connect at all:
    /// port 1 on this Mac, where nothing listens, as for an onion server
    /// without Tor.
    static var endpoint: LightWalletEndpoint {
        if tailscaleNeededButDown { return LightWalletEndpoint(address: "127.0.0.1", port: 1, secure: false) }
        return LightWalletEndpoint(address: host, port: port, secure: !isHomeNode(host) && !isOnion(host))
    }

    /// The chosen server is a Tailscale address, and Tailscale is not up here.
    static var tailscaleNeededButDown: Bool {
        nodeKind(host) == .tailscaleIP && !Tailscale.isUp
    }

    /// Lock it reads from Go Max's port (its own node's light-wallet server).
    static var isGoMaxPort: Bool { host == GoMaxConfig.host && port == GoMaxConfig.zainoPort }

    /// A v3 onion address: 56 base32 characters, then ".onion".
    static func isOnion(_ host: String) -> Bool {
        let h = host.lowercased()
        guard h.hasSuffix(".onion") else { return false }
        let name = h.dropLast(6)
        return name.count == 56 && name.allSatisfy { ("a"..."z").contains($0) || ("2"..."7").contains($0) }
    }
    static var isOnion: Bool { isOnion(host) }

    /// 10/8, 172.16/12, 192.168/16, 127/8 or Tailscale's 100.64/10. Same
    /// ranges as the iPhone app.
    static func isHomeNode(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        // No leading zeros: "010" can be read as octal by the system and
        // point at a public address (iPhone audit C-27).
        guard parts.count == 4,
              parts.allSatisfy({ $0.range(of: #"^(0|[1-9][0-9]{0,2})$"#, options: .regularExpression) != nil })
        else { return false }
        let n = parts.compactMap { Int($0) }
        guard n.count == 4, n.allSatisfy({ (0...255).contains($0) }) else { return false }
        return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168)
            || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 100 && (64...127).contains(n[1]))
    }

    static var isRockIt: Bool { isHomeNode(host) }

    /// Where a payment is handed to the network. Over Tor: two built-in
    /// public servers at once, each on its own circuit, and never the server
    /// Lock it reads from: that one sees this Mac's internet address with
    /// every sync, and a payment from Tor a minute later would link the two
    /// (audit WP5-02). Your own node is not among them either: Tor cannot
    /// reach it. Without Tor: the server Lock it reads from.
    static func broadcastEndpoints(overTor: Bool) -> [LightWalletEndpoint] {
        guard overTor else { return [endpoint] }
        #if ZECKY_TESTNET
        // Never to a mainnet server: testnet payments go to Bonsai only.
        return [endpoint]
        #endif
        return torSendServers(readingHost: host).map { LightWalletEndpoint(address: $0, port: 443, secure: true) }
    }

    /// The built-in servers a payment over Tor goes to: two, never `readingHost`.
    static func torSendServers(readingHost: String) -> [String] {
        Array(presets.map(\.host).filter { $0 != readingHost.lowercased() }.prefix(2))
    }

    /// One of the built-in public servers, reached over TLS.
    static var isBuiltIn: Bool { port == 443 && presets.contains { $0.host == host } }

    /// Where your own node is reached. None of these proves it is really
    /// your node: a home address can be answered by another network's
    /// device with the same numbers, and a 100.x address is only a
    /// Tailscale IP. Said so plainly, as on the iPhone (self-audit N2, R4).
    enum NodeKind { case homeNetwork, tailscaleIP, thisMac }
    static func nodeKind(_ host: String) -> NodeKind? {
        guard isHomeNode(host) else { return nil }
        let n = host.split(separator: ".").compactMap { Int($0) }
        if n.first == 127 { return .thisMac }
        if n.first == 100 { return .tailscaleIP }
        return .homeNetwork
    }

    /// "Rock it · home network" for the status line and Settings; the node
    /// on this Mac is simply "Go Max".
    static var nodeLabel: String? {
        if isOnion(host) { return "Onion server · Tor" }
        switch nodeKind(host) {
        case .homeNetwork?: return "Rock it · home network"
        case .tailscaleIP?: return "Rock it · Tailscale IP"
        case .thisMac?: return "Go Max"
        case nil: return nil
        }
    }

    static func set(host: String, port: Int) {
        let value = Saved(host: host, port: port)
        if let data = try? JSONEncoder().encode(value) { try? KeyStore.save(data, service: service) }
        loaded = true
        cache = value
    }

    /// Your own server (host:port), kept when you switch to a public one,
    /// so switching back needs no typing. In the Keychain like the server
    /// itself: a home or Tailscale address is private.
    private static let ownService = "app.zecky.lockit.mac.server.own"
    static var ownServer: String? {
        (try? KeyStore.read(service: ownService)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) }
    }
    static func rememberOwn(_ text: String) {
        try? KeyStore.save(Data(text.utf8), service: ownService)
    }

    static func reset() {
        try? KeyStore.delete(service: service)
        try? KeyStore.delete(service: ownService)
        UserDefaults.standard.removeObject(forKey: "server.host")
        UserDefaults.standard.removeObject(forKey: "server.port")
        loaded = true
        cache = nil
    }
}

/// Sending over Tor: on unless switched off in Settings › Network. Reading
/// is not affected; with Go Max it stays on this Mac.
/// Switches the engine's HTTP over Tor on, once (for the price).
actor TorHTTPGate {
    /// One switch-on, shared by requests that arrive together; tried again
    /// later if it failed.
    private var opening: Task<Void, Error>?
    func open(_ synchronizer: SDKSynchronizer) async throws {
        if opening == nil { opening = Task { try await synchronizer.exchangeRateOverTor(enabled: true) } }
        do { try await opening!.value } catch { opening = nil; throw error }
    }
}

enum TorSending {
    private static let key = "send.overTor"
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static func reset() { UserDefaults.standard.removeObject(forKey: key) }

    /// Tor needs time to connect, the first time most of all.
    static func timing(overTor: Bool) -> SubmissionTiming {
        overTor ? SubmissionTiming(responseTimeout: 90, postAcceptanceGraceDelay: 5) : .default
    }
}

/// Payments made on this Mac that no server has taken yet, by transaction
/// id, and the amount of one that expired that way. Kept in the settings
/// file: ids of the wallet's own payments, which its database holds anyway.
enum Undelivered {
    private static let idsKey = "send.undelivered"
    private static let cancelledKey = "send.cancelled"

    static var ids: Set<Data> {
        Set((UserDefaults.standard.stringArray(forKey: idsKey) ?? []).compactMap { Data(hexText: $0) })
    }
    private static func save(_ ids: Set<Data>) {
        UserDefaults.standard.set(ids.map { $0.map { String(format: "%02x", $0) }.joined() }.sorted(), forKey: idsKey)
    }
    static func insert(_ id: Data) { var all = ids; all.insert(id); save(all) }
    static func remove(_ id: Data) { var all = ids; all.remove(id); save(all) }

    static var cancelled: Int64? {
        get { (UserDefaults.standard.object(forKey: cancelledKey) as? NSNumber)?.int64Value }
        set {
            if let newValue { UserDefaults.standard.set(NSNumber(value: newValue), forKey: cancelledKey) }
            else { UserDefaults.standard.removeObject(forKey: cancelledKey) }
        }
    }
    static func reset() {
        UserDefaults.standard.removeObject(forKey: idsKey)
        UserDefaults.standard.removeObject(forKey: cancelledKey)
    }
}

private extension Data {
    /// From lowercase hex; nil if it is not hex.
    init?(hexText: String) {
        guard hexText.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        var index = hexText.startIndex
        while index < hexText.endIndex {
            let next = hexText.index(index, offsetBy: 2)
            guard let byte = UInt8(hexText[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}

/// Where the engine keeps its files: the app's own sandbox container,
/// excluded from Time Machine like the iPhone excludes iCloud backups.
enum WalletFiles {
    /// The Sapling parameters shipped in the app (as Lock it iPhone, audit
    /// C-24): copied next to the wallet before the engine starts, under the
    /// names the engine looks for. The engine finds them there, checks their
    /// SHA-1 and never downloads them from download.z.cash. The build checks
    /// their SHA-256 (scripts/check-engine.sh).
    static func placeSaplingParams(base: URL, aliasName: String) {
        let fm = FileManager.default
        for name in ["sapling-spend", "sapling-output"] {
            let target = base.appendingPathComponent("\(aliasName)_\(name).params")
            guard !fm.fileExists(atPath: target.path),
                  let source = Bundle.main.url(forResource: name, withExtension: "params") else { continue }
            try? fm.copyItem(at: source, to: target)
        }
    }

    static func base(_ name: String) throws -> URL {
        let fm = FileManager.default
        var url = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }

    /// The small folder used to ask the chain height before a wallet exists.
    /// Holds no wallet data; removed on Erase so nothing is left behind.
    static func removeChainTip() {
        guard let url = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("ChainTip", isDirectory: true) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func initializer(base: URL, alias: ZcashSynchronizerAlias) -> Initializer {
        if case .custom(let name) = alias, name != "chaintip" { placeSaplingParams(base: base, aliasName: name) }
        return Initializer(
            cacheDbURL: nil,
            fsBlockDbRoot: base.appendingPathComponent("fs_cache", isDirectory: true),
            generalStorageURL: base.appendingPathComponent("general", isDirectory: true),
            dataDbURL: base.appendingPathComponent("data.db"),
            torDirURL: base.appendingPathComponent("tor", isDirectory: true),
            endpoint: Server.endpoint,
            network: ZcashNetworkBuilder.network(for: Chain.type),
            spendParamsURL: base.appendingPathComponent("sapling-spend.params"),
            outputParamsURL: base.appendingPathComponent("sapling-output.params"),
            saplingParamsSourceURL: .default,
            alias: alias,
            loggingPolicy: .noLogging,
            isTorEnabled: false,
            isExchangeRateEnabled: false
        )
    }
}

/// Whether Tailscale runs on this Mac: an interface (utun…) holds an IPv4
/// address in 100.64.0.0/10 (audit NEW-03). Read from the system each time.
enum Tailscale {
    static var isUp: Bool { hasTailnetAddress(interfaces()) }

    static let downText = "Tailscale is not running on this Mac, so Lock it does not connect to your node's Tailscale address (it would not be encrypted on the way). Start Tailscale, or choose another server in Settings › Network."

    /// True when a tunnel interface holds an address in 100.64.0.0/10.
    static func hasTailnetAddress(_ interfaces: [(name: String, ipv4: String)]) -> Bool {
        interfaces.contains { item in
            guard item.name.hasPrefix("utun") else { return false }
            let n = item.ipv4.split(separator: ".").compactMap { Int($0) }
            return n.count == 4 && n[0] == 100 && (64...127).contains(n[1])
        }
    }

    private static func interfaces() -> [(name: String, ipv4: String)] {
        var list: [(name: String, ipv4: String)] = []
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let start = first else { return [] }
        defer { freeifaddrs(first) }
        var item: UnsafeMutablePointer<ifaddrs>? = start
        while let current = item {
            if let address = current.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) {
                var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                    list.append((String(cString: current.pointee.ifa_name), String(cString: text)))
                }
            }
            item = current.pointee.ifa_next
        }
        return list
    }
}

/// The chain height, asked once, without any wallet. Used as a new wallet's
/// birthday and as the top for a restore's estimate, so it is never taken
/// above what the clock allows: a server reporting a far-off height would
/// otherwise start a wallet past its own payments (audit WP1-02).
enum ChainTip {
    static func latest() async throws -> Int {
        let base = try WalletFiles.base("ChainTip")
        let synchronizer = SDKSynchronizer(initializer: WalletFiles.initializer(base: base, alias: .custom("chaintip")))
        return plausible(try await synchronizer.latestHeight())
    }

    /// A reported height, capped by the clock's estimate plus a margin
    /// (`GoMaxSupport.plausibleMax`, the cap Go Max already uses).
    static func plausible(_ reported: Int, now: Date = Date()) -> Int {
        min(reported, GoMaxSupport.plausibleMax(at: now))
    }
}

/// Runs the Zcash engine for the stored wallet and publishes what the
/// screens need: status and balance.
@MainActor
final class WalletEngine: ObservableObject {
    enum Status: Equatable {
        case connecting
        case syncing(Int)
        case upToDate
        case failed(String)
    }

    @Published private(set) var status: Status = .connecting {
        didSet {
            if case .failed(let text) = status { recordProblem(text) }
            if status == .connecting { if connectingSince == nil { connectingSince = Date() } }
            else { connectingSince = nil }
        }
    }
    /// Since when the engine is trying to reach the server, to say so
    /// instead of "Connecting…" forever (iPhone t16).
    @Published private(set) var connectingSince: Date? = Date()
    /// Since when the connection keeps dropping while syncing; cleared as
    /// soon as syncing moves forward.
    @Published private(set) var droppedSince: Date?

    /// True when the server has not answered for 30 seconds, or the engine
    /// reported a connection error.
    func serverUnreachable(now: Date = Date()) -> Bool {
        if let since = connectingSince, now.timeIntervalSince(since) > 30 { return true }
        // A dropped connection retries by itself; only after 3 minutes
        // without progress is another server suggested.
        if let since = droppedSince { return now.timeIntervalSince(since) > SyncMath.droppedPatience }
        if case .failed(let text) = status {
            let t = text.lowercased()
            return ["unavailable", "timed out", "timeout", "connect", "grpc", "network", "deadline", "unreachable", "refused"].contains { t.contains($0) }
        }
        return false
    }
    @Published private(set) var spendable: Int64 = 0
    @Published private(set) var total: Int64 = 0
    @Published private(set) var activity: [ActivityItem] = []
    /// When the current holding began: the first payment in after the lock
    /// was last empty (from the history; see Holding).
    @Published private(set) var lockedSince: Date?
    /// The confirmed history of the wallet on the key ring, for the count.
    @Published private(set) var holdingEntries: [HoldingEntry] = []
    /// Payments to that wallet still waiting for their block, in zatoshi.
    @Published private(set) var pendingIn: Int64 = 0

    /// Fully synced at least once on this Mac. After a restore the newest
    /// blocks are scanned first, so the count waits for this; later
    /// catch-ups keep it (no flicker at launch). Cleared on Erase.
    static let syncedOnceKey = "app.zecky.lockit.mac.syncedOnce"
    @Published private(set) var syncedOnce = UserDefaults.standard.bool(forKey: WalletEngine.syncedOnceKey)

    /// One line in Activity.
    struct ActivityItem: Identifiable, Equatable {
        enum Kind { case received, sent }
        enum State { case waiting, confirmed, expired }
        let id: Data
        let kind: Kind
        let amount: Int64
        let date: Date?
        let state: State
        var minedHeight: Int? = nil
        /// Made, but no server has taken it yet (Lock it keeps trying).
        var undelivered = false
        /// The network fee, for a payment this wallet made. A sent amount
        /// already includes it.
        var fee: Int64? = nil
        /// The transaction ID as block explorers write it.
        var txid: String { id.toHexStringTxId() }
        /// A payment to a TEX address (ZIP 320) is two transactions: step 1
        /// takes the Zcash from the private pool to a temporary transparent
        /// address of this wallet (the engine records the tex1 receiver on
        /// it), step 2 forwards it from there, so only its fee leaves the
        /// wallet. Both carry the tex1 receiver here.
        var texReceiver: String? = nil
        var texStep: Int? = nil
        /// How many other addresses one sent transaction paid; more than one
        /// is a payment to several recipients (build 18).
        var recipients: Int? = nil

        var title: String {
            if kind == .received { return "Received" }
            if undelivered { return "Payment" }
            if let n = recipients, n > 1 { return "Sent to \(n) recipients" }
            switch texStep {
            case 1: return "TEX payment"
            case 2: return "TEX payment · forwarding fee"
            default: return "Sent"
            }
        }

        /// Marks both steps of each TEX payment. Step 2 is a sent
        /// transaction that is only a fee, made within five minutes of a
        /// step 1 (same block when mined).
        static func markTexSteps(_ items: [ActivityItem]) -> [ActivityItem] {
            var out = items
            let steps1 = out.indices.filter { out[$0].kind == .sent && out[$0].texReceiver != nil }
            for i in steps1 { out[i].texStep = 1 }
            for i in out.indices where out[i].kind == .sent && out[i].texReceiver == nil {
                guard let fee = out[i].fee, fee > 0, out[i].amount == fee else { continue }
                let match = steps1.first { j in
                    if let a = out[i].minedHeight, let b = out[j].minedHeight { return a == b }
                    guard let a = out[i].date, let b = out[j].date else { return out[i].state == out[j].state }
                    return abs(a.timeIntervalSince(b)) <= 300
                }
                if let j = match {
                    out[i].texStep = 2
                    out[i].texReceiver = out[j].texReceiver
                }
            }
            return out
        }

        /// "tex1abcdefgh…wxyz12"
        static func short(_ address: String) -> String {
            address.count > 22 ? "\(address.prefix(12))…\(address.suffix(6))" : address
        }
    }

    /// Receivers already looked up, per transaction (a mined one never changes).
    private var recipientsChecked: Set<Data> = []
    private var texReceivers: [Data: String] = [:]
    private var recipientCounts: [Data: Int] = [:]
    private var overviews: [Data: ZcashTransaction.Overview] = [:]

    /// One recipient of a sent transaction, from the wallet's own data.
    struct PaidLine: Identifiable, Equatable {
        let id: String
        let address: String
        let amount: Int64
        let note: String?
    }

    /// Who a sent transaction paid and how much, change left out: for the
    /// details of a payment to several recipients in Activity.
    func paidLines(for id: Data) async -> [PaidLine] {
        guard let synchronizer, let tx = overviews[id] else { return [] }
        let outputs = await synchronizer.getTransactionOutputs(for: tx)
        return outputs.compactMap { o -> PaidLine? in
            guard !o.isChange, case .address(let r) = o.recipient else { return nil }
            let note = o.memo?.toString()?.trimmingCharacters(in: .whitespacesAndNewlines)
            return PaidLine(id: "\(o.pool)-\(o.index)", address: r.stringEncoded, amount: o.value.amount,
                            note: note?.isEmpty == false ? note : nil)
        }
    }

    /// The network's latest block, from the engine's state.
    @Published var networkHeight: Int = 0 {
        // The time lock counts blocks too, not only this Mac's clock; as
        // reported only from a source it trusts (audit WP2-03).
        didSet {
            if networkHeight > 0 {
                TimeLock.latestHeight = TimeLock.countedHeight(reported: networkHeight, trusted: heightCountsForTimeLock)
            }
        }
    }

    /// A built-in server over TLS, or Lock it's own Go Max node while its
    /// verified helpers run.
    private var heightCountsForTimeLock: Bool {
        if Server.isBuiltIn { return true }
        let onNode = Server.host == GoMaxConfig.host && Server.port == GoMaxConfig.zainoPort
        return onNode && [.ready, .catchingUp].contains(GoMaxNode.shared.phase)
    }

    // How long until Zcash that is still confirming can be used, as on the
    // iPhone (src/lib/confirmations.ts): 10 confirmations for Zcash from
    // someone else, 3 for the wallet's own change. A block takes about 75 s,
    // and 25 s from NU7 (BlockTime).
    nonisolated static let confirmationsReceived = 10
    nonisolated static let confirmationsOwn = 3

    struct Waiting: Equatable { let confirmations: Int; let needed: Int; let minutes: Int }

    /// The payment that becomes usable last, or nil.
    nonisolated static func slowestWaiting(_ items: [ActivityItem], networkHeight: Int) -> Waiting? {
        guard networkHeight > 0 else { return nil }
        var best: (w: Waiting, left: Int)?
        for item in items where item.state != .expired {
            let needed = item.kind == .received ? confirmationsReceived : confirmationsOwn
            let confirmations = item.minedHeight.map { max(0, min(needed, networkHeight - $0 + 1)) } ?? 0
            guard confirmations < needed else { continue }
            let left = needed - confirmations
            if best == nil || left > best!.left {
                best = (Waiting(confirmations: confirmations, needed: needed,
                                minutes: max(1, Int((Double(BlockTime.seconds(from: networkHeight, to: networkHeight + left)) / 60).rounded()))), left)
            }
        }
        return best?.w
    }

    /// "usable in about 6 minutes · 4/10 confirmations"
    nonisolated static func waitingText(_ w: Waiting?, networkHeight: Int = 0) -> String {
        guard let w else {
            let minutes = networkHeight >= NetworkUpgrade.nu7Height ? 4 : 12
            return "usable within about \(minutes) minutes"
        }
        let time = w.minutes <= 1 ? "about a minute" : "about \(w.minutes) minutes"
        let progress = w.confirmations == 0 ? "waiting for a block" : "\(w.confirmations)/\(w.needed) confirmations"
        return "usable in \(time) · \(progress)"
    }

    private var synchronizer: SDKSynchronizer?
    private var account: AccountUUID?
    private var cancellables = Set<AnyCancellable>()

    /// Starts the wallet. Normally without the phrase: the engine only
    /// needs it once, to create the account, and for some upgrades. Then
    /// this returns false and the caller unseals and calls again with it.
    @discardableResult
    func start(birthday: Int, seed: [UInt8]? = nil) async -> Bool {
        birthdayHeight = birthday
        do {
            // The engine keeps a wallet name taken for the whole app session,
            // so after an erase the same instance is reused for the next wallet.
            let synchronizer: SDKSynchronizer
            if let existing = self.synchronizer {
                synchronizer = existing
            } else {
                if Server.isOnion { await OnionGateway.shared.ready() }
                let base = try WalletFiles.base("Wallet")
                synchronizer = SDKSynchronizer(initializer: WalletFiles.initializer(base: base, alias: .custom("zecky-main")))
                self.synchronizer = synchronizer
                // The price, when shown, goes over the engine's Tor too while
                // Tor sending is on (audit, 22 Nov 2026).
                // The engine's HTTP over Tor answers only once it is switched
                // on (`torNotEnabled` otherwise; seen 30 Nov 2026: no price
                // over Tor since 22 Nov, refused inside Lock it, never sent in
                // the clear). The flag allows these HTTP requests only; chain
                // reading and sending keep their own roads.
                let gate = TorHTTPGate()
                PriceFeed.overTor = { [weak synchronizer] request in
                    guard let synchronizer else { throw URLError(.notConnectedToInternet) }
                    try await gate.open(synchronizer)
                    let answer = try await synchronizer.httpRequestOverTor(for: request, retryLimit: 1)
                    return (answer.data, answer.response)
                }
                // Before anything starts, so the engine's own retries of a
                // waiting payment take the same road.
                await synchronizer.submitOverTor(enabled: TorSending.isOn)
                synchronizer.stateStream
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] state in self?.apply(state) }
                    .store(in: &cancellables)
            }
            status = .connecting
            if Server.tailscaleNeededButDown { recordProblem(Tailscale.downText) }
            switch try await synchronizer.prepare(with: seed, walletBirthday: birthday, name: "Zecky", keySource: nil) {
            case .success: break
            case .seedRequired: return false
            case .seedNotRelevant:
                status = .failed("The wallet data on this Mac belongs to other words. Erase and restore with your 24 words.")
                return true
            }
            // The wallet's own account: the one made from the 24 words, not a
            // Seal it watch-only account imported next to it.
            let all = try await synchronizer.listAccounts()
            // The wallet that holds the lock: the first one, or the one the
            // lock passed to when that was erased.
            let lead = UserDefaults.standard.string(forKey: Self.leadKey)
            guard let first = (all.first(where: { lead != nil && KeyRingVault.hex($0.id) == lead })
                               ?? all.first(where: { $0.keySource == nil })
                               ?? all.first(where: { !SealItFlow.isSealIt($0) && !WatchOnly.isWatch($0) && $0.keySource != Self.macKeySource }))?.id else {
                if seed == nil { return false }
                status = .failed("The wallet account could not be created.")
                return true
            }
            account = first
            await refreshSealedWallets()
            await refreshActivity()
            // Go Max chosen: nothing is read from its port until Lock it's
            // own Zaino holds it (audit WP4-02). Go Max starts the sync then.
            if Server.isGoMaxPort && !OwnHelpers.zainoServing {
                waitingForOwnNode = true
                // The balance as last checked, from this Mac, while waiting.
                if let balances = try? await synchronizer.getAccountsBalances() { applyBalances(balances) }
                return true
            }
            try await synchronizer.start(retry: false)
            // Ask the server for today's block right away, instead of
            // waiting until the engine has prepared its first batch.
            if networkHeight == 0, let tip = try? await synchronizer.latestHeight(), tip > 0, networkHeight == 0 {
                networkHeight = tip
            }
        } catch {
            status = .failed(String(describing: error))
        }
        return true
    }

    /// The engine and the wallet's own account, for the Seal it flow.
    var sdk: SDKSynchronizer? { synchronizer }
    var mainAccount: AccountUUID? { account }

    /// Balance of the signer's watch-only account(s), kept apart from the lock.
    @Published private(set) var signerSpendable: Int64 = 0
    @Published private(set) var signerTotal: Int64 = 0
    /// The Seal it wallets on the key ring, in the order they were added.
    @Published private(set) var sealedWallets: [Account] = []
    /// Watch-only wallets (from a viewing key), in the order they were added.
    @Published private(set) var watchWallets: [Account] = []
    /// Extra wallets with their keys on this Mac (words in the key ring vault).
    @Published private(set) var macWallets: [Account] = []

    nonisolated static let macKeySource = "lockit"
    /// The account whose words hold the lock, once the lock has passed on.
    nonisolated static let leadKey = "app.zecky.lockit.mac.leadAccount"
    /// The wallet whose words hold the lock ("This Mac" until renamed).
    @Published private(set) var leadWallet: Account?

    func refreshSealedWallets() async {
        guard let synchronizer else { sealedWallets = []; watchWallets = []; macWallets = []; leadWallet = nil; return }
        let all = (try? await synchronizer.listAccounts()) ?? []
        sealedWallets = all.filter { SealItFlow.isSealIt($0) }
        watchWallets = all.filter { WatchOnly.isWatch($0) }
        macWallets = all.filter { $0.keySource == Self.macKeySource && $0.id != account }
        leadWallet = all.first { $0.id == account }
    }

    /// The lock has passed to `successor` (see WalletVault.handOver): it
    /// becomes the wallet the engine starts with, and the old one goes.
    func handLead(to successor: AccountUUID) async throws {
        guard let synchronizer, let old = account, successor != old else { throw EngineError.notReady }
        account = successor
        UserDefaults.standard.set(KeyRingVault.hex(successor), forKey: Self.leadKey)
        focus = nil
        try await synchronizer.deleteAccount(old)
        await refreshSealedWallets()
        await refreshActivity()
    }

    /// A handover stopped after the new seal (audit WP1-03): the engine still
    /// runs on the erased wallet. Moves it to the wallet (hex id) the lock
    /// passed to. True once the engine is on it.
    func finishHandLead(toHex hex: String) async -> Bool {
        guard let synchronizer, let current = account else { return false }
        if KeyRingVault.hex(current) == hex { return true }
        guard let all = try? await synchronizer.listAccounts(),
              let next = all.first(where: { KeyRingVault.hex($0.id) == hex }) else { return false }
        do { try await handLead(to: next.id) } catch { return false }
        LockLog.add(.code, "An interrupted handover of the lock was finished")
        return true
    }

    /// The wallet on the key ring the screens show: nil is the main wallet.
    @Published var focus: AccountUUID? {
        didSet { if focus != oldValue { Task { await refreshActivity() } } }
    }

    private var current: AccountUUID? { focus ?? account }

    /// The viewing key of the wallet on screen (also a sealed one): enough to
    /// see everything in it, never to spend. From the wallet's own data.
    func viewingKey() async -> String? {
        guard let synchronizer, let id = current, let all = try? await synchronizer.listAccounts() else { return nil }
        return all.first { $0.id == id }?.ufvk?.stringEncoded
    }

    /// The wallet Receive and Send work on, as named on the key ring.
    var currentTag: WalletTag? { current.map(tag) }

    /// More than the main wallet behind the lock: screens then name the
    /// wallet they work on wherever money moves.
    var hasSeveralWallets: Bool { !macWallets.isEmpty || !sealedWallets.isEmpty || !watchWallets.isEmpty }

    func tag(_ id: AccountUUID) -> WalletTag {
        WalletTag(name: walletName(id), sealed: sealedWallets.contains { $0.id == id },
                  watch: watchWallets.contains { $0.id == id })
    }

    /// Adds a watch-only wallet from a checked viewing key (WatchOnly.cleaned).
    /// View-only in the engine: it can show this wallet, never spend from it.
    func addWatchWallet(key: String, name: String, birthday: Int) async throws -> AccountUUID {
        guard let synchronizer else { throw EngineError.notReady }
        let all = (try? await synchronizer.listAccounts()) ?? []
        if all.contains(where: { $0.ufvk?.stringEncoded == key }) { throw WatchOnly.Failure.alreadyHere }
        let id: AccountUUID
        do {
            id = try await synchronizer.importAccount(
            ufvk: key, seedFingerprint: nil, zip32AccountIndex: nil, purpose: .viewOnly,
            name: name, keySource: WatchOnly.keySource, birthday: BlockHeight(birthday))
        } catch {
            // The same wallet in another form of its key: the engine refuses
            // it with its own words; say it plainly.
            if WatchOnly.isCollision(String(describing: error)) { throw WatchOnly.Failure.alreadyHere }
            throw Self.plain(error)
        }
        WalletStarts.set(id, birthday)
        await refreshSealedWallets()
        return id
    }

    /// A shielded-only (Orchard) address of a wallet without keys on this
    /// Mac, as for signing devices.
    func shieldedOnlyAddress(of id: AccountUUID) async throws -> String {
        guard let synchronizer else { throw EngineError.notReady }
        return try await synchronizer.getCustomUnifiedAddress(accountUUID: id, receivers: [.orchard]).stringEncoded
    }

    /// What the chosen wallet can spend now.
    var focusSpendable: Int64 {
        guard let focus else { return spendable }
        return signerBalances[focus]?.spendable ?? 0
    }

    /// A given wallet's whole balance, also what still waits for confirmations.
    func balance(of account: AccountUUID?) -> Int64 {
        guard let id = account ?? focus, id != self.account else { return total }
        return signerBalances[id]?.total ?? 0
    }

    /// What a given wallet can spend now: nil is the one on the key ring.
    func spendable(of account: AccountUUID?) -> Int64 {
        guard let account else { return focusSpendable }
        if account == self.account { return spendable }
        return signerBalances[account]?.spendable ?? 0
    }

    /// Adds a wallet with its own 24 words on this Mac. Returns its account.
    func addMacWallet(name: String, phrase: String, passphrase: String? = nil, birthday: Int) async throws -> AccountUUID {
        guard let synchronizer else { throw EngineError.notReady }
        var seed = try StoredWallet(phrase: phrase, birthday: birthday, passphrase: passphrase).seed()
        defer { Wipe.bytes(&seed) }
        let tool = DerivationTool(networkType: Chain.type)
        let usk = try tool.deriveUnifiedSpendingKey(seed: seed, accountIndex: Zip32AccountIndex(0))
        let ufvk = try tool.deriveUnifiedFullViewingKey(from: usk)
        // The engine wants the seed's ZIP 32 fingerprint together with the
        // account index (both or neither). It comes from the engine itself.
        var fingerprint = [UInt8](repeating: 0, count: 32)
        let made = seed.withUnsafeBufferPointer { s in
            fingerprint.withUnsafeMutableBufferPointer { f in
                zcashlc_seed_fingerprint(s.baseAddress, UInt(s.count), f.baseAddress)
            }
        }
        guard made else { throw EngineError.notReady }
        let id: AccountUUID
        do {
            id = try await synchronizer.importAccount(
                ufvk: ufvk.stringEncoded, seedFingerprint: fingerprint, zip32AccountIndex: Zip32AccountIndex(0),
                purpose: .spending, name: name, keySource: Self.macKeySource, birthday: BlockHeight(birthday))
            WalletStarts.set(id, birthday)
        } catch {
            await resumeSyncing()
            throw Self.plain(error)
        }
        await resumeSyncing()
        await refreshSealedWallets()
        return id
    }

    /// The oldest block the engine still has to check, for any wallet on the
    /// key ring; nil when nothing is left or the engine cannot say. Read only.
    func oldestBlockToCheck() async -> Int? {
        guard let synchronizer, let overview = try? await synchronizer.scanOverview() else { return nil }
        return overview.toScan.map { Int($0.first) }.min()
    }

    /// Adding a wallet pauses the engine's syncing first. When the attempt
    /// fails (the server did not say what the newest block is), the engine
    /// leaves it paused, and a second, successful attempt does not start it
    /// either: the wallet then stands still until Lock it is opened again
    /// (seen 12 Nov 2026). So after every attempt, syncing is started here.
    /// Starting it while it runs changes nothing.
    func resumeSyncing() async {
        guard let synchronizer else { return }
        try? await synchronizer.start(retry: false)
    }

    /// The engine's "synchronizer not prepared" while adding a wallet means:
    /// the server gave no newest block yet. In plain words.
    nonisolated static func plain(_ error: Error) -> Error {
        if let known = error as? ZcashError, case .synchronizerNotPrepared = known { return EngineError.notConnected }
        return error
    }

    /// Removes a wallet from the key ring (never the main one).
    func removeWallet(_ id: AccountUUID) async throws {
        guard let synchronizer, id != account else { return }
        if focus == id { focus = nil }
        try await synchronizer.deleteAccount(id)
        AddressBook.forget(id)
        WalletStarts.forget(id)
        await refreshSealedWallets()
    }

    /// Per sealed wallet: (usable, total) in zatoshi.
    @Published private(set) var signerBalances: [AccountUUID: (spendable: Int64, total: Int64)] = [:]

    /// Genuine node (issue #6): the tree state at a height from one of
    /// the built-in public servers, never the wallet's own server or a home
    /// node, over a fresh Tor circuit.
    func independentTreeState(height: Int) async throws
        -> (server: String, hash: String, saplingTree: String, orchardTree: String, ironwoodTree: String) {
        guard let synchronizer else { throw EngineError.notReady }
        let host = Server.isBuiltIn && Server.host != GoMaxConfig.host ? Server.host : Server.defaultHost
        let endpoint = LightWalletEndpoint(address: host, port: 443, secure: true)
        let state = try await synchronizer.treeStateOverTor(height: UInt64(height), from: endpoint)
        return (host, state.hash, state.saplingTree, state.orchardTree, state.ironwoodTree)
    }

    enum EngineError: Error, CustomStringConvertible {
        case notReady
        case notConnected
        var description: String {
            switch self {
            case .notReady: return "The wallet is still starting. Try again in a moment."
            case .notConnected: return "Lock it is still connecting. Try again in a moment."
            }
        }
    }

    /// A new shielded-only address (Sapling + Orchard, no transparent part).
    /// Every one belongs to the same account and the same balance.
    func freshShieldedAddress(of wallet: AccountUUID) async throws -> String {
        guard let synchronizer else { throw EngineError.notReady }
        return try await synchronizer.getCustomUnifiedAddress(accountUUID: wallet, receivers: [.sapling, .orchard]).stringEncoded
    }

    /// The wallet chosen on the key ring (the main one when none is).
    var currentAccount: AccountUUID? { current }

    /// The wallet's transparent address (one per wallet, as on Lock it
    /// iPhone), for senders that cannot pay a shielded address.
    func transparentAddress(of wallet: AccountUUID) async throws -> String {
        guard let synchronizer else { throw EngineError.notReady }
        return try await synchronizer.getTransparentAddress(accountUUID: wallet).stringEncoded
    }

    /// How many incoming payments each of the wallet's own addresses received.
    func addressUsage(of wallet: AccountUUID) async throws -> [String: Int] {
        guard let synchronizer else { throw EngineError.notReady }
        var counts: [String: Int] = [:]
        for tx in try await synchronizer.allTransactions() where !tx.isSentTransaction && tx.accountUUID == wallet {
            var paidTo = Set<String>()
            for output in await synchronizer.getTransactionOutputs(for: tx) where !output.isChange {
                if case .address(let recipient) = output.recipient { paidTo.insert(recipient.stringEncoded) }
            }
            for address in paidTo { counts[address, default: 0] += 1 }
        }
        return counts
    }

    // MARK: Sending

    /// A checked, priced payment, ready for the review screen.
    struct SendPlan {
        let proposal: Proposal
        let to: String
        let amount: Int64
        let fee: Int64
        let toSelf: Bool
        var memo: String? = nil
        /// Lock it in and the Ironwood move: Zcash stays in this wallet, so
        /// they do not need the open lock. Only set by planLockIn and
        /// planIronwoodMove.
        var staysInWallet = false
        /// A payment to several recipients in one transaction (build 18).
        var batch: BatchRequest? = nil
    }

    enum SendOutcome {
        /// Made, but Tor could not reach a server. The engine keeps trying
        /// over Tor until the payment is mined or expires; it never goes
        /// out another way unless the owner says so.
        case waitingForTor
        /// Delivered to the server.
        case sent
        /// Created and stored, but not delivered yet. The engine resends it
        /// until it is mined or expires, so the owner must not retry.
        case saved
    }

    enum SendError: Error, CustomStringConvertible {
        case badAddress, tooLittle, belowFee, notEnough, noteToPublic, refused(String), lockClosed, busy
        case notCaughtUp(wallet: Int, network: Int), partlyRefused(String), olderBlocks(since: Int)
        var description: String {
            switch self {
            case .badAddress: return "That is not a valid Zcash address."
            case .tooLittle: return "Enter an amount above zero."
            case .belowFee: return "This amount is not more than the fee, so nothing would arrive. Enter a larger amount."
            case .notEnough: return "Not enough available for this amount plus the fee."
            case .noteToPublic: return "A private note can only go to a shielded address. Remove the note, or use their shielded address."
            case .refused(let why): return "The server refused the payment. Nothing was sent. (\(why))"
            case .lockClosed: return "The lock closed before the payment was signed. Nothing was sent. Open the lock and try again."
            case .busy: return "Another payment is being sent right now. Wait until it is done."
            case .notCaughtUp(let wallet, let network):
                guard wallet > 0, network > 0 else {
                    return "Lock it is still catching up with the Zcash network. You can send once it says Up to date."
                }
                return "Lock it is still catching up (block \(wallet.formatted(.number.locale(Locale(identifier: "en_US")))) of \(network.formatted(.number.locale(Locale(identifier: "en_US"))))). You can send once it says Up to date. Nothing was sent."
            case .olderBlocks(let since):
                return "Lock it is still checking this wallet's older blocks (since block \(since.formatted(.number.locale(Locale(identifier: "en_US"))))), so its balance may not be complete yet. You can send from it once that is done; your other wallets can send now. Nothing was sent."
            case .partlyRefused(let why):
                return "Only part of this payment went through: the first step was sent, the next was refused (\(why)). Your Zcash is not lost: it is on a temporary address of this wallet. Check Activity before sending again."
            }
        }
    }

    /// What to show when pricing a payment failed: the engine's "not enough
    /// funds" in plain words, never its raw text.
    nonisolated static func planProblem(_ error: Error) -> String {
        if let e = error as? ZcashError, case .rustProposalInsufficientFunds = e { return SendError.notEnough.description }
        return String(describing: error)
    }

    /// Prices a payment of `amount` zatoshi, or of everything spendable when nil.
    // MARK: Orchard → Ironwood

    /// Zcash still in the Orchard pool. Since NU6.3 (Ironwood, 28 July 2026,
    /// block 3,428,143) Orchard only allows withdrawals; new Zcash lands in
    /// Ironwood. Only wallets restored from before then can hold Orchard funds.
    @Published var orchardHeld: Int64 = 0

    /// One move of everything in Orchard to this wallet's own Ironwood
    /// receiver: the engine's own migration, with the fee taken so no change
    /// goes back to Orchard. Sapling and Ironwood funds are not touched.
    /// A payment is built for the chain as the wallet sees it: its expiry is
    /// about 40 blocks after the wallet's height. Built while the wallet is
    /// still catching up, it has expired before it is sent (seen 21 Nov
    /// 2026: a TEX payment right after starting, about 1,000 blocks behind,
    /// refused by the node). So nothing is priced or signed until the wallet
    /// is up to date, by the same rule as the status line.
    ///
    /// Up to date means the newest blocks: also when every block is checked
    /// without gaps up to the network block (`wallet`), or when the newest
    /// blocks were seen checked at `newestCheckedAt` (within 3 blocks of the
    /// network block now) while older blocks for a wallet just added are
    /// still checked in the background (25 Nov 2026: pairing a Keystone held
    /// up sending from every wallet for 1.5 hours).
    ///
    /// The shortcut is for the wallet that pays only when its own blocks,
    /// from its start, are all checked (`ownStart`, with `openRanges`): a
    /// wallet paired with an older start waits until its older blocks are
    /// done, the others can send meanwhile.
    nonisolated static func caughtUpProblem(network: Int, wallet: Int, newestCheckedAt: Int? = nil,
                                            ownStart: Int? = nil, openRanges: [(first: Int, end: Int)] = []) -> SendError? {
        if SyncMath.nearlyCurrent(network: network, wallet: wallet) { return nil }
        if let at = newestCheckedAt, network > 0, abs(network - at) <= 3 {
            guard let start = ownStart, !SyncMath.ownChecked(toScan: openRanges, start: start, network: network) else { return nil }
            return .olderBlocks(since: start)
        }
        return .notCaughtUp(wallet: wallet, network: network)
    }

    /// For the wallet that pays: the selected one, or the main wallet for
    /// the Ironwood move.
    private func requireCaughtUp(_ payer: AccountUUID? = nil) throws {
        let id = payer ?? current
        if let problem = Self.caughtUpProblem(network: networkHeight, wallet: walletHeight, newestCheckedAt: newestCheckedAt,
                                              ownStart: id.map { start(of: $0) }, openRanges: openRanges) { throw problem }
    }

    /// Where a wallet's own blocks start: the start Lock it gave it when it
    /// was added, else the main wallet's birthday.
    func start(of id: AccountUUID) -> Int {
        WalletStarts.get(id) ?? birthdayHeight
    }

    /// Ranges the engine still has to check, from the last scan overview.
    private(set) var openRanges: [(first: Int, end: Int)] = []
    /// The selected wallet's own blocks are not all checked yet while the
    /// newest are: its balance and history may still grow.
    @Published private(set) var selectedStillChecking = false
    private func refreshSelectedStillChecking() {
        guard status != .upToDate, networkHeight > 0, let id = current else { selectedStillChecking = false; return }
        selectedStillChecking = !SyncMath.ownChecked(toScan: openRanges, start: start(of: id), network: networkHeight)
    }

    /// The network block at which the newest blocks were last seen checked
    /// without a gap (from the engine's scan state); nil when they were not.
    @Published private(set) var newestCheckedAt: Int?
    /// Older blocks are still being checked while the newest are done.
    var checkingOlder: Bool {
        status != .upToDate && !SyncMath.nearlyCurrent(network: networkHeight, wallet: walletHeight)
            && Self.caughtUpProblem(network: networkHeight, wallet: walletHeight, newestCheckedAt: newestCheckedAt) == nil
    }

    func planIronwoodMove() async throws -> SendPlan {
        guard let synchronizer, let account else { throw EngineError.notReady }
        await refreshNU8()
        try NetworkUpgrade.checkReleases(networkHeight: networkHeight)
        try requireCaughtUp(account)
        let proposal = try await synchronizer.proposeOrchardToIronwoodMigration(accountUUID: account)
        let fee = proposal.totalFeeRequired().amount
        return SendPlan(proposal: proposal, to: "Ironwood", amount: max(0, orchardHeld - fee), fee: fee, toSelf: true, staysInWallet: true)
    }

    // MARK: NU8 phase 1 (behind NU8Check.enabled, off in every release)

    /// Three independent operators, asked only for the upgrade check (not
    /// for reading or sending), each over its own Tor circuit.
    static let nu8QuorumServers: [(operator: String, host: String)] = [
        ("zec.rocks", "zec.rocks"),
        ("ChainSafe", "eu.zec.stardust.rest"),
        ("Zcash Labs", "rpc.fastz.cash"),
    ]

    /// What the last check found, for the debug line in About.
    @Published private(set) var nu8Report = "Off"

    /// Asks the owner's node, or else the three servers, which upgrade comes
    /// next, and keeps the agreed NU8 height in memory. Does nothing while
    /// the switch is off.
    func refreshNU8() async {
        guard NU8Check.enabled else { nu8Report = "Off"; return }
        guard let synchronizer else { return }
        let node = GoMaxNode.shared
        var own = node.readsFromNode ? node.info?.nextUpgrade : nil
        #if ZECKY_TESTNET
        // Testnet build: Bonsai is the only server, so it counts as the
        // owner's node (one vote, no quorum). For testing phase 1 only.
        if let info = try? await synchronizer.serverInfoOverTor(
            from: LightWalletEndpoint(address: Chain.testServer.host, port: Chain.testServer.port, secure: true)),
           info.chainName == Chain.lightwalletdName {
            own = NU8Check.Vote(name: info.upgradeName, height: Int(info.upgradeHeight))
        }
        #endif
        var votes: [NU8Check.Vote?] = []
        var lines: [String] = []
        if let own {
            lines.append("Go Max: next \(own.name.isEmpty ? "none" : "\(own.name) at \(own.height)")")
        } else {
            for server in Self.nu8QuorumServers {
                do {
                    let info = try await synchronizer.serverInfoOverTor(
                        from: LightWalletEndpoint(address: server.host, port: 443, secure: true))
                    guard info.chainName == Chain.lightwalletdName else {
                        votes.append(nil); lines.append("\(server.host): not Mainnet"); continue
                    }
                    votes.append(NU8Check.Vote(name: info.upgradeName, height: Int(info.upgradeHeight)))
                    lines.append("\(server.host): branch \(info.consensusBranchID), next \(info.upgradeName.isEmpty ? "none" : "\(info.upgradeName) at \(info.upgradeHeight)")")
                } catch {
                    votes.append(nil); lines.append("\(server.host): no answer")
                }
            }
        }
        let outcome = NU8Check.decide(own: own, servers: votes)
        NU8Check.remember(outcome)
        switch outcome {
        case .none: lines.append("Result: no NU8 announced")
        case .agreed(let h): lines.append("Result: NU8 at \(h)")
        case .disagree: lines.append("Result: " + NU8Check.disagreeText)
        }
        nu8Report = lines.joined(separator: "\n")
    }

    // MARK: Outside the lock

    /// Zcash on a public (transparent) address: from the Transparent tab on
    /// Receive, or in a wallet restored from another app.
    @Published var outsideTheLock: Int64 = 0

    /// Locks public Zcash in: shields it into this wallet's private pool.
    func planLockIn() async throws -> SendPlan {
        guard let synchronizer, let account else { throw EngineError.notReady }
        await refreshNU8()
        try NetworkUpgrade.checkReleases(networkHeight: networkHeight)
        try requireCaughtUp()
        guard let proposal = try await synchronizer.proposeShielding(
            accountUUID: account, shieldingThreshold: Zatoshi(10_000), memo: .empty, transparentReceiver: nil)
        else { throw SendError.tooLittle }
        let fee = proposal.totalFeeRequired().amount
        return SendPlan(proposal: proposal, to: "Lock it in", amount: max(0, outsideTheLock - fee), fee: fee, toSelf: true, staysInWallet: true)
    }

    /// Why a batch cannot be paid, row by row, before the engine is asked.
    enum BatchProblem: Error, CustomStringConvertible, Equatable {
        case badAddress(Int), noteToPublic(Int), tex(Int), notSaved(Int), severalTransactions
        var description: String {
            switch self {
            case .badAddress(let n): return "Payment \(n) in this request is not to a valid Zcash address. Nothing was sent."
            case .noteToPublic(let n): return "Payment \(n) has a private note but goes to a public (transparent) address, which cannot carry one. Nothing was sent."
            case .tex(let n): return "Payment \(n) goes to a TEX address, which takes two steps. Pay TEX addresses one at a time. Nothing was sent."
            case .notSaved(let n): return "Payment \(n) is not to a saved address, and only saved addresses can be used. Nothing was sent."
            case .severalTransactions: return "This request would need more than one transaction, so it could be paid only in part. Nothing was sent."
            }
        }
    }

    /// Checks every row: a valid mainnet address, no note to a public
    /// address, no TEX (two steps), and saved when only saved addresses may
    /// be used. Row numbers start at 1, as on the receipt.
    nonisolated static func checkBatch(_ batch: BatchRequest, onlySaved: Bool, saved: (String) -> Bool) throws {
        for (i, p) in batch.payments.enumerated() {
            guard let recipient = try? Recipient(p.address, network: Chain.type) else { throw BatchProblem.badAddress(i + 1) }
            if case .tex = recipient { throw BatchProblem.tex(i + 1) }
            if p.memoBytes?.isEmpty == false, case .transparent = recipient { throw BatchProblem.noteToPublic(i + 1) }
            if onlySaved && !saved(p.address) { throw BatchProblem.notSaved(i + 1) }
        }
    }

    /// Prices a payment to every recipient of `batch` in one transaction,
    /// from `from` (nil: the wallet on the key ring). The engine reads the
    /// request Lock it rebuilt from the checked rows (BatchRequest.uri).
    func planBatch(_ batch: BatchRequest, from: AccountUUID? = nil) async throws -> SendPlan {
        guard let synchronizer, let account = from ?? current else { throw EngineError.notReady }
        await refreshNU8()
        try NetworkUpgrade.checkReleases(networkHeight: networkHeight)
        try requireCaughtUp()
        try Self.checkBatch(batch, onlySaved: Contacts.onlySaved) { Contacts.name(for: $0) != nil }
        let spendable = self.spendable(of: account)
        guard batch.total > 0 else { throw SendError.tooLittle }
        do {
            let proposal = try await synchronizer.proposefulfillingPaymentURI(batch.uri, accountUUID: account)
            // One transaction, or nothing: never a request paid in part.
            guard proposal.transactionCount() == 1 else { throw BatchProblem.severalTransactions }
            return SendPlan(proposal: proposal, to: "\(batch.payments.count) recipients", amount: batch.total,
                            fee: proposal.totalFeeRequired().amount, toSelf: false, batch: batch)
        } catch let problem as BatchProblem {
            throw problem
        } catch {
            if batch.total > spendable { throw SendError.notEnough }
            throw error
        }
    }

    /// Prices a payment from `from` (nil: the wallet on the key ring).
    func plan(to address: String, amount: Int64?, memo text: String? = nil, feeIncluded: Bool = false,
              from: AccountUUID? = nil) async throws -> SendPlan {
        guard let synchronizer, let account = from ?? current else { throw EngineError.notReady }
        await refreshNU8()
        try NetworkUpgrade.checkReleases(networkHeight: networkHeight)
        try requireCaughtUp()
        let spendable = self.spendable(of: account)
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let recipient = try? Recipient(trimmed, network: Chain.type) else { throw SendError.badAddress }
        var memo: Memo?
        if let text {
            switch recipient { case .transparent, .tex: throw SendError.noteToPublic; default: break }
            memo = try Memo(string: text)
        }
        let own = Set(AddressBook.load(account))
            .union([(try? await synchronizer.getUnifiedAddress(accountUUID: account).stringEncoded) ?? ""])
        let toSelf = own.contains(trimmed)

        if let amount, feeIncluded {
            // Fee included (as Lock it iPhone): the receiver gets the amount
            // minus the fee. Start from the smallest fee (two ZIP-317
            // actions, 10,000 zats) and follow the engine's quote, as Max
            // does. Asking for the whole amount first would need the amount
            // plus a fee, which a whole balance cannot cover.
            guard amount > 0 else { throw SendError.tooLittle }
            guard amount <= spendable else { throw SendError.notEnough }
            var fee: Int64 = 10_000
            var tried = Set<Int64>()
            var closest: SendPlan?
            for _ in 0..<24 {
                let net = amount - fee
                guard net > 0 else { break }
                guard tried.insert(fee).inserted else { break }
                do {
                    let proposal = try await synchronizer.proposeTransfer(
                        accountUUID: account, recipient: recipient, amount: Zatoshi(net), memo: memo)
                    let quoted = proposal.totalFeeRequired().amount
                    let plan = SendPlan(proposal: proposal, to: trimmed, amount: net, fee: quoted, toSelf: toSelf, memo: text)
                    if quoted == fee { return plan }
                    if quoted < fee {
                        // Fits, with (fee - quoted) left in the wallet; try
                        // giving the receiver that bit too.
                        if closest == nil || net > closest!.amount { closest = plan }
                    }
                    fee = quoted
                } catch ZcashError.rustProposalInsufficientFunds {
                    fee += 5_000
                }
            }
            if let closest { return closest }
            throw amount <= 10_000 ? SendError.belowFee : SendError.notEnough
        }
        if let amount {
            guard amount > 0 else { throw SendError.tooLittle }
            do {
                let proposal = try await synchronizer.proposeTransfer(
                    accountUUID: account, recipient: recipient, amount: Zatoshi(amount), memo: memo)
                return SendPlan(proposal: proposal, to: trimmed, amount: amount,
                                fee: proposal.totalFeeRequired().amount, toSelf: toSelf, memo: text)
            } catch {
                if amount > spendable { throw SendError.notEnough }
                throw error
            }
        }
        // Max: everything spendable leaves, minus exactly the fee, so nothing
        // is left behind. The fee depends on how many notes are spent and on
        // whether a change output is needed, so try, read the engine's quote,
        // and adjust: a rejected try means the fee was too low (one more
        // ZIP-317 action is 5,000 zats); a lower quote means change would be
        // left over, so the amount can go up.
        var fee: Int64 = 10_000
        var tried = Set<Int64>()
        var closest: SendPlan?
        var lastError: Error?
        for _ in 0..<24 {
            let amount = spendable - fee
            guard amount > 0 else { break }
            guard tried.insert(fee).inserted else { break }
            do {
                let proposal = try await synchronizer.proposeTransfer(
                    accountUUID: account, recipient: recipient, amount: Zatoshi(amount), memo: memo)
                let quoted = proposal.totalFeeRequired().amount
                let plan = SendPlan(proposal: proposal, to: trimmed, amount: amount, fee: quoted, toSelf: toSelf, memo: text)
                if quoted == fee { return plan }
                if quoted < fee {
                    // Works, but (fee - quoted) would stay behind as change.
                    if closest == nil || amount > closest!.amount { closest = plan }
                    fee = quoted
                } else {
                    fee = quoted
                }
            } catch {
                lastError = error
                fee += 5_000
            }
        }
        if let closest { return closest }
        if spendable <= 10_000 { throw SendError.notEnough }
        throw lastError ?? SendError.notEnough
    }

    /// Set by the app: whether the lock is open right now. Starts closed.
    var lockIsOpen: () -> Bool = { false }
    private var sendingNow = false

    /// Signs with a key derived from the seed for this payment only, and
    /// hands the result to the server. The caller wipes the seed after.
    func send(_ plan: SendPlan, seed: [UInt8]) async throws -> SendOutcome {
        guard let synchronizer else { throw EngineError.notReady }
        // One payment at a time, whatever the screens do (iPhone audit C-23).
        guard !sendingNow else { throw SendError.busy }
        sendingNow = true
        defer { sendingNow = false }
        // The wallet itself checks the lock, not only the screen (iPhone
        // audit C-09): anything that leaves the wallet needs the open lock,
        // right before the key is made.
        guard plan.staysInWallet || LockRules.maySend(lockOpen: lockIsOpen()) else { throw SendError.lockClosed }
        // Checked again right before signing: the upgrade may have come
        // closer while the payment was being reviewed.
        try NetworkUpgrade.checkReleases(networkHeight: networkHeight)
        try requireCaughtUp()
        let key = try DerivationTool(networkType: Chain.type)
            .deriveUnifiedSpendingKey(seed: seed, accountIndex: Zip32AccountIndex(0))
        // Made first, handed over second: where it goes is Lock it's choice,
        // not the engine's (Tor, or the server Lock it reads from).
        let created = try await synchronizer.broadcaster.createProposedTransactions(proposal: plan.proposal, spendingKey: key)
        let outcome = try await deliver(created)
        await refreshActivity()
        return outcome
    }

    /// The payment that is waiting for Tor, kept so the owner can send it
    /// through the own node instead. Only in memory.
    private var waitingForTor: [CreatedTransaction] = []
    /// What the own node answered the last time a payment was handed to it,
    /// in the engine's words. Shown small when it was not accepted.
    @Published private(set) var ownNodeAnswer: String?

    /// Hands made transactions to the network: over Tor to public servers,
    /// or, with Tor sending off, to the server Lock it reads from.
    private func deliver(_ transactions: [CreatedTransaction]) async throws -> SendOutcome {
        guard let synchronizer else { throw EngineError.notReady }
        let overTor = TorSending.isOn
        let reports = await synchronizer.broadcaster.submit(
            transactions: transactions, to: Server.broadcastEndpoints(overTor: overTor), timing: TorSending.timing(overTor: overTor))
        let outcome = try Self.outcome(of: reports.map(\.outcome), overTor: overTor)
        waitingForTor = outcome == .waitingForTor ? transactions : []
        ownNodeAnswer = nil
        // Remembered across restarts, so Activity and the Send screen can say
        // "not sent yet" for as long as that is true.
        for transaction in transactions {
            if outcome == .sent { Undelivered.remove(transaction.txId) } else { Undelivered.insert(transaction.txId) }
        }
        // How long the engine can keep trying: until the payment's own
        // expiry block, at 25 seconds a block since NU7.
        if outcome != .sent, networkHeight > 0,
           let expiry = transactions.compactMap({ $0.expiryHeight }).min(), expiry > networkHeight {
            retryMinutes = max(1, Int((Double(expiry - networkHeight) * 25 / 60).rounded()))
        } else {
            retryMinutes = nil
        }
        return outcome
    }

    /// For a payment not delivered yet: about how many minutes are left
    /// before it expires. Nil when unknown.
    @Published private(set) var retryMinutes: Int?
    /// "about 16 minutes", or "until it expires" when the time is unknown.
    var retryText: String { retryMinutes.map { "about \($0) minute\($0 == 1 ? "" : "s")" } ?? "a while" }

    /// A payment that was never delivered and has expired: its amount, shown
    /// once on the home screen until Activity is opened. Remembered.
    @Published var cancelledPayment: Int64? = Undelivered.cancelled {
        didSet { Undelivered.cancelled = cancelledPayment }
    }

    /// Whether the wallet on the key ring has a payment no server has taken yet.
    var hasUndelivered: Bool { activity.contains { $0.undelivered } }

    /// What the owner is told, from what the servers answered.
    nonisolated static func outcome(of outcomes: [TransactionSubmissionOutcome], overTor: Bool) throws -> SendOutcome {
        var result: SendOutcome = .sent
        // One outcome per transaction. A payment can be two (TEX: shielded
        // to a temporary address, then to the receiver): when one went
        // through and another was refused, "nothing was sent" is not true.
        if let refusal = outcomes.lazy.compactMap({ outcome -> String? in
            if case .rejected(let code, let message) = outcome { return "\(code): \(message)" }
            return nil
        }).first {
            let accepted = outcomes.contains { if case .accepted = $0 { return true }; return false }
            throw accepted ? SendError.partlyRefused(refusal) : SendError.refused(refusal)
        }
        for outcome in outcomes {
            switch outcome {
            case .accepted: break
            case .rejected: break
            // Over Tor, no answer in time counts as not connected: a blocked
            // network makes Tor hang, not fail. (It may still have gone out;
            // sending the same payment again another way is harmless.)
            case .unreachable, .timedOut: result = overTor ? .waitingForTor : .saved
            case .notAttempted, .cancelled: if result == .sent { result = .saved }
            }
        }
        return result
    }

    /// Whether the payment waiting for Tor can go through your own node.
    var canSendThroughOwnNode: Bool { !waitingForTor.isEmpty && Server.isRockIt }

    /// The owner's choice after Tor failed: the waiting payment goes to the
    /// own node, which announces it from this internet address. The engine's
    /// retries follow from then on.
    func sendThroughOwnNode() async throws -> SendOutcome {
        guard let synchronizer, canSendThroughOwnNode else { return .waitingForTor }
        let reports = await synchronizer.broadcaster.submit(transactions: waitingForTor, to: [Server.endpoint])
        ownNodeAnswer = reports.map { String(describing: $0.outcome) }.joined(separator: ", ")
        let outcome = try Self.outcome(of: reports.map(\.outcome), overTor: false)
        if outcome == .sent { for transaction in waitingForTor { Undelivered.remove(transaction.txId) } }
        waitingForTor = []
        await refreshActivity()
        return outcome
    }

    /// Activity of the selected wallet as CSV rows, with each payment's
    /// note. Read from this Mac's own wallet data; nothing is sent.
    func csvRows() async -> [ActivityCSV.Row] {
        var rows: [ActivityCSV.Row] = []
        for item in activity {
            // A payment to several recipients: a row for each (build 18).
            if (item.recipients ?? 0) > 1 {
                let lines = await paidLines(for: item.id)
                if lines.count > 1 {
                    rows += ActivityCSV.rows(item, lines: lines) { Contacts.name(for: $0) }
                    continue
                }
            }
            rows.append(ActivityCSV.row(item, memo: await note(for: item.id)))
        }
        return rows
    }

    /// The selected wallet's key ring name, for the export file name.
    var currentName: String { current.map(walletName) ?? "wallet" }

    /// The private note that travelled with a payment, read from this Mac's
    /// own wallet data. nil when there is none.
    func note(for id: Data) async -> String? {
        guard let synchronizer, let memos = try? await synchronizer.getMemos(for: id) else { return nil }
        return memos.compactMap { $0.toString()?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }

    /// Settings › Network: payments over Tor, or through the server Lock it reads from.
    func setSendsOverTor(_ on: Bool) async {
        TorSending.isOn = on
        await synchronizer?.submitOverTor(enabled: on)
    }

    /// True while a payment we made is created but not yet mined or expired.
    /// Whether a payment sent from this wallet (nil: the one on the key ring)
    /// is still waiting for its block. Other wallets' payments do not count.
    func hasWaitingPayment(from wallet: AccountUUID? = nil) async -> Bool {
        guard let synchronizer, let txs = try? await synchronizer.allTransactions() else { return false }
        let id = wallet ?? current
        return txs.contains {
            $0.accountUUID == id && $0.isSentTransaction && $0.minedHeight == nil && $0.isExpiredUmined != true
        }
    }

    /// Uses another server from now on.
    func switchServer() async throws {
        guard let synchronizer else { return }
        status = .connecting
        // Go Max's port before Lock it's own Zaino holds it: stop reading
        // and wait; Go Max starts the sync once it does (audit WP4-02).
        if Server.isGoMaxPort && !OwnHelpers.zainoServing {
            holdForOwnNode()
            return
        }
        waitingForOwnNode = false
        if Server.tailscaleNeededButDown { recordProblem(Tailscale.downText) }
        // An onion server is reached through Lock it's own Tor gateway,
        // which has to be up before the engine connects.
        let onion = Server.isOnion
        if onion { await OnionGateway.shared.ready() }
        do {
            try await synchronizer.switchTo(endpoint: Server.endpoint)
            if !onion { OnionGateway.shared.stop() }
        } catch {
            // The engine stops syncing before it tries the new server and
            // leaves it stopped when that server does not answer in time.
            // Go on with the server it had; the caller says what happened.
            try? await synchronizer.start(retry: false)
            throw error
        }
    }

    #if ZECKY_TESTNET
    /// Testnet build, About: the branch this engine signs for at the tip
    /// (0x77190AD9 = NU7: the engine knows testnet's NU7).
    var testnetBranchLine: String {
        guard networkHeight > 0 else { return "…" }
        let branch = UInt32(bitPattern: zcashlc_branch_id_for_height(Int32(networkHeight), 0))
        return String(format: "0x%08X at %d", branch, networkHeight)
    }
    /// Testnet build, About: whether the safety net sees NU8 ahead.
    var testnetServerLine: String {
        ZeckyNextUpgrade.shared.seen.map { String(format: "NU8 ahead (0x%08X)", $0) } ?? "same as the engine"
    }
    #endif

    /// The sync waits until Lock it's own Zaino holds Go Max's port.
    @Published private(set) var waitingForOwnNode = false

    /// Stops reading from Go Max's port (its Zaino is not Lock it's own, or
    /// not yet): the sync waits for `resumeOnOwnNode`.
    func holdForOwnNode() {
        guard let synchronizer, !waitingForOwnNode else { return }
        synchronizer.stop()
        waitingForOwnNode = true
        status = .connecting
    }

    /// Lock it's own Zaino holds Go Max's port: the waiting sync starts.
    func resumeOnOwnNode() async {
        guard waitingForOwnNode, let synchronizer, Server.isGoMaxPort, OwnHelpers.zainoServing else { return }
        waitingForOwnNode = false
        do {
            try await synchronizer.start(retry: true)
            if networkHeight == 0, let tip = try? await synchronizer.latestHeight(), tip > 0, networkHeight == 0 {
                networkHeight = tip
            }
        } catch {
            status = .failed(String(describing: error))
        }
    }

    /// Removes the wallet database and everything the engine stored.
    func erase() async throws {
        guard let synchronizer else { return }
        synchronizer.stop()
        for try await _ in synchronizer.wipe().values {}
        account = nil
        leadWallet = nil
        UserDefaults.standard.removeObject(forKey: Self.leadKey)
        signerSpendable = 0
        signerTotal = 0
        signerBalances = [:]
        sealedWallets = []
        watchWallets = []
        macWallets = []
        focus = nil
        activity = []
        lockedSince = nil
        holdingEntries = []
        pendingIn = 0
        syncedOnce = false
        spendable = 0
        total = 0
        orchardHeld = 0
        outsideTheLock = 0
        status = .connecting
    }

    /// Re-reads the wallet's payments, newest first.
    func refreshActivity() async {
        guard let synchronizer, let txs = try? await synchronizer.allTransactions() else { return }
        noteArrivals(txs)
        // A payment to a TEX address is two transactions; the second one
        // sends to the tex1 address (seen 21 Nov 2026 as "Sent −0.000 ZEC").
        for tx in txs where tx.isSentTransaction && tx.accountUUID == current && !recipientsChecked.contains(tx.rawID) {
            let recipients = await synchronizer.getRecipients(for: tx)
            let tex = recipients.lazy.compactMap { recipient -> String? in
                if case .address(let address) = recipient, case .tex = address { return address.stringEncoded }
                return nil
            }.first
            if let tex { texReceivers[tx.rawID] = tex }
            let outputs = await synchronizer.getTransactionOutputs(for: tx)
            recipientCounts[tx.rawID] = outputs.filter { o in
                guard !o.isChange, case .address = o.recipient else { return false }
                return true
            }.count
            if tx.minedHeight != nil { recipientsChecked.insert(tx.rawID) }
        }
        for tx in txs { overviews[tx.rawID] = tx }
        activity = txs.filter { $0.accountUUID == current }.map { tx in
            let kind: ActivityItem.Kind = tx.isSentTransaction ? .sent : .received
            let state: ActivityItem.State
            if tx.minedHeight != nil { state = .confirmed }
            else if tx.isExpiredUmined == true { state = .expired }
            else { state = .waiting }
            return ActivityItem(id: tx.rawID, kind: kind, amount: Int64(tx.value.amount.magnitude),
                                date: tx.blockTime.map { Date(timeIntervalSince1970: $0) }, state: state,
                                minedHeight: tx.minedHeight.map { Int($0) },
                                undelivered: state == .waiting && Undelivered.ids.contains(tx.rawID),
                                fee: kind == .sent ? tx.fee.map { Int64($0.amount) } : nil,
                                texReceiver: texReceivers[tx.rawID],
                                recipients: kind == .sent ? recipientCounts[tx.rawID] : nil)
        }
        .sorted { ($0.date ?? .distantFuture) > ($1.date ?? .distantFuture) }
        activity = ActivityItem.markTexSteps(activity)
        // A payment that was never taken by a server and has now expired:
        // said once on the home screen. One that is mined is simply done.
        for tx in txs where Undelivered.ids.contains(tx.rawID) {
            if tx.minedHeight != nil {
                Undelivered.remove(tx.rawID)
            } else if tx.isExpiredUmined == true {
                Undelivered.remove(tx.rawID)
                cancelledPayment = Int64(tx.value.amount.magnitude)
            }
        }

        // How long it has been in the lock: from the wallet history alone, as
        // Lock it iPhone. Only payments in a block count. The engine's value
        // is the signed balance change and a send's already includes its fee.
        // Internal moves (locking in, the Ironwood move, a payment to an own
        // address, which changes the balance by the fee only) never start
        // anything.
        let mine = txs.filter { $0.accountUUID == current && $0.isExpiredUmined != true }
        holdingEntries = mine.compactMap { tx -> HoldingEntry? in
            guard let height = tx.minedHeight, let time = tx.blockTime else { return nil }
            return HoldingEntry(height: Int(height), date: Date(timeIntervalSince1970: time),
                                change: tx.value.amount,
                                internalMove: tx.isShielding || tx.poolCrossingValue != nil)
        }
        pendingIn = mine.filter { $0.minedHeight == nil && $0.value.amount > 0 }.reduce(0) { $0 + $1.value.amount }
        lockedSince = Holding.since(holdingEntries)
    }

    // MARK: Arrival messages (as Lock it iPhone's "Locked in" message)

    /// A payment that arrived after the wallet was up to date, for the short
    /// message on the home screen. Any wallet on the key ring.
    struct Arrival: Identifiable, Equatable {
        enum Kind { case lockedIn, shielded }
        let id: Data
        let account: AccountUUID
        let kind: Kind
        let amount: Int64
    }
    /// Waiting to be shown, oldest first.
    @Published private(set) var arrivals: [Arrival] = []
    private var seenPayments: Set<Data> = []
    private var shieldingsWaiting: Set<Data> = []
    /// Payments that already had their message, kept across restarts, so a
    /// payment from the last 30 minutes is not announced again after Lock
    /// it starts anew. Only the newest 100, on this Mac only.
    nonisolated static let announcedKey = "app.zecky.lockit.mac.announced"
    private var announced = Set(UserDefaults.standard.stringArray(forKey: WalletEngine.announcedKey) ?? [])
    private var announcedOrder = UserDefaults.standard.stringArray(forKey: WalletEngine.announcedKey) ?? []

    private nonisolated static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// One payment for one wallet: a payment between two wallets on this
    /// Mac has a line for each.
    private nonisolated static func key(_ tx: ZcashTransaction.Overview) -> String {
        hex(tx.rawID) + ":" + KeyRingVault.hex(tx.accountUUID)
    }

    private func markAnnounced(_ ids: [String]) {
        for id in ids where !announced.contains(id) {
            announced.insert(id); announcedOrder.append(id)
        }
        if announcedOrder.count > 100 {
            announcedOrder.removeFirst(announcedOrder.count - 100)
            announced = Set(announcedOrder)
        }
        UserDefaults.standard.set(announcedOrder, forKey: Self.announcedKey)
    }

    /// The next message, never one already shown in this session.
    private var shownArrivals: Set<String> = []
    func takeArrival() -> Arrival? {
        while !arrivals.isEmpty {
            let next = arrivals.removeFirst()
            if shownArrivals.insert(Self.hex(next.id) + ":" + KeyRingVault.hex(next.account)).inserted { return next }
        }
        return nil
    }

    /// Payments already there when the wallet catches up are history, not
    /// news: only what arrives after that gets a message.
    private func noteArrivals(_ txs: [ZcashTransaction.Overview]) {
        let fresh = txs.filter { !seenPayments.contains($0.rawID) }
        fresh.forEach { seenPayments.insert($0.rawID) }
        // Locking in transparent Zcash: news once it is in a block.
        let shielded = txs.filter { $0.isShielding && $0.minedHeight != nil && shieldingsWaiting.contains($0.rawID) }
        shielded.forEach { shieldingsWaiting.remove($0.rawID) }
        txs.filter { $0.isShielding && $0.minedHeight == nil && $0.isExpiredUmined != true }
            .forEach { shieldingsWaiting.insert($0.rawID) }
        // Only what is clearly new is news: still waiting for a block, or in
        // a block from the last 30 minutes. Always, not only before the
        // first catch-up: a newly added wallet finds its old payments while
        // the others are up to date, and those are history.
        let network = networkHeight
        let since = seenCurrentAt
        if isCurrent { seenCurrentAt = Date() }
        // A payment between two wallets on this Mac is one transaction with
        // a line per wallet: only the receiving wallet's line is news. The
        // sending wallet's line (it sent notes, its change comes back) never is.
        let received = fresh.filter {
            !$0.isSentTransaction && $0.sentNoteCount == 0 && !$0.isShielding && $0.poolCrossingValue == nil
                && $0.isExpiredUmined != true && $0.value.amount > 0
                && Self.isNews(minedHeight: $0.minedHeight.map { Int($0) }, blockTime: $0.blockTime, network: network, since: since)
        }
        // One message per payment: the engine can list a payment more than
        // once (one line per pool it arrived in), so each id counts once.
        // Counted per wallet and payment together.
        var taken = Set<String>()
        let newShielded = shielded.filter { !announced.contains(Self.key($0)) && taken.insert(Self.key($0)).inserted }
        let newReceived = received.filter { !announced.contains(Self.key($0)) && taken.insert(Self.key($0)).inserted }
        markAnnounced((newShielded + newReceived).map(Self.key))
        arrivals += newShielded.map { Arrival(id: $0.rawID, account: $0.accountUUID, kind: .shielded, amount: Int64($0.value.amount.magnitude)) }
        arrivals += newReceived.map { Arrival(id: $0.rawID, account: $0.accountUUID, kind: .lockedIn, amount: $0.value.amount) }
    }

    /// A payment is news when it is still waiting for a block, or in one of
    /// the last 100 blocks (about 40 minutes), or its block is from the last
    /// 30 minutes, or from after Lock it was last up to date (`since`: a
    /// payment that came while this Mac slept). Older payments found later
    /// are history.
    nonisolated static func isNews(minedHeight: Int?, blockTime: TimeInterval?, network: Int,
                                   since: Date? = nil, now: Date = Date()) -> Bool {
        guard let minedHeight else { return true }
        if network > 0, minedHeight >= network - 100 { return true }
        let recent = now.addingTimeInterval(-30 * 60)
        let from = min(recent, since ?? recent)
        return (blockTime ?? 0) >= from.timeIntervalSince1970
    }
    /// When Lock it was last up to date, in memory: after a sleep, payments
    /// from since then still get their message.
    private var seenCurrentAt: Date?

    /// The key ring name of a wallet, for the arrival message.
    func walletName(_ id: AccountUUID) -> String {
        if let lead = leadWallet, lead.id == id { return WalletNames.display(lead, lead: true) }
        if let wallet = (macWallets + sealedWallets + watchWallets).first(where: { $0.id == id }) {
            return WalletNames.display(wallet, lead: false)
        }
        return id == account ? "This Mac" : "Wallet"
    }

    // MARK: Sync details (as Lock it iPhone's sync sheet)

    /// Up to date for what the screen shows: also while the engine quickly
    /// checks a new block or two (every 25 seconds), so the status line and
    /// the dot do not flicker with each block.
    var isCurrent: Bool {
        switch status {
        case .upToDate: return true
        case .syncing: return Self.caughtUpProblem(network: networkHeight, wallet: walletHeight, newestCheckedAt: newestCheckedAt) == nil
        default: return false
        }
    }

    /// Bumped when the security keys change outside the settings screen.
    @Published var keysChanged = 0

    /// The wallet's birthday block, from start.
    @Published private(set) var birthdayHeight = 0
    /// Every block up to here is checked, without gaps.
    @Published private(set) var walletHeight = 0
    /// The engine's progress, 0…1 (1 when up to date).
    @Published private(set) var syncFraction = 0.0
    /// The last few problems, newest first. In memory only: gone when Lock
    /// it quits. Plain messages, no addresses or amounts.
    @Published private(set) var problems: [SyncMath.Problem] = []
    /// Recent (time, wallet height) samples for a rough time to go.
    private(set) var heightSamples: [SyncMath.Sample] = []
    /// Blocks still open (all ranges) over the last minute, for the pace.
    private(set) var openSamples: [SyncMath.Sample] = []

    private func recordProblem(_ message: String, detail: String? = nil) {
        problems = SyncMath.adding(SyncMath.Problem(at: Date(), message: message, detail: detail), to: problems)
    }

    // Keeps macOS from slowing Lock it down (App Nap) while it checks
    // blocks. The Mac can still sleep; dropped once up to date.
    private var busyToken: NSObjectProtocol?

    private func keepAwake(_ busy: Bool) {
        if busy, busyToken == nil {
            busyToken = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Checking blocks")
        } else if !busy, let token = busyToken {
            ProcessInfo.processInfo.endActivity(token)
            busyToken = nil
        }
    }

    private var activityAt = Date.distantPast

    private func apply(_ state: SynchronizerState) {
        let scanned = Int(state.fullyScannedHeight)
        #if ZECKY_TESTNET
        // Testnet build: the engine's own words for every error, to see why
        // a block is not checked (Bonsai test, 10 Dec 2026).
        if case .error(let error) = state.syncStatus {
            let raw = "Engine: \(error) · engine tip \(state.latestBlockHeight), wallet \(state.fullyScannedHeight)"
            if problems.first?.message != raw { recordProblem(raw) }
        }
        #endif
        if case .error(let error) = state.syncStatus, SyncMath.isDroppedConnection(String(describing: error)) {
            if droppedSince == nil { droppedSince = Date() }
            recordProblem(SyncMath.droppedText, detail: SyncMath.engineWords(String(describing: error)))
            return
        }
        if scanned > walletHeight || state.syncStatus == .upToDate { droppedSince = nil }
        if scanned > 0, scanned != walletHeight {
            walletHeight = scanned
            // Activity follows each finished batch, not only when up to date.
            if Date().timeIntervalSince(activityAt) >= 5 { activityAt = Date(); Task { await refreshActivity() } }
            heightSamples = Array((heightSamples + [SyncMath.Sample(at: Date(), height: scanned)]).suffix(15))
        }
        // Security keys: remember the highest height seen while synced, and
        // finish a "Lost my keys" removal once its 48 hours are over.
        if isCurrent, networkHeight > 0 {
            SecurityKeys.noteSyncedHeight(networkHeight)
            if SecurityKeys.removal != nil, SecurityKeys.finishRemovalIfDue(syncedHeight: networkHeight) { keysChanged += 1 }
        }
        switch state.syncStatus {
        case .syncing(let progress, _): syncFraction = Double(max(0, min(1, progress)))
        case .upToDate: syncFraction = 1
        default: break
        }
        switch state.syncStatus {
        case .syncing: keepAwake(true)
        case .upToDate, .stopped, .error: keepAwake(false)
        default: break
        }
        switch state.syncStatus {
        case .unprepared: status = .connecting
        case .syncing(let progress, _): status = .syncing(max(0, min(100, Int((progress * 100).rounded(.down)))))
        case .upToDate:
            status = .upToDate
            if !syncedOnce {
                syncedOnce = true
                UserDefaults.standard.set(true, forKey: Self.syncedOnceKey)
            }
            Task { await refreshActivity() }
        case .stopped: break
        case .error(let error): status = .failed(String(describing: error))
        }
        applyBalances(state.accountsBalances)
        if state.latestBlockHeight > 0 { self.networkHeight = Int(state.latestBlockHeight) }
        refreshCheckedPercent()
    }

    /// The balances as the wallet database holds them (also before a sync).
    private func applyBalances(_ balances: [AccountUUID: AccountBalance]) {
        var spendable: Int64 = 0
        var total: Int64 = 0
        var orchard: Int64 = 0
        var unshielded: Int64 = 0
        var sapling: Int64 = 0
        var ironwood: Int64 = 0
        // Only the wallet's own account counts for the lock; a signer's
        // account (Seal it) is shown on its own sheet.
        var signerSpendable: Int64 = 0
        var signerTotal: Int64 = 0
        var perSigner: [AccountUUID: (spendable: Int64, total: Int64)] = [:]
        for (id, balance) in balances where id != account {
            var usable: Int64 = 0
            var all: Int64 = balance.unshielded.amount
            for pool in [balance.saplingBalance, balance.orchardBalance, balance.ironwoodBalance] {
                usable += pool.spendableValue.amount
                all += pool.total().amount
            }
            perSigner[id] = (usable, all)
            // A watch-only wallet is shown on its own, never counted as yours.
            if watchWallets.contains(where: { $0.id == id }) { continue }
            signerSpendable += usable
            signerTotal += all
        }
        self.signerSpendable = signerSpendable
        self.signerTotal = signerTotal
        self.signerBalances = perSigner
        for (id, balance) in balances where id == account {
            orchard += balance.orchardBalance.total().amount
            unshielded += balance.unshielded.amount
            sapling += balance.saplingBalance.total().amount
            ironwood += balance.ironwoodBalance.total().amount
            for pool in [balance.saplingBalance, balance.orchardBalance, balance.ironwoodBalance] {
                spendable += pool.spendableValue.amount
                total += pool.total().amount
            }
            total += balance.unshielded.amount
        }
        self.spendable = spendable
        self.total = total
        self.orchardHeld = orchard
        self.outsideTheLock = unshielded
        self.pools = Pools(ironwood: ironwood, orchard: orchard, sapling: sapling, transparent: unshielded)
    }

    // MARK: How much is checked (the sync ring, as Lock it iPhone)

    /// The share of every block from the wallet birthday to the network block
    /// that is checked, one decimal, worked out from the engine's own list of
    /// ranges still to scan. The engine's progress only covers its current
    /// batch, so after a night closed it jumped from 0 to 100; this starts
    /// near the top (e.g. 99.6) instead. Nil until the network block is known.
    @Published private(set) var checkedPercent: Double?
    /// Blocks between the wallet birthday and the network block still to
    /// check, from the same ranges (nil until known).
    @Published private(set) var openBlocks: Int?
    /// How far this wallet is checked without gaps from its own birthday.
    @Published private(set) var walletCheckedTo: Int?
    /// Older blocks below this wallet's birthday that the engine checks for
    /// another wallet on the key ring: from where, and the share done (0…1).
    @Published private(set) var olderStart: Int?
    @Published private(set) var olderShare: Double?
    /// The last numbers from the previous run, shown until fresh ones arrive.
    @Published private(set) var lastWalletCheckedTo: Int? = WalletEngine.remembered("app.zecky.lockit.mac.lastCheckedTo")
    @Published private(set) var lastCheckedPercent: Double? = UserDefaults.standard.object(forKey: "app.zecky.lockit.mac.lastPercent") as? Double
    private static let olderStartKey = "app.zecky.lockit.mac.olderStart"
    private nonisolated static func remembered(_ key: String) -> Int? {
        let v = UserDefaults.standard.integer(forKey: key); return v > 0 ? v : nil
    }
    private func remember(percent: Double?, checkedTo: Int?) {
        if let percent { UserDefaults.standard.set(percent, forKey: "app.zecky.lockit.mac.lastPercent") }
        if let checkedTo { UserDefaults.standard.set(checkedTo, forKey: "app.zecky.lockit.mac.lastCheckedTo") }
    }

    /// "Syncing 99.6%" from the checked share; "Syncing…" until it is known.
    var syncingText: String {
        // Every block since the birthday checked; the engine is only on older
        // blocks for another wallet.
        if openBlocks == 0 { return "Up to date · checking older blocks" }
        return checkedPercent.map { "Syncing " + String(format: "%.1f", min(99.9, $0)) + "%" } ?? "Syncing…"
    }
    private var overviewAt = Date.distantPast
    private var readingOverview = false

    private func refreshCheckedPercent() {
        if status == .upToDate {
            checkedPercent = 100; openBlocks = 0; walletCheckedTo = networkHeight > 0 ? networkHeight : nil
            openRanges = []; selectedStillChecking = false
            olderStart = nil; olderShare = nil
            UserDefaults.standard.removeObject(forKey: Self.olderStartKey)
            remember(percent: 100, checkedTo: walletCheckedTo)
            return
        }
        guard let synchronizer, !readingOverview, Date().timeIntervalSince(overviewAt) >= 2 else { return }
        guard networkHeight > 0, birthdayHeight > 0 else { checkedPercent = nil; openBlocks = nil; walletCheckedTo = nil; return }
        readingOverview = true
        overviewAt = Date()
        Task {
            defer { readingOverview = false }
            // Read only: the engine's scan state, nothing is changed.
            guard let overview = try? await synchronizer.scanOverview() else { return }
            let ranges = overview.toScan.map { (first: Int($0.first), end: Int($0.end)) }
            openRanges = ranges
            refreshSelectedStillChecking()
            newestCheckedAt = SyncMath.newestChecked(toScan: ranges, network: networkHeight) ? networkHeight : nil
            openSamples = Array((openSamples + [SyncMath.Sample(at: Date(), height: SyncMath.openCount(toScan: ranges, tip: networkHeight))]).suffix(30))
            guard let share = SyncMath.checkedShare(toScan: ranges, birthday: birthdayHeight, tip: networkHeight) else { return }
            let open = Int(((1 - share) * Double(networkHeight - birthdayHeight)).rounded())
            openBlocks = open
            checkedPercent = SyncMath.ringPercent(share: share, synced: status == .upToDate || open == 0)
            walletCheckedTo = SyncMath.checkedThrough(toScan: ranges, birthday: birthdayHeight, tip: networkHeight)
            remember(percent: checkedPercent, checkedTo: walletCheckedTo)
            // Older blocks, below this wallet's birthday: read from the same
            // ranges. Where they started is remembered, so the share grows.
            let older = SyncMath.older(toScan: ranges, birthday: birthdayHeight,
                                       start: Self.remembered(Self.olderStartKey))
            if let older {
                UserDefaults.standard.set(older.start, forKey: Self.olderStartKey)
                olderStart = older.start; olderShare = older.share
            } else {
                UserDefaults.standard.removeObject(forKey: Self.olderStartKey)
                olderStart = nil; olderShare = nil
            }
        }
    }

    /// Your Zcash by pool, straight from the engine's balance report.
    struct Pools: Equatable { var ironwood: Int64 = 0, orchard: Int64 = 0, sapling: Int64 = 0, transparent: Int64 = 0 }
    @Published var pools = Pools()
}

/// Activity as a CSV file for bookkeeping: one line per payment, amounts in
/// ZEC with 8 decimals and a dot, local time with its offset. Anyone can send
/// a memo, so a field that a spreadsheet would read as a formula gets a
/// leading ' and every field is quoted the standard way (RFC 4180).
enum ActivityCSV {
    struct Row: Equatable {
        let date: Date?
        let received: Bool
        let description: String
        /// What was received, or what the receiver got: a send's fee is
        /// only in `fee`, so amount + fee is what left the wallet.
        let amount: Int64
        let fee: Int64?
        let status: String
        let block: Int?
        let memo: String?
        let txid: String
    }

    nonisolated static let header = "date,direction,description,amount_zec,fee_zec,status,block,memo,txid"

    /// One Activity line as a row. The engine's sent amount includes the
    /// fee; here it is taken out, so a TEX forwarding step (only its fee
    /// leaves) is 0 with its fee, and nothing is counted twice.
    nonisolated static func row(_ item: WalletEngine.ActivityItem, memo: String?) -> Row {
        let status: String
        switch item.state {
        case .confirmed: status = "confirmed"
        case .waiting: status = "waiting"
        case .expired: status = "expired"
        }
        let received = item.kind == .received
        let amount = received ? item.amount : max(0, item.amount - (item.fee ?? 0))
        // Only the fee left and it was no TEX step: a move inside the wallet
        // (locking in, the Ironwood move, a payment to an own address).
        let description = !received && amount == 0 && item.texStep == nil ? "Moved inside the wallet · fee" : item.title
        return Row(date: item.date, received: received, description: description, amount: amount,
                   fee: received ? nil : item.fee, status: status, block: item.minedHeight, memo: memo, txid: item.txid)
    }

    /// A payment to several recipients, one row each: who (a saved name,
    /// or the full address), what they got and their note. The fee is on
    /// the first row only, so the amounts and fees add up to what left the
    /// wallet; every row has the same transaction ID.
    nonisolated static func rows(_ item: WalletEngine.ActivityItem, lines: [WalletEngine.PaidLine],
                                 name: (String) -> String?) -> [Row] {
        let base = row(item, memo: nil)
        return lines.enumerated().map { i, line in
            Row(date: base.date, received: false,
                description: "Sent to \(lines.count) recipients · \(i + 1) of \(lines.count) · \(name(line.address) ?? line.address)",
                amount: line.amount, fee: i == 0 ? base.fee : nil, status: base.status, block: base.block,
                memo: line.note, txid: base.txid)
        }
    }

    /// 8 decimals, no rounding: 123456789 zatoshi is 1.23456789.
    nonisolated static func zec(_ zatoshi: Int64) -> String {
        let sign = zatoshi < 0 ? "-" : ""
        let z = zatoshi.magnitude
        let frac = String(z % 100_000_000)
        return sign + String(z / 100_000_000) + "." + String(repeating: "0", count: 8 - frac.count) + frac
    }

    /// One field: formula guard first, then quoted when needed.
    nonisolated static func field(_ raw: String) -> String {
        var text = raw
        if let first = text.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) { text = "'" + text }
        let needsQuotes = text.contains { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }
            || text.first == " " || text.last == " "
        return needsQuotes ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }

    nonisolated static func date(_ date: Date?, zone: TimeZone) -> String {
        guard let date else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd HH:mm:ss xxxxx"
        return f.string(from: date)
    }

    nonisolated static func line(_ row: Row, zone: TimeZone) -> String {
        [date(row.date, zone: zone), row.received ? "received" : "sent", field(row.description), zec(row.amount),
         row.fee.map { zec($0) } ?? "", row.status, row.block.map { String($0) } ?? "",
         field(row.memo ?? ""), field(row.txid)].joined(separator: ",")
    }

    /// The whole file, UTF-8 with a byte order mark so Excel reads memos
    /// with accents or emoji right, lines ending in CRLF.
    nonisolated static func file(_ rows: [Row], zone: TimeZone = .current) -> Data {
        let text = ([header] + rows.map { line($0, zone: zone) }).joined(separator: "\r\n") + "\r\n"
        return Data("\u{FEFF}".utf8) + Data(text.utf8)
    }

    /// zecky-shop-2026-11-25.csv: the wallet name in plain letters.
    nonisolated static func fileName(wallet: String, now: Date = Date(), zone: TimeZone = .current) -> String {
        let slug = wallet.lowercased().unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = "yyyy-MM-dd"
        return "zecky-" + (slug.isEmpty ? "wallet" : slug) + "-" + f.string(from: now) + ".csv"
    }
}

/// Where each wallet Lock it added starts (its birthday), on this Mac only:
/// the engine does not report it. Wallets without one use the main wallet's.
enum WalletStarts {
    nonisolated static let key = "app.zecky.lockit.mac.walletStarts"
    static func get(_ id: AccountUUID) -> Int? {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Int])?[KeyRingVault.hex(id)]
    }
    static func set(_ id: AccountUUID, _ height: Int) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: Int]) ?? [:]
        all[KeyRingVault.hex(id)] = height
        UserDefaults.standard.set(all, forKey: key)
    }
    static func forget(_ id: AccountUUID) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: Int]) ?? [:]
        all[KeyRingVault.hex(id)] = nil
        UserDefaults.standard.set(all, forKey: key)
    }
    /// For Erase everything.
    static func erase() { UserDefaults.standard.removeObject(forKey: key) }
}

/// Tor for reading from an onion server. The engine's own Tor client (Arti
/// 0.43) reaches an onion service once and then fails to obtain new
/// hidden-service circuits (tested 9 Dec 2026), while the Arti 2.8 inside
/// this build reaches the same onions every time. So for an onion server
/// Lock it starts that Arti as a Tor gateway on this Mac only (127.0.0.1),
/// and the engine's normal gRPC connection goes through it (SOCKS5), with
/// its usual keep-alive, time limits and reconnecting. Started only while an
/// onion server is chosen; no onion service of its own, no wallet data.
/// When it cannot start, an onion server cannot be reached.
@MainActor
final class OnionGateway {
    static let shared = OnionGateway()
    /// Not Arti's usual 9150, which the Genuine node's own Arti uses.
    static let socksPort: UInt16 = 9152

    private var process: Process?
    private var lifeline: Pipe?
    /// The SOCKS port was free right before this Arti was started, and when.
    private var portWasFree = false
    private var startedAt: Date?

    private var root: URL? { GoMaxNode.folder?.appendingPathComponent("arti-reading", isDirectory: true) }

    private func config(_ root: URL) -> String {
        """
        # Written by Lock it (reading from an onion server).
        [storage]
        cache_dir = "\(root.appendingPathComponent("cache").path)"
        state_dir = "\(root.appendingPathComponent("state").path)"

        [logging]
        console = "info"

        [proxy]
        socks_listen = "127.0.0.1:\(Self.socksPort)"
        """
    }

    /// Starts the gateway if needed and waits (up to 30 s) until it takes
    /// connections; then tells the engine to use it for onion servers.
    func ready() async {
        if process?.isRunning != true {
            process = nil
            portWasFree = !(await Self.listening(Self.socksPort))
            startedAt = Date()
            guard start() else { OnionProxy.port = 0; return }
        }
        let socks = Int(Self.socksPort)
        for _ in 0..<60 {
            // Only once this Arti holds the port: another program on it
            // would get the onion traffic (audit NEW-08). When macOS does not
            // let Lock it look, the start check: the port was free just
            // before, and Arti stops when it cannot take it.
            if await Self.listening(Self.socksPort), let keeper = process?.processIdentifier {
                let held = await Task.detached(operation: { PortOwner.heldByChild(of: keeper, port: socks) }).value
                let byStart = held == nil && portWasFree && Date().timeIntervalSince(startedAt ?? Date()) >= 5
                if held == true || byStart {
                    OnionProxy.port = Int(Self.socksPort)
                    return
                }
            }
            guard process?.isRunning == true else { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        AttestLog.write("Onion gateway did not start; the onion server is not reached (never directly). See arti-reading.log.")
        OnionProxy.port = 0
    }

    func stop() {
        OnionProxy.port = 0
        process?.interrupt()
        process = nil
        lifeline = nil
    }

    private func start() -> Bool {
        guard let root, case .success(let arti) = GoMaxNode.verifiedHelper("arti"),
              let logs = AttestLog.folder else { return false }
        do {
            let fm = FileManager.default
            for dir in ["cache", "state"] {
                try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
            }
            try fm.createDirectory(at: logs, withIntermediateDirectories: true)
            let configURL = root.appendingPathComponent("arti.toml")
            try config(root).write(to: configURL, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", GoMaxNode.keeper, arti.path, "proxy", "-c", configURL.path]
            // Same as the Genuine node's Arti: the sandbox hides parent
            // folders, so Arti's folder-permission check is off.
            process.environment = ProcessInfo.processInfo.environment.merging(["ARTI_FS_DISABLE_PERMISSION_CHECKS": "1"]) { $1 }
            let log = try GoMaxNode.logHandle(logs.appendingPathComponent("arti-reading.log"))
            let lifeline = Pipe()
            process.standardOutput = log
            process.standardError = log
            process.standardInput = lifeline
            process.qualityOfService = .utility
            try process.run()
            self.process = process
            self.lifeline = lifeline
            return true
        } catch {
            AttestLog.write("Onion gateway: could not start Arti: \(error.localizedDescription)")
            return false
        }
    }

    /// Whether something on 127.0.0.1 takes connections on this port.
    nonisolated private static func listening(_ port: UInt16) async -> Bool {
        await Task.detached {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            return withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                }
            }
        }.value
    }
}
