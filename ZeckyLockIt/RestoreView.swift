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
    /// "Does this wallet have a 25th word?"
    @State private var hasWord = false
    @State private var word = ""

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
            Picker("", selection: $hasWord) {
                Text("No").tag(false)
                Text("Yes, type it").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 260)
            if hasWord {
                TwentyFifthWordField(word: $word, again: nil)
                Text("Exactly as written: capitals and spaces count. A different 25th word, or none, opens a different, empty wallet.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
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
struct NewWalletView: View {
    @ObservedObject var model: AppModel
    @State private var adding = false
    @State private var word = ""
    @State private var again = ""
    @State private var understood = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add a 25th word?").font(Theme.serif(26, weight: .medium))
            Text("Optional. Your wallet gets 24 words to write down. With a 25th word, those 24 words alone open an empty wallet: the real one needs both.")
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Picker("", selection: $adding) {
                Text("No, just 24 words").tag(false)
                Text("Yes, type my own").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 320)
            if adding {
                Text("Lose the 25th word and the Zcash in this wallet is gone. Nobody can recover it, not even Zecky. Write it on a different paper than your 24 words and keep it in a different place.")
                    .font(.system(size: 13)).foregroundStyle(Theme.gold)
                    .fixedSize(horizontal: false, vertical: true)
                TwentyFifthWordField(word: $word, again: $again)
                Text(TwentyFifthWord.hint(word) + (word.isEmpty ? "" : " Capitals and spaces count."))
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                Toggle("I understand: without the 25th word this wallet cannot be opened.", isOn: $understood)
                    .font(.system(size: 13))
            }
            if let message = model.message { Text(message).foregroundStyle(Theme.red) }
            Spacer()
            HStack {
                QuietButton(title: "Back") { model.message = nil; model.screen = .welcome }.frame(width: 140)
                Spacer()
                PrimaryButton(title: model.busy ? "Creating…" : (adding ? "Create with a 25th word" : "Create the wallet"),
                              enabled: !model.busy && (!adding || understood)) {
                    model.message = nil
                    if adding, let problem = TwentyFifthWord.problem(word, again: again) { model.message = problem.description; return }
                    let chosen = adding ? word : nil
                    Task { await model.create(passphrase: chosen) }
                }
                .frame(width: 240)
            }
        }
        .padding(32)
        .hiddenFromCapture()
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
