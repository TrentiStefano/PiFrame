import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../ui/frame_focus.dart';
import 'native_surface_drafts.dart';

class NativeSurfaceFormStatus extends ConsumerWidget {
  const NativeSurfaceFormStatus({super.key, required this.valid});
  final bool valid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    return Semantics(
      liveRegion: true,
      child: Text(
        valid ? strings.surfaceFormValid : strings.surfaceFormInvalid,
        style: FrameText.of(context).label
            .copyWith(color: valid ? context.tokens.textSecondary : context.tokens.danger),
      ),
    );
  }
}

class NativeSurfaceFormControl extends ConsumerWidget {
  const NativeSurfaceFormControl({
    super.key,
    required this.component,
    required this.draft,
    required this.onChange,
    this.onSubmit,
  });

  final SurfaceComponent component;
  final NativeSurfaceDraft draft;
  final VoidCallback onChange;

  /// Asks to send the form with a submit button's intent; null where nothing can be sent.
  final ValueChanged<String>? onSubmit;

  void _update(Object value) {
    draft.update(component, value);
    onChange();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controlKey = ValueKey('surface-field-${component.id}');
    final strings = ref.watch(appStringsProvider);
    final control = switch (component) {
      final SurfaceTextField field => _SurfaceTextInput(
        // A new draft needs a new text controller; a reset or an edit in another view updates this one.
        key: ValueKey((identityHashCode(draft), field.value)),
        inputKey: controlKey,
        text: draft.value(field.id, field.value),
        enabled: !field.disabled,
        label: field.label,
        error: switch (field) {
          _ when !draft.showsErrors(field) => null,
          _ when draft.isMissing(field) => strings.surfaceFormRequired,
          _ when draft.isTooLong(field) => strings.surfaceFormLength(field.maxLength),
          _ => null,
        },
        onChanged: _update,
      ),
      SurfaceCheckbox(:final id, :final label, :final value, :final disabled) => CheckboxListTile(
        key: controlKey,
        title: Text(label),
        value: draft.value(id, value),
        onChanged: disabled ? null : (next) => _update(next!),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
      ),
      SurfaceSwitch(:final id, :final label, :final value, :final disabled) => SwitchListTile(
        key: controlKey,
        title: Text(label),
        value: draft.value(id, value),
        onChanged: disabled ? null : _update,
        contentPadding: EdgeInsets.zero,
      ),
      SurfaceSelect(:final id, :final label, :final value, :final options, :final disabled) => _options(
        context,
        label,
        Wrap(
          spacing: FrameSpace.x2,
          runSpacing: FrameSpace.x1,
          children: [
            for (final option in options)
              FrameFocusRing(
                child: ChoiceChip(
                  key: ValueKey('surface-option-$id-${option.value}'),
                  label: Text(option.label),
                  side: BorderSide(color: disabled ? context.tokens.border : context.tokens.inputBorder),
                  selected: draft.value(id, value) == option.value,
                  onSelected: disabled ? null : (_) => _update(option.value),
                ),
              ),
          ],
        ),
      ),
      SurfaceMultiSelect(:final id, :final label, :final value, :final options, :final disabled) => _options(
        context,
        label,
        Wrap(
          spacing: FrameSpace.x2,
          runSpacing: FrameSpace.x1,
          children: [
            for (final option in options)
              FrameFocusRing(
                child: FilterChip(
                  key: ValueKey('surface-option-$id-${option.value}'),
                  label: Text(option.label),
                  side: BorderSide(color: disabled ? context.tokens.border : context.tokens.inputBorder),
                  selected: draft.value(id, value).contains(option.value),
                  onSelected: disabled
                      ? null
                      : (selected) {
                          final values = draft.value(id, value).toSet();
                          if (selected) {
                            values.add(option.value);
                          } else {
                            values.remove(option.value);
                          }
                          _update(values.toList());
                        },
                ),
              ),
          ],
        ),
      ),
      SurfaceSlider(:final id, :final label, :final value, :final min, :final max, :final disabled) => _group(
        context,
        label,
        Row(
          children: [
            Expanded(
              child: Semantics(
                label: label,
                child: FrameFocusRing(
                  child: Slider(
                    key: controlKey,
                    value: draft.value(id, value).toDouble(),
                    min: min.toDouble(),
                    max: max.toDouble(),
                    divisions: max - min,
                    inactiveColor: context.tokens.inputBorder,
                    semanticFormatterCallback: (value) => value.round().toString(),
                    onChanged: disabled ? null : (value) => _update(value.round()),
                  ),
                ),
              ),
            ),
            Text(draft.value(id, value).toString()),
          ],
        ),
      ),
      final SurfaceDatePicker field => _date(context, controlKey, field),
      final SurfaceTimePicker field => _time(context, controlKey, field),
      SurfaceButton(:final label, action: SurfaceSubmit(:final intent), :final disabled) => FrameFocusRing(
        child: OutlinedButton.icon(
          key: controlKey,
          icon: Icon(FrameIcons.send.regular, size: FrameSize.iconSm),
          onPressed: disabled || onSubmit == null ? null : () => onSubmit!(intent),
          label: Text(label),
        ),
      ),
      SurfaceButton(:final label, :final action, :final disabled) => FrameFocusRing(
        child: OutlinedButton(
          key: controlKey,
          onPressed: disabled
              ? null
              : () {
                  if (action == 'reset') {
                    draft.reset();
                  } else {
                    draft.showValidation = true;
                  }
                  onChange();
                },
          child: Text(label),
        ),
      ),
      _ => throw ArgumentError.value(component, 'component', 'Expected a form control'),
    };
    return Material(type: MaterialType.transparency, child: control);
  }

  /// Options say what they are options of: a screen reader that lands on one hears the group.
  Widget _options(BuildContext context, String label, Widget child) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: _group(context, label, child, named: true),
  );

  Widget _group(BuildContext context, String label, Widget child, {bool named = false}) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: FrameSpace.x1,
    children: [
      ExcludeSemantics(
        excluding: named,
        child: Text(label, style: FrameText.of(context).label.copyWith(color: context.tokens.textSecondary)),
      ),
      child,
    ],
  );

  Widget _date(BuildContext context, Key key, SurfaceDatePicker field) {
    final value = DateTime.parse(draft.value(field.id, field.value));
    return _group(
      context,
      field.label,
      Semantics(
        label: field.label,
        child: FrameFocusRing(
          child: OutlinedButton(
            key: key,
            onPressed: field.disabled
                ? null
                : () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: value,
                      firstDate: DateTime(1900),
                      lastDate: DateTime(2100, 12, 31),
                    );
                    if (context.mounted && picked != null) {
                      _update(picked.toIso8601String().substring(0, 10));
                    }
                  },
            child: Text(MaterialLocalizations.of(context).formatCompactDate(value)),
          ),
        ),
      ),
    );
  }

  Widget _time(BuildContext context, Key key, SurfaceTimePicker field) {
    final parts = draft.value(field.id, field.value).split(':');
    final value = TimeOfDay(hour: int.parse(parts.first), minute: int.parse(parts.last));
    return _group(
      context,
      field.label,
      Semantics(
        label: field.label,
        child: FrameFocusRing(
          child: OutlinedButton(
            key: key,
            onPressed: field.disabled
                ? null
                : () async {
                    final picked = await showTimePicker(context: context, initialTime: value);
                    if (context.mounted && picked != null) {
                      _update('${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}');
                    }
                  },
            child: Text(value.format(context)),
          ),
        ),
      ),
    );
  }
}

/// A text field that follows the draft when another view of the same revision edits it.
class _SurfaceTextInput extends StatefulWidget {
  const _SurfaceTextInput({
    super.key,
    required this.inputKey,
    required this.text,
    required this.enabled,
    required this.label,
    required this.error,
    required this.onChanged,
  });

  final Key inputKey;
  final String text;
  final bool enabled;
  final String label;
  final String? error;
  final ValueChanged<String> onChanged;

  @override
  State<_SurfaceTextInput> createState() => _SurfaceTextInputState();
}

class _SurfaceTextInputState extends State<_SurfaceTextInput> {
  late final _controller = TextEditingController(text: widget.text);

  @override
  void didUpdateWidget(_SurfaceTextInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.text) _controller.text = widget.text;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    key: widget.inputKey,
    controller: _controller,
    enabled: widget.enabled,
    decoration: InputDecoration(labelText: widget.label),
    forceErrorText: widget.error,
    onChanged: widget.onChanged,
  );
}
