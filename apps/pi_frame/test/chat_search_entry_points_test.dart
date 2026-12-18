import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/language/language_settings.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/command_palette/command_palette.dart';
import 'package:pi_frame/features/transcript/chat_search_provider.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

/// #347: the two ways into chat search that need no keyboard shortcut. The chat header's search button and the
/// command palette's "Find in chat" entry both open the same bar as Ctrl/Cmd+F.
const _sessionId = 'entry-points';

final _field = find.byKey(const ValueKey('chat-search-field'));
final _headerButton = find.byKey(const ValueKey('chat-search-button'));
final _paletteEntry = find.byKey(const ValueKey('palette-action-find_in_chat'));

class _Session extends SessionStateNotifier {
  _Session() : super(_sessionId, null) {
    state = SessionState(
      sessionId: _sessionId,
      cwd: '/repo',
      entries: const [
        SessionEntry(id: 'u1', role: 'user', text: 'Build the parser', timestamp: 1000),
        SessionEntry(id: 'a1', role: 'assistant', text: 'Parser built.', timestamp: 2000),
      ],
    );
  }
}

ProviderContainer _container() {
  final container = ProviderContainer(
    overrides: [
      appLanguageProvider.overrideWith((ref) => AppLanguageNotifier()..setLanguage(AppLanguage.en)),
      daemonEndpointProvider.overrideWith((ref) async => null),
      pcpClientProvider.overrideWithValue(null),
      sessionListProvider.overrideWith((ref) async => const []),
      sessionStateFamily(_sessionId).overrideWith((ref) => _Session()),
    ],
  );
  addTearDown(container.dispose);
  container.read(activeSessionIdProvider.notifier).state = _sessionId;
  return container;
}

Future<void> _pumpTranscript(WidgetTester tester, ProviderContainer container, {double width = 1200}) async {
  tester.view.physicalSize = Size(width, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: const Scaffold(body: TranscriptView(sessionId: _sessionId)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _PaletteHost extends ConsumerWidget {
  const _PaletteHost({this.onShowChat});

  final VoidCallback? onShowChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: ElevatedButton(
          key: const ValueKey('open-palette'),
          onPressed: () => CommandPalette.show(context, ref: ref, onShowChat: onShowChat),
          child: const Text('Open'),
        ),
      ),
    );
  }
}

Future<void> _pumpPalette(WidgetTester tester, ProviderContainer container, {VoidCallback? onShowChat}) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData.light().copyWith(extensions: const [FrameTokens.light]),
        home: _PaletteHost(onShowChat: onShowChat),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-palette')));
  await tester.pumpAndSettle();
}

void main() {
  group('chat header search button', () {
    testWidgets('opens the chat search bar with its field focused, and has a translated tooltip', (tester) async {
      final container = _container();
      await _pumpTranscript(tester, container);
      expect(_field, findsNothing);

      await tester.tap(_headerButton);
      await tester.pumpAndSettle();

      expect(_field, findsOneWidget);
      expect(container.read(chatSearchProvider).isOpenFor(_sessionId), isTrue);
      final editable = tester.widget<EditableText>(find.descendant(of: _field, matching: find.byType(EditableText)));
      expect(editable.focusNode.hasFocus, isTrue);
      expect(find.byTooltip('Find in chat'), findsOneWidget);
    });

    testWidgets('in the single-pane width the button still opens the bar', (tester) async {
      final container = _container();
      await _pumpTranscript(tester, container, width: 600);

      await tester.tap(_headerButton);
      await tester.pumpAndSettle();

      expect(_field, findsOneWidget);
    });

    testWidgets('pressing it while the bar is open keeps the bar and its query', (tester) async {
      final container = _container();
      await _pumpTranscript(tester, container);
      await tester.tap(_headerButton);
      await tester.pumpAndSettle();
      container.read(chatSearchProvider.notifier).setQuery('parser');

      await tester.tap(_headerButton);
      await tester.pumpAndSettle();

      expect(_field, findsOneWidget);
      expect(container.read(chatSearchProvider).query, 'parser');
    });
  });

  group('command palette "Find in chat"', () {
    testWidgets('shows the entry with the Ctrl/Cmd+F shortcut while a session is open', (tester) async {
      await _pumpPalette(tester, _container());

      expect(_paletteEntry, findsOneWidget);
      expect(find.descendant(of: _paletteEntry, matching: find.text('Find in chat')), findsOneWidget);
      final keys = find.byKey(const ValueKey('palette-keys-find_in_chat'));
      expect(find.descendant(of: keys, matching: find.text('Ctrl')), findsOneWidget);
      expect(find.descendant(of: keys, matching: find.text('F')), findsOneWidget);
    });

    testWidgets('is hidden when no session is open', (tester) async {
      final container = ProviderContainer(
        overrides: [
          appLanguageProvider.overrideWith((ref) => AppLanguageNotifier()..setLanguage(AppLanguage.en)),
          pcpClientProvider.overrideWithValue(null),
          sessionListProvider.overrideWith((ref) async => const []),
        ],
      );
      addTearDown(container.dispose);
      await _pumpPalette(tester, container);

      expect(_paletteEntry, findsNothing);
    });

    testWidgets('choosing it opens the chat search bar on the session and shows the chat pane', (tester) async {
      final container = _container();
      var shown = 0;
      await _pumpPalette(tester, container, onShowChat: () => shown++);

      await tester.tap(_paletteEntry);
      await tester.pumpAndSettle();

      expect(container.read(chatSearchProvider).isOpenFor(_sessionId), isTrue);
      expect(shown, 1);
    });
  });
}
