import AVFoundation
import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prices: PriceFeed
    @ObservedObject private var goMax = GoMaxNode.shared
    let onClose: () -> Void

    /// The opened phrase, only while it is on screen.
    @State private var revealed: StoredWallet?
    private var showingPhrase: Bool { revealed != nil }
    /// A code step in place of the settings list.
    private enum CodeStep { case phrase, setUp, change, remove, erase, guarded }
    @State private var codeStep: CodeStep?
    @State private var pendingPhrase: StoredWallet?
    /// The viewing key while it is on screen, and for which wallet.
    @State private var viewKey: String?
    @State private var viewKeyNote: String?
    @State private var csvNote: String?
    @State private var probing = false
    @State private var probeResult: String?
    @State private var exportingCSV = false
    @State private var codeNote: String?
    @State private var timeLockHours = TimeLock.hours
    @State private var confirmTimeLock: Int?
    @State private var askZecky = Keys.askOpeningZecky
    @State private var askLock = Keys.askOpeningLock
    @State private var wait = Keys.wait
    /// An address-book change waiting for the owner's code and Touch ID.
    @State private var guardAction: (() -> Void)?
    @State private var guardReason = ""
    @State private var problem: String?
    @State private var confirmErase = false
    @State private var erasing = false

    @State private var serverChoice = Server.presets.firstIndex { $0.host == Server.host } ?? -1
    @State private var customServer = Server.presets.contains { $0.host == Server.host } ? (Server.ownServer ?? "") : "\(Server.host):\(Server.port)"
    @State private var serverNote: String?
    @State private var sendOverTor = TorSending.isOn
    /// Asked before Tor sending goes off while a payment waits for Tor.
    @State private var confirmTorOff = false

    var body: some View {
        SheetScaffold(title: sheetTitle,
                      subtitle: sheetSubtitle,
                      closeLabel: showingPhrase ? "Hide" : (codeStep != nil || page != nil ? "Back" : "Done"),
                      height: 740,
                      onClose: { if showingPhrase { revealed = nil } else if codeStep != nil { codeStep = nil } else if keyPage != nil { keyPage = nil } else if let open = page { withAnimation(.easeOut(duration: 0.2)) { page = (open == .how && howFromGoMax) ? .goMax : open.parent } } else { onClose() } }) {
            if let revealed {
                PhraseView(wallet: revealed)
            } else if let codeStep {
                codeView(codeStep)
            } else {
                ScrollView { settings.padding(.bottom, 4).padding(.trailing, 6) }
                    .scrollIndicators(.visible)
            }
        }
        // The words leave the screen as soon as Zecky is not the app in front.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            revealed = nil
        }
        .onAppear {
            if let p = model.settingsPage { page = p; model.settingsPage = nil }
            // "Show its words…" on the key ring: straight into this page's
            // own path, the only one that shows words (audit WP2-02).
            if model.showWordsOnOpen { model.showWordsOnOpen = false; Task { await showPhrase() } }
        }
        .alert(timeLockQuestion, isPresented: Binding(get: { confirmTimeLock != nil }, set: { if !$0 { confirmTimeLock = nil } })) {
            Button("Cancel", role: .cancel) { confirmTimeLock = nil }
            Button(timeLockAction) {
                if let hours = confirmTimeLock {
                    TimeLock.choose(hours)
                    timeLockHours = TimeLock.hours
                    model.timeLockChanged += 1
                }
                confirmTimeLock = nil
            }
        } message: {
            Text(timeLockMessage)
        }
        .alert("A payment is still waiting for Tor", isPresented: $confirmTorOff) {
            Button("Keep Tor on", role: .cancel) {}
            Button("Switch off anyway", role: .destructive) { Task { await guarded("send payments without Tor", { applySendOverTor(false) }) } }
        } message: {
            Text("With Tor off, Lock it's retries send that payment to the server you read from, which sees this Mac's internet address. Keep Tor on until it is sent or has expired.")
        }
        .alert("Erase everything on this Mac?", isPresented: $confirmErase) {
            Button("Cancel", role: .cancel) {}
            Button("Erase everything", role: .destructive) { Task { await erase() } }
            if GoMaxNode.shared.hasData {
                Button("Erase, but keep my Go Max node", role: .destructive) { Task { await erase(keepNodeChain: true) } }
            }
        } message: {
            Text("Every wallet's 24 words, every paired signing device, the history, address book and settings are removed from this Mac. Without the 24 words on paper, the Zcash in those wallets cannot be recovered."
                 + (GoMaxNode.shared.hasData ? " Your Go Max node goes too, unless you keep it: its blocks are public chain data, and kept, its first check does not start over." : ""))
        }
    }

    // MARK: Pages

    /// Settings is a calm list; each topic opens its own page.
    enum Page: Hashable {
        case security, keys, timeLock, phrase, viewKey, yubiKey, addressBook, business, display, network, goMax, genuineNode, how, about
        /// Business, one topic per page (build 18): calm, as Go Max.
        case severalRecipients, watchWallets, businessViewKey, bookkeeping
        /// Where Back leads: the Security pages go back to Security.
        var parent: Page? {
            switch self {
            case .keys, .timeLock, .phrase, .viewKey, .yubiKey: return .security
            case .genuineNode: return .goMax
            case .severalRecipients, .watchWallets, .businessViewKey, .bookkeeping: return .business
            default: return nil
            }
        }
    }
    @State private var page: Page? {
        didSet { if page != .how && page != .goMax { howFromGoMax = false } }
    }
    /// How Zecky works opened from Go Max: Back leads to Go Max, its chapter open.
    @State private var howFromGoMax = false

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
            switch page {
            case nil: overview
            case .security?: pageBody { securityPage }
            case .viewKey?: pageBody { viewKeyPage }
            case .yubiKey?: pageBody { YubiKeyPinCard(); YubiKeyCopiesCard() }
            case .keys?: pageBody { keysPage }
            case .timeLock?: pageBody { timeLockPage }
            case .phrase?: pageBody { phrasePage }
            case .addressBook?: pageBody { addressBookPage }
            case .business?: pageBody { businessPage }
            case .severalRecipients?: pageBody { severalRecipientsCard }
            case .watchWallets?: pageBody { watchWalletsCard }
            case .businessViewKey?: pageBody { viewKeyPage }
            case .bookkeeping?: pageBody { bookkeepingCard }
            case .display?: pageBody { displayPage }
            case .network?: pageBody { networkPage }
            case .goMax?: pageBody { GoMaxPage(node: goMax,
                                               onGenuine: { withAnimation(.easeOut(duration: 0.2)) { page = .genuineNode } },
                                               onHow: { howFromGoMax = true; withAnimation(.easeOut(duration: 0.2)) { page = .how } }) }
            case .genuineNode?: pageBody { GoMaxAttestCard() }
            case .how?: pageBody { HowItWorks(openChapter: howFromGoMax ? "Go Max" : nil) { model.sheet = nil; model.tourShown = true } }
            case .about?: pageBody { aboutPage }
            }
            }
            .id(page)
            .transition(.opacity.combined(with: .move(edge: page == nil ? .leading : .trailing)))
            if let problem { Text(problem).font(Theme.text(12)).foregroundStyle(Theme.red) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pageBody<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
    }

    private var overview: some View {
        let _ = model.timeLockChanged
        return VStack(alignment: .leading, spacing: 18) {
            // The current block and how fast blocks come, as on the iPhone.
            NetworkCard(engine: model.engine)
            // The same order as on Lock it iPhone: one list, About apart,
            // How Zecky works as a quiet link. Security holds the keys, the
            // time lock, the words, the viewing key and erasing.
            list {
                row(.network, "Network", "server.rack", Server.nodeLabel ?? Server.host)
                row(.goMax, "Go Max", "point.3.connected.trianglepath.dotted", GoMaxWords.short(goMax.phase, goMax.info))
                row(.display, "Display", "circle.lefthalf.filled", "\(model.themeMode.label) · Value \(prices.currency.short)")
                row(.security, "Security", "lock.fill", securitySummary)
                row(.addressBook, "Address book", "person.crop.circle", addressSummary)
                row(.business, "Business", "briefcase", businessSummary)
            }
            list {
                row(.about, "About", "info.circle", "Version \(version)")
            }
            Button { withAnimation(.easeOut(duration: 0.2)) { page = .how } } label: {
                Text("How Zecky works ›").font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.gold)
                    .padding(.leading, 4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @State private var camera = CameraAccess.current

    /// The camera: only on while a scan screen is open; access can be taken
    /// away in System Settings.
    private var cameraCard: some View {
        card("Camera", icon: "camera") {
            HStack {
                Text(CameraAccess.text(camera)).font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.text)
                Spacer()
                SecondaryButton(title: "Open System Settings") { NSWorkspace.shared.open(CameraAccess.settingsURL) }
                    .frame(width: 200)
            }
            Text("Lock it uses the camera only while you scan a code (pairing a signing device, a viewing key or a sealed payment); the green light shows it. You can take camera access away in System Settings at any time.")
                .font(Theme.text(12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { camera = CameraAccess.current }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in camera = CameraAccess.current }
    }

    /// Settings › Security, as on the iPhone, with the Mac's time lock.
    @ViewBuilder private var securityPage: some View {
        let _ = model.timeLockChanged
        list {
            row(.keys, "Keys to the lock", "key.fill", keysSummary)
            row(.timeLock, "Time lock", "clock", TimeLock.unreadable ? "Can't be read" : TimeLock.isOn ? TimeLock.label(TimeLock.hours) : "Off")
            row(.phrase, "Recovery phrase", "doc.text.magnifyingglass", WalletVault.kind == .secureEnclave ? "Sealed in the Secure Enclave" : "In the Keychain")
            row(.viewKey, "Viewing key", "eye", "View")
            row(.yubiKey, "YubiKey for the 25th word", "key.horizontal", KeyWordKeys.all.isEmpty ? "PIN" : "\(KeyWordKeys.all.count) on keys")
        }
        cameraCard
        eraseCard
    }

    private var securitySummary: String {
        (WalletVault.hasCode ? "Zecky code" : "Touch ID") + (SecurityKeys.hasKeys ? " + key" : "")
    }

    private var eraseCard: some View {
        Group {
            // Erase, on its own, with a red edge.
            VStack(alignment: .leading, spacing: 10) {
                Label("Erase everything", systemImage: "trash").font(Theme.text(13, weight: .semibold)).foregroundStyle(Theme.red)
                Text("Removes every wallet, its words, the history and settings from this Mac. To erase one wallet, use its menu on the key ring (two-finger click on its name). Make sure the 24 words are on paper first.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button { Task { await askErase() } } label: {
                    Text(erasing ? "Erasing…" : "Erase everything on this Mac…")
                        .font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.red)
                        .padding(.horizontal, 14).frame(height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.red.opacity(0.6)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(erasing)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.red.opacity(0.45), lineWidth: 1))
        }
    }

    /// What the chosen server can and cannot prove, in plain words.
    private var networkNote: String {
        if Server.isOnion {
            return "An onion server, reached over Tor: the server never sees this Mac's internet address, and the onion address is the server's own key, so no certificate is needed. Reading the chain over Tor is slower than a direct connection."
        }
        switch Server.nodeKind(Server.host) {
        case .homeNetwork?:
            return "Rock it on your home network, without TLS: the traffic stays inside your home. Lock it cannot check that this address is really your node. On another Wi-Fi, a stranger's device with the same numbers could answer: it cannot take anything, but it could hide or delay payments. Away from home, use Rock it's Tailscale address."
        case .tailscaleIP?:
            return "Rock it through Tailscale: the connection is encrypted by Tailscale and only reaches your tailnet. A 100.x address is a Tailscale IP; Lock it cannot prove it is your node, so only use the one Rock it shows you."
        case .thisMac?:
            return "A node on this Mac itself (Go Max, or one you started), without TLS: the traffic never leaves this Mac."
        case nil:
            return "Encrypted (TLS). The server sees this Mac's internet address, your transparent address and which of your payments Lock it looks up; never your words or your shielded Zcash. Your own node on a home or Tailscale address is used as Rock it."
        }
    }

    private var keysSummary: String {
        if Keys.unreadable { return "Can't be read · all on" }
        var parts: [String] = []
        if Keys.askOpeningZecky { parts.append("① Opening Zecky") }
        if Keys.askOpeningLock || WalletVault.hasCode { parts.append("② Opening the lock") }
        if Keys.wait > 0 { parts.append("③ \(Keys.wait) s") }
        if SecurityKeys.hasKeys { parts.append("④ Security key") }
        return parts.isEmpty ? "Touch ID once per session" : parts.joined(separator: " · ")
    }

    private var addressSummary: String {
        if Contacts.unreadable { return "Can't be read · sending stopped" }
        let n = Contacts.all.count
        let saved = n == 0 ? "None saved" : "\(n) saved"
        return Contacts.onlySaved ? saved + " · only these" : saved
    }

    /// A card of rows without a heading, as on the iPhone.
    private func list<Content: View>(@ViewBuilder _ rows: () -> Content) -> some View {
        VStack(spacing: 0) { rows() }
            // The last row's divider would show below the rounded corner.
            .padding(.bottom, -1)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased()).font(Theme.text(11, weight: .semibold)).tracking(2).foregroundStyle(Theme.gold)
                .padding(.leading, 4)
            VStack(spacing: 0) { rows() }
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
        }
    }

    private func row(_ target: Page, _ title: String, _ icon: String, _ detail: String) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { page = target } } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14)).foregroundStyle(Theme.gold).frame(width: 22)
                Text(title).font(Theme.text(14, weight: .medium)).foregroundStyle(Theme.text)
                Spacer(minLength: 12)
                Text(detail).font(Theme.text(12)).foregroundStyle(Theme.muted).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14).frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 48) }
    }

    /// Keys to the lock: an overview of the numbered keys, each with its
    /// state; a key opens its own page. Same order as on the iPhone.
    enum KeyPage: Hashable { case openingZecky, openingLock, pause, securityKey }
    @State private var keyPage: KeyPage?

    @ViewBuilder private var keysPage: some View {
        switch keyPage {
        case nil: keysOverview
        case .openingZecky?: openingZeckyPage
        case .openingLock?: openingLockPage
        case .pause?: pausePage
        case .securityKey?: securityKeyPage
        }
    }

    private var keysOverview: some View {
        let _ = model.timeLockChanged
        return VStack(alignment: .leading, spacing: 12) {
            Text("Up to four keys: you choose. Keys 1 to 3 are passed before the lock opens; the security key, 4, is touched before each payment you send.")
                .font(Theme.text(13)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                keyLink(1, "Opening Zecky", askZecky ? "Touch ID or Mac password" : "Off", on: askZecky) { keyPage = .openingZecky }
                keyLink(2, "Opening the lock", openingLockState, on: askLock || WalletVault.hasCode) { keyPage = .openingLock }
                keyLink(3, "Really open the lock?", wait == 0 ? "Don't ask" : "Wait \(wait) seconds", on: wait > 0) { keyPage = .pause }
                keyLink(4, "Security key", securityKeyState, on: SecurityKeys.hasKeys) { keyPage = .securityKey }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
            Text("Always asked, whatever you choose: showing the recovery phrase, erasing and breaking the glass. Making a key stricter needs nothing; weakening one asks you first. The time lock is its own setting under Security. The keys and the time lock apply to every wallet on this Mac.")
                .font(Theme.text(11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var openingLockState: String {
        var parts: [String] = []
        parts.append(askLock ? "Touch ID again" : "Touch ID once per session")
        if WalletVault.hasCode { parts.append("Zecky code") }
        return parts.joined(separator: " + ")
    }

    private func keyLink(_ n: Int, _ title: String, _ state: String, on: Bool, _ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Text("\(n)").font(Theme.serif(16, weight: .medium)).foregroundStyle(on ? Theme.gold : Theme.muted)
                    .frame(width: 26, height: 26)
                    .overlay(Circle().stroke((on ? Theme.gold : Theme.muted).opacity(0.5)))
                Text(title).font(Theme.text(14, weight: .medium)).foregroundStyle(Theme.text)
                Spacer(minLength: 12)
                Text(state).font(Theme.text(12)).foregroundStyle(on ? Theme.green : Theme.muted).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14).frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 52) }
    }

    private var openingZeckyPage: some View {
        card("1 · Opening Zecky", icon: "key.fill") {
            HStack(alignment: .top, spacing: 14) {
                Text("Touch ID or your Mac password when Lock it starts, and after it locked itself (sleep, screen lock, 5 minutes away). Why: your balance and history stay private on a shared or unattended Mac.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Toggle("Ask", isOn: Binding(get: { askZecky }, set: { changeAskZecky($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
        }
    }

    @ViewBuilder private var openingLockPage: some View {
        card("2 · Opening the lock", icon: "lock.open") {
            HStack(alignment: .top, spacing: 14) {
                Text("Touch ID or your Mac password again when you open the lock, even right after opening Zecky. Off: the confirmation from opening Zecky counts, once per session. Why: someone at your unlocked Mac still cannot take anything out.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Toggle("Ask", isOn: Binding(get: { askLock }, set: { changeAskLock($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
        }
        if WalletVault.canUseCode {
            card("Zecky code", icon: "lock.rotation") {
                HStack {
                    Text("Six digits on the brass dials, asked together with Touch ID. Why: anyone who knows your Mac password passes Touch ID too; the code is a secret only you know. This Mac's Secure Enclave checks it itself.")
                        .font(Theme.text(12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text(WalletVault.hasCode ? "On" : "Off")
                        .font(Theme.text(12, weight: .semibold))
                        .foregroundStyle(WalletVault.hasCode ? Theme.green : Theme.muted)
                }
                if let codeNote { Text(codeNote).font(Theme.text(12)).foregroundStyle(Theme.green) }
                HStack(spacing: 10) {
                    Spacer()
                    if WalletVault.hasCode {
                        SecondaryButton(title: "Remove code") { codeNote = nil; codeStep = .remove }.frame(width: 150)
                        SecondaryButton(title: "Change code") { codeNote = nil; codeStep = .change }.frame(width: 150)
                    } else {
                        SecondaryButton(title: "Set a Zecky code") { codeNote = nil; codeStep = .setUp }.frame(width: 190)
                    }
                }
            }
        }
    }

    private var pausePage: some View {
        card("3 · Really open the lock?", icon: "hourglass") {
            Text("A short pause with a question before the lock opens. Why: scams work by rushing you; a few seconds is often enough to notice.")
                .font(Theme.text(12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(Keys.waits, id: \.self) { w in
                    Chip(title: Keys.waitLabel(w), on: wait == w) { changeWait(w) }
                }
            }
        }
    }

    // MARK: ④ Security key

    @State private var keyNote: String?
    @State private var keyProblem: String?
    @State private var keyBusy = false
    @State private var keysVersion = 0

    private var securityKeyState: String {
        let _ = keysVersion
        let n = SecurityKeys.keys.count
        if n == 0 { return SecurityKeys.hasKeys ? "Can't read" : "Off" }
        return n == 1 ? "1 key" : "\(n) keys"
    }

    private var securityKeyPage: some View {
        let _ = keysVersion
        let keys = SecurityKeys.keys
        return card("4 · Security key", icon: "key.horizontal") {
            Text("A hardware key, such as a YubiKey, plugged into this Mac or held to it, touched before each payment you send. Why: Touch ID, your Mac password and the Zecky code all live on this Mac; a key you carry is something a thief of the Mac does not have.")
                .font(Theme.text(12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if keys.isEmpty {
                Text("No key added. Adding one asks you first.").font(Theme.text(12)).foregroundStyle(Theme.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(keys) { key in
                        HStack(spacing: 10) {
                            Image(systemName: "key.horizontal.fill").foregroundStyle(Theme.gold)
                            Text(key.role == .main ? "Security key" : "Backup key").font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.text)
                            Text("added \(key.added.formatted(date: .abbreviated, time: .omitted))").font(Theme.text(11)).foregroundStyle(Theme.muted)
                            Spacer()
                            Button("Remove") { runKey { try await SecurityKeys.remove(key.id); keyNote = "Key removed." } }
                                .buttonStyle(.plain).font(Theme.text(12)).foregroundStyle(Theme.red).disabled(keyBusy)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            if let keyNote { Text(keyNote).font(Theme.text(12)).foregroundStyle(Theme.green) }
            if let keyProblem { Text(keyProblem).font(Theme.text(12)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 10) {
                Spacer()
                if !keys.isEmpty {
                    SecondaryButton(title: "Test my key") { runKey { try await SecurityKeys.check(); keyNote = "Your key answered correctly." } }
                        .frame(width: 150).disabled(keyBusy)
                }
                SecondaryButton(title: keys.isEmpty ? "Add a security key" : "Add a backup key") { addKey(first: keys.isEmpty) }
                    .frame(width: 190).disabled(keyBusy)
            }
            if !keys.isEmpty {
                // macOS asks twice and does not say which key (3 Dec 2026:
                // the new key at the first prompt gave "No Credentials Found").
                Text("Adding a backup key: first touch a key you already added, then plug in the new key and touch it.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !keys.isEmpty {
                Divider().overlay(Theme.line)
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ask a key for the recovery phrase").font(Theme.text(13, weight: .medium))
                        Text("Showing your 24 words also needs a key. Needs a backup key first, so one lost key never locks you out.")
                            .font(Theme.text(11)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("Ask a key for the recovery phrase", isOn: Binding(
                        get: { SecurityKeys.phraseNeedsKey },
                        set: { on in runKey { try await SecurityKeys.setPhraseNeedsKey(on); keyNote = on ? "The recovery phrase now asks a key." : "The recovery phrase no longer asks a key." } }))
                        .toggleStyle(.switch).labelsHidden()
                        .disabled(keyBusy || (!SecurityKeys.phraseNeedsKey && keys.count < LockRules.phraseKeyMinKeys))
                }
                Divider().overlay(Theme.line)
                lostKeys
            }
        }
        .confirmationDialog("Remove all security keys in 48 hours?", isPresented: $confirmLostKeys) {
            Button("Start the 48 hours", role: .destructive) { startLostKeys() }
        } message: {
            Text("After 48 hours, and 48 hours of Zcash blocks, every security key is removed and sending needs only your other keys again. Any of your keys can cancel it before then. It finishes only on one of the built-in servers.")
        }
    }

    @State private var confirmLostKeys = false

    /// "Lost my keys": the only way around a key, and a slow one on purpose.
    @ViewBuilder private var lostKeys: some View {
        let _ = keysVersion
        let _ = model.engine.keysChanged
        if let removal = SecurityKeys.removal {
            let target = LockRules.removalTargetHeight(from: removal.startHeight)
            let due = removal.startedAt.addingTimeInterval(LockRules.removalSeconds)
            VStack(alignment: .leading, spacing: 6) {
                Text("Removing all security keys").font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.red)
                Text("Not before \(due.formatted(date: .abbreviated, time: .shortened)) and block \(target.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))). Until then your keys still work. Found them? Cancel with one of them.")
                    .font(Theme.text(11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    SecondaryButton(title: "Cancel the removal") { runKey { try await SecurityKeys.cancelRemoval(); keyNote = "The removal is cancelled. Your keys stay." } }
                        .frame(width: 190).disabled(keyBusy)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Lost your keys?").font(Theme.text(13, weight: .medium))
                    Text("Remove all security keys after 48 hours. Slow on purpose: someone at your Mac cannot simply take the keys away, and you have time to notice and cancel.")
                        .font(Theme.text(11)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                SecondaryButton(title: "Lost my keys") { confirmLostKeys = true }.frame(width: 150).disabled(keyBusy)
            }
        }
    }

    private func startLostKeys() {
        let height = model.engine.isCurrent ? model.engine.networkHeight : 0
        Task {
            await guarded("start removing all security keys") {
                keyNote = nil; keyProblem = nil
                do {
                    try SecurityKeys.startRemoval(syncedHeight: height)
                    keyNote = "Started. All security keys are removed after 48 hours unless you cancel."
                } catch { keyProblem = String(describing: error) }
                keysVersion += 1
            }
        }
    }

    private func addKey(first: Bool) {
        let role: SecurityKeys.Role = first ? .main : .backup
        let add = { runKey { try await SecurityKeys.add(role: role); keyNote = first ? "Key added. It is asked before each payment you send." : "Backup key added." } }
        // The first key asks the owner; more keys ask an existing key (inside add).
        if LockRules.keyAction(first ? .addFirst : .addMore, keyCount: SecurityKeys.keys.count) == .owner {
            Task { await guarded("add a security key", add) }
        } else { add() }
    }

    private func runKey(_ work: @escaping () async throws -> Void) {
        keyNote = nil; keyProblem = nil; keyBusy = true
        Task { @MainActor in
            defer { keyBusy = false; keysVersion += 1; model.timeLockChanged += 1 }
            do { try await work() }
            catch SecurityKeys.Failure.cancelled { }
            catch { keyProblem = String(describing: error) }
        }
    }

    @ViewBuilder private var timeLockPage: some View {
            card("Time lock", icon: "clock") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Opening the lock has to be asked for this long ahead. Why: for Zcash you mean to keep, a wait of days protects you against pressure and impulse. Turning it off or shorter waits as long as the current time lock. In an emergency you can break the glass. It does not stop someone who has your 24 words. It applies to every wallet on this Mac.")
                        .font(Theme.text(12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if TimeLock.unreadable {
                        Text("Lock it could not read your time lock, so it counts as on and cannot be changed here. Break the glass on the home screen to start it over.")
                            .font(Theme.text(12)).foregroundStyle(Theme.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        ForEach(TimeLock.choices, id: \.self) { hours in
                            Chip(title: TimeLock.label(hours), on: timeLockHours == hours) {
                                if hours != timeLockHours { confirmTimeLock = hours }
                            }
                        }
                    }
                    if let broken = TimeLock.lastBroken {
                        Label("Glass last broken on \(TimeLock.when(broken))", systemImage: "hammer")
                            .font(Theme.text(12)).foregroundStyle(Theme.red)
                    }
                    if let pending = TimeLock.pendingHours, let from = TimeLock.pendingFrom {
                        let _ = model.timeLockChanged
                        HStack {
                            Text("Becomes \(TimeLock.label(pending).lowercased()) on \(TimeLock.when(from)).")
                                .font(Theme.text(12)).foregroundStyle(Theme.gold)
                            Spacer()
                            Button("Keep \(TimeLock.label(timeLockHours).lowercased())") {
                                TimeLock.cancelChange()
                                model.timeLockChanged += 1
                            }
                            .buttonStyle(.plain).font(Theme.text(12)).foregroundStyle(Theme.muted).underline()
                        }
                    }
                }
            }

    }

    @ViewBuilder private var phrasePage: some View {
            card("Recovery phrase", icon: "doc.text.magnifyingglass") {
                if model.isWatchSelected {
                    Text("\(walletWords) is watch only: Lock it has only its viewing key, no words, so there is nothing to show here.")
                        .font(Theme.text(12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else if model.isSealedSelected {
                    // A Seal it wallet has no words on this Mac: showing the
                    // main wallet's words here would be the wrong wallet's.
                    Text("\(walletWords) is paired with a signing device. Its 24 words are on that device, never on this Mac, so there is nothing to show here.")
                        .font(Theme.text(12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(alignment: .center, spacing: 14) {
                        Text("The 24 words of \(walletWords). " + sealNote + " Why: the 24 words are the wallet. Sealed in the chip, they cannot be read from a copy of this Mac's files.")
                            .font(Theme.text(12)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        SecondaryButton(title: "Show recovery phrase") { Task { await showPhrase() } }.frame(width: 200)
                    }
                }
            }


    }

    /// Settings › Business: watch a wallet, share a viewing key, export for
    /// bookkeeping. The same pieces as on the home screen and in Activity.
    /// Settings › Business: one row per topic, each on its own page.
    private var businessPage: some View {
        list {
            row(.severalRecipients, "Pay several recipients", "person.2", "Up to \(BatchRequest.maxPayments) at once")
            row(.watchWallets, "Watch a wallet", "eye", model.engine.watchWallets.isEmpty ? "From a viewing key"
                : WatchOnly.summary(count: model.engine.watchWallets.count))
            row(.businessViewKey, "Viewing key", "key.viewfinder", "Share read-only access")
            row(.bookkeeping, "Bookkeeping", "tablecells", "Export payments as CSV")
        }
    }

    private var businessSummary: String {
        let watching = model.engine.watchWallets.count
        return watching == 0 ? "Several recipients · watch · CSV" : "Several recipients · \(WatchOnly.summary(count: watching))"
    }

    @ViewBuilder private var severalRecipientsCard: some View {
        card("Pay several recipients", icon: "person.2") {
            Text("Pay up to \(BatchRequest.maxPayments) recipients in one transaction: a team, bounties, payroll. Type them, pick them from the address book, or import a list from a spreadsheet: one payment per line, address, amount in ZEC and an optional note.")
                .font(Theme.text(12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("Every row is checked, and the receipt shows each one before anything is sent. All of them are paid, or none.")
                .font(Theme.text(12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if !model.lockOpen {
                    Text("Open the lock first, on the main screen.").font(Theme.text(12)).foregroundStyle(Theme.gold)
                } else if model.isWatchSelected || model.isSealedSelected {
                    Text("Paid with Lock it's own key: choose a wallet of this Mac.").font(Theme.text(12)).foregroundStyle(Theme.gold)
                }
                Spacer()
                SecondaryButton(title: "Pay several recipients…") {
                    model.sendStartsWithSeveral = true
                    model.sheet = .send
                }
                .frame(width: 220)
                .disabled(!model.lockOpen || model.isWatchSelected || model.isSealedSelected)
            }
        }
    }

    @ViewBuilder private var watchWalletsCard: some View {
        card("Watch a wallet", icon: "eye") {
            Text("Add a wallet from its viewing key, such as your shop's: Lock it shows its balance, payments and memos, and can never spend from it.")
                .font(Theme.text(12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(model.engine.watchWallets, id: \.id) { wallet in
                Label(WalletNames.display(wallet, lead: false), systemImage: "eye.fill")
                    .font(Theme.text(13)).foregroundStyle(Theme.text)
            }
            HStack {
                Spacer()
                SecondaryButton(title: "Watch a wallet") { model.sheet = .watchAdd }.frame(width: 200)
            }
        }
    }

    @ViewBuilder private var bookkeepingCard: some View {
        card("Bookkeeping", icon: "tablecells") {
            Text("Save every payment of \(model.engine.currentTag.map { "the wallet \($0.name)" } ?? "this wallet") as a CSV file: date, direction, amount, fee, status, block, memo and transaction ID. It opens in Numbers or Excel.")
                .font(Theme.text(12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("The file is not encrypted and shows every payment: keep it where you keep your books.")
                .font(Theme.text(12)).foregroundStyle(Theme.gold)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let csvNote { Text(csvNote).font(Theme.text(12)).foregroundStyle(Theme.muted) }
                Spacer()
                SecondaryButton(title: exportingCSV ? "Exporting…" : "Export CSV…") {
                    guard !exportingCSV else { return }
                    Task {
                        exportingCSV = true
                        csvNote = await ActivityExport.save(model.engine)
                        exportingCSV = false
                    }
                }
                .frame(width: 200)
            }
        }
        .onDisappear { csvNote = nil }
    }

    @ViewBuilder private var viewKeyPage: some View {
            // As on Lock it iPhone (Settings › Security › Viewing key).
            card("Viewing key", icon: "eye") {
                Text("A viewing key gives read-only access to \(model.engine.currentTag.map { "the wallet \($0.name)" } ?? "this wallet"). Whoever has it can see your balance and every payment in and out, past and future, but cannot spend anything.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text("It cannot be taken back once shared. Give it only to someone or something that should see everything, such as your own watch-only device or an accountant.")
                    .font(Theme.text(12)).foregroundStyle(Theme.gold)
                    .fixedSize(horizontal: false, vertical: true)
                if let viewKey {
                    // As Zodl: a code to scan, for a shop iPhone or an
                    // accountant's app. Hidden from screenshots too.
                    if let qr = QRCode.image(for: viewKey) {
                        Image(nsImage: qr).interpolation(.none).resizable()
                            .frame(width: 220, height: 220)
                            .padding(12)
                            .background(QRCode.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .frame(maxWidth: .infinity)
                            .hiddenFromCapture()
                            .accessibilityLabel("Viewing key as a QR code")
                    }
                    Text(viewKey)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                        .hiddenFromCapture()
                    HStack {
                        Text("Select it to copy. Hidden from screenshots while it shows.")
                            .font(Theme.text(12)).foregroundStyle(Theme.muted)
                        Spacer()
                        SecondaryButton(title: "Hide") { self.viewKey = nil }.frame(width: 120)
                    }
                } else {
                    HStack {
                        if let viewKeyNote {
                            Text(viewKeyNote).font(Theme.text(12)).foregroundStyle(Theme.red)
                        }
                        Spacer()
                        SecondaryButton(title: "Show viewing key") {
                            viewKeyNote = nil
                            if let wait = Self.timeLockSays("the viewing key") { viewKeyNote = wait; return }
                            Task {
                                await guarded("show your viewing key") {
                                    Task {
                                        viewKey = await model.engine.viewingKey()
                                        if viewKey == nil { viewKeyNote = "This wallet's viewing key could not be read." }
                                    }
                                }
                            }
                        }
                        .frame(width: 200)
                    }
                }
            }
            .onDisappear { viewKey = nil; viewKeyNote = nil }
    }

    @ViewBuilder private var addressBookPage: some View {
            card("Saved addresses", icon: "person.crop.circle") {
                ContactsCard(guarded: { reason, action in Task { await guarded(reason, action) } },
                             changed: { model.timeLockChanged += 1 })
            }

    }

    @ViewBuilder private var displayPage: some View {
            card("Appearance", icon: "circle.lefthalf.filled") {
                HStack(spacing: 6) {
                    ForEach(Theme.Mode.allCases) { mode in
                        Chip(title: mode.label, on: model.themeMode == mode) { model.themeMode = mode }
                    }
                }
            }

            card("Value", icon: "chart.line.uptrend.xyaxis") {
                HStack(spacing: 6) {
                    ForEach(PriceFeed.Currency.allCases) { currency in
                        Chip(title: currency.short, on: prices.currency == currency) { prices.currency = currency }
                    }
                }
                Text("Shown on the lock. About every 15 minutes Lock it asks two of CoinPaprika, Kraken, Coinbase and CoinGecko, and shows a price only when they agree. While payments go over Tor, so does the price: they see a price question from Tor, never this Mac's internet address or anything about your wallet.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let note = prices.sourceNote {
                    Text(note).font(Theme.text(12)).foregroundStyle(Theme.muted)
                }
            }

    }

    @ViewBuilder private var networkPage: some View {
            card("Server", icon: "server.rack") {
                FlowChips(items: Server.presets.indices.map { ($0, Server.presets[$0].label) } + [(-1, "Your own")],
                          selected: serverChoice) { serverChoice = $0 }
                Text(serverChoice >= 0 ? Server.presets[serverChoice].host + ":443" : "Your own node (Rock it) or server: host:port")
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.muted)
                if serverChoice == -1 {
                    TextField("", text: $customServer, prompt: Text("192.168.1.20:9067 or a Tailscale 100.x address").foregroundColor(Theme.muted))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .autocorrectionDisabled()
                        .padding(10)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                }
                HStack(spacing: 12) {
                    SecondaryButton(title: "Use this server") {
                        // The server decides what the wallet believes about
                        // the chain: always the owner (audit WP2-06).
                        Task { await guarded("change the Zcash server", { Task { await applyServer() } }) }
                    }.frame(width: 170)
                    if let serverNote { Text(serverNote).font(Theme.text(12)).foregroundStyle(Theme.muted) }
                }
                Button(showNetworkWhy ? "Less" : "What the server sees") { showNetworkWhy.toggle() }
                    .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                if showNetworkWhy {
                    Text(networkNote)
                        .font(Theme.text(12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            sendingCard

    }

    private var sendingCard: some View {
        card("Sending", icon: "paperplane") {
            Toggle(isOn: Binding(get: { sendOverTor }, set: { on in changeSendOverTor(on) })) {
                Text("Send payments over Tor").font(Theme.text(13))
            }
            .toggleStyle(.checkbox)
            Text(sendOverTor
                 ? "Your payments leave over Tor, each on its own connection, to a public server that cannot see this Mac's internet address. If Tor cannot connect, the payment waits; it is never sent another way by itself. Reading the chain is not affected."
                 : "Your payments go to the server above, which sees this Mac's internet address. With your own node, other Zcash nodes see the payment coming from your internet address.")
                .font(Theme.text(12)).foregroundStyle(sendOverTor ? Theme.muted : Theme.gold)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @State private var showAcknowledgements = false
    @State private var showNetworkWhy = false
    @State private var showTechnical = false

    private func aboutLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(Theme.text(12)).foregroundStyle(Theme.muted)
            Spacer(minLength: 12)
            Text(value).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.text).textSelection(.enabled)
                .multilineTextAlignment(.trailing)
        }
    }

    private func aboutLink(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack {
                Text(title).font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.gold)
                Spacer()
            }
            .frame(height: 34)
            .contentShape(Rectangle())
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    @ViewBuilder private var aboutPage: some View {
            card("About", icon: "info.circle") {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("ZECKY").font(Theme.text(12, weight: .semibold)).tracking(4).foregroundStyle(Theme.gold)
                    Text("Lock it for Mac \(version)").font(Theme.serif(15))
                }
                Text("Self-custody Zcash. Your keys stay in this Mac's Keychain. zecky.app")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
                let engine = model.engine
                let n = { (v: Int) in v > 0 ? v.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US"))) : "…" }
                VStack(spacing: 6) {
                    aboutLine("Version", version)
                    aboutLine("Zcash engine", "Zecky engine v4.0.0-zecky.7 (NU8), with Tor sending and onion servers")
                    aboutLine("Current block", n(engine.networkHeight))
                    aboutLine("Wallet birthday", n(engine.birthdayHeight))
                    aboutLine("Server", Server.nodeLabel.map { "\($0) (\(Server.host))" } ?? Server.host)
                }
                .padding(.top, 4)
                #if DEBUG
                // Debug builds only: the read-only YubiKey test (docs/passphrase.md 6.2).
                Button(probing ? "Testing the YubiKey…" : "Test YubiKey (debug)") {
                    probing = true
                    Task { probeResult = await FidoProbe.run(); probing = false }
                }
                .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                .disabled(probing)
                Button(probing ? "Testing the YubiKey…" : "Test YubiKey with libfido2 (debug)") {
                    probing = true
                    Task { probeResult = await FidoLibProbe.run(); probing = false }
                }
                .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                .disabled(probing)
                if let probeResult {
                    Text(probeResult).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                #endif
                Button(showTechnical ? "Hide technical details" : "Technical details") { showTechnical.toggle() }
                    .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                if showTechnical {
                    VStack(spacing: 6) {
                        aboutLine("Engine", "v4.0.0-zecky.7 (NU8, Tor sending, onion servers) · commit 8648c49")
                        aboutLine("Engine fingerprint (Mac)", "df7b546a…dc58648")
                        aboutLine("NU8 check", WalletSelfTest.engineBranch(at: NetworkUpgrade.nu8Height) == 0x42E1_3092 ? "Signs for NU8 (0x42E13092)" : "Does not know NU8")
                        aboutLine("NU7 check", WalletSelfTest.engineBranch(at: NetworkUpgrade.nu7Height) == 0x7719_0AD9 ? "Signs for NU7 (0x77190AD9)" : "Does not know NU7")
                        #if ZECKY_TESTNET
                        aboutLine("Testnet branch at tip", model.engine.testnetBranchLine)
                        aboutLine("Server says", model.engine.testnetServerLine)
                        #endif
                        aboutLine("Swift SDK", "ZcashLightClientKit 4.0.0")
                        #if DEBUG
                        aboutLine("NU8 phase 1", model.engine.nu8Report)
                            .task { await model.engine.refreshNU8() }
                        #endif
                    }
                }
                // The terms accepted at the first start, and the same privacy
                // policy as Lock it iPhone (audit C-38).
                VStack(spacing: 0) {
                    aboutLink("Terms ›", Terms.termsURL)
                    aboutLink("Privacy policy ›", Terms.privacyURL)
                }
                .padding(.top, 2)
                Button("Acknowledgements") { showAcknowledgements = true }
                    .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
            }
            .sheet(isPresented: $showAcknowledgements) { AcknowledgementsSheet { showAcknowledgements = false } }

        PoolsCard(model: model, engine: model.engine)
    }

    /// A quiet header above a group of cards.
    private func section(_ title: String, _ subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased()).font(Theme.text(11, weight: .semibold)).tracking(2).foregroundStyle(Theme.gold)
            if let subtitle { Text(subtitle).font(Theme.text(12)).foregroundStyle(Theme.muted) }
        }
        .padding(.top, 14).padding(.leading, 4)
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(Theme.text(13, weight: .semibold))
                .foregroundStyle(Theme.text)
                .labelStyle(GoldIconLabelStyle())
            content()
        }
        .card(padding: 16)
    }

    private var timeLockQuestion: String {
        guard let hours = confirmTimeLock else { return "" }
        if hours == 0 { return "Turn the time lock off?" }
        return hours > timeLockHours ? "Set a \(TimeLock.label(hours).lowercased()) time lock?" : "Shorten the time lock to \(TimeLock.label(hours).lowercased())?"
    }

    private var timeLockAction: String {
        guard let hours = confirmTimeLock else { return "OK" }
        return hours == 0 ? "Turn off" : (hours > timeLockHours ? "Set time lock" : "Shorten")
    }

    private var timeLockMessage: String {
        guard let hours = confirmTimeLock else { return "" }
        if hours > timeLockHours {
            return "From now on, opening the lock has to be asked \(TimeLock.label(hours).lowercased()) ahead. Turning it off or shorter later also takes \(TimeLock.label(hours).lowercased()). In an emergency you can break the glass."
        }
        return "This takes effect on \(TimeLock.when(TimeLock.shorterFrom())), after the current \(TimeLock.label(timeLockHours).lowercased()). Until then the time lock stays as it is."
    }

    private var sheetTitle: String {
        if showingPhrase { return "Recovery phrase" }
        switch codeStep {
        case .phrase: return "Show recovery phrase"
        case .setUp: return "Set a Zecky code"
        case .change: return "Change the code"
        case .remove: return "Remove the code"
        case .erase: return "Erase everything"
        case .guarded: return "Confirm it's you"
        case nil: break
        }
        switch page {
        case .keys?:
            switch keyPage {
            case .openingZecky?: return "Opening Zecky"
            case .openingLock?: return "Opening the lock"
            case .pause?: return "Really open the lock?"
            case .securityKey?: return "Security key"
            case nil: return "Keys to the lock"
            }
        case .timeLock?: return "Time lock"
        case .phrase?: return "Recovery phrase"
        case .security?: return "Security"
        case .viewKey?: return "Viewing key"
        case .yubiKey?: return "YubiKey"
        case .addressBook?: return "Address book"
        case .business?: return "Business"
        case .severalRecipients?: return "Pay several recipients"
        case .watchWallets?: return "Watch a wallet"
        case .businessViewKey?: return "Viewing key"
        case .bookkeeping?: return "Bookkeeping"
        case .display?: return "Display"
        case .network?: return "Network"
        case .goMax?: return "Go Max"
        case .genuineNode?: return "Genuine node"
        case .how?: return "How Zecky works"
        case .about?: return "About"
        case nil: return "Settings"
        }
    }

    private var sheetSubtitle: String {
        if showingPhrase { return "Only for you. Check it against your paper." }
        switch codeStep {
        case .phrase, .remove, .erase, .guarded:
            return WalletVault.usesPassword ? "Your Lock it password first." : "Your code, then Touch ID or your Mac password."
        case .setUp, .change: return "Sealed with your phrase in this Mac's Secure Enclave."
        case nil: break
        }
        switch page {
        case .keys?: return keyPage == .securityKey ? "A key you carry, touched before each payment." : "Up to four keys: you choose."
        case .timeLock?: return "A wait of days before the lock opens."
        case .phrase?: return "Your 24 words, sealed on this Mac."
        case .security?: return "The keys, the time lock, your words."
        case .viewKey?: return "Read-only access to a wallet."
        case .yubiKey?: return "A PIN on the key, before it can hold a 25th word."
        case .addressBook?: return "Addresses you send to often, picked by name."
        case .business?: return "For a shop or a business: pay several recipients at once, watch a wallet, share a viewing key, export payments."
        case .severalRecipients?: return "Up to \(BatchRequest.maxPayments) payments in one transaction."
        case .watchWallets?: return "See a wallet's payments; never spend from it."
        case .businessViewKey?: return "Read-only access to a wallet."
        case .bookkeeping?: return "Every payment as a CSV file."
        case .display?: return "How Lock it looks on this Mac."
        case .network?: return "Where Lock it gets the Zcash chain from."
        case .goMax?: return "Your own Zcash node, on this Mac."
        case .genuineNode?: return "Off unless you switch it on."
        case .how?: return "Short chapters. Open the one you want."
        case .about?: return "Zecky Lock it for Mac."
        case nil: return "Everything stays on this Mac."
        }
    }

    @ViewBuilder
    private func codeView(_ step: CodeStep) -> some View {
        switch step {
        case .phrase:
            CodePrompt(action: "Show",
                       submit: { code in
                           do {
                               let wallet = try await WalletVault.unseal(reason: "show your recovery phrase", code: code)
                               pendingPhrase = try wordsOfSelected(main: wallet)
                               return nil
                           } catch WalletVault.Failure.cancelled {
                               return "Not confirmed."
                           } catch { return String(describing: error) }
                       },
                       onDone: { revealed = pendingPhrase; pendingPhrase = nil; codeStep = nil },
                       onCancel: { codeStep = nil })
        case .setUp, .change:
            CodeSetupView(changing: step == .change,
                          onDone: { codeStep = nil; codeNote = step == .change ? "The code is changed." : "The lock has a code now." },
                          onCancel: { codeStep = nil })
        case .guarded:
            CodePrompt(action: "Continue",
                       submit: { code in
                           do {
                               _ = try await WalletVault.unseal(reason: guardReason, code: code)
                               return nil
                           } catch WalletVault.Failure.cancelled {
                               return "Not confirmed, so nothing changed."
                           } catch { return String(describing: error) }
                       },
                       onDone: { let action = guardAction; guardAction = nil; codeStep = nil; action?() },
                       onCancel: { guardAction = nil; codeStep = nil })
        case .erase:
            CodePrompt(action: "Continue",
                       submit: { code in
                           do {
                               _ = try await WalletVault.unseal(reason: "erase this wallet", code: code)
                               return nil
                           } catch WalletVault.Failure.cancelled {
                               return "Not confirmed."
                           } catch { return String(describing: error) }
                       },
                       onDone: { codeStep = nil; confirmErase = true },
                       onCancel: { codeStep = nil })
        case .remove:
            CodePrompt(action: "Remove",
                       submit: { code in
                           do {
                               try await WalletVault.setCode(current: code, new: nil)
                               return nil
                           } catch WalletVault.Failure.cancelled {
                               return "Not confirmed, so the code stays."
                           } catch { return String(describing: error) }
                       },
                       onDone: { codeStep = nil; codeNote = "The code is removed. Touch ID or your Mac password opens the lock." },
                       onCancel: { codeStep = nil })
        }
    }

    private var sealNote: String {
        switch WalletVault.kind {
        case .secureEnclave where WalletVault.usesPassword: return "Sealed in this Mac's Secure Enclave. Opens only with your Lock it password."
        case .secureEnclave: return "Sealed in this Mac's Secure Enclave. Opens only with Touch ID or your Mac password."
        default:
            return WalletVault.usesPassword
                ? "Kept in this Mac's Keychain. Opens only with your Lock it password."
                : "Kept in this Mac's Keychain. Opens only with Touch ID or your Mac password."
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// Why `what` cannot be shown yet while the time lock runs, or nil.
    /// Breaking the glass (on the home screen) is the way round it.
    static func timeLockSays(_ what: String) -> String? {
        switch TimeLock.phase {
        case .off, .ready: return nil
        case .waiting: return "The time lock is still running: \(what) can be shown once the wait is over."
        case .notAsked: return "The time lock is on: ask to open the lock on the home screen first, and \(what) can be shown once the wait is over."
        case .unreadable: return "Lock it could not read your \(LockSettings.unreadableText): \(what) can be shown after you break the glass on the home screen."
        }
    }

    /// "the wallet Savings", as named on the key ring.
    private var walletWords: String { model.engine.currentTag.map { "the wallet \($0.name)" } ?? "this wallet" }

    /// The words of the wallet on screen. An extra wallet on this Mac has
    /// its own, opened with the main ones; a Seal it wallet has none here.
    private func wordsOfSelected(main: StoredWallet) throws -> StoredWallet {
        guard !model.isKeylessSelected else { throw WalletVault.Failure.cancelled }
        if let id = model.selectedWallet, KeyRingVault.contains(id) {
            return try KeyRingVault.open(id: id, mainPhrase: main.phrase)
        }
        return main
    }

    private func showPhrase() async {
        problem = nil
        guard !model.isKeylessSelected else { return }
        // The words open the wallet as surely as the lock does, so the time
        // lock's wait applies too (audit LW-01, as on Windows).
        if let wait = Self.timeLockSays("the words") { problem = wait; return }
        // With "Ask a key for the recovery phrase" on, a security key is
        // touched first. Unreadable key data counts as on.
        if SecurityKeys.phraseNeedsKey {
            do { try await SecurityKeys.check() }
            catch SecurityKeys.Failure.cancelled { return }
            catch { problem = String(describing: error); return }
        }
        if WalletVault.needsSecret { codeStep = .phrase; return }
        do { revealed = try wordsOfSelected(main: try await WalletVault.unseal(reason: "show your recovery phrase")) }
        catch WalletVault.Failure.cancelled { }
        catch { problem = String(describing: error) }
    }

    private func applyServer() async {
        serverNote = nil
        var host: String
        var port = 443
        if serverChoice >= 0 {
            host = Server.presets[serverChoice].host
        } else {
            let parts = customServer.trimmingCharacters(in: .whitespaces).split(separator: ":")
            guard let first = parts.first, !first.isEmpty, parts.count <= 2 else { serverNote = "Enter host or host:port."; return }
            host = String(first).lowercased()
            if parts.count == 2 {
                guard let p = Int(parts[1]), (1...65535).contains(p) else { serverNote = "The port must be a number."; return }
                port = p
            }
        }
        let hostBefore = Server.host, portBefore = Server.port
        // Leaving your own server for a public one: keep it for later.
        if !Server.presets.contains(where: { $0.host == Server.host }) {
            Server.rememberOwn(Server.port == 443 ? Server.host : "\(Server.host):\(Server.port)")
        }
        Server.set(host: host, port: port)
        if serverChoice < 0 { Server.rememberOwn(port == 443 ? host : "\(host):\(port)") }
        // A running "Lost my keys" removal starts its 48 hours again on a
        // new server (iPhone re-check R1).
        SecurityKeys.restartRemovalIfRunning()
        do {
            try await model.engine.switchServer()
            serverNote = "Now using \(host)"
        } catch {
            // The engine went on with the server it had, so the setting says
            // the same: a server that does not answer is not kept.
            Server.set(host: hostBefore, port: portBefore)
            serverNote = "Could not connect to \(host). Lock it stays on \(hostBefore)."
        }
    }

    /// One key on the Keys to the lock card: number, name, why, control.
    private func keyRow<Control: View>(_ n: Int, _ title: String, _ why: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(Theme.serif(18, weight: .medium)).foregroundStyle(Theme.gold)
                .frame(width: 26, height: 26)
                .overlay(Circle().stroke(Theme.gold.opacity(0.5)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.text(13, weight: .semibold))
                Text(why).font(Theme.text(12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control()
        }
    }

    private func changeAskZecky(_ on: Bool) {
        let apply = { Keys.askOpeningZecky = on; askZecky = on; model.timeLockChanged += 1 }
        if LockRules.check(on: on) == .nothing { apply() } else { Task { await guarded("stop asking when opening Zecky", apply) } }
    }

    /// On goes straight through. Off asks the owner first (audit WP2-06),
    /// and with a payment still waiting for Tor, warns before that (ENG-01).
    private func changeSendOverTor(_ on: Bool) {
        if LockRules.torSending(on: on) == .nothing { applySendOverTor(on); return }
        if LockRules.warnBeforeTorOff(waitingPayments: Undelivered.ids.count) { confirmTorOff = true; return }
        Task { await guarded("send payments without Tor", { applySendOverTor(false) }) }
    }

    private func applySendOverTor(_ on: Bool) {
        sendOverTor = on
        Task { await model.engine.setSendsOverTor(on) }
    }

    private func changeAskLock(_ on: Bool) {
        let apply = { Keys.askOpeningLock = on; askLock = on; model.timeLockChanged += 1 }
        if LockRules.check(on: on) == .nothing { apply() } else { Task { await guarded("stop asking again when opening the lock", apply) } }
    }

    private func changeWait(_ seconds: Int) {
        let apply = { Keys.wait = seconds; wait = seconds; model.timeLockChanged += 1 }
        if LockRules.wait(from: wait, to: seconds) == .nothing { apply() } else { Task { await guarded("shorten the pause before opening the lock", apply) } }
    }

    /// Runs `action` once the owner confirmed: the code (or Lock it
    /// password) and Touch ID when set, otherwise Touch ID.
    private func guarded(_ reason: String, _ action: @escaping () -> Void) async {
        if WalletVault.needsSecret {
            guardReason = reason
            guardAction = action
            codeStep = .guarded
        } else if await OwnerCheck.confirm(reason: reason) {
            action()
        }
    }

    private func askErase() async {
        problem = nil
        if WalletVault.needsSecret { codeStep = .erase; return }
        if await OwnerCheck.confirm(reason: "erase everything on this Mac") { confirmErase = true }
    }

    private func erase(keepNodeChain: Bool = false) async {
        erasing = true
        defer { erasing = false }
        do {
            try await model.erase(keepNodeChain: keepNodeChain)
            onClose()
        } catch {
            problem = "The wallet could not be erased: \(error)"
        }
    }
}

/// The 24 words and birthday, after Touch ID or the Mac password.
struct PhraseView: View {
    let wallet: StoredWallet
    private var words: [String] { wallet.phrase.split(separator: " ").map(String.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("Birthday block").foregroundStyle(Theme.muted)
                Text(wallet.birthday.formatted(.number.locale(Locale(identifier: "en_US"))))
                    .font(.system(.body, design: .monospaced))
            }
            .font(.system(size: 13))
            HoldToReveal {
                VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                        HStack(spacing: 6) {
                            Text("\(index + 1)").foregroundStyle(Theme.muted).frame(width: 20, alignment: .trailing)
                            Text(word).font(.system(size: 15, weight: .medium, design: .monospaced))
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8).padding(.horizontal, 8)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
                    }
                }
                if let word = wallet.passphrase { TwentyFifthWordCard(word: word).padding(.top, 10) }
                }
            }
            Text("The words show only after you click Show the words, so a screenshot or someone watching your screen catches nothing by accident. They leave the screen after 2 minutes, when you click Hide, close Settings or switch to another app.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
            Spacer()
        }
        .hiddenFromCapture()
    }
}

/// Label with the icon in gold.
struct GoldIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(Theme.gold).frame(width: 18)
            configuration.title
        }
    }
}

/// Chips that wrap onto a second line when needed.
struct FlowChips: View {
    let items: [(Int, String)]
    let selected: Int
    let pick: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(items.prefix(3), id: \.0) { item in Chip(title: item.1, on: selected == item.0) { pick(item.0) } }
            }
            HStack(spacing: 6) {
                ForEach(items.dropFirst(3), id: \.0) { item in Chip(title: item.1, on: selected == item.0) { pick(item.0) } }
            }
        }
    }
}

/// Settings › About: your Zcash by pool, from the engine's balance report.
/// Nothing is stored.
struct PoolsCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var engine: WalletEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Your Zcash by pool", systemImage: "square.stack.3d.up")
                .font(Theme.text(13, weight: .semibold)).labelStyle(GoldIconLabelStyle())
            VStack(spacing: 8) {
                pool("Ironwood", "Current, since NU6.3 (28 July 2026). New Zcash goes here.", engine.pools.ironwood)
                pool("Orchard", "Withdraw-only since NU6.3. Move it to Ironwood from home.", engine.pools.orchard)
                pool("Sapling", "Older shielded pool, still usable.", engine.pools.sapling)
                pool("Transparent", "Visible to everyone, like Bitcoin. Lock it in from home if any arrives.", engine.pools.transparent)
            }
            Text("Sprout, the very first pool, is closed to new Zcash; Lock it does not use it.")
                .font(Theme.text(11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 16)
    }

    private func pool(_ name: String, _ why: String, _ zats: Int64) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(Theme.text(13, weight: .medium))
                Text(why).font(Theme.text(11)).foregroundStyle(Theme.muted)
            }
            Spacer()
            Text(model.amountsHidden ? Amount.hiddenText : Amount.text(zats, model.unit))
                .font(Theme.text(13, weight: .semibold))
                .foregroundStyle(zats > 0 ? Theme.text : Theme.muted)
        }
    }
}

/// How Zecky works: short chapters that open and close. Every sentence
/// here has to stay true to what the app does; check it with each change.
struct HowItWorks: View {
    /// Chapters in the order people need them, as on Lock it iPhone: a one-line
    /// summary, the essentials, and the fine print under "More detail".
    private struct Chapter { let title, icon, summary: String; let essentials, more: [String] }

    private let chapters: [Chapter] = [
        Chapter(title: "The lock", icon: "lock.fill", summary: "A place to keep Zcash, not to spend it.", essentials: [
            "Receiving is always one click. Opening the lock to send takes a deliberate moment: the pause, your keys, and then Send.",
            "The lock closes again after a payment, after 2 minutes, or when you hide Lock it.",
            "The line under your balance says how long your Zcash has been in the lock, shielded and transparent alike: \u{201C}Locked for 3 weeks\u{201D}. It is never a date, and nothing unlocks on a date.",
            "The ring around the lock fills towards your next milestone: 1 week, then every month of the first year, then every year. On the day you reach one, the ring glows softly.",
            "Click the line for highlights and milestones, each with its own name, from Locked at 1 week to Legend at 4 years.",
        ], more: [
            "The count starts at your first payment in after the lock was last empty. Sending, of any size, and receiving more do not reset it; only an empty lock does, and then the line is gone until Zcash comes in again.",
            "Moves inside the lock (locking in transparent Zcash, the Ironwood move, a payment to your own address) count as nothing.",
            "It is worked out on this Mac from your own payment history, with no timer stored. After a restore it waits for the first full sync, and it needs the history from before your first payment in; without it the line says \u{201C}Locked on this Mac\u{201D}.",
            "Every wallet on the key ring has its own count. 1 week, 1 year and every year after also engrave a fine line into the medallion. With every new Zcash block a light runs once around it.",
            "Milestones bring no notifications, badges or pop-ups.",
        ]),
        Chapter(title: "Receive and send", icon: "arrow.left.arrow.right", summary: "Waiting times, fees and what can't be undone.", essentials: [
            "Receive gives you a shielded address: amount, sender and receiver are encrypted on the blockchain. It is safe to share; only your 24 words must stay secret.",
            "Nothing leaves without a receipt first: who receives what, the network fee and what stays locked. A payment cannot be reversed once sent.",
        ], more: [
            "Zcash you receive can be used after 10 confirmations, your own change after 3. A block comes about every 25 seconds since the NU7 upgrade.",
            "Lock it runs on NU8, the Zcash network upgrade at block 3,685,000 (17 December 2026): syncing, receiving and sending all work on it. A later upgrade that Lock it does not know yet stops syncing until you update Lock it; your Zcash stays safe meanwhile.",
            "A payment that could not be delivered is tried again for about 50 minutes (120 blocks), while Lock it is open and this Mac is awake; if the network still has not accepted it, it is cancelled and nothing leaves the lock. Do not send it again meanwhile.",
            "Include the network fee in the amount, and the receiver gets the amount minus the fee. Max sends everything that can be used, minus exactly the fee.",
            "Sending to a transparent address is public: its amount and destination. A private note only goes to a shielded address.",
        ]),
        Chapter(title: "Your 24 words", icon: "doc.text.magnifyingglass", summary: "They are your Zcash. Keep them on paper.", essentials: [
            "Your 24 words and birthday block restore the wallet in Lock it or any Zcash wallet. Whoever has them has your Zcash.",
            "They are sealed by this Mac's Secure Enclave and shown only when you click to show them, for at most 2 minutes, so a screenshot does not catch them by accident.",
            "A viewing key shows everything in a wallet but can't spend. Showing it asks first, and sharing it can't be undone.",
        ], more: [
            "They are made on this Mac from the system's secure random generator (256 bits), checked, and mixed with a second source. After you write them down, Lock it asks for three of them back.",
            "Every wallet on the key ring has its own 24 words and restores on its own in any Zcash wallet. One lock opens them all: the first wallet's words are sealed by the Secure Enclave, and the other wallets' words are encrypted with a key that comes from them. Show its words, in a wallet's menu, opens Settings › Recovery phrase for that wallet, with the same checks as for the first: the time lock, your security key if you chose one for the phrase, then Touch ID and your code.",
            "Erase this wallet, in a wallet's menu on the key ring, removes only that wallet after you type its name, then Touch ID and your code. Erasing the wallet that holds the lock passes the lock to the next wallet with words, with the same code and keys; each step is checked before anything old is removed, and if Lock it stops half-way, the next opening finishes it. Only the last wallet with words takes everything with it.",
            "Only Touch ID or your Mac password (and your Zecky code, if set) opens the seal. They are never synced, never in a backup, never written to a log and never sent anywhere. They are opened only to sign a payment or to show them to you, and let go straight after.",
            "Moving Lock it to the Trash does not remove the wallets. To remove everything, use Settings › Security › Erase everything first. The Zecky code, time lock, keys, address book and settings live on this Mac only and do not come back with a restore. So does which version of the terms you accepted, and when; it stays after Erase everything, and the terms are asked again only when they change.",
        ]),
        Chapter(title: "The 25th word", icon: "plus.rectangle.on.rectangle", summary: "Optional. On paper, and on a YubiKey if you like.", essentials: [
            "A 25th word is optional and off unless you choose it. With one, your 24 words alone open a different, empty wallet: the real one needs both.",
            "Lose the 25th word and the Zcash in that wallet is gone. Nobody can recover it, not even Zecky. Keep it on a different paper than your 24 words.",
            "Type your own, or let Lock it make one, 6 words, and keep a locked copy on a YubiKey, behind the key's PIN. The paper copy always works too.",
        ], more: [
            "It is the standard BIP39 passphrase, used exactly as typed: capitals and spaces count. Wallets that take a passphrase open the same wallet; tested with Cake Wallet.",
            "On this Mac it is kept with its 24 words, behind the same lock, so daily use needs no YubiKey. The key is for restoring, for a spare, and to check what it holds.",
            "On the key, the copy sits in the key's own storage and opens only with the key's PIN and a touch. The key holds no name, no address and no 24 words. To restore: the 24 words, then \u{201C}Yes, on my YubiKey\u{201D}, the PIN and a touch.",
            "A key's PIN: after 3 wrong tries in a row, plug the key in again; after 8, the PIN is blocked and only a reset helps, which wipes the key's logins, including the copy. Nobody can show a forgotten PIN.",
            "Settings › Security › YubiKey sets a first PIN, checks what a key holds, copies a 25th word to a spare key and removes it from a key. Lost a key? Someone would need that key, its PIN and your 24 words; the safest step is a new wallet and moving your Zcash there.",
            "The format on the key is open and written down, so other wallets can read it too. Tested with two YubiKey 5 keys on this Mac: copied to a spare key, and restored with only the spare.",
        ]),
        Chapter(title: "Keys to the lock", icon: "key.fill", summary: "Up to four checks before Zcash leaves. You choose.", essentials: [
            "1 Opening Zecky, 2 Opening the lock (with an optional six-digit Zecky code), 3 Really open the lock?, 4 Security key.",
            "Showing your 24 words, erasing and breaking the glass always ask, whatever you choose. Making a key stricter goes straight through; weakening one asks you first.",
        ], more: [
            "Touch ID always falls back to your Mac password, so anyone who knows that password passes Touch ID too. The Zecky code is the secret only you know; this Mac's Secure Enclave checks it itself.",
            "Key 4 is a security key, such as a YubiKey, touched before each payment you send. Lock it checks its signature itself; nothing goes over the internet. Pair a key on each device.",
            "With a backup key you can also ask a key before your 24 words are shown. Lost every key? \"Lost my keys\" removes them after 48 hours and 48 hours of Zcash blocks, only on a built-in server; any of your keys can cancel it before then.",
            "With a time lock, opening has to be asked for 24 hours, 3 or 7 days ahead. The wait counts in hours and in Zcash blocks, so setting this Mac's clock forward does not shorten it; shortening or switching off the time lock waits the same way. Blocks count from the built-in servers or your own Go Max node; on a server you added yourself, they count no faster than this Mac's clock. In an emergency, Break the glass opens straight away, always after Touch ID or your Mac password (and your code, if you set one), and stays on record. A time lock does not stop someone who has your 24 words.",
            "If Lock it cannot read your time lock, keys or saved addresses, it never falls back to weaker settings: the lock stays closed. Quit and open Lock it again; if that does not help, Break the glass keeps the damaged settings aside on this Mac and starts them over strict.",
            "The lock and the time lock cover the Zcash on this Mac. A wallet paired with a signing device (Cupcake or Keystone) keeps its key on that device, never on this Mac. Every payment from it is checked and signed there, over QR codes only: no cable, no Bluetooth. The Mac's lock and time lock do not stand in front of it; the device is the lock.",
            "After three wrong Zecky codes, each try waits longer, up to an hour, and asks Touch ID or your Mac password again. The wait counts in Zcash blocks too, so setting this Mac's clock forward does not end it. Lock it keeps that count itself, so it slows guessing in Lock it; the Secure Enclave checks the code. With a Lock it password instead of Touch ID, that password's strength is what protects your words: choose a long one.",
            "Every change is listed in Activity › The lock.",
            "A YubiKey that keeps a 25th word is not one of these keys: it is a backup of that word (see The 25th word).",
        ]),
        Chapter(title: "Private by default", icon: "shield.lefthalf.filled", summary: "Amounts, senders and addresses stay hidden.", essentials: [
            "Receive shows a shielded address. Once it has been paid, a fresh one appears, so payments cannot be linked to each other.",
            "For a sender that cannot pay a shielded address, such as some exchanges, Receive has a Transparent tab with the wallet's transparent address. What arrives there is public until you lock it in; Lock it asks you to as soon as it arrives.",
        ], more: [
            "Zcash that arrives on a transparent address can be locked in with one step, with your code and Touch ID. A transparent address works like Bitcoin: its payments are visible to everyone until you lock them in. Lock it never pays from it except to lock it in.",
            "The transparent tab shows the same address each time, as on Lock it iPhone, so payments to it can be linked to each other. Use it only when the shielded address is not accepted.",
        ]),
        Chapter(title: "Go Max", icon: "point.3.connected.trianglepath.dotted", summary: "Your own Zcash node, inside Lock it.", essentials: [
            "Go Max runs a Zcash node in Lock it on this Mac. It checks every block since the Canopy upgrade itself and keeps only recent blocks in full. When it is up to date, Lock it reads the chain from it instead of a server.",
            "It takes 15 GB of disk to start and about 22 GB after a month. The first check takes most of a day and downloads the whole chain once, about 350 GB, deleting older blocks as it goes. It is off until you switch it on: the Go Max button on the home screen opens it.",
        ], more: [
            "Until the node is up to date, Lock it keeps using your server, also after a restart or a long sleep while the node catches up. Switching Go Max off, or a problem with the node, switches back, and the Go Max page says so. The node keeps only recent blocks: when a wallet still has older blocks to check, after adding or restoring a wallet, Lock it reads those from your server and returns to the node afterwards.",
            "The node connects to other Zcash nodes on the internet, like every node: they see this Mac's internet address, never your wallets, addresses or balance. Lock it talks to the node on this Mac only, and the node accepts no connections from outside. On this Mac, the node answers only callers holding the secret it writes at each start in Lock it's own folder: Lock it and its light-wallet server. Lock it reads from the node only once it has checked that its own light-wallet server holds the port, never from another program on this Mac.",
            "Blocks from before Canopy (2020) are accepted on checkpoints built into the node, as every Zcash node does; every block since is checked here, proofs and all.",
            "Each version of the node follows the chain up to a fixed block, set by its makers, a few weeks after it comes out. A Lock it update brings the next version, usually the day it is out. Lock it says so two weeks ahead, and two days before the stop it asks you once: may it read from a public server until the update (that server sees this Mac's internet address; payments still leave over Tor), or should Go Max pause? If you allow it, Lock it moves about an hour before the stop and goes back to your own node by itself once the update runs and has caught up. It never switches without your answer.",
            "It runs while Lock it is open. Its files live in Lock it's own folder, left out of Time Machine; Remove node deletes them. Erase everything removes them too, unless you choose to keep the node: then only its checked blocks stay (public chain data, nothing of your wallet), and its onion address, logs and settings go.",
            "While it is checking or catching up, the Mac does not fall asleep on its own; up to date, it sleeps as usual. On a MacBook, \"Only sync while plugged in\" (on unless you switch it off) pauses checking and catching up on battery; up to date, the node keeps running on battery. When the node pauses, stops or falls behind, Lock it reads from your server meanwhile and the status line says so; with \"Stay on my node\" on, the wallet waits for the node instead, so no server sees your sync. That includes older blocks your node no longer keeps (a wallet that started long ago): the status line then says \"Older blocks need a server\" until you pick one.",
            "After the first check, a day of new blocks is small. Go Max \u{203A} Data use counts what the node downloaded, keeps, removed after checking and uploaded, on this Mac only. Better on a connection without a data limit; Lock it says so when macOS reports Low Data Mode or a costly connection.",
            "Genuine node (off unless you switch it on): wallets and other nodes that ask over Tor can check that this node is genuine Lock it on a real Mac, signed with Apple's App Attest. Each answer also carries a fingerprint of the chain, which may later help new nodes start faster; nothing uses that yet. Only public chain data is shared. Switching it on contacts Apple once from this Mac's internet address to set up a key; the key is the same in every answer, so answers can be linked to each other, and Apple could link this Mac's internet address to the node's onion address. New address makes a new key (one more contact with Apple).",
        ]),
        Chapter(title: "What others can see", icon: "server.rack", summary: "The server and the price.", essentials: [
            "Lock it talks to one Zcash server (zec.rocks by default) over an encrypted connection. The server sees this Mac's internet address. Like every light wallet, Lock it also asks it about your transparent address (so the server can see what that address holds) and fetches your own payments by their id (so it can tell which payments are yours). It never sees your words or what your shielded Zcash holds. Your own node (Go Max or Rock it) keeps all of this on your own hardware. Choosing another server in Settings › Network asks Touch ID (and your code, if you set one).",
        ], more: [
            "Your own node (Rock it) on a home or Tailscale address is reached without that layer: at home the traffic stays in your network, and Tailscale encrypts it on the way. A home address cannot prove it is your node; away from home use Rock it's Tailscale address. Lock it uses a Tailscale address only while Tailscale runs on this Mac; otherwise it does not connect, so the traffic never crosses another network unencrypted.",
            "Value is off unless you choose a currency. Then, about every 15 minutes, Lock it asks two price sources picked at random (CoinPaprika, Kraken, Coinbase, CoinGecko) and shows a price only when they agree within 2%. The last agreed price stays, with its age once it is older than an hour. While payments go over Tor (the default), the price does too, so no source sees this Mac's internet address; every Lock it asks the same question, so the currency you chose is not revealed either.",
            "With Go Max up to date, Lock it uses no server at all: it reads the chain from its own node on this Mac.",
            "Payments you send leave over Tor, each on its own connection, to two public Zcash servers, never the one Lock it reads from: they see a payment arriving from Tor, not this Mac's internet address. If Tor cannot connect, the payment waits and you are told; it never goes out another way by itself. You can switch this off in Settings › Network; that asks Touch ID (and your code, if you set one). With a payment still waiting for Tor, Lock it warns you first: switched off, its retries would leave from this Mac's internet address.",
            "Reading the chain uses Tor only with an onion server (an address ending in .onion, entered under Network › Your own). Lock it then starts the Tor that comes inside this build (Arti 2.9, the Tor Project's Tor in Rust) on this Mac only, checks that this Tor holds its port, and reads through it, so the server never sees this Mac's internet address. It runs only while an onion server is chosen. Go Max does not replace an onion server you chose. Reading over Tor is slower than direct; the first connection can take a moment while Tor finds its way. Other servers are read directly.",
        ]),
        Chapter(title: "For business", icon: "briefcase", summary: "Pay several recipients, watch a wallet, export.", essentials: [
            "Pay several recipients pays up to 50 people in one transaction: all of them, or none. Type them, pick them from the address book, paste many addresses at once, or import a list (address, amount in ZEC, note). Every row is checked, and the receipt shows each one with its amount and note before anything is sent.",
            "Watch a wallet from its viewing key, such as your shop's: Lock it shows its balance, payments and memos, and can never spend from it. Receive shows its shielded address only.",
            "Export CSV saves every payment of a wallet for your bookkeeping: date, direction, amount, fee, status, block, memo and transaction ID.",
        ], more: [
            "A viewing key sees every payment in and out, past and future, and cannot be taken back once shared. Settings › Business shows it as text and as a QR code, after your keys, and hides it from screenshots.",
            "Adding a wallet with an older start checks those older blocks in the background. Your other wallets stay up to date and can send meanwhile; payments found in old blocks go to Activity without a message.",
            "In the CSV, amounts are in ZEC with 8 decimals, times are this Mac's local time with its offset, and a memo never runs as a spreadsheet formula. A payment to several recipients has a row for each, with the fee on the first, and the same transaction ID.",
            "A payment request for several recipients (ZIP 321) opens the same screen. Lock it rebuilds it from the rows it checked, so what the receipt shows is what is paid; if it would need more than one transaction, it is refused instead of paid in part.",
            "Activity shows such a payment as one line, Sent to 3 recipients; its details open to every recipient. Their order may differ from yours: a shielded transaction shuffles its outputs on purpose.",
            "Several recipients are paid with Lock it's own key. TEX addresses take two steps, so they are paid one at a time.",
        ]),
        Chapter(title: "On this Mac", icon: "laptopcomputer", summary: "Where your data lives.", essentials: [
            "Your history (amounts and dates, never the words) is kept in Lock it's own protected folder and left out of Time Machine. Keep FileVault on so the whole disk is encrypted as well.",
            "Lock it uses the camera only while you scan a code; the green light shows it, and you can take camera access away in System Settings.",
        ], more: [
            "Keys, proofs, signatures and payments are made by librustzcash, the Zcash developers' own core (NU8 releases of 17 December 2026), not by Lock it. The Zecky engine only connects Lock it to it: release v4.0.0-zecky.7, with the NU8 update. Every build checks the engine's commit and fingerprint, and the app checks that it signs for NU7 and NU8.",
            "The Zcash parameter files (about 50 MB) are inside the app, checked against the Zcash developers' published fingerprints. Lock it never downloads them.",
        ]),
        Chapter(title: "What Zecky never does", icon: "hand.raised", summary: "No account, no tracking.", essentials: [
            "No account, no analytics, no tracking, no ads. Lock it never sends your words, balance or history anywhere.",
        ], more: []),
    ]

    /// A chapter to open at once (from Go Max: "Go Max").
    var openChapter: String? = nil
    var onTour: (() -> Void)? = nil
    /// All closed at first: a calm list, and you open the one you want.
    @State private var open: Set<String> = []
    @State private var detail: Set<String> = []

    var body: some View {
        VStack(spacing: 8) {
            // From Go Max: its chapter open, with the fine print.
            Color.clear.frame(height: 0)
                .onAppear { if let c = openChapter { open.insert(c); detail.insert(c) } }
            if let onTour {
                HStack {
                    Spacer()
                    Button("Show the tour again", action: onTour)
                        .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                }
            }
            ForEach(chapters, id: \.title) { c in
                VStack(alignment: .leading, spacing: 10) {
                    Button { if open.contains(c.title) { open.remove(c.title) } else { open.insert(c.title) } } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: c.icon).foregroundStyle(Theme.gold).frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.title).font(Theme.text(14, weight: .semibold)).foregroundStyle(Theme.text)
                                Text(c.summary).font(Theme.text(12)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Image(systemName: open.contains(c.title) ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if open.contains(c.title) {
                        ForEach(c.essentials, id: \.self) { line in
                            Text(line).font(Theme.text(13)).foregroundStyle(Theme.text.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !c.more.isEmpty {
                            Button(detail.contains(c.title) ? "Less detail" : "More detail") {
                                if detail.contains(c.title) { detail.remove(c.title) } else { detail.insert(c.title) }
                            }
                            .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                            if detail.contains(c.title) {
                                ForEach(c.more, id: \.self) { line in
                                    Text(line).font(Theme.text(12)).foregroundStyle(Theme.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .card(padding: 14)
            }
        }
    }
}

/// The open-source software in the app, from Acknowledgements.md
/// (generated by scripts/notices.py from what is actually linked).
struct AcknowledgementsSheet: View {
    let onClose: () -> Void
    private var text: String {
        guard let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "md"),
              let s = try? String(contentsOf: url, encoding: .utf8) else { return "The list could not be read." }
        return s
    }
    var body: some View {
        SheetScaffold(title: "Acknowledgements", subtitle: "Open-source software in Zecky Lock it for Mac.", width: 640, height: 640, onClose: onClose) {
            ScrollView {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 12)
            }
        }
    }
}

/// "ZCASH NETWORK · Block 3,685,602 · NU8 since block 3,685,000 · a block every 25 seconds",
/// as the iPhone's Settings opens. The number moves with each new block.
private struct NetworkCard: View {
    @ObservedObject var engine: WalletEngine

    var body: some View {
        let height = engine.networkHeight
        VStack(alignment: .leading, spacing: 4) {
            Text("ZCASH NETWORK").font(Theme.text(11, weight: .semibold)).tracking(2).foregroundStyle(Theme.gold)
            Text(height > 0 ? "Block \(height.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US"))))" : "Catching up…")
                .font(Theme.serif(28, weight: .medium)).foregroundStyle(Theme.text)
                .monospacedDigit()
            if height > 0 {
                Text(height >= NetworkUpgrade.nu8Height ? "NU8 since block 3,685,000 · a block every 25 seconds"
                     : height >= NetworkUpgrade.nu7Height ? "A block every 25 seconds, since NU7" : "A block every 75 seconds")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.line))
        .accessibilityElement(children: .combine)
    }
}

/// Settings › Security › YubiKey: the key's PIN. The 25th word on a key is
/// always behind this PIN (docs/passphrase.md). Lock it only sets a first
/// PIN; it never changes or reads one. Off by default: nothing happens
/// until you press a button.
struct YubiKeyPinCard: View {
    @State private var checking = false
    @State private var state: KeyWordDevice.PinState?
    @State private var problem: String?
    @State private var pin = ""
    @State private var again = ""
    @State private var setting = false
    @State private var done = false
    @State private var showPin = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Label("The key's PIN", systemImage: "key.horizontal")
                    .font(Theme.text(13, weight: .semibold)).foregroundStyle(Theme.text)
                    .labelStyle(GoldIconLabelStyle())
                Text("A YubiKey only gives the 25th word with its PIN. Plug in one key, then check it.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                SecondaryButton(title: checking ? "Checking the key…" : "Check the YubiKey") { Task { await check() } }
                    .frame(width: 220).disabled(checking || setting)
                if let state { status(state) }
                if let problem { Text(problem).font(Theme.text(12)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true) }
            }
            .card(padding: 16)
            if let state, !state.hasPin { setPinCard(state) }
        }
    }

    @ViewBuilder private func status(_ s: KeyWordDevice.PinState) -> some View {
        if s.hasPin {
            Text(done ? "The PIN is set." : "This key has a PIN.")
                .font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.text)
            if let left = s.triesLeft {
                Text("\(left) wrong tries left before the key blocks its PIN.")
                    .font(Theme.text(12)).foregroundStyle(left < 4 ? Theme.red : Theme.muted)
            }
        } else {
            Text("This key has no PIN yet.").font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.text)
        }
    }

    private func setPinCard(_ s: KeyWordDevice.PinState) -> some View {
        let rule = KeyWordDevice.pinProblem(pin, again: again, minLength: s.minLength)
        return VStack(alignment: .leading, spacing: 10) {
            Label("Set a PIN", systemImage: "lock")
                .font(Theme.text(13, weight: .semibold)).foregroundStyle(Theme.text)
                .labelStyle(GoldIconLabelStyle())
            VStack(alignment: .leading, spacing: 6) {
                Text("Digits, letters or both: a longer PIN is safer.")
                Text("Write the PIN down and keep it apart from your 24 words.")
                Text("No one can show a forgotten PIN: not Lock it, not Yubico.")
                Text("3 wrong tries in a row: unplug the key and plug it in again.")
                Text("8 wrong tries in a row: the PIN is blocked. Only a reset helps, and a reset wipes the key's logins, including the copy of your 25th word.")
            }
            .font(Theme.text(12)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                pinField("PIN: at least \(s.minLength) digits or letters", text: $pin)
                Button { showPin.toggle() } label: {
                    Image(systemName: showPin ? "eye.slash" : "eye").foregroundStyle(Theme.gold)
                }
                .buttonStyle(.plain)
                .help(showPin ? "Hide the PIN" : "Show the PIN")
            }
            pinField("The same PIN again", text: $again)
            if !pin.isEmpty, !again.isEmpty, let rule {
                Text(rule).font(Theme.text(12)).foregroundStyle(Theme.red)
            }
            PrimaryButton(title: setting ? "Setting the PIN…" : "Set the PIN", enabled: rule == nil && !setting) { Task { await setPin() } }
                .frame(width: 220)
        }
        .card(padding: 16)
    }

    /// Hidden by default; the eye shows both fields, to avoid typing mistakes.
    @ViewBuilder private func pinField(_ title: String, text: Binding<String>) -> some View {
        Group {
            if showPin {
                TextField(title, text: text).autocorrectionDisabled().font(.system(size: 14, design: .monospaced))
            } else {
                SecureField(title, text: text)
            }
        }
        .textFieldStyle(.roundedBorder).frame(width: 300)
    }

    private func check() async {
        checking = true; problem = nil; done = false
        defer { checking = false }
        do { state = try await KeyWordDevice.pinState() }
        catch { state = nil; problem = String(describing: error) }
    }

    private func setPin() async {
        guard KeyWordDevice.pinProblem(pin, again: again, minLength: state?.minLength ?? 4) == nil else { return }
        setting = true; problem = nil
        defer { setting = false }
        do {
            try await KeyWordDevice.setFirstPin(pin)
            pin = ""; again = ""; showPin = false
            state = try await KeyWordDevice.pinState()
            done = true
        } catch { problem = String(describing: error) }
    }
}

/// Settings › Security › YubiKey: which 25th words sit on which key. Lock it
/// keeps only a note (wallet name, date, entry ID), never the word. Check a
/// key to see what it holds; from there copy a word to a spare key or remove
/// it from this key. Every step needs the key's PIN and a touch.
struct YubiKeyCopiesCard: View {
    @State private var notes = KeyWordKeys.all
    @State private var pin = ""
    @State private var showPin = false
    @State private var working: String?
    @State private var found: [KeyWordDevice.Found] = []
    @State private var problem: String?
    @State private var done: String?
    /// Copying to a spare: the word read from the first key, held only
    /// until it is stored on the spare or the page closes.
    @State private var copying: KeyWordDevice.Found?
    @State private var confirmRemove: KeyWordDevice.Found?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("25th words on keys", systemImage: "key.horizontal.fill")
                .font(Theme.text(13, weight: .semibold)).foregroundStyle(Theme.text)
                .labelStyle(GoldIconLabelStyle())
            if notes.isEmpty {
                Text("No 25th word is on a key yet. Choose \u{201C}Yes, with a YubiKey\u{201D} when you create a wallet.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(notes, id: \.credentialID) { n in
                        HStack {
                            Text(n.walletName ?? "A wallet").font(Theme.text(13, weight: .medium)).foregroundStyle(Theme.text)
                            Spacer()
                            Text("added \(n.added.formatted(date: .abbreviated, time: .omitted)) · entry \(short(n.credentialID))")
                                .font(Theme.text(11)).foregroundStyle(Theme.muted)
                        }
                    }
                }
                Text("This is Lock it's own note. A key itself holds no names: check a key to see what is on it.")
                    .font(Theme.text(11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(Theme.line)
            if let copying {
                Text("Copy \u{201C}\(first(copying.word))\u{201D} to a spare key").font(Theme.text(13, weight: .semibold)).foregroundStyle(Theme.text)
                Text("Unplug the first key. Plug in the spare (it needs its own PIN: set it above). Type the spare's PIN, then touch it twice.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Plug in one key and type its PIN to see which 25th words it holds.")
                    .font(Theme.text(12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Group {
                    if showPin { TextField("The key's PIN", text: $pin).autocorrectionDisabled().font(.system(size: 14, design: .monospaced)) }
                    else { SecureField("The key's PIN", text: $pin) }
                }
                .textFieldStyle(.roundedBorder).frame(width: 240)
                Button { showPin.toggle() } label: {
                    Image(systemName: showPin ? "eye.slash" : "eye").foregroundStyle(Theme.gold)
                }
                .buttonStyle(.plain).help(showPin ? "Hide the PIN" : "Show the PIN")
            }
            HStack(spacing: 10) {
                if copying != nil {
                    SecondaryButton(title: working ?? "Store on the spare key") { Task { await storeOnSpare() } }
                        .frame(width: 240).disabled(working != nil || pin.isEmpty)
                    QuietButton(title: "Cancel") { copying = nil; pin = "" }.frame(width: 120)
                } else {
                    SecondaryButton(title: working ?? "Check a key") { Task { await check() } }
                        .frame(width: 200).disabled(working != nil || pin.isEmpty)
                }
            }
            if copying == nil, !found.isEmpty {
                Text("This key holds:").font(Theme.text(12, weight: .semibold)).foregroundStyle(Theme.text)
                ForEach(found.indices, id: \.self) { i in
                    let f = found[i]
                    HStack(spacing: 10) {
                        Text("\u{201C}\(first(f.word))\u{201D}").font(.system(size: 13, design: .monospaced))
                        Text(KeyWordKeys.name(of: f.registered.credentialID) ?? "not in Lock it's note")
                            .font(Theme.text(12)).foregroundStyle(Theme.muted)
                        Spacer()
                        Button("Copy to a spare key") { copying = f; found = []; pin = ""; done = nil }
                            .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold)
                        Button("Remove from this key") { confirmRemove = f }
                            .buttonStyle(.plain).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.red)
                    }
                }
            }
            if let done { Text(done).font(Theme.text(12, weight: .medium)).foregroundStyle(Theme.gold).fixedSize(horizontal: false, vertical: true) }
            if let problem { Text(problem).font(Theme.text(12)).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true) }
        }
        .card(padding: 16)
        .onDisappear { pin = ""; found = []; copying = nil }
        .alert(removeTitle, isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button("Cancel", role: .cancel) { confirmRemove = nil }
            Button("Remove", role: .destructive) { if let f = confirmRemove { Task { await remove(f) } }; confirmRemove = nil }
        } message: {
            Text(removeMessage)
        }
    }

    private func short(_ d: Data) -> String { d.prefix(3).map { String(format: "%02x", $0) }.joined() }
    private func first(_ w: String) -> String { String(w.split(separator: " ").first ?? "") + " …" }

    private var removeTitle: String { "Remove this 25th word from the key?" }
    private var removeMessage: String {
        guard let f = confirmRemove else { return "" }
        let name = KeyWordKeys.name(of: f.registered.credentialID)
        let others = KeyWordKeys.all.filter { $0.walletName == name && $0.credentialID != f.registered.credentialID && name != nil }
        let base = "The copy is wiped from this key. Type the PIN and touch the key once more."
        return others.isEmpty
            ? base + " Lock it knows of no other key with this word: after this, only your paper copy opens the wallet."
            : base + " Your other key keeps its copy."
    }

    private func check() async {
        working = "Touch the key when it blinks…"; problem = nil; done = nil
        defer { working = nil }
        do { found = try await KeyWordDevice.read(pin: pin) }
        catch { found = []; problem = String(describing: error) }
    }

    private func remove(_ f: KeyWordDevice.Found) async {
        working = "Touch the key when it blinks…"; problem = nil; done = nil
        defer { working = nil }
        do {
            try await KeyWordDevice.remove(f.registered, pin: pin)
            KeyWordKeys.forget(f.registered.credentialID)
            notes = KeyWordKeys.all
            found.removeAll { $0.registered.credentialID == f.registered.credentialID }
            done = "Removed from this key."
        } catch { problem = String(describing: error) }
    }

    private func storeOnSpare() async {
        guard let f = copying else { return }
        working = "Touch the key when it blinks…"; problem = nil; done = nil
        defer { working = nil }
        do {
            var registered = try await KeyWordDevice.storeOnSpare(f.word, pin: pin, notOn: f.registered.credentialID)
            registered.walletName = KeyWordKeys.name(of: f.registered.credentialID) ?? "A wallet"
            KeyWordKeys.add(registered)
            notes = KeyWordKeys.all
            copying = nil; pin = ""; showPin = false
            done = "Stored on the spare key and read back: it matches."
        } catch { problem = String(describing: error) }
    }
}
