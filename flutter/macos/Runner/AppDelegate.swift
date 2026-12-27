import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // Before launch finishes, so a link that started the app is not missed.
  override func awakeFromNib() {
    super.awakeFromNib()
    NSAppleEventManager.shared().setEventHandler(
      CascadeUrlActions.shared, andSelector: #selector(CascadeUrlActions.handleGetURL(_:withReply:)),
      forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// Links like cha0s-cascade://next (lib/core/url_actions.dart), which macOS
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

  @objc func handleGetURL(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
    guard let url = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
          url.count <= 2048, url.lowercased().hasPrefix("cha0s-cascade:") else { return }
    if ready, let channel {
      channel.invokeMethod("open", arguments: url)
    } else if waiting.count < 32 {
      waiting.append(url)
    }
  }
}
