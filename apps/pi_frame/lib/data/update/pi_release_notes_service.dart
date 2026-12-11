import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

const _piChangelogUrl = 'https://raw.githubusercontent.com/earendil-works/pi/main/packages/coding-agent/CHANGELOG.md';
const _piChangelogTimeout = Duration(seconds: 8);
final _sectionHeadingRegex = RegExp(r'^##\s+\[?v?([0-9]+\.[0-9]+\.[0-9]+(?:[-+][^\s\]]+)?)\]?(?:\s.*)?$');

/// Extracts the Markdown body for [version] from a Pi `CHANGELOG.md` document.
String? extractPiReleaseNotesSection(String markdown, String version) {
  final normalizedTarget = version.trim().replaceFirst(RegExp(r'^v'), '');
  if (normalizedTarget.isEmpty) return null;

  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final buffer = StringBuffer();
  var inTargetSection = false;

  for (final line in lines) {
    final trimmed = line.trim();
    final match = _sectionHeadingRegex.firstMatch(trimmed);
    if (match != null) {
      if (inTargetSection) break;
      if (match.group(1) == normalizedTarget) {
        inTargetSection = true;
      }
      continue;
    }
    if (inTargetSection) {
      if (trimmed.startsWith('# ')) break;
      buffer.writeln(line);
    }
  }

  final body = buffer.toString().trim();
  return body.isEmpty ? null : body;
}

/// Fetches Markdown release notes for a Pi CLI version.
abstract class PiReleaseNotesFetcher {
  Future<String> fetchReleaseNotes(String version);
}

/// Fetches `@earendil-works/pi-coding-agent` release notes from GitHub raw `CHANGELOG.md`.
class DefaultPiReleaseNotesFetcher implements PiReleaseNotesFetcher {
  final http.Client _httpClient;

  DefaultPiReleaseNotesFetcher({http.Client? httpClient}) : _httpClient = httpClient ?? http.Client();

  void dispose() => _httpClient.close();

  @override
  Future<String> fetchReleaseNotes(String version) async {
    final res = await _httpClient.get(Uri.parse(_piChangelogUrl)).timeout(_piChangelogTimeout);
    if (res.statusCode != 200) {
      throw StateError('Pi release notes request failed: HTTP ${res.statusCode}');
    }
    final section = extractPiReleaseNotesSection(res.body, version);
    if (section == null) {
      throw StateError('Release notes for Pi $version not found');
    }
    return section;
  }
}

final piReleaseNotesFetcherProvider = Provider<PiReleaseNotesFetcher>((ref) {
  final fetcher = DefaultPiReleaseNotesFetcher();
  ref.onDispose(fetcher.dispose);
  return fetcher;
});

final piReleaseNotesProvider = FutureProvider.family<String, String>((ref, version) {
  return ref.read(piReleaseNotesFetcherProvider).fetchReleaseNotes(version);
});
