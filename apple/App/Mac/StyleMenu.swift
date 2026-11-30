import SwiftUI
import CascadeKit

/// The Style menu's tabs, under Flutter's names (style_menu.dart styleTabs).
enum StyleTab: String, CaseIterable, Identifiable {
    case appearance, nowPlaying, lyrics, crossfade, presets
    var id: Self { self }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .nowPlaying: "Now Playing"
        case .lyrics: "Lyrics"
        case .crossfade: "Crossfade"
        case .presets: "Presets"
        }
    }
}

/// The Style menu, as the desktop's customization editor and Flutter's StyleMenu: tabs for
/// the look, Now Playing, the lyrics, crossfade and presets. With a song playing it sits inside
/// Now Playing beside the live lyrics (NowPlayingOverlay's editor), so a change shows at once;
/// with nothing playing it opens as a sheet. Every control saves as it changes.
struct StyleMenu: View {
    @Binding var tab: StyleTab
    /// Beside the lyrics. Alone, a line says to play something to see the look change.
    var live: Bool
    var onClose: (() -> Void)?
    @AppStorage(MacNowPlayingUI.layoutKey) private var npLayout = MacNowPlayingUI.Layout.bar
    @AppStorage("cascade.showArtStack") private var showArtStack = true
    @AppStorage(MacNowPlayingUI.hidesTitleBarKey) private var npHidesTitleBar = true
    @AppStorage(MacZoom.key) private var zoom = 1.0
    @AppStorage(GlassButtonStyle.key) private var buttonStyle = GlassButtonStyle.overlay
    @AppStorage("cascade.compactTitleBar") private var compactTitleBar = true
    @Environment(AppState.self) private var state

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // Not a segmented Picker: AppKit's won't shrink below its widest label, so it ran
                // past both edges of the 380-460 pt column beside the lyrics.
                PillTabs(items: StyleTab.allCases, selection: $tab, title: \.title)
                if let onClose {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .buttonStyle(.hover)
                        .keyboardShortcut(.cancelAction)
                        .help("Close the Style menu")
                        .accessibilityLabel("Close the Style menu")
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            if !live {
                Text("Play something to see the look change: the lyrics and Now Playing need a song to show it.")
                    .scaledFont(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.bottom, 4)
            }
            Form { content }
                .formStyle(CxFormStyle())
                .scrollContentBackground(.hidden)
                .id(tab)
        }
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .appearance:
            Section("Mode") { ThemeModePicker() }
            ThemeColorSections()
            Section("Font") { ThemeFontPicker() }
            Section {
                Picker("Buttons", selection: $buttonStyle) {
                    ForEach(GlassButtonStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("How page buttons show their names: over their neighbors, making room, or always")
            }
            Section {
                Toggle("Compact title bar", isOn: $compactTitleBar)
            } footer: {
                Text("One short row with the window buttons in it, as on the desktop app")
            }
            Section {
                Picker("Interface size", selection: $zoom) {
                    ForEach(MacZoom.steps, id: \.self) { Text("\(Int((($0) * 100).rounded()))%").tag($0) }
                }
            } footer: {
                Text("Everything, bigger or smaller. View > Zoom In and Zoom Out too.")
            }
        case .nowPlaying:
            Section("Layout") {
                Picker("Layout", selection: $npLayout) {
                    Text("Player bar stays").tag(MacNowPlayingUI.Layout.bar)
                    Text("Controls under the art").tag(MacNowPlayingUI.Layout.under)
                    Text("Focus").tag(MacNowPlayingUI.Layout.focus)
                }
                // Flutter's key and wording, so the apps share it.
                Toggle("Show what's next behind the art", isOn: $showArtStack)
                if npLayout == .bar {
                    Toggle("Hide the title bar", isOn: $npHidesTitleBar)
                }
            }
            NowPlayingBackgroundSection()
        case .lyrics:
            LyricsSettingsSection()
            LyricKnobSections()
        case .crossfade:
            Section {
                LabeledContent("Crossfade length") {
                    let seconds = state.player?.crossfadeSeconds ?? 0
                    Text(seconds > 0 ? "\(Int(seconds)) s" : "Off")
                }
            } footer: {
                Text("Change in Settings > Playback.")
            }
            DisplaySettingsSection()
        case .presets:
            SharePresetSection()
        }
    }
}

/// The Style menu on its own, for when nothing is playing (Flutter's _StandaloneStyle).
struct StandaloneStyleMenu: View {
    @State var tab: StyleTab
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        StyleMenu(tab: $tab, live: false) { dismiss() }
            .frame(width: 520, height: 640)
            .background(Cx.bg)
    }
}
