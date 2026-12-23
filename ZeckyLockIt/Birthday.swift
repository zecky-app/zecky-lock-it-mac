import Foundation

/// Where to start scanning the chain. Same numbers as the iPhone app.
enum Birthday {
    /// Sapling activation: the earliest block a Zecky wallet can have funds in.
    static let earliest = 419_200

    // A block every 75 s since Blossom (block 653,600, 11 Dec 2019), 150 s
    // before, and 25 s since NU7 (block 3,543,405, 5 Nov 2026).
    private static let blossomHeight = NetworkUpgrade.blossomHeight
    private static let blossomTime = DateComponents(
        calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
        year: 2019, month: 12, day: 11, hour: 18).date!
    // Real block times drift and starting too late would miss funds, so aim
    // a few percent (plus about two days) early.
    private static let margin = 1.03
    private static let extraBlocks = 2_000

    // NU7's expected day; the exact moment depends on the blocks.
    private static let nu7Time = DateComponents(
        calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
        year: 2026, month: 11, day: 5, hour: 12).date!

    /// A rough chain height for "now", for when the network can't be asked.
    static func estimatedTip(now: Date = Date()) -> Int {
        if now >= nu7Time { return NetworkUpgrade.nu7Height + Int(now.timeIntervalSince(nu7Time) / 25) }
        return min(NetworkUpgrade.nu7Height - 1, blossomHeight + Int(now.timeIntervalSince(blossomTime) / 75))
    }

    /// A birthday block as typed: spaces, commas, dots and apostrophes count
    /// as thousands marks. Nil unless it is a whole number from `earliest`
    /// up to `tip`: a start above the chain would miss every payment.
    static func typed(_ text: String, tip: Int) -> Int? {
        let digits = text.filter { !" ,.'’".contains($0) }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let height = Int(digits), height >= earliest, height <= tip else { return nil }
        return height
    }

    /// The block to start from for a wallet created in `year`/`month` (1–12).
    static func estimate(year: Int, month: Int, tip: Int, now: Date = Date()) -> Int {
        let target = DateComponents(
            calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
            year: year, month: month, day: 1).date!
        var height: Int
        if target >= blossomTime {
            let secondsBack = max(0, now.timeIntervalSince(target))
            height = tip - BlockTime.blocksBack(seconds: secondsBack * margin, from: tip)
        } else {
            let secondsBefore = blossomTime.timeIntervalSince(target)
            height = blossomHeight - Int((secondsBefore / 150 * margin).rounded(.up))
        }
        height -= extraBlocks
        return min(tip, max(earliest, height))
    }
}
