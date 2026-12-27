import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame/data/daemon/daemon_providers.dart';
import 'package:pi_frame/data/daemon/pcp_client.dart';
import 'package:pi_frame/data/platform/link_service.dart';
import 'package:pi_frame/domain/session/pi_auth_step.dart';
import 'package:pi_frame/features/composer/composer.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

class _EventClient extends PcpClient {
  _EventClient() : super(port: 1, token: 'test');

  final controller = StreamController<PcpEvent>.broadcast(sync: true);

  @override
  Stream<PcpEvent> events(String sessionId) => controller.stream;

  @override
  Future<Map<String, dynamic>> claimUiRequest(String sessionId, String requestId) async => const {};

  void step(Map<String, dynamic> payload) =>
      controller.add(AuthStepEvent(protocol: 1, id: 'step', ts: 1, sessionId: 'auth', seq: 0, payload: payload));

  void notify(String message) => controller.add(
    UiNotifyEvent(
      protocol: 1,
      id: 'notice',
      ts: 1,
      sessionId: 'auth',
      seq: 11,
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

  void ask() => state = state.copyWith(
    pendingUiRequests: [
      {'requestId': 'paste', 'method': 'input', 'title': 'Paste the authorization code', 'dialog': true},
    ],
  );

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
  const address = 'https://auth.example.test/oauth/authorize?state=abc&redirect_uri=http%3A%2F%2F127.0.0.1%3A1455';
  const signIn = {'step': 'signIn', 'url': address, 'instructions': 'Complete sign-in in your browser.'};
  const deviceCode = {'step': 'deviceCode', 'url': 'https://example.test/login/device', 'code': 'ABCD-1234'};
  final panel = find.byKey(const ValueKey('pi-auth-panel'));

  late _EventClient client;
  late _LoginSession session;
  late _Links links;
  late List<String> copied;

  Future<void> show(WidgetTester tester, Widget body) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        pcpClientProvider.overrideWithValue(client),
        linkServiceProvider.overrideWithValue(links),
        sessionStateFamily('auth').overrideWith((ref) => session),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [FrameTokens.dark]),
        home: Scaffold(body: body),
      ),
    ),
  );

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

    await show(tester, const Composer(sessionId: 'auth'));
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

  testWidgets('/login opens the sign-in page once and keeps its address until the sign-in ends', (tester) async {
    await startLogin(tester);
    client.step(signIn);
    client.step(signIn);
    await settle(tester);

    expect(links.opened, [Uri.parse(address)]);
    expect(find.descendant(of: panel, matching: find.text(address)), findsOneWidget);
    await tester.tap(find.text('Copy link'));
    expect(copied, [address]);
    await tester.tap(find.text('Open page'));
    await settle(tester);
    expect(links.opened, hasLength(2));

    client.step({'step': 'message', 'message': 'Signed in to OpenAI.'});
    await endLogin(tester);
    expect(panel, findsNothing);
    expect(find.text('Signed in to OpenAI.'), findsOneWidget);
  });

  testWidgets('/login shows the address above the prompt that waits for the code', (tester) async {
    await startLogin(tester);
    client.step(signIn);
    session.ask();
    await settle(tester);

    expect(panel, findsOneWidget);
    expect(find.text('Paste the authorization code'), findsOneWidget);
    expect(
      tester.getBottomLeft(panel).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.text('Paste the authorization code')).dy),
    );
    await endLogin(tester);
  });

  testWidgets('/login says when no browser opens', (tester) async {
    await startLogin(tester);
    links.works = false;
    client.step(signIn);
    await settle(tester);

    expect(find.descendant(of: panel, matching: find.textContaining('Could not open the browser')), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);
    await endLogin(tester);
  });

  testWidgets('/login keeps a device code visible until the sign-in ends', (tester) async {
    await startLogin(tester);
    client.step(deviceCode);
    await settle(tester);

    expect(links.opened, isEmpty, reason: 'the user needs the code before the page');
    client.step({'step': 'message', 'message': 'Waiting for authentication...'});
    await tester.pump(const Duration(minutes: 2));
    expect(find.text('Enter the code ABCD-1234 at example.test/login/device'), findsOneWidget);

    await tester.tap(find.text('Copy and open'));
    await settle(tester);
    expect(copied, ['ABCD-1234']);
    expect(links.opened, [Uri.parse('https://example.test/login/device')]);
    expect(find.textContaining('ABCD-1234'), findsOneWidget);

    await endLogin(tester);
    expect(find.textContaining('ABCD-1234'), findsNothing);
  });

  testWidgets('/login shows why it failed', (tester) async {
    await startLogin(tester);
    client.step({'step': 'failed', 'message': 'OAuth state mismatch'});
    await endLogin(tester);
    expect(find.text('OAuth state mismatch'), findsOneWidget);
  });

  testWidgets('an extension notice, or a step outside a login, opens nothing', (tester) async {
    await startLogin(tester);
    client.notify('Report ready\n$address');
    await settle(tester);
    expect(links.opened, isEmpty);
    expect(panel, findsNothing);

    await endLogin(tester);
    client.step(signIn);
    await settle(tester);
    expect(links.opened, isEmpty, reason: 'no /login is running');
    expect(panel, findsNothing);
  });

  testWidgets('a login goes on when the user leaves the session', (tester) async {
    await startLogin(tester);
    await show(tester, const SizedBox());
    client.step(signIn);
    await tester.pump();
    expect(links.opened, [Uri.parse(address)]);
    await show(tester, const Composer(sessionId: 'auth'));
    await settle(tester);
    expect(panel, findsOneWidget);
    await endLogin(tester);
    expect(panel, findsNothing);
  });

  test('only an https address is a sign-in page', () {
    for (final url in [
      'http://example.test/a',
      'file:///etc/passwd',
      'javascript:alert(1)',
      'example.test',
      'https://',
      null,
    ]) {
      expect(PiAuthStep.parse({'step': 'signIn', 'url': url}), isNull, reason: '$url');
      expect(PiAuthStep.parse({'step': 'deviceCode', 'url': url, 'code': 'A'}), isNull, reason: '$url');
    }
    expect(PiAuthStep.parse({'step': 'later'}), isNull);
  });
}
