// The web client has no ~/.piframe: the layout, with the last open session, lives in
// the browser's storage so the home-screen app launches where it left off (#235).
import 'package:flutter_test/flutter_test.dart';
import 'package:pi_frame/data/layout/layout_store.dart';

void main() {
  tearDown(() => LayoutStore.instance.setWebStorageForTesting(null));

  test('without a file the layout is saved to and loaded from the web storage', () {
    String? stored;
    LayoutStore.instance.setWebStorageForTesting((read: () => stored, write: (value) => stored = value));

    LayoutStore.instance.save({'lastSession': 'sess_a', 'compactPane': 'chat'});

    expect(stored, contains('sess_a'));
    expect(LayoutStore.instance.load(), {'lastSession': 'sess_a', 'compactPane': 'chat'});
  });

  test('unreadable web storage loads as an empty layout', () {
    LayoutStore.instance.setWebStorageForTesting((read: () => '{not json', write: (_) {}));

    expect(LayoutStore.instance.load(), isEmpty);
  });
}
