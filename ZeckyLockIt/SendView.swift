import SwiftUI
import UniformTypeIdentifiers
import ZcashLightClientKit

/// Release Zcash: recipient and amount, then a receipt of every number
/// before anything leaves the lock.
struct SendView: View {
    @ObservedObject var engine: WalletEngine
    @ObservedObject var prices: PriceFeed
    /// The phrase the owner unsealed when opening the lock. Used once.
    @State private var opened: StoredWallet?
    let onClose: () -> Void

    private enum Stage { case compose, sending, done(WalletEngine.SendOutcome) }

    @State private var stage: Stage = .compose
    /// Set while the receipt is shown.
    @State private var plan: WalletEngine.SendPlan?
    @State private var problem: String?
    @State private var ownNodeWorking = false
    @State private var ownNodeNote: String?
    @State private var closedAgain = false
    @State private var lockNote: String?
    @State private var used = false
    @State private var sentTo: String?

    /// Tells the app while signing, so the open lock is not closed mid-way.
    let signing: (Bool) -> Void

    let onReleased: () -> Void
    let startsWithSeveral: Bool

    init(engine: WalletEngine, prices: PriceFeed, opened: StoredWallet?, startsWithSeveral: Bool = false,
         signing: @escaping (Bool) -> Void,
         onReleased: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.startsWithSeveral = startsWithSeveral
        self.engine = engine
        self.prices = prices
        self.signing = signing
        self.onReleased = onReleased
        self.onClose = onClose
        _opened = State(initialValue: opened)
    }

    var body: some View {
        SheetScaffold(title: title, subtitle: subtitle, closeLabel: "Close", showsClose: !isSending,
                      height: 580, wallet: engine.currentTag, onClose: onClose) {
            switch stage {
            case .compose:
                SendComposer(engine: engine, prices: prices, purpose: .lock, account: nil,
                             plan: $plan, problem: $problem, reviewNote: lockNote,
                             startsWithSeveral: startsWithSeveral) { plan in
                    Task { await send(plan) }
                }
            case .sending:
                VStack(spacing: 14) {
                    Spacer()
                    PadlockView(open: true, size: 90)
                    ProgressView().controlSize(.small)
                    Text("Sending…").font(Theme.text(13)).foregroundStyle(Theme.muted)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            case .done(let outcome): done(outcome)
            }
        }
        .onChange(of: plan == nil) { _ in lockNote = nil }
    }

    private var isSending: Bool { if case .sending = stage { return true } else { return false } }

    private var title: String {
        switch stage {
        case .compose: return plan == nil ? "Send Zcash" : "Check before sending"
        case .sending: return "Sending"
        case .done(.sent): return "Sent"
        case .done(.saved): return "Payment saved"
        case .done(.waitingForTor): return "Not delivered yet"
        }
    }

    private var subtitle: String {
        switch stage {
        case .compose: return plan == nil ? "Taken out of the lock. Everything else stays locked." : "Nothing has left the lock yet."
        case .sending: return TorSending.isOn
            ? "Signing on this Mac and sending it over Tor. This can take a minute."
            : "Signing on this Mac and handing it to the network."
        case .done(.sent): return "The lock closes again."
        case .done(.saved): return "Made, but not delivered yet."
        case .done(.waitingForTor): return "Tor did not get it to a server."
        }
    }

    // MARK: Done

    private func done(_ outcome: WalletEngine.SendOutcome) -> some View {
        VStack(spacing: 16) {
            Spacer()
            PadlockView(open: !closedAgain, size: 110)
                .animation(.spring(response: 0.55, dampingFraction: 0.62), value: closedAgain)
                .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { closedAgain = true } }
            switch outcome {
            case .sent:
                Text("It shows as confirmed once it is in a block. The rest stays locked.")
                    .font(Theme.text(14)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                if let sentTo { SaveContactRow(address: sentTo) }
            case .saved:
                Text("Not delivered yet. Lock it keeps trying for \(engine.retryText), while it is open and this Mac is awake. After that the payment expires and nothing leaves the lock. It cannot be cancelled, so do not pay again.")
                    .font(Theme.text(14)).foregroundStyle(Theme.gold).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let answer = engine.ownNodeAnswer {
                    Text("Your own node did not take it (\(answer)).")
                        .font(Theme.text(12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .waitingForTor:
                Text("Tor did not reach a server, so this payment has most likely not left this Mac. Lock it keeps trying over Tor for \(engine.retryText), while it is open and this Mac is awake. After that the payment expires and nothing leaves the lock. It cannot be cancelled and is never sent another way by itself, so do not pay again.")
                    .font(Theme.text(14)).foregroundStyle(Theme.gold).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if engine.canSendThroughOwnNode {
                    SecondaryButton(title: ownNodeWorking ? "Sending…" : "Send through my own node") {
                        guard !ownNodeWorking else { return }
                        ownNodeWorking = true
                        Task {
                            defer { ownNodeWorking = false }
                            do { stage = .done(try await engine.sendThroughOwnNode()) }
                            catch { ownNodeNote = String(describing: error) }
                        }
                    }
                    .frame(width: 260)
                    Text(ownNodeNote ?? "Other Zcash nodes then see it coming from your internet address.")
                        .font(Theme.text(12)).foregroundStyle(ownNodeNote == nil ? Theme.muted : Theme.red).multilineTextAlignment(.center)
                }
            }
            Spacer()
            PrimaryButton(title: "Done", action: onClose).frame(width: 180)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity)
    }

    /// The lock was opened with Touch ID (and the code) before this sheet
    /// came up; that unsealed phrase signs this one payment. The key is
    /// made, used, and wiped straight after. A second payment needs the
    /// lock opened again.
    private func send(_ plan: WalletEngine.SendPlan) async {
        lockNote = nil
        guard let wallet = opened, !used else {
            lockNote = "The lock closed again. Close this and open the lock once more."
            return
        }
        used = true
        // Key ④: with a security key added, it must be touched first.
        // Unreadable key data counts as "keys present" and stops here.
        if SecurityKeys.hasKeys {
            do { try await SecurityKeys.check() }
            catch { used = false; self.plan = nil; problem = String(describing: error); return }
        }
        signing(true)
        defer { signing(false) }
        stage = .sending
        do {
            var seed = try wallet.seed()
            defer { Wipe.bytes(&seed) }
            stage = .done(try await engine.send(plan, seed: seed))
            if !plan.toSelf && plan.batch == nil { sentTo = plan.to }
            opened = nil
            onReleased()
        } catch {
            used = false
            self.plan = nil
            problem = String(describing: error); stage = .compose
        }
    }
}

/// The Send form and its receipt, the same for the lock and for Seal it:
/// who (with the address book), how much (ZEC, zats or money, Max, fee
/// included), an optional private note, then every number before anything
/// happens. `onConfirm` is the last button: sign here, or seal on the phone.
struct SendComposer: View {
    enum Purpose { case lock, sealIt }

    @ObservedObject var engine: WalletEngine
    @ObservedObject var prices: PriceFeed
    let purpose: Purpose
    /// The wallet paying: nil is the one on the key ring.
    let account: AccountUUID?
    /// Set while the receipt is shown; nil shows the form.
    @Binding var plan: WalletEngine.SendPlan?
    @Binding var problem: String?
    var reviewNote: String? = nil
    /// Opened from Settings › Business › Pay several recipients.
    var startsWithSeveral = false
    let onConfirm: (WalletEngine.SendPlan) -> Void

    @State private var to = ""
    @State private var amountText = ""
    @State private var max = false
    @State private var feeIncluded = false
    @State private var unit: Amount.Unit = Amount.unit
    @State private var working = false
    @State private var waiting = false
    @State private var showNote = false
    /// The amount is typed in the currency chosen under Settings › Value.
    @State private var fiat = false
    /// Filled from a pasted zcash: payment request.
    @State private var requestNote: String?
    @State private var memo = ""
    @State private var showBook = false
    @State private var notUpToDate = false
    /// Several recipients (build 18): typed, picked, imported or pasted
    /// rows, paid in one transaction, all or nothing. Only with Lock it's
    /// own key. Nil shows the form for one recipient.
    @State private var rows: [BatchRow]?
    @State private var showMultiBook = false
    @State private var showSameAmount = false
    @State private var sameAmount = ""
    @State private var openNotes: Set<UUID> = []

    private var spendable: Int64 { engine.spendable(of: account) }
    /// Zcash already in the wallet but not yet usable: it waits for its
    /// confirmations (10 blocks for a payment in, 3 for own change).
    private var notYetUsable: Int64 { Swift.max(0, engine.balance(of: account) - spendable) }
    private var notYetText: String? {
        guard notYetUsable > 0 else { return nil }
        let wait = WalletEngine.slowestWaiting(engine.activity, networkHeight: engine.networkHeight)
        let when = wait.map { $0.minutes <= 1 ? "in about a minute" : "in about \($0.minutes) minutes" } ?? "shortly"
        return "\(Amount.text(notYetUsable, unit)) more can be sent \(when), once it has enough confirmations."
    }

    var body: some View {
        Group {
            if let plan { if let b = plan.batch { batchReview(plan, b) } else { review(plan) } }
            else if rows != nil { batchEditor }
            else { form }
        }
        .onAppear { if startsWithSeveral && purpose == .lock && rows == nil { startSeveral() } }
        // Checked again with every new block, so the note goes away as soon
        // as the earlier payment is in one.
        .task(id: engine.walletHeight) { waiting = await engine.hasWaitingPayment(from: account) }
        // The wallet checks for new blocks now and then, which flips the
        // status for a moment. Only warn when it stays behind for a while.
        .task(id: engine.status == .upToDate) {
            guard engine.status != .upToDate else { notUpToDate = false; return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled && engine.status != .upToDate { notUpToDate = true }
        }
    }

    // MARK: Form

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            // One card: who, how much, and an optional private note.
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    fieldLabel("TO")
                    Spacer()
                    if purpose == .lock {
                        Button { startSeveral() } label: {
                            Label("Several recipients", systemImage: "person.3")
                                .font(Theme.text(11, weight: .medium)).foregroundStyle(Theme.gold)
                        }
                        .buttonStyle(.plain)
                        .help("Pay up to \(BatchRequest.maxPayments) recipients in one transaction")
                    }
                    if let name = Contacts.name(for: to) {
                        Label(name, systemImage: "checkmark.seal.fill")
                            .font(Theme.text(11, weight: .semibold)).foregroundStyle(Theme.green)
                    }
                    Button { showBook.toggle() } label: {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 15)).foregroundStyle(Theme.gold)
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Address book")
                    .popover(isPresented: $showBook, arrowEdge: .bottom) {
                        BookPicker { address in to = address; showBook = false }
                    }
                }
                if !Contacts.onlySaved {
                    TextField("", text: $to, prompt: Text(purpose == .sealIt ? "Zcash address (u1… or t1…) or payment request" : "Zcash address or payment request").foregroundColor(Theme.muted))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .autocorrectionDisabled()
                        .onChange(of: to) { text in applyRequest(text) }
                    if let requestNote {
                        Label(requestNote, systemImage: "doc.text")
                            .font(Theme.text(11, weight: .medium)).foregroundStyle(Theme.gold)
                    }
                } else if Contacts.all.isEmpty {
                    Text("Only saved addresses can be used, and none are saved yet. Add one in Settings › Address book.")
                        .font(Theme.text(12)).foregroundStyle(Theme.muted)
                }
                if !Contacts.all.isEmpty {
                    FlowChips(items: Contacts.all.indices.map { ($0, Contacts.all[$0].name) },
                              selected: Contacts.all.firstIndex { $0.address == to.trimmingCharacters(in: .whitespacesAndNewlines) } ?? -1) { i in
                        to = Contacts.all[i].address
                    }
                }

                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 4)

                HStack {
                    fieldLabel("AMOUNT")
                    Spacer()
                    HStack(spacing: 6) {
                        Chip(title: "ZEC", on: !fiat && unit == .zec) { switchUnit(.zec) }
                        Chip(title: "zats", on: !fiat && unit == .zats) { switchUnit(.zats) }
                        if rate != nil {
                            Chip(title: prices.currency.short, on: fiat) { switchToFiat() }
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if max {
                        Text(Amount.number(Swift.max(0, spendable), unit))
                            .font(Theme.serif(34, weight: .medium)).foregroundStyle(Theme.muted)
                        Text("minus the fee").font(Theme.text(12)).foregroundStyle(Theme.muted)
                    } else {
                        TextField("", text: $amountText, prompt: Text(unit == .zec ? "0.000" : "0").foregroundColor(Theme.muted.opacity(0.6)))
                            .textFieldStyle(.plain)
                            .font(Theme.serif(34, weight: .medium))
                    }
                    Spacer()
                    Text(fiat && !max ? prices.currency.short : unit.rawValue)
                        .font(Theme.text(14, weight: .medium)).foregroundStyle(Theme.muted)
                }
                if fiat && !max {
                    Text(zatoshi(amountText).map { "= \(Amount.text($0, unit)) at the latest price; the exact amount is on the next screen" }
                         ?? "Type an amount in \(prices.currency.short)")
                        .font(Theme.text(12)).foregroundStyle(Theme.gold)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text("\(Amount.text(spendable, unit)) available" + fromWallet.map { " in \($0.name)" }.orEmpty
                         + (prices.value(of: spendable).map { " · \($0)" } ?? ""))
                        .font(Theme.text(12)).foregroundStyle(Theme.muted)
                    Spacer()
                    Chip(title: "Max", on: max) { max.toggle() }
                }
                if let notYetText {
                    Text(notYetText).font(Theme.text(12)).foregroundStyle(Theme.gold)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !max {
                    Toggle(isOn: $feeIncluded) {
                        Text(feeIncluded ? "Fee included: the receiver gets this minus the fee" : "Include the network fee in this amount")
                            .font(Theme.text(12)).foregroundStyle(feeIncluded ? Theme.gold : Theme.muted)
                    }
                    .toggleStyle(.checkbox)
                }

                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 4)

                if showNote {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            fieldLabel("PRIVATE NOTE")
                            Spacer()
                            Text("\(memo.utf8.count)/512").font(Theme.text(11))
                                .foregroundStyle(memo.utf8.count > 512 ? Theme.red : Theme.muted)
                            Button { showNote = false; memo = "" } label: {
                                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                            }
                            .buttonStyle(.plain).help("Remove the note")
                        }
                        TextField("", text: $memo, prompt: Text("Only the receiver can read this").foregroundColor(Theme.muted), axis: .vertical)
                            .textFieldStyle(.plain).font(Theme.text(13)).lineLimit(1...3)
                    }
                } else {
                    Button { showNote = true } label: {
                        Label("Add a private note", systemImage: "plus").font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                    }
                    .buttonStyle(.plain)
                    .help("Encrypted with the payment; only the receiver can read it")
                }
            }
            .card(padding: 16)

            if engine.hasUndelivered {
                note("A payment has not been sent yet. Lock it keeps trying; a new payment is possible once that one is sent or has expired.", Theme.gold)
            } else if waiting {
                note("A payment is still on its way. Wait for it to arrive before sending again.", Theme.gold)
            }
            if notUpToDate {
                note("Wait until the wallet is up to date. Nothing is created until then.", Theme.gold)
            }
            if let problem { note(problem, Theme.red) }

            Spacer(minLength: 0)
            HStack {
                Spacer()
                PrimaryButton(title: working ? "Checking…" : "Check",
                              enabled: !working && engine.status == .upToDate && !engine.hasUndelivered && !to.isEmpty && (max || !amountText.isEmpty)) {
                    Task { await makePlan() }
                }
                .frame(width: 180)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    /// The wallet that pays, named on the screen and the receipt when the
    /// lock holds more than one wallet (with one there is nothing to mix up).
    private var fromWallet: WalletTag? {
        guard engine.hasSeveralWallets else { return nil }
        return account.map(engine.tag) ?? engine.currentTag
    }

    // MARK: Receipt

    private func review(_ plan: WalletEngine.SendPlan) -> some View {
        let total = plan.amount + plan.fee
        let left = Swift.max(0, spendable - total)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                if let from = fromWallet {
                    // Several wallets share one lock: say which one pays,
                    // before anything else on the receipt.
                    receiptRow("From", from.name, strong: true, accent: true)
                    Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 8)
                }
                receiptRow("To", plan.toSelf ? "Yourself" : (Contacts.name(for: plan.to) ?? "New address"), strong: true)
                if !plan.toSelf {
                    Text(Contacts.grouped(plan.to))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)
                        .textSelection(.enabled)
                }
                receiptRow(plan.toSelf ? "Arrives at your address" : "They receive", money(plan.amount))
                receiptRow("Network fee", Amount.exact(plan.fee, unit))
                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 8)
                receiptRow("Total sent", money(total), strong: true)
                if let note = plan.memo {
                    receiptRow("Private note", note.count > 40 ? String(note.prefix(40)) + "…" : note)
                }
                receiptRow(purpose == .sealIt ? "Stays sealed" : "Stays locked", money(left), accent: true)
            }
            .card(padding: 18)
            if plan.toSelf {
                note(purpose == .sealIt ? "This is one of your own addresses: only the network fee leaves this sealed wallet."
                                        : "This is one of your own addresses: only the network fee leaves the lock.", Theme.muted)
            }
            if purpose == .sealIt {
                note("Next, your signing device shows the same address and amount. Check them there before you seal it.", Theme.muted)
            }
            if let reviewNote { note(reviewNote, Theme.muted) }
            Spacer(minLength: 0)
            HStack {
                QuietButton(title: "Change") { self.plan = nil }.frame(width: 140)
                Spacer()
                PrimaryButton(title: purpose == .sealIt ? "Sign it on your device"
                              : "Send \(Amount.text(plan.amount, unit))" + fromWallet.map { " from \($0.name)" }.orEmpty) {
                    onConfirm(plan)
                }
                .frame(width: fromWallet == nil ? 240 : 320)
            }
        }
    }

    private func receiptRow(_ label: String, _ value: String, mono: Bool = false, strong: Bool = false, accent: Bool = false,
                            compact: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(Theme.text(13)).foregroundStyle(Theme.muted)
            DottedLeader()
            Text(value)
                .font(mono ? .system(size: 12.5, design: .monospaced) : Theme.text(14, weight: strong ? .semibold : .regular))
                .foregroundStyle(accent ? Theme.gold : Theme.text)
                .textSelection(.enabled)
        }
        .padding(.vertical, compact ? 3 : 6)
    }

    // MARK: Several recipients (build 18)

    private static func resolve(_ text: String) -> String? { Contacts.address(named: text) }
    private static func isAddress(_ text: String) -> Bool { Contacts.isValid(text) }

    private func startSeveral() {
        problem = nil
        var start: [BatchRow] = []
        // What was already typed becomes the first row.
        let typed = to.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty || !amountText.isEmpty {
            start.append(BatchRow(to: Contacts.name(for: typed) ?? typed,
                                  amount: !fiat && unit == .zec ? amountText : "", note: memo))
        }
        while start.count < 2 { start.append(BatchRow()) }
        withAnimation(.easeInOut(duration: 0.2)) { rows = start }
    }

    private var filledRows: [BatchRow] { (rows ?? []).filter { !$0.isEmpty } }
    private var rowsTotal: Int64 { filledRows.compactMap { AmountInput.zec($0.amount) }.reduce(0, +) }

    /// Several recipients: one row per payment, checked while typing.
    private var batchEditor: some View {
        let count = rows?.count ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    fieldLabel("SEVERAL RECIPIENTS")
                    Spacer()
                    Text("\(filledRows.count) of at most \(BatchRequest.maxPayments) · ZEC")
                        .font(Theme.text(11, weight: .medium)).foregroundStyle(Theme.muted)
                }
                Group {
                    if count <= 4 {
                        rowEditors
                    } else {
                        ScrollView { rowEditors }.frame(height: 210)
                    }
                }
                HStack(spacing: 14) {
                    toolButton("Add", "plus") {
                        withAnimation(.easeInOut(duration: 0.15)) { rows?.append(BatchRow()) }
                    }
                    .disabled(count >= BatchRequest.maxPayments)
                    toolButton("From address book", "person.crop.circle") { showMultiBook = true }
                        .disabled(Contacts.all.isEmpty)
                        .popover(isPresented: $showMultiBook, arrowEdge: .bottom) {
                            MultiBookPicker { picked in
                                showMultiBook = false
                                addRows(picked.map { BatchRow(to: $0.name) })
                            }
                        }
                    toolButton("Same amount", "equal") { showSameAmount = true }
                        .popover(isPresented: $showSameAmount, arrowEdge: .bottom) { sameAmountPopover }
                    Menu {
                        Button("From a file (CSV or text)…") { importFromFile() }
                        Button("From the clipboard") { importText(NSPasteboard.general.string(forType: .string) ?? "") }
                    } label: {
                        Label("Import list", systemImage: "square.and.arrow.down")
                            .font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .tint(Theme.gold).foregroundStyle(Theme.gold)
                    .help("One payment per line: address, amount in ZEC, note (optional)")
                    Spacer()
                }
                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 2)
                receiptRow("They receive in total", exactMoney(rowsTotal), strong: true)
                Text("\(Amount.text(spendable, unit)) available" + fromWallet.map { " in \($0.name)" }.orEmpty + ". The fee is on the next screen.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
            }
            .card(padding: 16)
            if engine.hasUndelivered {
                note("A payment has not been sent yet. Lock it keeps trying; a new payment is possible once that one is sent or has expired.", Theme.gold)
            } else if waiting {
                note("A payment is still on its way. Wait for it to arrive before sending again.", Theme.gold)
            }
            if notUpToDate { note("Wait until the wallet is up to date. Nothing is created until then.", Theme.gold) }
            if let problem { note(problem, Theme.red) }
            Spacer(minLength: 0)
            HStack {
                QuietButton(title: "One recipient") {
                    withAnimation(.easeInOut(duration: 0.2)) { rows = nil }
                    problem = nil
                }
                .frame(width: 160)
                Spacer()
                PrimaryButton(title: working ? "Checking…" : "Check",
                              enabled: !working && engine.status == .upToDate && !engine.hasUndelivered && !filledRows.isEmpty) {
                    Task { await makeBatchPlan() }
                }
                .frame(width: 180)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var rowEditors: some View {
        VStack(spacing: 6) {
            ForEach(Array((rows ?? []).enumerated()), id: \.element.id) { i, row in
                rowEditor(i, row)
            }
        }
    }

    private func binding(_ id: UUID, _ key: WritableKeyPath<BatchRow, String>) -> Binding<String> {
        Binding(get: { rows?.first { $0.id == id }?[keyPath: key] ?? "" },
                set: { value in
                    guard let i = rows?.firstIndex(where: { $0.id == id }) else { return }
                    // Several addresses (or a list) pasted into one "who"
                    // field become rows of their own, from this row on.
                    if key == \BatchRow.to, value.count > 60 || value.contains("\n") {
                        do {
                            if let new = try BatchRow.pasted(value, isAddress: Self.isAddress) {
                                spread(new, at: i)
                                return
                            }
                        } catch {
                            problem = String(describing: error)
                            return
                        }
                    }
                    rows?[i][keyPath: key] = value
                    problem = nil
                })
    }

    /// Puts pasted rows in place of row `i` and the empty rows after it;
    /// never past the limit (then nothing changes and the screen says why).
    private func spread(_ new: [BatchRow], at i: Int) {
        guard var current = rows else { return }
        let keptAmount = current[i].amount
        current.remove(at: i)
        var after = Array(current[i...]).filter { !$0.isEmpty }
        let before = Array(current[..<i])
        let filled = before.filter { !$0.isEmpty }.count + new.count + after.count
        guard filled <= BatchRequest.maxPayments else {
            problem = BatchRow.Problem.tooMany(filled).description
            return
        }
        var placed = new
        // An amount typed before pasting goes to every pasted address.
        if !keptAmount.isEmpty { for j in placed.indices where placed[j].amount.isEmpty { placed[j].amount = keptAmount } }
        if after.isEmpty && placed.count < 2 { after = [BatchRow()] }
        problem = nil
        withAnimation(.easeInOut(duration: 0.2)) { rows = before + placed + after }
    }

    /// Number, who, amount, a note on demand, remove. A wrong row says why.
    private func rowEditor(_ i: Int, _ row: BatchRow) -> some View {
        let issue = BatchRow.problem(row, number: i + 1, resolve: Self.resolve, isAddress: Self.isAddress)
        // Only once there is something to judge: a half-typed row is not red.
        let showIssue = issue != nil && !row.to.isEmpty && !row.amount.isEmpty
        let saved = Self.resolve(row.to) != nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("\(i + 1)").font(Theme.text(11, weight: .semibold))
                    .foregroundStyle(showIssue ? Theme.red : Theme.muted).frame(width: 20, alignment: .trailing)
                TextField("", text: binding(row.id, \.to), prompt: Text("Address or saved name").foregroundColor(Theme.muted))
                    .textFieldStyle(.plain)
                    .font(saved ? Theme.text(13, weight: .medium) : .system(size: 12, design: .monospaced))
                    .foregroundStyle(saved ? Theme.green : Theme.text)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 6))
                TextField("", text: binding(row.id, \.amount), prompt: Text("0.000").foregroundColor(Theme.muted.opacity(0.6)))
                    .textFieldStyle(.plain).font(Theme.text(13, weight: .medium))
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 8).frame(width: 96, height: 28)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 6))
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        if openNotes.contains(row.id) { openNotes.remove(row.id) } else { openNotes.insert(row.id) }
                    }
                } label: {
                    Image(systemName: row.note.isEmpty ? "text.bubble" : "text.bubble.fill")
                        .font(.system(size: 12)).foregroundStyle(row.note.isEmpty ? Theme.muted : Theme.gold)
                }
                .buttonStyle(.plain).help("Private note for this recipient")
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        rows?.removeAll { $0.id == row.id }
                        if rows?.isEmpty == true { rows = [BatchRow()] }
                    }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain).help("Remove")
            }
            if openNotes.contains(row.id) || !row.note.isEmpty {
                TextField("", text: binding(row.id, \.note), prompt: Text("Private note · only this recipient can read it").foregroundColor(Theme.muted))
                    .textFieldStyle(.plain).font(Theme.text(12))
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(Theme.ink.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    .padding(.leading, 28).padding(.trailing, 40)
            }
            if showIssue, let issue {
                Text(issue.description).font(Theme.text(11)).foregroundStyle(Theme.red).padding(.leading, 28)
            }
        }
    }

    private func toolButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
        }
        .buttonStyle(.plain)
    }

    private var sameAmountPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SAME AMOUNT FOR EACH").font(Theme.text(11, weight: .semibold)).tracking(1.6).foregroundStyle(Theme.gold)
            TextField("", text: $sameAmount, prompt: Text("0.000 ZEC"))
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Apply to every row") {
                    guard let z = AmountInput.zec(sameAmount), z > 0, rows != nil else { return }
                    for i in rows!.indices { rows![i].amount = BatchRow.zip321(z) }
                    showSameAmount = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled((AmountInput.zec(sameAmount) ?? 0) <= 0)
            }
        }
        .padding(16).frame(width: 260)
    }

    /// New rows go where empty ones are, then at the end; never past the
    /// limit (then nothing is added and the screen says why).
    private func addRows(_ new: [BatchRow]) {
        var kept = (rows ?? []).filter { !$0.isEmpty }
        guard kept.count + new.count <= BatchRequest.maxPayments else {
            problem = BatchRow.Problem.tooMany(kept.count + new.count).description
            return
        }
        kept.append(contentsOf: new)
        problem = nil
        withAnimation(.easeInOut(duration: 0.2)) { rows = kept }
    }

    private func importText(_ text: String) {
        do { addRows(try BatchRow.importList(text)) }
        catch { problem = String(describing: error) }
    }

    private func importFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "A list with one payment per line: address, amount in ZEC, note (optional)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            problem = "That file could not be read as text."
            return
        }
        importText(text)
    }

    /// Every payment: its number, who (a saved name, or the address
    /// shortened), whether it carries a note, and the amount.
    @ViewBuilder private func batchRows(_ batch: BatchRequest) -> some View {
        // About 31 points a row, 12 more with a note: a short list shows in
        // full, a longer one scrolls in a fixed space, so the receipt's sums
        // and its buttons always stay on screen (3 Dec 2026: with 10 rows
        // the Send button fell below the window).
        let height = batch.payments.reduce(CGFloat(0)) { $0 + 31 + ($1.memo == nil ? 0 : 12) }
        if height <= 150 {
            batchList(batch)
        } else {
            ScrollView { batchList(batch) }.frame(height: 150)
        }
    }

    private func batchList(_ batch: BatchRequest) -> some View {
            VStack(spacing: 0) {
                ForEach(Array(zip(batch.payments.indices, batch.payments)), id: \.0) { i, p in
                    if i > 0 { Rectangle().fill(Theme.line).frame(height: 1) }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(i + 1)").font(Theme.text(11, weight: .semibold)).foregroundStyle(Theme.muted)
                            .frame(width: 20, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Contacts.name(for: p.address) ?? Contacts.short(p.address))
                                .font(Contacts.name(for: p.address) == nil ? .system(size: 12, design: .monospaced) : Theme.text(13, weight: .medium))
                                .textSelection(.enabled)
                            if let memo = p.memo {
                                Label(memo.count > 48 ? String(memo.prefix(48)) + "…" : memo, systemImage: "text.bubble")
                                    .font(Theme.text(11)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(Amount.exact(batch.amounts[i], unit)).font(Theme.text(13, weight: .semibold))
                    }
                    .padding(.vertical, 7)
                }
            }
    }

    /// The receipt for several recipients: every row, then the sums.
    private func batchReview(_ plan: WalletEngine.SendPlan, _ batch: BatchRequest) -> some View {
        let total = plan.amount + plan.fee
        let left = Swift.max(0, spendable - total)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                if let from = fromWallet {
                    receiptRow("From", from.name, strong: true, accent: true, compact: true)
                    Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 5)
                }
                batchRows(batch)
                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 5)
                receiptRow("They receive in total", exactMoney(plan.amount), compact: true)
                receiptRow("Network fee", Amount.exact(plan.fee, unit), compact: true)
                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 5)
                receiptRow("Total sent", exactMoney(total), strong: true, compact: true)
                receiptRow("Stays locked", exactMoney(left), accent: true, compact: true)
            }
            .card(padding: 14)
            note("\(batch.payments.count) payments in one transaction: all of them, or none.", Theme.muted)
            if let reviewNote { note(reviewNote, Theme.muted) }
            Spacer(minLength: 0)
            HStack {
                QuietButton(title: "Change") { self.plan = nil }.frame(width: 140)
                Spacer()
                PrimaryButton(title: "Send to \(batch.payments.count) recipients" + fromWallet.map { " from \($0.name)" }.orEmpty) {
                    onConfirm(plan)
                }
                .frame(width: fromWallet == nil ? 260 : 340)
            }
        }
    }

    /// Exact to the zat, with the value: several small amounts must add up
    /// on the receipt, so nothing is rounded to "<0.001".
    private func exactMoney(_ zatoshi: Int64) -> String {
        Amount.exact(zatoshi, unit) + (prices.value(of: zatoshi).map { "  \($0)" } ?? "")
    }

    private func makeBatchPlan() async {
        problem = nil
        working = true
        defer { working = false }
        do {
            let batch = try BatchRow.request(rows ?? [], resolve: Self.resolve, isAddress: Self.isAddress)
            plan = try await engine.planBatch(batch, from: account)
        } catch { problem = WalletEngine.planProblem(error) }
    }

    // MARK: Helpers

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(Theme.text(11, weight: .semibold)).tracking(1.4).foregroundStyle(Theme.muted)
    }

    private func note(_ text: String, _ color: Color) -> some View {
        Text(text).font(Theme.text(12)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    /// A pasted zcash: request fills the address, amount and note.
    private func applyRequest(_ text: String) {
        if purpose == .lock, text.contains("\n") || text.count > 120,
           let several = try? BatchRow.pasted(text, isAddress: Self.isAddress) {
            to = ""
            problem = nil
            withAnimation(.easeInOut(duration: 0.2)) { rows = several }
            return
        }
        guard PaymentRequest.isRequest(text) else { return }
        do {
            if let several = try BatchRequest.from(text) {
                to = ""
                requestNote = nil
                guard purpose == .lock else {
                    problem = "A request for several recipients is paid with Lock it's own key, not from a signing device. Nothing was filled in."
                    return
                }
                problem = nil
                withAnimation(.easeInOut(duration: 0.2)) { rows = BatchRow.rows(from: several) }
                return
            }
            let r = try PaymentRequest.parse(text)
            to = r.address
            if let amount = r.amount { fiat = false; unit = .zec; max = false; amountText = amount }
            if let memo = r.memo { self.memo = memo; showNote = true }
            problem = nil
            var parts = ["Payment request"]
            if let label = r.label, !label.isEmpty { parts.append(label) }
            if let amount = r.amount { parts.append("\(amount) ZEC") }
            requestNote = parts.joined(separator: " · ") + ". Check it on the next screen."
        } catch {
            to = ""
            requestNote = nil
            problem = String(describing: error)
        }
    }

    /// ZEC per one unit of the chosen currency, when a price is known.
    private var rate: Double? {
        guard prices.currency != .none else { return nil }
        return prices.rates[prices.currency.rawValue]
    }

    /// Keeps the typed amount when switching units.
    private func switchUnit(_ next: Amount.Unit) {
        guard fiat || next != unit else { return }
        let z = zatoshi(amountText)
        fiat = false
        unit = next
        if let z { amountText = next == .zec ? Amount.zec(z).replacingOccurrences(of: ",", with: "") : String(z) }
    }

    private func switchToFiat() {
        guard !fiat, let rate else { return }
        let z = zatoshi(amountText)
        fiat = true
        if let z {
            let value = Double(z) / 100_000_000 * rate
            amountText = prices.currency == .btc ? String(format: "%.8f", value) : String(format: "%.2f", value)
        }
    }

    /// "0.5 ZEC · ≈ $12.30" when a currency is chosen.
    /// The receipt shows every digit, never "<0.001" (audit WP7-02), as the
    /// receipt for several recipients already does.
    private func money(_ zatoshi: Int64) -> String {
        Amount.exact(zatoshi, unit) + (prices.value(of: zatoshi).map { "  \($0)" } ?? "")
    }

    /// "1.25" or "1,25" ZEC → 125,000,000; "1,500" zats → 1,500. An amount
    /// like "1,500" in ZEC or money is asked about, never guessed.
    private func zatoshi(_ text: String) -> Int64? {
        if fiat {
            guard let rate, rate > 0, let value = AmountInput.fiat(text, decimals: prices.currency == .btc ? 8 : 2) else { return nil }
            let z = (value / rate * 100_000_000).rounded()
            return z >= 1 ? Int64(z) : nil
        }
        return unit == .zats ? AmountInput.zats(text) : AmountInput.zec(text)
    }

    private func makePlan() async {
        problem = nil
        working = true
        defer { working = false }
        var amount: Int64?
        if !max {
            guard let parsed = zatoshi(amountText) else {
                if unit == .zec || fiat, AmountInput.ambiguous(amountText) {
                    problem = AmountInput.question(amountText, unit: fiat ? prices.currency.short : "ZEC")
                    return
                }
                problem = fiat ? "Enter an amount in \(prices.currency.short), like \(prices.currency == .btc ? "0.0005" : "25.00")." : (unit == .zec ? "Enter the amount as a number, like 0.5 (at most 8 decimals)." : "Enter a whole number of zats.")
                return
            }
            amount = parsed
        }
        if Contacts.onlySaved && Contacts.name(for: to) == nil {
            problem = "Only saved addresses can be used. Pick one above, or change the rule in Settings."
            return
        }
        // The offline phone cannot sign to a Sapling-only address.
        if purpose == .sealIt, let r = try? Recipient(to.trimmingCharacters(in: .whitespacesAndNewlines), network: Chain.type),
           case .sapling = r {
            problem = SealItFlow.FlowError.saplingRecipient.errorDescription
            return
        }
        let note = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard note.utf8.count <= 512 else { problem = "The private note is too long (at most 512 bytes)."; return }
        do {
            plan = try await engine.plan(to: to, amount: amount, memo: note.isEmpty ? nil : note,
                                         feeIncluded: feeIncluded && !max, from: account)
        } catch { problem = WalletEngine.planProblem(error) }
    }
}

/// After paying a new address: offer to save it under a name.
struct SaveContactRow: View {
    let address: String
    @State private var newName = ""
    @State private var savedName: String?

    var body: some View {
        if Contacts.name(for: address) == nil || savedName != nil, !Contacts.onlySaved {
            HStack(spacing: 8) {
                if let savedName {
                    Label("Saved as \(savedName)", systemImage: "checkmark.seal.fill")
                        .font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.green)
                } else {
                    TextField("", text: $newName, prompt: Text("Name, to save this address").foregroundColor(Theme.muted))
                        .textFieldStyle(.plain).font(Theme.text(13))
                        .padding(.horizontal, 10).frame(width: 240, height: 32)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                    SecondaryButton(title: "Save") {
                        if (try? Contacts.add(name: newName, address: address)) != nil { savedName = newName }
                    }
                    .frame(width: 80)
                }
            }
            .padding(.top, 6)
        }
    }
}

/// A small rounded toggle in Zecky's gold.
struct Chip: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.text(12, weight: .medium))
                .padding(.horizontal, 10).frame(height: 24)
                .foregroundStyle(on ? Theme.onGold : Theme.text)
                .background(on ? Theme.gold : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(on ? Color.clear : Theme.line))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The dotted line between a label and its value on a receipt.
struct DottedLeader: View {
    var body: some View {
        Line()
            .stroke(Theme.muted.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [1, 4]))
            .frame(height: 1)
            .offset(y: -3)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: 0, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return p
        }
    }
}

/// The address book while releasing: pick a name, or save a new one.
struct BookPicker: View {
    let pick: (String) -> Void
    @State private var contacts = Contacts.all
    @State private var search = ""
    @State private var adding = false
    @State private var name = ""
    @State private var address = ""
    @State private var note: String?

    private var shown: [Contacts.Contact] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? contacts : contacts.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ADDRESS BOOK").font(Theme.text(11, weight: .semibold)).tracking(1.8).foregroundStyle(Theme.gold)
            if contacts.count > 5 {
                TextField("Search", text: $search).textFieldStyle(.roundedBorder)
            }
            if contacts.isEmpty && !adding {
                Text("No saved addresses yet.").font(Theme.text(12)).foregroundStyle(Theme.muted)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(shown) { c in
                        Button { pick(c.address) } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle().fill(Theme.gold.opacity(0.14))
                                    Text(String(c.name.prefix(1)).uppercased())
                                        .font(Theme.serif(14, weight: .medium)).foregroundStyle(Theme.gold)
                                }
                                .frame(width: 28, height: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(c.name).font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.text)
                                    Text(Contacts.short(c.address)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 6).padding(.horizontal, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 240)
            if Contacts.onlySaved {
                Text("New addresses are added in Settings › Address book, with your Zecky code and Touch ID.")
                    .font(Theme.text(11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else if adding {
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                TextField("Zcash address", text: $address).textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                if let note { Text(note).font(Theme.text(11)).foregroundStyle(Theme.red) }
                HStack {
                    Button("Cancel") { adding = false; note = nil }
                    Spacer()
                    Button("Save and use") {
                        do {
                            try Contacts.add(name: name, address: address)
                            pick(address.trimmingCharacters(in: .whitespacesAndNewlines))
                        } catch { note = String(describing: error) }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            } else {
                Button { adding = true } label: {
                    Label("Add a new address", systemImage: "plus.circle").font(Theme.text(12, weight: .medium))
                }
                .buttonStyle(.plain).foregroundStyle(Theme.gold)
            }
        }
        .padding(16)
        .frame(width: 340)
    }
}

private extension Optional where Wrapped == String {
    var orEmpty: String { self ?? "" }
}

/// Pick several saved names at once, for the batch screen.
struct MultiBookPicker: View {
    let add: ([Contacts.Contact]) -> Void
    @State private var picked: Set<String> = []
    private let contacts = Contacts.all

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ADDRESS BOOK").font(Theme.text(11, weight: .semibold)).tracking(1.8).foregroundStyle(Theme.gold)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(contacts) { c in
                        Toggle(isOn: Binding(get: { picked.contains(c.address) },
                                             set: { on in if on { picked.insert(c.address) } else { picked.remove(c.address) } })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(c.name).font(Theme.text(13, weight: .medium))
                                Text(Contacts.short(c.address)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: 260)
            HStack {
                Button(picked.count == contacts.count ? "None" : "All") {
                    picked = picked.count == contacts.count ? [] : Set(contacts.map(\.address))
                }
                Spacer()
                Button("Add \(picked.count)") { add(contacts.filter { picked.contains($0.address) }) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(picked.isEmpty)
            }
        }
        .padding(16).frame(width: 320)
    }
}
