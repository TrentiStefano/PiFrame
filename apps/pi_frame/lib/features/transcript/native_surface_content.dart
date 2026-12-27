import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../ui/code/code_block.dart';
import '../../ui/frame_focus.dart';
import 'native_surface_chart.dart';
import 'native_surface_diagram.dart';
import 'native_surface_drafts.dart';
import 'native_surface_form.dart';
import 'native_surface_submit.dart' show submitIntent;
import 'native_surface_metric.dart';
import 'native_surface_review.dart';
import 'native_surface_table.dart';
import 'native_surface_timeline.dart';
import 'native_surface_view_state.dart';
import 'rich_content.dart';

/// The validated native component tree, drawn from the view state it shares with other views of its revision.
class NativeSurfaceContent extends StatefulWidget {
  const NativeSurfaceContent({
    super.key,
    required this.components,
    required this.view,
    required this.onOpenFile,
    this.onSubmit,
    this.offersSubmit = true,
    this.expanded = false,
  });

  /// In the expanded view, which gives a diagram more height.
  final bool expanded;
  final Map<String, SurfaceComponent> components;
  final NativeSurfaceViewState view;
  final ValueChanged<String>? onSubmit;

  /// False where nothing can ever be sent: submit buttons are left out.
  final bool offersSubmit;

  /// Asks to see a workspace file. Only a reader's own action calls it.
  final ValueChanged<String> onOpenFile;

  @override
  State<NativeSurfaceContent> createState() => _NativeSurfaceContentState();
}

class _NativeSurfaceContentState extends State<NativeSurfaceContent> {
  NativeSurfaceDraft get _draft => widget.view.draft;

  void _toggle(String id) => widget.view.change(() {
    final open = widget.view.openSections;
    if (!open.add(id)) open.remove(id);
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.view,
      builder: (context, _) => Column(
        spacing: FrameSpace.x2,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _render('root'),
          if (_draft.showValidation)
            NativeSurfaceFormStatus(
              valid: !widget.components.values.whereType<SurfaceTextField>().any(_draft.isInvalid),
            ),
        ],
      ),
    );
  }

  Widget _render(String id) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final node = widget.components[id]!;
    return switch (node) {
      SurfaceText(text: final value) => Text(value, style: text.bodyLarge.copyWith(color: tokens.textPrimary)),
      SurfaceColumn(:final children) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FrameSpace.x2,
        children: children.map(_render).toList(),
      ),
      SurfaceRow(:final children) || SurfaceButtonGroup(:final children) => Wrap(
        spacing: FrameSpace.x2,
        runSpacing: FrameSpace.x2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children.map(_render).toList(),
      ),
      SurfaceGrid(:final children) => _grid(children),
      SurfaceCard(:final child) => Container(
        padding: const EdgeInsets.all(FrameSpace.x3),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: Border.all(color: tokens.border),
        ),
        child: _render(child),
      ),
      SurfaceDivider() => Divider(height: 1, color: tokens.border),
      SurfaceTabs(:final tabs) => _tabs(id, tabs),
      SurfaceAccordion(:final items) => _accordion(items),
      SurfaceMarkdown(text: final markdown) => RichContent(text: markdown, openResources: false, selectable: false),
      SurfaceCodeBlock(:final code, :final language) => CodeBlock(code: code, language: language),
      SurfaceBadge(text: final label, :final tone) => _badge(label, tone),
      SurfaceIcon(:final name, :final label) => _icon(name, label),
      SurfaceImage(:final png, :final alt) => _SurfacePicture(png: png, alt: alt),
      SurfaceTextField() ||
      SurfaceCheckbox() ||
      SurfaceSwitch() ||
      SurfaceSelect() ||
      SurfaceMultiSelect() ||
      SurfaceSlider() ||
      SurfaceDatePicker() ||
      SurfaceTimePicker() ||
      SurfaceButton() => _formControl(node),
      SurfaceChart() ||
      SurfacePieChart() ||
      SurfaceScatterChart() => NativeSurfaceChart(key: ValueKey(id), chart: node, view: widget.view),
      SurfaceTable table => NativeSurfaceTable(key: ValueKey(id), table: table, view: widget.view),
      SurfaceFlowchart() || SurfaceMermaid() => NativeSurfaceDiagram(
        key: ValueKey(id),
        component: node,
        view: widget.view,
        expanded: widget.expanded,
      ),
      SurfaceTimeline timeline => NativeSurfaceTimeline(key: ValueKey(id), timeline: timeline),
      SurfaceFileTree tree => NativeSurfaceFileTree(key: ValueKey(id), tree: tree, view: widget.view),
      SurfaceFileReference reference => NativeSurfaceFileReference(
        key: ValueKey(id),
        reference: reference,
        onOpen: widget.onOpenFile,
      ),
      SurfaceDiff diff => NativeSurfaceDiff(key: ValueKey(id), diff: diff, view: widget.view),
      SurfaceChecklist checklist => NativeSurfaceChecklist(key: ValueKey(id), checklist: checklist, view: widget.view),
      SurfaceStatistic(:final label, :final value) => NativeSurfaceMetric(label: label, value: value),
      SurfaceProgress(:final label, :final value) => NativeSurfaceMetric(
        label: label,
        value: '${(value * 100).round()}%',
        progress: value.toDouble(),
      ),
      SurfaceDisclosure(:final label, :final child) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              key: ValueKey('surface-toggle-$id'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(label, style: text.bodyLarge.copyWith(color: tokens.textPrimary)),
              value: widget.view.openSections.contains(id),
              onChanged: (_) => _toggle(id),
            ),
          ),
          if (widget.view.openSections.contains(id)) _render(child),
        ],
      ),
    };
  }

  Widget _formControl(SurfaceComponent node) {
    if (!widget.offersSubmit && submitIntent(node) != null) return const SizedBox.shrink();
    return NativeSurfaceFormControl(
      key: ValueKey(node.id),
      component: node,
      draft: _draft,
      onChange: widget.view.change,
      onSubmit: widget.onSubmit,
    );
  }

  Widget _grid(List<String> children) => LayoutBuilder(
    builder: (context, constraints) {
      // Keep cells readable before adding columns, including at a larger text scale.
      const gap = FrameSpace.x2;
      const minimumCellWidth = FrameSpace.x12 * 4;
      final size = FrameText.of(context).bodyLarge.fontSize!;
      final scale = MediaQuery.textScalerOf(context).scale(size) / size;
      final count = ((constraints.maxWidth + gap) / (minimumCellWidth * scale + gap))
          .floor()
          .clamp(1, 4)
          .clamp(1, children.length);
      final width = (constraints.maxWidth - (count - 1) * gap) / count;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final child in children) SizedBox(width: width, child: _render(child))],
      );
    },
  );

  Widget _tabs(String id, List<SurfaceSection> tabs) {
    final tokens = context.tokens;
    final selected = tabs.firstWhere((tab) => tab.child == widget.view.selectedTabs[id], orElse: () => tabs.first);
    return Column(
      spacing: FrameSpace.x2,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          type: MaterialType.transparency,
          child: Wrap(
            spacing: FrameSpace.x2,
            runSpacing: FrameSpace.x1,
            children: [
              for (final tab in tabs)
                FrameFocusRing(
                  child: ChoiceChip(
                    key: ValueKey('surface-tab-${tab.child}'),
                    label: Text(tab.label),
                    labelStyle: FrameText.of(context).label.copyWith(color: tokens.textPrimary),
                    backgroundColor: tokens.surface,
                    selectedColor: tokens.surfaceElevated,
                    side: BorderSide(color: tab == selected ? tokens.accent : tokens.border),
                    selected: tab == selected,
                    showCheckmark: false,
                    onSelected: (_) => widget.view.change(() => widget.view.selectedTabs[id] = tab.child),
                  ),
                ),
            ],
          ),
        ),
        _render(selected.child),
      ],
    );
  }

  Widget _accordion(List<SurfaceSection> items) {
    final tokens = context.tokens;
    final radius = BorderRadius.circular(tokens.radiusSm);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, item) in items.indexed) ...[
          if (index > 0) Divider(height: 1, color: tokens.border),
          Semantics(
            button: true,
            expanded: widget.view.openSections.contains(item.child),
            child: FrameFocusRing(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: ValueKey('surface-section-${item.child}'),
                  borderRadius: radius,
                  onTap: () => _toggle(item.child),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: FrameSize.rowForm),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x2, vertical: FrameSpace.x1),
                      child: Row(
                        spacing: FrameSpace.x2,
                        children: [
                          Icon(
                            (widget.view.openSections.contains(item.child)
                                    ? FrameIcons.chevronDown
                                    : FrameIcons.chevronRight)
                                .regular,
                            size: FrameSize.iconSm,
                            color: tokens.textSecondary,
                          ),
                          Expanded(
                            child: Text(
                              item.label,
                              style: FrameText.of(context).label.copyWith(color: tokens.textPrimary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.view.openSections.contains(item.child))
            Padding(
              padding: const EdgeInsets.fromLTRB(FrameSpace.x2, 0, FrameSpace.x2, FrameSpace.x2),
              child: _render(item.child),
            ),
        ],
      ],
    );
  }

  Widget _badge(String label, String tone) {
    final tokens = context.tokens;
    final color = switch (tone) {
      'info' => tokens.info,
      'success' => tokens.success,
      'warning' => tokens.warning,
      'danger' => tokens.danger,
      _ => tokens.textSecondary,
    };
    return Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: Border.all(color: tokens.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FrameSpace.x2, vertical: FrameSpace.x1),
          child: Text(label, style: FrameText.of(context).label.copyWith(color: color)),
        ),
      ),
    );
  }

  Widget _icon(String name, String label) {
    final icon = switch (name) {
      'warning' => FrameIcons.warning,
      'check' => FrameIcons.check,
      'file' => FrameIcons.file,
      'folder' => FrameIcons.folder,
      'branch' => FrameIcons.gitBranch,
      _ => FrameIcons.info,
    };
    final tokens = context.tokens;
    return Wrap(
      spacing: FrameSpace.x1,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(icon.regular, color: tokens.textSecondary, size: FrameSize.icon),
        Text(label, style: FrameText.of(context).label.copyWith(color: tokens.textSecondary)),
      ],
    );
  }
}

class _SurfacePicture extends StatefulWidget {
  const _SurfacePicture({required this.png, required this.alt});
  final String png;
  final String alt;

  @override
  State<_SurfacePicture> createState() => _SurfacePictureState();
}

class _SurfacePictureState extends State<_SurfacePicture> {
  late Uint8List _bytes = base64Decode(widget.png);

  @override
  void didUpdateWidget(_SurfacePicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.png != oldWidget.png) _bytes = base64Decode(widget.png);
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    widthFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: FrameSpace.x12 * 4),
      child: Image.memory(
        _bytes,
        fit: BoxFit.scaleDown,
        semanticLabel: widget.alt,
        errorBuilder: (context, error, stackTrace) =>
            Text(widget.alt, style: FrameText.of(context).body.copyWith(color: context.tokens.textSecondary)),
      ),
    ),
  );
}
