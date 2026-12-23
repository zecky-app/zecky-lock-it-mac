import SwiftUI
import ZcashLightClientKit

/// Adds a wallet with its own 24 words to the key ring on this Mac: new, or
/// restored from words. Opened only while the main lock is open; its words
/// are sealed with the main lock (see KeyRingVault).
struct AddWalletSheet: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: WalletEngine
    let kind: AppModel.Adding
    let onClose: () -> Void

    @State private var name = ""
    @State private var words: [String] = []
    @State private var restoreText = ""
    @State private var year = Calendar.current.component(.year, from: Date())
    /// Restore: the birthday block typed instead of a year, as on the first
    /// restore screen.
    @State private var useBlock = false
    @State private var block = ""
    /// "I wrote them down" pressed: the three-word check is shown.
    @State private var checking = false
    /// The three words were typed back correctly.
    @State private var checked = false
    @State private var working = false
    @State private var problem: String?
    /// Restore: "Does this wallet have a 25th word?" No, typed, or from a YubiKey.
    @State private var restoreChoice = NewWalletView.Choice.none
    @State private var fromKey: KeyWordDevice.Registered?
    private var hasWord: Bool { restoreChoice != .none }
    @State private var word = ""
    /// New: "Add a 25th word?" None, typed, or made by Lock it on a YubiKey.
    @State private var choice = NewWalletView.Choice.none
    @State private var again = ""
    @State private var understood = false
    @State private var made: String?
    @State private var stored = false

    private var isNew: Bool { kind == .new }

    var body: some View {
        SheetScaffold(title: isNew ? "New wallet" : "Restore a wallet",
                      subtitle: isNew
                        ? "A second wallet on this Mac, with its own 24 words, behind the same lock."
                        : "Bring in a wallet from its 24 words. It sits behind the same lock.",
                      closeLabel: "Cancel", width: 600, height: 700, onClose: onClose) {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Name, e.g. Savings or Daily", text: $name)
                    .textFieldStyle(.roundedBorder)

                ScrollView {
                    Group { if isNew { newWords } else { restoreForm } }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6)
                }
                .scrollIndicators(.visible)

                if let problem {
                    Text(problem).font(Theme.text(12)).foregroundStyle(Theme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                PrimaryButton(title: working ? "Adding…" : (isNew ? "Add to the key ring" : "Restore to the key ring"),
                              enabled: canAdd && !working) {
                    Task { await add() }
                }
            }
        }
        .hiddenFromCapture()
        .task {
            if isNew && words.isEmpty {
                do {
                    words = try Mnemonic.phrase(from: Entropy.secure(32)).split(separator: " ").map(String.init)
                } catch {
                    // Never a weaker fallback: no words, and the reason.
                    problem = String(describing: error)
                }
            }
        }
        .onDisappear { words = []; restoreText = ""; word = ""; again = ""; made = nil }
    }

    // MARK: New

    private var newWords: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Write these 24 words on paper, in order. They are the only way back to this wallet.")
                .font(Theme.text(13)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if checked {
                Label("The 24 words are written down and checked.", systemImage: "checkmark.seal.fill")
                    .font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.green)
                newTwentyFifth
            } else if checking {
                WordCheck(words: words, onShowAgain: { checking = false }, onPassed: { checked = true })
            } else {
                HoldToReveal {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                            HStack(spacing: 6) {
                                Text("\(index + 1)").font(Theme.text(11)).foregroundStyle(Theme.muted).frame(width: 18, alignment: .trailing)
                                Text(word).font(Theme.text(13, weight: .medium))
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).frame(height: 28)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line, lineWidth: 1))
                        }
                    }
                }
                HStack {
                    Spacer()
                    SecondaryButton(title: "I wrote the 24 words down") { checking = true }
                        .frame(width: 240)
                        .disabled(words.count != 24)
                }
            }
        }
    }

    /// The same three answers as for the first wallet. Off by default.
    @ViewBuilder private var newTwentyFifth: some View {
        Text("Add a 25th word?").font(Theme.text(13, weight: .semibold)).padding(.top, 4)
        Picker("", selection: $choice) {
            Text("No").tag(NewWalletView.Choice.none)
            Text("Yes, type my own").tag(NewWalletView.Choice.typed)
            Text("Yes, with a YubiKey").tag(NewWalletView.Choice.yubiKey)
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 420)
        .disabled(stored)
        switch choice {
        case .none: EmptyView()
        case .typed:
            Text("Lose the 25th word and the Zcash in this wallet is gone. Nobody can recover it, not even Zecky. Write it on a different paper than your 24 words.")
                .font(Theme.text(12)).foregroundStyle(Theme.gold)
                .fixedSize(horizontal: false, vertical: true)
            TwentyFifthWordField(word: $word, again: $again)
            Toggle("I understand: without the 25th word this wallet cannot be opened.", isOn: $understood)
                .font(Theme.text(12))
        case .yubiKey:
            YubiKeyWordSteps(made: $made, stored: $stored, walletName: trimmedName.isEmpty ? "New wallet" : trimmedName)
        }
    }

    // MARK: Restore

    private var restoreForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The 24 words, separated by spaces.")
                .font(Theme.text(13)).foregroundStyle(Theme.muted)
            TextEditor(text: $restoreText)
                .font(Theme.text(14))
                .frame(height: 110)
                .padding(6)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 1))
            Text("\(restoreWords.count) of 24 words")
                .font(Theme.text(12)).foregroundStyle(restoreWords.count == 24 ? Theme.green : Theme.muted)
            if useBlock {
                HStack {
                    Text("Birthday block").font(Theme.text(13))
                    TextField("e.g. 3,701,578", text: $block).textFieldStyle(.roundedBorder).frame(width: 160)
                }
                Text("As written under your words. Lock it checks every block from there again, for all wallets on this Mac.")
                    .font(Theme.text(11)).foregroundStyle(Theme.muted)
            } else {
                HStack {
                    Text("First used in").font(Theme.text(13))
                    Stepper("\(String(year))", value: $year, in: 2018...Calendar.current.component(.year, from: Date()))
                        .font(Theme.text(13, weight: .medium))
                }
                Text("An earlier year finds everything but takes longer: Lock it then checks every block from that year again, for all wallets on this Mac. Their Zcash stays safe meanwhile.")
                    .font(Theme.text(11)).foregroundStyle(Theme.muted)
            }
            Button(useBlock ? "Pick a year instead" : "Enter the birthday block instead") { useBlock.toggle() }
                .buttonStyle(.link).font(Theme.text(12))
            Text("Does this wallet have a 25th word?").font(Theme.text(13, weight: .semibold)).padding(.top, 4)
            Picker("", selection: $restoreChoice) {
                Text("No").tag(NewWalletView.Choice.none)
                Text("Yes, type it").tag(NewWalletView.Choice.typed)
                Text("Yes, on my YubiKey").tag(NewWalletView.Choice.yubiKey)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 420)
            .onChange(of: restoreChoice) { _ in word = ""; fromKey = nil }
            if restoreChoice == .yubiKey {
                YubiKeyWordReader(word: $word, registered: $fromKey)
            }
            if restoreChoice == .typed {
                TwentyFifthWordField(word: $word, again: nil)
                Text("Exactly as written: capitals and spaces count. A different 25th word, or none, opens a different, empty wallet.")
                    .font(Theme.text(11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var restoreWords: [String] {
        restoreText.lowercased().split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "," }).map(String.init)
    }

    // MARK: Add

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canAdd: Bool {
        guard !trimmedName.isEmpty else { return false }
        guard isNew else { return restoreWords.count == 24 }
        guard checked && words.count == 24 else { return false }
        switch choice {
        case .none: return true
        case .typed: return understood
        case .yubiKey: return stored && made != nil
        }
    }

    private func add() async {
        working = true
        problem = nil
        defer { working = false }
        guard let main = model.openedPhrase else {
            problem = "The lock closed. Open it again to add a wallet."
            return
        }
        do {
            let phrase: String
            let birthday: Int
            let passphrase: String?
            if isNew {
                switch choice {
                case .none: passphrase = nil
                case .typed: passphrase = word
                case .yubiKey: passphrase = stored ? made : nil
                }
                if choice == .typed, let wordProblem = TwentyFifthWord.problem(word, again: again) { problem = wordProblem.description; return }
                if choice == .yubiKey && passphrase == nil { problem = "The 25th word is not on the key yet."; return }
            } else {
                if restoreChoice == .yubiKey && word.isEmpty { problem = "Read the 25th word from the YubiKey first."; return }
                passphrase = hasWord ? word : nil
            }
            if let passphrase, let wordProblem = TwentyFifthWord.problem(passphrase) { problem = wordProblem.description; return }
            if isNew {
                phrase = words.joined(separator: " ")
                // Today's block, as the running engine knows it. Adding a wallet
                // makes the engine check every block from its start again for
                // all wallets, so a new wallet must start at today's block.
                if engine.networkHeight > 0 {
                    birthday = engine.networkHeight
                } else {
                    birthday = (try? await ChainTip.latest()) ?? Birthday.estimatedTip()
                }
            } else {
                let joined = restoreWords.joined(separator: " ")
                try Mnemonic.validate(joined)
                phrase = Mnemonic.normalize(joined)
                if useBlock {
                    // The chain's height as known; without the network, a rough
                    // one with room, so a correct birthday is never refused.
                    let tip = engine.networkHeight > 0 ? engine.networkHeight
                        : ((try? await ChainTip.latest()) ?? Birthday.estimatedTip() + 5_000)
                    guard let typed = Birthday.typed(block, tip: tip) else {
                        problem = "The birthday block must be a whole number from \(Birthday.earliest) up to today's block. Or pick a year instead."
                        return
                    }
                    birthday = typed
                } else {
                    let tip = (try? await ChainTip.latest()) ?? Birthday.estimatedTip()
                    birthday = max(Birthday.earliest, Birthday.estimate(year: year, month: 1, tip: tip))
                }
            }
            // The same words with a 25th word are another wallet.
            if phrase == main && passphrase == nil { throw AddError.sameAsMain }
            let id = try await engine.addMacWallet(name: trimmedName, phrase: phrase, passphrase: passphrase, birthday: birthday)
            do {
                try KeyRingVault.add(id: id, name: trimmedName, phrase: phrase, passphrase: passphrase, birthday: birthday, mainPhrase: main)
            } catch {
                try? await engine.removeWallet(id)
                throw error
            }
            if !isNew, var key = fromKey { key.walletName = trimmedName; KeyWordKeys.add(key) }
            LockLog.add(.keys, "Wallet \"\(trimmedName)\" added to the key ring")
            model.selectedWallet = id
            onClose()
        } catch let failure as Mnemonic.Failure {
            problem = failure.description
        } catch {
            problem = String(describing: error)
        }
    }

    enum AddError: Error, CustomStringConvertible {
        case sameAsMain
        var description: String { "These are the words of your main wallet. It is already on the key ring." }
    }
}

/// Erasing one wallet: which one, what it holds, and what happens, before
/// anything is removed. Erase stays off until its name is typed.
struct EraseWalletSheet: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: WalletEngine
    let onClose: () -> Void

    @State private var typed = ""
    @State private var secret = ""
    /// Erase everything: the Go Max node's checked chain goes too, unless unticked.
    @State private var removeNode = true
    @State private var address: String?
    @State private var working = false
    @State private var problem: String?

    private var id: AccountUUID? { model.selectedWallet }
    private var kind: AppModel.EraseKind { model.eraseKind(id) }

    private var account: Account? {
        guard let id else { return engine.leadWallet }
        return (engine.macWallets + engine.sealedWallets + engine.watchWallets).first { $0.id == id } ?? (engine.leadWallet?.id == id ? engine.leadWallet : nil)
    }

    private var name: String { account.map { WalletNames.display($0, lead: $0.id == engine.leadWallet?.id) } ?? "This wallet" }

    private var balance: Int64 {
        guard let account else { return 0 }
        if account.id == engine.leadWallet?.id { return engine.total }
        return engine.signerBalances[account.id]?.total ?? 0
    }

    /// The code (or Lock it password) for every kind of erase, checked
    /// before anything is removed (audit WP1-01).
    private var needsSecret: Bool { WalletVault.needsSecret }
    private var isHandOver: Bool { if case .handOver = kind { return true }; return false }

    private var confirmed: Bool {
        typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name.lowercased()
            && (!needsSecret || !secret.isEmpty)
    }

    var body: some View {
        SheetScaffold(title: "Erase \(name)?", subtitle: "Check that this is the right wallet.",
                      closeLabel: "Cancel", width: 560, height: 600, onClose: onClose) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    line("Wallet", name)
                    line("Balance", model.amountsHidden ? "••••" : Amount.text(balance, model.unit))
                    line("Address", address.map { String($0.prefix(14)) + "…" } ?? "…", last: true)
                }
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))

                Text(explanation)
                    .font(Theme.text(13)).foregroundStyle(balance > 0 ? Theme.gold : Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if needsSecret {
                    SecureField(WalletVault.usesPassword ? "Your Lock it password" : "Your Zecky code", text: $secret)
                        .textFieldStyle(.roundedBorder)
                    if isHandOver {
                        Text("The lock passes to the next wallet with the same code.")
                            .font(Theme.text(11)).foregroundStyle(Theme.muted)
                    }
                }
                if isEverything && GoMaxNode.shared.hasData {
                    Toggle(isOn: $removeNode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Also remove my Go Max node").font(Theme.text(13, weight: .medium))
                            Text("Its blocks are public chain data, nothing of your wallet. Kept, Go Max picks up where it was when you switch it on again; removed, its first check takes hours again. Its onion address, logs and settings go either way.")
                                .font(Theme.text(11)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                Text("Type \(name) to confirm").font(Theme.text(12, weight: .medium))
                TextField(name, text: $typed).textFieldStyle(.roundedBorder).autocorrectionDisabled()

                if let problem {
                    Text(problem).font(Theme.text(12)).foregroundStyle(Theme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                HStack {
                    Spacer()
                    Button { Task { await erase() } } label: {
                        Text(working ? "Erasing…" : (isEverything ? "Erase everything" : "Erase \(name)"))
                            .font(Theme.text(13, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 18).frame(height: 36)
                            .background(Theme.red.opacity(confirmed && !working ? 1 : 0.35), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!confirmed || working)
                }
            }
        }
        .task {
            guard let account, let sdk = engine.sdk else { return }
            address = try? await sdk.getUnifiedAddress(accountUUID: account.id).stringEncoded
        }
        .onDisappear { secret = ""; typed = "" }
    }

    private var isEverything: Bool { if case .everything = kind { return true }; return false }

    private var explanation: String {
        let money = balance > 0 ? " It still holds Zcash: without its 24 words on paper, that Zcash cannot be recovered." : ""
        switch kind {
        case .sealed:
            return "This wallet is removed from Lock it. Its keys and Zcash stay on your signing device; you can pair it again at any time."
        case .macWallet:
            return "Its 24 words are deleted from this Mac. The other wallets stay as they are." + money
        case .handOver(let next):
            return "Its 24 words are deleted from this Mac, and the lock passes to \(WalletNames.display(next, lead: false)). Your code, keys, time lock and settings stay. The other wallets stay as they are." + money
        case .everything:
            return "This is the last wallet with words on this Mac, so everything is erased: its words, every paired signing device, the address book and the settings. Lock it starts fresh." + money
                + (GoMaxNode.shared.hasData ? " Your Go Max node too, unless you untick it below." : "")
        }
    }

    private func erase() async {
        working = true
        problem = nil
        defer { working = false }
        do {
            try await model.eraseWallet(id, secret: needsSecret ? secret : nil,
                                        keepNodeChain: isEverything && GoMaxNode.shared.hasData && !removeNode)
        } catch WalletVault.Failure.cancelled {
            problem = "Not confirmed, so nothing was erased."
        } catch {
            problem = "Stopped, nothing was erased: \(error)"
        }
    }

    private func line(_ label: String, _ value: String, last: Bool = false) -> some View {
        HStack {
            Text(label).font(Theme.text(13)).foregroundStyle(Theme.muted)
            Spacer(minLength: 12)
            Text(value).font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 14).frame(height: 40)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14) } }
    }
}
