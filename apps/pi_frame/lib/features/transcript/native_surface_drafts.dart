import 'package:pi_frame_protocol/pi_frame_protocol.dart';

/// Unsent form edits, bound to component IDs inside one surface revision.
class NativeSurfaceDraft {
  NativeSurfaceDraft();

  /// Keeps the edits of an [earlier] revision that the new [components] can still hold.
  /// Every other field starts from its new initial value.
  NativeSurfaceDraft.carry(NativeSurfaceDraft? earlier, Map<String, SurfaceComponent> components) {
    for (final MapEntry(key: id, value: edit) in earlier?._edits.entries ?? const <MapEntry<String, _Edit>>[]) {
      final component = components[id];
      if (component != null && component.runtimeType == edit.kind && fits(component, edit.value)) _edits[id] = edit;
    }
  }

  final _edits = <String, _Edit>{};
  var showValidation = false;

  bool get isEmpty => _edits.isEmpty;

  T value<T extends Object>(String id, T initialValue) {
    final draft = _edits[id]?.value;
    return draft is T ? draft : initialValue;
  }

  void update(SurfaceComponent component, Object value) =>
      _edits[component.id] = (kind: component.runtimeType, value: value);

  bool isMissing(SurfaceTextField field) =>
      !field.disabled && field.required && value(field.id, field.value).trim().isEmpty;

  bool isTooLong(SurfaceTextField field) =>
      !field.disabled && value(field.id, field.value).runes.length > field.maxLength;

  bool isInvalid(SurfaceTextField field) => isMissing(field) || isTooLong(field);

  bool showsErrors(SurfaceTextField field) => showValidation || _edits.containsKey(field.id);

  void reset() {
    _edits.clear();
    showValidation = false;
  }

  /// Whether the field [component] can hold [value].
  static bool fits(SurfaceComponent component, Object value) => switch (component) {
    SurfaceTextField(:final maxLength, disabled: false) => value is String && value.runes.length <= maxLength,
    SurfaceSelect(:final options, disabled: false) => options.any((option) => option.value == value),
    SurfaceMultiSelect(:final options, disabled: false) || SurfaceChecklist(:final options, disabled: false) =>
      value is List<String> && value.every((selected) => options.any((option) => option.value == selected)),
    SurfaceSlider(:final min, :final max, disabled: false) => value is int && value >= min && value <= max,
    SurfaceCheckbox(disabled: false) ||
    SurfaceSwitch(disabled: false) ||
    SurfaceDatePicker(disabled: false) ||
    SurfaceTimePicker(disabled: false) => true,
    _ => false,
  };
}

typedef _Edit = ({Type kind, Object value});
