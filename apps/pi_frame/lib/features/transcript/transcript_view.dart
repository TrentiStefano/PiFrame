import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show BoxWidthStyle;

import 'package:material_ui/material_ui.dart';

import '../../ui/precision.dart';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, setEquals;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/strings_composer.dart';
import '../../domain/session/user_command.dart';
import '../composer/command_chip.dart';
import '../../data/daemon/pin_rail_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../ui/frame_activity_indicator.dart';
import '../../ui/bottom_anchored_scroll_controller.dart';
import '../../ui/frame_pane_header.dart';
import '../../ui/frame_middle_ellipsis.dart';
import '../../ui/frame_dialog.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/frame_snack_bar.dart';
import '../../ui/motion.dart';
import '../../domain/session/agent_status.dart';
import '../../domain/session/attachment_model.dart';
import '../../domain/session/context_usage_tone.dart';
import '../../domain/session/session_state.dart';
import '../composer/attachment_chips.dart';
import '../composer/composer_attachments_provider.dart';
import '../composer/composer_draft.dart';
import '../status/agent_status_badge.dart';
import '../tool_timeline/tool_timeline.dart';
import '../workspace/repository_workspace.dart';
import 'assistant_turn_frame.dart';
import 'empty_chat_view.dart';
import 'expanded_surface.dart';
import 'entry_elapsed.dart';
import 'message_menu.dart';
import 'native_surface.dart';
import 'pin_rail_overlay.dart';
import 'pinned_messages_button.dart';
import 'rich_content.dart';
import 'sent_surface_references.dart';
import 'session_opening.dart';
import 'thinking_block.dart';
import 'subagents_provider.dart';
import 'todo_provider.dart';
import 'transcript_grouper_provider.dart';
import 'transcript_scrollbar.dart';
import '../../data/transcript/step_grouping_settings.dart';
import '../../domain/session/transcript_grouping.dart';
import '../../domain/session/chat_search.dart';
import '../../domain/session/surface_placement.dart';
import '../../domain/session/surface_reference.dart';
import '../../domain/session/generated_surface.dart';
import '../../ui/escape_layers.dart';
import 'chat_search_bar.dart';
import 'chat_search_highlights.dart';
import '../../ui/text_highlights.dart';
import 'chat_search_provider.dart';
import 'transcript_selection.dart';
import 'steps_group.dart';
import 'task_notification_card.dart';

class _MeasureSizeRenderObject extends RenderProxyBox {
  _MeasureSizeRenderObject({required this.onSizeChange});
  void Function(Size size) onSizeChange;
  Size? _oldSize;

  @override
  void performLayout() {
    super.performLayout();
    final newSize = size;
    if (_oldSize != newSize) {
      _oldSize = newSize;
      onSizeChange(newSize);
    }
  }
}

class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onSizeChange, required super.child});

  final void Function(Size size) onSizeChange;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _MeasureSizeRenderObject(onSizeChange: onSizeChange);
  }

  @override
  void updateRenderObject(BuildContext context, covariant _MeasureSizeRenderObject renderObject) {
    renderObject.onSizeChange = onSizeChange;
  }
}

/// Keeps [boxes] pointing at the render box of each transcript item that is laid
/// out, by item key, so the view can find where an item sits on screen.
/// Retained rows are attached but have no position in the sliver. Look
/// through the delegate's repaint and semantics wrappers before measuring.
bool historyRowLaidOut(RenderBox box) {
  if (!box.attached || !box.hasSize) return false;
  while (box.parent is RenderBox) {
    box = box.parent! as RenderBox;
  }
  final data = box.parentData;
  return data is SliverMultiBoxAdaptorParentData && !data.keptAlive;
}

class _ItemBoxRenderObject extends RenderProxyBox {
  _ItemBoxRenderObject({required this.itemKey, required this.boxes});
  String itemKey;
  Map<String, RenderBox> boxes;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    boxes[itemKey] = this;
  }

  @override
  void detach() {
    if (identical(boxes[itemKey], this)) boxes.remove(itemKey);
    super.detach();
  }
}

class _ItemBox extends SingleChildRenderObjectWidget {
  const _ItemBox({required this.itemKey, required this.boxes, required super.child});

  final String itemKey;
  final Map<String, RenderBox> boxes;

  @override
  RenderObject createRenderObject(BuildContext context) => _ItemBoxRenderObject(itemKey: itemKey, boxes: boxes);

  @override
  void updateRenderObject(BuildContext context, covariant _ItemBoxRenderObject renderObject) {
    if (renderObject.itemKey != itemKey && identical(renderObject.boxes[renderObject.itemKey], renderObject)) {
      renderObject.boxes.remove(renderObject.itemKey);
    }
    renderObject
      ..itemKey = itemKey
      ..boxes = boxes;
    if (renderObject.attached) boxes[itemKey] = renderObject;
  }
}

/// Keep the built subtree only as long as the sliver keeps this row mounted.
/// The live tail and paging banner have no stable inputs and always rebuild.
class _HistoryRow extends StatefulWidget {
  const _HistoryRow({required this.inputs, required this.builder, required this.recent});
  final Set<_HistoryRowState> recent;
  final Record? inputs;
  final WidgetBuilder builder;

  @override
  State<_HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends State<_HistoryRow> with AutomaticKeepAliveClientMixin<_HistoryRow> {
  Widget? _child;
  // Hold a small, bounded set of recently mounted rows across direction
  // changes. Unlike a large scroll cache, this lays out no extra history.
  static const _recentLimit = 16;

  @override
  bool get wantKeepAlive => widget.recent.contains(this);

  @override
  void initState() {
    super.initState();
    if (widget.inputs != null) {
      final recent = widget.recent;
      recent.add(this);
      if (recent.length > _recentLimit) {
        final oldest = recent.first;
        recent.remove(oldest);
        // The sliver can mount and evict a row in one jump. Let Flutter
        // finish installing its initial keep-alive before releasing it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (oldest.mounted) oldest.updateKeepAlive();
        });
      }
    }
  }

  @override
  void dispose() {
    widget.recent.remove(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(_HistoryRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inputs == null || widget.inputs != oldWidget.inputs) _child = null;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _child ??= widget.builder(context);
  }
}

class SmartTranscriptChildDelegate extends SliverChildBuilderDelegate {
  final List<String> itemKeys;
  final Map<String, double> heightCache;
  final bool backwards;

  SmartTranscriptChildDelegate({
    required IndexedWidgetBuilder builder,
    required this.itemKeys,
    required this.heightCache,
    int semanticStart = 0,
    this.backwards = false,
  }) : super(
         (context, index) => KeyedSubtree(key: ValueKey(itemKeys[index]), child: builder(context, index)),
         semanticIndexCallback: (_, index) => semanticStart + (backwards ? itemKeys.length - index - 1 : index),
         findChildIndexCallback: (key) {
           final index = key is ValueKey<String> ? itemKeys.indexOf(key.value) : -1;
           return index < 0 ? null : index;
         },
         childCount: itemKeys.length,
       );

  @override
  double? estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) {
    final total = itemKeys.length;
    if (total == 0) return null;
    if (lastIndex >= total - 1) return trailingScrollOffset;
    // Older pages can have a very different mix of heights than recent replies.
    // Use the laid-out range on that side of the center for unseen rows.
    final avg = backwards && lastIndex >= firstIndex
        ? (trailingScrollOffset - leadingScrollOffset) / (lastIndex - firstIndex + 1)
        : heightCache.isEmpty
        ? 120.0
        : heightCache.values.reduce((sum, height) => sum + height) / heightCache.length;

    double estimatedAfter = 0;
    for (int i = lastIndex + 1; i < total; i++) {
      estimatedAfter += heightCache[itemKeys[i]] ?? avg;
    }

    return trailingScrollOffset + estimatedAfter;
  }
}

/// Narrowest chat pane whose header keeps the chips on the title's line.
const double _kSessionHeaderInlineMinWidth = 640;

class TranscriptView extends ConsumerStatefulWidget {
  final String sessionId;

  const TranscriptView({super.key, required this.sessionId});

  @override
  ConsumerState<TranscriptView> createState() => _TranscriptViewState();
}

class _TranscriptViewState extends ConsumerState<TranscriptView> with SingleTickerProviderStateMixin {
  late final BottomAnchoredScrollController _scrollController = BottomAnchoredScrollController(
    shouldAnchorToBottom: () => !_userScrolledUpNotifier.value,
    smoothWheel: () => _smoothWheel,
    forwardExtent: () {
      final center = _centerSliver.currentContext?.findRenderObject();
      return center is RenderSliver ? center.geometry?.scrollExtent : null;
    },
  );
  bool get _smoothWheel => defaultTargetPlatform == TargetPlatform.windows && !FrameMotion.reduced(context);
  final ValueNotifier<bool> _userScrolledUpNotifier = ValueNotifier<bool>(false);
  bool get _userScrolledUp => _userScrolledUpNotifier.value;
  set _userScrolledUp(bool value) => _userScrolledUpNotifier.value = value;

  bool _isProgrammaticScroll = false;

  /// The message the pin rail last jumped to, highlighted for [FrameMotionTokens.jumpHighlight].
  String? _highlightedEntryId;
  Timer? _highlightTimer;

  /// Whether the transcript scrolls: the pin rail shows only then.
  bool _canScroll = false;

  /// The keys of the transcript items, top to bottom, as the last build laid them out.
  List<String> _itemKeys = const [];
  final Map<String, RenderBox> _itemBoxes = {};
  final _recentRows = <_HistoryRowState>{};
  int _centerIndex = 0;

  /// Frames a jump waits for its message to be laid out before it gives up.
  static const int _maxJumpFrames = 8;
  String? _lastHandledUiRequestId;

  static const int _historyPageSize = 20;
  static const int _openingRows = 10;
  // Fetch ahead while the reader is still moving through the current page.
  static const double _historyPrefetchScreens = 3;
  static const Duration _wheelQuietPeriod = FrameMotion.panel;
  Timer? _wheelRelease;
  bool _loadingHistory = false;
  Future<int>? _pendingPage;
  int _seekGeneration = 0;

  /// Closes the chat search bar as an Escape layer while the bar is open on this session.
  void Function()? _unregisterChatSearchEscape;

  /// The entries and live text the chat search bar last searched, so streamed text re-searches once per change.
  SessionState? _chatSearchSource;

  /// Whether a chat search bar move is loading older history to find its match (#345).
  bool _searchingOlderHistory = false;
  // Counts the older-history searches, so a newer one (for a new query) supersedes a search still paging.
  int _olderSearchToken = 0;
  PinRailOverlay? _pinRail;

  /// Entry ids of the messages laid out in the viewport, for the pin rail. Measured at most once per frame.
  final _visibleEntries = ValueNotifier<Set<String>>(const {});
  bool _visibilityScheduled = false;
  bool _trackVisibility = false;

  /// The grouped blocks of the last build, to find the messages a collapsed step row holds.
  List<TranscriptBlock> _blocks = const [];
  SurfacePlacement _surfacePlacement = const SurfacePlacement({}, {});
  final _surfaceKeys = <(String, String), GlobalKey>{};

  late final AnimationController _wheelEdgeFeedback = AnimationController(vsync: this, duration: FrameMotion.small);

  final Map<String, double> _entryHeights = {};

  // Rows before this key grow upward. Later rows keep their scroll coordinates
  // even when a newly fetched page has never been measured.
  final _centerSliver = GlobalKey();
  String? _historyCenter;
  double _wheelDirection = 1;

  bool _initialScrollDone = false;

  bool _isRenaming = false;
  final TextEditingController _renameController = TextEditingController();
  final FocusNode _renameFocusNode = FocusNode();
  final Set<String> _expandedThinkingBlocks = <String>{};

  /// The latest entry at the last build. Prepending history does not change it.
  String? _lastEntryId;

  static final RegExp _ansiEscape1 = RegExp(r'\x1B\[[0-9;]*[a-zA-Z]');
  static final RegExp _ansiEscape2 = RegExp(r'\x1B\([B0-9]');

  static final RegExp _controlChars = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]');
  static final RegExp _splitListDelim = RegExp(r'[,;\s]+');

  Widget? _cachedBentoHeader;
  String? _cachedHeaderSessionName;
  String? _cachedHeaderCwd;
  AgentStatus? _cachedHeaderAgentStatus;
  String? _cachedHeaderModel;
  String? _cachedHeaderThinkingLevel;
  String? _cachedHeaderContextLabel;
  Color? _cachedHeaderContextIconColor;
  num? _cachedHeaderCost;
  bool? _cachedHeaderIsRenaming;
  bool? _cachedHeaderIsCompact;
  FrameTokens? _cachedHeaderTokens;
  AppStrings? _cachedHeaderStrings;
  List<MapEntry<String, dynamic>>? _cachedHeaderExtStatuses;
  AppStrings _currentStrings = const AppStrings(AppLanguage.defaultLanguage);

  bool _extensionStatusesEqual(List<MapEntry<String, dynamic>> a, List<MapEntry<String, dynamic>>? b) {
    if (b == null || a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].key != b[i].key || a[i].value != b[i].value) return false;
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_scheduleVisibility);
    _refreshDefaultsWhenDrawn();
  }

  /// The model and thinking defaults are asked for once the session's first messages are drawn (#233).
  void _refreshDefaultsWhenDrawn() {
    final sessionId = widget.sessionId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.sessionId != sessionId) return;
      final notifier = ref.read(sessionStateFamily(sessionId).notifier);
      unawaited(notifier.firstSnapshotDrawn.then((_) => notifier.mounted ? notifier.refreshDefaults() : null));
    });
  }

  @override
  void didUpdateWidget(TranscriptView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId) {
      _surfaceKeys.clear();
      _isRenaming = false;
      _cachedBentoHeader = null;
      _cachedHeaderExtStatuses = null;
      _expandedThinkingBlocks.clear();
      _wheelRelease?.cancel();
      _wheelEdgeFeedback.reset();
      _lastEntryId = null;
      _loadingHistory = false;
      _historyCenter = null;
      _seekGeneration++;
      _pendingPage = null;
      _entryHeights.clear();
      _pinRail = null;
      _visibleEntries.value = const {};
      _initialScrollDone = false;
      _userScrolledUp = false;
      _refreshDefaultsWhenDrawn();
    }
  }

  void _startRenaming(String currentName) {
    setState(() {
      _isRenaming = true;
      _cachedBentoHeader = null;
      _renameController.text = currentName;
      _renameController.selection = TextSelection(baseOffset: 0, extentOffset: currentName.length);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _renameFocusNode.canRequestFocus) {
        _renameFocusNode.requestFocus();
      }
    });
  }

  void _cancelRename() {
    if (!_isRenaming) return;
    setState(() {
      _isRenaming = false;
      _cachedBentoHeader = null;
    });
  }

  Future<void> _submitRename() async {
    if (!_isRenaming) return;
    final newName = _renameController.text.trim();
    setState(() {
      _isRenaming = false;
      _cachedBentoHeader = null;
    });
    if (newName.isEmpty) return;

    final currentState = ref.read(sessionStateFamily(widget.sessionId));
    if (newName == (currentState.sessionName ?? widget.sessionId)) return;

    try {
      final notifier = ref.read(sessionStateFamily(widget.sessionId).notifier);
      await notifier.rename(newName);
      ref.invalidate(sessionListProvider);
    } catch (e) {
      if (mounted) {
        FrameSnackBar.show(context, message: _currentStrings.transcriptRenameError('$e'), isError: true);
      }
    }
  }

  Future<int> _page(String sessionId) => _pendingPage ??= ref
      .read(sessionStateFamily(sessionId).notifier)
      .loadOlderHistory(limit: _historyPageSize)
      .whenComplete(() {
        if (mounted && widget.sessionId == sessionId) _pendingPage = null;
      });

  void _scheduleHistoryLoad() {
    if (_loadingHistory || !ref.read(sessionStateFamily(widget.sessionId)).hasMoreHistory) return;
    _loadingHistory = true;
    final sessionId = widget.sessionId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.sessionId == sessionId) unawaited(_loadOlderHistory(sessionId));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _loadOlderHistory(String sessionId) async {
    _pauseStreamFollowing();
    setState(() {});
    await _page(sessionId);
    if (!mounted || widget.sessionId != sessionId) return;

    setState(() => _loadingHistory = false);
  }

  void _handleWheelAtEdge(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _isProgrammaticScroll || !_scrollController.hasClients) return;
    final delta = event.scrollDelta.dy;
    if (delta == 0 || event.scrollDelta.dx.abs() > delta.abs()) return;
    final position = _scrollController.position;
    final atTop = delta < 0 && position.extentBefore == 0;
    final atBottom = delta > 0 && position.extentAfter < delta;
    if (!atTop && !atBottom) {
      _releaseWheelEdge();
      return;
    }
    if (atTop && ref.read(sessionStateFamily(widget.sessionId)).hasMoreHistory) {
      // The next page is still in flight, not a physical edge.
      _scheduleHistoryLoad();
      return;
    }
    if (FrameMotion.reduced(context)) return;

    // Wheel events arrive in bursts. Hold one stretch until the last tick
    // instead of starting another bounce each time the animation finishes.
    if (_wheelDirection != -delta.sign) _wheelEdgeFeedback.reset();
    _wheelDirection = -delta.sign;
    if (_wheelEdgeFeedback.status != AnimationStatus.forward && !_wheelEdgeFeedback.isCompleted) {
      unawaited(_wheelEdgeFeedback.animateTo(1, duration: FrameMotion.micro, curve: FrameMotion.inputCurve));
    }
    _wheelRelease?.cancel();
    _wheelRelease = Timer(_wheelQuietPeriod, _releaseWheelEdge);
  }

  void _releaseWheelEdge() {
    _wheelRelease?.cancel();
    _wheelRelease = null;
    if (_wheelEdgeFeedback.isDismissed || _wheelEdgeFeedback.status == AnimationStatus.reverse) return;
    unawaited(_wheelEdgeFeedback.animateBack(0, duration: FrameMotion.panel, curve: FrameMotion.inputCurve));
  }

  Widget _historyList({
    required List<String> itemKeys,
    required bool hasLoadBanner,
    required bool isCompact,
    required Record? Function(int) rowInputs,
    required IndexedWidgetBuilder builder,
  }) {
    var split = _historyCenter == null ? -1 : itemKeys.indexOf(_historyCenter!);
    if (split < 0) {
      // A variable-height SliverList has to lay out every intervening row
      // when jumping from its start. Open near the tail and let older rows
      // grow upwards just like prepended history. Keep that origin stable
      // as more answers arrive, even when the session started short.
      final first = hasLoadBanner ? 1 : 0;
      split = itemKeys.length - first > _historyPageSize ? itemKeys.length - _openingRows : first;
      _historyCenter = itemKeys.length > split ? itemKeys[split] : null;
    }
    _centerIndex = split;
    Widget buildRow(BuildContext context, int index) => _ItemBox(
      itemKey: itemKeys[index],
      boxes: _itemBoxes,
      child: _HistoryRow(recent: _recentRows, inputs: rowInputs(index), builder: (context) => builder(context, index)),
    );
    final list = CustomScrollView(
      key: const ValueKey('transcript-scroll'),
      // Flutter desktop otherwise paints a second, unsmoothed thumb on top
      // of the interactive transcript scrollbar.
      scrollBehavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      center: _centerSliver,
      physics: MediaQuery.disableAnimationsOf(context) ? const ClampingScrollPhysics() : const BouncingScrollPhysics(),
      controller: _scrollController,
      semanticChildCount: itemKeys.length,
      slivers: [
        if (split > 0)
          SliverPadding(
            padding: const EdgeInsets.only(top: 10),
            sliver: SliverList(
              delegate: SmartTranscriptChildDelegate(
                itemKeys: List.generate(split, (index) => itemKeys[split - 1 - index]),
                heightCache: _entryHeights,
                backwards: true,
                builder: (context, index) => buildRow(context, split - 1 - index),
              ),
            ),
          ),
        SliverPadding(
          key: _centerSliver,
          padding: EdgeInsets.only(top: split == 0 ? 10 : 0, bottom: isCompact ? 16 : 28),
          sliver: SliverList(
            delegate: SmartTranscriptChildDelegate(
              itemKeys: split == 0 ? itemKeys : itemKeys.sublist(split),
              heightCache: _entryHeights,
              semanticStart: split,
              builder: (context, index) => buildRow(context, split + index),
            ),
          ),
        ),
      ],
    );
    // Blend only the top line into the pane surface. The scrollbar and
    // pin rail are outside this stack and keep their original contrast.
    final surface = context.tokens.surface;
    return Stack(
      fit: StackFit.expand,
      children: [
        list,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _scrollController,
              builder: (context, child) {
                // During a session switch the retiring viewport remains
                // attached until the end of the frame.
                final position = _scrollController.positions.lastOrNull;
                if (position == null || !position.hasContentDimensions) {
                  return const SizedBox.shrink();
                }
                final hidden = position.extentBefore;
                if (hidden <= 0) return const SizedBox.shrink();
                return SizedBox(height: math.min(hidden, FrameSpace.x4), child: child);
              },
              child: DecoratedBox(
                key: const ValueKey('history-header-fade'),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [surface, surface.withValues(alpha: 0)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _historyScrollViewport({required Widget child}) => Listener(
    onPointerSignal: _handleWheelAtEdge,
    // Ink responses paint on the nearest Material. Keep that surface inside
    // the viewport clip, including during wheel edge feedback.
    child: Material(
      type: MaterialType.transparency,
      clipBehavior: Clip.hardEdge,
      child: AnimatedBuilder(
        animation: _wheelEdgeFeedback,
        builder: (context, child) {
          const maxBounce = 6.0;
          final offset = FrameMotion.reduced(context) ? 0.0 : _wheelDirection * maxBounce * _wheelEdgeFeedback.value;
          return Transform.translate(offset: Offset(0, offset), child: child);
        },
        child: NotificationListener<ScrollNotification>(onNotification: _handleScrollNotification, child: child),
      ),
    ),
  );

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || !_scrollController.hasClients || _isProgrammaticScroll) return false;
    final userScrollsUp = switch (notification) {
      ScrollUpdateNotification(:final scrollDelta, :final dragDetails) =>
        (scrollDelta ?? 0) < 0 &&
            (dragDetails != null || _scrollController.position.userScrollDirection == ScrollDirection.forward),
      OverscrollNotification(:final overscroll, :final dragDetails) => overscroll < 0 && dragDetails != null,
      _ => false,
    };
    final prefetchDistance = notification.metrics.viewportDimension * _historyPrefetchScreens;
    if (userScrollsUp && notification.metrics.extentBefore <= prefetchDistance) {
      _scheduleHistoryLoad();
    }

    if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.forward) {
        // User intentionally scrolled upward towards older messages
        final dist = _scrollController.position.maxScrollExtent - _scrollController.offset;
        if (dist > 60 && !_userScrolledUp) {
          _userScrolledUp = true;
        }
      } else if (notification.direction == ScrollDirection.reverse) {
        // User scrolled downward towards bottom
        final dist = _scrollController.position.maxScrollExtent - _scrollController.offset;
        if (dist < 40 && _userScrolledUp) {
          _userScrolledUp = false;
        }
      }
    } else if (notification is ScrollUpdateNotification) {
      final dist = _scrollController.position.maxScrollExtent - _scrollController.offset;
      // A wheel reports its direction before moving. Use the actual offset
      // from the update so a single tick can pause stream following.
      // A Windows wheel tick starts with only part of its distance.
      final pauseDistance = notification.dragDetails == null && _smoothWheel ? 30 : 60;
      if (userScrollsUp && dist > pauseDistance && !_userScrolledUp) {
        _userScrolledUp = true;
      } else if (dist < 30 && _userScrolledUp) {
        // Any user scroll that ends at the bottom follows the stream again. A
        // mouse wheel tick has no drag details, and its UserScrollNotification
        // above is sent before the view moves, so it cannot tell on its own.
        _userScrolledUp = false;
      }
    }
    return false;
  }

  void _pauseStreamFollowing() {
    _userScrolledUp = true;
  }

  /// The chat search bar's state changed: it opened, its query moved, or it asks for the current match to be shown.
  void _onChatSearchChanged(ChatSearchState? previous, ChatSearchState next) {
    if (!next.isOpenFor(widget.sessionId)) {
      _unregisterChatSearchEscape?.call();
      _unregisterChatSearchEscape = null;
      return;
    }
    _registerChatSearchEscape();
    final wasOpen = previous != null && previous.isOpenFor(widget.sessionId);
    if (!wasOpen || previous.query != next.query) {
      _syncChatSearch();
      // A query with no loaded match searches older history on its own, as far as history goes.
      final search = ref.read(chatSearchProvider);
      final historyLeft = ref.read(sessionStateFamily(widget.sessionId)).hasMoreHistory;
      if (search.query.isNotEmpty && search.matches.isEmpty && historyLeft) unawaited(_searchOlderHistory());
    }
    if (wasOpen && previous.revealSerial != next.revealSerial) _revealChatSearchMatch();
  }

  /// While the bar is open, Escape closes it first, and a running agent is not interrupted by that Escape.
  void _registerChatSearchEscape() {
    _unregisterChatSearchEscape ??= ref.read(escapeLayersProvider).register(EscapeLayer.chatSearch, () {
      ref.read(chatSearchProvider.notifier).close();
      return true;
    });
  }

  /// Searches the loaded entries for the bar's query and stores the result. The entry at the bottom of the view
  /// is the anchor for a new query.
  void _syncChatSearch() {
    final search = ref.read(chatSearchProvider);
    if (!search.isOpenFor(widget.sessionId)) return;
    final query = search.query;
    final notifier = ref.read(chatSearchProvider.notifier);
    if (query.isEmpty) {
      notifier.setResults(query: query, matches: const [], anchorOrder: -1);
      return;
    }
    final sessionState = ref.read(sessionStateFamily(widget.sessionId));
    // Searched in the grouping that keeps step groups apart from the answers, whatever grouping the view draws.
    final live = TranscriptLiveState.fromSession(sessionState);
    final blocks = groupTranscript(entries: sessionState.entries, mode: StepGroupingMode.always, live: live);
    final templates = ref.read(sessionPromptTemplatesProvider(widget.sessionId));
    final entries = chatSearchEntries(blocks: blocks, templates: templates, live: live);
    notifier.setResults(
      query: query,
      matches: findChatMatches(entries, query),
      anchorOrder: _chatSearchAnchorOrder(entries),
    );
  }

  /// Streamed text and new entries can add matches to an open search. The results follow them without moving
  /// the view, so this runs after the frame that laid them out.
  void _refreshChatSearchAfterStream(SessionState session) {
    final search = ref.read(chatSearchProvider);
    if (!search.isOpenFor(widget.sessionId) || search.query.isEmpty) return;
    final previous = _chatSearchSource;
    if (previous != null &&
        identical(session.entries, previous.entries) &&
        identical(session.pendingSurfaces, previous.pendingSurfaces) &&
        identical(session.activeToolCalls, previous.activeToolCalls) &&
        session.currentStreamingText == previous.currentStreamingText &&
        session.isStreaming == previous.isStreaming &&
        session.agentStatus == previous.agentStatus) {
      return;
    }
    _chatSearchSource = session;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncChatSearch();
    });
  }

  /// The order of the last searchable entry whose row starts above the bottom of the viewport, or -1.
  int _chatSearchAnchorOrder(List<ChatSearchEntry> entries) {
    final position = _scrollController.positions.lastOrNull;
    if (position == null || !position.hasViewportDimension) return -1;
    final height = position.viewportDimension;
    final orderOf = {
      for (final entry in entries) (_surfacePlacement.rows[entry.entryId] ?? entry.entryId): entry.order,
    };
    var anchor = -1;
    RenderObject? viewport;
    for (final MapEntry(key: key, value: box) in _itemBoxes.entries) {
      final order = orderOf[key];
      if (order == null || !historyRowLaidOut(box)) continue;
      viewport ??= RenderAbstractViewport.maybeOf(box);
      if (viewport == null) return anchor;
      if (box.localToGlobal(Offset.zero, ancestor: viewport).dy >= height) continue;
      if (order > anchor) anchor = order;
    }
    return anchor;
  }

  /// Brings the bar's current match into view, the way the pin rail jumps, and stops the stream from following.
  void _revealChatSearchMatch() {
    final match = ref.read(chatSearchProvider).currentMatch;
    if (match == null) return;
    final generation = ++_seekGeneration;
    _pauseStreamFollowing();
    unawaited(_scrollEntryIntoView(match.entryId, generation, toMatch: true));
  }

  /// A move asked by the chat search bar. Going past the oldest loaded match (or with none loaded) searches older
  /// history first, while the session has any, so the match found is the nearest one above what is loaded.
  void _stepChatSearch(int step) {
    final search = ref.read(chatSearchProvider);
    final pastOldest = search.matches.isEmpty || (step < 0 && search.current <= 0);
    final olderLeft = ref.read(sessionStateFamily(widget.sessionId)).hasMoreHistory;
    if (pastOldest && olderLeft && search.query.isNotEmpty && search.isOpenFor(widget.sessionId)) {
      if (!_searchingOlderHistory) unawaited(_searchOlderHistory());
      return;
    }
    final notifier = ref.read(chatSearchProvider.notifier);
    if (step > 0) {
      notifier.next();
    } else {
      notifier.previous();
    }
  }

  /// Loads older history pages and searches them until a match older than the oldest one loaded turns up, or
  /// history runs out. Then the current match moves to the newest such match, or stays where it is when none
  /// was found. A newer search (a new query) or a session switch or a closed bar stops it.
  Future<void> _searchOlderHistory() async {
    final sessionId = widget.sessionId;
    final query = ref.read(chatSearchProvider).query;
    final token = ++_olderSearchToken;
    bool current() {
      if (!mounted || widget.sessionId != sessionId || token != _olderSearchToken) return false;
      final search = ref.read(chatSearchProvider);
      return search.isOpenFor(sessionId) && search.query == query;
    }

    _searchingOlderHistory = true;
    // The oldest match loaded before paging: a match older than it is one the paging found.
    final oldestEntryId = ref.read(chatSearchProvider).matches.firstOrNull?.entryId;
    setState(() => _loadingHistory = true);
    while (current() && ref.read(sessionStateFamily(sessionId)).hasMoreHistory) {
      final loaded = ref.read(sessionStateFamily(sessionId)).entries.length;
      await _page(sessionId);
      if (!current()) break;
      _syncChatSearch();
      if (_olderMatchIndex(oldestEntryId) >= 0) break;
      if (ref.read(sessionStateFamily(sessionId)).entries.length == loaded) break;
    }
    if (token == _olderSearchToken) {
      _searchingOlderHistory = false;
      if (mounted && widget.sessionId == sessionId) setState(() => _loadingHistory = false);
    }
    if (!current()) return;

    final index = _olderMatchIndex(oldestEntryId);
    if (index >= 0) ref.read(chatSearchProvider.notifier).selectMatch(index, reveal: true);
  }

  /// The index of the newest match that is older than [oldestEntryId], the entry of the oldest match loaded
  /// before paging; -1 when no match is older. Matches come in transcript order, so the matches before the
  /// first match of that entry are the older ones. With no match loaded before, any match is the newest one.
  int _olderMatchIndex(String? oldestEntryId) {
    final matches = ref.read(chatSearchProvider).matches;
    if (oldestEntryId == null) return matches.length - 1;
    final first = matches.indexWhere((match) => match.entryId == oldestEntryId);
    return first > 0 ? first - 1 : -1;
  }

  /// The pin rail's jump: loads older history pages until the message is there, jumps to it and highlights it
  /// briefly. A newer jump supersedes one still loading or scrolling.
  Future<void> _jumpToEntry(String entryId, {String? toolCallId}) async {
    final generation = ++_seekGeneration;
    final sessionId = widget.sessionId;
    bool current() => mounted && widget.sessionId == sessionId && generation == _seekGeneration;
    bool loaded() => ref
        .read(sessionStateFamily(sessionId))
        .entries
        .any((entry) => entry.id == entryId || entry.toolCalls.any((tool) => tool.toolCallId == toolCallId));
    _pauseStreamFollowing();
    while (current() && !loaded()) {
      final before = ref.read(sessionStateFamily(sessionId));
      if (!before.hasMoreHistory) break;
      setState(() => _loadingHistory = true);
      await _page(sessionId);
      if (!mounted || widget.sessionId != sessionId) return;
      setState(() => _loadingHistory = false);
      if (ref.read(sessionStateFamily(sessionId)).entries.length == before.entries.length) break;
    }
    if (!current() || !loaded()) return;
    var target = entryId;
    if (toolCallId != null) {
      // The rows of a page just loaded are placed by the next build.
      await WidgetsBinding.instance.endOfFrame;
      if (!current()) return;
      target = _answerRow(toolCallId) ?? _rowOf(entryId) ?? _rowOf(toolCallId) ?? entryId;
    }
    _highlightTimer?.cancel();
    setState(() => _highlightedEntryId = target);
    _highlightTimer = Timer(FrameMotionTokens.jumpHighlight, () {
      if (mounted) setState(() => _highlightedEntryId = null);
    });
    await _scrollEntryIntoView(target, generation);
  }

  /// The row whose answer shows the revision that [toolCallId] published.
  String? _answerRow(String toolCallId) {
    for (final MapEntry(key: row, value: parts) in _surfacePlacement.answers.entries) {
      if (parts.any((part) => part is PlacedSurface && part.surface?.toolCallId == toolCallId)) return row;
    }
    return null;
  }

  /// Jumps until the item of [entryId] is laid out, then brings it into view without animating through the rows
  /// between. An item that is not laid out yet is first reached by the estimated offset of the items above it.
  ///
  /// With [toMatch] the view brings the current chat search match into the item rather than the item's top.
  Future<void> _scrollEntryIntoView(String entryId, int generation, {bool toMatch = false}) async {
    for (var frame = 0; frame < _maxJumpFrames; frame++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scrollController.hasClients || generation != _seekGeneration) return;
      final position = _scrollController.position;
      final row = _rowOf(entryId);
      final box = row == null ? null : _itemBoxes[row];
      if (box != null && historyRowLaidOut(box)) {
        _isProgrammaticScroll = true;
        final target = (toMatch ? findCurrentTextMatchAnchor(box) : null) ?? box;
        final reveal = RenderAbstractViewport.of(box).getOffsetToReveal(target, 0.2).offset;
        position.jumpTo(reveal.clamp(position.minScrollExtent, position.maxScrollExtent).toDouble());
        _isProgrammaticScroll = false;
        // Another frame confirms the target after rows above it were measured.
        if (frame > 0) return;
        continue;
      }
      final index = row == null ? -1 : _itemKeys.indexOf(row);
      if (index < 0) return;
      final average = _entryHeights.isEmpty
          ? 0.0
          : _entryHeights.values.reduce((sum, height) => sum + height) / _entryHeights.length;
      // Rows before the opening anchor occupy negative offsets, including
      // when a pin loads another page.
      var offset = 0.0;
      if (index < _centerIndex) {
        for (var i = index; i < _centerIndex; i++) {
          offset -= _entryHeights[_itemKeys[i]] ?? average;
        }
      } else {
        for (var i = _centerIndex; i < index; i++) {
          offset += _entryHeights[_itemKeys[i]] ?? average;
        }
      }
      _isProgrammaticScroll = true;
      _scrollController.jumpTo(offset.clamp(position.minScrollExtent, position.maxScrollExtent));
      _isProgrammaticScroll = false;
    }
  }

  /// The row that shows [entryId]: its own, or the collapsed step row that holds it.
  String? _rowOf(String entryId) {
    if (_itemBoxes.containsKey(entryId) || _itemKeys.contains(entryId)) return entryId;
    if (_surfacePlacement.rows[entryId] case final row?) return row;
    for (final block in _blocks) {
      if (block is EntryBlock && block.entry.toolCalls.any((tool) => tool.toolCallId == entryId)) return block.entry.id;
      if (block is StepsGroupBlock && block.steps.any((step) => step.id == entryId)) {
        return SurfacePlacement.stepRow(block);
      }
    }
    return null;
  }

  /// Schedules one measurement of the rows on screen after the current frame.
  void _scheduleVisibility() {
    if (!_trackVisibility || _visibilityScheduled) return;
    _visibilityScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (mounted) _measureVisibility();
    });
    if (binding.schedulerPhase == SchedulerPhase.idle) binding.ensureVisualUpdate();
  }

  /// Collects the messages whose rows intersect the viewport. Rows the sliver only keeps alive, or lays out in its
  /// cache area, do not count. The rail repaints only when the set changes.
  void _measureVisibility() {
    final position = _scrollController.positions.lastOrNull;
    if (position == null || !position.hasViewportDimension) return;
    final height = position.viewportDimension;
    final visible = <String>{};
    RenderObject? viewport;
    for (final MapEntry(key: key, value: box) in _itemBoxes.entries) {
      if (!historyRowLaidOut(box) || box.size.height <= 0) continue;
      viewport ??= RenderAbstractViewport.maybeOf(box);
      if (viewport == null) return;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (top >= height || top + box.size.height <= 0) continue;
      if (!key.startsWith('steps_')) {
        visible.add(key);
        continue;
      }
      for (final block in _blocks) {
        if (block is StepsGroupBlock && SurfacePlacement.stepRow(block) == key) {
          visible.addAll(block.steps.map((step) => step.id));
          break;
        }
      }
    }
    if (!setEquals(visible, _visibleEntries.value)) _visibleEntries.value = visible;
  }

  void _updateCanScroll(ScrollMetrics metrics) {
    _scheduleVisibility();
    final canScroll = metrics.maxScrollExtent > metrics.minScrollExtent;
    if (canScroll != _canScroll && mounted) setState(() => _canScroll = canScroll);
  }

  void _followStream() {
    if (!_scrollController.hasClients || _userScrolledUp) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final current = _scrollController.offset;
    final delta = maxScroll - current;
    if (delta <= 0.5) return;

    _isProgrammaticScroll = true;
    _scrollController.jumpTo(maxScroll);
    scheduleMicrotask(() {
      _isProgrammaticScroll = false;
    });
  }

  void _scrollToBottomFull() {
    if (!_scrollController.hasClients) return;
    _isProgrammaticScroll = true;
    _userScrolledUp = false;
    final position = _scrollController.position;
    _scrollController.jumpTo(position.maxScrollExtent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) {
        _isProgrammaticScroll = false;
        return;
      }
      if (_scrollController.position.maxScrollExtent > _scrollController.offset) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _isProgrammaticScroll = false;
          if (!_scrollController.hasClients) return;
          if (_scrollController.position.maxScrollExtent > _scrollController.offset) {
            _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
          }
        });
      } else {
        _isProgrammaticScroll = false;
      }
    });
  }

  void _scrollToBottom({bool animate = true}) {
    if (!_scrollController.hasClients) return;
    _isProgrammaticScroll = true;
    _userScrolledUp = false;
    final maxScroll = _scrollController.position.maxScrollExtent;
    if (animate && !FrameMotion.reduced(context)) {
      unawaited(
        _scrollController
            .animateTo(maxScroll, duration: context.tokens.panelDuration, curve: FrameMotion.enterCurve)
            .whenComplete(() {
              _isProgrammaticScroll = false;
            }),
      );
    } else {
      _scrollController.jumpTo(maxScroll);
      scheduleMicrotask(() {
        _isProgrammaticScroll = false;
      });
    }
  }

  @override
  void dispose() {
    _renameController.dispose();
    _renameFocusNode.dispose();
    _wheelRelease?.cancel();
    _wheelEdgeFeedback.dispose();
    _highlightTimer?.cancel();
    _unregisterChatSearchEscape?.call();
    _scrollController.removeListener(_scheduleVisibility);
    _scrollController.dispose();
    _userScrolledUpNotifier.dispose();
    _visibleEntries.dispose();
    super.dispose();
  }

  void _checkPendingUiRequests(List<Map<String, dynamic>> requests) {
    if (requests.isEmpty) return;
    final req = requests.last;
    final reqId = req['requestId']?.toString();
    if (reqId != null && reqId != _lastHandledUiRequestId) {
      _lastHandledUiRequestId = reqId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (req['method'] == 'notify') {
          FrameSnackBar.show(context, message: req['message']?.toString() ?? _currentStrings.transcriptNotification);
        }
      });
    }
  }

  String _formatTokens(Object? value) {
    if (value is! num) return '—';
    final count = value.toInt();
    if (count >= 1000000) return '${(count / 1000000).toStringAsFixed(1)}M';
    if (count >= 10000) return '${(count / 1000).round()}k';
    if (count >= 1000) return '${(count / 1000).toStringAsFixed(1)}k';
    return '$count';
  }

  String _cleanStatusValue(String raw) {
    if (!raw.contains('\x1B') && !raw.contains('[') && !raw.contains('"') && !raw.contains("'")) {
      final t = raw.trim();
      return t.isEmpty ? '—' : t.toUpperCase();
    }

    var s = raw.replaceAll(_ansiEscape1, '');
    s = s.replaceAll(_ansiEscape2, '');
    s = s.replaceAll(_controlChars, '');
    s = s.trim();

    if (s.startsWith('[') && s.endsWith(']')) {
      final inner = s.substring(1, s.length - 1).trim();
      final parts = inner.split(_splitListDelim);
      if (parts.isNotEmpty && parts.every((p) => int.tryParse(p) != null)) {
        try {
          final bytes = parts.map((p) => int.parse(p)).toList();
          if (bytes.every((b) => b >= 32 && b <= 126)) {
            return String.fromCharCodes(bytes).toUpperCase();
          }
        } catch (_) {}
      }
    }

    if ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'"))) {
      s = s.substring(1, s.length - 1).trim();
    }

    return s.isEmpty ? '—' : s.toUpperCase();
  }

  Widget _metricChip(
    FrameTokens tokens,
    String label,
    String value, {
    IconData? leadingIcon,
    Color? iconColor,
    Color? valueColor,
    void Function(BuildContext)? onTap,
    IconData? trailingIcon,
    Key? key,
  }) {
    return Builder(
      key: key,
      builder: (chipContext) {
        final chip = Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.radiusSm),
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leadingIcon != null) ...[
                Icon(leadingIcon, size: 12, color: iconColor ?? tokens.textMuted),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$label · ',
                        style: TextStyle(color: tokens.textMuted, fontSize: FrameText.of(context).caption.fontSize),
                      ),
                      TextSpan(
                        text: value,
                        style: TextStyle(
                          color: valueColor ?? tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: FrameText.of(context).caption.fontSize,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 3),
                Icon(trailingIcon, size: 11, color: tokens.textMuted),
              ],
            ],
          ),
        );

        if (onTap == null) return chip;

        return InkWell(
          onTap: () => onTap(chipContext),
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          child: chip,
        );
      },
    );
  }

  Future<void> _showCostBreakdownDialog(
    BuildContext chipContext,
    double? mainAgentCost,
    SessionState sessionState,
  ) async {
    final tokens = context.tokens;

    final Map<String, double> agentModelCosts = {};
    final Map<String, int> agentModelTokens = {};

    void parseModelsMap(dynamic map) {
      if (map is! Map) return;
      for (final entry in map.entries) {
        final mName = entry.key.toString();
        final val = entry.value;
        final mCost = (val is Map ? _costValue(val['cost']) : val) as num?;
        if (mCost != null) {
          agentModelCosts[mName] = mCost.toDouble();
        }
        if (val is Map) {
          final toks = val['tokens'];
          final totalTok = toks is Map ? (toks['total'] as num?) : (val['totalTokens'] as num? ?? val['total'] as num?);
          if (totalTok != null) {
            agentModelTokens[mName] = totalTok.toInt();
          }
        }
      }
    }

    parseModelsMap(sessionState.sessionStats?['models']);
    if (agentModelCosts.isEmpty) parseModelsMap(sessionState.sessionStats?['byModel']);
    if (agentModelCosts.isEmpty) parseModelsMap(sessionState.usage?['models']);
    if (agentModelCosts.isEmpty) parseModelsMap(sessionState.usage?['byModel']);

    if (agentModelCosts.isEmpty) {
      for (final e in sessionState.entries) {
        final m = e.metadata?['model']?.toString();
        if (m != null && m.isNotEmpty) {
          final u = e.metadata?['usage'];
          final c = u is Map ? _costValue(u['cost']) : null;
          final costNum = (c as num?)?.toDouble() ?? 0.0;
          if (costNum > 0) {
            agentModelCosts[m] = (agentModelCosts[m] ?? 0.0) + costNum;
          }
          if (u is Map) {
            final tokens = u['tokens'];
            final t = tokens is Map ? (tokens['total'] as num?) : (u['totalTokens'] as num? ?? u['total'] as num?);
            if (t != null) {
              agentModelTokens[m] = (agentModelTokens[m] ?? 0) + t.toInt();
            }
          }
        }
      }
    }

    String formatTokens(int tokens) {
      if (tokens >= 1000000000) {
        return '${(tokens / 1000000000).toStringAsFixed(1)}B tokens';
      } else if (tokens >= 1000000) {
        return '${(tokens / 1000000).toStringAsFixed(1)}M tokens';
      } else if (tokens >= 1000) {
        return '${(tokens / 1000).toStringAsFixed(1)}k tokens';
      }
      return '$tokens tokens';
    }

    await showFrameDialogBuilder<void>(
      context: context,
      builder: (dialogCtx) {
        int level = 0; // 0: Overview, 1: Main Agent Models, 2: Subagents Breakdown

        return StatefulBuilder(
          builder: (ctx, setDialogState) => Consumer(
            builder: (ctx, dialogRef, _) {
              final strings = dialogRef.watch(appStringsProvider);
              final subagents = dialogRef.watch(subagentsFamily(sessionState.sessionId));
              final agents = subagents.where((sub) => !sub.isUnlinked).toList();
              final subagentsCost = agents.fold<double>(0, (sum, sub) => sum + (sub.cost ?? 0));
              final knownSubagentCosts = agents.where((sub) => sub.cost != null).length;
              final subagentsCostLabel = knownSubagentCosts == 0
                  ? strings.transcriptNotAvailable
                  : '${knownSubagentCosts < agents.length ? strings.subagentsPartialCostPrefix : ''}\$${subagentsCost.toStringAsFixed(4)}';
              final sessionCostLabel = mainAgentCost == null
                  ? strings.transcriptNotAvailable
                  : '\$${mainAgentCost.toStringAsFixed(4)}';
              final agentCount = agents.length;
              Widget content;
              String title;

              if (level == 1) {
                // Level 1: Agent Models
                title = strings.transcriptAgentModelCosts;
                content = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        border: Border.all(color: tokens.border.withValues(alpha: 0.6)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              strings.transcriptCostReportedByPi,
                              style: TextStyle(
                                color: tokens.textSecondary,
                                fontSize: FrameText.of(context).caption.fontSize,
                              ),
                            ),
                          ),
                          Text(
                            sessionCostLabel,
                            style: TextStyle(
                              color: tokens.syntaxString,
                              fontWeight: FontWeight.bold,
                              fontFamily: tokens.monoFontFamily,
                              fontSize: FrameText.of(context).label.fontSize,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (agentModelCosts.isEmpty)
                      Text(
                        strings.transcriptModelCostsUnavailable,
                        style: TextStyle(color: tokens.textMuted, fontSize: FrameText.of(context).caption.fontSize),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 280),
                        child: ListView(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          children: agentModelCosts.entries.map((entry) {
                            return Container(
                              key: ValueKey('agent-model-cost-${entry.key}'),
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: tokens.surface,
                                borderRadius: BorderRadius.circular(tokens.radiusSm),
                                border: Border.all(color: tokens.border.withValues(alpha: 0.5)),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Icon(FrameIcons.model.regular, size: 13, color: tokens.syntaxKeyword),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                entry.key,
                                                style: TextStyle(
                                                  color: tokens.textPrimary,
                                                  fontSize: FrameText.of(context).caption.fontSize,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              if (agentModelTokens[entry.key] != null &&
                                                  agentModelTokens[entry.key]! > 0)
                                                Padding(
                                                  padding: const EdgeInsets.only(top: 2),
                                                  child: Text(
                                                    formatTokens(agentModelTokens[entry.key]!),
                                                    style: TextStyle(
                                                      color: tokens.textMuted,
                                                      fontSize: FrameText.of(context).caption.fontSize,
                                                      fontFamily: tokens.monoFontFamily,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    '\$${entry.value.toStringAsFixed(4)}',
                                    style: TextStyle(
                                      color: tokens.syntaxString,
                                      fontFamily: tokens.monoFontFamily,
                                      fontSize: FrameText.of(context).caption.fontSize,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                  ],
                );
              } else if (level == 2) {
                // Level 2: Subagents Breakdown
                title = strings.transcriptSubagentModelCosts;
                content = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        border: Border.all(color: tokens.border.withValues(alpha: 0.6)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              strings.transcriptChildSessionCosts(agentCount),
                              style: TextStyle(
                                color: tokens.textSecondary,
                                fontSize: FrameText.of(context).caption.fontSize,
                              ),
                            ),
                          ),
                          Text(
                            subagentsCostLabel,
                            style: TextStyle(
                              color: tokens.syntaxString,
                              fontWeight: FontWeight.bold,
                              fontFamily: tokens.monoFontFamily,
                              fontSize: FrameText.of(context).label.fontSize,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (subagents.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Center(
                          child: Text(
                            strings.transcriptNoSubagentsExecuted,
                            style: TextStyle(color: tokens.textMuted, fontSize: FrameText.of(context).caption.fontSize),
                          ),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemCount: subagents.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (ctx, i) {
                            final sub = subagents[i];
                            final subCost = sub.cost != null
                                ? '\$${sub.cost!.toStringAsFixed(4)}'
                                : strings.transcriptNotAvailable;
                            final subModel = sub.model ?? strings.transcriptNotAvailable;
                            if (sub.isUnlinked) {
                              return Padding(
                                key: ValueKey('unlinked-session-cost-${sub.id}'),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                child: Text(
                                  strings.transcriptUnattributedChildSession(sub.name, subModel, subCost),
                                  style: TextStyle(
                                    color: tokens.textMuted,
                                    fontSize: FrameText.of(context).caption.fontSize,
                                  ),
                                ),
                              );
                            }

                            return Container(
                              key: ValueKey('subagent-cost-item-${sub.id}'),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: tokens.surface,
                                borderRadius: BorderRadius.circular(tokens.radiusSm),
                                border: Border.all(color: tokens.border.withValues(alpha: 0.5)),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          sub.name.isNotEmpty ? sub.name : strings.transcriptSubagentNumbered(i + 1),
                                          style: TextStyle(
                                            color: tokens.textPrimary,
                                            fontSize: FrameText.of(context).caption.fontSize,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 2),
                                        Row(
                                          children: [
                                            Icon(FrameIcons.model.regular, size: 10, color: tokens.syntaxFunction),
                                            const SizedBox(width: 3),
                                            Text(
                                              subModel,
                                              style: TextStyle(
                                                color: tokens.textSecondary,
                                                fontSize: FrameText.of(context).caption.fontSize,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    subCost,
                                    style: TextStyle(
                                      color: tokens.syntaxString,
                                      fontFamily: tokens.monoFontFamily,
                                      fontSize: FrameText.of(context).caption.fontSize,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                );
              } else {
                // Level 0: Main Overview (Total, Agent, Subagents)
                title = strings.transcriptSessionCostBreakdown;
                content = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        border: Border.all(color: tokens.border.withValues(alpha: 0.6)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              strings.transcriptCostReportedByPi,
                              style: TextStyle(
                                color: tokens.textSecondary,
                                fontSize: FrameText.of(context).caption.fontSize,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Text(
                            sessionCostLabel,
                            style: TextStyle(
                              color: tokens.syntaxString,
                              fontWeight: FontWeight.bold,
                              fontFamily: tokens.monoFontFamily,
                              fontSize: FrameText.of(context).body.fontSize,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      strings.transcriptPiCostDisclaimer,
                      style: TextStyle(color: tokens.textMuted, fontSize: FrameText.of(context).caption.fontSize),
                    ),
                    const SizedBox(height: 8),

                    // Agent Cost Row (Clickable)
                    InkWell(
                      key: const ValueKey('cost-breakdown-agent-row'),
                      onTap: () => setDialogState(() => level = 1),
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Row(
                          children: [
                            Icon(FrameIcons.agent.regular, size: FrameSize.icon, color: tokens.accent),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    strings.transcriptPiSession,
                                    style: TextStyle(
                                      color: tokens.textPrimary,
                                      fontSize: FrameText.of(context).label.fontSize,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    sessionState.currentModel ?? strings.transcriptSessionModel,
                                    style: TextStyle(
                                      color: tokens.textMuted,
                                      fontSize: FrameText.of(context).caption.fontSize,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              sessionCostLabel,
                              style: TextStyle(
                                color: tokens.syntaxString,
                                fontFamily: tokens.monoFontFamily,
                                fontSize: FrameText.of(context).label.fontSize,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(FrameIcons.chevronRight.regular, size: FrameSize.icon, color: tokens.textMuted),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),

                    // Subagents Cost Row (Clickable)
                    InkWell(
                      key: const ValueKey('cost-breakdown-subagents-row'),
                      onTap: () => setDialogState(() => level = 2),
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Row(
                          children: [
                            Icon(FrameIcons.hub.regular, size: FrameSize.icon, color: tokens.syntaxFunction),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    strings.transcriptSubagents,
                                    style: TextStyle(
                                      color: tokens.textPrimary,
                                      fontSize: FrameText.of(context).label.fontSize,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    strings.transcriptIdentifiedSubagents(agentCount),
                                    style: TextStyle(
                                      color: tokens.textMuted,
                                      fontSize: FrameText.of(context).caption.fontSize,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              subagentsCostLabel,
                              style: TextStyle(
                                color: tokens.syntaxString,
                                fontFamily: tokens.monoFontFamily,
                                fontSize: FrameText.of(context).label.fontSize,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(FrameIcons.chevronRight.regular, size: FrameSize.icon, color: tokens.textMuted),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              }

              // Shared frame dialog: the title, close control and back control
              // come from the frame, the level content is the body.
              return FrameDialog<void>(
                title: title,
                maxWidth: 350,
                headerActions: [
                  FrameIconAction(
                    key: const ValueKey('cost-breakdown-close-btn'),
                    icon: FrameIcons.close,
                    tooltip: _currentStrings.close,
                    onPressed: () => Navigator.of(dialogCtx).pop(),
                  ),
                ],
                body: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (level != 0)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FrameIconAction(
                          key: const ValueKey('cost-breakdown-back-btn'),
                          icon: FrameIcons.back,
                          tooltip: _currentStrings.transcriptCancelTooltip,
                          onPressed: () => setDialogState(() => level = 0),
                        ),
                      ),
                    content,
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    _currentStrings = ref.watch(appStringsProvider);
    final sessionState = ref.watch(sessionStateFamily(widget.sessionId));
    final stats = sessionState.sessionStats;
    final contextUsage =
        stats?['contextUsage'] as Map<String, dynamic>? ?? sessionState.usage?['contextUsage'] as Map<String, dynamic>?;
    final effectiveContextWindow = sessionState.contextWindowOverride ?? contextUsage?['contextWindow'];
    // Null context tokens after a compaction mean "unknown"; the last reply's total is pre-compaction.
    final effectiveTokens = contextUsage != null ? contextUsage['tokens'] : sessionState.usage?['totalTokens'];
    final effectivePercent =
        (sessionState.contextWindowOverride != null &&
            effectiveTokens is num &&
            sessionState.contextWindowOverride! > 0)
        ? (effectiveTokens.toDouble() / sessionState.contextWindowOverride! * 100.0)
        : (contextUsage?['percent'] as num?);
    // "12k / 128k (1.2%)" when usage is known, "— / 128k" when it is not.
    final contextWindowLabel = _formatTokens(effectiveContextWindow);
    final contextLabel = effectivePercent == null || effectiveTokens is! num
        ? '— / $contextWindowLabel'
        : '${_formatTokens(effectiveTokens)} / $contextWindowLabel '
              '(${effectivePercent.toStringAsFixed(1)}%)';
    final contextTone = contextUsage == null || effectivePercent == null
        ? ContextUsageTone.muted
        : contextUsageTone(
            effectivePercent.toDouble(),
            compactionReservePercent: sessionState.compactionReservePercent,
          );
    final contextIconColor = switch (contextTone) {
      ContextUsageTone.muted => tokens.textMuted,
      ContextUsageTone.warning => tokens.warning,
      ContextUsageTone.danger => tokens.danger,
    };
    final subagents = ref.watch(subagentsFamily(widget.sessionId));
    final todos = ref.watch(todosFamily(widget.sessionId));

    final sessionStatsCost = (stats?['cost'] as num?)?.toDouble();
    final usageCost = sessionState.usage?['cost'];
    final turnCost =
        (usageCost is Map ? (usageCost['total'] as num? ?? usageCost['amount'] as num?) : (usageCost as num?))
            ?.toDouble();
    final mainAgentCost = sessionStatsCost != null
        ? (turnCost != null && turnCost > sessionStatsCost ? turnCost : sessionStatsCost)
        : turnCost;
    final subagentsCost = subagents.fold<double>(0.0, (acc, s) => acc + (s.isUnlinked ? 0.0 : s.cost ?? 0.0));
    final cost = mainAgentCost;

    final extensionStatuses = sessionState.extensionStatuses.entries.toList()..sort((a, b) => a.key.compareTo(b.key));

    // Auto check pending extension UI requests
    _checkPendingUiRequests(sessionState.pendingUiRequests);

    final hasActiveTools = sessionState.activeToolCalls.isNotEmpty;
    final liveThinking = sessionState.currentStreamingThinking;
    final liveText = sessionState.currentStreamingText;
    final isCompact = MediaQuery.sizeOf(context).width < 600;

    // Filtered and grouped once per change: a streamed fragment regroups only
    // the running turn, never the earlier entries (#231).
    final grouper = ref.watch(transcriptGrouperProvider(widget.sessionId));
    final cleanEntries = grouper.visibleEntries(sessionState.entries);
    final lastEntry = cleanEntries.lastOrNull;
    if (lastEntry?.id != _lastEntryId && lastEntry?.role == 'user') {
      _userScrolledUp = false;
    }
    _lastEntryId = lastEntry?.id;

    // Transition live thinking expansion to newly committed entry if stream finished
    if (!sessionState.isStreaming && _expandedThinkingBlocks.contains('live_${widget.sessionId}')) {
      final lastAssistant = cleanEntries.reversed
          .where((e) => e.role == 'assistant' && e.thinking != null && e.thinking!.trim().isNotEmpty)
          .firstOrNull;
      if (lastAssistant != null) {
        _expandedThinkingBlocks.remove('live_${widget.sessionId}');
        _expandedThinkingBlocks.add(lastAssistant.id);
      }
    }

    final hasLoadBanner = sessionState.hasMoreHistory;
    final showPinRail = MediaQuery.sizeOf(context).width >= kPinRailMinLayoutWidth && (_canScroll || hasLoadBanner);
    // Committed tool calls are scanned only while a tool runs.
    final liveTools = sessionState.activeToolCalls.isEmpty
        ? const <ToolExecutionState>[]
        : () {
            final visibleToolIds = {
              for (final entry in cleanEntries)
                for (final tool in entry.toolCalls)
                  if (tool.toolCallId.isNotEmpty) tool.toolCallId,
            };
            return sessionState.activeToolCalls.values
                .where((tool) => !visibleToolIds.contains(tool.toolCallId))
                .toList();
          }();
    final showLiveStream =
        sessionState.isStreaming || liveText.isNotEmpty || liveThinking.isNotEmpty || liveTools.isNotEmpty;

    final stepGroupingSettings = ref.watch(stepGroupingSettingsProvider);
    final isGroupedMode = stepGroupingSettings.mode != StepGroupingMode.off;
    final liveState = TranscriptLiveState.fromSession(sessionState);
    var blocks = grouper.group(
      entries: sessionState.entries,
      mode: stepGroupingSettings.mode,
      live: liveState,
      showIntermediateAnswers: stepGroupingSettings.showIntermediateAnswers,
    );
    _surfacePlacement = placeSurfaceAnswers(blocks, liveState, edits: sessionState.surfaceEdits);
    _surfaceKeys.removeWhere((identity, _) => !_surfacePlacement.rows.containsKey(identity.$2));
    final hasLiveSurface = _surfacePlacement.answers.containsKey(chatSearchLiveKey);
    if (isGroupedMode && hasLiveSurface && blocks.lastOrNull is! LiveTailBlock) {
      blocks = [...blocks, LiveTailBlock(turnId: '', text: liveText, live: liveState)];
    }
    // Auto-scroll fluidly with stream if user is near bottom
    if (!_userScrolledUp && showLiveStream) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _followStream();
      });
    }

    final itemKeys = <String>[];
    if (hasLoadBanner) itemKeys.add('banner');
    if (!isGroupedMode) {
      for (final e in cleanEntries) {
        itemKeys.add(e.id);
      }
      if (showLiveStream || hasLiveSurface) itemKeys.add(chatSearchLiveKey);
    } else {
      for (final block in blocks) {
        switch (block) {
          case EntryBlock():
            itemKeys.add(block.entry.id);
          case StepsGroupBlock():
            // An older page can supply the prompt for a reply already on screen.
            // The first step stays the same even when the group gets its turn ID.
            itemKeys.add(SurfacePlacement.stepRow(block));
          case IntermediateTextBlock():
            itemKeys.add(block.entry.id);
          case FinalTextBlock():
            itemKeys.add(block.entry.id);
          case LiveTailBlock():
            itemKeys.add(chatSearchLiveKey);
        }
      }
    }
    _itemKeys = itemKeys;
    _blocks = blocks;
    ref.listen<ChatSearchState>(chatSearchProvider, _onChatSearchChanged);
    ref.listen(surfaceAnswerProvider, (_, answer) {
      if (answer == null || answer.sessionId != widget.sessionId) return;
      ref.read(surfaceAnswerProvider.notifier).state = null;
      unawaited(_jumpToEntry(answer.entryId ?? answer.toolCallId, toolCallId: answer.toolCallId));
    });
    // A view mounted while the bar is already open on its session takes the bar's Escape layer too.
    if (ref.read(chatSearchProvider).isOpenFor(widget.sessionId)) _registerChatSearchEscape();
    _refreshChatSearchAfterStream(sessionState);
    final railHasMarks = ref.watch(pinRailFamily(widget.sessionId).select((rail) => rail.marks.isNotEmpty));
    final showRail = showPinRail && railHasMarks;
    _trackVisibility = showRail;
    // Rows change with every build: measure them once this frame is laid out.
    _scheduleVisibility();

    // Watch once in the transcript, never from a lazy sliver callback. The
    // entry list also determines elapsed times when older pages arrive.
    final templates = ref.watch(sessionPromptTemplatesProvider(widget.sessionId));
    final narrow = MediaQuery.sizeOf(context).width < 500;
    Record? rowInputs(int index) {
      final i = index - (hasLoadBanner ? 1 : 0);
      if (i < 0) return null;
      final block = isGroupedMode ? blocks[i] : null;
      if (block is LiveTailBlock || (!isGroupedMode && i >= cleanEntries.length)) return null;
      final key = itemKeys[index];
      return (
        block ?? cleanEntries[i],
        cleanEntries,
        sessionState.cwd,
        sessionState.activeToolCalls,
        _surfacePlacement.marks(key),
        templates,
        tokens,
        _currentStrings,
        isCompact,
        narrow,
        _expandedThinkingBlocks.contains(key),
        _highlightedEntryId == key,
      );
    }

    // Initial scroll to bottom when opening session or receiving first entries
    if (!_initialScrollDone && sessionState.entries.isNotEmpty) {
      _initialScrollDone = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToBottomFull();
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildBentoHeader(
          sessionState,
          tokens,
          isCompact,
          contextLabel,
          contextUsage,
          stats,
          cost,
          extensionStatuses,
          subagents,
          todos,
          mainAgentCost: mainAgentCost,
          subagentsCost: subagentsCost,
          contextIconColor: contextIconColor,
        ),
        Expanded(
          child: Stack(
            children: [
              _historyScrollViewport(
                child: TranscriptScrollbar(
                  key: ValueKey(widget.sessionId),
                  controller: _scrollController,
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (notification) {
                      if (notification.depth == 0) _updateCanScroll(notification.metrics);
                      return false;
                    },
                    child: _historyList(
                      itemKeys: itemKeys,
                      isCompact: isCompact,
                      hasLoadBanner: hasLoadBanner,
                      rowInputs: rowInputs,
                      builder: (context, index) {
                        if (hasLoadBanner && index == 0) {
                          final remaining = sessionState.historyPage?.olderMessageCount;
                          final label = remaining == null
                              ? _currentStrings.transcriptLoadOlder
                              : _currentStrings.transcriptLoadOlderLeft(remaining);

                          return _MeasureSize(
                            onSizeChange: (s) => _entryHeights['banner'] = s.height,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Center(
                                child: PressFeedback(
                                  enabled: true,
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      side: BorderSide(color: tokens.border),
                                      foregroundColor: tokens.textSecondary,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                                      ),
                                    ),
                                    icon: Icon(FrameIcons.history.regular, size: FrameSize.icon),
                                    label: Text(
                                      label,
                                      style: TextStyle(fontSize: FrameText.of(context).caption.fontSize),
                                    ),
                                    onPressed: _loadingHistory ? null : _scheduleHistoryLoad,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }

                        if (!isGroupedMode) {
                          final entryIndex = index - (hasLoadBanner ? 1 : 0);
                          if (entryIndex < cleanEntries.length) {
                            final entry = cleanEntries[entryIndex];
                            int? elapsedSeconds;
                            if (entry.role != 'user') {
                              elapsedSeconds = entryElapsedSeconds(cleanEntries, entryIndex);
                              if (elapsedSeconds == null && entry.toolCalls.isNotEmpty) {
                                int totalToolMs = 0;
                                for (final t in entry.toolCalls) {
                                  if (t.durationMs != null) {
                                    totalToolMs += t.durationMs!;
                                  }
                                }
                                if (totalToolMs >= 5000) {
                                  elapsedSeconds = (totalToolMs / 1000).round();
                                }
                              }
                            }
                            return _MeasureSize(
                              onSizeChange: (s) => _entryHeights[entry.id] = s.height,
                              child: Padding(
                                key: ValueKey('entry_row_${entry.id}'),
                                padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 820),
                                    child: RepaintBoundary(
                                      key: ValueKey(entry.id),
                                      child: _buildEntryItem(
                                        entry.copyWith(
                                          toolCalls: entry.toolCalls.map((tool) {
                                            final live = tool.toolCallId.isEmpty
                                                ? null
                                                : sessionState.activeToolCalls[tool.toolCallId];
                                            if (live == null) return tool;
                                            return ToolExecutionState(
                                              toolCallId: tool.toolCallId,
                                              toolName: live.toolName.isEmpty ? tool.toolName : live.toolName,
                                              args: live.args.isEmpty ? tool.args : live.args,
                                              output: live.output.isEmpty ? tool.output : live.output,
                                              isRunning: live.isRunning,
                                              isError: live.isError || tool.isError,
                                              durationMs: live.durationMs ?? tool.durationMs,
                                              startedAt: live.startedAt ?? tool.startedAt,
                                            );
                                          }).toList(),
                                        ),
                                        tokens,
                                        elapsedSeconds: elapsedSeconds,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }

                          return _MeasureSize(
                            onSizeChange: (s) => _entryHeights[chatSearchLiveKey] = s.height,
                            child: Padding(
                              key: const ValueKey('entry_row_livestream'),
                              padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 820),
                                  child: RepaintBoundary(
                                    child: _buildLiveStream(
                                      sessionState,
                                      tokens,
                                      liveThinking,
                                      liveText,
                                      hasActiveTools,
                                      liveTools,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }

                        // Grouped mode
                        final blockIndex = index - (hasLoadBanner ? 1 : 0);
                        if (blockIndex < blocks.length) {
                          final block = blocks[blockIndex];
                          switch (block) {
                            case EntryBlock():
                              final elapsedSeconds = entryElapsedSeconds(
                                cleanEntries,
                                cleanEntries.indexWhere((e) => e.id == block.entry.id),
                              );
                              return _MeasureSize(
                                onSizeChange: (s) => _entryHeights[block.entry.id] = s.height,
                                child: Padding(
                                  key: ValueKey('entry_row_${block.entry.id}'),
                                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 820),
                                      child: RepaintBoundary(
                                        key: ValueKey(block.entry.id),
                                        child: _buildEntryItem(
                                          block.entry.copyWith(
                                            toolCalls: block.entry.toolCalls.map((tool) {
                                              final live = tool.toolCallId.isEmpty
                                                  ? null
                                                  : sessionState.activeToolCalls[tool.toolCallId];
                                              if (live == null) return tool;
                                              return ToolExecutionState(
                                                toolCallId: tool.toolCallId,
                                                toolName: live.toolName.isEmpty ? tool.toolName : live.toolName,
                                                args: live.args.isEmpty ? tool.args : live.args,
                                                output: live.output.isEmpty ? tool.output : live.output,
                                                isRunning: live.isRunning,
                                                isError: live.isError || tool.isError,
                                                durationMs: live.durationMs ?? tool.durationMs,
                                                startedAt: live.startedAt ?? tool.startedAt,
                                              );
                                            }).toList(),
                                          ),
                                          tokens,
                                          elapsedSeconds: elapsedSeconds,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );

                            case StepsGroupBlock():
                              return _MeasureSize(
                                onSizeChange: (s) => _entryHeights[itemKeys[index]] = s.height,
                                child: Padding(
                                  key: ValueKey('entry_row_${itemKeys[index]}'),
                                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 820),
                                      child: RepaintBoundary(
                                        key: ValueKey(itemKeys[index]),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          children: [
                                            StepsGroup(
                                              block: block,
                                              sessionId: widget.sessionId,
                                              tokens: tokens,
                                              onExpansionChanged: _pauseStreamFollowing,
                                            ),
                                            ..._placedAnswer(itemKeys[index], '', sessionState.cwd),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );

                            case IntermediateTextBlock():
                              final elapsedSeconds = entryElapsedSeconds(
                                cleanEntries,
                                cleanEntries.indexWhere((e) => e.id == block.entry.id),
                              );
                              return _MeasureSize(
                                onSizeChange: (s) => _entryHeights[block.entry.id] = s.height,
                                child: Padding(
                                  key: ValueKey('entry_row_${block.entry.id}'),
                                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 820),
                                      child: RepaintBoundary(
                                        key: ValueKey(block.entry.id),
                                        child: _buildEntryItem(
                                          block.entry,
                                          tokens,
                                          elapsedSeconds: elapsedSeconds,
                                          isCard: false,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );

                            case FinalTextBlock():
                              final elapsedSeconds = entryElapsedSeconds(
                                cleanEntries,
                                cleanEntries.indexWhere((e) => e.id == block.entry.id),
                              );
                              return _MeasureSize(
                                onSizeChange: (s) => _entryHeights[block.entry.id] = s.height,
                                child: Padding(
                                  key: ValueKey('entry_row_${block.entry.id}'),
                                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 820),
                                      child: RepaintBoundary(
                                        key: ValueKey(block.entry.id),
                                        child: _buildEntryItem(
                                          block.entry,
                                          tokens,
                                          elapsedSeconds: elapsedSeconds,
                                          isCard: true,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );

                            case LiveTailBlock():
                              return _MeasureSize(
                                onSizeChange: (s) => _entryHeights[chatSearchLiveKey] = s.height,
                                child: Padding(
                                  key: const ValueKey('entry_row_livestream'),
                                  padding: EdgeInsets.symmetric(horizontal: isCompact ? 12 : 24),
                                  child: Center(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(maxWidth: 820),
                                      child: RepaintBoundary(
                                        child: _buildLiveStream(
                                          sessionState,
                                          tokens,
                                          '',
                                          block.text,
                                          false,
                                          const [],
                                          isCard: false,
                                          // The running step group above already
                                          // shows a shimmering "Working…" header.
                                          showLoadingIndicator: !blocks.any(
                                            (b) => b is StepsGroupBlock && b.isRunning && b.turnId == block.turnId,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                          }
                        }

                        return const SizedBox.shrink();
                      },
                    ),
                  ),
                ),
              ),
              if (showRail)
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: 0,
                  // The rail lies over the viewport's padding: wheel input over it still scrolls the transcript.
                  child: Listener(
                    onPointerSignal: (event) {
                      if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
                      _handleWheelAtEdge(event);
                      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
                        if (mounted && _scrollController.hasClients) {
                          _scrollController.position.pointerScroll(event.scrollDelta.dy);
                        }
                      });
                    },
                    child: _pinRail ??= PinRailOverlay(
                      key: ValueKey('pin-rail-${widget.sessionId}'),
                      sessionId: widget.sessionId,
                      visibleEntries: _visibleEntries,
                      onJump: (id) => unawaited(_jumpToEntry(id)),
                    ),
                  ),
                ),
              // The chat search bar, at the top right of the chat pane while it is open (#343).
              Positioned(
                top: FrameSpace.x2,
                right: FrameSpace.x3,
                child: ChatSearchLayer(sessionId: widget.sessionId, onStep: _stepChatSearch),
              ),
              // Floating Scroll-to-bottom Button
              ValueListenableBuilder<bool>(
                valueListenable: _userScrolledUpNotifier,
                builder: (context, userScrolledUp, _) {
                  if (!userScrolledUp) return const SizedBox.shrink();
                  return Positioned(
                    right: 24,
                    bottom: 24,
                    child: FloatingActionButton.small(
                      backgroundColor: tokens.surfaceElevated,
                      foregroundColor: tokens.accent,
                      onPressed: () {
                        _userScrolledUp = false;
                        _scrollToBottom(animate: true);
                      },
                      child: Icon(FrameIcons.arrowDown.regular, size: FrameSize.iconLg),
                    ),
                  );
                },
              ),
              if (cleanEntries.isEmpty && !sessionState.isStreaming && !hasLoadBanner)
                Positioned.fill(
                  child: switch (sessionState.historyLoad) {
                    // Never the empty chat before the snapshot: the session title and placeholder messages (#233).
                    HistoryLoad.pending => SessionOpening(sessionId: widget.sessionId),
                    HistoryLoad.failed => Center(
                      child: TextButton(
                        onPressed: ref.read(sessionStateFamily(widget.sessionId).notifier).retryHistory,
                        child: Text(ref.watch(appStringsProvider).retryConversation),
                      ),
                    ),
                    HistoryLoad.ready => EmptyChatView(sessionId: widget.sessionId, cwd: sessionState.cwd),
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showPluginsPopup(
    BuildContext buttonContext,
    FrameTokens tokens,
    List<MapEntry<String, dynamic>> extensionStatuses,
  ) async {
    final buttonBox = buttonContext.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(buttonContext).context.findRenderObject() as RenderBox?;
    if (buttonBox == null || overlay == null) return;

    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        buttonBox.localToGlobal(Offset.zero, ancestor: overlay),
        buttonBox.localToGlobal(buttonBox.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );

    await showMenu<void>(
      context: buttonContext,
      position: position,
      color: tokens.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        side: BorderSide(color: tokens.border),
      ),
      items: [
        PopupMenuItem<void>(
          enabled: false,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(FrameIcons.extension.regular, size: 14, color: tokens.syntaxKeyword),
                  const SizedBox(width: 6),
                  Text(
                    'Plugins (${extensionStatuses.length})',
                    style: FrameText.of(context).label.copyWith(color: tokens.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final status in extensionStatuses)
                    _metricChip(
                      tokens,
                      status.key,
                      _cleanStatusValue(status.value as String),
                      leadingIcon: FrameIcons.extension.regular,
                      iconColor: tokens.syntaxKeyword,
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBentoHeader(
    SessionState sessionState,
    FrameTokens tokens,
    bool isCompact,
    String contextLabel,
    Map<String, dynamic>? contextUsage,
    Map<String, dynamic>? stats,
    num? cost,
    List<MapEntry<String, dynamic>> extensionStatuses,
    List<SubagentItem> subagents,
    List<TodoItem> todos, {
    double? mainAgentCost,
    double subagentsCost = 0.0,
    required Color contextIconColor,
  }) {
    final effectiveSessionName = ref.watch(sessionDisplayNameProvider(widget.sessionId));
    if (_cachedBentoHeader != null &&
        _cachedHeaderSessionName == effectiveSessionName &&
        _cachedHeaderCwd == sessionState.cwd &&
        _cachedHeaderAgentStatus == sessionState.agentStatus &&
        _cachedHeaderModel == sessionState.currentModel &&
        _cachedHeaderThinkingLevel == sessionState.currentThinkingLevel &&
        _cachedHeaderContextLabel == contextLabel &&
        _cachedHeaderContextIconColor == contextIconColor &&
        _cachedHeaderCost == cost &&
        _cachedHeaderIsRenaming == _isRenaming &&
        _cachedHeaderIsCompact == isCompact &&
        identical(_cachedHeaderTokens, tokens) &&
        identical(_cachedHeaderStrings, _currentStrings) &&
        _extensionStatusesEqual(extensionStatuses, _cachedHeaderExtStatuses)) {
      return _cachedBentoHeader!;
    }

    _cachedHeaderSessionName = effectiveSessionName;
    _cachedHeaderCwd = sessionState.cwd;
    _cachedHeaderAgentStatus = sessionState.agentStatus;
    _cachedHeaderModel = sessionState.currentModel;
    _cachedHeaderThinkingLevel = sessionState.currentThinkingLevel;
    _cachedHeaderContextLabel = contextLabel;
    _cachedHeaderContextIconColor = contextIconColor;
    _cachedHeaderCost = cost;
    _cachedHeaderIsRenaming = _isRenaming;
    _cachedHeaderIsCompact = isCompact;
    _cachedHeaderTokens = tokens;
    _cachedHeaderStrings = _currentStrings;
    _cachedHeaderExtStatuses = extensionStatuses;

    // Flat pane header (plan 4.5), built on the shared FramePaneHeader: the
    // session name (double-tap to rename) and cwd on the left, the agent
    // status and metric chips on the right. No inner card, no elevation.
    _cachedBentoHeader = LayoutBuilder(
      builder: (context, box) {
        final Widget titleWidget;
        if (_isRenaming) {
          titleWidget = Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              children: [
                Expanded(
                  child: Focus(
                    onKeyEvent: (node, event) {
                      if (event is KeyDownEvent) {
                        if (event.logicalKey == LogicalKeyboardKey.escape) {
                          _cancelRename();
                          return KeyEventResult.handled;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.enter ||
                            event.logicalKey == LogicalKeyboardKey.numpadEnter) {
                          unawaited(_submitRename());
                          return KeyEventResult.handled;
                        }
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      key: const ValueKey('session-name-rename-field'),
                      controller: _renameController,
                      focusNode: _renameFocusNode,
                      autofocus: true,
                      maxLines: 1,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submitRename(),
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontFamily: tokens.headingFontFamily,
                        fontSize: isCompact ? 17 : 21,
                        fontWeight: FontWeight.w700,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        filled: true,
                        fillColor: tokens.surfaceElevated,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                          borderSide: BorderSide(color: tokens.syntaxKeyword, width: 1.2),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                          borderSide: BorderSide(color: tokens.syntaxKeyword, width: 1.2),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                          borderSide: BorderSide(color: tokens.syntaxKeyword, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                FrameIconAction(
                  key: const ValueKey('session-name-rename-submit'),
                  icon: FrameIcons.check,
                  color: tokens.syntaxFunction,
                  tooltip: _currentStrings.transcriptSaveTooltip,
                  onPressed: _submitRename,
                ),
                FrameIconAction(
                  key: const ValueKey('session-name-rename-cancel'),
                  icon: FrameIcons.close,
                  tooltip: _currentStrings.transcriptCancelTooltip,
                  onPressed: _cancelRename,
                ),
              ],
            ),
          );
        } else {
          titleWidget = Focus(
            // Keyboard path to the double-tap rename: F2, or Enter,
            // on the focused title. Observes keys only, so the
            // title InkWell stays the one Tab stop.
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent) {
                return KeyEventResult.ignored;
              }
              final key = event.logicalKey;
              if (key == LogicalKeyboardKey.f2 ||
                  key == LogicalKeyboardKey.enter ||
                  key == LogicalKeyboardKey.numpadEnter) {
                _startRenaming(sessionState.sessionName ?? widget.sessionId);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: InkWell(
              key: const ValueKey('session-name-title'),
              onDoubleTap: () => _startRenaming(sessionState.sessionName ?? widget.sessionId),
              child: Tooltip(
                message: _currentStrings.transcriptDoubleClickToRename,
                waitDuration: FrameMotion.tooltipWait,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          effectiveSessionName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontFamily: tokens.headingFontFamily,
                            fontSize: isCompact ? 18 : 22,
                            height: 1.1,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        FrameIcons.edit.regular,
                        size: isCompact ? 13 : 15,
                        color: tokens.textMuted.withValues(alpha: 0.45),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        final subtitleWidget = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(FrameIcons.folder.regular, size: 13, color: tokens.textMuted),
            const SizedBox(width: 4),
            Flexible(
              child: FrameMiddleEllipsis(
                text: sessionState.cwd.isNotEmpty ? sessionState.cwd : _currentStrings.transcriptNoFolderOpened,
                style: FrameText.of(context).mono.copyWith(color: tokens.textMuted),
              ),
            ),
          ],
        );

        // Half-width windows: the chips and status move under the title, so
        // the session name and every chip stay readable.
        final chipsOnOwnLine = box.maxWidth < _kSessionHeaderInlineMinWidth;
        return FramePaneHeader(
          title: effectiveSessionName,
          titleWidget: titleWidget,
          subtitleWidget: subtitleWidget,
          actionsOnOwnLine: chipsOnOwnLine,
          actions: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: chipsOnOwnLine ? box.maxWidth : box.maxWidth * 0.65),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (extensionStatuses.isNotEmpty) ...[
                            _metricChip(
                              tokens,
                              'Plugins',
                              '${extensionStatuses.length}',
                              key: const ValueKey('session-header-plugin-chip'),
                              leadingIcon: FrameIcons.extension.regular,
                              trailingIcon: FrameIcons.chevronDown.regular,
                              iconColor: tokens.syntaxKeyword,
                              onTap: (ctx) => _showPluginsPopup(ctx, tokens, extensionStatuses),
                            ),
                            const SizedBox(width: FrameSpace.x2 - 2),
                          ],
                          // Opens the context drawer, where usage and compaction live.
                          _metricChip(
                            tokens,
                            _currentStrings.transcriptContext,
                            contextLabel,
                            key: const ValueKey('session-header-context-chip'),
                            leadingIcon: FrameIcons.usage.regular,
                            iconColor: contextIconColor,
                            onTap: (ctx) => Scaffold.maybeOf(ctx)?.openEndDrawer(),
                          ),
                          const SizedBox(width: FrameSpace.x2 - 2),
                          _metricChip(
                            tokens,
                            _currentStrings.transcriptCost,
                            cost == null ? '—' : '\$${cost.toStringAsFixed(4)}',
                            key: const ValueKey('session-header-cost-chip'),
                            leadingIcon: FrameIcons.cost.regular,
                            iconColor: tokens.syntaxString,
                            valueColor: tokens.syntaxString,
                            trailingIcon: FrameIcons.chevronDown.regular,
                            onTap: (ctx) => _showCostBreakdownDialog(ctx, mainAgentCost, sessionState),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: FrameSpace.x1),
                  AgentStatusBadge(
                    key: const ValueKey('session-header-status'),
                    status: sessionState.agentStatus,
                    onDisplay: false,
                  ),
                  // The touch and home-screen way to chat search, which needs no Ctrl/Cmd+F (#347).
                  FrameIconAction(
                    key: const ValueKey('chat-search-button'),
                    icon: FrameIcons.search,
                    color: tokens.accent,
                    tooltip: _currentStrings.chatSearchFieldLabel,
                    onPressed: () => ref.read(chatSearchProvider.notifier).open(widget.sessionId),
                  ),
                  // The single-pane layout's way to the pins, which the rail shows from 900 px up (#250).
                  PinnedMessagesButton(sessionId: widget.sessionId, onJump: (id) => unawaited(_jumpToEntry(id))),
                ],
              ),
            ),
          ],
        );
      },
    );
    return _cachedBentoHeader!;
  }

  Widget _buildLiveStream(
    SessionState sessionState,
    FrameTokens tokens,
    String liveThinking,
    String liveText,
    bool hasActiveTools,
    List<ToolExecutionState> liveTools, {
    bool isCard = false,
    bool showLoadingIndicator = true,
  }) {
    final hasLiveThinking = liveThinking.trim().isNotEmpty;
    final timeline = liveTools.where((tool) => !GeneratedSurface.hidesToolRow(tool)).toList();
    final answer = _placedAnswer(chatSearchLiveKey, liveText, sessionState.cwd, streaming: true);
    final hasLiveText = answer.isNotEmpty;
    final hasLoadingIndicator =
        showLoadingIndicator && sessionState.agentStatus == AgentStatus.working && !hasLiveThinking && !hasActiveTools;

    // Same frame and body order as a settled turn (plan 4.1): the meta line is
    // laid out from the first token and holds the live timer.
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: AssistantTurnFrame(
        key: ValueKey('assistant_turn_live_${widget.sessionId}'),
        label: _currentStrings.transcriptAssistant,
        isCard: isCard,
        elapsedChip: _LiveTurnTimerWidget(
          startTime: sessionState.runStartedAt == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(sessionState.runStartedAt!),
          tokens: tokens,
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasLiveThinking) ...[
              ThinkingBlock(
                key: ValueKey('thinking_live_${widget.sessionId}'),
                thinkingText: liveThinking,
                isStreaming: sessionState.isStreaming,
                isExpanded: _expandedThinkingBlocks.contains('live_${widget.sessionId}'),
                onExpansionChanged: (expanded) {
                  setState(() {
                    if (expanded) {
                      _expandedThinkingBlocks.add('live_${widget.sessionId}');
                    } else {
                      _expandedThinkingBlocks.remove('live_${widget.sessionId}');
                    }
                  });
                },
              ),
              if (liveTools.isNotEmpty || hasLiveText || hasLoadingIndicator) const SizedBox(height: 6),
            ],
            if (timeline.isNotEmpty) ...[
              ToolTimeline(toolCalls: timeline, onCardExpansionChanged: _pauseStreamFollowing),
              if (hasLiveText || hasLoadingIndicator) const SizedBox(height: 6),
            ],
            ...answer,
            if (!hasLiveText && hasLoadingIndicator)
              Row(
                children: [
                  SizedBox(
                    width: FrameSize.icon - 2,
                    height: FrameSize.icon - 2,
                    child: FrameActivityIndicator(size: FrameSize.icon - 2, color: tokens.agentWorking, strokeWidth: 2),
                  ),
                  const SizedBox(width: FrameSpace.x2),
                  Text(
                    _currentStrings.transcriptProcessing,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: FrameText.of(context).label.fontSize,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _placedAnswer(
    String row,
    String source,
    String cwd, {
    FrameTokens? tokens,
    bool isCard = false,
    bool streaming = false,
  }) {
    final parts = _surfacePlacement.answers[row] ?? buildSurfaceAnswer(row, source, const [], streaming: streaming);
    return [
      for (final part in parts)
        switch (part) {
          SurfaceProse(:final id, :final text) => RichContent(
            key: ValueKey(id),
            text: text,
            cwd: cwd,
            textColor: isCard ? null : tokens?.textSecondary,
            selectable: !isCard,
            search: ChatSearchScope(sessionId: widget.sessionId, entryId: id),
            onSelectionChanged: streaming
                ? null
                : (content) =>
                      ref.read(transcriptSelectedTextProvider.notifier).state = singleLineSelection(content?.plainText),
          ),
          PlacedSurface(:final id, :final surface, :final pending, :final superseded, :final edited) => Column(
            key: ValueKey(id),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (surface != null)
                NativeSurface(
                  key: _surfaceKeys.putIfAbsent((widget.sessionId, id), GlobalKey.new),
                  surface: surface,
                  superseded: superseded,
                  edited: edited,
                  scope: ChatSearchScope(sessionId: widget.sessionId, entryId: id),
                ),
              if (pending)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: FrameSpace.x2),
                  child: Text(
                    _currentStrings.transcriptSurfacePreparing,
                    style: FrameText.of(context).label.copyWith(color: context.tokens.textMuted),
                  ),
                ),
            ],
          ),
        },
    ];
  }

  Future<void> _handleFork(String entryId) async {
    final client = ref.read(pcpClientProvider);
    if (client == null) return;
    if (!await resolveDirtyRepository(context, ref, ref.read(activeSessionIdProvider))) {
      return;
    }
    try {
      final res = await client.forkSession(widget.sessionId, entryId: entryId);
      if (!mounted || !context.mounted) return;
      final data = res['data'] as Map<String, dynamic>? ?? res;
      if (data['cancelled'] == true) {
        if (!mounted) return;
        FrameSnackBar.show(context, message: _currentStrings.transcriptForkCancelledByExtension);
        return;
      }
      final newSid = data['sessionId'] as String? ?? data['id'] as String?;
      if (newSid != null) {
        if (!await switchSessionSafely(context, ref, newSid)) return;
        ref.invalidate(sessionListProvider);
        if (!mounted) return;
        FrameSnackBar.show(context, message: _currentStrings.transcriptNewBranchStarted(newSid));
      }
    } catch (e) {
      if (!mounted) return;
      FrameSnackBar.show(context, message: _currentStrings.transcriptForkError('$e'), isError: true);
    }
  }

  void _restoreFailedPrompt(String entryId) {
    final entry = ref.read(sessionStateFamily(widget.sessionId).notifier).removeFailedPrompt(entryId);
    if (entry == null) return;
    final (text, attachments) = parseAttachmentsFromText(entry.text);
    final draft = ref.read(composerDraftProvider(widget.sessionId).notifier);
    final existingDraft = draft.state;
    draft.state = [if (text.isNotEmpty) text, if (existingDraft.isNotEmpty) existingDraft].join('\n');
    ref.read(composerAttachmentsProvider(widget.sessionId).notifier).addAll(attachments);
  }

  Widget _jumpHighlight(SessionEntry entry, FrameTokens tokens, Widget item) {
    // The highlight lies over the item, so showing and hiding it keeps the item's own state.
    return Stack(
      children: [
        item,
        if (_highlightedEntryId == entry.id)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: ValueKey('jump-highlight-${entry.id}'),
                decoration: BoxDecoration(
                  color: tokens.accent.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  border: Border.all(color: tokens.accent),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildEntryItem(SessionEntry entry, FrameTokens tokens, {int? elapsedSeconds, bool isCard = false}) {
    if (entry.isJunkOrInternal) return const SizedBox.shrink();
    final cwd = ref.read(sessionStateFamily(widget.sessionId)).cwd;
    final isUser = entry.role == 'user';

    if (isUser) {
      final (cleanText, attachments) = parseAttachmentsFromText(entry.text);
      final (text: written, :references) = readReferencedMessage(cleanText);
      final command = userCommandOf(written, ref.read(sessionPromptTemplatesProvider(widget.sessionId)));
      final sendError = entry.metadata?['sendError'] as String?;
      final screenWidth = MediaQuery.sizeOf(context).width;
      final bubble = HoverRevealBuilder(
        builder: (context, revealed) => Container(
          key: sendError == null ? null : ValueKey('failed-message-bubble-${entry.id}'),
          constraints: const BoxConstraints(maxWidth: 720),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tokens.userBubble,
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            border: Border.all(color: sendError == null ? tokens.border : tokens.danger),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FrameIcons.person.regular, size: 13, color: tokens.accent),
                      const SizedBox(width: 4),
                      Text(
                        _currentStrings.transcriptYou,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: FrameText.of(context).caption.fontSize,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      PinnedMarker(sessionId: widget.sessionId, entryId: entry.id),
                    ],
                  ),
                  Flexible(
                    child: AnimatedOpacity(
                      opacity: revealed ? 1 : 0,
                      duration: FrameMotion.fade(context, FrameMotion.micro),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(context.tokens.radiusSm),
                        onTap: () => _handleFork(entry.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(FrameIcons.split.regular, size: 12, color: tokens.textSecondary),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  _currentStrings.transcriptRestartFromHere,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: tokens.textSecondary,
                                    fontSize: FrameText.of(context).caption.fontSize,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (attachments.isNotEmpty) ...[
                const SizedBox(height: 10),
                AttachmentListBar(
                  key: ValueKey('user-attachments-${entry.id}'),
                  attachments: attachments,
                  isEditable: false,
                ),
              ],
              if (command != null) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Consumer(
                      builder: (context, ref, _) => ComposerCommandChip(
                        key: ValueKey('user-command-chip-${entry.id}'),
                        name: command.name,
                        sourceLabel: _currentStrings.composerCommandSourceLabel(command.source),
                        highlights: ref.watch(
                          chatSearchProvider.select(
                            (state) => chatSearchHighlightsFor(
                              state,
                              ChatSearchScope(sessionId: widget.sessionId, entryId: entry.id),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (command.args.isNotEmpty) ...[
                      const SizedBox(width: FrameSpace.x2),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: RichContent(
                            text: command.args,
                            cwd: cwd,
                            selectable: false,
                            search: ChatSearchScope(
                              sessionId: widget.sessionId,
                              entryId: entry.id,
                              offset: chatSearchCommandArgsOffset(command.name),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ] else if (written.isNotEmpty) ...[
                const SizedBox(height: 8),
                RichContent(
                  text: written,
                  cwd: cwd,
                  selectable: false,
                  search: ChatSearchScope(sessionId: widget.sessionId, entryId: entry.id),
                ),
              ],
              if (references.isNotEmpty) ...[
                const SizedBox(height: FrameSpace.x2),
                SentSurfaceReferences(sessionId: widget.sessionId, references: references),
              ],
              if (sendError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _currentStrings.transcriptSendFailed(sendError),
                  key: ValueKey('failed-message-error-${entry.id}'),
                  style: TextStyle(color: tokens.danger, fontSize: FrameText.of(context).label.fontSize),
                ),
              ],
            ],
          ),
        ),
      );

      final menuBubble = MessageMenuRegion(
        sessionId: widget.sessionId,
        entry: entry,
        text: cleanText,
        child: _jumpHighlight(entry, tokens, bubble),
      );
      if (sendError == null) {
        return Container(
          margin: EdgeInsets.only(left: screenWidth < 500 ? 12 : 48, bottom: 12),
          alignment: Alignment.centerRight,
          child: menuBubble,
        );
      }

      return Container(
        margin: EdgeInsets.only(left: screenWidth < 500 ? 12 : 48, right: screenWidth < 500 ? 12 : 48, bottom: 12),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Focus(
                  // Keyboard path to the double-tap restore: Enter on the
                  // focused bubble. Keys only; the InkWell keeps the Tab stop.
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: (node, event) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    final key = event.logicalKey;
                    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
                      _restoreFailedPrompt(entry.id);
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: InkWell(
                    key: ValueKey('failed-user-message-${entry.id}'),
                    onDoubleTap: () => _restoreFailedPrompt(entry.id),
                    child: menuBubble,
                  ),
                ),
              ),
            ),
            FrameIconAction(
              key: ValueKey('retry-user-message-${entry.id}'),
              icon: FrameIcons.refresh,
              color: tokens.danger,
              tooltip: _currentStrings.transcriptRetrySend,
              onPressed: () =>
                  unawaited(ref.read(sessionStateFamily(widget.sessionId).notifier).retryFailedPrompt(entry.id)),
            ),
          ],
        ),
      );
    }

    if (entry.role == 'bashExecution') {
      return _buildBashExecutionItem(entry, tokens);
    }

    if (entry.role == 'branchSummary') {
      return _buildBranchSummaryItem(entry, tokens);
    }

    if (entry.role == 'compactionSummary') {
      return _buildCompactionSummaryItem(entry, tokens);
    }

    if (entry.role == 'custom') {
      return _buildCustomItem(entry, tokens);
    }

    // Assistant entry. Streaming and settled turns share AssistantTurnFrame,
    // so the body keeps its position while the turn runs (plan 4.1).
    final isToolOnly =
        entry.text.trim().isEmpty &&
        (entry.toolCalls.isNotEmpty || (entry.thinking != null && entry.thinking!.trim().isNotEmpty));
    final hasText = entry.text.isNotEmpty;
    final timeline = entry.toolCalls.where((tool) => !GeneratedSurface.hidesToolRow(tool)).toList();
    final turnBody = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Thinking block if present
        if (entry.thinking != null && entry.thinking!.trim().isNotEmpty) ...[
          ThinkingBlock(
            key: ValueKey('thinking_${entry.id}'),
            thinkingText: entry.thinking!.trim(),
            isExpanded: _expandedThinkingBlocks.contains(entry.id),
            onExpansionChanged: (expanded) {
              setState(() {
                if (expanded) {
                  _expandedThinkingBlocks.add(entry.id);
                } else {
                  _expandedThinkingBlocks.remove(entry.id);
                }
              });
            },
          ),
          if (entry.toolCalls.isNotEmpty || hasText) const SizedBox(height: 6),
        ],

        // Tool calls timeline if present
        if (entry.toolCalls.isNotEmpty) ...[
          if (timeline.isNotEmpty) ToolTimeline(toolCalls: timeline, onCardExpansionChanged: _pauseStreamFollowing),
          if (hasText) const SizedBox(height: 6),
        ],

        // Message content
        if (hasText || _surfacePlacement.answers.containsKey(entry.id))
          Builder(
            builder: (context) {
              final (cleanText, attachments) = parseAttachmentsFromText(entry.text);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (attachments.isNotEmpty) ...[
                    AttachmentListBar(
                      key: ValueKey('asst-attachments-${entry.id}'),
                      attachments: attachments,
                      isEditable: false,
                    ),
                    if (cleanText.isNotEmpty) const SizedBox(height: 8),
                  ],
                  ..._placedAnswer(entry.id, cleanText, cwd, tokens: tokens, isCard: isCard),
                ],
              );
            },
          ),
      ],
    );

    final isAborted = entry.metadata?['stopReason'] == 'aborted';
    final elapsedChip = elapsedSeconds != null && elapsedSeconds >= 5
        ? AssistantMetaChip(
            chipKey: ValueKey('entry_timer_${entry.id}'),
            icon: FrameIcons.timer.regular,
            label: '${elapsedSeconds}s',
          )
        : null;

    return Container(
      margin: EdgeInsets.only(bottom: isToolOnly ? 6 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasText)
            _answerMenu(
              entry,
              isFinalAnswer: isCard,
              child: _jumpHighlight(
                entry,
                tokens,
                AssistantTurnFrame(
                  key: ValueKey('assistant_turn_${entry.id}'),
                  label: _currentStrings.transcriptAssistant,
                  statusTag: isAborted
                      ? Container(
                          key: ValueKey('entry_aborted_${entry.id}'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: FrameSpace.x2 - 2,
                            vertical: FrameSpace.x1 / 2,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.surfaceElevated,
                            borderRadius: BorderRadius.circular(tokens.radiusSm),
                            border: Border.all(color: tokens.border),
                          ),
                          child: Text(
                            _currentStrings.transcriptAbortedBadge,
                            style: FrameText.of(context).caption
                                .copyWith(color: tokens.textMuted, fontWeight: FontWeight.w600),
                          ),
                        )
                      : null,
                  marker: isCard ? PinnedMarker(sessionId: widget.sessionId, entryId: entry.id) : null,
                  elapsedChip: elapsedChip,
                  copyKey: ValueKey('entry_copy_${entry.id}'),
                  copyTooltip: _currentStrings.transcriptCopyMessage,
                  onCopy: () {
                    unawaited(Clipboard.setData(ClipboardData(text: withoutSurfacePlacements(entry.text))));
                    FrameSnackBar.show(
                      context,
                      message: _currentStrings.transcriptMessageCopied,
                      duration: const Duration(seconds: 1),
                    );
                  },
                  isCard: isCard,
                  body: turnBody,
                ),
              ),
            )
          else
            turnBody,
          if (entry.metadata?['stopReason'] == 'error' &&
              (entry.metadata?['errorMessage']?.toString() ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _currentStrings.transcriptTurnFailed(entry.metadata!['errorMessage'].toString()),
                key: ValueKey('turn-error-${entry.id}'),
                style: TextStyle(color: tokens.danger, fontSize: FrameText.of(context).label.fontSize),
              ),
            ),
        ],
      ),
    );
  }

  /// A final answer gets the message menu (Copy, Copy message, Pin); text between steps keeps the plain one.
  Widget _answerMenu(SessionEntry entry, {required bool isFinalAnswer, required Widget child}) => isFinalAnswer
      ? MessageMenuRegion(
          sessionId: widget.sessionId,
          entry: entry,
          text: withoutSurfacePlacements(entry.text),
          child: child,
        )
      : child;

  Widget _buildBashExecutionItem(SessionEntry entry, FrameTokens tokens) {
    final command = entry.metadata?['command']?.toString() ?? '!command';
    final exitCode = entry.metadata?['exitCode'] as int?;
    final cancelled = entry.metadata?['cancelled'] == true;
    final truncated = entry.metadata?['truncated'] == true;
    final output = entry.text;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: BorderRadius.vertical(top: Radius.circular(tokens.radiusMd)),
              border: Border(bottom: BorderSide(color: tokens.border)),
            ),
            child: Row(
              children: [
                Icon(FrameIcons.terminal.regular, size: FrameSize.icon, color: tokens.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    command,
                    style: TextStyle(
                      fontFamily: tokens.monoFontFamily,
                      fontSize: FrameText.of(context).label.fontSize,
                      fontWeight: FontWeight.bold,
                      color: tokens.textPrimary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (cancelled) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: tokens.textMuted.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      border: Border.all(color: tokens.textMuted.withValues(alpha: 0.3)),
                    ),
                    child: Text(
                      _currentStrings.transcriptCancelledBadge,
                      style: TextStyle(
                        fontSize: FrameText.of(context).caption.fontSize,
                        color: tokens.textSecondary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ] else if (exitCode != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: exitCode == 0
                          ? tokens.success.withValues(alpha: 0.15)
                          : tokens.danger.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      border: Border.all(
                        color: (exitCode == 0 ? tokens.success : tokens.danger).withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      'exit $exitCode',
                      style: TextStyle(
                        fontFamily: tokens.monoFontFamily,
                        fontSize: FrameText.of(context).caption.fontSize,
                        fontWeight: FontWeight.bold,
                        color: exitCode == 0 ? tokens.success : tokens.danger,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                FrameIconAction(
                  icon: FrameIcons.copy,
                  tooltip: _currentStrings.transcriptCopyOutput,
                  onPressed: () {
                    unawaited(Clipboard.setData(ClipboardData(text: output)));
                    FrameSnackBar.show(
                      context,
                      message: _currentStrings.transcriptOutputCopied,
                      duration: const Duration(seconds: 1),
                    );
                  },
                ),
              ],
            ),
          ),
          if (output.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: SelectableText(
                output,
                selectionWidthStyle: BoxWidthStyle.tight,
                style: TextStyle(
                  fontFamily: tokens.monoFontFamily,
                  fontSize: FrameText.of(context).caption.fontSize,
                  height: 1.4,
                  color: tokens.textSecondary,
                ),
              ),
            ),
          if (truncated)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(
                _currentStrings.transcriptPartialOutputTruncated,
                style: TextStyle(
                  fontStyle: FontStyle.italic,
                  fontSize: FrameText.of(context).caption.fontSize,
                  color: tokens.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBranchSummaryItem(SessionEntry entry, FrameTokens tokens) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          Icon(FrameIcons.split.regular, size: FrameSize.icon, color: tokens.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              entry.text.isNotEmpty
                  ? entry.text
                  : _currentStrings.transcriptBranchCreatedFrom('${entry.metadata?['fromId'] ?? ''}'),
              style: TextStyle(
                fontSize: FrameText.of(context).caption.fontSize,
                color: tokens.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (entry.metadata?['fromId'] != null)
            Text(
              'orig: ${entry.metadata!['fromId']}',
              style: TextStyle(
                fontFamily: tokens.monoFontFamily,
                fontSize: FrameText.of(context).caption.fontSize,
                color: tokens.textMuted,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCompactionSummaryItem(SessionEntry entry, FrameTokens tokens) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          Icon(FrameIcons.compact.regular, size: FrameSize.icon, color: tokens.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              entry.text.isNotEmpty ? entry.text : _currentStrings.transcriptContextCompacted,
              style: TextStyle(
                fontSize: FrameText.of(context).caption.fontSize,
                color: tokens.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (entry.metadata?['tokensBefore'] != null)
            Text(
              _currentStrings.transcriptInitialTokens(entry.metadata!['tokensBefore'] as num),
              style: TextStyle(
                fontFamily: tokens.monoFontFamily,
                fontSize: FrameText.of(context).caption.fontSize,
                color: tokens.textMuted,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCustomItem(SessionEntry entry, FrameTokens tokens) {
    final customType = entry.metadata?['customType']?.toString() ?? _currentStrings.transcriptCustomTypeDefault;

    if (customType == 'subagent-notification' || entry.text.contains('<task-notification>')) {
      final notifData = TaskNotificationData.tryParse(entry.text);
      if (notifData != null) {
        final cwd = ref.read(sessionStateFamily(widget.sessionId)).cwd;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TaskNotificationCard(data: notifData, cwd: cwd),
        );
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: BorderRadius.vertical(top: Radius.circular(tokens.radiusMd)),
              border: Border(bottom: BorderSide(color: tokens.border)),
            ),
            child: Row(
              children: [
                Icon(FrameIcons.extension.regular, size: 13, color: tokens.accent),
                const SizedBox(width: 6),
                Text(
                  customType,
                  style: TextStyle(
                    fontSize: FrameText.of(context).caption.fontSize,
                    fontWeight: FontWeight.bold,
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          if (entry.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: RichContent(text: entry.text),
            ),
        ],
      ),
    );
  }
}

class _LiveTurnTimerWidget extends StatefulWidget {
  final DateTime? startTime;
  final FrameTokens tokens;

  const _LiveTurnTimerWidget({required this.startTime, required this.tokens});

  @override
  State<_LiveTurnTimerWidget> createState() => _LiveTurnTimerWidgetState();
}

/// How often the transcript elapsed-time label redraws while a run is in progress.
const _elapsedRefreshInterval = Duration(seconds: 1);

class _LiveTurnTimerWidgetState extends State<_LiveTurnTimerWidget> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  @override
  void didUpdateWidget(_LiveTurnTimerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startTime != widget.startTime) {
      _startTimer();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    if (widget.startTime != null) {
      _timer = Timer.periodic(_elapsedRefreshInterval, (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final liveElapsedSec = widget.startTime != null ? DateTime.now().difference(widget.startTime!).inSeconds : 0;

    if (liveElapsedSec < 5) {
      return const SizedBox.shrink();
    }

    final tokens = widget.tokens;
    return Container(
      key: const ValueKey('livestream-seconds-counter'),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: tokens.agentWorking.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.agentWorking.withValues(alpha: 0.35), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(FrameIcons.timer.regular, size: 12, color: tokens.agentWorking),
          const SizedBox(width: 4),
          Text(
            '${liveElapsedSec}s',
            style: TextStyle(
              color: tokens.agentWorking,
              fontSize: FrameText.of(context).caption.fontSize,
              fontFamily: tokens.monoFontFamily,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

/// The cost of a usage entry: its `total` or `amount` when `cost` is a map, otherwise the value itself.
Object? _costValue(Object? cost) => cost is Map ? (cost['total'] ?? cost['amount']) : cost;
