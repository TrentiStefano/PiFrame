import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'windows_visual_sandbox.dart';

/// Generous for a slow machine's first WebRTC probe; a helper that says nothing by then is a failed check.
const _checkTimeout = Duration(seconds: 90);

enum VisualHostState { checking, verified, failed }

class VisualHostStatus {
  const VisualHostStatus(this.state, {this.runtime = '', this.reason = ''});

  final VisualHostState state;

  /// The WebView2 Runtime the self-test passed on.
  final String runtime;

  /// Why the check failed, as the helper worded it.
  final String reason;
}

/// Whether the Windows helper keeps a visual off the network on this device (ADR 0032): its self-test, run once per
/// WebView2 Runtime version and helper build. Only a pass is remembered.
class WindowsVisualHost extends StateNotifier<VisualHostStatus> {
  WindowsVisualHost({required this.launch, required this.cache})
    : super(const VisualHostStatus(VisualHostState.checking));

  final SurfaceHostLauncher launch;

  /// Where the passed check is remembered, or null to check at every start.
  final File? cache;
  var _running = false;

  VisualHostStatus get status => state;

  Future<void> check() async {
    if (_running) return;
    _running = true;
    _set(const VisualHostStatus(VisualHostState.checking));
    try {
      final identity = await _ask('--identity');
      final runtime = identity['runtime'];
      final build = identity['build'];
      if (runtime == null || build == null) {
        return _fail(identity['gone'] ?? 'The helper did not name the WebView2 Runtime.');
      }
      final key = jsonEncode({'runtime': runtime, 'build': build});
      if (_remembered() != key) {
        final result = await _ask('--self-test');
        final verdict = result['selftest'] ?? 'fail ${result['gone'] ?? 'The self-test did not answer.'}';
        if (verdict != 'pass') return _fail(verdict.replaceFirst('fail ', ''));
        if (result['runtime'] != runtime) return _fail('The WebView2 Runtime changed during the self-test.');
        _remember(key);
      }
      _set(VisualHostStatus(VisualHostState.verified, runtime: runtime));
    } catch (error) {
      _fail('$error');
    } finally {
      _running = false;
    }
  }

  /// The last value of every `name=value` or `name value` line of one run of the helper.
  Future<Map<String, String>> _ask(String mode) async {
    final process = await launch([mode]);
    try {
      final said = <String, String>{};
      await process.lines
          .forEach((line) {
            final split = line.indexOf('=');
            if (split > 0) said[line.substring(0, split)] = line.substring(split + 1);
          })
          .timeout(_checkTimeout);
      return said;
    } finally {
      await process.close();
    }
  }

  String? _remembered() {
    try {
      return cache?.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  void _remember(String key) {
    try {
      cache
        ?..parent.createSync(recursive: true)
        ..writeAsStringSync(key);
    } on FileSystemException {
      // The next start checks again.
    }
  }

  void _fail(String reason) => _set(VisualHostStatus(VisualHostState.failed, reason: reason));

  void _set(VisualHostStatus next) {
    if (mounted) state = next;
  }
}
