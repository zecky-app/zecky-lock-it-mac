import Foundation

/// Optional value of the balance in USD, EUR or BTC. Off unless the owner
/// turns it on. docs/PRICE.md is the spec, shared with Lock it Windows.
///
/// Each round asks two price sources, picked at random, and accepts a price
/// only when they agree within 2% (a third one decides a disagreement). The
/// last accepted price stays on screen and across restarts; it is only a
/// price per currency and its time, nothing about a wallet. While Tor
/// sending is on, every request goes over the engine's Tor, never in the
/// clear; every Lock it asks the same question (all currencies at once).
@MainActor
final class PriceFeed: ObservableObject {
    enum Currency: String, CaseIterable, Identifiable {
        case none, usd, eur, btc
        var id: Self { self }
        var short: String {
            switch self {
            case .none: return "None"
            case .usd: return "USD"
            case .eur: return "EUR"
            case .btc: return "BTC"
            }
        }
        var label: String {
            switch self {
            case .none: return "None"
            case .usd: return "US dollar (USD)"
            case .eur: return "Euro (EUR)"
            case .btc: return "Bitcoin (BTC)"
            }
        }
    }

    /// A price source: where to ask, what it offers, how to read the answer
    /// (price of 1 ZEC per currency code "usd", "eur", "btc").
    struct Source: Sendable {
        let name: String
        let url: URL
        let offers: Set<String>
        let read: @Sendable (Data) -> [String: Double]?
    }

    nonisolated static let sources: [Source] = [
        Source(name: "CoinPaprika", url: URL(string: "https://api.coinpaprika.com/v1/tickers/zec-zcash?quotes=USD,EUR,BTC")!,
               offers: ["usd", "eur", "btc"]) { data in
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let quotes = json["quotes"] as? [String: [String: Any]] else { return nil }
            var out: [String: Double] = [:]
            for (code, key) in [("usd", "USD"), ("eur", "EUR"), ("btc", "BTC")] {
                if let price = quotes[key]?["price"] as? Double { out[code] = price }
            }
            return out
        },
        // Kraken has no ZEC/BTC pair (seen 30 Nov 2026): USD and EUR only.
        Source(name: "Kraken", url: URL(string: "https://api.kraken.com/0/public/Ticker?pair=ZECUSD,ZECEUR")!,
               offers: ["usd", "eur"]) { data in
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: [String: Any]] else { return nil }
            var out: [String: Double] = [:]
            for (code, suffix) in [("usd", "USD"), ("eur", "EUR")] {
                if let pair = result.first(where: { $0.key.hasPrefix("XZEC") && $0.key.hasSuffix(suffix) })?.value,
                   let last = (pair["c"] as? [String])?.first, let price = Double(last) { out[code] = price }
            }
            return out
        },
        Source(name: "Coinbase", url: URL(string: "https://api.coinbase.com/v2/exchange-rates?currency=ZEC")!,
               offers: ["usd", "eur", "btc"]) { data in
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rates = (json["data"] as? [String: Any])?["rates"] as? [String: String] else { return nil }
            var out: [String: Double] = [:]
            for (code, key) in [("usd", "USD"), ("eur", "EUR"), ("btc", "BTC")] {
                if let text = rates[key], let price = Double(text) { out[code] = price }
            }
            return out
        },
        Source(name: "CoinGecko", url: URL(string: "https://api.coingecko.com/api/v3/simple/price?ids=zcash&vs_currencies=usd,eur,btc")!,
               offers: ["usd", "eur", "btc"]) { data in
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Double]],
                  let zcash = json["zcash"] else { return nil }
            return zcash
        },
    ]

    // MARK: The rules (pure, tested)

    nonisolated static let agreement = 0.02

    nonisolated static func agree(_ a: Double, _ b: Double) -> Bool {
        a > 0 && b > 0 && abs(a - b) / ((a + b) / 2) <= agreement
    }

    /// From the answers of a round, in the order they came: the price of
    /// `code` two sources agree on (their average), and which two. The first
    /// agreeing pair wins; nil when no two agree.
    nonisolated static func decide(_ code: String, _ answers: [(source: String, rates: [String: Double])]) -> (price: Double, sources: [String])? {
        let offered = answers.compactMap { a in a.rates[code].map { (a.source, $0) } }
        for i in offered.indices {
            for j in offered.indices where j > i {
                if agree(offered[i].1, offered[j].1) {
                    return ((offered[i].1 + offered[j].1) / 2, [offered[i].0, offered[j].0])
                }
            }
        }
        return nil
    }

    /// Every currency two of the answers agree on, as averages.
    nonisolated static func accepted(_ answers: [(source: String, rates: [String: Double])]) -> [String: Double] {
        var out: [String: Double] = [:]
        for code in ["usd", "eur", "btc"] { if let d = decide(code, answers) { out[code] = d.price } }
        return out
    }

    /// The muted age next to an older price: nil up to an hour, then
    /// "2 h ago", "3 days ago".
    nonisolated static func age(since: Date, now: Date = Date()) -> String? {
        let seconds = now.timeIntervalSince(since)
        guard seconds >= 3600 else { return nil }
        let hours = Int(seconds / 3600)
        return hours < 48 ? "\(hours) h ago" : "\(hours / 24) days ago"
    }

    /// How the price is asked: over Tor, directly, or not at all for now.
    enum Road: Equatable { case tor, direct, wait }
    nonisolated static func road(torSending: Bool, torReady: Bool) -> Road {
        torSending ? (torReady ? .tor : .wait) : .direct
    }

    // MARK: State

    private enum Key {
        static let currency = "value.currency", rates = "value.rates", at = "value.ratesAt", from = "value.ratesFrom"
    }

    @Published var currency: Currency = Currency(rawValue: UserDefaults.standard.string(forKey: Key.currency) ?? "none") ?? .none {
        didSet {
            UserDefaults.standard.set(currency.rawValue, forKey: Key.currency)
            restart()
        }
    }
    /// The last accepted price of 1 ZEC per currency code, kept across restarts.
    @Published private(set) var rates: [String: Double] = UserDefaults.standard.dictionary(forKey: Key.rates) as? [String: Double] ?? [:]
    /// When it was accepted, and from which two sources.
    @Published private(set) var acceptedAt: Date? = UserDefaults.standard.object(forKey: Key.at) as? Date
    @Published private(set) var acceptedFrom: [String] = UserDefaults.standard.stringArray(forKey: Key.from) ?? []

    /// The engine's Tor, set once the wallet engine runs. While Tor sending
    /// is on and this is not there yet, no price is asked (never in the clear).
    static var overTor: ((URLRequest) async throws -> (Data, HTTPURLResponse))?

    /// No cookies, no cache, nothing kept between requests (Tor sending off).
    private let session = URLSession(configuration: .ephemeral)
    private var task: Task<Void, Never>?
    /// Sources that refused recently are left out for an hour, on this Mac only.
    private var skipUntil: [String: Date] = [:]

    init() { restart() }

    /// Erase everything: no currency, no remembered price.
    func reset() {
        for key in [Key.rates, Key.at, Key.from] { UserDefaults.standard.removeObject(forKey: key) }
        rates = [:]; acceptedAt = nil; acceptedFrom = []
        currency = .none
    }

    private func restart() {
        task?.cancel()
        task = nil
        guard currency != .none else { return }
        task = Task { [weak self] in
            var misses = 0
            // A price for the chosen currency that is fresh enough: wait first.
            if let self, let at = self.acceptedAt, self.rates[self.currency.rawValue] != nil, Date().timeIntervalSince(at) < 15 * 60 {
                try? await Task.sleep(nanoseconds: Self.nanos(15 * 60 - Date().timeIntervalSince(at)))
            }
            while !Task.isCancelled {
                let got = await self?.round() ?? false
                misses = got ? 0 : misses + 1
                try? await Task.sleep(nanoseconds: Self.nanos(Self.wait(afterMisses: misses)))
            }
        }
    }

    nonisolated static func nanos(_ seconds: Double) -> UInt64 { UInt64(max(1, seconds) * 1_000_000_000) }

    /// Seconds until the next round: about 15 minutes, spread by a random
    /// 0 to 3 minutes; until a round succeeds, sooner but patiently
    /// (30 s, 1, 2, 4, 8 min, then the usual).
    nonisolated static func wait(afterMisses misses: Int, spread: Double = Double.random(in: 0...180)) -> Double {
        guard misses > 0 else { return 15 * 60 + spread }
        return min(15 * 60 + spread, 30 * pow(2, Double(min(misses - 1, 6))))
    }

    /// One round: two sources at random (each offering the chosen currency),
    /// a third when they do not agree. True when a price was accepted.
    @discardableResult
    private func round() async -> Bool {
        let code = currency.rawValue
        guard currency != .none else { return false }
        let road = Self.road(torSending: TorSending.isOn, torReady: Self.overTor != nil)
        guard road != .wait else { return false }
        let now = Date()
        var queue = Self.sources.filter { $0.offers.contains(code) && (skipUntil[$0.name] ?? .distantPast) < now }.shuffled()
        guard queue.count >= 2 else { return false }
        var answers: [(source: String, rates: [String: Double])] = []
        // The first two together, then one more at a time until two agree.
        let first = Array(queue.prefix(2)); queue.removeFirst(2)
        async let a = ask(first[0], road)
        async let b = ask(first[1], road)
        for (source, got) in [(first[0], await a), (first[1], await b)] {
            if let got { answers.append((source.name, got)) } else { skipUntil[source.name] = now.addingTimeInterval(3600) }
        }
        while Self.decide(code, answers) == nil, !queue.isEmpty {
            let next = queue.removeFirst()
            if let got = await ask(next, road) { answers.append((next.name, got)) } else { skipUntil[next.name] = now.addingTimeInterval(3600) }
        }
        guard let decided = Self.decide(code, answers) else { return false }
        var merged = rates
        for (key, value) in Self.accepted(answers) { merged[key] = value }
        merged[code] = decided.price
        rates = merged
        acceptedAt = Date()
        acceptedFrom = decided.sources
        UserDefaults.standard.set(merged, forKey: Key.rates)
        UserDefaults.standard.set(acceptedAt, forKey: Key.at)
        UserDefaults.standard.set(acceptedFrom, forKey: Key.from)
        return true
    }

    /// One source's answer, read; nil on any failure (refused, blocked, unreadable).
    private func ask(_ source: Source, _ road: Road) async -> [String: Double]? {
        var request = URLRequest(url: source.url)
        request.timeoutInterval = 30
        let answer: (Data, URLResponse)?
        switch road {
        case .wait: return nil
        case .tor:
            guard let overTor = Self.overTor else { return nil }
            if let (data, response) = try? await overTor(request) { answer = (data, response) } else { answer = nil }
        case .direct:
            answer = try? await session.data(for: request)
        }
        guard let (data, response) = answer, (response as? HTTPURLResponse)?.statusCode == 200,
              let read = source.read(data), !read.isEmpty else { return nil }
        return read
    }

    // MARK: Shown

    /// "≈ $34.12", "≈ €31.50", "≈ 0.00031200 BTC", or nil when off or unknown.
    func value(of zatoshi: Int64) -> String? {
        guard currency != .none, let rate = rates[currency.rawValue] else { return nil }
        let amount = Double(zatoshi) / 100_000_000 * rate
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        switch currency {
        case .btc:
            f.minimumFractionDigits = 8; f.maximumFractionDigits = 8
            return "≈ " + (f.string(from: NSNumber(value: amount)) ?? "") + " BTC"
        case .usd, .eur:
            f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
            let symbol = currency == .usd ? "$" : "€"
            if amount > 0 && amount < 0.01 { return "≈ <\(symbol)0.01" }
            return "≈ " + symbol + (f.string(from: NSNumber(value: amount)) ?? "")
        case .none:
            return nil
        }
    }

    /// The muted age next to the value, once it is older than an hour.
    var ageNote: String? { acceptedAt.flatMap { Self.age(since: $0) } }

    /// For Settings › Display: where the last price came from, and when.
    var sourceNote: String? {
        guard let at = acceptedAt, acceptedFrom.count == 2 else { return nil }
        let time = at.formatted(date: Calendar.current.isDateInToday(at) ? .omitted : .abbreviated, time: .shortened)
        let road = TorSending.isOn ? "over Tor" : "directly"
        return "Last price from \(acceptedFrom[0]) and \(acceptedFrom[1]), \(road), \(time)."
    }
}
