import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pi_frame_theme/pi_frame_theme.dart';

import '../../data/daemon/daemon_providers.dart';
import '../../data/daemon/pcp_client.dart';
import '../../data/daemon/remote_mode_provider.dart';
import '../../data/language/language_settings.dart';
import '../../data/language/strings_transcript.dart';
import '../../data/surfaces/surface_source_drafts.dart';
import '../../domain/session/generated_surface.dart';
import '../../domain/session/side_session.dart';
import '../../domain/session/surface_edit.dart';
import '../../ui/code/code_editor_controller.dart';
import '../../ui/frame_snack_bar.dart';
import 'native_surface_content.dart';
import 'native_surface_review.dart';
import 'native_surface_submit.dart';
import 'native_surface_view_state.dart';
import 'native_surface_visual.dart';
import 'surface_discard_dialog.dart';

/// How long typing rests before the edit is checked.
const _checkDelay = Duration(seconds: 1);

/// A larger text is edited without highlighting.
const _highlightedLength = 100000;

const _editorLines = 12;

/// The Preview and Source of one edit, in the expanded view. Nothing leaves this client until the reader saves the
/// edit or confirms sending it; a preview never submits, proposes or reports anything.
class SurfaceSourceView extends ConsumerStatefulWidget {
  const SurfaceSourceView({
    super.key,
    required this.sessionId,
    required this.draft,
    required this.latest,
    required this.onSaved,
  });

  final String sessionId;
  final SurfaceSourceDraft draft;

  /// The newest revision of the surface the view knows of.
  final GeneratedSurface latest;

  /// The edit became a revision: the view goes back to following the latest.
  final VoidCallback onSaved;

  @override
  ConsumerState<SurfaceSourceView> createState() => _SurfaceSourceViewState();
}

class _SurfaceSourceViewState extends ConsumerState<SurfaceSourceView> {
  late final CodeEditorController _source;
  CodeEditorController? _data;
  Timer? _timer;
  var _check = 0;

  /// The preview drawn for the last valid edit, with a view state of its own.
  Map<String, dynamic>? _previewOf;
  GeneratedSurface? _preview;
  var _previewView = NativeSurfaceViewState();
  var _previews = 0;

  SurfaceSourceDraft get _draft => widget.draft;
  SurfaceSourceDrafts get _drafts => ref.read(surfaceSourceDraftsProvider);

  @override
  void initState() {
    super.initState();
    final tokens = FrameTokens.dark;
    _source = CodeEditorController(text: _draft.texts.source, tokens: tokens);
    if (_draft.texts.data case final data?) _data = CodeEditorController(text: data, tokens: tokens);
    // A view opened again checks what was typed before it was left.
    if (_draft.checked != _draft.texts) _later();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _source.dispose();
    _data?.dispose();
    super.dispose();
  }

  void _later() {
    _timer?.cancel();
    _timer = Timer(_checkDelay, () => unawaited(_validate()));
  }

  void _typed() {
    _check++;
    _drafts.change(() {
      _draft.texts = (source: _source.text, data: _data?.text);
      _draft.failure = null;
    });
    _later();
  }

  /// Checks the texts by the rules a published definition has. False when they do not pass, or changed meanwhile.
  Future<bool> _validate() async {
    _timer?.cancel();
    final check = ++_check;
    final texts = _draft.texts;
    final drafts = _drafts;
    final client = ref.read(pcpClientProvider);
    final uncheckable = ref.read(appStringsProvider).surfaceSourceUncheckable;
    var (:definition, :problem) = composeSurfaceDefinition(_draft.baseDefinition, texts);
    // The saved source is published already.
    if (problem == null && texts != _draft.saved) {
      try {
        final refused = client == null ? uncheckable : await client.validateSurface(definition!);
        if (refused != null) problem = SurfaceRuleProblem(refused);
      } catch (_) {
        problem = SurfaceRuleProblem(uncheckable);
      }
    }
    if (problem == null && draftSurface(definition!, revision: _draft.baseRevision, key: 'check') == null) {
      problem = const SurfaceUndrawable();
    }
    if (!mounted || check != _check || texts != _draft.texts) return false;
    drafts.change(() {
      _draft.checked = texts;
      _draft.problem = problem;
      if (problem == null && texts != _draft.saved) _draft.valid = definition!;
      if (texts == _draft.saved) _draft.valid = _draft.baseDefinition;
    });
    return problem == null;
  }

  void _show({required bool preview}) {
    _drafts.change(() => _draft.preview = preview);
    if (preview && _draft.checked != _draft.texts) unawaited(_validate());
  }

  Future<void> _reset() async {
    if (_draft.dirty && !await confirmDiscardSurfaceEdit(context, ref)) return;
    if (!mounted) return;
    _timer?.cancel();
    _check++;
    _source.text = _draft.saved.source;
    _data?.text = _draft.saved.data!;
    _drafts.change(() {
      _draft
        ..texts = _draft.saved
        ..checked = _draft.saved
        ..valid = _draft.baseDefinition
        ..problem = null
        ..failure = null;
    });
  }

  /// Leaves the source view. An edit is kept.
  void _done() => _draft.dirty
      ? _drafts.change(() => _draft.open = false)
      : _drafts.remove(widget.sessionId, _draft.base.identity!);

  Future<void> _discard() async {
    if (!await confirmDiscardSurfaceEdit(context, ref) || !mounted) return;
    _drafts.remove(widget.sessionId, _draft.base.identity!);
  }

  Future<void> _save() async {
    if (_draft.saving || !await _validate() || !mounted) return;
    final strings = ref.read(appStringsProvider);
    final client = ref.read(pcpClientProvider);
    if (client == null) return;
    final drafts = _drafts;
    final draft = _draft;
    final rootContext = Navigator.of(context, rootNavigator: true).context;
    final onSaved = widget.onSaved;
    drafts.change(() {
      draft.saving = true;
      draft.failure = null;
    });
    try {
      final response = await client.saveSurface(
        widget.sessionId,
        surfaceId: draft.base.surfaceId!,
        baseRevision: draft.baseRevision,
        definition: draft.valid,
      );
      final data = response['data'] as Map<String, dynamic>? ?? response;
      drafts.remove(widget.sessionId, draft.base.identity!);
      onSaved();
      if (rootContext.mounted) {
        FrameSnackBar.show(rootContext, message: strings.surfaceSourceSaved((data['revision'] as num).toInt()));
      }
    } catch (error) {
      final conflict = error is PcpException ? error.detailsMap['surfaceConflict'] : null;
      drafts.change(() {
        draft.saving = false;
        if (conflict case {'latestRevision': final num latest}) {
          draft.conflict = latest.toInt();
        } else {
          draft.failure = strings.surfaceSourceSaveFailed(error);
        }
      });
    }
  }

  String _message() {
    final strings = ref.read(appStringsProvider);
    return composeSurfaceEditMessage(
      heading: strings.surfaceSourceMessageHeading(_draft.base.title, _draft.base.surfaceId!, _draft.baseRevision),
      programLabel: strings.surfaceSourceProgram,
      dataLabel: strings.surfaceSourceData,
      texts: _draft.texts,
    );
  }

  Future<void> _send() async {
    final message = _message();
    if (utf8.encode(message).length > maxSurfaceEditMessageBytes) return;
    await sendSurfaceEdit(context, ref, sessionId: widget.sessionId, message: message);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    final strings = ref.watch(appStringsProvider);
    ref.watch(surfaceSourceDraftsProvider);
    final (readOnly, busy) = ref.watch(
      sessionStateFamily(widget.sessionId).select((state) => (state.readOnly, state.isRunActive)),
    );
    final viewOnly = !ref.watch(remoteModeProvider).canControl;
    // A side conversation reads the session and changes nothing of it.
    final writable = !readOnly && !viewOnly && !isSideSession(widget.sessionId);
    final latest = max(widget.latest.revision!, _draft.conflict ?? 0);
    final outdated = latest > _draft.baseRevision;
    final checked = _draft.checked == _draft.texts;
    final invalid = checked && _draft.problem != null;
    final dirty = _draft.dirty;
    final canSave = writable && !busy && dirty && !_draft.saving && !invalid;
    final length = _draft.texts.source.length + (_draft.texts.data?.length ?? 0);
    final sendTooLarge =
        dirty && (length > maxSurfaceEditMessageBytes || utf8.encode(_message()).length > maxSurfaceEditMessageBytes);
    final muted = text.label.copyWith(color: tokens.textMuted);

    Widget note(String value, {Color? color, Key? key}) => Semantics(
      container: true,
      liveRegion: true,
      child: Text(
        value,
        key: key,
        style: text.body.copyWith(color: color ?? tokens.textSecondary),
      ),
    );

    return Column(
      key: const ValueKey('surface-source'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FrameSpace.x3,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: FrameSpace.x2,
          runSpacing: FrameSpace.x2,
          children: [
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text(strings.surfaceSourceTab, key: const ValueKey('surface-source-tab')),
                ),
                ButtonSegment(
                  value: true,
                  label: Text(strings.surfacePreviewTab, key: const ValueKey('surface-preview-tab')),
                ),
              ],
              selected: {_draft.preview},
              showSelectedIcon: false,
              onSelectionChanged: (selection) => _show(preview: selection.single),
            ),
            TextButton(
              key: const ValueKey('surface-source-done'),
              onPressed: _done,
              child: Text(strings.surfaceSourceDone),
            ),
          ],
        ),
        Text(strings.surfaceSourceBase(_draft.base.revision!, dirty), style: muted),
        // Above the source, which can be far longer than the view.
        if (_draft.failure case final failure?) note(failure, color: tokens.danger),
        if (!writable)
          note(viewOnly ? strings.surfaceSourceViewOnly : strings.surfaceSourceReadOnly)
        else if (busy && dirty)
          note(strings.surfaceSourceBusy),
        Wrap(
          alignment: WrapAlignment.start,
          spacing: FrameSpace.x2,
          runSpacing: FrameSpace.x2,
          children: [
            TextButton(
              key: const ValueKey('surface-source-reset'),
              onPressed: dirty ? () => unawaited(_reset()) : null,
              child: Text(strings.surfaceSourceReset),
            ),
            if (writable) ...[
              TextButton(
                key: const ValueKey('surface-source-send'),
                onPressed: dirty && !sendTooLarge ? () => unawaited(_send()) : null,
                child: Text(strings.surfaceSourceSend),
              ),
              FilledButton(
                key: const ValueKey('surface-source-save'),
                onPressed: canSave && !outdated ? () => unawaited(_save()) : null,
                child: Text(strings.surfaceSourceSave),
              ),
            ],
          ],
        ),
        if (writable)
          Text(
            sendTooLarge
                ? strings.surfaceSourceSendTooLarge(maxSurfaceEditMessageBytes ~/ 1024)
                : strings.surfaceSourceSendLimit(maxSurfaceEditMessageBytes ~/ 1024),
            style: sendTooLarge ? muted.copyWith(color: tokens.warning) : muted,
          ),
        if (outdated)
          Column(
            key: const ValueKey('surface-source-conflict'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: FrameSpace.x2,
            children: [
              note(strings.surfaceSourceConflict(latest, _draft.baseRevision), color: tokens.warning),
              Wrap(
                spacing: FrameSpace.x2,
                runSpacing: FrameSpace.x2,
                children: [
                  TextButton(
                    key: const ValueKey('surface-source-view-latest'),
                    onPressed: () => _drafts.change(() => _draft.open = false),
                    child: Text(strings.surfaceSourceViewLatest(latest)),
                  ),
                  TextButton(
                    key: const ValueKey('surface-source-discard-edit'),
                    onPressed: () => unawaited(_discard()),
                    child: Text(strings.surfaceSourceDiscardMine),
                  ),
                  if (writable && dirty)
                    FilledButton.tonal(
                      key: const ValueKey('surface-source-save-over'),
                      onPressed: busy || _draft.saving || invalid
                          ? null
                          : () {
                              _drafts.change(() {
                                _draft.baseRevision = latest;
                                _draft.conflict = null;
                              });
                              unawaited(_save());
                            },
                      child: Text(strings.surfaceSourceSaveOver(latest)),
                    ),
                ],
              ),
            ],
          ),
        if (_draft.problem case final problem? when checked)
          note(
            strings.surfaceSourceProblem(problem),
            color: tokens.danger,
            key: const ValueKey('surface-source-problem'),
          ),
        if (_draft.preview) ...[
          if (!checked || _draft.problem != null) Text(strings.surfacePreviewLastValid, style: muted),
          _buildPreview(tokens, text),
        ] else ...[
          if (_data == null)
            _editor(_source, strings.surfaceSourceDefinition, 'surface.json', 'surface-source-editor')
          else ...[
            _editor(
              _source,
              strings.surfaceSourceProgram,
              (_draft.baseDefinition['visual'] as Map)['kind'] == 'canvas' ? 'surface.js' : 'surface.html',
              'surface-source-editor',
            ),
            _editor(_data!, strings.surfaceSourceData, 'surface.json', 'surface-source-data'),
          ],
        ],
      ],
    );
  }

  Widget _editor(CodeEditorController controller, String label, String highlightAs, String key) {
    final tokens = context.tokens;
    final text = FrameText.of(context);
    controller
      ..tokens = tokens
      ..filePath = controller.text.length > _highlightedLength ? null : highlightAs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FrameSpace.x1,
      children: [
        Text(label, style: text.label.copyWith(color: tokens.textMuted)),
        Semantics(
          label: label,
          child: TextField(
            key: ValueKey(key),
            controller: controller,
            minLines: _editorLines,
            maxLines: null,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.multiline,
            style: text.monoBody.copyWith(color: tokens.textPrimary),
            onChanged: (_) => _typed(),
          ),
        ),
      ],
    );
  }

  Widget _buildPreview(FrameTokens tokens, FrameText text) {
    if (!identical(_previewOf, _draft.valid)) {
      _previewOf = _draft.valid;
      _previewView = NativeSurfaceViewState();
      _preview = draftSurface(_draft.valid, revision: _draft.baseRevision, key: 'preview-${++_previews}');
    }
    final preview = _preview;
    if (preview == null) return Text(ref.read(appStringsProvider).transcriptSurfaceUnsupported);
    return Column(
      key: const ValueKey('surface-preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FrameSpace.x2,
      children: [
        Text(preview.title, style: text.title.copyWith(color: tokens.textPrimary)),
        Text(preview.alternative, style: text.bodyLarge.copyWith(color: tokens.textSecondary)),
        if (preview.visual case final visual?)
          CustomVisual(
            key: ValueKey(preview.toolCallId),
            sessionId: widget.sessionId,
            surface: preview,
            visual: visual,
            view: _previewView,
            preview: true,
          )
        else
          NativeSurfaceContent(
            key: ValueKey(preview.toolCallId),
            components: preview.components,
            view: _previewView,
            expanded: true,
            onOpenFile: (path) => openSurfaceFile(context, ref, widget.sessionId, path),
          ),
      ],
    );
  }
}
