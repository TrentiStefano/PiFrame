part 'surface.g.dart';
part 'visual.g.dart';

Never _invalid() => throw const FormatException('Invalid surface');

Map<String, dynamic> _object(Object? value, int size) =>
    value is Map<String, dynamic> && value.length == size ? value : _invalid();

int _present(Object? value, String key) => value is Map && value.containsKey(key) ? 1 : 0;

T _literal<T>(Object? value, T expected) => value == expected ? expected : _invalid();

Map<String, dynamic> _json(Object? value) => value is Map<String, dynamic> ? value : _invalid();

bool _boolean(Object? value) => value is bool ? value : _invalid();

num _number(Object? value, num? min, num? max, {bool integer = false}) {
  if (value is! num ||
      !value.isFinite ||
      (integer && value % 1 != 0) ||
      (min != null && value < min) ||
      (max != null && value > max)) {
    _invalid();
  }
  return value;
}

T _choice<T>(Object? value, List<T Function(Object?)> options) {
  for (final parse in options) {
    try {
      return parse(value);
    } on FormatException {
      continue;
    }
  }
  _invalid();
}

String _string(Object? value, int min, int max, String pattern) {
  if (value is! String ||
      value.length > max * 2 ||
      value.runes.length < min ||
      value.runes.length > max ||
      !RegExp(pattern).hasMatch(value)) {
    _invalid();
  }
  return value;
}

List<T> _list<T>(Object? value, int min, int max, T Function(Object?) parse) =>
    value is List<Object?> && value.length >= min && value.length <= max ? value.map(parse).toList() : _invalid();
