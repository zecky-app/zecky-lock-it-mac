import SwiftUI

/// Restore from 24 words plus a birthday block or month.
struct RestoreView: View {
    @ObservedObject var model: AppModel
    @State private var phrase = ""
    @State private var useBlock = false
    @State private var block = ""
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var month = 0 // 0 = not sure
    @State private var working = false
    /// Fewer than 24 words: ask first. Zcash wallets use 24, so 12 or 18
    /// usually means a phrase from another coin (self-audit K4).
    @State private var confirmShort = false
    /// "Does this wallet have a 25th word?" No, typed, or read from a YubiKey.
    @State private var choice = NewWalletView.Choice.none
    @State private var word = ""
    @State private var fromKey: KeyWordDevice.Registered?
    private var hasWord: Bool { choice != .none }

    private var wordCount: Int { Mnemonic.normalize(phrase).split(separator: " ").count }

    private let years = Array((2018...Calendar.current.component(.year, from: Date())).reversed())
    private let months = ["Not sure"] + Calendar(identifier: .gregorian).monthSymbols

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Restore a wallet").font(Theme.serif(26, weight: .medium))
            Text("Type or paste your 24 words, separated by spaces.").foregroundStyle(Theme.muted)
            TextEditor(text: $phrase)
                .font(.system(size: 14, design: .monospaced))
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .frame(height: 110)
            HStack {
                Text("If you pasted your words, copy something else afterwards: the clipboard keeps them, and Universal Clipboard can pass them to your other Apple devices.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if wordCount > 0 {
                    Text("\(wordCount) words").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(wordCount == 24 ? Theme.green : Theme.muted)
                }
            }

            Text("When was the wallet made?").font(.system(size: 14, weight: .semibold))
            if useBlock {
                TextField("Birthday block", text: $block).textFieldStyle(.roundedBorder).frame(width: 220)
                Text("The birthday block, as written under your words.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            } else {
                HStack {
                    Picker("Year", selection: $year) { ForEach(years, id: \.self) { Text(String($0)).tag($0) } }.frame(width: 160)
                    Picker("Month", selection: $month) { ForEach(0..<months.count, id: \.self) { Text(months[$0]).tag($0) } }.frame(width: 220)
                }
                Text("It makes syncing much faster. If you are not sure of the month, Zecky starts at the beginning of the year.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            Button(useBlock ? "Pick a date instead" : "Enter a block height instead") { useBlock.toggle() }
                .buttonStyle(.link)

            Text("Does this wallet have a 25th word?").font(.system(size: 14, weight: .semibold))
            Picker("", selection: $choice) {
                Text("No").tag(NewWalletView.Choice.none)
                Text("Yes, type it").tag(NewWalletView.Choice.typed)
                Text("Yes, on my YubiKey").tag(NewWalletView.Choice.yubiKey)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 420)
            .onChange(of: choice) { _ in word = ""; fromKey = nil }
            if choice == .typed {
                TwentyFifthWordField(word: $word, again: nil)
                Text("Exactly as written: capitals and spaces count. A different 25th word, or none, opens a different, empty wallet.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if choice == .yubiKey {
                YubiKeyWordReader(word: $word, registered: $fromKey)
            }

            if let message = model.message { Text(message).foregroundStyle(Theme.red) }
            Spacer()
            HStack {
                QuietButton(title: "Back") { model.message = nil; model.screen = .welcome }.frame(width: 140)
                Spacer()
                PrimaryButton(title: working ? "Restoring…" : "Restore", enabled: !working && !phrase.isEmpty) {
                    if [12, 15, 18, 21].contains(wordCount) { confirmShort = true } else { Task { await submit() } }
                }
                .frame(width: 180)
            }
        }
        .padding(32)
        .hiddenFromCapture()
        .alert("Zcash wallets use 24 words", isPresented: $confirmShort) {
            Button("Check my words", role: .cancel) {}
            Button("Restore anyway") { Task { await submit() } }
        } message: {
            Text("This phrase has \(wordCount) words. A phrase from another coin restores an empty Zcash wallet. Restore only if you are sure these are your Zcash words.")
        }
    }

    private func submit() async {
        model.message = nil
        if choice == .yubiKey && word.isEmpty { model.message = "Read the 25th word from the YubiKey first."; return }
        if hasWord, let problem = TwentyFifthWord.problem(word) { model.message = problem.description; return }
        working = true
        defer { working = false }
        var birthday = Birthday.earliest
        if useBlock {
            let digits = block.filter { !" ,.'’".contains($0) }
            if !digits.isEmpty {
                guard let parsed = Int(digits), parsed >= Birthday.earliest else {
                    model.message = "The block height must be a whole number of \(Birthday.earliest) or higher. Leave it empty if you are unsure."
                    return
                }
                birthday = parsed
            }
        } else {
            let tip = (try? await ChainTip.latest()) ?? Birthday.estimatedTip()
            birthday = Birthday.estimate(year: year, month: max(month, 1), tip: tip)
        }
        model.restore(phrase: phrase, birthday: birthday, passphrase: hasWord ? word : nil)
        if var key = fromKey, model.message == nil { key.walletName = "Main wallet"; KeyWordKeys.add(key) }
    }
}

/// The 25th word entry: dots by default, an eye to check it, never pasted
/// from or copied to the clipboard by Lock it. `again`: a second entry to
/// type the same word twice (new wallets).
struct TwentyFifthWordField: View {
    @Binding var word: String
    var again: Binding<String>?
    @State private var visible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                field("25th word", text: $word)
                Button { visible.toggle() } label: {
                    Image(systemName: visible ? "eye.slash" : "eye").foregroundStyle(Theme.gold)
                }
                .buttonStyle(.plain)
                .help(visible ? "Hide the 25th word" : "Show the 25th word")
            }
            if let again { field("The same 25th word again", text: again).padding(.trailing, 26) }
        }
        .frame(width: 360)
    }

    @ViewBuilder private func field(_ title: String, text: Binding<String>) -> some View {
        if visible {
            TextField(title, text: text).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .font(.system(size: 14, design: .monospaced))
        } else {
            SecureField(title, text: text).textFieldStyle(.roundedBorder)
        }
    }
}

/// Before a new wallet is made: "Add a 25th word?" Off by default.
/// Three answers: none; typed by you; made by Lock it and kept on a YubiKey
/// (docs/passphrase.md). With a YubiKey the order is: make the word, write
/// it down and prove it, store it on the key and read it back, then make
/// the wallet. A failed wallet step can be tried again without the key.
struct NewWalletView: View {
    @ObservedObject var model: AppModel
    enum Choice: Hashable { case none, typed, yubiKey }
    @State private var choice = Choice.none
    @State private var word = ""
    @State private var again = ""
    @State private var understood = false

    // With a YubiKey: the made word, and whether it is on the key.
    @State private var made: String?
    @State private var stored = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add a 25th word?").font(Theme.serif(26, weight: .medium))
            Text("Optional. Your wallet gets 24 words to write down. With a 25th word, those 24 words alone open an empty wallet: the real one needs both.")
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Picker("", selection: $choice) {
                Text("No, just 24 words").tag(Choice.none)
                Text("Yes, type my own").tag(Choice.typed)
                Text("Yes, with a YubiKey").tag(Choice.yubiKey)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 480)
            .disabled(stored)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch choice {
                    case .none: EmptyView()
                    case .typed: typed
                    case .yubiKey: YubiKeyWordSteps(made: $made, stored: $stored, walletName: "Main wallet")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.visible)
            if let message = model.message { Text(message).foregroundStyle(Theme.red) }
            HStack {
                QuietButton(title: "Back") { model.message = nil; model.screen = .welcome }.frame(width: 140)
                Spacer()
                PrimaryButton(title: createTitle, enabled: canCreate) {
                    model.message = nil
                    switch choice {
                    case .none: Task { await model.create(passphrase: nil) }
                    case .typed:
                        if let problem = TwentyFifthWord.problem(word, again: again) { model.message = problem.description; return }
                        Task { await model.create(passphrase: word) }
                    case .yubiKey:
                        guard stored, let made else { return }
                        Task { await model.create(passphrase: made) }
                    }
                }
                .frame(width: 240)
            }
        }
        .padding(32)
        .hiddenFromCapture()
    }

    private var createTitle: String {
        if model.busy { return "Creating…" }
        switch choice {
        case .none: return "Create the wallet"
        case .typed: return "Create with a 25th word"
        case .yubiKey: return "Create the wallet"
        }
    }

    private var canCreate: Bool {
        guard !model.busy else { return false }
        switch choice {
        case .none: return true
        case .typed: return understood
        case .yubiKey: return stored
        }
    }

    @ViewBuilder private var typed: some View {
        Text("Lose the 25th word and the Zcash in this wallet is gone. Nobody can recover it, not even Zecky. Write it on a different paper than your 24 words and keep it in a different place.")
            .font(.system(size: 13)).foregroundStyle(Theme.gold)
            .fixedSize(horizontal: false, vertical: true)
        TwentyFifthWordField(word: $word, again: $again)
        Text(TwentyFifthWord.hint(word) + (word.isEmpty ? "" : " Capitals and spaces count."))
            .font(.system(size: 12)).foregroundStyle(Theme.muted)
        Toggle("I understand: without the 25th word this wallet cannot be opened.", isOn: $understood)
            .font(.system(size: 13))
    }
}

/// The 25th word made by Lock it and kept on a YubiKey, in three steps:
/// write the 6 words on paper, prove it (words 2 and 5), store them on the
/// key and read them back. `stored` turns true only after the read-back
/// matched. Used for the first wallet and for a new wallet on the key ring.
struct YubiKeyWordSteps: View {
    @Binding var made: String?
    @Binding var stored: Bool
    let walletName: String
    @State private var check2 = ""
    @State private var check5 = ""
    @State private var pin = ""
    @State private var showPin = false
    @State private var storing = false
    @State private var keyProblem: String?

    private var words: [String] { made?.split(separator: " ").map(String.init) ?? [] }
    private var paperChecked: Bool {
        words.count == 6 && check2.trimmingCharacters(in: .whitespaces).lowercased() == words[1]
            && check5.trimmingCharacters(in: .whitespaces).lowercased() == words[4]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Lock it makes the 25th word for you: 6 words. A locked copy goes on your YubiKey, behind its PIN. You also write the 6 words on paper, so the wallet opens without the key too, in Lock it or another wallet.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if made == nil {
                SecondaryButton(title: "Make the 25th word") {
                    do { made = try KeyWordFormat.makeWord() } catch { keyProblem = String(describing: error) }
                }
                .frame(width: 220)
            } else {
                step(1, "Write these 6 words on paper")
                sixWords
                Text("Write them by hand; don't take a photo. Use a different paper than your 24 words and keep it in a different place. Lose the key and this paper, and the Zcash in this wallet is gone.")
                    .font(.system(size: 12)).foregroundStyle(Theme.gold)
                    .fixedSize(horizontal: false, vertical: true)
                step(2, "Check your paper")
                HStack(spacing: 10) {
                    TextField("Word 2", text: $check2).textFieldStyle(.roundedBorder).autocorrectionDisabled().frame(width: 160)
                    TextField("Word 5", text: $check5).textFieldStyle(.roundedBorder).autocorrectionDisabled().frame(width: 160)
                    if paperChecked { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.gold) }
                }
                .disabled(stored)
                if paperChecked { keyStep }
            }
            if let keyProblem { Text(keyProblem).font(.system(size: 12)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func step(_ n: Int, _ title: String) -> some View {
        Text("\(n). \(title)").font(Theme.text(13, weight: .semibold)).foregroundStyle(Theme.text)
    }

    private var sixWords: some View {
        HStack(alignment: .top, spacing: 28) {
            ForEach(0..<2, id: \.self) { col in
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<3, id: \.self) { row in
                        let i = col * 3 + row
                        HStack(spacing: 8) {
                            Text("\(i + 1)").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 16, alignment: .trailing)
                            Text(words.indices.contains(i) ? words[i] : "").font(.system(size: 15, weight: .medium, design: .monospaced))
                                .textSelection(.disabled)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.gold.opacity(0.5)))
    }

    @ViewBuilder private var keyStep: some View {
        step(3, "Put it on your YubiKey")
        if stored {
            Label("Stored on the key and read back: it matches.", systemImage: "checkmark.seal.fill")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.gold)
        } else {
            Text("Plug in one YubiKey with a PIN. Type its PIN, then touch the key twice when it blinks.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Group {
                    if showPin { TextField("The key's PIN", text: $pin).autocorrectionDisabled().font(.system(size: 14, design: .monospaced)) }
                    else { SecureField("The key's PIN", text: $pin) }
                }
                .textFieldStyle(.roundedBorder).frame(width: 240)
                Button { showPin.toggle() } label: {
                    Image(systemName: showPin ? "eye.slash" : "eye").foregroundStyle(Theme.gold)
                }
                .buttonStyle(.plain)
                .help(showPin ? "Hide the PIN" : "Show the PIN")
            }
            SecondaryButton(title: storing ? "Touch the key when it blinks…" : "Store on the YubiKey") { Task { await store() } }
                .frame(width: 260).disabled(storing || pin.isEmpty)
        }
    }

    private func store() async {
        guard let made else { return }
        storing = true; keyProblem = nil
        defer { storing = false }
        do {
            var registered = try await KeyWordDevice.store(made, pin: pin)
            registered.walletName = walletName
            KeyWordKeys.add(registered)
            pin = ""; showPin = false
            stored = true
        } catch { keyProblem = String(describing: error) }
    }
}

/// The 25th word under the 24 words, apart: in the backup and in Settings.
struct TwentyFifthWordCard: View {
    let word: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("25th word").font(Theme.text(12, weight: .semibold)).foregroundStyle(Theme.gold)
            Text(word).font(.system(size: 15, weight: .medium, design: .monospaced))
                .textSelection(.disabled)
            Text("On a different paper than the 24 words. Capitals and spaces count.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.gold.opacity(0.5)))
    }
}

/// Restore: the 25th word read from a YubiKey (PIN, touch once). When the
/// key holds several, each is shown by its first word and you pick the one
/// on your paper: the key stores no wallet names (docs/passphrase.md).
struct YubiKeyWordReader: View {
    @Binding var word: String
    /// The key entry the chosen word came from, for the key list in Settings.
    @Binding var registered: KeyWordDevice.Registered?
    @State private var pin = ""
    @State private var showPin = false
    @State private var reading = false
    @State private var found: [KeyWordDevice.Found] = []
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if found.isEmpty {
                Text("Plug in the YubiKey that holds this wallet's 25th word. Type its PIN, then touch the key when it blinks.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Group {
                        if showPin { TextField("The key's PIN", text: $pin).autocorrectionDisabled().font(.system(size: 14, design: .monospaced)) }
                        else { SecureField("The key's PIN", text: $pin) }
                    }
                    .textFieldStyle(.roundedBorder).frame(width: 240)
                    Button { showPin.toggle() } label: {
                        Image(systemName: showPin ? "eye.slash" : "eye").foregroundStyle(Theme.gold)
                    }
                    .buttonStyle(.plain)
                    .help(showPin ? "Hide the PIN" : "Show the PIN")
                }
                SecondaryButton(title: reading ? "Touch the key when it blinks…" : "Read from the YubiKey") { Task { await read() } }
                    .frame(width: 260).disabled(reading || pin.isEmpty)
            } else if found.count == 1 {
                Label("Read from the key: the 25th word starting with \u{201C}\(first(found[0].word))\u{201D}.", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.gold)
            } else {
                Text("This key holds \(found.count) 25th words. Pick the one on your paper:")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                ForEach(found.indices, id: \.self) { i in
                    Button { choose(found[i]) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: word == found[i].word ? "largecircle.fill.circle" : "circle").foregroundStyle(Theme.gold)
                            Text("Starts with \u{201C}\(first(found[i].word))\u{201D}").font(.system(size: 13))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true) }
        }
        .onDisappear { pin = ""; found = [] }
    }

    private func first(_ w: String) -> String { String(w.split(separator: " ").first ?? "") + " …" }

    private func choose(_ f: KeyWordDevice.Found) { word = f.word; registered = f.registered }

    private func read() async {
        reading = true; problem = nil
        defer { reading = false }
        do {
            let list = try await KeyWordDevice.read(pin: pin)
            pin = ""; showPin = false
            found = list
            if list.count == 1 { choose(list[0]) } else { word = ""; registered = nil }
        } catch { problem = String(describing: error) }
    }
}
