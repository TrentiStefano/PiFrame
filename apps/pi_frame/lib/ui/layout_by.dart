import 'package:flutter/widgets.dart';

/// Reuse the child while constraints change without changing the value it
/// depends on. A parent rebuild always gets a fresh builder and child.
/// Read inherited values in the parent or in child widgets, not in [select].
Widget layoutBy<T extends Object>({required T Function(BoxConstraints) select, required Widget Function(T) builder}) {
  T? previous;
  Widget? child;
  return LayoutBuilder(
    builder: (_, constraints) {
      final value = select(constraints);
      if (value != previous) {
        child = builder(value);
        previous = value;
      }
      return child!;
    },
  );
}
