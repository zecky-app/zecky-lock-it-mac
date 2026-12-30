import AppKit
import CryptoKit
import Foundation
import IOKit.ps
import Network

/// Go Max: runs the node and its light-wallet server inside Lock it.
///
/// One switch. On starts Zakura (the node) and Zaino (the light-wallet
/// server) from inside the app, with the settings from GoMax.swift. The node
/// checks the chain, keeps a window of recent blocks, and when it is at the
/// tip Lock it switches its own server to it. Off stops both and keeps the
/// data; Remove deletes it. The programs run while Lock it is open.
///
/// Both programs talk only to this Mac (127.0.0.1), apart from the node's
/// peer-to-peer connections to other Zcash nodes. Lock it reads the node's
/// status over its JSON-RPC on this Mac; nothing here uses the web.
@MainActor
final class GoMaxNode: ObservableObject {
    static let shared = GoMaxNode()

    @Published private(set) var phase: GoMaxPhase = .off
    @Published private(set) var info: GoMaxChainInfo?
    @Published private(set) var retention = GoMaxConfig.retentionSyncing
    /// The last thing that went wrong, in plain words.
    @Published private(set) var problem: String?
    /// While the first check runs: when it should be done (nil while the
    /// speed is still being measured), and where it stands against the
    /// spam years. Both nil once the node is up to date.
    @Published private(set) var finishAt: Date?
    @Published private(set) var spamLine: String?
    /// The node's height over the last hour, for the expected finish.
    private var pace = GoMaxPace.Samples()

    /// The data overview: bytes from and to other nodes over every run of
    /// Zakura, and what Go Max's folder holds. Counted on this Mac only.
    @Published private(set) var downloaded = GoMaxData.Total()
    @Published private(set) var uploaded = GoMaxData.Total()
    @Published private(set) var kept: Double?
    /// macOS reports Low Data Mode or a costly connection (a phone's hotspot).
    @Published private(set) var limitedConnection = false
    /// Issue #6: the node's chain data is exactly as this Lock it left it
    /// when it last stopped the node cleanly (the seal in Lock it's own
    /// Keychain item matched before this start). False after a change made
    /// while Lock it was closed, after a crash, and before the first clean
    /// stop. Genuine node signs no chain fingerprint while it is false.
    @Published private(set) var dataUnchangedSinceLockIt = false
    private static let sealService = "app.zecky.lockit.mac.gomax.dataseal"
    private static let downloadedKey = "goMax.data.downloaded"
    private static let uploadedKey = "goMax.data.uploaded"
    private var lastCount = Date.distantPast
    private var lastKept = Date.distantPast
    private let pathMonitor = NWPathMonitor()
    /// Whether this run of Zakura has its metrics endpoint.
    private var metricsOn = true

    /// The wallet engine, to switch its server. Set when the wallet starts.
    weak var engine: WalletEngine?

    // MARK: Remembered settings

    private static let enabledKey = "goMax.enabled"
    private static let onlyPluggedInKey = "goMax.onlyPluggedIn"
    private static let widenedKey = "goMax.widened"
    /// The server before Go Max, in the Keychain like the server itself.
    private static let previousService = "app.zecky.lockit.mac.gomax.previous"

    var enabled: Bool {
        get { SecureSetting.bool(Self.enabledKey, default: false) }
        set { SecureSetting.setBool(Self.enabledKey, newValue); objectWillChange.send() }
    }
    /// "Only sync while plugged in": on by default on a Mac with a battery.
    /// On battery, the first check and catching up wait for the charger; a
    /// node that is up to date keeps running (it needs little power then).
    var onlyWhilePluggedIn: Bool {
        get {
            SecureSetting.bool(Self.onlyPluggedInKey, default: PowerSource.read().hasBattery)
        }
        set {
            SecureSetting.setBool(Self.onlyPluggedInKey, newValue)
            objectWillChange.send()
            Task { await powerLook() }
        }
    }
    private var widened: Bool {
        get { UserDefaults.standard.bool(forKey: Self.widenedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.widenedKey) }
    }
    private static var previousServer: String? {
        get { (try? KeyStore.read(service: previousService)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) } }
        set {
            if let newValue { try? KeyStore.save(Data(newValue.utf8), service: previousService) }
            else { try? KeyStore.delete(service: previousService) }
        }
    }

    // MARK: Where things are

    /// The two programs, next to Lock it's own in Contents/MacOS. A build
    /// without them (no GoMax/bin on the Mac that built it) has no Go Max.
    /// Detailed Zaino logs, for one launch only: read from the launch
    /// arguments, never from saved settings. UserDefaults would also read a
    /// value written to Lock it's preferences file, which would keep the
    /// detailed logs (with addresses) on for every launch (audit, 22 Nov 2026).
    nonisolated static func detailedLogs(_ arguments: [String]) -> Bool {
        guard let i = arguments.firstIndex(of: "-goMax.detailedLogs"), i + 1 < arguments.count else { return false }
        return ["YES", "yes", "1", "true"].contains(arguments[i + 1])
    }

    nonisolated static func helper(_ name: String) -> URL? {
        guard let url = Bundle.main.url(forAuxiliaryExecutable: name),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }
    static var isAvailable: Bool { helper("zakurad") != nil && helper("zainod") != nil }

    /// A helper that is there and matches the fingerprint built into Lock it
    /// (`NestedCode`); otherwise the reason it is refused. Called right
    /// before every start, so a program changed after installing is not run.
    nonisolated static func verifiedHelper(_ name: String) -> Result<URL, NestedCode.Refusal> {
        guard let url = helper(name) else { return .failure(.missing(name)) }
        return NestedCode.check(name, at: url).map { _ in url }
    }

    /// Lock it's own folder (the sandbox container), left out of Time Machine.
    static var folder: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("GoMax", isDirectory: true)
    }
    private struct Paths {
        let root, zakuraData, zainoData, logs, zakuraConfig, zainoConfig, zakuraLog, zainoLog, zakuraPid, zainoPid: URL
        init(_ root: URL) {
            self.root = root
            zakuraData = root.appendingPathComponent("zakura", isDirectory: true)
            zainoData = root.appendingPathComponent("zaino", isDirectory: true)
            logs = root.appendingPathComponent("logs", isDirectory: true)
            zakuraConfig = root.appendingPathComponent("zakura.toml")
            zainoConfig = root.appendingPathComponent("zainod.toml")
            zakuraLog = logs.appendingPathComponent("zakura.log")
            zainoLog = logs.appendingPathComponent("zaino.log")
            zakuraPid = root.appendingPathComponent("zakura.pid")
            zainoPid = root.appendingPathComponent("zaino.pid")
        }
    }
    private var paths: Paths? { Self.folder.map(Paths.init) }

    /// Whether the node has data on this Mac (so Remove means something).
    var hasData: Bool {
        guard let p = paths else { return false }
        return FileManager.default.fileExists(atPath: p.zakuraData.path)
    }

    var logsFolder: URL? { paths?.logs }

    // MARK: State

    private var zakura: Process?
    /// True once this Lock it found Go Max's ports free and started its own
    /// node on them; false again when the node stops. While the node runs,
    /// nothing else can hold its port. Used by the attested-statement
    /// experiment, which may not inspect processes inside the sandbox.
    private var startedOnFreePorts = false
    var ownNodeRunning: Bool { startedOnFreePorts && zakura?.isRunning == true }
    private var zaino: Process?
    /// The writing ends that tell each program Lock it is still there.
    private var lifelines: [Process: Pipe] = [:]
    private var timer: Timer?
    private var busy = false
    private var wasEverReady = false
    /// Lock it was switched to the node in this run; switched back on a
    /// problem or Off. Only once per run, so a server picked by hand while
    /// Go Max is on is respected.
    private var switchedToNode = false
    private var zainoRestarts = 0
    /// Looks in a row with the node at the tip and Zaino listening. Lock it
    /// is switched over after three (half a minute): right after a start
    /// Zaino is still a few blocks behind the node, and the wallet's
    /// requests for the newest blocks fail until it has caught up.
    private var steadyLooks = 0
    /// Answers the node missed in a row while running. A node busy checking
    /// blocks can be slow to answer; only a minute of silence is a problem.
    private var missedAnswers = 0
    private var awake: NSObjectProtocol?
    private var loaded = false

    /// Up to date by the node's own count, but no new block for five
    /// minutes (blocks come every 25 seconds): this Mac has most likely lost
    /// its connection. The node cannot tell by itself.
    @Published private(set) var quietMinutes: Int?
    /// The node has had no connection to any other Zcash node for a minute
    /// (six looks in a row): it cannot fetch blocks, whatever it still has
    /// to catch up. Offline, or a network that blocks Zcash nodes.
    @Published private(set) var disconnected = false
    /// How many other Zcash nodes the node is connected to, as it last said.
    @Published private(set) var peers: Int?
    /// The wallet still has to check blocks from here, and the node no
    /// longer has them (it keeps only recent blocks): Lock it reads from its
    /// server until they are checked. Nil otherwise.
    @Published private(set) var olderFrom: Int?
    /// Lock it reads from the node, the node moves on, and the wallet has
    /// not heard of a new block for five minutes.
    @Published private(set) var walletQuiet = false
    private var reconnectedWhileQuiet = false
    /// When the engine was last started again because it could not reach
    /// the node (see watchWallet).
    private var lastUnreachableRetry: Date?
    /// Lock it went back to its server and the engine could not connect to
    /// it yet; it is tried again for a minute.
    @Published private(set) var unsettled = false
    /// The node quit before it first answered: the page offers "Try again".
    @Published private(set) var stoppedWhileStarting = false
    /// "Try again" is waiting before it starts the node.
    @Published private(set) var retrying = false
    private var looksWithoutPeers = 0
    private var lastBlocks = 0
    private var lastBlockChange = Date()
    private var lastLook = Date()

    // MARK: The node version's last block (GoMaxSupport)

    private static let lastHeightKey = "goMax.lastHeight"
    private static let lastHeightTimeKey = "goMax.lastHeightTime"
    private static let expiredChoiceKey = "goMax.expiredChoice"

    /// At the stop, with Lock it still reading from the node and no choice
    /// made yet: the home screen opens the Go Max page once.
    @Published private(set) var needsChoice = false

    /// Two days before the stop, with no answer yet: the home screen opens
    /// the Go Max page once, to ask.
    @Published private(set) var needsBreakChoice = false
    private static let breakChoiceKey = "goMax.breakChoice"

    /// The answer to that question for this node version: "server" (allow
    /// a public server until the update) or "wait". nil before.
    var breakChoice: String? { GoMaxSupport.answer(stored: UserDefaults.standard.string(forKey: Self.breakChoiceKey)) }

    func answerBreak(allow: Bool) {
        UserDefaults.standard.set(GoMaxSupport.storing(allow ? "server" : "wait"), forKey: Self.breakChoiceKey)
        needsBreakChoice = false
        objectWillChange.send()
    }

    /// "Stay on my node": when Go Max pauses (on battery), stops with a
    /// problem or falls behind, the wallet waits for the node instead of
    /// reading from the public server (audit NEW-02). Off by default.
    var staysOnNode: Bool {
        get { SecureSetting.bool("goMax.staysOnNode", default: false) }
        set { SecureSetting.setBool("goMax.staysOnNode", newValue); objectWillChange.send() }
    }

    /// The server Lock it fell back to while the node could not be used,
    /// shown on the home screen until it is back on the node.
    @Published private(set) var fellBackTo: String?

    /// The node cannot be used for now: wait for it, or read from the
    /// server from before Go Max, as the owner chose.
    private func leaveNode() async {
        if staysOnNode {
            switchedToNode = false
            steadyLooks = 0
            OwnHelpers.zainoServing = false
            if onNode { engine?.holdForOwnNode() }
            return
        }
        let wasOnNode = onNode
        let server = fallbackServer
        await restoreServer()
        if wasOnNode && !onNode { fellBackTo = server }
    }

    /// Reading from the public server until the node update, as allowed:
    /// just before the stop, or after it.
    var onPublicUntilUpdate: Bool {
        guard enabled, !onNode else { return false }
        if phase == .expired { return expiredChoice == "server" }
        return breakChoice == "server" && GoMaxSupport.switchesAway(blocksLeft: blocksLeft)
    }

    /// What the owner chose at the stop: "server" or "wait". nil before.
    private(set) var expiredChoice: String? {
        get { UserDefaults.standard.string(forKey: Self.expiredChoiceKey) }
        set {
            if let newValue { UserDefaults.standard.set(newValue, forKey: Self.expiredChoiceKey) }
            else { UserDefaults.standard.removeObject(forKey: Self.expiredChoiceKey) }
            objectWillChange.send()
        }
    }

    /// The newest network height anyone reports right now: the node, or the
    /// server Lock it reads from. 0 when nothing answers.
    private var liveHeight: Int {
        let wallet = engine?.networkHeight ?? 0
        guard zakura?.isRunning == true, let info else { return wallet }
        return GoMaxSupport.networkHeight(nodeBlocks: info.blocks, nodeEstimate: info.estimatedHeight,
                                          verificationProgress: info.verificationProgress, walletNetwork: wallet)
    }

    /// The live height is only the node's own blocks while it catches up.
    private var liveLags: Bool {
        guard zakura?.isRunning == true, let info else { return false }
        return GoMaxSupport.nodeLags(nodeBlocks: info.blocks, verificationProgress: info.verificationProgress,
                                     walletNetwork: engine?.networkHeight ?? 0)
    }

    /// Remembered across restarts (a public number, nothing about a wallet),
    /// so the stop is recognised when the node can no longer say it itself.
    private func rememberHeight() {
        let live = liveHeight
        let remembered = UserDefaults.standard.integer(forKey: Self.lastHeightKey)
        let seen = UserDefaults.standard.double(forKey: Self.lastHeightTimeKey)
        // A height remembered from a guess (older builds) is replaced, not kept.
        let trusted = GoMaxSupport.trustedRemembered(height: remembered, seenAt: seen > 0 ? Date(timeIntervalSince1970: seen) : nil, now: Date())
        guard GoMaxSupport.remembers(live: live, liveLags: liveLags, trusted: trusted, now: Date()) else { return }
        UserDefaults.standard.set(live, forKey: Self.lastHeightKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastHeightTimeKey)
    }

    /// Whether this node version still follows the chain, is near its last
    /// block, or past it.
    var support: GoMaxSupport.State {
        let r = reported
        return GoMaxSupport.state(reported: r.height, seenAt: r.seenAt, now: Date())
    }

    /// Blocks left before this node version's stop; nil without a height.
    var blocksLeft: Int? {
        let r = reported
        return GoMaxSupport.blocksLeft(reported: r.height, seenAt: r.seenAt, now: Date())
    }

    /// The newest height and when it was seen (nil: just now), for the stop.
    private var reported: (height: Int, seenAt: Date?) {
        let seen = UserDefaults.standard.double(forKey: Self.lastHeightTimeKey)
        let seenAt = seen > 0 ? Date(timeIntervalSince1970: seen) : nil
        let remembered = GoMaxSupport.trustedRemembered(height: UserDefaults.standard.integer(forKey: Self.lastHeightKey),
                                                        seenAt: seenAt, now: Date())
        return GoMaxSupport.judgedHeight(live: liveHeight, liveLags: liveLags, remembered: remembered,
                                         rememberedAt: seenAt, now: Date())
    }

    /// Whether Lock it reads the chain from the node on this Mac right now.
    var readsFromNode: Bool { onNode }

    /// Older blocks to check that this node does not have, while Lock it
    /// reads from it: the home screen asks for a server.
    var olderBlocksNeedServer: Bool {
        GoMaxSupport.olderBlocksNeedServer(enabled: enabled, onNode: onNode, olderFrom: olderFrom)
    }

    /// The server Lock it would go back to.
    var fallbackServer: String {
        (Self.previousServer ?? Server.defaultHost).split(separator: ":").first.map(String.init) ?? Server.defaultHost
    }

    /// The stop is reached: the programs are stopped and Go Max waits for an
    /// update of Lock it. Lock it's server is left as it is until the owner
    /// chooses (or as chosen before): nothing is switched silently.
    private func expire() async {
        stopPolling()
        await stopPrograms()
        quietMinutes = nil
        problem = nil
        phase = .expired
        // The answer given two days before counts here too.
        if expiredChoice == nil, let early = breakChoice { expiredChoice = early }
        if expiredChoice == "server" { await restoreServer() }
        needsChoice = onNode && expiredChoice == nil
    }

    /// The owner's choice at the stop: read the chain from the server again.
    func useServerWhileExpired() async {
        expiredChoice = "server"
        needsChoice = false
        await restoreServer()
    }

    /// The owner's choice at the stop: stay on the own node and wait.
    func waitWhileExpired() {
        expiredChoice = "wait"
        needsChoice = false
    }

    private init() {
        phase = hasData ? .stopped : .off
        retention = GoMaxConfig.retention(widened: widened)
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { GoMaxNode.shared.stopAtQuit() }
        }
    }

    // MARK: The switch

    /// Once, when the wallet starts: if Go Max was on, start it again.
    func load(engine: WalletEngine) {
        self.engine = engine
        guard !loaded else { return }
        loaded = true
        watchPower()
        if enabled && Self.isAvailable {
            wasEverReady = widened
            Task { await startOrWait() }
        } else if Self.previousServer != nil {
            // Go Max is off, but Lock it was left on the node it had been
            // switched to (a quit while switching off): back to the server.
            Task { await restoreServer() }
        }
    }

    /// Free space where the node's data goes (this Mac's own disk).
    var freeBytes: Int64 {
        let values = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// "Before you start Go Max" and "Check this computer".
    func computerCheck() -> GoMaxComputer {
        var computer = PowerSource.computer(freeBytes: freeBytes)
        computer.limitedConnection = limitedConnection
        return computer
    }

    /// What stands in the way of switching on, or nil.
    func blocker() -> String? {
        guard Self.isAvailable else { return "This build of Lock it has no node inside." }
        #if ZECKY_TESTNET
        return "Go Max runs on mainnet only; this is the testnet build."
        #endif
        // A node that already has its data needs no new room to start again.
        if hasData { return nil }
        let values = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let free: Int64 = values?.volumeAvailableCapacityForImportantUsage ?? 0
        let missing = GoMaxConfig.missingBytes(free: free)
        guard missing > 0 else { return nil }
        let gb = Int((Double(missing) / 1e9).rounded(.up))
        return "Not enough free space: about \(gb) GB more is needed. The node takes 15 GB to start, about 22 GB after a month, and needs room while it works."
    }

    func switchOn() async {
        if let blocker = blocker() { problem = blocker; return }
        enabled = true
        // A node that reached the tip before (its window was widened there)
        // is catching up, not checking history from the start.
        wasEverReady = wasEverReady || widened
        await startOrWait()
    }

    /// Before the first check is done, a start on battery waits for the
    /// charger when the owner wants that. A node that was up to date before
    /// starts anyway: it may only need a few minutes to catch up, and is
    /// paused at the next looks if it turns out to be far behind.
    private func startOrWait() async {
        if onlyWhilePluggedIn, !wasEverReady, PowerSource.read().onBattery {
            problem = nil
            phase = .paused
            return
        }
        await start()
    }

    // MARK: Power

    private var powerTimer: Timer?
    /// Looks in a row on battery while checking or catching up: two (about
    /// a minute), so pulling the plug for a moment does not stop the node.
    private var batteryLooks = 0

    private func watchPower() {
        guard powerTimer == nil else { return }
        loadCounts()
        pathMonitor.pathUpdateHandler = { path in
            let limited = path.isConstrained || path.isExpensive
            Task { @MainActor in GoMaxNode.shared.limitedConnection = limited }
        }
        pathMonitor.start(queue: .main)
        powerTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in await GoMaxNode.shared.powerLook() }
        }
    }

    private func powerLook() async {
        guard enabled, Self.isAvailable else { batteryLooks = 0; return }
        let power = PowerSource.read()
        if phase == .paused {
            if !power.onBattery || !onlyWhilePluggedIn { await start() }
            return
        }
        guard onlyWhilePluggedIn, power.onBattery, phase == .syncing || phase == .catchingUp else {
            batteryLooks = 0
            return
        }
        batteryLooks += 1
        if batteryLooks >= 2 { await pause() }
    }

    /// On battery while checking or catching up: Lock it back on its server
    /// first (as at Off), then both programs stop. The data stays.
    private func pause() async {
        batteryLooks = 0
        stopPolling()
        await leaveNode()
        await stopPrograms()
        problem = nil
        phase = .paused
    }

    /// After "The node stopped while starting": stop what is left, give the
    /// node from before half a minute to finish closing (it keeps its data
    /// locked meanwhile, and this Lock it cannot see it), then start again.
    func tryAgain() async {
        guard !retrying else { return }
        retrying = true
        await stopPrograms()
        try? await Task.sleep(nanoseconds: 30_000_000_000)
        retrying = false
        guard enabled else { return }
        await startOrWait()
    }

    /// Off: both programs stop, the data stays, Lock it goes back to its server.
    func switchOff() async {
        enabled = false
        stoppedWhileStarting = false
        quietMinutes = nil
        needsChoice = false
        expiredChoice = nil
        fellBackTo = nil
        stopPolling()
        // First back to the server, then the programs: stopping the node can
        // take a minute, and a quit in that minute must not leave Lock it
        // pointing at a node that is gone.
        await restoreServer()
        await stopPrograms()
        problem = nil
        phase = hasData ? .stopped : .off
    }

    /// Removes the node and its data. Lock it is a light wallet again.
    func remove() async {
        await switchOff()
        // 15–22 GB: deleted away from the screen's thread.
        if let root = paths?.root { await Task.detached { _ = try? FileManager.default.removeItem(at: root) }.value }
        widened = false
        Self.previousServer = nil
        wasEverReady = false
        // The node and its data are gone: the overview starts again.
        downloaded = GoMaxData.Total()
        uploaded = GoMaxData.Total()
        kept = nil
        UserDefaults.standard.removeObject(forKey: Self.downloadedKey)
        UserDefaults.standard.removeObject(forKey: Self.uploadedKey)
        info = nil
        NU8Check.setNodeHeight(nil)
        retention = GoMaxConfig.retentionSyncing
        phase = .off
    }

    /// For Erase everything: Go Max off and gone, with its settings. With
    /// `keepChain`, the checked blocks stay, so switching Go Max on again
    /// picks up where the node was instead of checking history for hours.
    func eraseAll(keepChain: Bool = false) async {
        if keepChain, let root = paths?.root {
            await switchOff()
            await Task.detached {
                let fm = FileManager.default
                let names = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
                for name in GoMaxSupport.removedOnErase(names, keepChain: true) {
                    try? fm.removeItem(at: root.appendingPathComponent(name))
                }
            }.value
            widened = false
            Self.previousServer = nil
            wasEverReady = false
            downloaded = GoMaxData.Total()
            uploaded = GoMaxData.Total()
            kept = nil
            UserDefaults.standard.removeObject(forKey: Self.downloadedKey)
            UserDefaults.standard.removeObject(forKey: Self.uploadedKey)
            info = nil
            NU8Check.setNodeHeight(nil)
            phase = hasData ? .stopped : .off
        } else {
            await remove()
        }
        UserDefaults.standard.removeObject(forKey: Self.enabledKey)
        UserDefaults.standard.removeObject(forKey: Self.widenedKey)
        UserDefaults.standard.removeObject(forKey: Self.lastHeightKey)
        UserDefaults.standard.removeObject(forKey: Self.lastHeightTimeKey)
    }

    // MARK: Starting and stopping

    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private func start() async {
        guard let p = paths else { fail(Failure("Lock it's folder could not be opened.")); return }
        // Past its last block the node refuses to run: say so, without starting it.
        if support == .ended { await expire(); return }
        expiredChoice = nil
        needsChoice = false
        phase = .starting
        problem = nil
        stoppedWhileStarting = false
        zainoRestarts = 0
        missedAnswers = 0
        do {
            try prepare(p)
            await stopLeftover(pidFile: p.zakuraPid)
            await stopLeftover(pidFile: p.zainoPid)
            // A node from the Lock it before this one may still be closing: it
            // is told to stop when its Lock it goes (see `keeper`), and closing
            // its database can take a minute. This Lock it cannot see or stop
            // it (the sandbox keeps each run of Lock it apart), so it waits.
            var port = await takenPort()
            for _ in 0..<45 where port != nil {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                port = await takenPort()
            }
            if let port {
                throw Failure("A Zcash node is already running on this Mac and uses Go Max's port \(port). If you did not start one yourself, it is left over from an earlier Lock it: restart this Mac, then switch Go Max on again.")
            }
            let r = GoMaxConfig.retention(widened: widened)
            retention = r
            // The counters' port taken by something else: the node starts
            // without them (the data overview pauses for this run).
            metricsOn = !(await LocalRPC.portOpen(GoMaxConfig.metricsPort))
            try GoMaxConfig.zakura(dataDir: p.zakuraData.path, retention: r, metrics: metricsOn)
                .write(to: p.zakuraConfig, atomically: true, encoding: .utf8)
            try GoMaxConfig.zaino(dataDir: p.zainoData.path, cookiePath: p.zakuraData.appendingPathComponent(GoMaxConfig.cookieName).path)
                .write(to: p.zainoConfig, atomically: true, encoding: .utf8)
            startedOnFreePorts = true
            await checkSeal(p.zakuraData)
            try startZakura(p)
            holdAwake(true)
            try await waitForNode()
            try await startOwnZaino(p)
            startPolling()
        } catch {
            fail(error)
        }
    }

    private func prepare(_ p: Paths) throws {
        let fm = FileManager.default
        for dir in [p.root, p.zakuraData, p.zainoData, p.logs] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        var root = p.root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
    }

    private func startZakura(_ p: Paths) throws {
        // A new run of Zakura counts from zero: keep what the last one counted.
        downloaded.restart()
        uploaded.restart()
        saveCounts()
        // Info shows the sync in the log; it holds blocks and peers, never wallet data.
        zakura = try launch("zakurad", ["-c", p.zakuraConfig.path, "start"], log: p.zakuraLog, pidFile: p.zakuraPid,
                            environment: ["ZAKURA_TRACING__FILTER": "info"])
    }

    private func startZaino(_ p: Paths) throws {
        // Warnings only: at info Zaino logs the calls Lock it makes, with
        // addresses. For finding a fault, Lock it can be opened once with
        // detailed logs: open "Zecky Lock it.app" --args -goMax.detailedLogs YES
        // (not remembered; the log stays in Lock it's own folder).
        let level = Self.detailedLogs(ProcessInfo.processInfo.arguments) ? "info" : "warn"
        zaino = try launch("zainod", ["start", "--config", p.zainoConfig.path], log: p.zainoLog, pidFile: p.zainoPid,
                           environment: ["RUST_LOG": level, "ZAINOLOG_COLOR": "false"])
    }

    private func launch(_ name: String, _ arguments: [String], log: URL, pidFile: URL, environment: [String: String]) throws -> Process {
        let url: URL
        switch Self.verifiedHelper(name) {
        case .success(let found): url = found
        case .failure(let refusal): throw Failure(refusal.message)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", Self.keeper, url.path] + arguments
        // The lifeline: Lock it holds the writing end for as long as it
        // lives. However Lock it goes, the end closes and the keeper tells
        // the program to stop.
        let lifeline = Pipe()
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let handle = try Self.logHandle(log)
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = lifeline
        process.qualityOfService = .utility
        try process.run()
        lifelines[process] = lifeline
        try? String(process.processIdentifier).write(to: pidFile, atomically: true, encoding: .utf8)
        return process
    }

    /// The log, appended to; started afresh once it passes 20 MB.
    static func logHandle(_ url: URL) throws -> FileHandle {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: url)
        let attributes = try? fm.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        if size > 20_000_000 { try handle.truncate(atOffset: 0) }
        try handle.seekToEnd()
        return handle
    }

    /// A node left running when Lock it last stopped without closing it
    /// (a crash, a forced quit): asked to stop before a new one starts. The
    /// sandbox only lets Lock it signal its own programs.
    private func stopLeftover(pidFile: URL) async {
        defer { try? FileManager.default.removeItem(at: pidFile) }
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 1, pid != getpid(), kill(pid, 0) == 0 else { return }
        _ = await Self.stopCleanly([pid])
    }

    /// The first of Go Max's two ports that something on this Mac answers on.
    private func takenPort() async -> Int? {
        if await LocalRPC.portOpen(GoMaxConfig.rpcPort) { return GoMaxConfig.rpcPort }
        if await LocalRPC.portOpen(GoMaxConfig.zainoPort) { return GoMaxConfig.zainoPort }
        return nil
    }

    /// Each program runs under a few lines of shell that keep watch for it.
    /// The shell starts the program ($0 with its arguments) and waits. When
    /// Lock it asks it to stop, or when Lock it is gone (force quit, a crash,
    /// a stop from Xcode: the lifeline on its input closes), it tells the
    /// program to stop the way Ctrl-C does, so the node closes its database
    /// and frees its ports. Before this, a node could outlive its Lock it
    /// and keep the ports (seen 12 Nov), and the next Lock it has no way to
    /// stop it: the sandbox lets a run of Lock it signal only what it
    /// started itself.
    static let keeper = """
    exec 3<&0
    "$0" "$@" </dev/null 3<&- &
    c=$!
    ( read -r _ <&3; kill -INT $c 2>/dev/null ) &
    w=$!
    exec 3<&-
    trap 'kill -INT $c 2>/dev/null' INT
    trap 'kill -TERM $c 2>/dev/null' TERM
    while kill -0 $c 2>/dev/null; do wait $c; done
    kill $w 2>/dev/null
    exit 0
    """

    /// Asks processes to stop as Ctrl-C does, so the node closes its
    /// database; after a minute more firmly, then by force. True when all
    /// are gone.
    private static func stopCleanly(_ pids: [pid_t]) async -> Bool {
        func alive() -> [pid_t] { pids.filter { kill($0, 0) == 0 } }
        for (signal, halfSeconds) in [(SIGINT, 120), (SIGTERM, 20), (SIGKILL, 10)] {
            let left = alive()
            if left.isEmpty { return true }
            for pid in left { kill(pid, signal) }
            for _ in 0..<halfSeconds where !alive().isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        return alive().isEmpty
    }

    /// Waits until the node answers, at most 3 minutes (a large state can
    /// take a while to open after an unclean stop).
    private func waitForNode() async throws {
        for _ in 0..<90 {
            if await chainInfo() != nil { return }
            if zakura?.isRunning != true {
                stoppedWhileStarting = true
                throw Failure(GoMaxWords.stoppedWhileStarting)
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        throw Failure("The node did not answer within 3 minutes of starting.")
    }

    /// Asks a program to stop (as Ctrl-C does), so the node closes its
    /// database cleanly; forced after a minute.
    private func stop(_ process: Process?) async {
        guard let process, process.isRunning else { return }
        process.interrupt()
        for _ in 0..<120 where process.isRunning { try? await Task.sleep(nanoseconds: 500_000_000) }
        if process.isRunning {
            process.terminate()
            for _ in 0..<10 where process.isRunning { try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        lifelines[process] = nil
    }

    private func stopPrograms() async {
        OwnHelpers.zainoServing = false
        if onNode { engine?.holdForOwnNode() }
        let nodeWasRunning = zakura?.isRunning == true
        await stop(zaino)
        await stop(zakura)
        // Only a node this Lock it ran and stopped cleanly gets a seal: data
        // changed while Go Max was off must not be sealed as Lock it's own.
        if nodeWasRunning, zakura?.isRunning != true, let p = paths {
            // Stopped cleanly: seal the data as it is now.
            let folder = p.zakuraData
            if let seal = await Task.detached(operation: { Self.dataSeal(folder) }).value {
                try? KeyStore.save(seal, service: Self.sealService)
            }
        }
        zaino = nil
        zakura = nil
        startedOnFreePorts = false
        lifelines.removeAll()
        if let p = paths {
            try? FileManager.default.removeItem(at: p.zainoPid)
            try? FileManager.default.removeItem(at: p.zakuraPid)
        }
        holdAwake(false)
    }

    /// Lock it is quitting: both programs are asked to stop, and the node
    /// gets up to 20 seconds to close its database. If it needs longer it
    /// finishes on its own; the next start waits for it.
    private func stopAtQuit() {
        let nodeRanAtQuit = zakura?.isRunning == true
        stopPolling()
        zaino?.interrupt()
        zakura?.interrupt()
        let until = Date().addingTimeInterval(20)
        while zakura?.isRunning == true && Date() < until { usleep(200_000) }
        // Closed in time: seal the data. Otherwise the next start finds no
        // matching seal and says so.
        if nodeRanAtQuit, zakura?.isRunning != true, let p = paths, let seal = Self.dataSeal(p.zakuraData) {
            try? KeyStore.save(seal, service: Self.sealService)
        }
    }

    // MARK: Data seal (issue #6)

    /// Before each start: is the node's data what Lock it sealed at the last
    /// clean stop?
    private func checkSeal(_ folder: URL) async {
        let stored = (try? KeyStore.read(service: Self.sealService)) ?? nil
        let now = await Task.detached(operation: { Self.dataSeal(folder) }).value
        dataUnchangedSinceLockIt = stored != nil && stored == now
        if !dataUnchangedSinceLockIt {
            AttestLog.write(stored == nil
                ? "The node's data has no seal yet (first start, or after a crash): no chain fingerprints until Lock it has stopped the node cleanly once."
                : "The node's data changed since Lock it last stopped the node: no chain fingerprints until Lock it has stopped the node cleanly again.")
        }
        // Running changes the data; a fresh seal is made at the next clean stop.
        try? KeyStore.delete(service: Self.sealService)
    }

    /// A fingerprint of the node's database: every file's path and size,
    /// and the full contents of the files that say which data files belong
    /// to the database (CURRENT, MANIFEST-*, OPTIONS-*). RocksDB's own text
    /// logs (LOG*) and its lock file are left out. Read only; nothing is
    /// changed. Nil when the folder cannot be read.
    nonisolated static func dataSeal(_ folder: URL) -> Data? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return nil }
        let base = folder.standardizedFileURL.path
        var lines: [String] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            if name.hasPrefix("LOG") || name == "LOCK" { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(base.count))
            var line = "\(path)\t\(values.fileSize ?? -1)"
            if name == "CURRENT" || name.hasPrefix("MANIFEST-") || name.hasPrefix("OPTIONS-") {
                guard let contents = try? Data(contentsOf: url) else { return nil }
                line += "\t" + SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
            }
            lines.append(line)
        }
        guard !lines.isEmpty else { return nil }
        return Data(SHA256.hash(data: Data(lines.sorted().joined(separator: "\n").utf8)))
    }

    /// While the node is checking history or catching up, the Mac does not
    /// fall asleep on its own. Up to date, it sleeps as usual. Closing the
    /// lid still sleeps; the node carries on afterwards.
    private func holdAwake(_ on: Bool) {
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled], reason: "Go Max is checking the Zcash chain")
        } else if !on, let token = awake {
            ProcessInfo.processInfo.endActivity(token)
            awake = nil
        }
    }

    private func fail(_ error: Error) {
        OwnHelpers.zainoServing = false
        stopPolling()
        if support == .ended { Task { await expire() }; return }
        problem = (error as? LocalizedError)?.errorDescription ?? "Something went wrong."
        phase = .problem
        Task { await leaveNode() }
    }

    // MARK: Watching

    private func startPolling() {
        stopPolling()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            Task { @MainActor in await GoMaxNode.shared.tick() }
        }
        Task { await tick() }
    }

    private func stopPolling() {
        timer?.invalidate()
        timer = nil
        // Off, paused or a problem: the measured speed starts over.
        clearPace()
        looksWithoutPeers = 0
        disconnected = false
        peers = nil
        olderFrom = nil
        walletQuiet = false
        reconnectedWhileQuiet = false
    }

    /// The oldest block the wallet still has to check, when the node no
    /// longer has it. Nil when the node can serve the wallet, and when it
    /// cannot be told (the wallet is not open, or the node does not answer).
    private func missingOlderBlock(nodeBlocks: Int) async -> Int? {
        guard let engine, let oldest = await engine.oldestBlockToCheck(), oldest <= nodeBlocks else { return nil }
        return GoMaxReading.missing(oldestNeeded: oldest, nodeBlocks: nodeBlocks,
                                    nodeHasIt: await LocalRPC.hasBlock(oldest, port: GoMaxConfig.rpcPort))
    }

    /// Lock it reads from the node: does the wallet still hear new blocks?
    /// Connects once more when it has gone quiet, and says so on the page.
    private func watchWallet(_ fresh: GoMaxChainInfo?) async {
        guard let engine, let fresh else { return }
        // The engine gave up before the node answered (seen 11 Dec 2026: the
        // first start of Zakura 1.9.3 upgraded the database for minutes, the
        // engine stopped with "rpc timed out" and never heard a network
        // height, so the check below could not see it). The node is ready
        // now: start the engine on it again, at most once a minute while it
        // stays unreachable. Nothing else is switched.
        if engine.serverUnreachable() {
            if GoMaxReading.retryDue(last: lastUnreachableRetry, now: Date()) {
                lastUnreachableRetry = Date()
                try? await engine.switchServer()
            }
            return
        }
        lastUnreachableRetry = nil
        guard GoMaxReading.walletQuiet(nodeBlocks: fresh.blocks, walletNetwork: engine.networkHeight) else {
            walletQuiet = false
            reconnectedWhileQuiet = false
            return
        }
        walletQuiet = true
        if !reconnectedWhileQuiet {
            reconnectedWhileQuiet = true
            try? await engine.switchServer()
        }
    }

    /// How many other Zcash nodes the node is connected to; nil when it does not say.
    private func peerCount() async -> Int? {
        (await LocalRPC.call("getpeerinfo", port: GoMaxConfig.rpcPort) as? [Any])?.count
    }

    private func chainInfo() async -> GoMaxChainInfo? {
        GoMaxChainInfo(rpcResult: await LocalRPC.call("getblockchaininfo", port: GoMaxConfig.rpcPort))
    }

    /// One look at the node: phase, Zaino restarts, widening, switching over.
    private func tick() async {
        guard !busy, phase != .off, phase != .stopped, phase != .updating, phase != .expired, phase != .paused else { return }
        busy = true
        defer { busy = false }
        let nodeRunning = zakura?.isRunning == true
        let fresh = nodeRunning ? await chainInfo() : nil
        if nodeRunning && fresh == nil && phase != .starting {
            missedAnswers += 1
            if missedAnswers < 6 { return }
        } else {
            missedAnswers = 0
        }
        let next = GoMaxPhase.next(after: phase, running: nodeRunning, info: fresh, wasEverReady: wasEverReady)
        if let fresh { info = fresh; NU8Check.setNodeHeight(fresh.nu8Height) }
        updatePace(fresh, next)
        if fresh != nil { await countData() }
        rememberHeight()
        // The network is past this node version's last block (the node has
        // stopped by itself, or is about to): not a problem, the stop.
        if support == .ended { await expire(); return }
        phase = next
        // After a pause in the looks (the Mac slept), the count starts again.
        let now = Date()
        if now.timeIntervalSince(lastLook) > 60 { lastBlockChange = now }
        lastLook = now
        if let fresh, fresh.blocks != lastBlocks { lastBlocks = fresh.blocks; lastBlockChange = now }
        let quiet = Int(now.timeIntervalSince(lastBlockChange) / 60)
        quietMinutes = next == .ready && quiet >= 5 ? quiet : nil
        let count = fresh != nil ? await peerCount() : nil
        peers = count
        if let count {
            looksWithoutPeers = count == 0 ? looksWithoutPeers + 1 : 0
        } else {
            looksWithoutPeers = 0
        }
        disconnected = looksWithoutPeers >= 6
        if next == .problem {
            problem = nodeRunning ? "The node stopped answering." : "The node stopped. Its log is in the node's folder."
            stopPolling()
            await stopPrograms()
            await leaveNode()
            return
        }
        holdAwake(next != .ready)

        // Zaino gives up after a few failed probes when the node restarts or
        // is busy; it is started again as long as the node answers.
        if zaino?.isRunning == true { zainoRestarts = 0 }
        if zaino?.isRunning != true, fresh != nil, let p = paths {
            zainoRestarts += 1
            guard zainoRestarts <= 5 else {
                fail(Failure("The light-wallet server keeps stopping. Its log is in the node's folder."))
                return
            }
            try? await startOwnZaino(p)
            return
        }

        // The wallet reads from 127.0.0.1:8137 only while Lock it's own Zaino
        // holds that port (audit WP4-02). Lost: the engine is cut off from it.
        let own = await ownZainoListening()
        let lost = OwnHelpers.zainoServing && !own
        OwnHelpers.zainoServing = own
        if lost, onNode { engine?.holdForOwnNode() }
        // Lock it started on Go Max: the sync waited for this Zaino.
        if own, onNode, next != .catchingUp { await engine?.resumeOnOwnNode() }

        // Two days before this node version's stop: ask once (the home
        // screen opens the Go Max page). About an hour before it, as
        // allowed, read from the public server until the update; the node
        // is not used again until a new version runs. Never by itself.
        let left = blocksLeft
        if breakChoice == nil, wasEverReady, GoMaxSupport.asks(blocksLeft: left) { needsBreakChoice = true }
        if breakChoice == "server", GoMaxSupport.switchesAway(blocksLeft: left) {
            if onNode { await restoreServer() }
            return
        }

        // Catching up: the node is behind, so the wallet would read an old
        // chain and say "Up to date". Back to the server until the node is
        // steady at the tip; the steady looks below then switch over again.
        if GoMaxSupport.leavesNodeWhileCatchingUp(phase: next, onNode: onNode) {
            await leaveNode()
            return
        }
        // Waiting on the node by choice while it catches up: still waiting.
        if staysOnNode, onNode, next == .catchingUp { return }

        // The node keeps only recent blocks. A wallet with older blocks
        // still to check reads those from its server: back there if Lock it
        // is on the node, and not onto the node until they are checked.
        // The page says so (olderFrom); nothing is switched silently.
        // Not during the first check of history: the node does not have
        // those blocks yet, and Lock it is not on the node then.
        var missing: Int?
        if let fresh, next == .ready || next == .catchingUp {
            missing = await missingOlderBlock(nodeBlocks: fresh.blocks)
            olderFrom = missing
        }
        if GoMaxSupport.leavesNodeForOlderBlocks(missing: missing, onNode: onNode,
                                                  hadServer: Self.previousServer != nil, staysOnNode: staysOnNode) {
            await restoreServer()
            olderFrom = missing
            return
        }

        if next == .ready {
            wasEverReady = true
            if !widened { await widen(); return }
            // The owner chose another server by hand after Go Max had switched
            // to the node (seen 11 Dec 2026: an onion, then Default). Without
            // this, Go Max kept thinking it was on the node and never took
            // over again until it was switched off and on. Now it counts its
            // steady looks again, as after a start; an onion still stays.
            if switchedToNode && !onNode {
                switchedToNode = false
                steadyLooks = 0
                Self.previousServer = nil
            }
            // Only once Zaino accepts connections: it needs a while after a
            // start, and Lock it would say it can't reach the node meanwhile.
            if !switchedToNode {
                steadyLooks = (fresh?.atTip == true && own) ? steadyLooks + 1 : 0
                // An onion server chosen in Network stays: it is chosen for
                // privacy, so the node does not take its place by itself.
                if steadyLooks >= 3, missing == nil, !Server.isOnion { await switchToNode() }
            } else if onNode {
                await watchWallet(fresh)
            }
        }
    }

    /// The expected finish and the spam-years line: sampled at every look
    /// (at most every 15 seconds), also while the Go Max page is closed.
    /// The network's height is the server's as the wallet last heard it,
    /// else the clock's estimate.
    private func updatePace(_ fresh: GoMaxChainInfo?, _ next: GoMaxPhase) {
        guard let fresh, next == .syncing || next == .catchingUp else { clearPace(); return }
        let heard = engine?.networkHeight ?? 0
        let tip = heard > 0 ? heard : Birthday.estimatedTip()
        guard fresh.blocks + GoMaxPace.upToDateBlocks < tip else { clearPace(); return }
        let now = Date()
        if let last = pace.list.last?.at, now.timeIntervalSince(last) < GoMaxPace.every {
            // Too soon for a new sample; the finish stays as it was.
        } else {
            pace.add(now, fresh.blocks)
        }
        finishAt = pace.finish(tip: tip)
        spamLine = GoMaxPace.spamLine(height: fresh.blocks)
    }

    // MARK: Data overview

    /// Zakura's byte counters once a minute, the folder's size every five.
    private func countData() async {
        let now = Date()
        if metricsOn, now.timeIntervalSince(lastCount) >= 60 {
            lastCount = now
            if let raw = await LocalRPC.get("/metrics", port: GoMaxConfig.metricsPort) {
                let text = String(decoding: raw, as: UTF8.self)
                if let bytes = GoMaxData.counter(GoMaxData.inCounter, in: text) { downloaded.read(bytes) }
                if let bytes = GoMaxData.counter(GoMaxData.outCounter, in: text) { uploaded.read(bytes) }
                saveCounts()
            }
        }
        if now.timeIntervalSince(lastKept) >= 300, let p = paths {
            lastKept = now
            let folders = [p.zakuraData, p.zainoData]
            kept = await Task.detached { folders.reduce(0) { $0 + GoMaxNode.folderSize($1) } }.value
        }
    }

    /// Bytes the files in a folder take on disk.
    nonisolated static func folderSize(_ folder: URL) -> Double {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total = 0.0
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Double(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    private func loadCounts() {
        let decoder = JSONDecoder()
        if let data = UserDefaults.standard.data(forKey: Self.downloadedKey),
           let total = try? decoder.decode(GoMaxData.Total.self, from: data) { downloaded = total }
        if let data = UserDefaults.standard.data(forKey: Self.uploadedKey),
           let total = try? decoder.decode(GoMaxData.Total.self, from: data) { uploaded = total }
    }

    private func saveCounts() {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(downloaded) { UserDefaults.standard.set(data, forKey: Self.downloadedKey) }
        if let data = try? encoder.encode(uploaded) { UserDefaults.standard.set(data, forKey: Self.uploadedKey) }
    }

    private func clearPace() {
        pace.clear()
        finishAt = nil
        spamLine = nil
    }

    /// At the tip for the first time: keep about a month of blocks from now
    /// on. The node restarts once to take the setting; Zaino after it.
    private func widen() async {
        guard let p = paths else { return }
        phase = .updating
        // Zaino restarts: the wallet waits for the new one (audit WP4-02).
        OwnHelpers.zainoServing = false
        if onNode { engine?.holdForOwnNode() }
        do {
            await stop(zaino)
            await stop(zakura)
            startedOnFreePorts = false
            try GoMaxConfig.zakura(dataDir: p.zakuraData.path, retention: GoMaxConfig.retentionAtTip, metrics: metricsOn)
                .write(to: p.zakuraConfig, atomically: true, encoding: .utf8)
            startedOnFreePorts = await LocalRPC.portOpen(GoMaxConfig.rpcPort) == false
            try startZakura(p)
            try await waitForNode()
            try await startOwnZaino(p)
            widened = true
            retention = GoMaxConfig.retentionAtTip
            phase = .ready
            // The next look switches Lock it over, once Zaino is listening.
        } catch {
            fail(error)
        }
    }

    // MARK: Lock it's server

    private var onNode: Bool { Server.host == GoMaxConfig.host && Server.port == GoMaxConfig.zainoPort }

    /// Port 8137 is held by the Zaino this Lock it started (its keeper's
    /// child), not by anything else on this Mac.
    ///
    /// When macOS does not let Lock it look, it falls back to the start:
    /// the port was free just before Lock it started this Zaino, and Zaino
    /// stops when it cannot take its port, so a Zaino still running after
    /// 10 seconds with the port open holds it.
    private func ownZainoListening() async -> Bool {
        guard let keeper = zaino, keeper.isRunning else { return false }
        let pid = keeper.processIdentifier
        let check = await Task.detached { PortOwner.check(keeper: pid, port: GoMaxConfig.zainoPort) }.value
        switch check {
        case .answer(let held):
            if portCheckNoted != "process" { portCheckNoted = "process"; AttestLog.write("Go Max: port 8137 checked by process") }
            return held
        case .cannotLook(let why):
            if portCheckNoted != why { portCheckNoted = why; AttestLog.write("Go Max: port 8137 by process not readable (\(why)); using the start check") }
            guard zainoPortWasFree, let started = zainoStartedAt, Date().timeIntervalSince(started) >= 10 else { return false }
            return await LocalRPC.portOpen(GoMaxConfig.zainoPort)
        }
    }
    private var portCheckNoted = ""
    /// The port was free right before this Zaino was started, and when.
    private var zainoPortWasFree = false
    private var zainoStartedAt: Date?

    /// Starts Zaino, noting whether its port was free just before.
    private func startOwnZaino(_ p: Paths) async throws {
        zainoPortWasFree = !(await LocalRPC.portOpen(GoMaxConfig.zainoPort))
        zainoStartedAt = Date()
        try startZaino(p)
    }

    /// Lock it reads the chain from its own node from here on. The server
    /// before is kept, to go back to.
    private func switchToNode() async {
        switchedToNode = true
        fellBackTo = nil
        // Already chosen (Lock it started on it): the engine waited on a
        // closed address until Lock it's own Zaino held the port, and now
        // connects (audit WP4-02).
        guard !onNode else { await engine?.resumeOnOwnNode(); return }
        let host = Server.host, port = Server.port
        Self.previousServer = port == 443 ? host : "\(host):\(port)"
        Server.set(host: GoMaxConfig.host, port: GoMaxConfig.zainoPort)
        SecurityKeys.restartRemovalIfRunning()
        do {
            try await engine?.switchServer()
        } catch {
            // The node's light-wallet server did not pass the engine's check
            // in time. Lock it stays on its server (the engine went on with
            // it) and tries again at a later look.
            Server.set(host: host, port: port)
            Self.previousServer = nil
            switchedToNode = false
            steadyLooks = 0
        }
    }

    /// Back to the server from before Go Max, if Lock it is on the node.
    private func restoreServer() async {
        switchedToNode = false
        steadyLooks = 0
        walletQuiet = false
        reconnectedWhileQuiet = false
        guard onNode else { Self.previousServer = nil; return }
        let parts = (Self.previousServer ?? Server.defaultHost).split(separator: ":")
        let host = parts.first.map(String.init) ?? Server.defaultHost
        let port = parts.count == 2 ? Int(parts[1]) ?? 443 : 443
        Server.set(host: host, port: port)
        Self.previousServer = nil
        SecurityKeys.restartRemovalIfRunning()
        do {
            try await engine?.switchServer()
            unsettled = false
        } catch {
            // The server did not answer in time. Lock it's setting names it
            // already, so the engine is pointed at it again until it takes.
            unsettled = true
            settleEngine(on: host)
        }
        if phase == .problem, let problem { self.problem = problem + " Lock it is back on \(host)." }
    }

    /// Tries for a minute to point the engine at Lock it's server, as long
    /// as that is still the server chosen.
    private func settleEngine(on host: String) {
        Task {
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard self.unsettled, Server.host == host, let engine = self.engine else { return }
                do {
                    try await engine.switchServer()
                    self.unsettled = false
                    return
                } catch { continue }
            }
        }
    }
}

/// Zakura's JSON-RPC on this Mac, over a plain TCP connection to 127.0.0.1.
/// Not the web: nothing here can reach another machine.
/// Whether Lock it's own helpers serve their ports right now. Read by
/// `Server.endpoint`: the wallet never reads from 127.0.0.1:8137 before
/// Lock it's own Zaino holds it (audit WP4-02).
enum OwnHelpers {
    static var zainoServing = false
}

/// Which process holds a listening TCP port on this Mac (audit WP4-02,
/// NEW-08). Lock it starts each helper under a small shell keeper, so the
/// helper is the keeper's child. Nil when macOS does not let Lock it look.
enum PortOwner {
    // From <sys/proc_info.h>.
    private static let listFDs: Int32 = 1          // PROC_PIDLISTFDS
    private static let socketInfo: Int32 = 3       // PROC_PIDFDSOCKETINFO
    private static let socketType: UInt32 = 2      // PROX_FDTYPE_SOCKET
    private static let tcpKind: Int32 = 2          // SOCKINFO_TCP
    private static let listenState: Int32 = 1      // TSI_S_LISTEN

    static func heldByChild(of keeper: pid_t, port: Int) -> Bool? {
        if case .answer(let held) = check(keeper: keeper, port: port) { return held }
        return nil
    }

    enum Check: Equatable { case answer(Bool), cannotLook(String) }

    /// The answer, or why macOS did not give one (for the log).
    static func check(keeper: pid_t, port: Int) -> Check {
        var children = [pid_t](repeating: 0, count: 64)
        let n = proc_listchildpids(keeper, &children, Int32(children.count * MemoryLayout<pid_t>.size))
        guard n >= 0 else { return .cannotLook("child list refused (errno \(errno))") }
        let pids = children.prefix(min(Int(n), children.count)).filter { $0 > 0 }
        guard !pids.isEmpty else { return .cannotLook("no child listed") }
        var looked = false
        for pid in pids {
            guard let held = listens(pid: pid, port: port) else { continue }
            looked = true
            if held { return .answer(true) }
        }
        return looked ? .answer(false) : .cannotLook("\(pids.count) children, none readable (errno \(errno))")
    }

    /// Whether `pid` listens on TCP `port`; nil when it cannot be read.
    static func listens(pid: pid_t, port: Int) -> Bool? {
        let fdSize = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, listFDs, 0, nil, 0)
        guard needed > 0 else { return nil }
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / fdSize + 16)
        let got = proc_pidinfo(pid, listFDs, 0, &fds, Int32(fds.count * fdSize))
        guard got > 0 else { return nil }
        for fd in fds.prefix(Int(got) / fdSize) where fd.proc_fdtype == socketType {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, socketInfo, &info, size) > 0,
                  info.psi.soi_kind == tcpKind else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == listenState else { continue }
            if Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))) == port { return true }
        }
        return false
    }
}

enum LocalRPC {
    /// The node's cookie as an Authorization line, read for every call:
    /// Zakura writes a new one at each start (audit WP4-01). Never logged.
    private static var authorization: String {
        guard let url = GoMaxConfig.cookieFile,
              let cookie = try? String(contentsOf: url, encoding: .utf8),
              let auth = GoMaxConfig.basicAuth(cookie: cookie) else { return "" }
        return "Authorization: \(auth)\r\n"
    }

    /// The `result` of a call, or nil when the node does not answer.
    static func call(_ method: String, params: [Any] = [], port: Int) async -> Any? {
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
        guard let body = try? JSONSerialization.data(withJSONObject: request) else { return nil }
        let head = "POST / HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\(authorization)Content-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        guard let response = await exchange(Data(head.utf8) + body, port: port, timeout: 5),
              let json = self.body(of: response),
              let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        return object["result"]
    }

    /// Whether the node still has this block in full. A pruned node answers
    /// "block not found" for a block it has dropped. Nil when it does not answer.
    static func hasBlock(_ height: Int, port: Int) async -> Bool? {
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "getblock", "params": [String(height), 1]]
        guard let body = try? JSONSerialization.data(withJSONObject: request) else { return nil }
        let head = "POST / HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\(authorization)Content-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        guard let response = await exchange(Data(head.utf8) + body, port: port, timeout: 5) else { return nil }
        return blockFound(in: response)
    }

    /// Reads the answer to `getblock`: true with a result, false with an
    /// error from the node, nil when it is not an answer at all.
    static func blockFound(in response: Data) -> Bool? {
        // The node answers an unknown block with an HTTP error status and a
        // JSON-RPC error in the body, so the body is read whatever the status.
        guard let split = response.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: response[..<split.lowerBound], as: UTF8.self).lowercased()
        let raw = Data(response[split.upperBound...])
        let json = head.contains("transfer-encoding: chunked") ? (dechunk(raw) ?? raw) : raw
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        if let result = object["result"], !(result is NSNull) { return true }
        if let error = object["error"], !(error is NSNull) { return false }
        return nil
    }

    /// A plain GET on this Mac (Zakura's metrics); the body, or nil.
    static func get(_ path: String, port: Int) async -> Data? {
        let head = "GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
        guard let response = await exchange(Data(head.utf8), port: port, timeout: 5) else { return nil }
        return body(of: response)
    }

    /// Whether something on this Mac accepts connections on the port.
    static func portOpen(_ port: Int) async -> Bool {
        await exchange(Data(), port: port, timeout: 1) != nil
    }

    /// The body of an HTTP 200 answer, chunked or not; nil otherwise.
    static func body(of response: Data) -> Data? {
        guard let split = response.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: response[..<split.lowerBound], as: UTF8.self).lowercased()
        guard head.hasPrefix("http/1.1 200") || head.hasPrefix("http/1.0 200") else { return nil }
        let body = Data(response[split.upperBound...])
        return head.contains("transfer-encoding: chunked") ? dechunk(body) : body
    }

    static func dechunk(_ data: Data) -> Data? {
        var out = Data()
        var i = data.startIndex
        let crlf = Data("\r\n".utf8)
        while true {
            guard let line = data[i...].range(of: crlf) else { return nil }
            let text = String(decoding: data[i..<line.lowerBound], as: UTF8.self)
            guard let size = Int(text.split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? "", radix: 16) else { return nil }
            if size == 0 { return out }
            let start = line.upperBound
            guard data.distance(from: start, to: data.endIndex) >= size else { return nil }
            let end = data.index(start, offsetBy: size)
            out.append(data[start..<end])
            i = data.index(end, offsetBy: 2, limitedBy: data.endIndex) ?? data.endIndex
        }
    }

    /// Sends `request` and reads until the other side closes. An empty
    /// request only checks that the port accepts a connection.
    private static func exchange(_ request: Data, port: Int, timeout: TimeInterval) async -> Data? {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host("127.0.0.1"), port: nwPort, using: .tcp)
            let queue = DispatchQueue(label: "app.zecky.lockit.gomax.rpc")
            let box = Box()
            func finish(_ value: Data?) {
                box.once {
                    connection.cancel()
                    continuation.resume(returning: value)
                }
            }
            func receive() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                    if let data { box.append(data) }
                    if isComplete || error != nil { finish(box.received) } else { receive() }
                }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if request.isEmpty { finish(Data()); return }
                    connection.send(content: request, completion: .contentProcessed { error in
                        if error != nil { finish(nil) } else { receive() }
                    })
                // Refused shows as waiting on this Mac's own address.
                case .waiting, .failed, .cancelled: finish(nil)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }

    /// What one exchange has received, and its end, which comes once from
    /// whichever callback is first. The callbacks run on one queue; the lock
    /// is for the timeout.
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private var data = Data()
        func append(_ more: Data) { lock.lock(); data.append(more); lock.unlock() }
        var received: Data? { lock.lock(); defer { lock.unlock() }; return data.isEmpty ? nil : data }
        func once(_ block: () -> Void) {
            lock.lock()
            guard !done else { lock.unlock(); return }
            done = true
            lock.unlock()
            block()
        }
    }
}

/// The Mac's power, from IOKit, read on this Mac only.
enum PowerSource {
    /// `hasBattery`: a MacBook. `onBattery`: running on it right now.
    static func read() -> (hasBattery: Bool, onBattery: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return (false, false) }
        // "Battery Power" is kIOPSBatteryPowerValue; "Type" and
        // "InternalBattery" are kIOPSTypeKey and kIOPSInternalBatteryType.
        let providing: String? = IOPSGetProvidingPowerSourceType(blob).map { $0.takeUnretainedValue() as String }
        let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] ?? []
        let hasBattery = sources.contains { source in
            let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any]
            return description?["Type"] as? String == "InternalBattery"
        }
        return (hasBattery, hasBattery && providing == "Battery Power")
    }

    /// What "Before you start Go Max" shows.
    static func computer(freeBytes: Int64) -> GoMaxComputer {
        let power = read()
        return GoMaxComputer(freeBytes: freeBytes, memoryBytes: ProcessInfo.processInfo.physicalMemory,
                             hasBattery: power.hasBattery, onBattery: power.onBattery)
    }
}

/// Fingerprints of the code inside Lock it that App Attest does not measure:
/// the three helper programs and the two libraries in Frameworks. App
/// Attest's CDHash covers only Lock it's own program (issue #2), and a
/// helper's CDHash changes with whoever signs it, so it cannot be pinned for
/// self-builds or TestFlight, which signs the app again (Andrew Miller's
/// correction on issues #3 and #8).
///
/// This fingerprint does not depend on the signer: for each architecture in
/// the file, SHA-256 of the bytes up to the code signature, with the three
/// fields a signature changes set to zero (the signature's size and the
/// `__LINKEDIT` segment's two sizes). The same in scripts/nested-code-pins.py,
/// which writes the pins below from a built app. Checked 21 Nov 2026: one
/// fingerprint per helper whether the linker, Xcode (Debug) or Apple
/// Distribution signed it.
///
/// Helpers are checked right before every start and refused if they do not
/// match. The two libraries are loaded by macOS before any of Lock it's code
/// runs, so Lock it checks their files when it makes a Genuine node answer
/// and makes none if they do not match. Limits: a check of the file just
/// before it runs, not of the running program; and Lock it's own program is
/// covered by App Attest's CDHash, not by this.
enum NestedCode {
    enum Refusal: Error, Equatable {
        case missing(String), unreadable(String), changed(String)
        var message: String {
            switch self {
            case .missing(let name): return name == "arti" ? "No Arti in this build." : "This build of Lock it has no node inside."
            case .unreadable(let name): return "Lock it could not read \(name) inside the app to check it. Refused."
            case .changed(let name): return "\(name) inside Lock it is not the one this build was made with. Refused."
            }
        }
    }

    /// The helpers, by name, and the libraries, by their path in Contents.
    static let libraries = [("libswiftCompatibilitySpan.dylib", "Frameworks/libswiftCompatibilitySpan.dylib"),
                            ("libzcashlc", "Frameworks/libzcashlc.framework/Versions/A/libzcashlc")]

    static func check(_ name: String, at url: URL) -> Result<Void, Refusal> {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return .failure(.unreadable(name)) }
        return matches(digests(of: data), pins: pins[name]) ? .success(()) : .failure(.changed(name))
    }

    /// Both libraries in Frameworks match their pins.
    static func checkLibraries(in bundle: Bundle = .main) -> Result<Void, Refusal> {
        for (name, path) in libraries {
            let url = bundle.bundleURL.appendingPathComponent("Contents/" + path)
            if case .failure(let refusal) = check(name, at: url) { return .failure(refusal) }
        }
        return .success(())
    }

    /// Every architecture in the file is pinned with the same fingerprint,
    /// and Apple silicon's is there (a Debug build holds only that one).
    static func matches(_ found: [String: String]?, pins: [String: String]?) -> Bool {
        guard let found, let pins, !found.isEmpty else { return false }
        return found.allSatisfy { pins[$0.key] == $0.value } && found.keys.contains { $0.hasPrefix("16777228.") }
    }

    /// "cputype.cpusubtype" → fingerprint (hex), per architecture; nil when
    /// the file is not a signed 64-bit Mach-O program or library.
    static func digests(of data: Data) -> [String: String]? {
        let bytes = [UInt8](data)
        func be32(_ i: Int) -> UInt32 { UInt32(bytes[i]) << 24 | UInt32(bytes[i + 1]) << 16 | UInt32(bytes[i + 2]) << 8 | UInt32(bytes[i + 3]) }
        func be64(_ i: Int) -> UInt64 { UInt64(be32(i)) << 32 | UInt64(be32(i + 4)) }
        guard bytes.count >= 8 else { return nil }
        var ranges: [Range<Int>] = []
        switch be32(0) {
        case 0xCAFE_BABE, 0xCAFE_BABF:
            let wide = be32(0) == 0xCAFE_BABF
            let count = Int(be32(4))
            for i in 0..<count {
                let entry = 8 + i * (wide ? 32 : 20)
                guard entry + (wide ? 32 : 20) <= bytes.count else { return nil }
                let offset = wide ? Int(be64(entry + 8)) : Int(be32(entry + 8))
                let size = wide ? Int(be64(entry + 16)) : Int(be32(entry + 12))
                guard offset >= 0, size > 0, offset + size <= bytes.count else { return nil }
                ranges.append(offset..<offset + size)
            }
        default:
            ranges = [0..<bytes.count]
        }
        var out: [String: String] = [:]
        for range in ranges {
            guard let (key, digest) = sliceDigest(Array(bytes[range])) else { return nil }
            out[key] = digest
        }
        return out
    }

    private static func sliceDigest(_ m: [UInt8]) -> (String, String)? {
        func le32(_ i: Int) -> UInt32 { UInt32(m[i]) | UInt32(m[i + 1]) << 8 | UInt32(m[i + 2]) << 16 | UInt32(m[i + 3]) << 24 }
        guard m.count >= 32, le32(0) == 0xFEED_FACF else { return nil }
        let cputype = le32(4), subtype = le32(8), ncmds = Int(le32(16))
        var b = m, offset = 32, limit: Int?
        for _ in 0..<ncmds {
            guard offset + 8 <= m.count else { return nil }
            let cmd = le32(offset), size = Int(le32(offset + 4))
            guard size >= 8, offset + size <= m.count else { return nil }
            if cmd == 0x1D, size >= 16 {                       // LC_CODE_SIGNATURE
                limit = Int(le32(offset + 8))
                for i in offset + 12..<offset + 16 { b[i] = 0 }   // datasize
            } else if cmd == 0x19, size >= 56,                 // LC_SEGMENT_64
                      m[offset + 8..<offset + 24].prefix(while: { $0 != 0 }).elementsEqual("__LINKEDIT".utf8) {
                for i in offset + 32..<offset + 40 { b[i] = 0 }   // vmsize
                for i in offset + 48..<offset + 56 { b[i] = 0 }   // filesize
            }
            offset += size
        }
        guard let limit, limit > 0, limit <= b.count else { return nil }
        let hash = SHA256.hash(data: b[0..<limit]).map { String(format: "%02x", $0) }.joined()
        return ("\(cputype).\(subtype)", hash)
    }

    // BEGIN PINS (written by scripts/nested-code-pins.py; do not edit by hand)
    static let pins: [String: [String: String]] = [
        "zakurad": ["16777228.0": "74b1d4c65dd7fd278913d9252be4e9c5b017825e8f50a9fc9d1d688af56e7659"],
        "zainod": ["16777228.0": "31d25390e9567996f9f2449abe64b9a9b1721f4429d8a9614df9f6f3613bbb80"],
        "arti": ["16777228.0": "bb8edcfb2f6d1403b85b3218564c4600b519625a8a8f57e1c8daaa4a497f81f2"],
        "libswiftCompatibilitySpan.dylib": ["16777223.3": "9edae69376be4cda1d9fe0bb31becb7d15a82cde0a140b52d6e8e8cf428064bf", "16777228.0": "13b3c1704079d03e04335db54e9eaceacbbb030f7c5959a89c15c3c024e7a23d", "16777228.2147483650": "1cfc629e368b5acd0be1349e7626a325e1a12c40db6b076ae8982da8e4d9d0f5"],
        "libzcashlc": ["16777223.3": "683b4881e7f41c4af553242f806e4a87be67c5988f28e967b4636be4c282c93b", "16777228.0": "3cc34c83f41ab7408b1d920781f6a61ee1f1d2be44df912158c75f87135bcf8f"],
    ]
    // END PINS
}
