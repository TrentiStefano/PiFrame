import 'dart:convert';
import 'dart:math';

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

import 'session_state.dart';
import 'visual_proposal.dart';

/// PiFrame's own words in a submission, in the app's language.
typedef SubmissionWording = ({
  String Function(String title, String surfaceId, int revision) heading,
  String intent,
  String values,
  String yes,
  String no,
  String none,
  String Function(int revision, int latest) older,
});

/// The message a form sends to Pi and the structured values it carries.
typedef SurfaceSubmission = ({String message, Map<String, Object> data});

const _dataMarker = 'PiFrame data: ';

/// How often the form of one revision was sent: the messages of the session and the queued ones, so that every
/// client shows the same after a reconnect or a restart. A send that failed does not count.
int surfaceSubmissionCount(SessionState state, {required String? surfaceId, required String? toolCallId}) {
  bool sends(String text) {
    final line = text.substring(text.lastIndexOf('\n') + 1);
    // Most messages are not submissions: do not decode them.
    if (!line.startsWith(_dataMarker)) return false;
    final Object? data;
    try {
      data = jsonDecode(line.substring(_dataMarker.length));
    } on FormatException {
      return false;
    }
    return data is Map && data['surfaceId'] == surfaceId && data['toolCallId'] == toolCallId;
  }

  return [
    for (final entry in state.entries)
      if (entry.role == 'user' && entry.metadata?['sendError'] == null) entry.text,
    ...state.steeringQueue,
    ...state.followUpQueue,
  ].where(sends).length;
}

/// A form field a user can edit, with the value it holds.
typedef SurfaceFieldValue = ({SurfaceComponent component, String label, Object value});

/// The enabled fields of [components] in order, each with the value [valueOf] gives it.
Iterable<SurfaceFieldValue> surfaceFieldValues(
  Iterable<SurfaceComponent> components,
  Object Function(String id, Object initial) valueOf,
) sync* {
  for (final component in components) {
    final (String, Object)? field = switch (component) {
      SurfaceTextField(:final label, :final value, disabled: false) => (label, value),
      SurfaceCheckbox(:final label, :final value, disabled: false) => (label, value),
      SurfaceSwitch(:final label, :final value, disabled: false) => (label, value),
      SurfaceSelect(:final label, :final value, disabled: false) => (label, value),
      SurfaceMultiSelect(:final label, :final value, disabled: false) => (label, value),
      SurfaceChecklist(:final label, :final value, disabled: false) => (label, value),
      SurfaceSlider(:final label, :final value, disabled: false) => (label, value),
      SurfaceDatePicker(:final label, :final value, disabled: false) => (label, value),
      SurfaceTimePicker(:final label, :final value, disabled: false) => (label, value),
      _ => null,
    };
    if (field case (final label, final initial)) {
      yield (component: component, label: label, value: valueOf(component.id, initial));
    }
  }
}

/// Builds what the confirmation shows, which is exactly what is sent. Everything the model or the user wrote
/// is quoted, so none of it reads as PiFrame's wording, and nothing in it is invisible or reorders the text.
/// The last line holds the values the daemon checks against the recorded surface.
SurfaceSubmission composeSurfaceSubmission({
  required String title,
  required String surfaceId,
  required int revision,
  required String toolCallId,
  required Iterable<SurfaceComponent> components,
  required String intent,
  required Object Function(String id, Object initial) valueOf,
  required SubmissionWording wording,

  /// Set when a newer revision exists and the user sends these values on purpose.
  int? latestRevision,
}) {
  final values = <String, Object>{};
  final lines = <String>[];

  String chosen(List<SurfaceOption> options, Iterable<String> selected) => selected.isEmpty
      ? wording.none
      : [for (final value in selected) quoteSurfaceText(options.firstWhere((option) => option.value == value).label)]
            .join(', ');

  for (final (:component, :label, :value) in surfaceFieldValues(components, valueOf)) {
    values[component.id] = value;
    final shown = switch (component) {
      SurfaceCheckbox() || SurfaceSwitch() => value == true ? wording.yes : wording.no,
      SurfaceSelect(:final options) => chosen(options, [value as String]),
      SurfaceMultiSelect(:final options) || SurfaceChecklist(:final options) => chosen(options, value as List<String>),
      SurfaceSlider() => '$value',
      _ => quoteSurfaceText(value),
    };
    lines.add('- ${quoteSurfaceText(label)}: $shown');
  }

  return _compose(
    title: title,
    surfaceId: surfaceId,
    revision: revision,
    toolCallId: toolCallId,
    intent: intent,
    values: values,
    lines: lines,
    wording: wording,
    latestRevision: latestRevision,
  );
}

/// Builds the message of a custom visual's [proposal]: its words are quoted as the visual's, never as PiFrame's.
SurfaceSubmission composeProposalSubmission({
  required String title,
  required String surfaceId,
  required int revision,
  required String toolCallId,
  required VisualProposal proposal,
  required SubmissionWording wording,
  int? latestRevision,
}) => _compose(
  title: title,
  surfaceId: surfaceId,
  revision: revision,
  toolCallId: toolCallId,
  intent: proposal.message,
  values: proposal.values,
  lines: [
    for (final MapEntry(:key, :value) in proposal.values.entries)
      '- ${quoteSurfaceText(key)}: ${quoteSurfaceText(value)}',
  ],
  wording: wording,
  latestRevision: latestRevision,
);

/// The most of a visual's own error text that a request to fix it carries.
const maxFixErrorLength = 300;

/// The visual's own words, which are untrusted: one line, nothing hidden, nothing that looks like a path, an address
/// or a secret, as the daemon cleans them for an automatic repair.
String cleanVisualErrorText(String text) {
  final cleaned = text
      .substring(0, min(text.length, 4 * 1024))
      .replaceAll(RegExp(r'[\s\p{C}]+', unicode: true), ' ')
      .replaceAll(RegExp(r'\b(?:file|https?|wss?|blob|data):\S+', caseSensitive: false), '[address]')
      .replaceAll(RegExp(r'(?:\b[a-z]:[\\/]|\\\\|(?<![\w.])/(?=[\w.-]+/))\S*', caseSensitive: false), '[path]')
      .replaceAll(RegExp(r'[\w+=-]{32,}'), '[token]')
      .trim();
  return String.fromCharCodes(cleaned.runes.take(maxFixErrorLength));
}

/// Builds the request to fix a visual that failed. PiFrame words it; [error] is quoted as the visual's own. Its
/// values stay within what the daemon accepts from a custom visual.
SurfaceSubmission composeFixSubmission({
  required String title,
  required String surfaceId,
  required int revision,
  required String toolCallId,
  required String problem,
  required String failure,
  required String? error,
  required String request,
  required String Function(String error) quoted,
  required SubmissionWording wording,
}) {
  final words = cleanVisualErrorText(error ?? '');
  return _compose(
    title: title,
    surfaceId: surfaceId,
    revision: revision,
    toolCallId: toolCallId,
    intent: request,
    values: {'problem': problem, if (words.isNotEmpty) 'error': words},
    lines: ['- PiFrame: $failure', if (words.isNotEmpty) '- ${quoted(quoteSurfaceText(words))}'],
    wording: wording,
    latestRevision: null,
  );
}

SurfaceSubmission _compose({
  required String title,
  required String surfaceId,
  required int revision,
  required String toolCallId,
  required String intent,
  required Map<String, Object> values,
  required List<String> lines,
  required SubmissionWording wording,
  required int? latestRevision,
}) {
  final data = <String, Object>{
    'surfaceId': surfaceId,
    'revision': revision,
    'toolCallId': toolCallId,
    'values': values,
  };
  final message = [
    wording.heading(quoteSurfaceText(title), surfaceId, revision),
    if (latestRevision != null && latestRevision > revision) wording.older(revision, latestRevision),
    '',
    wording.intent,
    for (final line in const LineSplitter().convert(intent)) '> ${plainSurfaceText(line)}',
    if (lines.isNotEmpty) ...['', wording.values, ...lines],
    '',
    '$_dataMarker${guardSurfaceJson(jsonEncode(data))}',
  ].join('\n');
  return (message: message, data: data);
}

/// Control, zero-width and direction-changing characters: the reader would not see what is sent.
final _hidden = RegExp(r'[\x00-\x1f\x7f-\x9f\u061c\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]');

/// One line of the surface's words for PiFrame to show: nothing invisible or reordering in it.
/// It also breaks up the start of an HTML comment, which the transcript reads as PiFrame's attachment list.
String plainSurfaceText(String line) => line.replaceAll(_hidden, ' ').replaceAll('<!--', '< !--');

/// The same protection for encoded JSON, keeping each value as it is once decoded.
String guardSurfaceJson(String json) => json
    .replaceAllMapped(_hidden, (match) => '\\u${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}')
    .replaceAll('<!--', r'<\u0021--');

/// A value of the surface or the reader as it is written into a message: quoted, with nothing hidden.
String quoteSurfaceText(Object? value) => guardSurfaceJson(jsonEncode(value));
