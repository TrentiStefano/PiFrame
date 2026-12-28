import AppKit
import Network
import WebKit

/// The protections of a surface. The product turns all of them on; the probe lifts them one by one.
struct SurfaceLayers: OptionSet {
  let rawValue: Int
  /// The content security policy of the page, sent as a response header.
  static let policy = SurfaceLayers(rawValue: 1)
  /// A content rule list, in which WebKit refuses every load but the page itself.
  static let rules = SurfaceLayers(rawValue: 2)
  /// Navigation, windows, downloads, dialogs and permissions refused by the delegates.
  static let gates = SurfaceLayers(rawValue: 4)
  /// All traffic of the data store goes to a proxy that is not there (macOS 14).
  static let proxy = SurfaceLayers(rawValue: 8)
  /// WebRTC off, by a setting of WebKit that is not public.
  static let peer = SurfaceLayers(rawValue: 16)
  /// Lockdown Mode for this page (macOS 13): WebKit's own reduced mode, without WebRTC, WebGL and more.
  static let lockdown = SurfaceLayers(rawValue: 32)
  /// No connection made ahead of a load: WebKit opens one for a clicked link before it asks the gates.
  static let preconnect = SurfaceLayers(rawValue: 64)
  /// The clipboard interfaces off.
  static let clipboard = SurfaceLayers(rawValue: 128)
  /// WebTransport and names looked up ahead off.
  static let transport = SurfaceLayers(rawValue: 256)

  static let names: [(String, SurfaceLayers)] = [
    ("policy", .policy), ("rules", .rules), ("gates", .gates), ("proxy", .proxy), ("peer", .peer),
    ("lockdown", .lockdown), ("preconnect", .preconnect), ("clipboard", .clipboard), ("transport", .transport),
  ]
}

/// Settings of WebKit without a public name. Without one that a layer needs, nothing of the visual runs.
enum Features {
  static func all() -> [NSObject] {
    let list = NSSelectorFromString("_features")
    guard (WKPreferences.self as AnyObject).responds(to: list) else { return [] }
    return (WKPreferences.self as AnyObject).perform(list)?.takeUnretainedValue() as? [NSObject] ?? []
  }

  /// Whether none of `names` is on afterwards. An older WebKit does not know them all, and then has no such feature.
  static func turnOff(_ names: [String], in preferences: WKPreferences) -> Bool {
    let set = NSSelectorFromString("_setEnabled:forFeature:")
    let get = NSSelectorFromString("_isEnabledForFeature:")
    let known = all()
    guard !known.isEmpty, preferences.responds(to: set), preferences.responds(to: get) else { return false }
    let write = unsafeBitCast(
      preferences.method(for: set), to: (@convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void).self)
    let read = unsafeBitCast(
      preferences.method(for: get), to: (@convention(c) (AnyObject, Selector, AnyObject) -> Bool).self)
    for feature in known where names.contains(feature.value(forKey: "key") as? String ?? "") {
      write(preferences, set, false, feature)
      if read(preferences, get, feature) { return false }
    }
    return true
  }

  static func make(_ type: String, _ initializer: String, _ argument: NSObject? = nil) -> NSObject? {
    let selector = NSSelectorFromString(initializer)
    guard let type = NSClassFromString(type) as? NSObject.Type, type.instancesRespond(to: selector) else { return nil }
    guard let bare = (type as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject else {
      return nil
    }
    return (argument == nil ? bare.perform(selector) : bare.perform(selector, with: argument))?.takeUnretainedValue()
      as? NSObject
  }
}

/// One visual written by a model, in a web view whose page, storage and process are its own.
/// The payload is hostile: whatever it sends is text the client checks again.
final class VisualSurface: NSObject {
  static let scheme = "piframe-surface"
  static let maxMessageLength = 16 * 1024
  static let floodMessagesPerSecond = 40
  static let memoryLimit: UInt64 = 512 << 20
  static let unresponsiveLimit: TimeInterval = 10
  static let supervisePoll: TimeInterval = 0.25

  // The same policies as the Windows renderer (apps/surface_host_windows/Surface.cs).
  private static let canvasPolicy =
    "default-src 'none'; style-src 'unsafe-inline'; worker-src blob:; base-uri 'none'; "
    + "form-action 'none'; frame-ancestors 'none'; sandbox allow-scripts"
  private static let documentPolicy =
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'; "
    + "form-action 'none'; frame-ancestors 'none'; sandbox allow-scripts"

  /// The shared page scripts talk to `chrome.webview`; this gives them the same two functions here.
  private static let bridge = """
    (() => {
      if (window !== window.top) return;
      const port = webkit.messageHandlers.piframe;
      const post = port.postMessage.bind(port);
      const heard = [];
      window.chrome = { webview: {
        postMessage: (text) => { post(text); },
        addEventListener: (_, listener) => { heard.push(listener); },
      } };
      Object.defineProperty(window, '__piframeReceive', {
        value: (data) => { for (const listener of heard) listener({ data }); },
      });
    })();
    """

  let layers: SurfaceLayers
  let supervised: Bool
  let page = URL(string: "\(VisualSurface.scheme)://\(UUID().uuidString.lowercased())/")!
  private(set) var webView: WKWebView!
  private var html = ""
  private var policy = ""
  private var loaded: ((String?) -> Void)?
  private var initialNavigation = true
  private var active = true
  private var supervisor: Timer?
  private var waitingSince: Date?
  private var windowStart = Date()
  private var received = 0
  /// The process that was ended, for the probe.
  private(set) var endedProcess: pid_t = 0

  /// Text from the untrusted visual, at most `maxMessageLength` + 1 characters; empty for anything but text.
  var onMessage: ((String) -> Void)?
  var onGone: ((String) -> Void)?
  /// What a gate refused, for the probe.
  var onRefused: ((String) -> Void)?

  init(layers: SurfaceLayers, supervised: Bool) {
    self.layers = layers
    self.supervised = supervised
  }

  func start(
    kind: String, source: String, title: String, libraries: [String], pageScript: String, canvasPage: String,
    frame: NSRect, completion: @escaping (String?) -> Void
  ) {
    let canvas = kind == "canvas"
    html = canvas ? canvasPage : source
    policy = canvas ? Self.canvasPolicy : Self.documentPolicy
    let configuration = WKWebViewConfiguration()
    guard let store = layers.contains(.preconnect) ? Self.storeWithoutPreconnect() : .nonPersistent() else {
      return completion("no-preconnect-setting")
    }
    if layers.contains(.proxy) {
      guard #available(macOS 14.0, *) else { return completion("no-proxy-setting") }
      var dead = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 1))
      dead.allowFailover = false
      store.proxyConfigurations = [dead]
    }
    configuration.websiteDataStore = store
    configuration.setURLSchemeHandler(self, forURLScheme: Self.scheme)
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    // Tab reaches every control, not only text fields.
    if #available(macOS 12.3, *) { configuration.preferences.tabFocusesLinks = true }
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    configuration.allowsAirPlayForMediaPlayback = false
    if layers.contains(.peer) {
      guard Self.turnOffPeerConnections(configuration.preferences) else { return completion("no-peer-setting") }
    }
    if layers.contains(.lockdown), #available(macOS 13.0, *) {
      configuration.defaultWebpagePreferences.isLockdownModeEnabled = true
    }
    var features: [String] = []
    if layers.contains(.clipboard) { features += ["AsyncClipboardAPIEnabled", "JavaScriptCanAccessClipboard"] }
    if layers.contains(.transport) {
      features += ["WebTransportEnabled", "LinkPreconnect", "LinkPreconnectEarlyHintsEnabled", "LinkDNSPrefetchEnabled"]
    }
    guard features.isEmpty || Features.turnOff(features, in: configuration.preferences) else {
      return completion("no-feature-settings")
    }
    let content = configuration.userContentController
    if layers.contains(.clipboard) {
      content.addUserScript(
        WKUserScript(
          source: "delete Document.prototype.execCommand;", injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }
    content.add(WeakHandler(self), name: "piframe")
    content.addUserScript(script(Self.bridge))
    content.addUserScript(script(pageScript))
    if !canvas { for library in libraries { content.addUserScript(script(library)) } }
    let open = { [self] in
      guard active else { return completion("stopped") }
      webView = WKWebView(frame: frame, configuration: configuration)
      webView.navigationDelegate = self
      webView.uiDelegate = self
      webView.allowsLinkPreview = false
      // Without the process there is no memory limit, and WebKit does not end a program that never answers.
      guard webView.responds(to: NSSelectorFromString("_webProcessIdentifier")) else { return completion("no-process") }
      loaded = { [self] error in
        guard error == nil, canvas else { return completion(error) }
        post(["type": "load-worker", "source": source, "libraries": libraries]) { completion(nil) }
      }
      webView.load(URLRequest(url: page))
      if supervised { supervise() }
    }
    guard layers.contains(.rules) else { return open() }
    // `blob:` is the worker of a canvas; a blob holds only what the page already has.
    let rules = """
      [{"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
       {"trigger": {"url-filter": "^\(Self.scheme)://"}, "action": {"type": "ignore-previous-rules"}},
       {"trigger": {"url-filter": "^blob:"}, "action": {"type": "ignore-previous-rules"}}]
      """
    WKContentRuleListStore.default().compileContentRuleList(
      forIdentifier: "piframe-surface", encodedContentRuleList: rules
    ) { list, error in
      guard let list else { return completion("rules: \(error?.localizedDescription ?? "none")") }
      content.add(list)
      open()
    }
  }

  /// Off for the whole web view, workers and frames included, unlike a script that deletes the interface.
  private static func turnOffPeerConnections(_ preferences: WKPreferences) -> Bool {
    guard preferences.responds(to: NSSelectorFromString("_setPeerConnectionEnabled:")) else { return false }
    preferences.setValue(false, forKey: "peerConnectionEnabled")
    return preferences.value(forKey: "_peerConnectionEnabled") as? Bool == false
  }

  /// Storage in memory only that never connects ahead, by a setting that is not public.
  private static func storeWithoutPreconnect() -> WKWebsiteDataStore? {
    let key = "allowsServerPreconnect"
    guard
      let made = Features.make("_WKWebsiteDataStoreConfiguration", "initNonPersistentConfiguration"),
      made.responds(to: NSSelectorFromString("setAllowsServerPreconnect:"))
    else { return nil }
    made.setValue(false, forKey: key)
    guard made.value(forKey: key) as? Bool == false,
      let store = Features.make("WKWebsiteDataStore", "_initWithConfiguration:", made) as? WKWebsiteDataStore,
      !store.isPersistent
    else { return nil }
    return store
  }

  private func script(_ source: String) -> WKUserScript {
    WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
  }

  func post(_ message: Any, done: (() -> Void)? = nil) {
    guard active, let webView else { return }
    webView.callAsyncJavaScript(
      "__piframeReceive(message)", arguments: ["message": message], in: nil, in: .page
    ) { _ in done?() }
  }

  /// The process that runs the visual's code, by a property of WebKit that is not public.
  var processId: pid_t { Self.pid(webView, "_webProcessIdentifier") }
  var graphicsProcessId: pid_t { Self.pid(webView, "_gpuProcessIdentifier") }

  private static func pid(_ view: WKWebView?, _ key: String) -> pid_t {
    guard let view, view.responds(to: NSSelectorFromString(key)) else { return 0 }
    return (view.value(forKey: key) as? NSNumber)?.int32Value ?? 0
  }

  /// What the system counts against a process, as Activity Monitor shows it.
  static func footprint(_ pid: pid_t) -> UInt64? {
    guard pid > 0 else { return nil }
    var usage = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &usage) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    return result == 0 ? usage.ri_phys_footprint : nil
  }

  private func supervise() {
    waitingSince = nil
    supervisor = Timer.scheduledTimer(withTimeInterval: Self.supervisePoll, repeats: true) { [weak self] _ in
      self?.check()
    }
  }

  private func check() {
    guard active else { return }
    if let used = Self.footprint(processId), used > Self.memoryLimit { return fail("memory") }
    // Drawings live in a process that all visuals share, so the largest user cannot be told apart.
    if let used = Self.footprint(graphicsProcessId), used > Self.memoryLimit { return fail("graphics-memory") }
    if let since = waitingSince {
      if Date().timeIntervalSince(since) > Self.unresponsiveLimit { fail("unresponsive") }
      return
    }
    waitingSince = Date()
    // Asked in a world of PiFrame's own, where the visual cannot answer for it. A canvas adds its worker's silence.
    webView.evaluateJavaScript("1", in: nil, in: .defaultClient) { [weak self] _ in
      guard let self, active else { return }
      webView.evaluateJavaScript("window.piframeSilence ? piframeSilence() : 0", in: nil, in: .page) { [weak self] result in
        guard let self, active else { return }
        waitingSince = nil
        if case .success(let value) = result, let silence = value as? Double,
          silence > Self.unresponsiveLimit * 1000
        {
          fail("unresponsive")
        }
      }
    }
  }

  private func fail(_ reason: String) {
    guard active else { return }
    endedProcess = processId
    stop()
    onGone?(reason)
  }

  /// Ends the visual whatever it is doing. `kill` false leaves the ending to WebKit, for the probe.
  func stop(kill: Bool = true) {
    guard active else { return }
    active = false
    supervisor?.invalidate()
    guard let webView else { return }
    let pid = processId
    webView.configuration.userContentController.removeAllScriptMessageHandlers()
    webView.navigationDelegate = nil
    webView.uiDelegate = nil
    webView.removeFromSuperview()
    self.webView = nil
    if kill, pid > 0 { Darwin.kill(pid, SIGKILL) }
  }

  fileprivate func receive(_ body: Any) {
    guard active else { return }
    if Date().timeIntervalSince(windowStart) > 1 {
      windowStart = Date()
      received = 0
    }
    received += 1
    if supervised, received > Self.floodMessagesPerSecond { return fail("flood") }
    onMessage?(String((body as? String ?? "").prefix(Self.maxMessageLength + 1)))
  }
}

/// The content controller keeps its handler alive, and the handler would keep the surface.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
  private weak var surface: VisualSurface?
  init(_ surface: VisualSurface) { self.surface = surface }
  func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
    surface?.receive(message.body)
  }
}

extension VisualSurface: WKURLSchemeHandler {
  func webView(_: WKWebView, start task: WKURLSchemeTask) {
    guard task.request.url == page else {
      onRefused?("scheme-load")
      return task.didFailWithError(URLError(.resourceUnavailable))
    }
    var headers = ["Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store"]
    if layers.contains(.policy) { headers["Content-Security-Policy"] = policy }
    task.didReceive(HTTPURLResponse(url: page, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
    task.didReceive(Data(html.utf8))
    task.didFinish()
  }

  func webView(_: WKWebView, stop _: WKURLSchemeTask) {}
}

extension VisualSurface: WKNavigationDelegate {
  func webView(
    _: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    let first = initialNavigation && action.request.url == page && action.targetFrame?.isMainFrame == true
    if first { initialNavigation = false }
    if first || !layers.contains(.gates) { return decisionHandler(.allow) }
    onRefused?("navigation \(action.request.url?.scheme ?? "")")
    decisionHandler(.cancel)
  }

  func webView(_: WKWebView, didFinish _: WKNavigation!) {
    loaded?(nil)
    loaded = nil
  }

  func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
    loaded?(error.localizedDescription)
    loaded = nil
  }

  func webViewWebContentProcessDidTerminate(_: WKWebView) { fail("process-failed") }
}

extension VisualSurface: WKUIDelegate {
  func webView(
    _: WKWebView, createWebViewWith _: WKWebViewConfiguration, for action: WKNavigationAction,
    windowFeatures _: WKWindowFeatures
  ) -> WKWebView? {
    onRefused?("window")
    return nil
  }

  func webView(
    _: WKWebView, runOpenPanelWith _: WKOpenPanelParameters, initiatedByFrame _: WKFrameInfo,
    completionHandler: @escaping ([URL]?) -> Void
  ) {
    onRefused?("file-picker")
    completionHandler(nil)
  }

  @available(macOS 12.0, *)
  func webView(
    _: WKWebView, requestMediaCapturePermissionFor _: WKSecurityOrigin, initiatedByFrame _: WKFrameInfo,
    type _: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void
  ) {
    onRefused?("capture")
    decisionHandler(.deny)
  }
}
