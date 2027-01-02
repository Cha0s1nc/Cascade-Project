import SwiftUI
import CascadeKit

@main
struct CascadeApp: App {
    @State private var state = AppState()
    #if os(iOS)
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #elseif os(macOS)
    @NSApplicationDelegateAdaptor private var appDelegate: MacAppDelegate
    #endif

    init() {
        // Artwork loads through AsyncImage on URLSession.shared. Jellyfin marks
        // images cache-control: public, but the default cache holds only a
        // few megabytes, so scrolling back up re-downloaded every cover.
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
        #if os(iOS)
        PhoneTheme.applyNavigationBar()
        #endif
        #if DEBUG
        PlaybackReporter.muted = UserDefaults.standard.bool(forKey: "cascade.noReports")
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup(id: "main") {
            // Inside the environment: the theme and the extras read AppState themselves.
            RootView()
                .macThemed()
                .macAppExtras()
                .environment(state)
                .onAppear { MacIntegrations.start(state: state) }
        }
        .defaultSize(width: 1100, height: 700)
        .commands { PlaybackCommands(state: state) }
        .commands { WindowCommands() }

        Window("Miniplayer", id: "miniplayer") {
            MiniplayerView().environment(state)
        }
        // The content's fixed 300 pt width is the window's: on automatic, SwiftUI replaced the
        // max size the window code set, and a wider window showed bare glass beside the cover.
        .windowResizability(.contentSize)
        WindowGroup("Lyrics Editor", id: "lyrics-editor", for: String.self) { $itemId in
            if let itemId { LyricsEditorView(itemId: itemId).environment(state) }
        }
        WindowGroup("Metadata Editor", id: "metadata-editor", for: String.self) { $itemId in
            if let itemId { MetadataEditorView(itemId: itemId).environment(state) }
        }
        Window("Update Available", id: "update") {
            UpdateAvailableView().environment(state)
        }
        .windowResizability(.contentSize)
        #else
        WindowGroup {
            RootView()
                .environment(state)
                .phoneTheme()
        }
        #endif
    }
}

#if os(macOS)
/// Closing the main window quits, as the Electron build does.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A click outside the text being edited ends the edit. AppKit leaves a field focused when
    /// the click lands on something that takes no focus (a card, the page), so it never let go.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard let window = event.window, let editor = window.firstResponder as? NSText else { return event }
            // A field's shared field editor answers for the NSTextField it edits; a text view for itself.
            let field = editor.delegate as? NSView ?? editor
            if !field.visibleRect.contains(field.convert(event.locationInWindow, from: nil)) {
                window.makeFirstResponder(nil)
            }
            return event
        }
    }
}
#endif

#if os(iOS)
/// For background downloads (iOS relaunches the app to hand over finished
/// ones and wants to hear when they have all been taken in), and for the
/// video player's landscape lock (OrientationLock).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == OfflineLibrary.sessionIdentifier else { return completionHandler() }
        OfflineLibrary.handBackgroundCompletion(completionHandler)
    }
}
#endif

struct RootView: View {
    @Environment(AppState.self) private var state
    @State private var splash = !SplashView.played

    /// Debug builds only: `-cascade.forceSignIn YES` shows the sign-in screen
    /// over a stored session, to look at it without signing anyone out.
    private var showsMain: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "cascade.forceSignIn") { return false }
        #endif
        return state.isSignedIn
    }

    var body: some View {
        Group {
            if showsMain {
                #if os(macOS)
                MacRootView()
                #elseif os(iOS)
                // Every page starts over with the account.
                MainView().id(state.accounts.activeId)
                #else
                MainView()
                #endif
            } else {
                // Wrapped so the title renders. MainView brings its own stack per
                // tab, so this one is only for sign in.
                NavigationStack { SignInView().cxPageBackground() }
            }
        }
        .overlay {
            if splash {
                SplashView(signInShowing: !showsMain) {
                    withAnimation(.easeOut(duration: 0.35)) { splash = false }
                }
                .transition(.opacity.combined(with: .scale(scale: 1.04)))
            }
        }
        #if os(macOS)
        // The splash covers the whole window: the toolbar's buttons and search showed over it.
        // The window's own buttons stay.
        .toolbar(splash ? .hidden : .automatic, for: .windowToolbar)
        #endif
    }
}
