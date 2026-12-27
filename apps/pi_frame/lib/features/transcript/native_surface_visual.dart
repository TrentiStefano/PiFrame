import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/surfaces/surface_device_settings.dart';
import '../../data/surfaces/visual_failure_report.dart';
import '../../data/surfaces/visual_sandbox.dart';
import '../../data/surfaces/visual_sandbox_registry.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/surface_component_state.dart';
import '../../domain/session/surface_edit.dart';
import '../../domain/session/surface_visual.dart';
import '../../ui/frame_control_scale.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/frame_linear_progress.dart';
import '../../ui/motion.dart';
import 'native_surface_proposal.dart';
import 'native_surface_repair.dart';
import 'native_surface_source.dart';
import 'native_surface_view_state.dart';
import 'surface_visual_picture.dart';
import 'visual_canvas_input.dart';
import 'visual_theme.dart';

/// The height a running visual draws in.
const customVisualHeight = FrameSpace.x12 * 6;

/// What one revision of a visual keeps between its views: a failed one is never started again.
class _VisualState extends SurfaceComponentState {
  VisualFailure? failure;

  /// Set with [failure] when the program is what failed (see [VisualSandboxSession.diagnosis]).
  String? diagnosis;
  String? errorText;

  /// What the program asked to keep, given to its next renderer. It stays in this client's memory.
  Map<String, dynamic>? saved;

  /// What the reader chose; without a choice, reduced motion decides.
  bool? paused;

  /// Raised by a reset: a renderer started before it is stale.
  var run = 0;

  /// The revision has proposed before: its row keeps its place.
  var proposed = false;

  @override
  bool get isPristine => failure == null && saved == null && paused == null;

  @override
  _VisualState copy() => _VisualState();
}

/// Whether a program can move by itself, so that pausing it means something.
final _moves = RegExp(r'requestAnimationFrame|setInterval|setTimeout|setAnimationLoop|animat|@keyframes');

/// Whether a program moves on its own and shows no sign of honoring reduced motion itself. A timer alone is no sign of
/// movement, and neither is a library told not to animate.
bool _movesAnyway(String source) =>
    !source.contains(RegExp('reducedMotion|prefers-reduced-motion')) &&
    source
        .replaceAll(RegExp(r'animation\s*:\s*false'), '')
        .contains(RegExp(r'requestAnimationFrame|setInterval|setAnimationLoop|animat|@keyframes'));

/// The card body of a custom visual. It is framed and labelled apart from PiFrame's own controls, and shows either a
/// renderer of a verified backend or why none runs. The source is only ever displayed as text otherwise.
class CustomVisual extends ConsumerStatefulWidget {
  const CustomVisual({
    super.key,
    required this.sessionId,
    required this.surface,
    required this.visual,
    required this.view,
    this.newest,
    this.preview = false,
  });

  /// An edit that is not published: it runs under the same sandbox and limits, and nothing it does is reported,
  /// proposed or sent.
  final bool preview;

  /// The newest revision, where the loaded chat may not hold it.
  final GeneratedSurface? newest;

  final String sessionId;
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

  /// The [_VisualState.run] the renderer was started for.
  var _startedRun = 0;

  /// Runs while the renderer is off screen, paused.
  Timer? _idle;
  var _scheduled = false;
  Map<String, Object> _theme = const {};
  var _width = 0.0;

  _VisualState get _run => widget.view.component('_visual', _VisualState.new);

  var _reducedMotion = false;

  /// With reduced motion a visual that would move anyway shows its first picture and waits for the reader.
  bool get _paused => _run.paused ?? (_reducedMotion && _movesAnyway(widget.visual.source));

  /// What this card lets an export take a picture with.
  Future<Uint8List?> Function()? _still;

  void _offerStill(Future<Uint8List?> Function()? still) {
    final view = widget.view;
    final pictures = view.component('_picture', VisualPictureState.new).takers;
    final before = _still;
    if ((before == null) == (still == null)) return;
    if (before != null) pictures.remove(before);
    if (still != null) pictures.add(still);
    _still = still;
    // A card can be released while the tree is building.
    scheduleMicrotask(view.change);
  }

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
    if (backend == null || _run.failure != null || (_session != null && _startedRun != _run.run)) {
      final shown = _session != null;
      _release();
      if (shown && mounted) setState(() {});
      if (backend == null || _run.failure != null) return;
    }
    if (!_onScreen()) return _leave();
    final session = _session;
    if (session != null) {
      _idle?.cancel();
      _idle = null;
      _pool.acquire(this, ref.read(surfaceDeviceSettingsProvider).maxActiveRenderers);
      session.paused = _paused;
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
    final run = _run;
    _startedRun = run.run;
    late final VisualSandboxSession next;
    next =
        VisualSandboxSession(
            backend,
            VisualStart(
              kind: widget.visual.kind,
              source: widget.visual.source,
              data: widget.visual.data,
              theme: _theme,
              width: _width,
              height: customVisualHeight,
              label: widget.surface.title,
              libraries: widget.visual.libraries,
              state: run.saved,
              abandoned: () => next.isOver,
            ),
            onState: (state) => run.saved = state,
          )
          ..paused = _paused
          ..addListener(_sessionChanged);
    setState(() {
      _waiting = false;
      _session = next;
    });
    unawaited(next.open());
  }

  /// Off screen a running visual is paused and kept for a while. One that is still starting, or whose renderer ends
  /// with its view as a frame in a browser does, is ended at once.
  void _leave() {
    final session = _session;
    if (session == null || _idle != null) return;
    if (session.phase != VisualSandboxPhase.running || session.paintsWhileStarting) return _evict();
    session.paused = true;
    _idle = Timer(visualIdleTimeout, _evict);
    _pool.idle(this, _evict);
  }

  void _evict() {
    _release();
    if (mounted) setState(() {});
  }

  void _togglePaused() => widget.view.change(() => _run.paused = !_paused);

  void _reset() => widget.view.change(
    () => _run
      ..saved = null
      ..paused = null
      ..run += 1,
  );

  void _report(VisualSandboxSession session) {
    final surface = widget.surface;
    // Neither a preview nor what a reader wrote is Pi's to repair.
    if (widget.preview || isSavedSurfaceEdit(surface.toolCallId)) return;
    final (reason, id, revision) = (session.diagnosis, surface.surfaceId, surface.revision);
    if (reason == null || id == null || revision == null || surface.toolCallId == null) return;
    ref.read(visualFailureReporterProvider)(
      widget.sessionId,
      VisualFailureReport(
        surfaceId: id,
        revision: revision,
        toolCallId: surface.toolCallId!,
        reason: reason,
        message: session.errorText,
      ),
    );
  }

  void _sessionChanged() {
    if (_session?.proposal != null) _run.proposed = true;
    // A picture holds what the frame shows: a canvas fills it, while a document can be longer than its frame.
    if (widget.visual.kind == VisualKind.canvas) _offerStill(_session?.stillPicture);
    final failure = _session?.failure;
    if (failure != null) {
      final (diagnosis, errorText) = (_session!.diagnosis, _session!.errorText);
      _report(_session!);
      _release();
      widget.view.change(
        () => _run
          ..failure = failure
          ..diagnosis = diagnosis
          ..errorText = errorText,
      );
    }
    if (mounted) setState(() {});
  }

  bool _hasRow(_VisualState run) => run.proposed || widget.visual.source.contains('propose');

  void _release() {
    _idle?.cancel();
    _idle = null;
    final session = _session;
    _session = null;
    _offerStill(null);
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
    _reducedMotion = FrameMotion.reduced(context);
    _theme = visualThemeOf(tokens, reducedMotion: _reducedMotion);
    _schedule();

    Widget status(String value, {bool live = false}) => Padding(
      padding: const EdgeInsets.only(top: FrameSpace.x2),
      child: Semantics(
        liveRegion: live,
        child: Text(value, style: text.body.copyWith(color: tokens.textSecondary)),
      ),
    );

    return ListenableBuilder(
      listenable: widget.view,
      builder: (context, _) {
        // Another view of this revision may have paused or reset it.
        _schedule();
        final run = _run;
        final unavailable = registry.resolve(widget.visual.kind).unavailable;
        final session = _session;
        final rowHeight = MediaQuery.textScalerOf(context).scale(FrameSize.rowForm);
        final card = Container(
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
                  // The height of the buttons, which a visual that ends takes with it.
                  SizedBox(height: FrameSize.hitMin * frameControlScale(context)),
                  Icon(FrameIcons.warning.regular, size: FrameSize.iconSm, color: tokens.warning),
                  const SizedBox(width: FrameSpace.x2),
                  Expanded(
                    child: Text(
                      _paused
                          ? '${strings.surfaceVisualLabel} · ${strings.surfaceVisualPaused}'
                          : strings.surfaceVisualLabel,
                      style: text.label.copyWith(color: tokens.textMuted),
                    ),
                  ),
                  if (unavailable == null && run.failure == null) ...[
                    if (_moves.hasMatch(widget.visual.source))
                      FrameIconAction(
                        key: const ValueKey('surface-visual-pause'),
                        icon: _paused ? FrameIcons.play : FrameIcons.pause,
                        tooltip: _paused ? strings.surfaceVisualResume : strings.surfaceVisualPause,
                        onPressed: session?.phase == VisualSandboxPhase.running ? _togglePaused : null,
                      ),
                    FrameIconAction(
                      key: const ValueKey('surface-visual-reset'),
                      icon: FrameIcons.refresh,
                      tooltip: strings.surfaceVisualReset,
                      onPressed: session?.phase == VisualSandboxPhase.running ? _reset : null,
                    ),
                  ],
                ],
              ),
              if (unavailable != null)
                status(switch (unavailable) {
                  VisualUnavailable.canvasOnly => _canvasOnlyText(strings, widget.visual.libraries),
                  VisualUnavailable.notVerified => strings.surfaceVisualNotVerified,
                  VisualUnavailable.executionOff => strings.surfaceVisualExecutionOff,
                })
              else if (run.failure case final failure?)
                if (run.diagnosis case final problem?
                    when !widget.preview && !isSavedSurfaceEdit(widget.surface.toolCallId))
                  // The room the renderer and the row had, so that nothing around the card moves.
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: customVisualHeight + (_hasRow(run) ? rowHeight : 0)),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        status(_failureText(strings, failure), live: true),
                        NativeSurfaceRepair(
                          sessionId: widget.sessionId,
                          surface: widget.surface,
                          view: widget.view,
                          fix: (problem: problem, failure: _failureText(strings, failure), error: run.errorText),
                          newest: widget.newest,
                        ),
                      ],
                    ),
                  )
                else
                  status(_failureText(strings, failure), live: true)
              else ...[
                if (_waiting && session == null) status(strings.surfaceVisualLimit(limit)),
                if (session != null)
                  _renderer(session, strings, tokens)
                // Its room is kept until it runs, so starting one moves nothing around it.
                else if (!_waiting)
                  const SizedBox(height: customVisualHeight),
              ],
              VisualSource(
                source: widget.visual.source,
                view: widget.view,
                language: widget.visual.kind == VisualKind.canvas ? 'javascript' : 'html',
              ),
            ],
          ),
        );
        // PiFrame's own row, above the frame. Its place is kept from the start for a program that names the message,
        // so that a proposal moves nothing.
        final row = !widget.preview && unavailable == null && run.failure == null && _hasRow(run);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (row)
              NativeSurfaceProposal(
                sessionId: widget.sessionId,
                surface: widget.surface,
                view: widget.view,
                proposal: session?.proposal,
                newest: widget.newest,
              ),
            card,
          ],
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
                  session.resize(_width, customVisualHeight);
                }
                return SizedBox(
                  height: customVisualHeight,
                  child: ClipRect(
                    child: session.takesInput && widget.visual.kind == VisualKind.canvas
                        ? VisualCanvasInput(session: session, label: widget.surface.title, child: view)
                        : view,
                  ),
                );
              },
            ),
          ),
      ],
    );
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
