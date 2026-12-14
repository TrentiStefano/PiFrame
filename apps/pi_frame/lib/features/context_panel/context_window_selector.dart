import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_composer.dart';
import '../../domain/session/context_pricing_helper.dart';
import '../../domain/session/agent_status.dart';
import 'context_size_label.dart';
import '../../ui/frame_anchored_menu.dart';
import '../../ui/frame_snack_bar.dart';

final customContextModeProvider = StateProvider.family<bool?, String>((ref, id) => null);
final contextPolicySavingProvider = StateProvider.family<bool, String>((ref, id) => false);

class ContextWindowSelector extends ConsumerStatefulWidget {
  final String sessionId;
  final Map<String, dynamic> model;
  final bool readOnly;
  final bool anchored;

  const ContextWindowSelector({
    super.key,
    required this.sessionId,
    required this.model,
    this.readOnly = false,
    this.anchored = false,
  });

  @override
  ConsumerState<ContextWindowSelector> createState() => _ContextWindowSelectorState();
}

class _ContextWindowSelectorState extends ConsumerState<ContextWindowSelector> {
  static const _custom = 'custom';
  static const _step = 50000;
  bool _pending = false;
  double? _draft;
  int _generation = 0;

  @override
  void didUpdateWidget(covariant ContextWindowSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionId != widget.sessionId ||
        oldWidget.model['provider'] != widget.model['provider'] ||
        oldWidget.model['id'] != widget.model['id']) {
      _generation++;
      _draft = null;
      _pending = false;
    }
  }

  Future<void> _save(int limit, {required bool custom}) async {
    if (_pending || ref.read(contextPolicySavingProvider(widget.sessionId))) {
      return;
    }
    final sessionId = widget.sessionId;
    final generation = _generation;
    final saving = ref.read(contextPolicySavingProvider(sessionId).notifier);
    final mode = ref.read(customContextModeProvider(sessionId).notifier);
    saving.state = true;
    setState(() => _pending = true);
    try {
      await ref.read(sessionStateFamily(sessionId).notifier).setContextWindow(limit);
      if (mode.mounted && generation == _generation) mode.state = custom;
      if (generation == _generation) _draft = null;
    } catch (error) {
      if (generation == _generation) _draft = null;
      if (mounted && generation == _generation) {
        final strings = ref.read(appStringsProvider);
        FrameSnackBar.show(context, message: strings.contextLimitNotApplied(error));
      }
    } finally {
      if (saving.mounted) saving.state = false;
      if (mounted && generation == _generation) {
        setState(() => _pending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = ref.watch(appStringsProvider);
    ref.listen<(String?, String?, String?)>(
      sessionStateFamily(widget.sessionId).select((s) => (s.currentModel, s.currentModelProvider, s.currentModelId)),
      (previous, next) {
        if (previous != next) {
          ref.read(customContextModeProvider(widget.sessionId).notifier).state = null;
        }
      },
    );
    final session = ref.watch(sessionStateFamily(widget.sessionId));
    final maximum = modelContextWindow(widget.model);
    final presets = getVariableContextSizes(widget.model);
    final override = session.contextWindowOverride;
    final explicitCustom = ref.watch(customContextModeProvider(widget.sessionId));
    final isCustom = explicitCustom == true || (override != null && !presets.contains(override));
    final activeSize = override ?? maximum;
    final sliderMaximum = maximum == null
        ? 0
        : (maximum < 100000 ? 0 : (maximum ~/ _step * _step).clamp(100000, 1000000));
    final sliderEnabled = sliderMaximum >= 100000;
    final disabled =
        widget.readOnly ||
        session.readOnly ||
        session.isStreaming ||
        const {AgentStatus.retrying, AgentStatus.compacting, AgentStatus.awaitingUser}.contains(session.agentStatus) ||
        _pending ||
        ref.watch(contextPolicySavingProvider(widget.sessionId)) ||
        maximum == null ||
        maximum <= 0;
    final selected = maximum == null
        ? null
        : isCustom
        ? _custom
        : presets.contains(activeSize)
        ? activeSize
        : null;
    final sliderValue =
        _draft ?? (activeSize ?? 100000).clamp(100000, sliderMaximum < 100000 ? 100000 : sliderMaximum).toDouble();

    final choices = <Object, String>{
      _custom: strings.contextWindowCustomOption,
      for (final size in presets)
        size: maximum == null
            ? formatTokens(size)
            : hasVariableContextPricing(widget.model)
            ? formatContextSize(size, maximum, strings)
            : '${formatTokens(size)} (Max)',
    };
    final hint = maximum == null ? strings.contextMaxNotAvailable : strings.contextSelectLimit;
    Future<void> select(Object? value) async {
      if (value == _custom && sliderEnabled) {
        final current = activeSize ?? 100000;
        final snapped = ((current / _step).round() * _step).clamp(100000, sliderMaximum);
        await _save(snapped, custom: true);
      } else if (value is int) {
        await _save(value, custom: false);
      }
    }

    const pickerKey = ValueKey('context-window-preset-dropdown');
    final style = FrameText.of(context).body.copyWith(color: tokens.textPrimary, fontFamily: tokens.uiFontFamily);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.anchored)
          TextButton(
            key: pickerKey,
            onPressed: disabled
                ? null
                : () async {
                    final choice = await showFrameMenu<Object>(
                      context: context,
                      name: strings.contextSelectLimit,
                      initialValue: selected,
                      entries: [
                        for (final entry in choices.entries)
                          FrameMenuItem<Object>.custom(
                            value: entry.key,
                            enabled: entry.key != _custom || sliderEnabled,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    entry.value,
                                    style: entry.key == _custom && !sliderEnabled
                                        ? style.copyWith(color: tokens.textMuted)
                                        : style,
                                  ),
                                ),
                                if (entry.key == selected)
                                  Icon(FrameIcons.check.regular, size: FrameSize.icon, color: tokens.accent),
                              ],
                            ),
                          ),
                      ],
                    );
                    if (mounted && choice != null) await select(choice);
                  },
            child: Row(
              children: [
                Expanded(child: Text(choices[selected] ?? hint, overflow: TextOverflow.ellipsis)),
                Icon(FrameIcons.chevronDown.regular, size: FrameSize.icon),
              ],
            ),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              border: Border.all(color: tokens.border),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<Object>(
                key: pickerKey,
                isExpanded: true,
                value: selected,
                hint: Text(hint, style: FrameText.of(context).label.copyWith(color: tokens.textMuted)),
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                dropdownColor: tokens.surfaceElevated,
                style: style,
                items: [
                  for (final entry in choices.entries)
                    DropdownMenuItem<Object>(
                      value: entry.key,
                      enabled: entry.key != _custom || sliderEnabled,
                      child: Text(entry.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: disabled ? null : select,
              ),
            ),
          ),
        if (isCustom && sliderEnabled) ...[
          const SizedBox(height: 6),
          Text(
            strings.contextMaxWindow,
            style: FrameText.of(context).label.copyWith(color: tokens.textSecondary, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            strings.contextTokensExact(formatTokens(sliderValue.round()), sliderValue.round()),
            style: FrameText.of(context).caption.copyWith(color: tokens.textSecondary),
          ),
          Slider(
            key: const ValueKey('context-window-custom-slider'),
            activeColor: tokens.accent,
            thumbColor: tokens.accent,
            inactiveColor: tokens.border,
            min: 100000,
            max: sliderMaximum.toDouble(),
            divisions: sliderMaximum > 100000 ? (sliderMaximum - 100000) ~/ _step : null,
            value: sliderValue,
            label: strings.contextTokensLabel(sliderValue.round()),
            semanticFormatterCallback: (value) => strings.contextTokensLabel(value.round()),
            onChanged: disabled || sliderMaximum == 100000 ? null : (value) => setState(() => _draft = value),
            onChangeEnd: disabled || sliderMaximum == 100000 ? null : (value) => _save(value.round(), custom: true),
          ),
          Text(
            strings.contextStep50k(formatTokens(sliderMaximum)),
            style: FrameText.of(context).caption.copyWith(color: tokens.textMuted),
          ),
        ],
      ],
    );
  }
}
