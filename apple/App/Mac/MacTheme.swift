import SwiftUI
import AppKit
import CascadeKit

/// The Theme panel's settings as the app lives with them: Dark or Light, the gradient whose
/// end is the accent, the album-art accent that replaces it, the UI font, and the two
/// Now Playing background knobs. Shared and long-lived (like StyleTuning) so the panel, the
/// overlay and the app's tint all read one copy. Saved under the desktop's store keys with
/// the desktop's value shapes (`theme` and `npTuning` as JSON strings, `uiFont` as a JSON
/// object string), so the settings import is a copy.
@MainActor
@Observable
final class MacTheme {
    static let shared = MacTheme()

    var settings: ThemeSettings {
        didSet {
            if !layering {
                // Under a server style, only what is the person's own (ServerStyle.ownTheme).
                let d = UserDefaults.standard
                d.set(serverStyle.ownTheme(settings, stored: d.string(forKey: "cascade.theme")).encoded(), forKey: "cascade.theme")
            }
            // Turning art accent off drops what the last cover gave, so the gradient is what shows.
            if !settings.albumArt { art = nil }
        }
    }

    /// Background dim, blend and (kept for the import) lyric scale.
    var tuning: NPTuning.Values {
        didSet {
            guard !layering else { return }
            let d = UserDefaults.standard
            d.set(serverStyle.ownTuning(tuning, stored: d.string(forKey: "cascade.npTuning")), forKey: "cascade.npTuning")
        }
    }

    /// The server's look (CascadeKit's ServerStyle), layered over the stored
    /// settings by applyServerStyle and never saved into them.
    private(set) var serverStyle = ServerStyle.off
    @ObservationIgnored private var layering = false
    /// The server enforces the colors and background: the panel shows them locked.
    var colorsLocked: Bool { serverStyle.themePart == .force }

    func applyServerStyle(_ style: ServerStyle) {
        serverStyle = style
        let d = UserDefaults.standard
        let storedTheme = d.string(forKey: "cascade.theme"), storedTuning = d.string(forKey: "cascade.npTuning")
        let look = style.layered(theme: ThemeSettings(stored: storedTheme), colorsSet: ServerStyle.colorsSet(stored: storedTheme),
                                 tuning: NPTuning.Values(stored: storedTuning), tuningSet: ServerStyle.TuningSet(stored: storedTuning))
        layering = true
        settings = look.theme
        tuning = look.tuning
        layering = false
    }

    private(set) var fontPreset: String
    private(set) var fontCustom: String

    /// What the playing cover gave the theme, while album-art accent is on.
    private(set) var art: ArtTheme?

    private init() {
        let d = UserDefaults.standard
        settings = ThemeSettings(stored: d.string(forKey: "cascade.theme"))
        tuning = NPTuning.Values(stored: d.string(forKey: "cascade.npTuning"))
        var preset = "system", custom = ""
        if let data = d.string(forKey: "cascade.uiFont")?.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            preset = AppFont.validPreset(object["preset"] as? String)
            custom = object["custom"] as? String ?? ""
        }
        fontPreset = preset
        fontCustom = custom
        // On by default here, where nothing is saved yet. Not CascadeKit's default: the server
        // style's "set their own colors" test (ServerStyle.colorsSet) is shared with the
        // desktop and Flutter, and reads a stored albumArt as a choice.
        if d.string(forKey: "cascade.theme") == nil { settings.albumArt = true }
    }

    func setFont(preset: String, custom: String) {
        fontPreset = AppFont.validPreset(preset)
        fontCustom = String(custom.prefix(60))
        let object: [String: Any] = ["preset": fontPreset, "custom": fontCustom]
        if let data = try? JSONSerialization.data(withJSONObject: object) {
            UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: "cascade.uiFont")
        }
    }

    var isLight: Bool { settings.mode == .light }

    /// The accent end of the gradient, or the cover's while album-art accent is on and
    /// one has been worked out, darkened in Light so it reads as text. It drives the app's tint.
    var accentHex: String {
        let end = settings.albumArt ? (art?.end ?? settings.gradEnd) : settings.gradEnd
        return isLight ? HexColor.readableOnLight(end) : end
    }
    var accent: Color { Color(hex: accentHex) }
    /// The cover's accent while album-art accent is on and has one: page washes, the sidebar
    /// and the player bar take a tint of it. Nil otherwise, and they keep their own colors.
    var artTint: Color? { settings.albumArt && art != nil ? accent : nil }
    /// The heart's pink when a song is a favorite, in the player bar, the overlay and the miniplayer.
    static let favorite = Color(red: 1, green: 0.42, blue: 0.54)

    var font: AppFont.Resolved { AppFont.resolve(preset: fontPreset, custom: fontCustom) }

    /// Palette for the playing cover under the current theme, then its accent. One extraction
    /// serves the accent and the Now Playing background (CoverPalettes caches it), so the two
    /// can never disagree about the cover's colour.
    func refreshArt(itemId: String?, client: JellyfinClient?) async {
        guard settings.albumArt, let itemId, let client else { return }
        let colors = await CoverPalettes.palette(for: itemId, client: client, light: isLight)
        guard !Task.isCancelled, settings.albumArt else { return }
        // No cover (or none that decoded) leaves the gradient's accent, rather than the grey
        // an ArtTheme gives a monochrome cover.
        let next = colors.isEmpty ? nil : ArtTheme(from: colors)
        if next != art { art = next }
    }
}

extension Color {
    /// `#rrggbb`; anything else is the default accent's waterfall blue, never a crash.
    init(hex: String) {
        let c = HexColor.rgb(hex) ?? (0x7c, 0xc4, 0xff)
        self.init(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
    }

    /// Back to `#rrggbb` in sRGB, for the colour pickers.
    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .systemPurple
        return HexColor.string(r: Int((ns.redComponent * 255).rounded()), g: Int((ns.greenComponent * 255).rounded()),
                               b: Int((ns.blueComponent * 255).rounded()))
    }
}

/// Applies the theme to a window's content: Dark or Light, the accent as the tint, and the UI
/// font. Put on the root of every window that should follow it (the main window and Settings
/// get it from CascadeApp). A custom or serif family sets the default text font, so it
/// reaches text that does not pick a style of its own; the monospace choice is a design, which
/// reaches every style.
struct MacThemed: ViewModifier {
    @Environment(AppState.self) private var state
    private var theme: MacTheme { .shared }

    func body(content: Content) -> some View {
        let artId = state.player?.item.map { $0.albumId ?? $0.id }
        content
            .tint(theme.accent)
            .preferredColorScheme(theme.isLight ? .light : .dark)
            .modifier(FontChoice(font: theme.font))
            .task(id: "\(artId ?? "")|\(theme.settings.albumArt)|\(theme.isLight)") {
                await theme.refreshArt(itemId: artId, client: state.client)
            }
    }
}

private struct FontChoice: ViewModifier {
    let font: AppFont.Resolved
    func body(content: Content) -> some View {
        switch font {
        case .system: content
        case .monospaced: content.fontDesign(.monospaced)
        case .family(let name): content.font(.custom(name, size: NSFont.systemFontSize))
        }
    }
}

extension View {
    /// The Theme panel's look, for the root of a window's content.
    func macThemed() -> some View { modifier(MacThemed()) }
}
