import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var cascadeTouchBar: CascadeTouchBar?
  private var translation: CascadeTranslation?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    cascadeTouchBar = CascadeTouchBar(messenger: flutterViewController.engine.binaryMessenger, window: self)
    translation = CascadeTranslation(messenger: flutterViewController.engine.binaryMessenger)

    // Cascade draws its own top bar (window_manager hides the title, see title_bar.dart). An empty
    // unified toolbar makes the title band about as tall as that 48 pt bar, so the traffic lights
    // sit in its middle instead of near its top, as Electron's trafficLightPosition does.
    self.toolbar = NSToolbar(identifier: "cascade")
    self.toolbarStyle = .unified
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)

    // In full screen macOS keeps a toolbar on screen above the content instead of over it, so
    // the empty one above showed as a tall blank band at the top. Full screen has no traffic
    // lights to line up, so the toolbar goes away there and comes back on the way out.
    let center = NotificationCenter.default
    center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: self, queue: .main) { [weak self] _ in
      self?.toolbar?.isVisible = false
    }
    center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: self, queue: .main) { [weak self] _ in
      self?.toolbar?.isVisible = true
    }

    super.awakeFromNib()
  }
}
