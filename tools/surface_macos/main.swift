import AppKit
import WebKit

// The probe: one surface, driven by JSON lines on standard input, answering with JSON lines.
// It runs hostile programs with the protections named by --layers, for test/check.mjs.

func option(_ name: String) -> String? {
  guard let at = CommandLine.arguments.firstIndex(of: name), at + 1 < CommandLine.arguments.count else { return nil }
  return CommandLine.arguments[at + 1]
}

func say(_ event: String, _ more: [String: Any] = [:]) {
  var line = more
  line["event"] = event
  guard var data = try? JSONSerialization.data(withJSONObject: line) else { return }
  data.append(10)
  FileHandle.standardOutput.write(data)
}

final class Probe {
  let window = NSWindow(
    contentRect: NSRect(x: 40, y: 40, width: 480, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
  let surface: VisualSurface
  var lastProcess: pid_t = 0

  init() {
    var layers: SurfaceLayers = []
    for name in (option("--layers") ?? "").split(separator: ",") {
      guard let layer = SurfaceLayers.names.first(where: { $0.0 == name })?.1 else { fatalError("unknown layer \(name)") }
      layers.insert(layer)
    }
    surface = VisualSurface(layers: layers, supervised: !CommandLine.arguments.contains("--unsupervised"))
    surface.onMessage = { say("message", ["text": $0]) }
    surface.onGone = { [self] in say("gone", ["reason": $0, "pid": Int(lastProcess)]) }
    surface.onRefused = { say("refused", ["what": $0]) }
  }

  func run(_ command: [String: Any]) {
    switch command["do"] as? String {
    case "load":
      window.orderFrontRegardless()
      surface.start(
        kind: command["kind"] as! String, source: command["source"] as! String, title: "probe",
        libraries: command["libraries"] as? [String] ?? [], pageScript: command["pageScript"] as! String,
        canvasPage: command["canvasPage"] as! String, frame: window.contentView!.bounds
      ) { [self] error in
        lastProcess = surface.processId
        say("loaded", ["error": error ?? "", "pid": Int(lastProcess), "gpu": Int(surface.graphicsProcessId)])
      }
      if let view = surface.webView { window.contentView!.addSubview(view) } else { attachLater() }
    case "post": surface.post(command["message"]!)
    case "evaluate":
      // WebKit runs this as if the user had just clicked.
      surface.webView?.callAsyncJavaScript(command["code"] as! String, arguments: [:], in: nil, in: .page) { result in
        switch result {
        case .success(let value): say("evaluated", ["value": "\(value)"])
        case .failure(let error): say("evaluated", ["error": "\((error as NSError).userInfo)"])
        }
      }
    case "usage":
      say("usage", ["web": Int(VisualSurface.footprint(surface.processId) ?? 0), "gpu": Int(VisualSurface.footprint(surface.graphicsProcessId) ?? 0)])
    case "clipboard-set":
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(command["text"] as! String, forType: .string)
      say("clipboard", ["text": NSPasteboard.general.string(forType: .string) ?? ""])
    case "clipboard-get": say("clipboard", ["text": NSPasteboard.general.string(forType: .string) ?? ""])
    case "stop":
      surface.stop(kill: command["kill"] as? Bool ?? true)
      say("stopped")
    default: say("unknown")
    }
  }

  /// The view exists only after the rule list compiled.
  func attachLater() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [self] in
      guard let view = surface.webView else { return attachLater() }
      window.contentView!.addSubview(view)
    }
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let probe = Probe()
let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "probe")
if CommandLine.arguments.contains("--features") {
  // Which switches this WebKit has, by the names of its own feature list.
  let list = NSSelectorFromString("_features")
  if let features = (WKPreferences.self as AnyObject).perform(list)?.takeUnretainedValue() as? [NSObject] {
    say("features", ["keys": features.compactMap { $0.value(forKey: "key") as? String }])
  }
}
say("ready", ["webkit": Bundle(for: WKWebView.self).infoDictionary?["CFBundleVersion"] as? String ?? ""])
Thread.detachNewThread {
  while let line = readLine() {
    guard let command = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    DispatchQueue.main.async { probe.run(command) }
  }
  DispatchQueue.main.async { exit(0) }
}
app.run()
