import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../domain/update/semver.dart';

const _piChangelogUrl = 'https://raw.githubusercontent.com/earendil-works/pi/main/packages/coding-agent/CHANGELOG.md';
const _piGithubReleasesUrl = 'https://api.github.com/repos/earendil-works/pi/releases';
const _piChangelogTimeout = Duration(seconds: 8);
const maxPiReleaseNotesEntries = 10;
final _sectionHeadingRegex = RegExp(r'^##\s+\[?v?([0-9]+\.[0-9]+\.[0-9]+(?:[-+][^\s\]]+)?)\]?(?:\s.*)?$');

class PiReleaseNoteEntry {
  final SemVer version;
  final String body;

  const PiReleaseNoteEntry({required this.version, required this.body});
}

/// Filters, sorts newest-first, caps at [maxPiReleaseNotesEntries], and formats release entries.
String? formatPiReleaseNotesEntries(
  Iterable<PiReleaseNoteEntry> entries, {
  String? currentVersion,
  required String latestVersion,
}) {
  final latest = SemVer.tryParse(latestVersion);
  if (latest == null) return null;
  final current = SemVer.tryParse(currentVersion);

  final matching = entries.where((entry) {
    if (entry.body.trim().isEmpty) return false;
    if (current == null) {
      return entry.version == latest;
    }
    return entry.version > current && entry.version <= latest;
  }).toList()..sort((a, b) => b.version.compareTo(a.version));

  if (matching.isEmpty) return null;

  final capped = matching.take(maxPiReleaseNotesEntries);
  return capped
      .map((entry) => '## ${entry.version.raw.replaceFirst(RegExp(r'^v'), '')}\n\n${entry.body.trim()}')
      .join('\n\n');
}

/// Extracts and formats release notes for all versions `> currentVersion` up to `latestVersion`
/// from a Pi `CHANGELOG.md` document, ordered newest-first and capped at 10 releases.
/// When [currentVersion] is null or unparseable, only [latestVersion] is included.
String? extractPiReleaseNotesRange(String markdown, {String? currentVersion, required String latestVersion}) {
  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final entries = <PiReleaseNoteEntry>[];
  SemVer? activeVersion;
  final buffer = StringBuffer();

  void flush() {
    if (activeVersion != null) {
      final body = buffer.toString().trim();
      if (body.isNotEmpty) {
        entries.add(PiReleaseNoteEntry(version: activeVersion!, body: body));
      }
    }
    activeVersion = null;
    buffer.clear();
  }

  for (final line in lines) {
    final trimmed = line.trim();
    final match = _sectionHeadingRegex.firstMatch(trimmed);
    if (match != null) {
      flush();
      activeVersion = SemVer.tryParse(match.group(1));
      continue;
    }
    if (activeVersion != null) {
      if (trimmed.startsWith('# ')) {
        flush();
        continue;
      }
      buffer.writeln(line);
    }
  }
  flush();

  return formatPiReleaseNotesEntries(entries, currentVersion: currentVersion, latestVersion: latestVersion);
}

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

/// Cache key for Pi release notes requests, keyed by the `current → latest` version pair.
class PiReleaseNotesQuery {
  final String? currentVersion;
  final String latestVersion;

  const PiReleaseNotesQuery({this.currentVersion, required this.latestVersion});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PiReleaseNotesQuery &&
          runtimeType == other.runtimeType &&
          currentVersion == other.currentVersion &&
          latestVersion == other.latestVersion;

  @override
  int get hashCode => Object.hash(currentVersion, latestVersion);
}

/// Extracts and formats release notes from a GitHub Releases JSON payload.
String? extractPiReleaseNotesFromGithubReleases(
  String jsonBody, {
  String? currentVersion,
  required String latestVersion,
}) {
  final decoded = jsonDecode(jsonBody);
  if (decoded is! List) return null;

  final entries = <PiReleaseNoteEntry>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    if (item['draft'] == true) continue;
    final tagName = item['tag_name']?.toString();
    final version = SemVer.tryParse(tagName);
    final body = item['body']?.toString().trim() ?? '';
    if (version != null && body.isNotEmpty) {
      entries.add(PiReleaseNoteEntry(version: version, body: body));
    }
  }

  return formatPiReleaseNotesEntries(entries, currentVersion: currentVersion, latestVersion: latestVersion);
}

/// Fetches Markdown release notes for a Pi CLI version transition.
abstract class PiReleaseNotesFetcher {
  Future<String> fetchReleaseNotes({String? currentVersion, required String latestVersion});
}

/// Fetches `@earendil-works/pi-coding-agent` release notes from GitHub raw `CHANGELOG.md`,
/// falling back to GitHub Releases for `earendil-works/pi` when the changelog cannot be fetched
/// or contains no matching version entries.
class DefaultPiReleaseNotesFetcher implements PiReleaseNotesFetcher {
  final http.Client _httpClient;

  DefaultPiReleaseNotesFetcher({http.Client? httpClient}) : _httpClient = httpClient ?? http.Client();

  void dispose() => _httpClient.close();

  @override
  Future<String> fetchReleaseNotes({String? currentVersion, required String latestVersion}) async {
    final fromChangelog = await _tryFetchFromChangelog(currentVersion: currentVersion, latestVersion: latestVersion);
    if (fromChangelog != null) {
      return fromChangelog;
    }
    return _fetchFromGithubReleases(currentVersion: currentVersion, latestVersion: latestVersion);
  }

  Future<String?> _tryFetchFromChangelog({String? currentVersion, required String latestVersion}) async {
    try {
      final res = await _httpClient.get(Uri.parse(_piChangelogUrl)).timeout(_piChangelogTimeout);
      if (res.statusCode != 200) return null;
      return extractPiReleaseNotesRange(res.body, currentVersion: currentVersion, latestVersion: latestVersion);
    } catch (_) {
      return null;
    }
  }

  Future<String> _fetchFromGithubReleases({String? currentVersion, required String latestVersion}) async {
    final res = await _httpClient
        .get(Uri.parse(_piGithubReleasesUrl), headers: const {'Accept': 'application/vnd.github+json'})
        .timeout(_piChangelogTimeout);
    if (res.statusCode != 200) {
      throw StateError('Pi release notes request failed: HTTP ${res.statusCode}');
    }
    final notes = extractPiReleaseNotesFromGithubReleases(
      res.body,
      currentVersion: currentVersion,
      latestVersion: latestVersion,
    );
    if (notes == null) {
      throw StateError('Release notes for Pi $latestVersion not found');
    }
    return notes;
  }
}

final piReleaseNotesFetcherProvider = Provider<PiReleaseNotesFetcher>((ref) {
  final fetcher = DefaultPiReleaseNotesFetcher();
  ref.onDispose(fetcher.dispose);
  return fetcher;
});

final piReleaseNotesProvider = FutureProvider.family<String, PiReleaseNotesQuery>((ref, query) {
  return ref
      .read(piReleaseNotesFetcherProvider)
      .fetchReleaseNotes(currentVersion: query.currentVersion, latestVersion: query.latestVersion);
});
