import Foundation
import ZcashLightClientKit

/// The Zcash network upgrades this build knows. NU7 at block 3,543,405
/// (5 November 2026): a block every 25 seconds instead of 75. NU8 at block
/// 3,685,000 (17 December 2026): transactions built for NU8, by the Zecky
/// engine v4.0.0-zecky.7 (`8648c49`), pinned by scripts/check-engine.sh.
enum NetworkUpgrade {
    static let blossomHeight = 653_600
    static let nu7Height = 3_543_405
    /// NU8 on Mainnet (zcash_protocol 0.12, active since 17 Dec 2026).
    static let nu8Height = 3_685_000

    /// Whether this build's engine builds NU7 transactions. True since the
    /// Zecky engine v4.0.0-zecky.2 (now v4.0.0-zecky.7), checked at every build
    /// (scripts/check-engine.sh) and in WalletSelfTest. Kept as a switch for
    /// the next network upgrade: an engine that does not know it pauses here.
    static let engineKnowsNU7 = true

    /// The old engine's transactions stay valid for 40 blocks. Pausing that
    /// many blocks early means none is still waiting when the upgrade comes.
    static let pauseBefore = 40

    /// True when nothing may be sent: from 40 blocks before NU7 while the
    /// engine does not know it. An unknown height (0) also counts as paused:
    /// Lock it cannot tell which side of the upgrade it is on.
    static func releasesPaused(networkHeight: Int) -> Bool {
        guard !engineKnowsNU7 else { return false }
        return networkHeight <= 0 || networkHeight + 1 >= nu7Height - pauseBefore
    }

    static let pausedText = "Sending is paused for the Zcash network upgrade until Lock it is updated. Your Zcash is safe, and you can still receive."

    struct Paused: Error, CustomStringConvertible { var description: String { NetworkUpgrade.pausedText } }

    /// The one text for NU8, shown when sending waits: once the network runs
    /// NU8 (safety net), and with NU8 phase 1 from 40 blocks before it. The
    /// block is named when Lock it knows it (Go Max, or the agreed height);
    /// otherwise the same sentence without it. Only the text changes.
    static func nu8Text(_ height: Int?) -> String {
        let at = height.map { " at block \($0.formatted(.number.locale(Locale(identifier: "en_US"))))" } ?? ""
        return "The Zcash network upgrades to NU8\(at). Sending waits for a Zecky update. Your Zcash is safe and receiving keeps working. Nothing was sent."
    }

    /// NU8 safety net (Dec 2026): the server already runs NU8, which this
    /// engine cannot build for. Syncing and receiving go on; sending waits.
    struct NU8Ahead: Error, CustomStringConvertible {
        var height: Int? = nil
        var description: String { NetworkUpgrade.nu8Text(height) }
    }

    /// NU8 phase 1 (behind `NU8Check.enabled`, off): NU8's height is known
    /// and agreed, and the payment could still be waiting when it comes.
    struct NU8Soon: Error, CustomStringConvertible {
        let height: Int
        var description: String { NetworkUpgrade.nu8Text(height) }
    }

    /// Throws when nothing may be sent: before an upgrade the engine does not
    /// know (NU7 switch), once the network runs NU8 (safety net), or, with
    /// NU8 phase 1 on, from 40 blocks before an agreed NU8 height.
    static func checkReleases(networkHeight: Int,
                              upgradeAhead: Bool = ZeckyNextUpgrade.shared.seen != nil,
                              nu8Height: Int? = NU8Check.agreedHeight,
                              knownNU8: Int? = NU8Check.nodeHeight) throws {
        if releasesPaused(networkHeight: networkHeight) { throw Paused() }
        if upgradeAhead { throw NU8Ahead(height: nu8Height ?? knownNU8) }
        if let nu8Height, networkHeight + 1 >= nu8Height - pauseBefore { throw NU8Soon(height: nu8Height) }
    }
}

/// NU8 phase 1 (Zcash Labs' wallet guidance, Dec 2026), prepared before
/// zcash_protocol 0.12: learn NU8's height at runtime, so a wallet that is
/// not updated in time pauses instead of sending what the network refuses.
/// Behind a switch that stays off until the engine can build for NU8.
///
/// - Allowlisted: only an upgrade named "NU8" counts; anything else is ignored.
/// - Forward only: its height must come after NU7.
/// - Stateless: computed again each time, nothing stored, no database change.
/// - Quorum: the owner's node decides alone; without one, at least two of
///   three independent public servers (each over its own Tor circuit) must
///   name the same height. One server alone is ignored; servers that name
///   different heights change nothing and say so plainly.
enum NU8Check {
    static let upgradeName = "NU8"
    static let branchID: Int32 = 0x42E1_3092

    /// Off in every release build. In a debug build only:
    ///   open "Zecky Lock it.app" --args -nu8.phase1 YES
    static var enabled: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "nu8.phase1")
        #else
        return false
        #endif
    }

    /// What one source said: the next upgrade's name and height ("" and 0:
    /// none). nil for a source that did not answer.
    struct Vote: Equatable {
        var name: String
        var height: Int
    }

    enum Outcome: Equatable {
        case none
        case agreed(Int)
        case disagree
    }

    static let disagreeText = "Zcash servers disagree about the next network upgrade, so Lock it changes nothing. Sending works as before."

    /// The NU8 height a vote names, if it is a valid one.
    static func nu8Height(_ vote: Vote?) -> Int? {
        guard let vote, vote.name.uppercased() == upgradeName, vote.height > NetworkUpgrade.nu7Height else { return nil }
        return vote.height
    }

    /// `own`: the owner's node (Go Max or Rock it), nil when there is none or
    /// it did not answer. `servers`: the independent public servers.
    static func decide(own: Vote?, servers: [Vote?]) -> Outcome {
        if let own { return nu8Height(own).map(Outcome.agreed) ?? .none }
        let heights = servers.compactMap(nu8Height)
        var counts: [Int: Int] = [:]
        for h in heights { counts[h, default: 0] += 1 }
        if let hit = counts.first(where: { $0.value >= 2 }) { return .agreed(hit.key) }
        return heights.count >= 2 ? .disagree : .none
    }

    /// The last agreed height, in memory only; always nil while switched off.
    static var agreedHeight: Int? {
        guard enabled else { return nil }
        lock.lock(); defer { lock.unlock() }
        return latest
    }
    /// NU8's height as the owner's node (Go Max) lists it, before or after
    /// activation; nil without one. Only for the text: it never pauses or
    /// allows sending by itself, switch on or off. In memory only.
    static var nodeHeight: Int? {
        lock.lock(); defer { lock.unlock() }
        return node
    }
    static func setNodeHeight(_ height: Int?) {
        lock.lock(); defer { lock.unlock() }
        node = height.flatMap { $0 > NetworkUpgrade.nu7Height ? $0 : nil }
    }
    nonisolated(unsafe) private static var node: Int?

    static func remember(_ outcome: Outcome) {
        lock.lock(); defer { lock.unlock() }
        if case .agreed(let h) = outcome { latest = h } else { latest = nil }
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var latest: Int?
}

/// Target time per block: 150 s before Blossom, 75 s from Blossom, 25 s from
/// NU7. Use this instead of multiplying blocks by 75 seconds.
enum BlockTime {
    static func spacing(at height: Int) -> Int {
        height < NetworkUpgrade.blossomHeight ? 150 : (height < NetworkUpgrade.nu7Height ? 75 : 25)
    }

    /// Target seconds of the blocks after `from`, up to and including `to`.
    static func seconds(from: Int, to: Int) -> Int {
        guard to > from else { return 0 }
        var total = 0
        var h = from + 1
        for edge in [NetworkUpgrade.blossomHeight, NetworkUpgrade.nu7Height, Int.max] where h <= to {
            let end = min(to, edge - 1)
            if end >= h { total += (end - h + 1) * spacing(at: h); h = end + 1 }
        }
        return total
    }

    /// How many blocks back from `tip` cover `seconds`, counting from
    /// Blossom on (75 s, and 25 s from NU7). Rounded up: never too few.
    static func blocksBack(seconds: Double, from tip: Int) -> Int {
        guard seconds > 0 else { return 0 }
        if tip >= NetworkUpgrade.nu7Height {
            let afterNU7 = Double(tip - NetworkUpgrade.nu7Height + 1) * 25
            if seconds <= afterNU7 { return Int((seconds / 25).rounded(.up)) }
            return (tip - NetworkUpgrade.nu7Height + 1) + Int(((seconds - afterNU7) / 75).rounded(.up))
        }
        return Int((seconds / 75).rounded(.up))
    }
}
