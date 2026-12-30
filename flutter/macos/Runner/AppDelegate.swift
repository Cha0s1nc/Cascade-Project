import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // Not an Apple event handler: FlutterAppDelegate has this method, so AppKit
  // calls it and an event handler never hears of the link.
  override func application(_ application: NSApplication, open urls: [URL]) {
    super.application(application, open: urls)
    urls.forEach(CascadeUrlActions.shared.open)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// Links like fallwater-cascade://next (lib/core/url_actions.dart), which macOS
/// hands to the running app (Info.plist's CFBundleURLTypes). They wait here
/// until Dart asks for them (lib/platform/url_actions.dart), then go straight
/// over the cascade/url channel.
final class CascadeUrlActions: NSObject {
  static let shared = CascadeUrlActions()
  private var channel: FlutterMethodChannel?
  private var waiting: [String] = []
  private var ready = false

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "cascade/url", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "ready" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.ready = true
      result(self.waiting)
      self.waiting.removeAll()
    }
    self.channel = channel
  }

  func open(_ link: URL) {
    let url = link.absoluteString
    guard url.count <= 2048, url.lowercased().hasPrefix("fallwater-cascade:") else { return }
    if ready, let channel {
      channel.invokeMethod("open", arguments: url)
    } else if waiting.count < 32 {
      waiting.append(url)
    }
  }
}
