import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pi_frame/data/update/pi_release_notes_service.dart';

void main() {
  const sampleChangelog = '''
# Changelog

## [1.5.0] - 2026-04-01

### Added
- Streaming tool output support
- Faster `pi update` check

## [1.4.0] - 2026-03-15

### Fixed
- Older fix that should not appear
''';

  test('DefaultPiReleaseNotesFetcher fetches CHANGELOG.md and extracts target version notes', () async {
    Uri? requestedUri;
    final client = MockClient((request) async {
      requestedUri = request.url;
      return http.Response(sampleChangelog, 200);
    });

    final fetcher = DefaultPiReleaseNotesFetcher(httpClient: client);
    addTearDown(fetcher.dispose);

    final notes = await fetcher.fetchReleaseNotes('1.5.0');

    expect(
      requestedUri.toString(),
      'https://raw.githubusercontent.com/earendil-works/pi/main/packages/coding-agent/CHANGELOG.md',
    );
    expect(notes, contains('### Added'));
    expect(notes, contains('Streaming tool output support'));
    expect(notes, isNot(contains('Older fix that should not appear')));
  });

  test('piReleaseNotesProvider caches notes per version via injectable fetcher', () async {
    var fetchCount = 0;
    final client = MockClient((_) async {
      fetchCount++;
      return http.Response(sampleChangelog, 200);
    });

    final container = ProviderContainer(
      overrides: [
        piReleaseNotesFetcherProvider.overrideWith((ref) {
          final fetcher = DefaultPiReleaseNotesFetcher(httpClient: client);
          ref.onDispose(fetcher.dispose);
          return fetcher;
        }),
      ],
    );
    addTearDown(container.dispose);

    final first = await container.read(piReleaseNotesProvider('1.5.0').future);
    final second = await container.read(piReleaseNotesProvider('1.5.0').future);

    expect(first, second);
    expect(fetchCount, 1);
  });
}
