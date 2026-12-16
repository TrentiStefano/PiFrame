import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/domain/session/attachment_model.dart';
import 'package:pi_frame/domain/session/session_state.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame/features/composer/composer_attachments_provider.dart';
import 'package:pi_frame/features/composer/composer_draft.dart';
import 'package:pi_frame/features/transcript/transcript_view.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _PromptClient extends PcpClient {
  final prompts = <String>[];

  _PromptClient() : super(port: 0, token: 'test');

  @override
  Stream<PcpEvent> events(String sessionId) => const Stream.empty();

  @override
  Stream<PcpSnapshot> snapshots(String sessionId) => const Stream.empty();

  @override
  void attach(String sessionId, {int? lastSeq}) {}

  // Answer the defaults lookups so their timeout timers do not outlive the test.
  @override
  Future<Map<String, dynamic>> getAvailableModels(String sessionId) async => {'models': <Map<String, dynamic>>[]};

  @override
  Future<Map<String, dynamic>> getAvailableThinkingLevels(String sessionId) async => {'levels': <String>[]};

  @override
  Future<Map<String, dynamic>> sendPrompt(
    String sessionId,
    String text, {
    String? streamingBehavior,
    List<dynamic>? images,
  }) async {
    prompts.add(text);
    return {'state': 'completed'};
  }
}

Widget _app(SessionStateNotifier session) => ProviderScope(
  overrides: [
    daemonEndpointProvider.overrideWith((ref) async => null),
    sessionStateFamily(session.sessionId).overrideWith((ref) => session),
  ],
  child: MaterialApp(
    theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
    home: Scaffold(
      body: Column(
        children: [
          Expanded(child: TranscriptView(sessionId: session.sessionId)),
          Composer(sessionId: session.sessionId),
        ],
      ),
    ),
  ),
);

void main() {
  testWidgets('hovering a partly hidden failed message leaves the header untouched', (tester) async {
    final client = _PromptClient();
    addTearDown(client.dispose);
    final session = SessionStateNotifier('failed', client)
      ..state = SessionState(
        sessionId: 'failed',
        cwd: '/repo',
        currentModel: 'test-model',
        currentThinkingLevel: 'off',
        entries: [
          for (var i = 0; i < 12; i++)
            SessionEntry(
              id: 'm$i',
              role: 'user',
              text: 'Retry me',
              timestamp: i,
              metadata: const {'sendError': 'Offline'},
            ),
        ],
      );
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: _app(session)));
    await tester.pumpAndSettle();
    final list = find.byKey(const ValueKey('transcript-scroll'));
    final scroll = tester.widget<ScrollView>(list).controller!;
    scroll.jumpTo(60);
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(list).dy;
    final rect = tester.getRect(find.byKey(const ValueKey('failed-user-message-m0')));
    expect(rect.top, lessThan(top - 8));
    expect(rect.bottom, greaterThan(top + 8));
    Future<int?> sample() => tester.runAsync(() async {
      final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final bytes = await image.toByteData();
      final color = bytes!.getUint32(((top.toInt() - 8) * image.width + rect.center.dx.toInt()) * 4);
      image.dispose();
      return color;
    });
    final before = await sample();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset(rect.center.dx, top + 8));
    await tester.pumpAndSettle();
    expect(await sample(), before);
  });

  testWidgets('failed bubble shows error and retry resends the same message', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);

    final client = _PromptClient();
    addTearDown(client.dispose);
    final session = SessionStateNotifier('failed', client)
      ..state = const SessionState(
        sessionId: 'failed',
        cwd: '/repo',
        currentModel: 'test-model',
        currentThinkingLevel: 'off',
        entries: [
          SessionEntry(
            id: 'failed_1',
            role: 'user',
            text: 'retry me',
            timestamp: 1,
            metadata: {'sendError': 'Model unavailable'},
          ),
        ],
      );
    await tester.pumpWidget(_app(session));
    await tester.pumpAndSettle();

    expect(find.text('Send failed: Model unavailable'), findsOneWidget);
    expect(find.byKey(const ValueKey('retry-user-message-failed_1')), findsOneWidget);
    final bubble = tester.widget<Container>(find.byKey(const ValueKey('failed-message-bubble-failed_1')));
    expect((bubble.decoration! as BoxDecoration).border!.top.color, FrameTokens.dark.danger);

    await tester.tap(find.byKey(const ValueKey('retry-user-message-failed_1')));
    await tester.pump();

    expect(client.prompts, ['retry me']);
    expect(session.state.entries, hasLength(1));
    expect(session.state.entries.single.metadata?['sendError'], isNull);
    expect(session.state.entries.single.id, startsWith('usr_'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('double-click restores failed text and attachments to composer', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);

    const failedAttachment = ChatAttachment(
      id: 'sent-file',
      type: AttachmentType.repoFile,
      name: 'main.dart',
      pathOrUrl: '/repo/lib/main.dart',
    );
    const existingAttachment = ChatAttachment(
      id: 'current-file',
      type: AttachmentType.repoFile,
      name: 'notes.md',
      pathOrUrl: '/repo/notes.md',
    );
    final failedText = '${encodeAttachmentsTag([failedAttachment])}\nReview this file';
    final session = SessionStateNotifier('restore', null)
      ..state = SessionState(
        sessionId: 'restore',
        cwd: '/repo',
        entries: [
          SessionEntry(
            id: 'failed_2',
            role: 'user',
            text: failedText,
            timestamp: 1,
            metadata: const {'sendError': 'Connection lost'},
          ),
        ],
      );
    await tester.pumpWidget(_app(session));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.byType(Composer)));
    container.read(composerDraftProvider('restore').notifier).state = 'Keep this draft';
    container.read(composerAttachmentsProvider('restore').notifier).add(existingAttachment);
    await tester.pump();

    final failedBubble = find.byKey(const ValueKey('failed-user-message-failed_2'));
    await tester.tap(failedBubble);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(failedBubble);
    await tester.pumpAndSettle();

    expect(session.state.entries, isEmpty);
    expect(container.read(composerDraftProvider('restore')), 'Review this file\nKeep this draft');
    expect(find.text('Review this file\nKeep this draft'), findsOneWidget);
    expect(container.read(composerAttachmentsProvider('restore')), containsAll([failedAttachment, existingAttachment]));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Enter on the focused failed bubble restores it to the composer', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);

    final session = SessionStateNotifier('restore_key', null)
      ..state = const SessionState(
        sessionId: 'restore_key',
        cwd: '/repo',
        entries: [
          SessionEntry(
            id: 'failed_key',
            role: 'user',
            text: 'Retry from keyboard',
            timestamp: 1,
            metadata: {'sendError': 'Connection lost'},
          ),
        ],
      );
    await tester.pumpWidget(_app(session));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.byType(Composer)));
    // Focus the bubble through its focus scope, then press Enter.
    final bubble = find.byKey(const ValueKey('failed-user-message-failed_key'));
    final wrapper = Focus.of(tester.element(bubble));
    (wrapper.canRequestFocus ? wrapper : wrapper.descendants.firstWhere((n) => n.canRequestFocus)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(session.state.entries, isEmpty);
    expect(container.read(composerDraftProvider('restore_key')), 'Retry from keyboard');
    expect(tester.takeException(), isNull);
  });
}
