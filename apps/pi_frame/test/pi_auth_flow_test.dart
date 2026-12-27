import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/platform/link_service.dart';
import 'package:pi_frame/domain/session/pi_auth_notice.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _EventClient extends PcpClient {
  _EventClient() : super(port: 1, token: 'test');

  final controller = StreamController<PcpEvent>.broadcast(sync: true);

  @override
  Stream<PcpEvent> events(String sessionId) => controller.stream;

  void notify(int seq, String message) => controller.add(
    UiNotifyEvent(
      protocol: 1,
      id: 'event_$seq',
      ts: seq,
      sessionId: 'auth',
      seq: seq,
      payload: {'level': 'info', 'message': message},
    ),
  );
}

/// A session whose `/login` stays open until the test ends it, like Pi's sign-in.
class _LoginSession extends SessionStateNotifier {
  _LoginSession() : super('auth', null) {
    state = state.copyWith(lastAppliedSeq: 10);
  }

  final login = Completer<void>();

  @override
  Future<void> piAuthLogin() => login.future;

  @override
  Future<List<Map<String, dynamic>>> getCommands() async => [
    {'name': 'login', 'description': 'Authenticate with a provider', 'source': 'builtin'},
  ];
}

class _Links implements LinkService {
  final opened = <Uri>[];
  bool works = true;

  @override
  Future<bool> openExternal(Uri uri) async {
    opened.add(uri);
    return works;
  }
}

void main() {
  const signIn =
      'Complete sign-in in your browser. If the callback does not complete, paste the final redirect URL here.\n'
      'https://auth.example.test/oauth/authorize?state=abc&redirect_uri=http%3A%2F%2F127.0.0.1%3A1455';

  late _EventClient client;
  late _LoginSession session;
  late _Links links;
  late List<String> copied;

  Future<void> startLogin(WidgetTester tester) async {
    client = _EventClient();
    session = _LoginSession();
    links = _Links();
    copied = [];
    addTearDown(client.controller.close);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pcpClientProvider.overrideWithValue(client),
          linkServiceProvider.overrideWithValue(links),
          sessionStateFamily('auth').overrideWith((ref) => session),
        ],
        child: MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
          home: const Scaffold(body: Composer(sessionId: 'auth')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '/login ');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(FrameIcons.send.regular));
    await tester.pump();
  }

  // The composer shimmers while a command runs, so pumpAndSettle would never return.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> endLogin(WidgetTester tester) async {
    if (!session.login.isCompleted) session.login.complete();
    await settle(tester);
    await settle(tester);
  }

  testWidgets('/login opens the sign-in page Pi reports in the browser', (tester) async {
    await startLogin(tester);
    client.notify(11, signIn);
    await settle(tester);

    expect(links.opened, [
      Uri.parse('https://auth.example.test/oauth/authorize?state=abc&redirect_uri=http%3A%2F%2F127.0.0.1%3A1455'),
    ]);
    await endLogin(tester);
  });

  testWidgets('/login offers the link when no browser opens', (tester) async {
    await startLogin(tester);
    links.works = false;
    client.notify(11, signIn);
    await settle(tester);

    expect(find.textContaining('Could not open the browser'), findsOneWidget);
    await tester.tap(find.text('Copy link'));
    await settle(tester);
    expect(copied, [links.opened.single.toString()]);
    await endLogin(tester);
  });

  testWidgets('/login keeps a device code visible until the sign-in ends', (tester) async {
    await startLogin(tester);
    client.notify(11, 'Code: ABCD-1234\nOpen: https://example.test/login/device');
    await settle(tester);

    expect(links.opened, isEmpty, reason: 'the user needs the code before the page');
    client.notify(12, 'Waiting for authentication...');
    await tester.pump(const Duration(minutes: 2));
    expect(find.text('Enter the code ABCD-1234 at example.test/login/device'), findsOneWidget);

    await tester.tap(find.text('Copy and open'));
    await settle(tester);
    expect(copied, ['ABCD-1234']);
    expect(links.opened, [Uri.parse('https://example.test/login/device')]);
    expect(find.textContaining('ABCD-1234'), findsOneWidget);

    client.notify(13, 'Signed in to GitHub Copilot.');
    await endLogin(tester);
    expect(find.textContaining('ABCD-1234'), findsNothing);
    expect(find.text('Signed in to GitHub Copilot.'), findsOneWidget);
  });

  testWidgets('/login shows the result', (tester) async {
    await startLogin(tester);
    client.notify(11, signIn);
    client.notify(12, 'Signed in to OpenAI.');
    await endLogin(tester);
    expect(find.text('Signed in to OpenAI.'), findsOneWidget);
  });

  testWidgets('a replayed or unrelated sign-in event opens nothing', (tester) async {
    await startLogin(tester);
    client.notify(10, signIn);
    await settle(tester);
    expect(links.opened, isEmpty);

    client.notify(11, signIn);
    client.notify(11, signIn);
    await settle(tester);
    expect(links.opened, hasLength(1));

    await endLogin(tester);
    client.notify(12, signIn);
    await settle(tester);
    expect(links.opened, hasLength(1), reason: 'no /login is running');
  });

  test('only a web address on its own line is a sign-in page', () {
    for (final text in [
      'Continue in browser\nOpen: https://example.test/help',
      'See https://example.test/help',
      'Run this\nfile:///etc/passwd',
      'Run this\njavascript:alert(1)',
      'Signed in to OpenAI.',
      '',
    ]) {
      expect(PiAuthNotice.parse(text), isA<PiAuthMessage>(), reason: text);
    }
  });
}
