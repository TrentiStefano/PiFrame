import 'dart:collection';
import 'dart:convert';

const maxProposalLabelLength = 60;
const maxProposalMessageLength = 500;
const maxProposalMessageLines = 8;
const maxProposalValues = 16;
const maxProposalValueLength = 500;
const maxProposalListItemLength = 64;
const maxProposalValuesBytes = 2 * 1024;
const _maxNumber = 1e15;

/// What the running program of a custom visual asks to send to Pi. It is untrusted text: PiFrame shows it, and only
/// the user's press in PiFrame's own confirmation sends it.
final class VisualProposal {
  VisualProposal._(this.label, this.message, this.values) : _identity = jsonEncode([label, message, values]);

  /// Names the action in PiFrame's row. It is not sent.
  final String label;

  /// The request for Pi, in words.
  final String message;

  /// The structured values: texts, numbers, booleans and lists of texts.
  final Map<String, Object> values;

  final String _identity;

  /// The proposal of a decoded `propose` message, or null when any part of it is out of bounds.
  static VisualProposal? parse(Object? decoded) {
    if (decoded
        case {
          'type': 'propose',
          'label': final String label,
          'message': final String message,
          'values': final Map<String, dynamic> values,
        }
        when decoded.length == 4) {
      if (!_readable(label, maxProposalLabelLength) || label.contains('\n')) return null;
      if (!_readable(message, maxProposalMessageLength)) return null;
      if ('\n'.allMatches(message).length >= maxProposalMessageLines) return null;
      if (values.length > maxProposalValues) return null;
      final checked = <String, Object>{};
      for (final MapEntry(:key, :value) in values.entries) {
        final kept = _key.hasMatch(key) ? _value(value) : null;
        if (kept == null) return null;
        checked[key] = kept;
      }
      if (utf8.encode(jsonEncode(checked)).length > maxProposalValuesBytes) return null;
      return VisualProposal._(label, message, UnmodifiableMapView(checked));
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is VisualProposal && other._identity == _identity;

  @override
  int get hashCode => _identity.hashCode;
}

final _key = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{0,63}$');

/// Characters a reader would not see, or that reorder what is around them: controls but the line break, format and
/// direction characters, line and paragraph separators, private and unpaired code points, blank letters, and marks
/// stacked high enough to cover the next line.
final _unreadable = RegExp(
  r'[^\P{Cc}\n]|[\p{Cf}\p{Cs}\p{Co}\p{Cn}\p{Zl}\p{Zp}\u115F\u1160\u2800\u3164\uFFA0\u034F]|\p{M}{5}',
  unicode: true,
);

bool _readable(String text, int maxLength) =>
    text.trim().isNotEmpty && text.runes.length <= maxLength && !_unreadable.hasMatch(text);

Object? _value(Object? value) {
  bool text(Object? item, int maxLength) =>
      item is String && item.runes.length <= maxLength && !_unreadable.hasMatch(item);
  return switch (value) {
    bool() => value,
    num() when value.isFinite && value.abs() <= _maxNumber => value,
    String() when text(value, maxProposalValueLength) => value,
    List<Object?>()
        when value.length <= maxProposalValues && value.every((item) => text(item, maxProposalListItemLength)) =>
      List<String>.unmodifiable(value),
    _ => null,
  };
}
