import FlutterMacOS

/// Puts surfaces into the Flutter app for `apps/pi_frame/tool/macos_visual_probe`. preview.sh adds this file and
/// VisualSurface.swift to the app's window class, with the page scripts as `previewPages`, only for that build.
final class PreviewBridge: NSObject, FlutterPlatformViewFactory {
  private static var kept: PreviewBridge?
  private let channel: FlutterMethodChannel
  private var surfaces: [Int: VisualSurface] = [:]
  private var containers: [Int: NSView] = [:]

  static func register(_ controller: FlutterViewController) {
    let registrar = controller.registrar(forPlugin: "MacosVisualProbe")
    let bridge = PreviewBridge(registrar.messenger)
    registrar.register(bridge, withId: "piframe/macos_visual_probe")
    kept = bridge
  }

  private init(_ messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "piframe/macos_visual_probe", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? { FlutterStandardMessageCodec.sharedInstance() }

  func create(withViewIdentifier _: Int64, arguments args: Any?) -> NSView {
    let container = NSView()
    let id = (args as? NSNumber)?.intValue ?? 0
    containers[id] = container
    attach(id)
    return container
  }

  private func attach(_ id: Int) {
    guard let container = containers[id], let view = surfaces[id]?.webView else { return }
    view.frame = container.bounds
    view.autoresizingMask = [.width, .height]
    container.addSubview(view)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard let values = call.arguments as? [String: Any], let id = values["id"] as? Int else { return result(nil) }
    switch call.method {
    case "start":
      let kind = values["kind"] as! String
      let surface = VisualSurface(layers: [.policy, .rules, .gates, .proxy, .peer, .preconnect, .clipboard, .transport], supervised: true)
      surfaces[id] = surface
      surface.onMessage = { [weak self] in self?.channel.invokeMethod("message", arguments: ["id": id, "text": $0]) }
      surface.onGone = { [weak self] in self?.channel.invokeMethod("gone", arguments: ["id": id, "reason": $0]) }
      surface.start(
        kind: kind, source: values["source"] as! String, title: "probe", libraries: [],
        pageScript: previewPages["\(kind).js"]!, canvasPage: previewPages["canvas.html"]!,
        frame: NSRect(x: 0, y: 0, width: values["width"] as! Double, height: values["height"] as! Double)
      ) { [weak self] error in
        self?.attach(id)
        result(error.map { FlutterError(code: "start", message: $0, details: nil) })
      }
    case "send":
      if let data = (values["message"] as? String)?.data(using: .utf8),
        let message = try? JSONSerialization.jsonObject(with: data)
      {
        surfaces[id]?.post(message)
      }
      result(nil)
    case "stop":
      surfaces.removeValue(forKey: id)?.stop()
      containers.removeValue(forKey: id)
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }
}
