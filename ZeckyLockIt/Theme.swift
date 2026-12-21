import AppKit
import CoreText
import SwiftUI

/// Zecky's look, the same palettes as the iPhone app: deep ink with warm
/// gold, or warm paper with a deeper gold. Colours follow the appearance.
enum Theme {
    enum Mode: String, CaseIterable, Identifiable {
        case dark, light, auto
        var id: Self { self }
        var label: String {
            switch self {
            case .dark: return "Dark"
            case .light: return "Light"
            case .auto: return "Same as this Mac"
            }
        }
    }

    static var mode: Mode {
        get { Mode(rawValue: UserDefaults.standard.string(forKey: "theme.mode") ?? "dark") ?? .dark }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "theme.mode"); apply(newValue) }
    }

    /// Sets the whole app's appearance, sheets and menus included.
    static func apply(_ mode: Mode) {
        switch mode {
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .auto: NSApp.appearance = nil
        }
    }

    private static func pair(_ dark: UInt32, _ light: UInt32) -> Color {
        func c(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua ? c(light) : c(dark)
        })
    }

    static let ink = pair(0x14161C, 0xF6F2EA)
    static let surface = pair(0x1C1F27, 0xFFFFFF)
    static let line = pair(0x2A2E39, 0xE0D9CB)
    static let gold = pair(0xD4A657, 0xA9792B)
    static let onGold = pair(0x14161C, 0xFFFFFF)
    static let text = pair(0xF2EFE8, 0x1B1D24)
    static let muted = pair(0x9A9CA5, 0x6A6D78)
    static let green = pair(0x7FB58A, 0x3C7A50)
    static let red = pair(0xD9705F, 0xB4472F)
    /// The dimmed layer behind "Really open the lock?".
    static let scrim = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .aqua
            ? NSColor.black.withAlphaComponent(0.35) : NSColor(srgbRed: 0.04, green: 0.04, blue: 0.055, alpha: 0.8)
    })
    /// The lock's metal and name plate stay the same in both themes.
    static let metalGold = Color(red: 0xD4 / 255, green: 0xA6 / 255, blue: 0x57 / 255)
    static let plateInk = Color(red: 0x14 / 255, green: 0x16 / 255, blue: 0x1C / 255)

    /// Newsreader (brand serif) and Inter (text), bundled with the app under
    /// the SIL Open Font License. Registered for this app only.
    static func registerFonts() {
        let names = ["Newsreader-Regular", "Newsreader-Medium", "Inter-Regular", "Inter-Medium", "Inter-SemiBold"]
        for name in names {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    /// The serif for balances and titles.
    static func serif(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom(weight == .regular ? "Newsreader-Regular" : "Newsreader-Medium", fixedSize: size)
    }

    /// The text face.
    static func text(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch weight {
        case .semibold, .bold, .heavy, .black: return .custom("Inter-SemiBold", fixedSize: size)
        case .medium: return .custom("Inter-Medium", fixedSize: size)
        default: return .custom("Inter-Regular", fixedSize: size)
        }
    }
}

/// A gold, full-width primary button.
/// The main action: polished brass with engraved text (the button rule:
/// brass for the main action, gold text for others, grey for the way back,
/// red for Erase).
struct PrimaryButton: View {
    let title: String
    var enabled = true
    let action: () -> Void

    private static func c(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.text(14, weight: .semibold))
                .foregroundStyle(Self.c(0x3A2A0C))
                .shadow(color: Self.c(0xFFF3D1).opacity(0.55), radius: 0, y: 1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(stops: [
                            .init(color: Self.c(0xF6E2B0), location: 0),
                            .init(color: Self.c(0xD9AE5F), location: 0.48),
                            .init(color: Self.c(0xB88A3E), location: 0.52),
                            .init(color: Self.c(0x9C7330), location: 1),
                        ], startPoint: .top, endPoint: .bottom))
                )
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Self.c(0x5E4519).opacity(0.8), lineWidth: 1))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).inset(by: 1.5).stroke(Self.c(0xFFF3D1).opacity(0.4), lineWidth: 1))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// The way back (Cancel, Back): quiet grey text.
struct QuietButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.text(14, weight: .medium))
                .foregroundStyle(hover ? Theme.text : Theme.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Done / Back / Hide in sheet headers: the way back, quiet grey text.
struct HeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.text(13, weight: .medium))
            .foregroundStyle(configuration.isPressed ? Theme.text : Theme.muted)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
    }
}

/// Other actions: gold text, a soft gold wash on hover.
struct SecondaryButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.text(14, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .foregroundStyle(Theme.gold)
                .background(Theme.gold.opacity(hover ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

/// Keeps the app's windows out of screenshots, screen recordings and screen
/// sharing while this view is on screen. Used wherever the 24 words show.
/// Counted: with two hidden views open, closing one no longer shows the
/// other to a screenshot; capture comes back only when the last one closes
/// (audit WP7-01).
struct HiddenFromCapture: ViewModifier {
    @MainActor private static var open = 0

    func body(content: Content) -> some View {
        content
            .onAppear { Self.open += 1; Self.apply() }
            .onDisappear { Self.open = max(0, Self.open - 1); Self.apply() }
    }

    /// How the windows are shared with `openViews` hidden views on screen.
    static func sharing(openViews: Int) -> NSWindow.SharingType { openViews > 0 ? .none : .readOnly }

    @MainActor private static func apply() {
        let type = sharing(openViews: open)
        for window in NSApp.windows { window.sharingType = type }
    }
}

extension View {
    func hiddenFromCapture() -> some View { modifier(HiddenFromCapture()) }
}

/// The main action on the home screen, in the padlock's brass: engraved
/// text, a polished top edge, and a soft gold glow that grows on hover.
struct BrassButton: View {
    let title: String
    var icon = "lock.fill"
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    private static func c(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .bold))
                Text(title).font(Theme.text(15, weight: .semibold)).tracking(0.3)
            }
            .foregroundStyle(Self.c(0x3A2A0C))
            .shadow(color: Self.c(0xFFF3D1).opacity(0.6), radius: 0, y: 1)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(stops: [
                            .init(color: Self.c(0xF6E2B0), location: 0),
                            .init(color: Self.c(0xD9AE5F), location: 0.48),
                            .init(color: Self.c(0xB88A3E), location: 0.52),
                            .init(color: Self.c(0x9C7330), location: 1),
                        ], startPoint: .top, endPoint: .bottom))
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(hover ? 0.22 : 0.12), .clear], startPoint: .leading, endPoint: .trailing))
                }
            )
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Self.c(0x5E4519).opacity(0.8), lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).inset(by: 1.5).stroke(Self.c(0xFFF3D1).opacity(0.45), lineWidth: 1))
            .shadow(color: Self.c(0xD4A657).opacity(hover ? 0.45 : 0.22), radius: hover ? 18 : 10, y: 5)
            .scaleEffect(hover ? 1.015 : 1)
            .opacity(enabled ? 1 : 0.5)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
    }
}
