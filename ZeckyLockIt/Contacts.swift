import SwiftUI
import ZcashLightClientKit

/// Saved, trusted addresses: release by picking a name instead of pasting
/// a long address, which also helps against malware that swaps a copied
/// address. Kept in the Keychain, this Mac only, never synced.
///
/// Optional rule: only release to saved addresses. While it is on, adding
/// an address and turning the rule off both need the owner (code / Touch
/// ID), so nobody can quietly add their own address first.
enum Contacts {
    struct Contact: Codable, Identifiable, Equatable {
        var id = UUID()
        var name: String
        var address: String
        var added = Date()
    }

    private struct Book: Codable {
        var contacts: [Contact] = []
        var onlySaved = false
    }

    private static let service = "app.zecky.lockit.mac.contacts"
    static let maxName = 32

    private static var book: Book {
        get {
            guard let data = (try? KeyStore.read(service: service)) ?? nil,
                  let book = try? JSONDecoder().decode(Book.self, from: data) else { return Book() }
            return book
        }
        set { try? KeyStore.save(try JSONEncoder().encode(newValue), service: service) }
    }

    static var all: [Contact] {
        book.contacts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static var onlySaved: Bool { book.onlySaved }

    static func name(for address: String) -> String? {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return book.contacts.first { $0.address == a }?.name
    }

    static func isValid(_ address: String) -> Bool {
        (try? Recipient(address.trimmingCharacters(in: .whitespacesAndNewlines), network: .mainnet)) != nil
    }

    enum Problem: Error, CustomStringConvertible {
        case noName, badAddress, known(String)
        var description: String {
            switch self {
            case .noName: return "Give the address a name."
            case .badAddress: return "That is not a valid Zcash address."
            case .known(let name): return "This address is already saved as \(name)."
            }
        }
    }

    static func check(name: String, address: String) throws -> (String, String) {
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxName))
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw Problem.noName }
        guard isValid(a) else { throw Problem.badAddress }
        if let known = Contacts.name(for: a) { throw Problem.known(known) }
        return (n, a)
    }

    static func add(name: String, address: String) throws {
        let (n, a) = try check(name: name, address: address)
        var b = book
        b.contacts.append(Contact(name: n, address: a))
        book = b
        LockLog.add(.addressBook, "Saved \(n)")
    }

    static func rename(_ id: UUID, to name: String) {
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxName))
        guard !n.isEmpty else { return }
        var b = book
        guard let i = b.contacts.firstIndex(where: { $0.id == id }) else { return }
        let old = b.contacts[i].name
        b.contacts[i].name = n
        book = b
        if old != n { LockLog.add(.addressBook, "Renamed \(old) to \(n)") }
    }

    static func remove(_ id: UUID) {
        var b = book
        guard let i = b.contacts.firstIndex(where: { $0.id == id }) else { return }
        let name = b.contacts[i].name
        b.contacts.remove(at: i)
        book = b
        LockLog.add(.addressBook, "Removed \(name)")
    }

    static func setOnlySaved(_ on: Bool) {
        var b = book
        b.onlySaved = on
        book = b
        LockLog.add(.addressBook, on ? "Only send to saved addresses: on" : "Only send to saved addresses: off")
    }

    static func erase() { try? KeyStore.delete(service: service) }

    /// Long addresses in groups of four, so a swapped character stands out.
    static func grouped(_ address: String) -> String {
        var out = ""
        for (i, ch) in address.enumerated() {
            if i > 0 && i % 4 == 0 { out += " " }
            out.append(ch)
        }
        return out
    }

    static func short(_ a: String) -> String {
        a.count > 28 ? String(a.prefix(10)) + "…" + String(a.suffix(10)) : a
    }
}

/// Settings › Address book: the list, adding, renaming, removing, and the
/// rule. `guarded` runs an action only after the owner confirmed it (code
/// and Touch ID), used while the rule is on.
struct ContactsCard: View {
    let guarded: (_ reason: String, _ action: @escaping () -> Void) -> Void
    let changed: () -> Void

    @State private var contacts = Contacts.all
    @State private var onlySaved = Contacts.onlySaved
    @State private var adding = false
    @State private var name = ""
    @State private var address = ""
    @State private var note: String?
    @State private var editing: UUID?
    @State private var editName = ""
    @State private var removing: Contacts.Contact?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Saved addresses you trust. Pick a name when sending instead of pasting an address, so a swapped address stands out.")
                .font(Theme.text(12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            if !contacts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(contacts.enumerated()), id: \.element.id) { index, contact in
                        if index > 0 { Rectangle().fill(Theme.line).frame(height: 1) }
                        row(contact)
                    }
                }
                .background(Theme.ink, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            }

            if adding { form } else {
                HStack {
                    Toggle(isOn: Binding(get: { onlySaved }, set: { toggleRule($0) })) {
                        Text("Only send to saved addresses").font(Theme.text(13))
                    }
                    .toggleStyle(.checkbox)
                    .disabled(contacts.isEmpty && !onlySaved)
                    Spacer()
                    SecondaryButton(title: "Add address") { note = nil; adding = true }.frame(width: 150)
                }
            }
            if let note { Text(note).font(Theme.text(12)).foregroundStyle(Theme.red) }
        }
        .alert("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Cancel", role: .cancel) { removing = nil }
            Button("Remove", role: .destructive) {
                if let r = removing { Contacts.remove(r.id); reload() }
                removing = nil
            }
        } message: {
            Text("The address is removed from this Mac's address book.")
        }
    }

    private func row(_ contact: Contacts.Contact) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Theme.gold.opacity(0.14))
                Text(String(contact.name.prefix(1)).uppercased())
                    .font(Theme.serif(15, weight: .medium)).foregroundStyle(Theme.gold)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                if editing == contact.id {
                    TextField("Name", text: $editName)
                        .textFieldStyle(.plain).font(Theme.text(13, weight: .medium))
                        .onSubmit { Contacts.rename(contact.id, to: editName); editing = nil; reload() }
                } else {
                    Text(contact.name).font(Theme.text(13, weight: .medium))
                }
                Text(Contacts.short(contact.address))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                    .help(Contacts.grouped(contact.address))
            }
            Spacer()
            Button { editName = contact.name; editing = contact.id } label: {
                Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain).help("Rename")
            Button { removing = contact } label: {
                Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain).help("Remove")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 8) {
            field("Name, for example My exchange", $name)
            field("Zcash address", $address, mono: true)
            HStack {
                Text(onlySaved ? "Needs your Zecky code and Touch ID while the rule is on." : " ")
                    .font(Theme.text(11)).foregroundStyle(Theme.muted)
                Spacer()
                QuietButton(title: "Cancel") { adding = false; name = ""; address = ""; note = nil }.frame(width: 110)
                PrimaryButton(title: "Save") { save() }.frame(width: 110)
            }
        }
    }

    private func field(_ prompt: String, _ text: Binding<String>, mono: Bool = false) -> some View {
        TextField("", text: text, prompt: Text(prompt).foregroundColor(Theme.muted))
            .textFieldStyle(.plain)
            .font(mono ? .system(size: 12, design: .monospaced) : Theme.text(13))
            .autocorrectionDisabled()
            .padding(10)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
    }

    private func save() {
        note = nil
        do { _ = try Contacts.check(name: name, address: address) } catch { note = String(describing: error); return }
        let n = name, a = address
        let commit = {
            do { try Contacts.add(name: n, address: a); adding = false; name = ""; address = ""; reload() }
            catch { note = String(describing: error) }
        }
        if LockRules.addAddress(ruleOn: onlySaved) == .owner { guarded("save a new address", commit) } else { commit() }
    }

    private func toggleRule(_ on: Bool) {
        if LockRules.addressRule(on: on) == .nothing {
            Contacts.setOnlySaved(on); reload()
        } else {
            guarded("turn off the saved-addresses rule") { Contacts.setOnlySaved(false); reload() }
        }
    }

    private func reload() {
        contacts = Contacts.all
        onlySaved = Contacts.onlySaved
        changed()
    }
}

/// A ZIP-321 payment request ("zcash:<address>?amount=0.5&memo=…"), as made
/// by Lock more's Request an amount and by other Zcash wallets. `parse`
/// reads a request for one recipient; a request for several goes through
/// `BatchRequest` (build 18), which reads every payment or none, so a
/// request is never quietly paid only in part (self-audit F4).
struct PaymentRequest: Equatable {
    var address: String
    var amount: String?
    var memo: String?
    var label: String?
    /// The note's bytes exactly as requested (ZIP 321: sent unchanged).
    var memoBytes: Data? = nil

    static func == (a: PaymentRequest, b: PaymentRequest) -> Bool {
        a.address == b.address && a.amount == b.amount && a.memo == b.memo && a.label == b.label
    }

    enum Problem: Error, Equatable, CustomStringConvertible {
        case notARequest, severalRecipients, noAddress, badAmount, badMemo, unsupported, repeated
        case badIndex, tooMany(Int), missingAmount(Int), noAddressIn(Int)
        var description: String {
            switch self {
            case .notARequest: return "That is not a Zcash payment request."
            case .severalRecipients: return "This request pays several recipients. Lock it sends to one at a time: ask for a request per recipient. Nothing was filled in."
            case .noAddress: return "This payment request has no address."
            case .badAmount: return "The amount in this payment request is not valid."
            case .badMemo: return "The note in this payment request could not be read."
            case .unsupported: return "This payment request asks for something Lock it does not support, so nothing was filled in. Ask the sender for a plain request."
            case .repeated: return "This payment request names the same field twice, so it cannot be read safely. Nothing was filled in."
            case .badIndex: return "This payment request numbers its payments in a way Lock it cannot read safely. Nothing was filled in."
            case .tooMany(let n): return "This request pays \(n) recipients; Lock it pays at most \(BatchRequest.maxPayments) in one go. Nothing was filled in."
            case .missingAmount(let n): return "Payment \(n) in this request has no amount. In a request for several recipients every payment needs one. Nothing was filled in."
            case .noAddressIn(let n): return "Payment \(n) in this request has no address. Nothing was filled in."
            }
        }
    }

    static func isRequest(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("zcash:")
    }

    /// A request for exactly one recipient.
    static func parse(_ text: String) throws -> PaymentRequest {
        let all = try parseAll(text)
        guard all.count == 1 else { throw Problem.severalRecipients }
        return all[0]
    }

    /// Every payment in a request, in the order of their numbers (the one
    /// without a number first). Every field of every payment is checked
    /// before anything is returned: one bad field refuses the whole request.
    static func parseAll(_ text: String) throws -> [PaymentRequest] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRequest(t) else { throw Problem.notARequest }
        let rest = String(t.dropFirst("zcash:".count))
        let parts = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        // Index 0 is the payment without a number ("address", "amount").
        var payments: [Int: PaymentRequest] = [:]
        func payment(_ i: Int) -> PaymentRequest { payments[i] ?? PaymentRequest(address: "") }
        let pathAddress = String(parts.first ?? "")
        if !pathAddress.isEmpty { payments[0] = PaymentRequest(address: pathAddress) }
        if parts.count == 2 {
            var seen = Set<String>()
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let rawKey = String(kv[0]).lowercased()
                // ZIP 321: a required ("req-") parameter Lock it does not know
                // means the request must not be paid; a field twice is refused
                // rather than guessed (iPhone audit C-20).
                if rawKey.hasPrefix("req-") { throw Problem.unsupported }
                guard seen.insert(rawKey).inserted else { throw Problem.repeated }
                let value = kv.count > 1 ? String(kv[1]) : ""
                let (name, index) = try split(rawKey)
                var p = payment(index)
                switch name {
                case "address":
                    // The address in "zcash:<address>?" counts as "address".
                    guard p.address.isEmpty else { throw Problem.repeated }
                    p.address = value
                case "amount":
                    guard value.range(of: #"^\d+(\.\d{1,8})?$"#, options: .regularExpression) != nil,
                          let v = Decimal(string: value, locale: Locale(identifier: "en_US")), v > 0, v <= 21_000_000
                    else { throw Problem.badAmount }
                    p.amount = value
                case "memo":
                    guard let data = memoData(value) else { throw Problem.badMemo }
                    p.memoBytes = data
                    p.memo = memoText(data)
                case "label":
                    p.label = value.removingPercentEncoding ?? value
                case "message":
                    if p.label == nil { p.label = value.removingPercentEncoding ?? value }
                default:
                    break // Other parameters may be ignored (ZIP 321).
                }
                payments[index] = p
            }
        }
        let ordered = payments.keys.sorted().map { payments[$0]! }
        guard !ordered.isEmpty else { throw Problem.noAddress }
        if ordered.count == 1 {
            guard !ordered[0].address.isEmpty else { throw Problem.noAddress }
            var only = ordered[0]
            if only.memo?.isEmpty == true { only.memo = nil }
            return [only]
        }
        guard ordered.count <= BatchRequest.maxPayments else { throw Problem.tooMany(ordered.count) }
        for (n, p) in ordered.enumerated() {
            guard !p.address.isEmpty else { throw Problem.noAddressIn(n + 1) }
            guard p.amount != nil else { throw Problem.missingAmount(n + 1) }
        }
        return ordered.map { var p = $0; if p.memo?.isEmpty == true { p.memo = nil }; return p }
    }

    /// "amount.12" → ("amount", 12); "amount" → ("amount", 0). ZIP 321: an
    /// index is 1 to 9999 without leading zeros.
    private static func split(_ key: String) throws -> (String, Int) {
        guard let dot = key.firstIndex(of: ".") else { return (key, 0) }
        let name = String(key[..<dot])
        let digits = String(key[key.index(after: dot)...])
        guard digits.range(of: #"^[1-9]\d{0,3}$"#, options: .regularExpression) != nil, let i = Int(digits)
        else { throw Problem.badIndex }
        return (name, i)
    }

    /// base64url, with or without padding; at most 512 bytes.
    static func memoData(_ value: String) -> Data? {
        var b64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64.append("=") }
        guard let data = Data(base64Encoded: b64), data.count <= 512 else { return nil }
        return data
    }

    /// The note as text; bytes that are not text are said so, never shown raw.
    static func memoText(_ data: Data) -> String {
        guard let s = String(data: data, encoding: .utf8) else { return "(a note that is not text)" }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
    }

    /// base64url without padding, as ZIP 321 writes a memo.
    static func memoValue(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// A request that pays several recipients in one transaction (ZIP 321,
/// build 18): all of them, or none. Lock it rebuilds the request from what
/// it read and checked, so what the receipt shows is exactly what the
/// engine is asked to pay.
struct BatchRequest: Equatable {
    /// At most this many recipients in one payment (one transaction).
    static let maxPayments = 50

    let payments: [PaymentRequest]

    init(_ payments: [PaymentRequest]) { self.payments = payments }

    /// Nil for a request with one recipient (the normal Send form).
    static func from(_ text: String) throws -> BatchRequest? {
        let all = try PaymentRequest.parseAll(text)
        return all.count > 1 ? BatchRequest(all) : nil
    }

    /// Every amount in zatoshi, in order.
    var amounts: [Int64] { payments.map { AmountInput.zec($0.amount ?? "") ?? 0 } }
    var total: Int64 { amounts.reduce(0, +) }

    /// The request as Lock it sends it to the engine: the first payment
    /// without a number, then .2, .3, …; labels are left out (they are
    /// shown, not paid).
    var uri: String {
        var fields: [String] = []
        for (n, p) in payments.enumerated() {
            let suffix = n == 0 ? "" : ".\(n + 1)"
            fields.append("address\(suffix)=\(p.address)")
            if let amount = p.amount { fields.append("amount\(suffix)=\(amount)") }
            if let bytes = p.memoBytes, !bytes.isEmpty { fields.append("memo\(suffix)=\(PaymentRequest.memoValue(bytes))") }
        }
        return "zcash:?" + fields.joined(separator: "&")
    }
}
