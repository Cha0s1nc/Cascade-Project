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

    super.awakeFromNib()
  }
}
