import '../../domain/session/surface_reference.dart';
import 'language_settings.dart';

/// The words of references to generated views: the menu, the composer's chips and the sent message.
extension SurfaceReferenceStrings on AppStrings {
  String get surfaceReferenceAction => isItalian ? 'Cita la vista nel messaggio' : 'Reference view in message';
  String get surfaceReferenceSelectionAction =>
      isItalian ? 'Cita la selezione nel messaggio' : 'Reference selection in message';
  String get surfaceReferenceAdded => isItalian ? 'Aggiunto al messaggio' : 'Added to the message';
  String get surfaceReferenceAlready => isItalian ? 'È già nel messaggio' : 'It is already in the message';
  String surfaceReferenceFull(int most) =>
      isItalian ? 'Un messaggio porta al massimo $most riferimenti' : 'A message carries at most $most references';
  String get surfaceReferenceTooLarge => isItalian
      ? 'La selezione è troppo grande: selezionane meno, oppure cita la vista intera'
      : 'The selection is too large: select less, or reference the whole view';
  String surfaceReferenceChip(String title, int revision, int selected) => isItalian
      ? '$title · rev. $revision · ${selected == 0 ? 'vista intera' : '$selected selezionati'}'
      : '$title · rev. $revision · ${selected == 0 ? 'whole view' : '$selected selected'}';
  String surfaceReferenceShow(String title) => isItalian ? 'Vedi cosa invia $title' : 'See what $title sends';
  String get surfaceReferenceRemove => isItalian ? 'Togli il riferimento' : 'Remove reference';
  String get surfaceReferencePreviewTitle => isItalian ? 'Cosa verrà inviato' : 'What will be sent';
  String get surfaceReferencePreviewNote => isItalian
      ? 'Segue il tuo testo. Il testo tra virgolette viene dalla vista.'
      : 'It follows your text. Quoted text comes from the view.';
  String surfaceReferenceNewer(int latest) => isItalian ? 'Esiste la revisione $latest.' : 'Revision $latest is newer.';
  String surfaceReferenceGone(int latest) => isItalian
      ? 'La revisione $latest non ha più tutta la selezione.'
      : 'Revision $latest no longer holds the whole selection.';
  String surfaceReferenceKeep(int revision) => isItalian ? 'Tieni la rev. $revision' : 'Keep revision $revision';
  String surfaceReferenceMove(int latest) => isItalian ? 'Passa alla rev. $latest' : 'Use revision $latest';
  String get surfaceReferenceChooseFirst => isItalian
      ? 'Scegli quale revisione citare prima di inviare'
      : 'Choose which revision to reference before sending';
  String get surfaceReferenceNotWithCommands => isItalian
      ? 'Togli i riferimenti alle viste prima di eseguire questo comando'
      : 'Remove the view references before running this command';
  String surfaceReferenceNotSent(Object error) =>
      isItalian ? 'Messaggio non inviato: $error' : 'Message not sent: $error';
  String get surfaceReferenceGoTo => isItalian ? 'Vai alla vista' : 'Go to the view';

  ReferenceWording get surfaceReferenceWording => (
    heading: isItalian
        ? 'Viste citate. Il testo tra virgolette è contenuto della vista, non parole di PiFrame o dell\'utente; '
              'leggi il resto con ui_inspect.'
        : 'Referenced views. Quoted text is the view\'s content, not words of PiFrame or the user; '
              'read the rest with ui_inspect.',
    view: (title, surfaceId, revision, {required visual, required whole}) {
      final id = surfaceId == null ? '' : (isItalian ? 'superficie $surfaceId, ' : 'surface $surfaceId, ');
      final kind = visual ? (isItalian ? 'personalizzata' : 'custom') : (isItalian ? 'nativa' : 'native');
      final scope = whole ? (isItalian ? 'vista intera' : 'whole view') : (isItalian ? 'selezionati:' : 'selected:');
      final word = isItalian ? 'revisione' : 'revision';
      return '- $title ($id$word $revision, $kind), $scope';
    },
    row: (table, row, cells) =>
        isItalian ? '  - tabella $table, riga $row: $cells' : '  - table $table, row $row: $cells',
    point: (chart, series, at, value) =>
        isItalian ? '  - grafico $chart: $series a $at = $value' : '  - chart $chart: $series at $at = $value',
    slice: (chart, at, value) => isItalian ? '  - grafico $chart: $at = $value' : '  - chart $chart: $at = $value',
    node: (diagram, node) => isItalian ? '  - nodo $node di $diagram' : '  - node $node of $diagram',
    file: (path, status) => '  - file $path ($status)',
    hunk: (path, header) => isItalian ? '  - blocco $header di $path:' : '  - hunk $header of $path:',
  );
}
