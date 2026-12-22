import 'dart:convert';

import 'package:pi_frame_protocol/pi_frame_protocol.dart';

/// PiFrame's own words in a submission, in the app's language.
typedef SubmissionWording = ({
  String Function(String title, String surfaceId, int revision) heading,
  String intent,
  String values,
  String yes,
  String no,
  String none,
});

/// The message a form sends to Pi and the structured values it carries.
typedef SurfaceSubmission = ({String message, Map<String, Object> data});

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
}) {
  final values = <String, Object>{};
  final lines = <String>[];

  void add(String id, String label, Object value, [String? shown]) {
    values[id] = value;
    lines.add('- ${_quote(label)}: ${shown ?? _quote(value)}');
  }

  String chosen(List<SurfaceOption> options, Iterable<String> selected) => selected.isEmpty
      ? wording.none
      : [for (final value in selected) _quote(options.firstWhere((option) => option.value == value).label)].join(', ');

  String yesNo(Object value) => value == true ? wording.yes : wording.no;

  for (final component in components) {
    switch (component) {
      case SurfaceTextField(:final id, :final label, :final value, disabled: false):
        add(id, label, valueOf(id, value));
      case SurfaceCheckbox(:final id, :final label, :final value, disabled: false):
        final checked = valueOf(id, value);
        add(id, label, checked, yesNo(checked));
      case SurfaceSwitch(:final id, :final label, :final value, disabled: false):
        final on = valueOf(id, value);
        add(id, label, on, yesNo(on));
      case SurfaceSelect(:final id, :final label, :final value, :final options, disabled: false):
        final selected = valueOf(id, value) as String;
        add(id, label, selected, chosen(options, [selected]));
      case SurfaceMultiSelect(:final id, :final label, :final value, :final options, disabled: false):
        final selected = valueOf(id, value) as List<String>;
        add(id, label, selected, chosen(options, selected));
      case SurfaceChecklist(:final id, :final label, :final value, :final options, disabled: false):
        final ticked = valueOf(id, value) as List<String>;
        add(id, label, ticked, chosen(options, ticked));
      case SurfaceSlider(:final id, :final label, :final value, disabled: false):
        final number = valueOf(id, value);
        add(id, label, number, '$number');
      case SurfaceDatePicker(:final id, :final label, :final value, disabled: false):
        add(id, label, valueOf(id, value));
      case SurfaceTimePicker(:final id, :final label, :final value, disabled: false):
        add(id, label, valueOf(id, value));
      default:
        break;
    }
  }

  final data = <String, Object>{
    'surfaceId': surfaceId,
    'revision': revision,
    'toolCallId': toolCallId,
    'values': values,
  };
  final message = [
    wording.heading(_quote(title), surfaceId, revision),
    '',
    wording.intent,
    for (final line in const LineSplitter().convert(intent)) '> ${_plain(line)}',
    if (lines.isNotEmpty) ...['', wording.values, ...lines],
    '',
    'PiFrame data: ${_guard(jsonEncode(data))}',
  ].join('\n');
  return (message: message, data: data);
}

/// Control, zero-width and direction-changing characters: the reader would not see what is sent.
final _hidden = RegExp(r'[\x00-\x1f\x7f-\x9f\u061c\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]');

/// Also breaks up the start of an HTML comment, which the transcript reads as PiFrame's attachment list.
String _plain(String line) => line.replaceAll(_hidden, ' ').replaceAll('<!--', '< !--');

/// The same protection for encoded JSON, keeping each value as it is once decoded.
String _guard(String json) => json
    .replaceAllMapped(_hidden, (match) => '\\u${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}')
    .replaceAll('<!--', r'<\u0021--');

String _quote(Object value) => _guard(jsonEncode(value));
