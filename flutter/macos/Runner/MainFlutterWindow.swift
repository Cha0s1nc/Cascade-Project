import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Cascade draws its own top bar (window_manager hides the title, see title_bar.dart). An empty
    // unified toolbar makes the title band about as tall as that 48 pt bar, so the traffic lights
    // sit in its middle instead of near its top, as Electron's trafficLightPosition does.
    let toolbar = NSToolbar(identifier: "cascade")
    toolbar.showsBaselineSeparator = false
    self.toolbar = toolbar
    self.toolbarStyle = .unified
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)

    super.awakeFromNib()
  }
}
