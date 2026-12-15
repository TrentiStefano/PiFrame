import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/pin_rail_provider.dart';
import '../../data/daemon/remote_mode_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/session_state.dart';
import '../../ui/frame_snack_bar.dart';

/// The pointers whose long press opens the message menu instead of starting a text selection.
const _touchKinds = {PointerDeviceKind.touch, PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus};

/// The menu of a user prompt or a final answer (#248): Copy while text is selected, Copy message, and Pin message
/// or Unpin message once the message has its session-file id and unless this is a paired device in view mode. A secondary click opens it, as does a long press on
/// a touch screen; it replaces the plain text-selection menu, so [child] must not hold a [SelectionArea] of its own
/// (build its text with `RichContent(selectable: false)`).
class MessageMenuRegion extends ConsumerStatefulWidget {
  final String sessionId;
  final SessionEntry entry;

  /// The text Copy message puts on the clipboard.
  final String text;
  final Widget child;

  const MessageMenuRegion({
    super.key,
    required this.sessionId,
    required this.entry,
    required this.text,
    required this.child,
  });

  @override
  ConsumerState<MessageMenuRegion> createState() => _MessageMenuRegionState();
}

class _MessageMenuRegionState extends ConsumerState<MessageMenuRegion> {
  final _menu = ContextMenuController();

  @override
  void dispose() {
    _menu.remove();
    super.dispose();
  }

  List<ContextMenuButtonItem> _items(List<ContextMenuButtonItem> selectionItems) {
    final strings = ref.read(appStringsProvider);
    final entry = widget.entry;
    final pinned = ref.read(pinRailFamily(widget.sessionId)).isPinned(entry.id);
    return [
      // The selection's own Copy, present only while text is selected.
      ...selectionItems.where((item) => item.type == ContextMenuButtonType.copy),
      ContextMenuButtonItem(label: strings.transcriptCopyMessage, onPressed: _copyMessage),
      // A live message has a provisional id until its turn ends (PCP spec 5.3): it cannot be pinned yet. A paired
      // device in view mode sees the pins but cannot change them.
      if (entry.hasStableId && ref.read(remoteModeProvider).canControl)
        ContextMenuButtonItem(
          label: pinned ? strings.transcriptUnpinMessage : strings.transcriptPinMessage,
          onPressed: () => unawaited(_setPinned(!pinned)),
        ),
    ];
  }

  void _showAt(Offset position) {
    ContextMenuController.removeAny();
    _menu.show(
      context: context,
      contextMenuBuilder: (context) => AdaptiveTextSelectionToolbar.buttonItems(
        anchors: TextSelectionToolbarAnchors(primaryAnchor: position),
        buttonItems: _items(const []),
      ),
    );
  }

  void _copyMessage() {
    ContextMenuController.removeAny();
    unawaited(Clipboard.setData(ClipboardData(text: widget.text)));
    FrameSnackBar.show(
      context,
      message: ref.read(appStringsProvider).transcriptMessageCopied,
      duration: const Duration(seconds: 1),
    );
  }

  Future<void> _setPinned(bool pinned) async {
    ContextMenuController.removeAny();
    final strings = ref.read(appStringsProvider);
    try {
      await ref.read(pinRailFamily(widget.sessionId).notifier).setPinned(widget.entry.id, pinned: pinned);
    } on PinRequiresControlMode {
      if (mounted) FrameSnackBar.show(context, message: strings.transcriptPinNeedsControl);
    } catch (error) {
      if (mounted) FrameSnackBar.show(context, message: strings.transcriptPinFailed(error), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SelectionArea(
      contextMenuBuilder: (context, region) => AdaptiveTextSelectionToolbar.buttonItems(
        anchors: region.contextMenuAnchors,
        buttonItems: _items(region.contextMenuButtonItems),
      ),
      // Inside the selection area, so this long press wins over the one that starts a selection.
      child: GestureDetector(
        supportedDevices: _touchKinds,
        onLongPressStart: (details) => _showAt(details.globalPosition),
        child: widget.child,
      ),
    );
  }
}

/// The small pin icon of a pinned message, after the message's label. It only marks the message: pinning and
/// unpinning go through the menu. An unpinned message gets nothing, so its header keeps its layout.
class PinnedMarker extends ConsumerWidget {
  final String sessionId;
  final String entryId;

  const PinnedMarker({super.key, required this.sessionId, required this.entryId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pinned = ref.watch(pinRailFamily(sessionId).select((rail) => rail.isPinned(entryId)));
    if (!pinned) return const SizedBox.shrink();
    return Semantics(
      key: ValueKey('pin-marker-$entryId'),
      label: ref.watch(appStringsProvider).transcriptPinnedMarker,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.only(left: FrameSpace.x1),
          child: Icon(FrameIcons.pin.fill, size: FrameSize.iconSm, color: context.tokens.accent),
        ),
      ),
    );
  }
}
