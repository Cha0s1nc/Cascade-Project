import SwiftUI
import CascadeKit

struct SettingsView: View {
    @Environment(AppState.self) private var state
    @State private var libraries: [JfItem] = []
    @State private var selected: Set<String> = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var confirmingSignOut = false
    #if os(iOS)
    @State private var accountAsking = AccountsSection.Asking()
    #endif
    @State private var username: String?
    @State private var quickConnectEnabled = false
    @State private var approveCode = ""
    @State private var isApproving = false
    @State private var approveStatus: (ok: Bool, message: String)?
    @AppStorage("cascade.autoSkipSegments") private var autoSkipSegments = false

    var body: some View {
        #if os(macOS)
        // The Mac's Settings is the six-tab one, wherever it is opened from.
        MacSettingsView()
            .navigationTitle("Settings")
        #else
        phoneBody
        #endif
    }

    /// What the sign out question adds when it does not lead to the sign-in screen.
    private var nextAccount: String? {
        #if os(iOS)
        state.accounts.list.first { !$0.signedOut && $0.id != state.accounts.activeId }?.username.map { "You\u{2019}ll go on as \($0)." }
        #else
        nil
        #endif
    }

    /// The Downloads row's value: how much is saved.
    private var downloadsSummary: String {
        guard let offline = state.offline, !offline.index.collections.isEmpty else { return "None" }
        return ByteCountFormatter.string(fromByteCount: Int64(offline.index.totalBytes), countStyle: .file)
    }

    /// A short list of pages, like the Mac's six tabs and the system's own Settings, rather
    /// than every option in one long scroll.
    @ViewBuilder private var phoneBody: some View {
        List {
            Group {
            #if os(iOS)
            AccountsSection(asking: $accountAsking)
            OfflineModeSection()
            Section {
                NavigationLink(value: AppRoute.downloads) {
                    LabeledContent { Text(downloadsSummary) } label: { Label("Downloads", systemImage: "arrow.down.circle") }
                }
            }
            #endif

            Section {
                // Offline the list is the downloads' libraries, and a change
                // here would overwrite the saved choice: it waits for the server.
                if !state.isOffline {
                    page("Library", "square.stack") { libraryPage }
                }
                if state.player != nil {
                    page("Playback", "play.circle") { playbackPage }
                }
                #if os(iOS)
                page("Now Playing", "sparkles") { DisplaySettingsSection() }
                #endif
                // Only with the plugin: without it, server-only would mean no
                // lyrics at all, so the waterfall runs whatever this says.
                if state.cascadePluginApi != nil {
                    page("Lyrics", "quote.bubble") { lyricsPage }
                }
                page("Account", "person.crop.circle") { accountPage }
            }

            if !state.isOffline {
                Section {
                    NavigationLink {
                        WaterfallView()
                    } label: {
                        LabeledContent {
                            Text(state.waterfall?.isActive == true
                                 ? (state.waterfall?.role == .host ? "Hosting" : "In a Room") : "Off")
                        } label: {
                            Label("Waterfall", systemImage: "person.2.wave.2")
                        }
                    }
                } footer: {
                    Text("Listen along with others on this server.")
                }
            }

            Section {
                Button("Sign Out", role: .destructive) {
                    confirmingSignOut = true
                }
            }

            Section("About") {
                LabeledContent("Edition", value: cascadeEdition)
                LabeledContent("Version", value: state.appVersion)
            }
            if Telemetry.available { TelemetrySection() }
            }
            .cxListRows()
        }
        .navigationTitle("Settings")
        #if os(iOS)
        .accountQuestions($accountAsking)
        #endif
        .confirmation("Sign out?", isPresented: $confirmingSignOut, message: nextAccount) {
            Button("Sign Out", role: .destructive) {
                Task { await state.signOut() }
            }
        }
        .task {
            guard let client = state.client else { return }
            selected = Set(state.config?.libraryIds ?? [])
            username = state.username
            if username == nil, let userId = state.config?.userId,
               let me: JfAuthUser = try? await client.get("/Users/\(userId)") {
                username = me.name
                state.username = me.name
            }
            // Every music library, not musicLibraries(): that one is filtered
            // to the current selection, so after picking one library the
            // others vanished from this list and could never be picked again.
            // Asks the server directly, not through the client: not offline.
            if let url = state.config?.url, !state.isOffline {
                quickConnectEnabled = await QuickConnect.isEnabled(serverUrl: url)
            }
            do { libraries = try await client.views().filter { $0.collectionType == "music" } }
            catch { self.error = error.localizedDescription }
            isLoading = false
        }
    }

    private func page<Content: View>(_ title: String, _ symbol: String,
                                     @ViewBuilder _ content: () -> Content) -> some View {
        NavigationLink {
            List { Group { content() }.cxListRows() }.navigationTitle(title).cxPageBackground()
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    @ViewBuilder private var libraryPage: some View {
        Section {
            LoadingOverlay(isLoading: isLoading, error: error, isEmpty: libraries.isEmpty,
                           emptyTitle: "No music libraries")
            ForEach(libraries) { library in
                Toggle(library.name ?? "Unknown", isOn: Binding(
                    get: { isOn(library.id) },
                    set: { setEnabled(library.id, $0) }
                ))
                // The last library cannot be switched off: with nothing
                // left there is nothing to browse.
                .disabled(isOn(library.id) && enabledCount == 1)
            }
        } header: {
            Text("Music Libraries")
        } footer: {
            Text(selected.isEmpty
                 ? "Showing all libraries."
                 : "Showing \(selected.count) of \(libraries.count) libraries.")
        }
        #if os(tvOS)
        // iOS has the Music / Video switch at the top left of every tab; the TV has no room for one.
        Section {
            @Bindable var state = state
            Picker("Browse", selection: $state.browseMode) {
                Text("Music").tag(AppState.BrowseMode.music)
                Text("Movies and Shows").tag(AppState.BrowseMode.video)
            }
        } footer: {
            Text("Which library the tabs show.")
        }
        #endif
    }

    @ViewBuilder private var playbackPage: some View {
        if let player = state.player {
            Section {
                Picker(qualityTitle, selection: Binding(
                    get: { player.streamingQuality },
                    set: { setQuality(wifi: $0, cellular: player.cellularQuality) }
                )) {
                    ForEach(StreamingQuality.allCases) { Text($0.label).tag($0) }
                }
                #if os(iOS)
                Picker("On Cellular", selection: Binding(
                    get: { player.cellularQuality },
                    set: { setQuality(wifi: player.streamingQuality, cellular: $0) }
                )) {
                    ForEach(StreamingQuality.allCases) { Text($0.label).tag($0) }
                }
                #endif
            } header: {
                Text("Streaming Quality")
            } footer: {
                Text("Below the original, the server converts to AAC at that rate. Applies from the next track.")
            }
            Section {
                Picker("Volume Normalization", selection: Binding(
                    get: { player.normalization },
                    set: {
                        player.normalization = $0
                        UserDefaults.standard.set($0.rawValue, forKey: "cascade.normalization")
                    }
                )) {
                    Text("Off").tag(Normalization.Mode.off)
                    Text("By Track").tag(Normalization.Mode.track)
                    Text("By Album").tag(Normalization.Mode.album)
                }
            } footer: {
                Text("Evens out loudness using the server's scan (Jellyfin's LUFS scan has to be on). By Album keeps an album's own dynamics. Loud tracks are turned down; quiet ones are turned up only while the equalizer is on.")
            }
            Section {
                Picker("Crossfade", selection: Binding(
                    get: { Int(player.crossfadeSeconds) },
                    set: {
                        player.crossfadeSeconds = Double($0)
                        UserDefaults.standard.set($0, forKey: "cascade.crossfadeSeconds")
                    }
                )) {
                    Text("Off").tag(0)
                    ForEach(Array(Crossfade.range), id: \.self) { Text("\($0) s").tag($0) }
                }
                NavigationLink {
                    EqualizerView()
                } label: {
                    LabeledContent("Equalizer", value: player.equalizer.enabled
                                   ? player.equalizer.presetName ?? "Custom" : "Off")
                }
            } footer: {
                Text("Crossfade blends the end of each song into the next; off keeps albums gapless.")
            }
        }
        Section {
            Toggle("Auto-Skip Intros and Credits", isOn: $autoSkipSegments)
        } header: {
            Text("Video")
        } footer: {
            Text("Skips an intro or the end credits as soon as it starts, once each. Needs Jellyfin 10.10 or later with something that finds them, such as the Intro Skipper plugin. The Skip button still shows when this is off.")
        }
    }

    @ViewBuilder private var lyricsPage: some View {
        @Bindable var state = state
        Section {
            Toggle("Server-Only Lyrics", isOn: $state.serverOnlyLyrics)
        } footer: {
            Text(state.serverOnlyLyrics
                 ? "Lyrics come only from Cascade Server: Spicy Lyrics, then lyrics saved on the server."
                 : "Cascade also asks Kugou, LRCLIB and Jellyfin, which sends each song's title and artist to Kugou and LRCLIB.")
        }
    }

    @ViewBuilder private var accountPage: some View {
        Section {
            LabeledContent("Server", value: state.config?.url ?? "")
            LabeledContent("Signed in as", value: username ?? "")
        }
        if quickConnectEnabled && !state.isOffline {
            Section {
                TextField("Code", text: $approveCode)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .textContentType(.oneTimeCode)
                    .accessibilityIdentifier("approveCode")
                    .onSubmit { approve() }
                Button(isApproving ? "Approving\u{2026}" : "Approve") { approve() }
                    .disabled(isApproving || QuickConnect.normalizedCode(approveCode) == nil)
                if let approveStatus {
                    Text(approveStatus.message)
                        .scaledFont(.caption)
                        .foregroundStyle(approveStatus.ok ? Color.green : Color.red)
                }
            } header: {
                Text("Approve a Device")
            } footer: {
                Text("Signs another device in as you. Enter the Quick Connect code it shows.")
            }
        }
        // Reverse proxy headers and the client certificate: for the few servers behind one.
        ProxySettingsSection()
    }

    /// Guarded here as well as disabled: a disabled button is not the only
    /// way in (return key, accessibility actions).
    private func approve() {
        guard !isApproving, let code = QuickConnect.normalizedCode(approveCode),
              let client = state.client else { return }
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

    #if os(iOS)
    private let qualityTitle = "On Wi-Fi"
    #else
    private let qualityTitle = "Streaming Quality"
    #endif

    private func setQuality(wifi: StreamingQuality, cellular: StreamingQuality) {
        UserDefaults.standard.set(wifi.rawValue, forKey: StreamingQuality.wifiKey)
        UserDefaults.standard.set(cellular.rawValue, forKey: StreamingQuality.cellularKey)
        state.player?.setStreamingQuality(wifi: wifi, cellular: cellular)
    }

    // Stored as the libraries to show, with EMPTY meaning all of them, so a
    // library added on the server later shows up without visiting Settings.
    // The switches present the same thing as on/off per library.
    private func isOn(_ id: String) -> Bool { selected.isEmpty || selected.contains(id) }

    private var enabledCount: Int { selected.isEmpty ? libraries.count : selected.count }

    private func setEnabled(_ id: String, _ on: Bool) {
        var enabled = selected.isEmpty ? Set(libraries.map(\.id)) : selected
        if on { enabled.insert(id) } else { enabled.remove(id) }
        guard !enabled.isEmpty else { return }
        selected = enabled.count == libraries.count ? [] : enabled
        let ids = Array(selected)
        Task { await state.setLibraries(ids) }
    }
}

#if os(iOS)
/// The iPhone's first-run setup: the desktop and Mac wizard's playback steps
/// (quality and crossfade) on one page, with cellular quality and
/// normalization beside them. The phone has no theme or library step to
/// offer. Shown once per wizard revision that brought a step it has, keyed as
/// on the other apps (`cascade.wizardSeenRevision`). Every control seeds from
/// the live value and writes as Settings does, so Done and swiping it away
/// are the same, and skipping changes nothing.
private struct PhoneSetupSheet: ViewModifier {
    @Environment(AppState.self) private var state
    @State private var presented = false

    func body(content: Content) -> some View {
        content
            .task(id: state.isSignedIn) {
                guard state.isSignedIn else { return }
                let defaults = UserDefaults.standard
                let seen = SetupWizard.seenRevision(wizardSeenRevision: defaults.object(forKey: "cascade.wizardSeenRevision"),
                                                    firstRunWizardSeen: defaults.object(forKey: "cascade.firstRunWizardSeen"))
                let steps = SetupWizard.steps(seen: seen, needsLibraryStep: false)
                if steps.contains(.crossfade) || steps.contains(.quality) || steps.contains(.telemetry), state.player != nil {
                    presented = true
                } else if seen < SetupWizard.revision {
                    // Only steps the phone does not have are new: nothing to ask.
                    markSeen()
                }
            }
            .sheet(isPresented: $presented, onDismiss: markSeen) {
                if let player = state.player { PhoneSetupView(player: player) }
            }
    }

    private func markSeen() {
        UserDefaults.standard.set(SetupWizard.revision, forKey: "cascade.wizardSeenRevision")
        UserDefaults.standard.set(true, forKey: "cascade.firstRunWizardSeen")
    }
}

private struct PhoneSetupView: View {
    let player: PlaybackService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Streaming Quality", selection: Binding(
                        get: { player.streamingQuality },
                        set: { setQuality(wifi: $0, cellular: player.cellularQuality) })) {
                        ForEach(StreamingQuality.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("On Cellular", selection: Binding(
                        get: { player.cellularQuality },
                        set: { setQuality(wifi: player.streamingQuality, cellular: $0) })) {
                        ForEach(StreamingQuality.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("Quality")
                } footer: {
                    Text("Below the original, the server converts to AAC at that rate. A lower cellular setting saves data away from Wi-Fi.")
                }
                Section {
                    Picker("Crossfade", selection: Binding(
                        get: { Int(player.crossfadeSeconds) },
                        set: {
                            player.crossfadeSeconds = Double($0)
                            UserDefaults.standard.set($0, forKey: "cascade.crossfadeSeconds")
                        })) {
                        Text("Off").tag(0)
                        ForEach(Array(Crossfade.range), id: \.self) { Text("\($0) s").tag($0) }
                    }
                    Picker("Volume Normalization", selection: Binding(
                        get: { player.normalization },
                        set: {
                            player.normalization = $0
                            UserDefaults.standard.set($0.rawValue, forKey: "cascade.normalization")
                        })) {
                        Text("Off").tag(Normalization.Mode.off)
                        Text("By Track").tag(Normalization.Mode.track)
                        Text("By Album").tag(Normalization.Mode.album)
                    }
                } header: {
                    Text("Between Songs")
                } footer: {
                    // The note about Settings is footer text, not a row of its own: in a card it read as a control.
                    Text("Crossfade blends the end of each song into the next; off keeps albums gapless. Normalization evens out loudness using the server's scan.\n\nAll of this is in Settings later, with the equalizer and lyrics options.")
                }
                if Telemetry.available { TelemetrySection() }
            }
            .navigationTitle("Set Up Cascade")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func setQuality(wifi: StreamingQuality, cellular: StreamingQuality) {
        UserDefaults.standard.set(wifi.rawValue, forKey: StreamingQuality.wifiKey)
        UserDefaults.standard.set(cellular.rawValue, forKey: StreamingQuality.cellularKey)
        player.setStreamingQuality(wifi: wifi, cellular: cellular)
    }
}

extension View {
    func phoneSetup() -> some View { modifier(PhoneSetupSheet()) }
}
#endif

/// The opt-in telemetry switch, shared by Settings on every platform and the
/// Mac's first-run wizard. Only shown while `Telemetry.available`, which is
/// false until telemetry is switched on (src/core/telemetry.ts).
struct TelemetrySection: View {
    @State private var on = Telemetry.optedIn()

    var body: some View {
        Section {
            Toggle("Share anonymous usage counts", isOn: Binding(get: { on }, set: {
                on = $0
                Telemetry.setOptIn($0)
                if $0 { Task { await Telemetry.sendIfDue() } }
            }))
        } footer: {
            Text("Once a day: a random ID made for this, the app version, edition, kind of device, and how many songs played. Never your login, server, or what you listened to. Turning it off deletes the ID.")
        }
    }
}
