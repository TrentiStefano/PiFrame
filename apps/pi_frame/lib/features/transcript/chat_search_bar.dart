import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/motion.dart';
import 'chat_search_provider.dart';

/// The pause after the last keystroke before the find bar searches (#343).
const Duration chatSearchTypingDelay = FrameMotion.debounce;

/// The find bar at the top of the chat pane. [ChatSearchLayer] shows it while the bar is open on the session.
class ChatSearchLayer extends ConsumerWidget {
  const ChatSearchLayer({super.key, required this.sessionId, required this.onStep});

  final String sessionId;

  /// Asked for a move to the next (1) or previous (-1) match. The owner of the transcript decides whether
  /// older history must load first (#345).
  final void Function(int step) onStep;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(chatSearchProvider.select((search) => search.isOpenFor(sessionId)));
    if (!open) return const SizedBox.shrink();
    return ChatSearchBar(key: ValueKey('chat-search-$sessionId'), onStep: onStep);
  }
}

/// The find bar: a field, the "N of M" count and the previous, next and close controls. Enter and Shift+Enter
/// move between matches, Escape closes the bar.
class ChatSearchBar extends ConsumerStatefulWidget {
  const ChatSearchBar({super.key, required this.onStep});

  /// Asked for a move to the next (1) or previous (-1) match; see [ChatSearchLayer.onStep].
  final void Function(int step) onStep;

  @override
  ConsumerState<ChatSearchBar> createState() => _ChatSearchBarState();
}

class _ChatSearchBarState extends ConsumerState<ChatSearchBar> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode(debugLabel: 'chat-search-field');
  Timer? _typingTimer;

  @override
  void initState() {
    super.initState();
    _controller.text = ref.read(chatSearchProvider).query;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusField();
    });
  }

  @override
  void dispose() {
    _typingTimer?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _focusField() {
    _focusNode.requestFocus();
    _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
  }

  void _onChanged(String text) {
    _typingTimer?.cancel();
    _typingTimer = Timer(chatSearchTypingDelay, () {
      _typingTimer = null;
      if (mounted) ref.read(chatSearchProvider.notifier).setQuery(_controller.text);
    });
  }

  /// Commits a query still waiting for its delay. Returns whether there was one.
  bool _commitPendingQuery() {
    final pending = _typingTimer;
    if (pending == null) return false;
    pending.cancel();
    _typingTimer = null;
    ref.read(chatSearchProvider.notifier).setQuery(_controller.text);
    return true;
  }

  void _next() => widget.onStep(1);

  void _previous() => widget.onStep(-1);

  void _close() => ref.read(chatSearchProvider.notifier).close();

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      // A query still waiting for its delay is searched first; Enter then waits for the next press.
      if (_commitPendingQuery()) return KeyEventResult.handled;
      if (HardwareKeyboard.instance.isShiftPressed) {
        _previous();
      } else {
        _next();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final search = ref.watch(chatSearchProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final total = search.matches.length;
    final hasQuery = search.query.isNotEmpty;
    // Older history not yet searched may hold more matches: the count says so, and the moves can load it.
    final sessionId = search.sessionId;
    final historyLeft =
        sessionId != null && ref.watch(sessionStateFamily(sessionId).select((session) => session.hasMoreHistory));
    final canMove = total > 0 || historyLeft;

    // A query the notifier sets (a selection seeds it, #346) shows in the field.
    ref.listen<String>(chatSearchProvider.select((search) => search.query), (previous, next) {
      if (_controller.text != next) _controller.text = next;
    });
    // Focus follows each open, so a second Ctrl/Cmd+F returns to the field.
    ref.listen<int>(chatSearchProvider.select((search) => search.focusSerial), (previous, next) {
      if (previous != next) _focusField();
    });

    final label = !hasQuery
        ? ''
        : historyLeft
        ? strings.chatSearchCountMore(total)
        : total == 0
        ? strings.chatSearchNoMatches
        : strings.chatSearchCount(search.current + 1, total);

    return Focus(
      onKeyEvent: _onKey,
      child: Container(
        key: const ValueKey('chat-search-bar'),
        padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x2, vertical: FrameSpace.x1),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: Border.all(color: tokens.borderStrong),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(FrameIcons.search.regular, size: FrameSize.icon - 2, color: tokens.textMuted),
            const SizedBox(width: FrameSpace.x1 + 2),
            SizedBox(
              width: 170,
              height: FrameSize.hitMin - 2,
              child: Semantics(
                label: strings.chatSearchFieldLabel,
                textField: true,
                child: TextField(
                  key: const ValueKey('chat-search-field'),
                  controller: _controller,
                  focusNode: _focusNode,
                  onChanged: _onChanged,
                  style: text.body.copyWith(color: tokens.textPrimary),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: strings.chatSearchFieldLabel,
                    hintStyle: text.body.copyWith(color: tokens.textMuted),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: FrameSpace.x1),
                  ),
                ),
              ),
            ),
            const SizedBox(width: FrameSpace.x1 + 2),
            Semantics(
              liveRegion: true,
              child: Container(
                key: const ValueKey('chat-search-count'),
                padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x1 + 1, vertical: 2),
                decoration: BoxDecoration(color: tokens.surface, borderRadius: BorderRadius.circular(tokens.radiusSm)),
                child: Text(
                  label,
                  style: text.caption.copyWith(color: tokens.textMuted, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: FrameSpace.x1),
            FrameIconAction(
              key: const ValueKey('chat-search-previous'),
              icon: FrameIcons.chevronUp,
              tooltip: strings.chatSearchPreviousTooltip,
              onPressed: canMove ? _previous : null,
            ),
            FrameIconAction(
              key: const ValueKey('chat-search-next'),
              icon: FrameIcons.chevronDown,
              tooltip: strings.chatSearchNextTooltip,
              onPressed: canMove ? _next : null,
            ),
            FrameIconAction(
              key: const ValueKey('chat-search-close'),
              icon: FrameIcons.close,
              tooltip: strings.chatSearchCloseTooltip,
              onPressed: _close,
            ),
          ],
        ),
      ),
    );
  }
}
