import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_protocol/pi_frame_protocol.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../ui/frame_icon_action.dart';
import '../../ui/frame_search_field.dart';

class NativeSurfaceTable extends ConsumerStatefulWidget {
  const NativeSurfaceTable({super.key, required this.table});

  final SurfaceTable table;

  @override
  ConsumerState<NativeSurfaceTable> createState() => _NativeSurfaceTableState();
}

class _NativeSurfaceTableState extends ConsumerState<NativeSurfaceTable> {
  static const _pageSize = 8;
  final _selected = <String>{};
  final _horizontal = ScrollController();
  String _query = '';
  int? _sortColumn;
  bool _ascending = true;
  int _page = 0;

  @override
  void didUpdateWidget(NativeSurfaceTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.table, oldWidget.table)) {
      final currentIds = widget.table.rows.map((row) => row.id).toSet();
      _selected.removeWhere((id) => !currentIds.contains(id));
      if ((_sortColumn ?? -1) >= widget.table.columns.length) _sortColumn = null;
    }
  }

  @override
  void dispose() {
    _horizontal.dispose();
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
    final rows = [
      for (final (index, row) in widget.table.rows.indexed)
        if (_query.isEmpty ||
            row.cells.whereType<Object>().any((value) => _format(value, strings).toLowerCase().contains(_query)))
          (index, row),
    ];
    if (_sortColumn case final column?) {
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
        return order == 0 ? a.$1.compareTo(b.$1) : (_ascending ? order : -order);
      });
    }
    return [for (final (_, row) in rows) row];
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final rows = _visibleRows(strings);
    final pages = (rows.length / _pageSize).ceil();
    final page = pages == 0 ? 0 : _page.clamp(0, pages - 1);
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
                hintText: strings.surfaceTableFilter,
                onChanged: (value) => setState(() {
                  _query = value.trim().toLowerCase();
                  _page = 0;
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
                if (_selected.isNotEmpty)
                  Text(
                    strings.surfaceTableSelected(_selected.length),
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
                onPressed: page == 0 ? null : () => setState(() => _page = page - 1),
              ),
              Text(strings.surfaceTablePage(page + 1, pages), style: text.label.copyWith(color: tokens.textSecondary)),
              FrameIconAction(
                icon: FrameIcons.chevronRight,
                tooltip: strings.surfaceTableNext,
                onPressed: page == pages - 1 ? null : () => setState(() => _page = page + 1),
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
                  sortColumnIndex: _sortColumn == null ? null : _sortColumn! + 1,
                  sortAscending: _ascending,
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
                        onSort: (_, ascending) => setState(() {
                          _sortColumn = index;
                          _ascending = ascending;
                          _page = 0;
                        }),
                      ),
                  ],
                  rows: [
                    for (final row in rows)
                      DataRow(
                        key: ValueKey(row.id),
                        selected: _selected.contains(row.id),
                        color: _selected.contains(row.id) ? WidgetStatePropertyAll(tokens.surfaceElevated) : null,
                        cells: [
                          DataCell(
                            Checkbox(
                              key: ValueKey('surface-table-${table.id}-select-${row.id}'),
                              semanticLabel: strings.surfaceTableSelectRow(
                                row.cells.whereType<String>().firstOrNull ?? row.id,
                              ),
                              activeColor: tokens.accent,
                              value: _selected.contains(row.id),
                              onChanged: (checked) => setState(() {
                                if (checked ?? false) {
                                  _selected.add(row.id);
                                } else {
                                  _selected.remove(row.id);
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
