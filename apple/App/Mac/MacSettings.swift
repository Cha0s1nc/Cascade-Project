import SwiftUI
import CascadeKit

/// The one path each shared setting goes through. Settings and the first-run
/// wizard both call these rather than each persisting a value themselves, so
/// there is nowhere for the two to drift apart (renderer.js's setCrossfadeEnabled
/// and friends).
@MainActor
enum SettingsActions {
    /// 0 is off, otherwise the fade's length (CascadeKit's range, 1 to 15).
    static func setCrossfade(seconds: Int, state: AppState) {
        let s = Crossfade.range.contains(seconds) ? seconds : 0
        state.player?.crossfadeSeconds = Double(s)
        UserDefaults.standard.set(s, forKey: "cascade.crossfadeSeconds")
    }

    static func setQuality(_ quality: StreamingQuality, state: AppState) {
        let cellular = state.player?.cellularQuality ?? StreamingQuality(stored: UserDefaults.standard.object(forKey: StreamingQuality.cellularKey))
        UserDefaults.standard.set(quality.rawValue, forKey: StreamingQuality.wifiKey)
        UserDefaults.standard.set(cellular.rawValue, forKey: StreamingQuality.cellularKey)
        state.player?.setStreamingQuality(wifi: quality, cellular: cellular)
    }

    static func setNormalization(_ mode: Normalization.Mode, state: AppState) {
        state.player?.normalization = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "cascade.normalization")
    }

    /// Whether lyric translation exists at all. Only an explicit off switches it
    /// off; missing or corrupt means on, as on the desktop.
    static var lyricsTranslationEnabled: Bool {
        UserDefaults.standard.object(forKey: "cascade.lyricsTranslationEnabled") as? Bool ?? true
    }

    static func setLyricsTranslation(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "cascade.lyricsTranslationEnabled")
    }

    /// `cascade.theme` is the Electron blob, `{mode, gradStart, gradEnd, albumArt}`
    /// as a JSON string. A change here keeps every other field as it was.
    static func theme() -> (mode: String, albumArt: Bool) {
        let t = themeBlob()
        return (t["mode"] as? String == "light" ? "light" : "dark", t["albumArt"] as? Bool ?? false)
    }

    static func setTheme(mode: String? = nil, albumArt: Bool? = nil) {
        var t = themeBlob()
        if let mode { t["mode"] = mode == "light" ? "light" : "dark" }
        if let albumArt { t["albumArt"] = albumArt }
        if let data = try? JSONSerialization.data(withJSONObject: t, options: [.sortedKeys]) {
            UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: "cascade.theme")
        }
    }

    private static func themeBlob() -> [String: Any] {
        guard let raw = UserDefaults.standard.string(forKey: "cascade.theme"),
              let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { return [:] }
        return object
    }
}

/// The six-tab Settings, shown by the Settings scene and the sidebar entry.
struct MacSettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case library, playback, lyrics, integrations, account, about
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .library: "books.vertical"
            case .playback: "play.circle"
            case .lyrics: "text.quote"
            case .integrations: "puzzlepiece.extension"
            case .account: "person.crop.circle"
            case .about: "info.circle"
            }
        }
    }

    @SceneStorage("mac.settingsTab") private var tab: Tab = .library
    @State private var width: CGFloat = 0

    /// Personality v1, as Flutter's SettingsPanel: the tabs in a pill track whose accent pill
    /// slides to the chosen one, then the tab's grouped settings at most 760 pt wide, on the
    /// page's background, in CxFormStyle's cards. No page tint: see CxFormStyle.
    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Group {
                switch tab {
                case .library: LibraryTab()
                case .playback: PlaybackTab()
                case .lyrics: LyricsTab()
                case .integrations: IntegrationsTab()
                case .account: AccountTab()
                case .about: AboutTab()
                }
            }
            .scrollContentBackground(.hidden)
            .contentMargins(.horizontal, max(0, (width - 760) / 2), for: .scrollContent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Whole points: at a zoom other than 1 the margins nudged the measured width by a
            // fraction, which moved the margins again, halving toward x.5 forever (a 98% CPU hang).
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        }
        .background(Cx.bg)
        .frame(minWidth: 520, idealWidth: 640, minHeight: 420, idealHeight: 580)
        .onAppear {
            // No focus grab here: focusing the strip as the page opened made both of the
            // player bar's sliders draw their keyboard ring. A click on a tab focuses it.
            #if DEBUG
            // Test hook for looking at a tab without clicking: `-cascade.settingsTab playback`.
            if let raw = UserDefaults.standard.string(forKey: "cascade.settingsTab"), let t = Tab(rawValue: raw) { tab = t }
            #endif
        }
    }

    private var tabBar: some View {
        PillTabs(items: Tab.allCases, selection: $tab, title: \.title, symbol: \.symbol, commandNumbers: true)
            .padding(.top, 22).padding(.bottom, 12)
    }
}

/// Flutter's PillTabs (controls.dart): the tabs in a pill track whose accent pill slides to the
/// chosen one. Settings' tab strip and the Style menu's. Arrow keys move between tabs while the
/// strip has focus, as the desktop's tab list does; with `commandNumbers`, Command-1 to 9 jump
/// straight to one. Labels shrink rather than run past a narrow column (Flutter's FittedBox).
struct PillTabs<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    var symbol: ((Item) -> String)? = nil
    var commandNumbers = false
    @FocusState private var focused: Bool
    @State private var hovered: Item?
    @Namespace private var pill
    @Environment(\.uiScale) private var zoom

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                let on = selection == item
                Button {
                    withAnimation(Motion.settle(Motion.slow)) { selection = item }
                    focused = true
                } label: {
                    HStack(spacing: 6) {
                        if let symbol { Image(systemName: symbol(item)).font(.system(size: 12 * zoom, weight: .semibold)) }
                        Text(title(item)).font(.cxBody(12.5 * zoom, .semibold))
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(on ? Cx.ink : hovered == item ? Cx.text : Cx.text2)
                    .padding(.horizontal, (symbol == nil ? 10 : 14) * zoom).padding(.vertical, 6 * zoom)
                    .background {
                        if on {
                            Capsule().fill(Cx.accent)
                                .shadow(color: Cx.accentTint, radius: 5, y: 2)
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? item : (hovered == item ? nil : hovered) }
                .keyboardShortcut(commandNumbers && index < 9 ? KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command) : nil)
                .accessibilityLabel(title(item))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Cx.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Cx.line))
        .frame(maxWidth: .infinity)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        guard let i = items.firstIndex(of: selection) else { return .ignored }
        withAnimation(Motion.settle(Motion.slow)) { selection = items[(i + delta + items.count) % items.count] }
        return .handled
    }
}

// MARK: - Library

private struct LibraryTab: View {
    @Environment(AppState.self) private var state
    @State private var scanStatus: String?
    @State private var refreshed = false

    var body: some View {
        Form {
            OfflineModeSection()
            // Offline the libraries listed are the downloads', and a change
            // would overwrite the saved choice; a scan needs the server.
            if !state.isOffline {
                LibrarySettingsSection()
                // The desktop's two rows, kept apart so which is which is never in doubt: Scan
                // asks the server (admins only), Refresh only reloads what Cascade shows.
                Section {
                    LabeledContent {
                        Button("Scan Server") { scan() }.disabled(!state.isAdmin)
                    } label: {
                        Text("Scan library on server")
                        Text(scanStatus ?? (state.isAdmin
                            ? "Looks for files added or removed outside Jellyfin. Runs in the background; results show up once it finishes."
                            : "Needs a Jellyfin admin account."))
                    }
                    LabeledContent {
                        Button(refreshed ? "Refreshed" : "Refresh Now") {
                            state.libraryMutated()
                            refreshed = true
                        }
                    } label: {
                        Text("Refresh app")
                        Text("Reloads songs, albums, artists, playlists, movies, shows and Home from what the server has now.")
                    }
                } header: {
                    Text("Maintenance")
                }
            }
        }
        .formStyle(CxFormStyle())
    }

    private func scan() {
        guard state.isAdmin, let client = state.client else { return }
        scanStatus = "Starting a scan\u{2026}"
        Task {
            do {
                _ = try await client.postRaw("/Library/Refresh", body: String?.none)
                scanStatus = "Scan started. New and removed files show up once it finishes."
            } catch {
                scanStatus = "Could not start a scan: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Playback

private struct PlaybackTab: View {
    @Environment(AppState.self) private var state
    @AppStorage("cascade.autoSkipSegments") private var autoSkipSegments = false
    @State private var crossfade = 0
    @State private var crossfadeLength = 6

    var body: some View {
        Form {
            if let player = state.player {
                Section {
                    Picker("Streaming quality", selection: Binding(get: { player.streamingQuality }, set: { SettingsActions.setQuality($0, state: state) })) {
                        ForEach(StreamingQuality.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Volume normalization", selection: Binding(get: { player.normalization }, set: { SettingsActions.setNormalization($0, state: state) })) {
                        Text("Off").tag(Normalization.Mode.off)
                        Text("By Track").tag(Normalization.Mode.track)
                        Text("By Album").tag(Normalization.Mode.album)
                    }
                    Toggle("Crossfade", isOn: Binding(get: { crossfade > 0 }, set: { on in
                        crossfade = on ? crossfadeLength : 0
                        SettingsActions.setCrossfade(seconds: crossfade, state: state)
                    }))
                    if crossfade > 0 {
                        LabeledContent("Length") {
                            HStack {
                                Slider(value: Binding(get: { Double(crossfadeLength) }, set: {
                                    crossfadeLength = Int($0.rounded())
                                    crossfade = crossfadeLength
                                    SettingsActions.setCrossfade(seconds: crossfadeLength, state: state)
                                }), in: Double(Crossfade.range.lowerBound)...Double(Crossfade.range.upperBound), step: 1)
                                    .frame(width: 180)
                                    .tint(Cx.accent)
                                    .accessibilityLabel("Crossfade length")
                                Text("\(crossfadeLength) s").monospacedDigit().frame(width: 36, alignment: .trailing)
                            }
                        }
                    }
                } header: {
                    Text("Playback")
                } footer: {
                    Text("Below the original, the server converts to AAC at that rate; it applies from the next track. Normalization evens out loudness using the server's scan (Jellyfin's LUFS scan has to be on); By Album keeps an album's own dynamics. Crossfade blends the end of each song into the next; off keeps albums gapless.")
                }

                DisplaySettingsSection()
                OutputDeviceSettings()
                RadioSettingsSection()
                Section {
                    Toggle("Auto-skip intros and credits", isOn: $autoSkipSegments)
                } header: {
                    Text("Video")
                } footer: {
                    Text("Skips an intro or the end credits as soon as it starts, once each. Needs Jellyfin 10.10 or later with something that finds them, such as the Intro Skipper plugin. The Skip button still shows when this is off.")
                }

                Section {
                    EQPanel(title: "Music", profile: Binding(get: { state.equalizer(for: .music) }, set: { state.setEqualizer($0, for: .music) }))
                } header: {
                    Text("Equalizer")
                } footer: {
                    Text("Works on songs streamed at Original quality and on downloads; a lower streaming quality plays flat. While it is on, quiet tracks are also turned up by volume normalization. It costs gapless playback: expect a short pause, about a quarter second, between tracks.")
                }
                Section {
                    EQPanel(title: "Video", profile: Binding(get: { state.equalizer(for: .video) }, set: { state.setEqualizer($0, for: .video) }))
                } footer: {
                    Text("Its own curve for movies and shows, so a music preset does not follow you into a film.")
                }
            }
        }
        .formStyle(CxFormStyle())
        .onAppear {
            crossfade = Int(state.player?.crossfadeSeconds ?? 0)
            if crossfade > 0 { crossfadeLength = crossfade }
        }
    }
}

// MARK: - Lyrics

private struct LyricsTab: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Form {
            // Only with the plugin: without it, server-only would mean no
            // lyrics at all, so the waterfall runs whatever this says.
            if state.cascadePluginApi != nil {
                Section {
                    Toggle("Server-only lyrics", isOn: $state.serverOnlyLyrics)
                } footer: {
                    Text(state.serverOnlyLyrics
                         ? "Lyrics come only from Cascade Server: Spicy Lyrics, then lyrics saved on the server."
                         : "Cascade also asks Kugou, LRCLIB and Jellyfin, which sends each song's title and artist to Kugou and LRCLIB.")
                }
            } else {
                // As the desktop: shown, off, and saying why, rather than gone.
                Section {
                    Toggle("Server-only lyrics", isOn: .constant(false)).disabled(true)
                } footer: {
                    Text("Needs the Cascade Server plugin, which was not found on this server. Without it, lyrics come from Kugou, LRCLIB and Jellyfin.")
                }
            }
            LyricsSettingsSection()
        }
        .formStyle(CxFormStyle())
    }
}

// MARK: - Integrations

private struct IntegrationsTab: View {
    var body: some View {
        Form {
            DiscordSettingsSection()
            WaterfallSettingsSection()
        }
        .formStyle(CxFormStyle())
    }
}

// MARK: - Account

private struct AccountTab: View {
    @Environment(AppState.self) private var state
    @State private var username: String?
    @State private var confirmingSignOut = false

    @State private var quickConnectEnabled = false
    @State private var approveCode = ""
    @State private var isApproving = false
    @State private var approveStatus: (ok: Bool, message: String)?

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var repeatPassword = ""
    @State private var isChanging = false
    @State private var passwordStatus: (ok: Bool, message: String)?
    @State private var changingPassword = false
    @State private var approvingDevice = false
    /// Read once: the section stays put while headers are edited inside it.
    @State private var usesProxy = !ProxyConnection.shared.currentHeaders.isEmpty || ClientIdentity.chosen != nil

    private var passwordProblem: String? {
        if newPassword.isEmpty { return nil }
        return newPassword == repeatPassword ? nil : "The new passwords do not match."
    }

    var body: some View {
        Form {
            Section("Account") {
                LabeledContent("Server", value: state.config?.url ?? "")
                LabeledContent("Signed in as") {
                    HStack(spacing: 12) {
                        Text(username ?? "")
                        Button("Sign Out\u{2026}", role: .destructive) { confirmingSignOut = true }
                    }
                }
                CxButtonRow {
                    EmptyView()
                } buttons: {
                    Button("Change Password\u{2026}") { changingPassword = true }
                    Button("Quick Connect\u{2026}") { approvingDevice = true }
                        .help(quickConnectEnabled ? "Sign another device in with its code" : "Quick Connect is off on this server")
                }
            }

            // The headers a reverse proxy in front of the server needs, as on the desktop's
            // Account page. Only when the sign-in used them: nobody else has anything to change here.
            if usesProxy { ProxySettingsSection() }
        }
        .formStyle(CxFormStyle())
        .confirmationDialog("Sign out?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await state.signOut() } }
        }
        .sheet(isPresented: $changingPassword, onDismiss: {
            currentPassword = ""; newPassword = ""; repeatPassword = ""; passwordStatus = nil
        }) {
            AccountSheet(title: "Change Password", note: "Changes the password on the server. This device stays signed in; other devices keep their sessions until they sign out.") {
                CxFieldRow("Current password", text: $currentPassword, prompt: "Required", secure: true)
                CxFieldRow("New password", text: $newPassword, prompt: "Required", secure: true)
                CxFieldRow("Repeat new password", text: $repeatPassword, prompt: "Required", secure: true)
                    .onSubmit { changePassword() }
                CxButtonRow {
                    if let message = passwordProblem ?? passwordStatus?.message {
                        Text(message)
                            .foregroundStyle(passwordProblem == nil && passwordStatus?.ok == true ? Color.green : Color.red)
                    }
                } buttons: {
                    Button(isChanging ? "Changing\u{2026}" : "Change Password") { changePassword() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(isChanging || newPassword.isEmpty || passwordProblem != nil)
                }
            }
        }
        .sheet(isPresented: $approvingDevice, onDismiss: { approveCode = ""; approveStatus = nil }) {
            AccountSheet(title: "Quick Connect", note: quickConnectEnabled
                         ? "Signs another device in as you. Enter the Quick Connect code it shows."
                         : "Quick Connect is turned off on this server. An administrator can turn it on in the Jellyfin dashboard under General.") {
                CxFieldRow("Code", text: $approveCode, prompt: "The code on the other device")
                    .accessibilityIdentifier("approveCode")
                    .onSubmit { approve() }
                    .disabled(!quickConnectEnabled)
                CxButtonRow {
                    if let approveStatus {
                        Text(approveStatus.message).foregroundStyle(approveStatus.ok ? Color.green : Color.red)
                    }
                } buttons: {
                    Button(isApproving ? "Approving\u{2026}" : "Approve") { approve() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!quickConnectEnabled || isApproving || QuickConnect.normalizedCode(approveCode) == nil)
                }
            }
        }
        .task {
            guard let client = state.client else { return }
            username = state.username
            if username == nil, let userId = state.config?.userId, let me: JfAuthUser = try? await client.get("/Users/\(userId)") {
                username = me.name
                state.username = me.name
            }
            if let url = state.config?.url { quickConnectEnabled = await QuickConnect.isEnabled(serverUrl: url) }
        }
    }

    /// Guarded here as well as disabled: a disabled button is not the only way
    /// in (return key, accessibility actions).
    private func approve() {
        guard !isApproving, let code = QuickConnect.normalizedCode(approveCode), let client = state.client else { return }
        isApproving = true
        approveStatus = nil
        Task {
            do {
                try await client.authorizeQuickConnect(code: code)
                approveStatus = (true, "Approved. The other device is signing in.")
                approveCode = ""
            } catch {
                approveStatus = (false, error.localizedDescription)
            }
            isApproving = false
        }
    }

    private func changePassword() {
        guard !isChanging, !newPassword.isEmpty, passwordProblem == nil, let client = state.client else { return }
        isChanging = true
        passwordStatus = nil
        let (current, new) = (currentPassword, newPassword)
        Task {
            do {
                try await client.changePassword(current: current, new: new)
                passwordStatus = (true, "Password changed.")
                currentPassword = ""; newPassword = ""; repeatPassword = ""
            } catch {
                passwordStatus = (false, error.localizedDescription)
            }
            isChanging = false
        }
    }
}

/// A small sheet off the Account tab: one settings card, a note under it, and Done.
private struct AccountSheet<Rows: View>: View {
    let title: String
    let note: String
    @ViewBuilder let rows: Rows
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.display(17, .semibold)).foregroundStyle(Cx.text)
            Form { Section { rows } footer: { Text(note) } }
                .formStyle(CxFormStyle(scrolls: false))
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Cx.bg)
    }
}

// MARK: - About

private struct AboutTab: View {
    @Environment(AppState.self) private var state
    @State private var beta = UpdateService.shared.betaChannel
    @State private var confirmingSwitch = false
    private let updates = UpdateService.shared

    private var statusText: String {
        switch updates.status {
        case .idle: ""
        case .checking: "Checking\u{2026}"
        case .upToDate: "Cascade is up to date."
        case .available(let v): "Version \(v) is available."
        case .failed(let message): "Could not check: \(message)"
        }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: state.appVersion)
            }
            if Telemetry.available { TelemetrySection() }
            Section {
                Toggle("Beta updates", isOn: Binding(get: { beta }, set: {
                    beta = $0
                    UserDefaults.standard.set($0, forKey: "cascade.betaUpdates")
                }))
                CxButtonRow {
                    Text(statusText).foregroundStyle(Cx.text3)
                } buttons: {
                    Button("Check for Updates") { Task { await updates.check(manual: true) } }
                        .disabled(updates.status == .checking)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Beta builds arrive first and may be rough. A beta build follows the beta channel unless you turn it off here.")
            }
            // Only for someone who came from the Electron build: its settings file is still there.
            if MacSettingsImport.cameFromElectron {
                Section {
                    LabeledContent("Switch back to the Electron build") {
                        Button("Switch Back\u{2026}") { confirmingSwitch = true }
                            .disabled(updates.status == .checking)
                    }
                } header: {
                    Text("Electron build")
                } footer: {
                    #if DEBUG
                    Text("Replaces this app with the Electron build and carries your settings across. Debug builds do not write the Electron settings file unless CASCADE_ELECTRON_CONFIG points at one.")
                    #else
                    Text("Replaces this app with the Electron build and carries your settings across.")
                    #endif
                }
            }
        }
        .formStyle(CxFormStyle())
        .confirmationDialog("Switch to the Electron build?", isPresented: $confirmingSwitch, titleVisibility: .visible) {
            Button("Download the Electron Build") { Task { await updates.prepareSwitchBack() } }
        } message: {
            Text("Cascade will download the Electron build, save your settings for it, and replace this app.")
        }
    }
}
