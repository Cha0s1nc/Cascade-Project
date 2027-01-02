import Foundation
import Network
import Observation
import CascadeKit

/// Everything the app needs once, held in one place: who is signed in, the
/// client that talks to their server, and the player.
///
/// Screens read this from the environment. Nothing constructs its own client,
/// so there is exactly one session and one player for the whole app.
@MainActor
@Observable
final class AppState {
    private(set) var config: ServerConfig?
    private(set) var client: JellyfinClient?
    private(set) var player: PlaybackService?
    /// Which route family the server's Cascade plugin answers on, once probed.
    /// Nil until then, and stays nil when the plugin is absent: no lyrics.
    private(set) var cascadePluginApi: CascadePluginApi?
    /// Explicit marks, when the plugin offers them (ExplicitBadge reads it).
    private(set) var explicitRatings: ExplicitRatings?
    /// Makes this app a target for "play on" from other Jellyfin clients.
    private var remoteControl: RemoteControl?
    /// Listening along with others (Waterfall). One per sign-in, like the player.
    private(set) var waterfall: WaterfallSession?

    /// Music or Video: which library the tabs browse, the desktop's toggle.
    enum BrowseMode: String { case music, video }
    var browseMode = BrowseMode(rawValue: UserDefaults.standard.string(forKey: "cascade.browseMode") ?? "") ?? .music {
        didSet { UserDefaults.standard.set(browseMode.rawValue, forKey: "cascade.browseMode") }
    }

    /// The Mac's Now Playing overlay is showing.
    var nowPlayingOpen = false

    /// Bumped by Command-comma; the Mac shell shows its Settings section.
    var settingsRequests = 0

    #if os(macOS)
    /// Last session's queue, offered in a corner card rather than put back
    /// unasked. Nil once taken, dismissed or timed out.
    var restoreOffer: RestoreOffer?
    struct RestoreOffer: Identifiable {
        let id = UUID()
        let queue: RestoredQueue
        let accept: @MainActor () -> Void
    }
    #endif

    /// From the user's Policy (Permissions). False until it has been read and
    /// for any failure: gated items stay dimmed rather than offered and refused.
    private(set) var isAdmin = false
    private(set) var canDelete = false
    func setPolicy(_ policy: UserPolicy?) {
        isAdmin = Permissions.isAdmin(policy: policy)
        canDelete = Permissions.canDeleteMedia(policy: policy)
    }

    /// Bumped by `playlistMutated`; an open playlist page reloads when it changes.
    private(set) var playlistRevision = 0
    /// The one choke point every playlist write goes through (the desktop's
    /// playlistMutated): drops the Playlists list and tells open pages to
    /// reload, so no screen keeps showing what the server no longer has.
    func playlistMutated() {
        dropBrowseCache(.playlists)
        playlistRevision += 1
    }
    /// Bumped after a metadata edit or a delete so pages refetch their items.
    private(set) var libraryRevision = 0
    func libraryMutated() {
        for screen in [BrowseScreen.albums, .artists, .songs, .playlists] { dropBrowseCache(screen) }
        libraryRevision += 1
    }

    /// The movie and TV libraries browsed, apart from the music selection.
    private(set) var videoLibraries = VideoLibrarySelection()

    #if os(iOS)
    /// Everyone signed in on this phone, the active one included (see Accounts in CascadeKit).
    private(set) var accounts = Accounts(secrets: .keychain)
    #endif

    /// Internet radio: the person has confirmed their server's Live TV
    /// channels are radio stations (Jellyfin cannot say which are), the
    /// desktop's `radioEnabled`. The Radio section also needs `hasLiveTv`.
    var radioEnabled = UserDefaults.standard.bool(forKey: radioEnabledKey) {
        didSet { UserDefaults.standard.set(radioEnabled, forKey: radioEnabledKey) }
    }
    /// This account may use Live TV (its policy). False until asked, and for
    /// an account without it, where the Radio section would only 403.
    private(set) var hasLiveTv = false
    /// Whether to show Radio at all: opted in, and the account has Live TV.
    var showsRadio: Bool { radioEnabled && hasLiveTv }

    #if os(macOS)
    /// Saves and restores the queue, volume, repeat and output device.
    private var playbackPersistence: PlaybackPersistence?
    #endif

    /// The movie or episodes playing, shown full screen while set.
    var videoSession: VideoSession?
    /// The Mac's video is shrunk to a corner (or out in Picture in Picture)
    /// while the library is used; it keeps playing.
    var videoMinimized = false

    /// Plays movies or episodes in Apple's player, pausing any music first.
    func playVideo(_ items: [JfItem], startIndex: Int = 0, audioStreamIndex: Int? = nil, resume: Bool = true,
                   startTicks: Int? = nil) async {
        guard let client, let config else { return }
        // A guest's pause would go to the host (the transport gate) and stop
        // the whole room, or explain host control at an odd moment: leave the
        // room instead. A host pausing their own room is fine.
        if waterfall?.role == .guest {
            waterfall?.leave(reason: "Left the Waterfall room to play a video.")
        }
        player?.pause()
        // The video takes the lock screen until it closes.
        player?.lockScreenSuspended = true
        let session = videoSession ?? VideoSession(client: client, config: config, offline: offline)
        videoSession = session
        videoMinimized = false
        // The Video EQ curve (video agent: the music service only holds it).
        session.setEqualizer(equalizer(for: .video))
        #if os(macOS)
        session.follow(player)
        #endif
        await session.play(items, startIndex: startIndex, audioStreamIndex: audioStreamIndex, resume: resume,
                           startTicks: startTicks)
    }

    /// One tile's worth: an episode plays on through the rest of its season.
    func playVideoItem(_ item: JfItem) async {
        guard let client else { return }
        if item.type == "Episode", let series = item.seriesId,
           let season = try? await client.episodes(of: series, season: item.seasonId),
           let index = season.firstIndex(where: { $0.id == item.id }) {
            await playVideo(season, startIndex: index)
        } else {
            await playVideo([item])
        }
    }

    /// Bumped once a closed video's stopped report has landed, so pages
    /// refetch resume points and Next Up after the server has them, not
    /// before (they raced, and a page showed Play instead of Resume).
    private(set) var videoRevision = 0

    func closeVideo() {
        guard let session = videoSession else { return }
        videoSession = nil
        videoMinimized = false
        Task {
            await session.stop()
            player?.lockScreenSuspended = false
            videoRevision += 1
        }
    }

    /// Downloaded albums and playlists. One for the app's life, not per
    /// sign-in: it owns the background download session. None on tvOS.
    #if os(iOS) || os(macOS)
    let offline: OfflineLibrary? = OfflineLibrary()
    #else
    let offline: OfflineLibrary? = nil
    #endif

    /// The quality movies and episodes download at: Original on the Mac,
    /// 1080p on the iPhone (VideoQuality.platformDefault).
    var videoDownloadQuality = VideoQuality(stored: UserDefaults.standard.string(forKey: "cascade.videoDownloadQuality"),
                                            fallback: .platformDefault) {
        didSet {
            UserDefaults.standard.set(videoDownloadQuality.rawValue, forKey: "cascade.videoDownloadQuality")
            offline?.videoQuality = videoDownloadQuality
        }
    }

    /// Remove downloaded episodes a day after they are finished. On by default
    /// on the iPhone, for space, and said so wherever episodes are downloaded
    /// and beside this setting; off on the Mac (the maintainer's decision).
    var removeWatchedEpisodes = UserDefaults.standard.object(forKey: "cascade.removeWatchedEpisodes") as? Bool
        ?? AppState.removeWatchedDefault {
        didSet {
            UserDefaults.standard.set(removeWatchedEpisodes, forKey: "cascade.removeWatchedEpisodes")
            sweepWatchedEpisodes()
        }
    }

    #if os(macOS)
    static let removeWatchedDefault = false
    #else
    static let removeWatchedDefault = true
    #endif

    /// How much space downloads may take, in GB, 0 for no limit. No limit by
    /// default on the Mac; nil on the iPhone until the person answers the
    /// question asked at their first download (the plan's decision).
    var downloadLimitGB: Int? = UserDefaults.standard.object(forKey: AppState.downloadLimitKey) as? Int ?? AppState.downloadLimitDefault {
        didSet {
            UserDefaults.standard.set(downloadLimitGB, forKey: Self.downloadLimitKey)
            applyDownloadLimit()
        }
    }
    static let downloadLimitKey = "cascade.downloadLimitGB"
    static let downloadLimitChoices = [0, 5, 10, 25, 50, 100, 250]
    #if os(macOS)
    static let downloadLimitDefault: Int? = 0
    #else
    static let downloadLimitDefault: Int? = nil
    #endif
    /// The iPhone's question is showing; the download that asked waits for it.
    var askingDownloadLimit = false
    @ObservationIgnored private var afterDownloadLimit: (() async -> Void)?

    private func applyDownloadLimit() {
        let gb = downloadLimitGB ?? 0
        offline?.storageLimit = gb > 0 ? Int64(gb) << 30 : nil
    }

    /// Runs a download once the storage limit is known: at once, or after
    /// the iPhone's question is answered.
    private func whenDownloadLimitKnown(_ work: @escaping () async -> Void) async {
        guard downloadLimitGB != nil else {
            afterDownloadLimit = work
            askingDownloadLimit = true
            return
        }
        await work()
    }

    func answerDownloadLimit(_ gb: Int) {
        downloadLimitGB = gb
        askingDownloadLimit = false
        guard let work = afterDownloadLimit else { return }
        afterDownloadLimit = nil
        Task { await work() }
    }

    /// Keeps the server's play history, for comparing with when back online
    /// (OfflineSync). History and Home call it when they load.
    func snapshotHistory() {
        guard let offline, let client, !isOffline else { return }
        Task { await offline.snapshotHistory(client: client) }
    }

    /// Removes episodes finished over a day ago, when the setting is on: at
    /// sign-in, back online, and when the Downloads screen opens.
    func sweepWatchedEpisodes() {
        if removeWatchedEpisodes { offline?.removeWatched() }
    }

    /// Downloads a movie, an episode, a season or a whole show.
    func downloadVideo(_ item: JfItem, kind: OfflineLibrary.VideoKind, follow: Bool = false, burnIn: Int? = nil) async {
        guard let offline, let client, !isOffline else { return }
        await whenDownloadLimitKnown {
            await offline.downloadVideo(item, kind: kind, follow: follow, burnIn: burnIn, client: client)
            await offline.placeDownloads(client: client)
        }
    }

    /// The last message an admin sent this session from the dashboard, until closed.
    var serverMessage: ServerMessage?

    // The announcements inbox (AnnouncementsViews.swift): see "Announcements" below.
    private var projectAnnouncements: [Announcement] = []
    private var serverAnnouncements: [Announcement] = []
    private var messageAnnouncements = Announcements.parse(UserDefaults.standard.array(forKey: AppState.announcementMessagesKey), kind: .server)
    var announcementsDismissed = UserDefaults.standard.stringArray(forKey: "cascade.announcementsDismissed") ?? [] {
        didSet { UserDefaults.standard.set(announcementsDismissed, forKey: "cascade.announcementsDismissed") }
    }
    var announcementsSeen = UserDefaults.standard.stringArray(forKey: "cascade.announcementsSeen") ?? [] {
        didSet { UserDefaults.standard.set(announcementsSeen, forKey: "cascade.announcementsSeen") }
    }

    /// The other device picked in the Devices sheet: song menus offer
    /// "Play on" it while one is picked.
    var controlledDevice: (id: String, name: String)?

    /// What the plugin's Info says it can do (SpicyLyrics, Spotify links).
    private(set) var cascadePluginInfo = CascadePluginInfo()

    /// Lyrics from Cascade Server alone (SpicyLyrics, then lyrics saved on
    /// the server), never Kugou, LRCLIB or Jellyfin. On unless turned off:
    /// it is how this app always fetched, and how the desktop is set up here.
    /// Ignored while the plugin is absent, when it would mean no lyrics.
    var serverOnlyLyrics = UserDefaults.standard.object(forKey: "cascade.serverOnlyLyrics") as? Bool ?? true {
        didSet { UserDefaults.standard.set(serverOnlyLyrics, forKey: "cascade.serverOnlyLyrics") }
    }

    /// Songs this user linked by hand on this device only (item id to a
    /// Spotify id, an ISRC or an Apple Music id), for a server that does not
    /// let them link songs for everyone. Sent with each lyrics request. Read
    /// back through Spotify.anyTrackId, since stored values are not trusted.
    private(set) var localSpotifyLinks: [String: String] = {
        let raw = UserDefaults.standard.dictionary(forKey: "cascade.spotifyLinks") as? [String: String] ?? [:]
        return raw.compactMapValues(Spotify.anyTrackId)
    }()

    func setLocalSpotifyLink(itemId: String, spotifyId: String?) {
        localSpotifyLinks[itemId] = spotifyId
        UserDefaults.standard.set(localSpotifyLinks, forKey: "cascade.spotifyLinks")
    }

    /// Smart playlists made on this device (the desktop keeps them locally
    /// too: Jellyfin has no such thing). Validated when read back.
    private(set) var smartPlaylists = SmartPlaylist.stored(in: .standard)

    /// Adds the playlist, or replaces the one with its id.
    func saveSmartPlaylist(_ playlist: SmartPlaylist) {
        guard let playlist = playlist.validated() else { return }
        if let i = smartPlaylists.firstIndex(where: { $0.id == playlist.id }) {
            smartPlaylists[i] = playlist
        } else {
            smartPlaylists.append(playlist)
        }
        UserDefaults.standard.set(SmartPlaylist.encodeList(smartPlaylists), forKey: "cascade.smartPlaylists")
    }

    func deleteSmartPlaylist(id: String) {
        smartPlaylists.removeAll { $0.id == id }
        UserDefaults.standard.set(SmartPlaylist.encodeList(smartPlaylists), forKey: "cascade.smartPlaylists")
    }

    /// Bumped when a song's lyrics are worth asking for again (a Spotify link
    /// changed on the server).
    var lyricsRevision = 0

    var isSignedIn: Bool { client != nil }

    /// Each browse screen's list, owned here rather than by the screen. A
    /// screen's own .task is cancelled the moment it disappears (a tab switch,
    /// or opening a detail page), so a library that takes a while to page in
    /// never finished while the user moved around, and every return started
    /// again from an empty screen. Loaded here, a list keeps filling in the
    /// background and coming back shows whatever has arrived. Keyed by the
    /// screen and everything its list depends on (library selection, sort,
    /// filter). Memory only, for this session: pull to refresh drops a
    /// screen's lists, a playlist write drops Playlists', and signing out
    /// drops them all. Ignored by observation: screens observe the BrowseList
    /// they are handed, not this dictionary.
    @ObservationIgnored private var browseLists: [BrowseCacheKey: BrowseList] = [:]

    /// The list for this screen and key, starting its load if there is none
    /// yet or the last one failed. Asking for a new key cancels the screen's
    /// other unfinished loads, so flicking through sorts does not leave a
    /// queue of whole-library fetches running.
    ///
    /// `localSort` is the server sortBy this key asks for, when the list is the
    /// whole library in that order. Then a whole list already loaded for the
    /// same screen, libraries and filter in another order is re-sorted here
    /// instead of fetched again: changing the sort is instant after the first
    /// load, as the desktop's is.
    func browseList(_ screen: BrowseScreen, _ key: BrowseKey, localSort: String? = nil,
                    load: @escaping @MainActor (BrowseList) async throws -> Void) -> BrowseList {
        let cacheKey = BrowseCacheKey(screen: screen, key: key)
        if let list = browseLists[cacheKey], list.error == nil { return list }
        if let localSort, sortsLikeServer(localSort),
           let source = browseLists.first(where: { other, list in
               other.screen == screen && list.isWholeList && list.isComplete && list.error == nil
                   && other.key.libraries == key.libraries && other.key.filter == key.filter
                   && other.key.generation == key.generation
           })?.value {
            let list = BrowseList()
            list.items = sortedLikeServer(source.items, sortBy: localSort, sortOrder: key.direction.serverValue)
            list.isWholeList = true
            list.isComplete = true
            list.isLoading = false
            list.nextStart = source.nextStart
            browseLists[cacheKey] = list
            return list
        }
        for (other, list) in browseLists where other.screen == screen && !list.isComplete {
            list.task?.cancel()
            browseLists[other] = nil
        }
        let list = BrowseList()
        list.isWholeList = localSort != nil
        browseLists[cacheKey] = list
        list.task = Task {
            do {
                try await load(list)
                list.isComplete = !Task.isCancelled
            } catch {
                if !Task.isCancelled { list.error = error.localizedDescription }
            }
            list.isLoading = false
        }
        return list
    }

    func dropBrowseCache(_ screen: BrowseScreen) {
        for (key, list) in browseLists where key.screen == screen {
            list.task?.cancel()
            browseLists[key] = nil
        }
    }

    /// Unique per install. A constant here would make every Cascade look like
    /// the same device to the server, so remote control could not target one of
    /// them and two installs would collide in the session list.
    static var deviceId: String {
        let key = "cascade.deviceId"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }

    init() {
        #if os(macOS)
        // Before restore(): the Electron app's session and device id, when
        // there is one to bring across, are what it should find.
        MacSettingsImport.runOnce()
        #endif
        // Last session's server style, so the look is right before sign-in
        // finishes; refreshServerStyle replaces it once the plugin answers.
        applyServerStyle(ServerStyle.parse(UserDefaults.standard.data(forKey: Self.serverStyleKey) ?? Data()))
        // Before restore() builds the client: a proxy that wants a header refuses
        // even the first request without it.
        ProxyConnection.shared.setHeaders(ProxyHeaderStore.load())
        ProxyConnection.shared.setServer(UserDefaults.standard.string(forKey: "cascade.serverUrl"))
        offline?.onChange = { [weak self] in self?.offlineCatalogChanged() }
        offline?.videoQuality = videoDownloadQuality
        applyDownloadLimit()
        restore()
        watchNetwork()
        Task { await refreshProjectAnnouncements() }
        // And again every 5 minutes (the feed's own cache time) while the app
        // runs, so a post shows without a relaunch. The sleep counts time the
        // app spent suspended, so coming back after a while fetches at once.
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(300))
                guard let self else { return }
                await self.refreshProjectAnnouncements()
                await self.refreshServerAnnouncements()
            }
        }
    }

    /// Bring back the last session without asking for a password again.
    ///
    /// ponytail: optimistic. A token revoked server-side since last launch
    /// leaves every screen showing a 401 until the user signs out from
    /// Settings. Add a 401 interceptor that clears the session automatically if
    /// that turns out to happen in practice rather than in theory.
    private func restore(token: String? = nil) {
        guard let token = token ?? Keychain.get("token"),
              let url = UserDefaults.standard.string(forKey: "cascade.serverUrl"),
              let userId = UserDefaults.standard.string(forKey: "cascade.userId")
        else { return }
        let libraryIds = UserDefaults.standard.stringArray(forKey: "cascade.libraryIds") ?? []
        adopt(ServerConfig(url: url, token: token, userId: userId,
                           libraryIds: libraryIds, deviceId: Self.deviceId))
    }

    func signIn(server: String, username: String, password: String) async throws {
        let deviceId = signInDeviceId(server: server, username: username)
        let auth = try await authenticate(serverUrl: server, username: username,
                                          password: password, appVersion: appVersion,
                                          deviceId: deviceId)
        await persist(server: server, auth: auth, deviceId: deviceId)
    }

    /// Finish a QuickConnect sign-in once the code has been approved. Saves the
    /// session exactly as a password sign-in does, so restore() cannot tell
    /// them apart.
    /// `deviceId` is the one the code was asked for with (signInDeviceId).
    func signIn(server: String, quickConnectSecret secret: String, deviceId: String) async throws {
        let auth = try await QuickConnect.authenticate(serverUrl: server, secret: secret,
                                                       appVersion: appVersion, deviceId: deviceId)
        await persist(server: server, auth: auth, deviceId: deviceId)
    }

    /// The device id to sign in with. With several accounts each has its own, since the
    /// server ends a session when another starts under the same one.
    func signInDeviceId(server: String, username: String?) -> String {
        #if os(iOS)
        _ = Self.deviceId   // made on the very first sign-in, for that account to keep
        return accounts.deviceId(server: server, username: username)
        #else
        return Self.deviceId
        #endif
    }

    /// The signed-in user's display name, for Settings. Saved at sign-in;
    /// Settings fills it in for sessions signed in before it was saved.
    var username: String? {
        get { UserDefaults.standard.string(forKey: "cascade.username") }
        set {
            UserDefaults.standard.set(newValue, forKey: "cascade.username")
            #if os(iOS)
            if let newValue, let id = accounts.activeId { accounts.rename(id, newValue) }
            #endif
        }
    }

    private func persist(server: String, auth: JfAuthResult, deviceId: String) async {
        #if os(iOS)
        // Another account's session, until now.
        if isSignedIn { await closeSession() }
        accounts.signedIn(server: server, userId: auth.user.id, username: auth.user.name,
                          deviceId: deviceId, token: auth.accessToken)
        openActiveAccount(token: auth.accessToken)
        #else
        username = auth.user.name
        let server = server.hasSuffix("/") ? String(server.dropLast()) : server
        ProxyConnection.shared.setServer(server)
        let config = ServerConfig(url: server, token: auth.accessToken,
                                  userId: auth.user.id, deviceId: Self.deviceId)
        Keychain.set(config.token, for: "token")
        UserDefaults.standard.set(config.url, forKey: "cascade.serverUrl")
        UserDefaults.standard.set(config.userId, forKey: "cascade.userId")
        adopt(config)
        #endif
    }

    #if os(iOS)
    // MARK: Accounts

    /// Starts the session of whoever Accounts says is active, with their settings. `token`
    /// when it is at hand: a sign-in works even if the keychain refused to keep it.
    private func openActiveAccount(token: String? = nil) {
        smartPlaylists = SmartPlaylist.stored(in: .standard)
        videoLibraries = VideoLibrarySelection()
        ProxyConnection.shared.setHeaders(ProxyHeaderStore.load())
        ProxyConnection.shared.setServer(UserDefaults.standard.string(forKey: "cascade.serverUrl"))
        restore(token: token)
    }

    func switchAccount(to account: Account) async {
        guard account.id != accounts.activeId, !account.signedOut else { return }
        await closeSession()
        if !accounts.makeActive(account.id) {
            // Its token is gone (the keychain does not move to a new phone): back to this one.
            debugLog("no token for \(account.username ?? account.id)")
        }
        openActiveAccount()
    }

    /// Forgets an account on this phone: its sign-in, settings and downloads.
    func removeAccount(_ account: Account) async {
        guard account.id != accounts.activeId else { return }
        if let token = Keychain.get("token.\(account.id)") {
            // The server forgets the session too, if it can be reached. Nothing waits for it.
            let client = JellyfinClient(config: ServerConfig(url: account.server, token: token, userId: account.userId,
                                                             deviceId: account.deviceId))
            Task { _ = try? await client.postRaw("/Sessions/Logout", body: String?.none, timeout: 10) }
        }
        accounts.remove(account.id)
        if !accounts.list.contains(where: { $0.userId == account.userId }) { offline?.forget(account.userId) }
    }

    /// The sign-in screen is about to open over this session.
    func beginAddingAccount(again: Account? = nil) {
        accounts.beginAdding(again: again?.id)
        ProxyConnection.shared.setHeaders(ProxyHeaderStore.load())
    }

    /// It closed: signed in, which has settled all this already, or not.
    func endAddingAccount() {
        accounts.endAdding()
        ProxyConnection.shared.setHeaders(ProxyHeaderStore.load())
        ProxyConnection.shared.setServer(config?.url)
    }
    #endif

    func signOut() async {
        #if os(macOS)
        playbackPersistence?.stop(clearingSavedQueue: true)
        playbackPersistence = nil
        restoreOffer = nil
        #endif
        await closeSession()
        #if os(iOS)
        // On with another account when one is signed in here, else the sign-in screen.
        if let next = accounts.signOut() { _ = accounts.makeActive(next.id) }
        openActiveAccount()
        #else
        Keychain.remove("token")
        UserDefaults.standard.removeObject(forKey: "cascade.userId")
        UserDefaults.standard.removeObject(forKey: "cascade.libraryIds")
        UserDefaults.standard.removeObject(forKey: "cascade.username")
        #endif
    }

    /// Stops everything that belongs to the session: the music, the downloads, the lists.
    /// Whoever calls it starts another or clears the sign-in without waiting for anything
    /// in between, so the sign-in screen never flashes past on a switch.
    private func closeSession() async {
        await player?.stop()
        probeTask?.cancel()
        probeTask = nil
        // A dropped server is this account's business; the switch is a setting
        // and stays. Not through setOfflineState, which would start this
        // account's online services on the way out.
        if offlineState == .unreachable {
            offlineState = .online
            OfflineGate.shared.set(.online)
            await offline?.setPaused(false)
        }
        // Stops this account's downloads and hides them from whoever is next.
        offline?.setOwner(nil)
        config = nil
        client = nil
        player = nil
        remoteControl?.stop()
        remoteControl = nil
        waterfall?.leave()
        waterfall = nil
        hasLiveTv = false
        setPolicy(nil)
        closeVideo()
        controlledDevice = nil
        cascadePluginApi = nil
        explicitRatings = nil
        cascadePluginInfo = .init()
        serverAnnouncements = []
        for list in browseLists.values { list.task?.cancel() }
        browseLists = [:]
    }

    /// Which music libraries to browse. Empty means all of them.
    ///
    /// Updates the existing client rather than going through `adopt`, which
    /// would build a new PlaybackService and stop whatever is playing. Changing
    /// a browsing preference in Settings has no business interrupting a track.
    ///
    /// The client is updated BEFORE the published config changes: screens
    /// reload when the config's library list changes, and reloading first
    /// meant querying the client while it still held the old selection.
    func setLibraries(_ ids: [String]) async {
        guard var config else { return }
        config.libraryIds = ids
        UserDefaults.standard.set(ids, forKey: "cascade.libraryIds")
        await client?.update(config: config)
        self.config = config
    }

    private func adopt(_ config: ServerConfig) {
        self.config = config
        // This account's downloads; another's are never listed or resumed.
        // First, so a client that starts in Offline Mode has them to answer from.
        offline?.setOwner(config.userId)
        let client = JellyfinClient(config: config, offlineCatalog: isOffline ? offline?.index ?? OfflineIndex() : nil)
        self.client = client
        let onFailure: @Sendable (Int?) -> Void = { [weak self] status in Task { @MainActor in self?.checkForDrop(status) } }
        Task { await client.onFailure(onFailure) }
        // Favorites and played marks made in Offline Mode are queued for later.
        let offline = self.offline
        Task { await client.onOfflineWrite { change in await offline?.recordChange(change) } }
        // Rebuilt with the client so the player never holds a stale token or a
        // stale library selection.
        let player = PlaybackService(client: client, config: config)
        #if os(iOS)
        player.preloadsAhead = true
        #endif
        #if DEBUG
        // `-cascade.startMuted YES`: play while testing without a sound, with -cascade.noReports
        // keeping the plays off the server.
        if UserDefaults.standard.bool(forKey: "cascade.startMuted") { player.setMuted(true) }
        // `-cascade.noPreloadAhead YES`: how track changes went without it, to compare.
        if UserDefaults.standard.bool(forKey: "cascade.noPreloadAhead") { player.preloadsAhead = false }
        #endif
        player.setStreamingQuality(
            wifi: StreamingQuality(stored: UserDefaults.standard.object(forKey: StreamingQuality.wifiKey)),
            cellular: StreamingQuality(stored: UserDefaults.standard.object(forKey: StreamingQuality.cellularKey)))
        player.normalization = Normalization.Mode(
            rawValue: UserDefaults.standard.string(forKey: "cascade.normalization") ?? "") ?? .off
        player.equalizer = EQProfile.decode(UserDefaults.standard.data(forKey: "cascade.eq"))
        // Stored values are clamped: 0 (off) or the settings range.
        let fade = UserDefaults.standard.integer(forKey: "cascade.crossfadeSeconds")
        player.crossfadeSeconds = Crossfade.range.contains(fade) ? Double(fade) : 0
        player.offline = offline
        player.videoEqualizer = EQProfile.decode(UserDefaults.standard.data(forKey: EQKind.video.storageKey))
        // The music service's media keys and remote commands stay out of the
        // way while a video is on. Read from the session itself, so no way of
        // closing a video can leave them dead.
        player.isVideoActive = { [weak self] in self?.videoSession != nil }
        self.player = player
        #if os(macOS)
        playbackPersistence?.stop()
        playbackPersistence = PlaybackPersistence(player: player, client: client)
        playbackPersistence?.offerRestore = { [weak self] queue, accept in
            self?.restoreOffer = RestoreOffer(queue: queue, accept: accept)
        }
        playbackPersistence?.start()
        #endif
        waterfall?.leave()
        waterfall = WaterfallSession(client: client, player: player)
        remoteControl?.stop()
        remoteControl = nil
        hasLiveTv = false
        setPolicy(nil)   // a previous account's rights must not outlive it
        // Offline these come from the catalog (the engine answers /Users/{id}).
        Task {
            let policy = try? await client.userPolicy()
            if self.client === client { setPolicy(policy) }
        }
        Task {
            let access = (try? await client.hasLiveTvAccess()) ?? false
            if self.client === client { hasLiveTv = access }
        }
        cascadePluginApi = nil
        explicitRatings = nil
        cascadePluginInfo = .init()
        if isOffline {
            // The system may have carried last session's transfers on.
            Task { await offline?.setPaused(true) }
        } else {
            startOnlineServices()
        }
    }

    /// What only works with the server: being a cast target, the plugin's
    /// lyrics and style, sending what happened offline, and keeping the
    /// catalog's library list, user and placements current. At sign-in, and
    /// again each time Offline Mode turns off.
    private func startOnlineServices() {
        guard let client, let player, let config else { return }
        if let offline {
            Task {
                // First: it compares the server's history before anything
                // this app sends can add to it.
                await offline.sync(client: client)
                await offline.resume(client: client)
                if let views = try? await client.views(), self.client === client { offline.setLibraries(views) }
                if let user = try? await client.get("/Users/\(config.userId)", as: OfflineIndex.User.self),
                   self.client === client { offline.setUser(user) }
                await offline.placeDownloads(client: client)
                await offline.syncFollowed(client: client)
                self.sweepWatchedEpisodes()
                await self.refreshExpiredLyrics(client: client)
            }
        }
        // Castable from other Jellyfin clients for as long as this player lives.
        remoteControl?.stop()
        remoteControl = RemoteControl(client: client, player: player)
        // Messages an admin sends from Jellyfin's dashboard (ServerMessageCard shows them).
        remoteControl?.onMessage = { [weak self] message in
            self?.serverMessage = message
            Task { await self?.keepServerMessage(message) }
        }
        // A cast and a Waterfall room never both drive this player: the room
        // wins, and remote volume is refused in one (see Ownership).
        remoteControl?.ownership = { [weak self] in
            let room = self?.waterfall
            return OwnershipState(waterfallActive: room?.isActive ?? false, waterfallIsHost: room?.role == .host,
                                  guestAddsAllowed: room?.guestAddsAllowed)
        }
        remoteControl?.start()
        Task {
            let (probe, api, info) = await client.probeCascadePlugin()
            // 'unknown' counts as present: a network hiccup must not hide
            // lyrics for the whole session. A wrong guess just 404s per track.
            if probe != .absent, self.client === client {
                cascadePluginApi = api
                cascadePluginInfo = info
                if info.capabilities.contains("explicit") { explicitRatings = ExplicitRatings(client: client) }
            }
            // Also with no plugin: a style cached from another server goes.
            if self.client === client { await refreshServerStyle() }
            if self.client === client { await refreshServerAnnouncements() }
        }
    }

    // MARK: Offline Mode

    private static let offlineSwitchKey = "cascade.offlineMode"

    /// Online, the Settings switch (manual, kept across launches), or no
    /// server (unreachable, probed until it answers). OfflineMode.swift has
    /// the rules; this acts on them.
    private(set) var offlineState: OfflineState = {
        let state: OfflineState = UserDefaults.standard.bool(forKey: AppState.offlineSwitchKey) ? .manual : .online
        OfflineGate.shared.set(state)
        return state
    }()
    var isOffline: Bool { OfflineMode.isOffline(offlineState) }
    @ObservationIgnored private var probeAttempt = 0
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var checkingDrop = false
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    /// The interfaces the last path had, to tell a network switch from a repeat.
    @ObservationIgnored private var lastRoute: String?

    /// The Settings switch. Stays on across launches until turned off.
    func setOfflineSwitch(_ on: Bool) async {
        // The history as it stands, so going back online can tell whether
        // anyone played anything elsewhere meanwhile.
        if on, !isOffline, let offline, let client { await offline.snapshotHistory(client: client) }
        UserDefaults.standard.set(on, forKey: Self.offlineSwitchKey)
        await setOfflineState(OfflineMode.next(offlineState, .setSwitch(on)))
    }

    /// Moves to a state. Offline, the client answers from the downloads and
    /// transfers stop; back online, what needs the server starts again and
    /// every screen reloads from it.
    private func setOfflineState(_ next: OfflineState) async {
        let before = offlineState
        guard next != before else { return }
        offlineState = next
        OfflineGate.shared.set(next)
        if OfflineMode.isOffline(next) {
            await offline?.setPaused(true)
            await client?.setOfflineCatalog(offline?.index ?? OfflineIndex())
            remoteControl?.stop()
            remoteControl = nil
            if waterfall?.isActive == true { waterfall?.leave(reason: "Left the Waterfall room: Offline Mode is on.") }
        } else {
            await client?.setOfflineCatalog(nil)
            await offline?.setPaused(false)
            startOnlineServices()
        }
        if !OfflineMode.isOffline(before) || !OfflineMode.isOffline(next) { libraryMutated() }
        if next == .unreachable { scheduleProbe(reset: true) } else { probeTask?.cancel(); probeTask = nil }
        if OfflineMode.updateCheckDue(from: before, to: next) { Task { await refreshProjectAnnouncements() } }
        #if os(macOS)
        if OfflineMode.updateCheckDue(from: before, to: next) { UpdateService.shared.checkWhenBackOnline() }
        #endif
    }

    /// Downloads an album or playlist, then finds each song's lyrics the way
    /// the lyrics view would and keeps them with it, so they show offline.
    func download(_ item: JfItem) async {
        guard let offline, let client, !isOffline else { return }
        await whenDownloadLimitKnown {
            await offline.download(item, client: client)
            await offline.placeDownloads(client: client)
            await self.keepLyrics(for: offline.tracks(of: item.id), client: client)
        }
    }

    /// Two at a time, to keep the lyrics sources and the plugin from seeing a
    /// burst; stops if the app goes offline partway. Songs that already have
    /// lyrics saved (in another download) are not asked again.
    /// SpicyLyrics saved with a download stop showing after 25 days; back
    /// online they are asked for again (a new answer resets the days, or
    /// another source's never expires) or dropped, never kept for good.
    private func refreshExpiredLyrics(client: JellyfinClient) async {
        guard let offline else { return }
        let expired = offline.index.expiredLyricsTrackIds(now: Date()).compactMap { offline.index.tracks[$0]?.item }
        if !expired.isEmpty { await keepLyrics(for: expired, client: client, dropMissing: true) }
    }

    /// `dropMissing`: a track nothing answers for loses what was stored.
    private func keepLyrics(for tracks: [JfItem], client: JellyfinClient, dropMissing: Bool = false) async {
        guard let offline else { return }
        let plugin = cascadePluginApi.map { (api: $0, info: cascadePluginInfo) }
        let serverOnly = serverOnlyLyrics
        let userAgent = lyricsUserAgent
        let wanted = tracks.filter { offline.index.lyrics(of: $0.id, now: Date()) == nil }
        for start in stride(from: 0, to: wanted.count, by: 2) {
            guard !isOffline, self.client === client else { return }
            let pair = wanted[start..<min(start + 2, wanted.count)].map { item in
                (item.id, LyricsWaterfall.Track(id: item.id, title: item.name ?? "",
                                                artist: item.albumArtist ?? item.artists?.first ?? "", album: item.album ?? "",
                                                durationSeconds: Double(item.runTimeTicks ?? 0) / Double(Lyrics.ticksPerSecond)),
                 localSpotifyLinks[item.id])
            }
            await withTaskGroup(of: (String, LyricsResult?).self) { group in
                for (id, track, spotifyId) in pair {
                    group.addTask {
                        (id, await LyricsWaterfall.fetch(track, client: client, plugin: plugin, serverOnly: serverOnly,
                                                         spotifyId: spotifyId, userAgent: userAgent))
                    }
                }
                for await (id, result) in group {
                    // Gone offline meanwhile: no answer is not a missing one.
                    guard !isOffline, self.client === client else { continue }
                    if let result, !result.instrumental, !result.lines.isEmpty { offline.keepLyrics(result, for: id) }
                    else if dropMissing { offline.dropLyrics(id) }
                }
            }
        }
    }

    /// How the lyrics sources are told who is asking (LRCLIB asks every client to).
    var lyricsUserAgent: String {
        #if os(macOS)
        let platform = "Mac"
        #else
        let platform = "iOS"
        #endif
        return "Cascade/\(appVersion) (\(platform); Jellyfin music client)"
    }

    /// The catalog changed (a download finished, lyrics were saved): offline,
    /// the client answers from the new one.
    private func offlineCatalogChanged() {
        guard isOffline, let client, let index = offline?.index else { return }
        Task { await client.setOfflineCatalog(index) }
    }

    /// Retry from the banner: asks the server now rather than at the next probe.
    func retryServer() async {
        guard offlineState == .unreachable else { return }
        await probeServer()
    }

    private func scheduleProbe(reset: Bool) {
        probeTask?.cancel()
        if reset { probeAttempt = 0 }
        let delay = OfflineMode.probeDelay(attempt: probeAttempt)
        probeAttempt += 1
        probeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.probeServer()
        }
    }

    private func probeServer() async {
        guard offlineState == .unreachable, let client else { return }
        if await client.serverAnswers() {
            await setOfflineState(OfflineMode.next(offlineState, .reachable))
        } else if offlineState == .unreachable {
            scheduleProbe(reset: false)
        }
    }

    /// A request found no server. One failed request is not a drop: the ping
    /// decides, so a blip never flips the app. A 401 is the session's
    /// business, never Offline Mode. Not on tvOS, which has no downloads: an
    /// empty catalog there would read as an empty library, not a lost server.
    private func checkForDrop(_ status: Int?) {
        guard offline != nil, OfflineMode.failureKind(status: status) == .unreachable, offlineState == .online,
              !checkingDrop, let client else { return }
        checkingDrop = true
        Task {
            defer { checkingDrop = false }
            if await !client.serverAnswers(), offlineState == .online, self.client === client {
                await setOfflineState(OfflineMode.next(offlineState, .unreachable))
            }
        }
    }

    /// A network change: lost, it may be a drop; back, the server is asked
    /// at once rather than at the next probe. A switch while still up (Wi-Fi to
    /// Ethernet or cellular, a VPN reconnecting) can leave a stream hanging on
    /// the old network, so once the server answers on the new one a stalled song
    /// restarts where it was. The server's own ping is the test, not a public
    /// host: a LAN server can answer with no internet, and nothing goes to a
    /// third party.
    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            let route = path.availableInterfaces.map(\.name).joined(separator: ",")
            Task { @MainActor [weak self] in
                guard let self else { return }
                let switched = up && self.lastRoute != nil && self.lastRoute != route
                self.lastRoute = route
                if up, self.offlineState == .unreachable { await self.probeServer() }
                if !up, self.offlineState == .online { self.checkForDrop(nil) }
                if switched, self.offlineState == .online, let client = self.client {
                    if await client.serverAnswers() { await self.player?.recoverIfStalled() } else { self.checkForDrop(nil) }
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "cascade.offline.path"))
        pathMonitor = monitor
    }

    // MARK: Announcements

    private static let announcementsCacheKey = "cascade.announcementsCache"
    private static let announcementMessagesKey = "cascade.announcementsMessages"

    /// The Cascade project's posts, every server post and kept dashboard
    /// message, newest first. The bell shows while any are not dismissed, with
    /// a dot while any are new since the inbox was last opened.
    var announcementInbox: (items: [Announcement], unseen: Int) {
        let all = (messageAnnouncements + projectAnnouncements + serverAnnouncements).sorted { $0.date > $1.date }
        return Announcements.inbox(all, dismissed: announcementsDismissed, seen: announcementsSeen)
    }

    /// The project's feed, at launch and back online, following Offline Mode as
    /// the desktop's update checks do. The last good copy is kept, so a launch
    /// that cannot reach it still shows what nobody dismissed.
    func refreshProjectAnnouncements() async {
        var raw: Any? = OfflineMode.checksUpdates(offlineState) ? await Announcements.fetch() : nil
        if let raw, let data = try? JSONSerialization.data(withJSONObject: raw) {
            UserDefaults.standard.set(data, forKey: Self.announcementsCacheKey)
        } else {
            raw = UserDefaults.standard.data(forKey: Self.announcementsCacheKey).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        }
        projectAnnouncements = Announcements.parse(raw)
    }

    /// The signed-in server's own posts (Cascade Server's Announcements tab),
    /// with the plugin probe. Not cached: offline they wait for the server.
    func refreshServerAnnouncements() async {
        guard let client, !isOffline else { return }
        guard cascadePluginInfo.capabilities.contains("announcements") else { serverAnnouncements = []; return }
        // A failed fetch keeps what we have rather than drop it on a hiccup.
        guard let data = try? await client.getData("/CascadeServer/Announcements"), self.client === client else { return }
        serverAnnouncements = Announcements.parseServer(try? JSONSerialization.jsonObject(with: data))
    }

    /// A dashboard message stays in the inbox after its card closes, labeled
    /// with the server's name. Works on any Jellyfin, plugin or not.
    func keepServerMessage(_ message: ServerMessage) async {
        struct Info: Decodable { var serverName: String? }
        let name = (try? await client?.get("/System/Info/Public", as: Info.self))?.serverName ?? ""
        let stored = Announcements.addMessage(UserDefaults.standard.array(forKey: Self.announcementMessagesKey), message, serverName: name)
        UserDefaults.standard.set(stored, forKey: Self.announcementMessagesKey)
        messageAnnouncements = Announcements.parse(stored, kind: .server)
    }

    func dismissAnnouncements(_ ids: [String]) {
        announcementsDismissed = Array(Set(announcementsDismissed + ids))
    }

    /// Opening the inbox: what it shows is no longer new.
    func markAnnouncementsSeen() {
        let ids = announcementInbox.items.map(\.id)
        if !Set(ids).isSubset(of: Set(announcementsSeen)) { announcementsSeen = Array(Set(announcementsSeen + ids)) }
    }

    // MARK: Server style

    private static let serverStyleKey = "cascade.serverStyle"

    /// The look an admin set in Cascade Server for everyone, layered over this
    /// person's own (MacTheme, StyleTuning). Off when the plugin has none.
    func refreshServerStyle() async {
        // Offline the plugin cannot be asked, and the style already applied stays.
        guard let client, !isOffline else { return }
        var style = ServerStyle.off
        var data: Data?
        if cascadePluginInfo.capabilities.contains("server-style") {
            // A failed fetch keeps the style we have rather than drop it on a hiccup.
            guard let fetched = try? await client.getData("/CascadeServer/Style"), self.client === client else { return }
            data = fetched
            style = ServerStyle.parse(fetched)
        }
        UserDefaults.standard.set(style.mode == .off ? nil : data, forKey: Self.serverStyleKey)
        if style != StyleTuning.shared.serverStyle { applyServerStyle(style) }
    }

    func applyServerStyle(_ style: ServerStyle) {
        StyleTuning.shared.applyServerStyle(style)
        #if os(macOS)
        MacTheme.shared.applyServerStyle(style)
        #endif
    }

    /// Admins: puts `preset` on the server for everyone (or turns it off with nil).
    func publishServerStyle(_ preset: CascadePreset?, enforce: Bool) async throws {
        guard let client else { return }
        if let preset {
            let presetObject = try JSONSerialization.jsonObject(with: Data(preset.serialized().utf8))
            let body: [String: Any] = [
                "mode": enforce ? "enforced" : "default",
                "enforce": ["theme": enforce && preset.theme != nil, "lyrics": enforce && preset.lyrics != nil],
                "preset": presetObject,
            ]
            try await client.sendBody("/CascadeServer/Style", method: "PUT", contentType: "application/json",
                                      body: try JSONSerialization.data(withJSONObject: body))
        } else {
            _ = try await client.delete("/CascadeServer/Style")
        }
        await refreshServerStyle()
    }

    func setEqualizer(_ profile: EQProfile) {
        player?.equalizer = profile
        UserDefaults.standard.set(profile.encoded(), forKey: "cascade.eq")
    }

    /// The Music or Video curve. Video's is applied by the video player; this
    /// only keeps and saves it, beside music's.
    func equalizer(for kind: EQKind) -> EQProfile {
        switch kind {
        case .music: player?.equalizer ?? EQProfile.decode(UserDefaults.standard.data(forKey: kind.storageKey))
        case .video: player?.videoEqualizer ?? EQProfile.decode(UserDefaults.standard.data(forKey: kind.storageKey))
        }
    }

    func setEqualizer(_ profile: EQProfile, for kind: EQKind) {
        switch kind {
        case .music: player?.equalizer = profile
        case .video:
            player?.videoEqualizer = profile
            videoSession?.setEqualizer(profile)
        }
        UserDefaults.standard.set(profile.encoded(), forKey: kind.storageKey)
    }

    var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }
}
