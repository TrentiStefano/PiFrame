import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../domain/session/surface_component_state.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/frame_search_field.dart';
import 'native_surface_view_state.dart';

/// A table's filter, sort, page, row selection and horizontal scroll, shared between views of one revision.
class SurfaceTableViewState extends SurfaceComponentState {
  String query = '';
  int? sortColumn;
  bool ascending = true;
  int page = 0;
  final selected = <String>{};
  double scrollOffset = 0;

  @override
  bool get isPristine => query.isEmpty && sortColumn == null && page == 0 && selected.isEmpty && scrollOffset == 0;

  @override
  SurfaceTableViewState copy() => SurfaceTableViewState()
    ..query = query
    ..sortColumn = sortColumn
    ..ascending = ascending
    ..page = page
    ..selected.addAll(selected)
    ..scrollOffset = scrollOffset;
}

class NativeSurfaceTable extends ConsumerStatefulWidget {
  const NativeSurfaceTable({super.key, required this.table, required this.view});

  final SurfaceTable table;
  final NativeSurfaceViewState view;

  @override
  ConsumerState<NativeSurfaceTable> createState() => _NativeSurfaceTableState();
}

class _NativeSurfaceTableState extends ConsumerState<NativeSurfaceTable> {
  static const _pageSize = 8;
  late final ScrollController _horizontal = ScrollController(initialScrollOffset: _state.scrollOffset)
    ..addListener(() => _state.scrollOffset = _horizontal.offset);
  late final _filter = TextEditingController(text: _state.query);

  SurfaceTableViewState get _state => widget.view.component(widget.table.id, SurfaceTableViewState.new);

  @override
  void dispose() {
    _horizontal.dispose();
    _filter.dispose();
    super.dispose();
  }

  Object? _cell(SurfaceTableRow row, int column) => column < row.cells.length ? row.cells[column] : null;

  String _format(Object? value, AppStrings strings) => switch (value) {
    null => '—',
    true => strings.surfaceTableYes,
    false => strings.surfaceTableNo,
    num() when value == value.roundToDouble() => MaterialLocalizations.of(context).formatDecimal(value.toInt()),
    _ => value.toString(),
  };

  List<SurfaceTableRow> _visibleRows(AppStrings strings) {
    final query = _state.query.trim().toLowerCase();
    final rows = [
      for (final (index, row) in widget.table.rows.indexed)
        if (query.isEmpty ||
            row.cells.whereType<Object>().any((value) => _format(value, strings).toLowerCase().contains(query)))
          (index, row),
    ];
    if (_state.sortColumn case final column?) {
      rows.sort((a, b) {
        final left = _cell(a.$2, column);
        final right = _cell(b.$2, column);
        // Missing cells stay last in either direction. Ties keep their source order.
        if (left == null && right != null) return 1;
        if (left != null && right == null) return -1;
        final order = switch ((left, right)) {
          (num x, num y) => x.compareTo(y),
          (bool x, bool y) => (x ? 1 : 0).compareTo(y ? 1 : 0),
          (String x, String y) => x.toLowerCase().compareTo(y.toLowerCase()),
          _ => 0,
        };
        return order == 0 ? a.$1.compareTo(b.$1) : (_state.ascending ? order : -order);
      });
    }
    return [for (final (_, row) in rows) row];
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final state = _state;
    // A revision can drop rows and columns that were selected or sorted.
    final ids = widget.table.rows.map((row) => row.id).toSet();
    state.selected.removeWhere((id) => !ids.contains(id));
    if ((state.sortColumn ?? -1) >= widget.table.columns.length) state.sortColumn = null;
    // Another view of this revision may have changed the filter.
    if (_filter.text != state.query) _filter.text = state.query;
    final rows = _visibleRows(strings);
    final pages = (rows.length / _pageSize).ceil();
    final page = pages == 0 ? 0 : state.page.clamp(0, pages - 1);
    final pageRows = rows.skip(page * _pageSize).take(_pageSize);
    final summaries = <String>[
      for (final (index, column) in widget.table.columns.indexed)
        if (column.total)
          strings.surfaceTableTotal(
            column.label,
            _format(rows.map((row) => _cell(row, index)).whereType<num>().fold<num>(0, (a, b) => a + b), strings),
          ),
    ];
    final hasData = widget.table.rows.isNotEmpty;
    final table = widget.table;
    return Column(
      spacing: FrameSpace.x2,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasData)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: FrameSpace.x12 * 6),
              child: FrameSearchField(
                keyPrefix: 'surface-table-${table.id}-filter',
                strings: strings,
                controller: _filter,
                hintText: strings.surfaceTableFilter,
                onChanged: (value) => widget.view.change(() {
                  state.query = value;
                  state.page = 0;
                }),
              ),
            ),
          ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: FrameSpace.x2),
            child: Text(
              hasData ? strings.surfaceTableNoMatches : strings.surfaceTableEmpty,
              style: text.body.copyWith(color: tokens.textSecondary),
            ),
          )
        else
          _buildTable(context, strings, pageRows),
        if (hasData)
          Semantics(
            liveRegion: true,
            child: Wrap(
              spacing: FrameSpace.x4,
              runSpacing: FrameSpace.x1,
              children: [
                Text(
                  strings.surfaceTableRows(rows.length, table.rows.length),
                  style: text.label.copyWith(color: tokens.textSecondary),
                ),
                if (state.selected.isNotEmpty)
                  Text(
                    strings.surfaceTableSelected(state.selected.length),
                    style: text.label.copyWith(color: tokens.accent),
                  ),
                for (final summary in summaries) Text(summary, style: text.label.copyWith(color: tokens.textPrimary)),
              ],
            ),
          ),
        if (pages > 1)
          Wrap(
            spacing: FrameSpace.x2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FrameIconAction(
                icon: FrameIcons.chevronLeft,
                tooltip: strings.surfaceTablePrevious,
                onPressed: page == 0 ? null : () => widget.view.change(() => state.page = page - 1),
              ),
              Text(strings.surfaceTablePage(page + 1, pages), style: text.label.copyWith(color: tokens.textSecondary)),
              FrameIconAction(
                icon: FrameIcons.chevronRight,
                tooltip: strings.surfaceTableNext,
                onPressed: page == pages - 1 ? null : () => widget.view.change(() => state.page = page + 1),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildTable(BuildContext context, AppStrings strings, Iterable<SurfaceTableRow> rows) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final fontSize = text.body.fontSize!;
    final scale = MediaQuery.textScalerOf(context).scale(fontSize) / fontSize;
    final table = widget.table;
    return LayoutBuilder(
      builder: (context, constraints) {
        final widths = [for (final column in table.columns) FrameSpace.x12 * (column.kind == 'text' ? 3 : 2) * scale];
        final selectionWidth = FrameSpace.x12 * scale;
        final contentWidth = widths.fold(selectionWidth, (sum, width) => sum + width);
        final extra = ((constraints.maxWidth - contentWidth) / widths.length).clamp(0.0, double.infinity);
        final horizontalScroll = contentWidth > constraints.maxWidth;
        return Scrollbar(
          controller: _horizontal,
          thumbVisibility: horizontalScroll,
          child: SingleChildScrollView(
            key: ValueKey('surface-table-${table.id}-scroll'),
            controller: _horizontal,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.only(bottom: horizontalScroll ? FrameSpace.x2 : 0),
            child: Material(
              color: tokens.surface,
              child: DividerTheme(
                data: DividerThemeData(color: tokens.border),
                child: DataTable(
                  sortColumnIndex: _state.sortColumn == null ? null : _state.sortColumn! + 1,
                  sortAscending: _state.ascending,
                  showCheckboxColumn: false,
                  dataRowMinHeight: FrameSize.rowForm,
                  dataRowMaxHeight: double.infinity,
                  headingRowHeight: FrameSize.rowForm * scale,
                  horizontalMargin: FrameSpace.x2,
                  columnSpacing: FrameSpace.x2,
                  headingRowColor: WidgetStatePropertyAll(tokens.surfaceElevated),
                  headingTextStyle: text.label.copyWith(color: tokens.textPrimary),
                  dataTextStyle: text.body.copyWith(color: tokens.textPrimary),
                  columns: [
                    DataColumn(label: const SizedBox.shrink(), columnWidth: FixedColumnWidth(selectionWidth)),
                    for (final (index, column) in table.columns.indexed)
                      DataColumn(
                        label: Expanded(child: Text(column.label, maxLines: 2, overflow: TextOverflow.ellipsis)),
                        tooltip: column.label,
                        columnWidth: FixedColumnWidth(widths[index] + extra),
                        numeric: column.kind == 'number',
                        onSort: (_, ascending) => widget.view.change(() {
                          _state.sortColumn = index;
                          _state.ascending = ascending;
                          _state.page = 0;
                        }),
                      ),
                  ],
                  rows: [
                    for (final row in rows)
                      DataRow(
                        key: ValueKey(row.id),
                        selected: _state.selected.contains(row.id),
                        color: _state.selected.contains(row.id) ? WidgetStatePropertyAll(tokens.surfaceElevated) : null,
                        cells: [
                          DataCell(
                            Checkbox(
                              key: ValueKey('surface-table-${table.id}-select-${row.id}'),
                              semanticLabel: strings.surfaceTableSelectRow(
                                row.cells.whereType<String>().firstOrNull ?? row.id,
                              ),
                              activeColor: tokens.accent,
                              value: _state.selected.contains(row.id),
                              onChanged: (checked) => widget.view.change(() {
                                if (checked ?? false) {
                                  _state.selected.add(row.id);
                                } else {
                                  _state.selected.remove(row.id);
                                }
                              }),
                            ),
                          ),
                          for (var index = 0; index < table.columns.length; index++)
                            DataCell(
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: FrameSpace.x1),
                                child: Text(_format(_cell(row, index), strings)),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
