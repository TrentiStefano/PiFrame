import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Distance from the window's top edge to the centre line of the app's title bar, so the traffic lights sit in
  /// line with its controls. test/macos_integrated_titlebar_test.dart checks it against the bar the app draws.
  private static let trafficLightCenterY: CGFloat = 25
  /// Left edge of the close button: inside the bar's rounded border.
  private static let trafficLightLeading: CGFloat = 20

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    self.isMovableByWindowBackground = false

    super.awakeFromNib()

    // Leaving full screen hands the title bar back to the window without another layout pass.
    NotificationCenter.default.addObserver(
      self, selector: #selector(alignTrafficLights), name: NSWindow.didExitFullScreenNotification, object: self)
    alignTrafficLights()
  }

  /// AppKit puts the buttons back at its own position on every title bar layout: when the window is shown or
  /// changes title or appearance. This runs right after that layout and before the frame is drawn.
  override func layoutIfNeeded() {
    super.layoutIfNeeded()
    alignTrafficLights()
  }

  /// A resize lays the title bar out at once, so align it in the same step: the buttons would flicker otherwise.
  override func setFrame(_ frameRect: NSRect, display flag: Bool) {
    super.setFrame(frameRect, display: flag)
    alignTrafficLights()
  }

  /// Makes the title bar container twice as tall as the centre line and centres the buttons in it. The container
  /// has to grow with them: a button outside it would be clipped and would not receive clicks.
  @objc private func alignTrafficLights() {
    // In full screen the system owns the title bar, which slides in with the menu bar.
    guard !styleMask.contains(.fullScreen),
      let closeButton = standardWindowButton(.closeButton),
      let miniaturizeButton = standardWindowButton(.miniaturizeButton),
      let zoomButton = standardWindowButton(.zoomButton),
      let titlebar = closeButton.superview,
      let container = titlebar.superview,
      let frameView = container.superview
    else { return }

    // Each frame is set only when it differs, so this does not ask for another layout pass.
    let height = Self.trafficLightCenterY * 2
    let containerFrame = NSRect(
      x: container.frame.minX, y: frameView.bounds.height - height, width: container.frame.width, height: height)
    if container.frame != containerFrame { container.frame = containerFrame }
    if titlebar.frame != container.bounds { titlebar.frame = container.bounds }

    let spacing = miniaturizeButton.frame.minX - closeButton.frame.minX
    for (index, button) in [closeButton, miniaturizeButton, zoomButton].enumerated() {
      let origin = NSPoint(
        x: Self.trafficLightLeading + CGFloat(index) * spacing,
        y: (height - button.frame.height) / 2)
      if button.frame.origin != origin { button.setFrameOrigin(origin) }
    }
  }
}
