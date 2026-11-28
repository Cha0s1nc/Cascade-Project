import SwiftUI
import AVFoundation
import CascadeKit

// The pieces every browsing screen shares, so artwork loading and row layout
// are written and fixed in one place rather than per screen.

/// Decoded covers kept in memory for the session, keyed by item and pixel
/// size. AsyncImage kept nothing: a cover coming back on screen (a tab
/// switch, scrolling back up, returning from an album) waited for its URL,
/// re-read the bytes and decoded them again, and flashed the gray placeholder
/// every time. NSCache gives memory back on its own under pressure.
@MainActor
enum ArtworkCache {
    static let images: NSCache<NSString, PlatformImage> = {
        let cache = NSCache<NSString, PlatformImage>()
        cache.totalCostLimit = 96 << 20   // bytes of decoded pixels
        return cache
    }()

    /// The last cover decoded for each item (and shape), whatever its size:
    /// shown while a different size loads, so a cover that changes size
    /// never drops to the placeholder in between.
    static let latest: NSCache<NSString, PlatformImage> = {
        let cache = NSCache<NSString, PlatformImage>()
        cache.countLimit = 400
        return cache
    }()

    /// Pixel sizes are asked for in a few steps, not every size a frame
    /// passes through: a cover that animates, or a window being resized,
    /// would otherwise fetch the same picture once per point of width.
    /// Bumped when an item's picture is replaced or removed here. Jellyfin's
    /// image URL carries no tag, so without it the memory and disk caches kept
    /// the old picture; the revision goes into the cache key and the URL.
    static var revisions: [String: Int] = [:]

    static func bust(_ itemId: String) {
        revisions[itemId, default: 0] += 1
        latest.removeObject(forKey: "\(itemId)|1.0|Primary" as NSString)
    }

    nonisolated static func bucket(_ pixels: Int) -> Int {
        let steps = [64, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048]
        return steps.first { $0 >= pixels } ?? 2048
    }
}

/// Album art with a placeholder that keeps the same square footprint, so a grid
/// does not reflow as images arrive. A cover already in ArtworkCache draws on
/// the first frame, with no placeholder at all.
struct ArtworkView: View {
    let itemId: String?
    /// At a zoom of 1; View > Zoom (uiScale) grows it on the Mac.
    var size: CGFloat = 160
    /// Fill whatever square the parent proposes rather than a fixed `size`
    /// one, still loading the image for `size`. For artwork whose frame
    /// animates (Now Playing's grows from a header thumbnail), so one sharp
    /// image scales smoothly instead of two copies crossfading.
    var fillsFrame = false
    /// Width over height: 1 for album art, 2/3 for a poster, 16/9 for an
    /// episode still or a backdrop. `size` is the width.
    var aspect: CGFloat = 1
    /// Jellyfin's image type: "Primary", or "Backdrop" for a page's header.
    var imageType = "Primary"
    /// Play the album's video cover over the still, when Cascade Server has
    /// one (Now Playing and the player bar; grids stay still).
    var animated = false

    @Environment(AppState.self) private var state
    @Environment(\.uiScale) private var uiScale
    /// The size drawn and fetched. A frame-filling one is sized by its parent, so not zoomed.
    private var drawn: CGFloat { fillsFrame ? size : size * uiScale }
    /// Tagged with its key: the same view can be handed a different item, and
    /// must not keep showing the last one's cover while the new one loads.
    @State private var loaded: (key: NSString, image: PlatformImage)?

    private var revision: Int { itemId.flatMap { ArtworkCache.revisions[$0] } ?? 0 }
    private var key: NSString? {
        itemId.map { id in
            let base = aspect == 1 && imageType == "Primary" ? "\(id)|\(pixels)" : "\(id)|\(pixels)|\(aspect)|\(imageType)"
            return revision == 0 ? base : "\(base)|r\(revision)"
        } as NSString?
    }
    private var pixels: Int { ArtworkCache.bucket(Int(drawn * 2)) }
    /// The item and shape without the size, for ArtworkCache.latest.
    private var shapeKey: NSString? {
        itemId.map { "\($0)|\(aspect)|\(imageType)" } as NSString?
    }

    var body: some View {
        let image = key.flatMap { key in
            loaded?.key == key ? loaded?.image : ArtworkCache.images.object(forKey: key)
        } ?? shapeKey.flatMap { ArtworkCache.latest.object(forKey: $0) }
        ZStack {
            if let image {
                // In an overlay so a non-square cover fills the frame instead of sizing it:
                // a bare .fill image hands its overflowing size up through a frame-filling one.
                Color.clear.overlay { Image(platformImage: image).resizable().aspectRatio(contentMode: .fill) }
            } else {
                Rectangle().fill(.quaternary)
                Image(systemName: aspect == 1 ? "music.note" : "film")
                    .font(.system(size: drawn * 0.3))
                    .foregroundStyle(.secondary)
            }
            if animated, let itemId { CoverVideo(albumId: itemId) }
        }
        .frame(width: fillsFrame ? nil : drawn, height: fillsFrame ? nil : drawn / aspect)
        .aspectRatio(aspect, contentMode: .fit)
        .clipShape(ProportionalRoundedRectangle())
        // Keyed by the whole cache key, not just the item: a frame that
        // changes size (Now Playing's cover as its controls hide) asks for a
        // new pixel size, and keyed by item it stayed on the placeholder.
        .task(id: key) {
            // The URL carries the token (ApiKey), so it can only be built once
            // there is a signed-in client.
            guard let itemId, let key, let client = state.client else { return }
            if let hit = ArtworkCache.images.object(forKey: key) {
                loaded = (key, hit)
                if let shapeKey { ArtworkCache.latest.setObject(hit, forKey: shapeKey) }
                return
            }
            // A downloaded cover first: with the server away, the network
            // try hangs until it times out, for every cover on screen.
            if let file = state.offline?.artFile(itemId), let data = try? Data(contentsOf: file),
               let decoded = PlatformImage(data: data) {
                let ready = await decoded.preparedForDisplay() ?? decoded
                ArtworkCache.images.setObject(ready, forKey: key,
                                              cost: ready.pixelArea * 4)
                loaded = (key, ready)
                if let shapeKey { ArtworkCache.latest.setObject(ready, forKey: shapeKey) }
                return
            }
            let url = aspect == 1 && imageType == "Primary"
                ? await client.imageUrl(itemId: itemId, size: pixels)
                : await client.imageUrl(itemId: itemId, type: imageType, width: pixels, height: Int(CGFloat(pixels) / aspect))
            // A replaced picture asks past every cache, the server's included.
            let fetchUrl = revision == 0 ? url : url.flatMap { URL(string: $0.absoluteString + "&v=\(revision)") }
            guard let url = fetchUrl else { return }
            var got = await Self.fetch(url, itemId: itemId)
            // No picture in Jellyfin: Cascade Server's linked one, as Electron and Flutter show.
            // The item's kind is not known here, and the wrong kind's route answers 404 at once.
            if got == nil, aspect == 1, imageType == "Primary",
               state.cascadePluginInfo.capabilities.contains("art-links") {
                for kind in ["Album", "Artist"] {
                    guard let link = await client.artLinkUrl(kind: kind, itemId: itemId) else { break }
                    if let hit = await Self.fetch(link, itemId: itemId, outsideRedirect: true) { got = hit; break }
                }
            }
            guard let (data, response) = got else { return }
            guard let decoded = PlatformImage(data: data) else {
                debugLog("cover for item \(itemId) did not decode: \(data.count) bytes, \(response.mimeType ?? "no type")")
                return
            }
            // Decoded off the main thread now rather than on it at first draw.
            // Nil here is ImageIO failing on the pixel data itself (the
            // "-17102 decompressing image, possibly corrupt" case): the header
            // parsed, the image did not.
            let prepared = await decoded.preparedForDisplay()
            if prepared == nil {
                debugLog("cover for item \(itemId) failed to decode its pixels: \(data.count) bytes, \(response.mimeType ?? "no type")")
            }
            let ready = prepared ?? decoded
            ArtworkCache.images.setObject(ready, forKey: key,
                                          cost: ready.pixelArea * 4)
            loaded = (key, ready)
            if let shapeKey { ArtworkCache.latest.setObject(ready, forKey: shapeKey) }
        }
    }
}

extension ArtworkView {
    /// The body of a 200, or nil. 404 is the normal "this item has no art"; anything else is worth knowing.
    /// `outsideRedirect`: an art link's redirect to Deezer or iTunes, which the server's session refuses
    /// (it would carry the proxy headers there), is fetched with a plain session instead.
    static func fetch(_ url: URL, itemId: String, outsideRedirect: Bool = false) async -> (Data, URLResponse)? {
        guard let (data, response) = try? await ProxyConnection.shared.session(for: url).data(from: url) else { return nil }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if outsideRedirect, (300..<400).contains(status),
           let location = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location"),
           let outside = URL(string: location, relativeTo: url)?.absoluteURL, outside.scheme == "https",
           let (data, response) = try? await URLSession.shared.data(from: outside),
           (response as? HTTPURLResponse)?.statusCode == 200 {
            return (data, response)
        }
        guard status == 200 else {
            if status != 404 { debugLog("cover for item \(itemId): HTTP \(status)") }
            return nil
        }
        return (data, response)
    }
}

/// Rounded corners that scale with the shape, so an artwork frame that
/// animates between sizes keeps the same look at every step instead of its
/// corners being fixed at one size's radius.
struct ProportionalRoundedRectangle: Shape {
    var ratio: CGFloat = 0.05

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: min(rect.width, rect.height) * ratio, style: .continuous).path(in: rect)
    }
}

/// One track in a list. Tapping plays the whole list from that track, which is
/// why this takes the list rather than just the item.
struct TrackRow: View {
    let track: JfItem
    var showsArtwork = true
    /// The long-press menu (TrackMenu.swift). Off in the queue itself.
    var showsMenu = true

    var body: some View {
        HStack(spacing: 12) {
            if showsArtwork {
                ArtworkView(itemId: track.albumId ?? track.id, size: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name ?? "Unknown")
                    .lineLimit(1)
                    .explicitMark(track.id)
                Text(track.songArtist)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let ticks = track.runTimeTicks {
                Text(clock(seconds(fromTicks: ticks)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        // The whole row answers a long press, not just its text.
        .contentShape(Rectangle())
        #if os(macOS)
        .desktopTrackRow(track.id)
        #endif
        .modifier(OptionalTrackMenu(track: track, enabled: showsMenu))
    }
}

/// The wheel over a cover while its track is picked but not playing yet
/// (PlaybackService.isWaitingToPlay). It fades in after a beat, so the brief wait at
/// the start of every song does not flash it.
struct LoadingCoverOverlay: View {
    let active: Bool
    /// The big spinner, for a Now Playing cover.
    var large = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
            ProgressView().controlSize(large ? .large : .small).tint(.white)
        }
        .opacity(active ? 1 : 0)
        .animation(active ? .easeIn(duration: 0.2).delay(0.3) : .easeOut(duration: 0.15), value: active)
        .allowsHitTesting(false)
        .accessibilityHidden(!active)
        .accessibilityLabel("Loading")
    }
}

/// The "E" after an explicit song's title, from Cascade Server's explicit
/// marks; the title as it was without the plugin or for a song not marked.
/// The title asks about its song as it appears, so a whole list goes in one
/// request (ExplicitRatings).
private struct ExplicitMark: ViewModifier {
    let itemId: String
    @Environment(AppState.self) private var state

    func body(content: Content) -> some View {
        if let ratings = state.explicitRatings, DisplayPrefs.shared.explicitMarks {
            HStack(spacing: 5) {
                content
                if ratings.isExplicit(itemId) { ExplicitBadge() }
            }
            // By id, not on appear: the player bar's title stays put as songs change.
            .task(id: itemId) { if !itemId.isEmpty { ratings.want(itemId) } }
        } else {
            content
        }
    }
}

struct ExplicitBadge: View {
    /// Grows with Dynamic Type beside the title it marks, and with View > Zoom on the Mac.
    @ScaledMetric(relativeTo: .caption2) private var side: CGFloat = 13
    @Environment(\.uiScale) private var uiScale

    var body: some View {
        let side = side * uiScale
        Text("E")
            .font(.system(size: side * 0.7, weight: .bold))
            .foregroundStyle(.background)
            .frame(width: side, height: side)
            .background(.secondary, in: RoundedRectangle(cornerRadius: 2.5))
            .accessibilityLabel("Explicit")
    }
}

extension View {
    func explicitMark(_ itemId: String) -> some View { modifier(ExplicitMark(itemId: itemId)) }
}

private struct OptionalTrackMenu: ViewModifier {
    let track: JfItem
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.trackContextMenu(track) } else { content }
    }
}

/// A grid of albums, artists or playlists, without a scroll view of its own: every page
/// that shows one already scrolls as a whole. Both are square art plus two lines, so they
/// share one view rather than two near-identical ones.
struct ItemTiles: View {
    let items: [JfItem]
    @Environment(\.uiScale) private var uiScale

    #if os(tvOS)
    private let tile: CGFloat = 220
    #else
    private let tile: CGFloat = 150
    #endif

    var body: some View {
        #if os(macOS)
        // Personality v1: Flutter's CardGrid, columns of at least 160 with 22 between.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160 * uiScale), spacing: 22 * uiScale, alignment: .top)],
                  alignment: .leading, spacing: 18 * uiScale) {
            ForEach(items) { item in
                NavigationLink(value: item) { MacTile(item: item, subtitle: macSubtitle(item)) }
                    .buttonStyle(.plain)
                    .itemContextMenu(item)
            }
        }
        #else
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tile * uiScale), spacing: 16)], spacing: 20) {
            ForEach(items) { item in
                NavigationLink(value: item) {
                    VStack(alignment: .leading, spacing: 6) {
                        ArtworkView(itemId: item.id, size: tile)
                        Text(item.name ?? "Unknown")
                            .scaledFont(.caption)
                            .lineLimit(1)
                        // Only what the server actually sent: artists come
                        // without a count, and "0 tracks" under every one
                        // of them was a made-up number.
                        if let subtitle = subtitle(item) {
                            Text(subtitle)
                                .scaledFont(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .itemContextMenu(item)
                // Left in its column, under the page's headings and the smart shelf, rather
                // than centered with the column's spare width either side. Outside the link,
                // so that spare width is not clickable.
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding()
        #endif
    }

    #if os(macOS)
    /// An album's artist and year, a playlist's song count, "Artist" under an artist.
    private func macSubtitle(_ item: JfItem) -> String? {
        switch item.type {
        case "MusicArtist": return "Artist"
        case "Playlist": return subtitle(item)
        default:
            return [item.albumArtist, item.productionYear.map(String.init)].compactMap { $0 }.joined(separator: " \u{00B7} ")
        }
    }
    #endif

    private func subtitle(_ item: JfItem) -> String? {
        if let artist = item.albumArtist { return artist }
        if let count = item.childCount { return count == 1 ? "1 song" : "\(count) songs" }
        return nil
    }
}

/// A favorite or played toggle the server refused, made noticeable. Those flip only once
/// the server says yes (CODEMAP rule 1), so a refusal used to look like the click did
/// nothing at all. They mostly run from menus, which are gone by then, so this is a haptic
/// or a beep and a VoiceOver announcement rather than something drawn.
@MainActor func announceWriteFailed(_ what: String) {
    let text = "Could not \(what). The server refused it."
    #if os(macOS)
    NSSound.beep()
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                         userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    #else
    #if os(iOS)
    UINotificationFeedbackGenerator().notificationOccurred(.error)
    #endif
    UIAccessibility.post(notification: .announcement, argument: text)
    #endif
}

/// m:ss, h:mm:ss past an hour (a film), or a dash when there is no sensible
/// duration to show.
func clock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "--:--" }
    let total = Int(seconds)
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

/// The state every list screen has: loading, loaded, or failed with a reason
/// the user can actually read.
struct LoadingOverlay: View {
    let isLoading: Bool
    let error: String?
    let isEmpty: Bool
    /// The empty state's symbol: a note, or a film for the video screens.
    var emptySymbol = "music.note"
    /// What to draw while the first page loads: the screen's own shape in
    /// gray, so it does not jump from a spinner to a full grid.
    var skeleton: Skeleton = .spinner
    /// What this screen calls having nothing, and how to get something: "No playlists yet",
    /// "Make one from a song's menu." A plain "Nothing here" said neither.
    var emptyTitle = "Nothing here"
    var emptyMessage: String? = nil
    /// Tries the load again from the error state. Without it the only way back was to leave
    /// the screen, or pull to refresh where a screen has it.
    var retry: (() -> Void)? = nil

    enum Skeleton { case spinner, grid, rows }

    var body: some View {
        if isLoading {
            switch skeleton {
            case .spinner: ProgressView()
            case .grid: SkeletonGrid()
            case .rows: SkeletonRows()
            }
        } else if let error {
            ContentUnavailableView {
                Label("Could not load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                if let retry { Button("Try Again", action: retry) }
            }
        } else if isEmpty {
            ContentUnavailableView(emptyTitle, systemImage: emptySymbol, description: emptyMessage.map(Text.init))
        }
    }
}

/// Gray tiles in ItemTiles' layout, pulsing while the first page loads.
struct SkeletonGrid: View {
    @Environment(\.uiScale) private var uiScale
    #if os(tvOS)
    private let tile: CGFloat = 220
    #else
    private let tile: CGFloat = 150
    #endif

    var body: some View {
        // Zoomed like ItemTiles, so the columns do not jump when the real grid replaces it.
        let tile = self.tile * uiScale
        LazyVGrid(columns: [GridItem(.adaptive(minimum: tile), spacing: 16)], spacing: 20) {
            ForEach(0..<18, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    ProportionalRoundedRectangle().fill(.quaternary).aspectRatio(1, contentMode: .fit)
                    Capsule().fill(.quaternary).frame(width: tile * 0.7, height: 9)
                    Capsule().fill(.quaternary.opacity(0.6)).frame(width: tile * 0.45, height: 8)
                }
            }
        }
        .padding()
        .modifier(SkeletonPulse())
    }
}

/// Gray track rows in TrackRow's layout, pulsing while the first page loads.
struct SkeletonRows: View {
    var body: some View {
        VStack(spacing: 14) {
            ForEach(0..<12, id: \.self) { i in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 6) {
                        // Varied widths, so it reads as a list of titles.
                        Capsule().fill(.quaternary).frame(width: CGFloat(140 + (i * 37) % 120), height: 9)
                        Capsule().fill(.quaternary.opacity(0.6)).frame(width: CGFloat(80 + (i * 23) % 70), height: 8)
                    }
                    Spacer()
                }
            }
        }
        .padding()
        .modifier(SkeletonPulse())
    }
}

/// A slow fade in and out, or still with Reduce Motion on. The placeholder
/// shape takes the whole space, top first, and is not hit-testable.
private struct SkeletonPulse: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.45 : 1)
            // minHeight 0: the rows are taller than a short window, and without it the
            // placeholder kept its full height and pushed the Mac's player bar out of the window.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityLabel("Loading")
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

// MARK: - Video covers

/// Cascade Server's video cover for an album (the animated-art capability),
/// looping and muted over the still; nothing without the plugin or a video.
private struct CoverVideo: View {
    let albumId: String
    @Environment(AppState.self) private var state
    @State private var url: URL?

    var body: some View {
        // A base view, so the task runs with no video showing yet.
        ZStack {
            Color.clear
            if let url { LoopingVideo(url: url).transition(.opacity) }
        }
        .allowsHitTesting(false)
        .animation(.easeIn(duration: 0.3), value: url)
        .task(id: albumId) {
            url = nil
            guard DisplayPrefs.shared.videoCovers, state.cascadePluginInfo.capabilities.contains("animated-art"),
                  let client = state.client else { return }
            url = await CoverVideos.url(albumId: albumId, client: client)
        }
    }
}

/// Answers per album, so moving between Now Playing and the player bar does
/// not ask again. TIDAL's "still fetching" is not kept as an answer, but retried.
@MainActor
enum CoverVideos {
    private static var known: [String: URL?] = [:]

    static func url(albumId: String, client: JellyfinClient) async -> URL? {
        if let answer = known[albumId] { return answer }
        // "Pending" is TIDAL still being asked, or its video still downloading (a second
        // or so): ask again a few times. The caller's task ends this when the album changes.
        for attempt in 0..<6 {
            if attempt > 0 {
                try? await Task.sleep(for: .seconds(3))
                if Task.isCancelled { return nil }
            }
            let (url, pending) = await client.coverVideo(albumId: albumId)
            if pending { continue }
            if known.count > 200 { known.removeAll() }
            known[albumId] = url
            return url
        }
        return nil
    }
}

/// A muted video on a loop, filling its frame.
private final class LoopingPlayer {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init(url: URL) {
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        player.play()
    }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
    }
}

#if os(macOS)
private struct LoopingVideo: NSViewRepresentable {
    let url: URL

    final class Coordinator { var looping: LoopingPlayer? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.backgroundColor = nil
        let looping = LoopingPlayer(url: url)
        context.coordinator.looping = looping
        view.playerLayer.player = looping.player
        return view
    }

    func updateNSView(_ view: PlayerLayerView, context: Context) {}

    static func dismantleNSView(_ view: PlayerLayerView, coordinator: Coordinator) {
        coordinator.looping?.stop()
        view.playerLayer.player = nil
    }
}
#else
private final class LoopingVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct LoopingVideo: UIViewRepresentable {
    let url: URL

    final class Coordinator { var looping: LoopingPlayer? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LoopingVideoView {
        let view = LoopingVideoView()
        view.playerLayer.videoGravity = .resizeAspectFill
        let looping = LoopingPlayer(url: url)
        context.coordinator.looping = looping
        view.playerLayer.player = looping.player
        return view
    }

    func updateUIView(_ view: LoopingVideoView, context: Context) {}

    static func dismantleUIView(_ view: LoopingVideoView, coordinator: Coordinator) {
        coordinator.looping?.stop()
        view.playerLayer.player = nil
    }
}
#endif
