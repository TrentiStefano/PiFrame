/// Chat search (#343): finds text in the transcript as the user reads it.
///
/// What is searched is the drawn text of the user prompts (steers and follow-ups included, command chips
/// as shown), generated surface titles and alternatives, and final answers including streaming ones. Other steps, intermediate answers, task
/// notifications, milestones and the side conversation are never searched. Matching is a plain substring,
/// ignoring case.
///
/// This file is pure Dart: no Flutter or Riverpod imports.
library;

import 'attachment_model.dart';
import 'surface_placement.dart';
import 'surface_reference.dart';
import 'markdown_rendered_text.dart';
import 'transcript_grouping.dart';
import 'user_command.dart';

/// The key of the streaming final answer in the transcript, as the transcript view names its row.
const String chatSearchLiveKey = surfaceLiveRow;

/// One searchable transcript row, as the user reads it.
class ChatSearchEntry {
  const ChatSearchEntry({required this.entryId, required this.order, required this.text});

  /// The row the transcript shows the entry in: the entry's id, or [chatSearchLiveKey] for a streaming answer.
  final String entryId;

  /// The index of this entry among the searchable entries, in transcript order.
  final int order;

  /// The text the user reads for this row. [ChatSearchMatch] offsets index it.
  final String text;
}

/// One occurrence of the query in a searchable entry. [start] and [end] index the entry's text.
class ChatSearchMatch {
  const ChatSearchMatch({required this.entryId, required this.order, required this.start, required this.end});

  final String entryId;
  final int order;
  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatSearchMatch &&
          other.entryId == entryId &&
          other.order == order &&
          other.start == start &&
          other.end == end;

  @override
  int get hashCode => Object.hash(entryId, order, start, end);

  @override
  String toString() => 'ChatSearchMatch($entryId, $start-$end)';
}

/// The searchable rows of [blocks], in transcript order. [templates] maps prompt template names to bodies, as
/// the transcript uses them to show a command.
List<ChatSearchEntry> chatSearchEntries({
  required List<TranscriptBlock> blocks,
  required Map<String, String> templates,
  TranscriptLiveState? live,
}) {
  final entries = <ChatSearchEntry>[];
  void add(String entryId, String text) {
    entries.add(ChatSearchEntry(entryId: entryId, order: entries.length, text: text));
  }

  final active = live ?? blocks.whereType<LiveTailBlock>().lastOrNull?.live ?? TranscriptLiveState.empty;
  final placement = placeSurfaceAnswers(blocks, active);
  void addAnswer(String row, String source, {bool streaming = false}) {
    final parts = placement.answers[row] ?? buildSurfaceAnswer(row, source, const [], streaming: streaming);
    for (final part in parts) {
      switch (part) {
        case SurfaceProse(:final id, :final text):
          add(id, _drawnMarkdown(text));
        case PlacedSurface(:final id, surface: final surface?):
          add(id, '${surface.title}\n${surface.alternative}');
        case PlacedSurface():
          break;
      }
    }
  }

  var addedLive = false;
  for (final block in blocks) {
    switch (block) {
      case EntryBlock(:final entry) when entry.role == 'user':
        add(entry.id, _userPromptText(entry.text, templates));
      case EntryBlock(:final entry) when placement.answers.containsKey(entry.id):
        addAnswer(entry.id, entry.text);
      case FinalTextBlock(:final entry):
        addAnswer(entry.id, entry.text);
      case LiveTailBlock(:final text):
        addAnswer(chatSearchLiveKey, text, streaming: true);
        addedLive = true;
      case StepsGroupBlock():
        addAnswer(SurfacePlacement.stepRow(block), '');
      case EntryBlock() || IntermediateTextBlock():
        break;
    }
  }
  if (!addedLive && placement.answers.containsKey(chatSearchLiveKey)) {
    addAnswer(chatSearchLiveKey, active.streamingText, streaming: true);
  }
  return entries;
}

/// The occurrences of [query] in [entries], in transcript order. Occurrences in one entry do not overlap.
/// An empty query has none.
List<ChatSearchMatch> findChatMatches(List<ChatSearchEntry> entries, String query) {
  if (query.isEmpty) return const [];
  final needle = _foldCase(query);
  final matches = <ChatSearchMatch>[];
  for (final entry in entries) {
    final haystack = _foldCase(entry.text);
    var from = 0;
    while (true) {
      final found = haystack.indexOf(needle, from);
      if (found < 0) break;
      matches.add(
        ChatSearchMatch(entryId: entry.entryId, order: entry.order, start: found, end: found + needle.length),
      );
      from = found + needle.length;
    }
  }
  return matches;
}

/// Lower case, one character for one character, so offsets in the folded text match the original.
String _foldCase(String text) {
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    final lower = char.toLowerCase();
    buffer.write(lower.length == char.length ? lower : char);
  }
  return buffer.toString();
}

/// A user message as its bubble shows it: without the attachment list and the view references.
String _withoutAttachments(String rawText) => readReferencedMessage(parseAttachmentsFromText(rawText).$1).text;

String _drawnMarkdown(String source) => renderMarkdownText(source).text;

/// A prompt as the transcript draws it: a command shows its chip, `/name`, then its arguments; any other prompt
/// shows its markdown as drawn.
String _userPromptText(String rawText, Map<String, String> templates) {
  final cleanText = _withoutAttachments(rawText);
  final command = userCommandOf(cleanText, templates);
  if (command == null) return _drawnMarkdown(cleanText);
  final args = command.args.isEmpty ? '' : '\n${_drawnMarkdown(command.args)}';
  return '${_commandChipText(command.name)}$args';
}

/// The text the command chip draws for [name].
String _commandChipText(String name) => '/$name';

/// The offset where the arguments of a command named [name] start in its searched text: past the chip and the
/// newline that separates it from the arguments.
int chatSearchCommandArgsOffset(String name) => _commandChipText(name).length + 1;
