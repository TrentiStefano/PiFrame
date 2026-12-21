part 'surface.g.dart';

Never _invalid() => throw const FormatException('Invalid surface');

Map<String, dynamic> _object(Object? value, int size) =>
    value is Map<String, dynamic> && value.length == size ? value : _invalid();

T _literal<T>(Object? value, T expected) => value == expected ? expected : _invalid();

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
