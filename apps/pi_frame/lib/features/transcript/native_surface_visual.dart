import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/surfaces/surface_device_settings.dart';
import '../../data/surfaces/visual_sandbox.dart';
import '../../data/surfaces/visual_sandbox_registry.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_component_state.dart';
import '../../domain/session/surface_visual.dart';
import '../../ui/code/code_block.dart';
import '../../ui/frame_linear_progress.dart';
import 'native_surface_view_state.dart';

/// The height a running visual draws in.
const _visualHeight = FrameSpace.x12 * 6;

/// How much source the card draws; the rest is reachable through copy.
const _shownSourceLength = 20000;

/// What one revision of a visual keeps between its views: a failed one is never started again.
class _VisualState extends SurfaceComponentState {
  VisualFailure? failure;
  var sourceShown = false;

  @override
  bool get isPristine => failure == null && !sourceShown;

  @override
  _VisualState copy() => _VisualState();
}

/// The card body of a custom visual. It is framed and labelled apart from PiFrame's own controls, and shows either a
/// renderer of a verified backend or why none runs. The source is only ever displayed as text otherwise.
class CustomVisual extends ConsumerStatefulWidget {
  const CustomVisual({super.key, required this.surface, required this.visual, required this.view});

  final GeneratedSurface surface;
  final SurfaceVisualPayload visual;
  final NativeSurfaceViewState view;

  @override
  ConsumerState<CustomVisual> createState() => _CustomVisualState();
}

class _CustomVisualState extends ConsumerState<CustomVisual> {
  late final VisualRendererPool _pool;
  VisualSandboxSession? _session;
  final _positions = <ScrollPosition>[];
  final _scrollables = <ScrollableState>[];
  var _waiting = false;
  var _scheduled = false;
  Map<String, Object> _theme = const {};
  var _width = 0.0;

  _VisualState get _run => widget.view.component('_visual', _VisualState.new);

  @override
  void initState() {
    super.initState();
    _pool = ref.read(visualRendererPoolProvider);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final position in _positions) {
      position.removeListener(_schedule);
    }
    _positions.clear();
    _scrollables.clear();
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      _scrollables.add(scrollable);
      _positions.add(scrollable.position..addListener(_schedule));
      scrollable = scrollable.context.findAncestorStateOfType<ScrollableState>();
    }
  }

  @override
  void didUpdateWidget(CustomVisual old) {
    super.didUpdateWidget(old);
    // Another revision is another program.
    if (old.surface.toolCallId != widget.surface.toolCallId || old.surface.revision != widget.surface.revision) {
      _release();
    }
  }

  @override
  void dispose() {
    for (final position in _positions) {
      position.removeListener(_schedule);
    }
    _release();
    super.dispose();
  }

  /// Visibility is only known after layout.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        if (mounted) _sync();
      })
      ..ensureVisualUpdate();
  }

  bool _onScreen() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || !TickerMode.valuesOf(context).enabled) return false;
    var visible = box.localToGlobal(Offset.zero) & box.size;
    visible = visible.intersect(Offset.zero & MediaQuery.sizeOf(context));
    for (final scrollable in _scrollables) {
      final viewport = scrollable.context.findRenderObject();
      if (viewport is RenderBox && viewport.hasSize) {
        visible = visible.intersect(viewport.localToGlobal(Offset.zero) & viewport.size);
      }
    }
    return visible.width > 0 && visible.height > 0;
  }

  void _sync() {
    final backend = ref.read(visualSandboxRegistryProvider).resolve(widget.visual.kind).backend;
    if (backend == null || _run.failure != null || !_onScreen()) {
      _release();
      return;
    }
    final session = _session;
    if (session != null) {
      if (!mapEquals(session.theme, _theme)) session.updateTheme(_theme);
      return;
    }
    final limit = ref.read(surfaceDeviceSettingsProvider).maxActiveRenderers;
    if (!_pool.acquire(this, limit)) {
      if (!_waiting) setState(() => _waiting = true);
      return;
    }
    // The card is laid out by now; the renderer sits inside its border and padding.
    _width = (context.findRenderObject()! as RenderBox).size.width - (FrameSpace.x3 + 1) * 2;
    final next = VisualSandboxSession(
      backend,
      VisualStart(
        kind: widget.visual.kind,
        source: widget.visual.source,
        data: widget.visual.data,
        theme: _theme,
        width: _width,
        height: _visualHeight,
        label: widget.surface.title,
        libraries: widget.visual.libraries,
      ),
    )..addListener(_sessionChanged);
    setState(() {
      _waiting = false;
      _session = next;
    });
    unawaited(next.open());
  }

  void _sessionChanged() {
    final failure = _session?.failure;
    if (failure != null) {
      _release();
      widget.view.change(() => _run.failure = failure);
    }
    if (mounted) setState(() {});
  }

  void _release() {
    final session = _session;
    _session = null;
    if (session != null) {
      session
        ..removeListener(_sessionChanged)
        ..stop();
    }
    _pool.release(this);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    final registry = ref.watch(visualSandboxRegistryProvider);
    final limit = ref.watch(surfaceDeviceSettingsProvider.select((settings) => settings.maxActiveRenderers));
    // A released place lets a waiting visual start.
    ref.watch(visualRendererPoolProvider);
    _theme = _themeOf(tokens);
    _schedule();

    Widget status(String value) => Padding(
      padding: const EdgeInsets.only(top: FrameSpace.x2),
      child: Text(value, style: text.body.copyWith(color: tokens.textSecondary)),
    );

    return ListenableBuilder(
      listenable: widget.view,
      builder: (context, _) {
        final run = _run;
        final unavailable = registry.resolve(widget.visual.kind).unavailable;
        final session = _session;
        return Container(
          padding: const EdgeInsets.all(FrameSpace.x3),
          decoration: BoxDecoration(
            border: Border.all(color: tokens.warning),
            borderRadius: BorderRadius.circular(tokens.radiusSm),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(FrameIcons.warning.regular, size: FrameSize.iconSm, color: tokens.warning),
                  const SizedBox(width: FrameSpace.x2),
                  Expanded(
                    child: Text(strings.surfaceVisualLabel, style: text.label.copyWith(color: tokens.textMuted)),
                  ),
                ],
              ),
              if (unavailable != null)
                status(switch (unavailable) {
                  VisualUnavailable.canvasOnly => _canvasOnlyText(strings, widget.visual.libraries),
                  VisualUnavailable.notVerified => strings.surfaceVisualNotVerified,
                  VisualUnavailable.executionOff => strings.surfaceVisualExecutionOff,
                })
              else if (run.failure case final failure?)
                status(_failureText(strings, failure))
              else ...[
                if (_waiting && session == null) status(strings.surfaceVisualLimit(limit)),
                if (session != null)
                  _renderer(session, strings, tokens)
                // Its room is kept until it runs, so starting one moves nothing around it.
                else if (!_waiting)
                  const SizedBox(height: _visualHeight),
              ],
              ..._source(run, strings, tokens),
            ],
          ),
        );
      },
    );
  }

  Widget _renderer(VisualSandboxSession session, AppStrings strings, FrameTokens tokens) {
    final ready = session.phase == VisualSandboxPhase.running;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!ready) ...[
          const SizedBox(height: FrameSpace.x2),
          Text(strings.surfaceVisualStarting, style: FrameText.of(context).label.copyWith(color: tokens.textMuted)),
          const SizedBox(height: FrameSpace.x1),
          FrameLinearProgress(color: tokens.accent),
        ],
        if (session.view case final view?)
          Visibility(
            visible: ready || session.paintsWhileStarting,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth != _width) {
                  _width = constraints.maxWidth;
                  session.resize(_width, _visualHeight);
                }
                return SizedBox(
                  height: _visualHeight,
                  child: ClipRect(child: view),
                );
              },
            ),
          ),
      ],
    );
  }

  List<Widget> _source(_VisualState run, AppStrings strings, FrameTokens tokens) {
    final source = widget.visual.source;
    final truncated = source.length > _shownSourceLength;
    return [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: () => widget.view.change(() => run.sourceShown = !run.sourceShown),
          child: Text(run.sourceShown ? strings.surfaceVisualHideSource : strings.surfaceVisualShowSource),
        ),
      ),
      if (run.sourceShown) ...[
        CodeBlock(
          code: truncated ? source.substring(0, _shownSourceLength) : source,
          language: widget.visual.kind == VisualKind.canvas ? 'javascript' : 'html',
        ),
        if (truncated) ...[
          Text(
            strings.surfaceVisualSourceTruncated(_shownSourceLength, source.length),
            style: FrameText.of(context).label.copyWith(color: tokens.textMuted),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => unawaited(Clipboard.setData(ClipboardData(text: source))),
              child: Text(strings.surfaceVisualCopySource),
            ),
          ),
        ],
      ],
    ];
  }
}

/// Names the libraries that are why the visual needs a document, when it has any.
String _canvasOnlyText(AppStrings strings, List<VisualLibrary> libraries) {
  final names = [
    for (final library in libraries)
      if (library.needsDocument) library.label,
  ];
  return names.isEmpty ? strings.surfaceVisualCanvasOnly : strings.surfaceVisualLibraryCanvasOnly(names);
}

String _failureText(AppStrings strings, VisualFailure failure) => switch (failure) {
  VisualFailure.startFailed => strings.surfaceVisualStartFailed,
  VisualFailure.noResponse => strings.surfaceVisualNoResponse,
  VisualFailure.badMessage => strings.surfaceVisualBadMessage,
  VisualFailure.messageTooLarge => strings.surfaceVisualMessageTooLarge,
  VisualFailure.tooManyMessages => strings.surfaceVisualTooManyMessages,
  VisualFailure.reportedError => strings.surfaceVisualReportedError,
  VisualFailure.exited => strings.surfaceVisualExited,
};

/// The theme colors a visual is given, as CSS colors. Its own data colors stay its own.
Map<String, Object> _themeOf(FrameTokens tokens) {
  String css(Color color) => '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  return {
    'dark': tokens.background.computeLuminance() < 0.5,
    'background': css(tokens.surface),
    'text': css(tokens.textPrimary),
    'muted': css(tokens.textMuted),
    'accent': css(tokens.accent),
    'border': css(tokens.border),
  };
}
