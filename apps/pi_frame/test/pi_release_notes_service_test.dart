import 'dart:convert';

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
- Intermediate fix included in range

## [1.3.0] - 2026-03-01

### Fixed
- Older fix that should not appear
''';

  test('DefaultPiReleaseNotesFetcher fetches CHANGELOG.md and extracts version range', () async {
    Uri? requestedUri;
    final client = MockClient((request) async {
      requestedUri = request.url;
      return http.Response(sampleChangelog, 200);
    });

    final fetcher = DefaultPiReleaseNotesFetcher(httpClient: client);
    addTearDown(fetcher.dispose);

    final notes = await fetcher.fetchReleaseNotes(currentVersion: '1.3.0', latestVersion: '1.5.0');

    expect(
      requestedUri.toString(),
      'https://raw.githubusercontent.com/earendil-works/pi/main/packages/coding-agent/CHANGELOG.md',
    );
    expect(notes, contains('### Added'));
    expect(notes, contains('Streaming tool output support'));
    expect(notes, contains('Intermediate fix included in range'));
    expect(notes, isNot(contains('Older fix that should not appear')));
  });

  test('DefaultPiReleaseNotesFetcher falls back to GitHub Releases when CHANGELOG.md fails', () async {
    final requestedUris = <Uri>[];
    final client = MockClient((request) async {
      requestedUris.add(request.url);
      if (request.url.host == 'raw.githubusercontent.com') {
        return http.Response('Not found', 404);
      }
      return http.Response(
        jsonEncode([
          {'tag_name': 'v1.6.0', 'draft': false, 'body': 'Future release'},
          {'tag_name': 'v1.5.0', 'draft': false, 'body': '### Added\n- From GitHub release 1.5.0'},
          {'tag_name': 'v1.4.1', 'draft': true, 'body': 'Draft should be skipped'},
          {'tag_name': 'v1.4.0', 'draft': false, 'body': '### Fixed\n- From GitHub release 1.4.0'},
          {'tag_name': 'v1.3.0', 'draft': false, 'body': 'Current release'},
        ]),
        200,
      );
    });

    final fetcher = DefaultPiReleaseNotesFetcher(httpClient: client);
    addTearDown(fetcher.dispose);

    final notes = await fetcher.fetchReleaseNotes(currentVersion: '1.3.0', latestVersion: '1.5.0');

    expect(requestedUris.map((u) => u.toString()), [
      'https://raw.githubusercontent.com/earendil-works/pi/main/packages/coding-agent/CHANGELOG.md',
      'https://api.github.com/repos/earendil-works/pi/releases',
    ]);
    expect(notes, contains('From GitHub release 1.5.0'));
    expect(notes, contains('From GitHub release 1.4.0'));
    expect(notes, isNot(contains('Draft should be skipped')));
    expect(notes, isNot(contains('Future release')));
    expect(notes, isNot(contains('Current release')));
  });

  test(
    'DefaultPiReleaseNotesFetcher falls back to GitHub Releases when CHANGELOG.md has no matching entries',
    () async {
      final client = MockClient((request) async {
        if (request.url.host == 'raw.githubusercontent.com') {
          return http.Response('# Changelog\n\n## [1.2.0]\n- Old only', 200);
        }
        return http.Response(
          jsonEncode([
            {'tag_name': 'v1.5.0', 'draft': false, 'body': ''},
            {'tag_name': 'v1.4.0', 'draft': false, 'body': '- Fallback body 1.4.0'},
          ]),
          200,
        );
      });

      final fetcher = DefaultPiReleaseNotesFetcher(httpClient: client);
      addTearDown(fetcher.dispose);

      final notes = await fetcher.fetchReleaseNotes(currentVersion: '1.3.0', latestVersion: '1.5.0');
      expect(notes, contains('Fallback body 1.4.0'));
      expect(notes, isNot(contains('1.5.0')));
    },
  );

  test('DefaultPiReleaseNotesFetcher throws when both CHANGELOG.md and GitHub Releases fail or are empty', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'raw.githubusercontent.com') {
        return http.Response('err', 500);
      }
      return http.Response(jsonEncode([]), 200);
    });

    final fetcher = DefaultPiReleaseNotesFetcher(httpClient: client);
    addTearDown(fetcher.dispose);

    await expectLater(fetcher.fetchReleaseNotes(currentVersion: '1.3.0', latestVersion: '1.5.0'), throwsStateError);
  });

  test('piReleaseNotesProvider caches notes per current->latest pair and refetches on invalidate', () async {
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

    const queryA = PiReleaseNotesQuery(currentVersion: '1.3.0', latestVersion: '1.5.0');
    const queryB = PiReleaseNotesQuery(currentVersion: '1.4.0', latestVersion: '1.5.0');

    final first = await container.read(piReleaseNotesProvider(queryA).future);
    final second = await container.read(piReleaseNotesProvider(queryA).future);
    expect(first, second);
    expect(fetchCount, 1);

    // Different currentVersion produces a distinct cache key.
    final third = await container.read(piReleaseNotesProvider(queryB).future);
    expect(third, isNot(contains('Intermediate fix included in range')));
    expect(fetchCount, 2);

    // Invalidating queryA forces a re-fetch.
    container.invalidate(piReleaseNotesProvider(queryA));
    await container.read(piReleaseNotesProvider(queryA).future);
    expect(fetchCount, 3);
  });

  group('extractPiReleaseNotesRange', () {
    test('filters versions > current and <= latest ordered newest-first', () {
      const changelog = '''
# Changelog

## [1.6.0] - 2026-04-10
- Too new

## [1.4.0] - 2026-03-15
### Fixed
- Middle fix

## [1.5.0] - 2026-04-01
### Added
- Latest feature

## [1.3.0] - 2026-03-01
- Current version

## [1.2.0] - 2026-02-01
- Older version
''';

      final result = extractPiReleaseNotesRange(changelog, currentVersion: '1.3.0', latestVersion: '1.5.0');

      expect(result, isNotNull);
      expect(result, contains('1.5.0'));
      expect(result, contains('Latest feature'));
      expect(result, contains('1.4.0'));
      expect(result, contains('Middle fix'));
      expect(result!.indexOf('1.5.0'), lessThan(result.indexOf('1.4.0')));
      expect(result, isNot(contains('Too new')));
      expect(result, isNot(contains('Current version')));
      expect(result, isNot(contains('Older version')));
    });

    test('caps output at 10 releases newest-first', () {
      final buffer = StringBuffer('# Changelog\n\n');
      for (var minor = 12; minor >= 1; minor--) {
        buffer.writeln('## [1.$minor.0] - 2026-04-${minor.toString().padLeft(2, '0')}');
        buffer.writeln('- Release 1.$minor.0 notes');
        buffer.writeln();
      }

      final result = extractPiReleaseNotesRange(buffer.toString(), currentVersion: '1.0.0', latestVersion: '1.12.0');

      expect(result, isNotNull);
      for (var minor = 12; minor >= 3; minor--) {
        expect(result, contains('1.$minor.0'));
      }
      expect(result, isNot(contains('1.2.0')));
      expect(result, isNot(contains('1.1.0')));
    });

    test('falls back to only latest when currentVersion is null or unparseable', () {
      const changelog = '''
## [1.5.0] - 2026-04-01
- Latest feature

## [1.4.0] - 2026-03-15
- Older feature
''';

      final fromNull = extractPiReleaseNotesRange(changelog, currentVersion: null, latestVersion: '1.5.0');
      final fromInvalid = extractPiReleaseNotesRange(changelog, currentVersion: 'unknown', latestVersion: '1.5.0');

      for (final result in [fromNull, fromInvalid]) {
        expect(result, isNotNull);
        expect(result, contains('1.5.0'));
        expect(result, contains('Latest feature'));
        expect(result, isNot(contains('1.4.0')));
        expect(result, isNot(contains('Older feature')));
      }
    });

    test('handles malformed headings and empty sections gracefully', () {
      const changelog = '''
## Unreleased
- Draft item

## [not-a-semver]
- Bad heading

## [1.5.0] - 2026-04-01

## v1.4.0
- Valid body without brackets

## 1.3.0
- Also valid
''';

      final result = extractPiReleaseNotesRange(changelog, currentVersion: '1.3.0', latestVersion: '1.5.0');

      expect(result, isNotNull);
      expect(result, contains('1.4.0'));
      expect(result, contains('Valid body without brackets'));
      expect(result, isNot(contains('1.5.0')));
      expect(result, isNot(contains('Unreleased')));
      expect(result, isNot(contains('not-a-semver')));
      expect(result, isNot(contains('Also valid')));
    });
  });
}
