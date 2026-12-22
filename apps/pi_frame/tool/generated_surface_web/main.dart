import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'fixture.dart';

void main() {
  runApp(const _Prototype());
}

class _Prototype extends StatefulWidget {
  const _Prototype();

  @override
  State<_Prototype> createState() => _PrototypeState();
}

class _PrototypeState extends State<_Prototype> {
  static const _fallback =
      'Five requests arrive together. With a limit of three, '
      'three are accepted and two are dropped.';
  static const _maxMessageLength = 200;
  static const _startupDeadline = Duration(seconds: 3);
  static const _workloadDeadline = Duration(milliseconds: 200);
  static const _messageWindow = Duration(seconds: 1);
  static const _messagesPerWindow = 60;

  web.HTMLIFrameElement? _frame;
  int _nextInstance = 0;
  String? _instance;
  bool _ready = false;
  bool _dark = true;
  int? _limit;
  String? _notice;
  Timer? _deadline;
  JSFunction? _loadListener;
  final Stopwatch _window = Stopwatch();
  int _messagesInWindow = 0;
  late final JSFunction _listener = _receive.toJS;

  @override
  void initState() {
    super.initState();
    web.window.addEventListener('message', _listener);
  }

  void _receive(web.MessageEvent event) {
    final frame = _frame;
    final instance = _instance;
    final data = event.data;
    if (frame == null ||
        instance == null ||
        event.origin != 'null' ||
        event.source?.strictEquals(frame.contentWindow).toDart != true) {
      return;
    }
    // Every message of this surface counts, valid or not, so a flood costs the surface and not the page.
    if (!_window.isRunning || _window.elapsed >= _messageWindow) {
      _window
        ..reset()
        ..start();
      _messagesInWindow = 0;
    }
    if (++_messagesInWindow > _messagesPerWindow) {
      _terminate('The simulation sent too many messages.');
      return;
    }
    if (data == null || !data.isA<JSString>()) return;
    final wire = (data as JSString).toDart;
    if (wire.length > _maxMessageLength) return;
    final Object? message;
    try {
      message = jsonDecode(wire);
    } on FormatException {
      return;
    }
    if (message is! Map<String, Object?> ||
        message.length != 4 ||
        message['version'] != 1 ||
        message['instance'] != instance) {
      return;
    }
    final value = message['value'];
    switch (message['kind']) {
      case 'status' when value == 'ready' && !_ready:
        _deadline?.cancel();
        _deadline = null;
        setState(() => _ready = true);
        _sendTheme();
      case 'status' when value == 'busy' && _ready && _deadline == null:
        _deadline = Timer(_workloadDeadline, () => _terminate('Workload stopped.'));
      case 'value' when _ready && value is int && value >= 1 && value <= 5:
        setState(() => _limit = value);
    }
  }

  void _sendTheme() {
    if (!_ready) return;
    // The sandbox gives srcdoc an opaque origin. The payload contains only
    // the instance id and the explicit display preference.
    _frame?.contentWindow?.postMessage(
      jsonEncode({'version': 1, 'instance': _instance, 'kind': 'theme', 'value': _dark ? 'dark' : 'light'}).toJS,
      '*'.toJS,
    );
  }

  void _start() {
    setState(() {
      _instance = 'queue-${++_nextInstance}';
      _notice = null;
    });
    _deadline = Timer(_startupDeadline, () => _terminate('The simulation did not start.'));
  }

  void _terminate(String notice) {
    setState(() {
      _removeFrame();
      _notice = notice;
    });
  }

  void _removeFrame() {
    _deadline?.cancel();
    _deadline = null;
    final listener = _loadListener;
    if (listener != null) _frame?.removeEventListener('load', listener);
    _loadListener = null;
    _window.stop();
    _instance = null;
    _ready = false;
    _limit = null;
    _frame?.remove();
    _frame = null;
  }

  void _attachFrame(Object element, String instance) {
    if (_instance != instance) return;
    final frame = element as web.HTMLIFrameElement;
    _frame = frame;
    var loaded = false;
    final listener = ((web.Event _) {
      if (_instance != instance) return;
      if (loaded) {
        _terminate('The simulation navigated away.');
      } else {
        loaded = true;
      }
    }).toJS;
    _loadListener = listener;
    frame.addEventListener('load', listener);
    frame
      ..title = 'Queue simulation'
      ..setAttribute('sandbox', 'allow-scripts')
      ..referrerPolicy = 'no-referrer'
      ..style.border = '0'
      ..srcdoc = queueSimulation(instance: instance, parentOrigin: jsonEncode(web.window.location.origin)).toJS;
  }

  @override
  void dispose() {
    _removeFrame();
    web.window.removeEventListener('message', _listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final instance = _instance;
    final palette = ColorScheme.fromSeed(
      seedColor: Colors.blueGrey,
      brightness: _dark ? Brightness.dark : Brightness.light,
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: palette, fontFamily: 'Inter'),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  Text('Generated surface prototype', style: TextStyle(fontSize: 24, color: palette.onSurface)),
                  const SizedBox(height: 8),
                  const Text('Local queue simulation'),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: instance == null ? _start : () => setState(_removeFrame),
                        child: Text(instance == null ? 'Start simulation' : 'Stop simulation'),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          setState(() => _dark = !_dark);
                          _sendTheme();
                        },
                        child: Text(_dark ? 'Light theme' : 'Dark theme'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (_notice case final notice?) Text(notice),
                  if (instance == null)
                    const Text(_fallback)
                  else ...[
                    Text(_limit == null ? 'Starting…' : 'Limit $_limit'),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 276,
                      child: HtmlElementView.fromTagName(
                        key: ValueKey(instance),
                        tagName: 'iframe',
                        onElementCreated: (element) => _attachFrame(element, instance),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
