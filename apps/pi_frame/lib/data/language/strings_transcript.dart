import 'dart:convert';

import '../errors/user_facing_error_mapping.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/session/surface_edit.dart';
import '../../domain/session/surface_submission.dart';
import '../../domain/session/surface_visual.dart';
import 'language_settings.dart';

/// Extension on [AppStrings] providing localized strings for the transcript and tool timeline features.
extension TranscriptStrings on AppStrings {
  String get surfaceCopyImage => isItalian ? 'Copia immagine' : 'Copy image';
  String get surfaceCopySource => isItalian ? 'Copia sorgente' : 'Copy source';
  String surfaceSaveAs(String format) => isItalian ? 'Salva come $format' : 'Save as $format';
  String get surfaceExportDefinition => isItalian ? 'definizione salvata' : 'saved definition';
  String get surfaceExportAllRows => isItalian ? 'tutte le righe' : 'all rows';
  String get surfaceExportFiltered => isItalian ? 'filtrate' : 'filtered';
  String get surfaceExportSorted => isItalian ? 'ordinate' : 'sorted';
  String surfaceExportSelectedRows(int count) => isItalian
      ? (count == 1 ? '1 riga selezionata' : '$count righe selezionate')
      : (count == 1 ? '1 selected row' : '$count selected rows');
  String get surfaceExportAllValues => isItalian ? 'tutti i valori' : 'all values';
  String get surfaceExportSelectedValues => isItalian ? 'valori selezionati' : 'selected values';
  String get surfaceExportShownSeries => isItalian ? 'serie visibili' : 'shown series';
  String surfaceExportTable(int number, String columns) =>
      isItalian ? 'Tabella $number ($columns)' : 'Table $number ($columns)';
  String get surfaceExportVisual => isItalian ? 'Vista personalizzata' : 'Custom visual';
  String get surfaceExportImageCopied => isItalian ? 'Immagine copiata' : 'Image copied';
  String get surfaceExportSourceCopied => isItalian ? 'Sorgente copiato' : 'Source copied';
  String surfaceExportSaved(String name) => isItalian ? 'Salvato $name' : 'Saved $name';
  String surfaceExportSaveFailed(String name, String reason) =>
      isItalian ? 'Impossibile salvare $name: $reason' : 'Could not save $name: $reason';
  String surfaceExportCopyFailed(String reason) =>
      isItalian ? 'Impossibile copiare: $reason' : 'Could not copy: $reason';
  String get surfaceExportNoPicture =>
      isItalian ? 'non è stato possibile acquisire l\'immagine' : 'the picture could not be taken';
  String get surfaceExportNotLoaded =>
      isItalian ? 'non è stato possibile caricare la superficie' : 'the surface could not be loaded';
  String get surfaceExportLoading => isItalian ? 'Caricamento della superficie…' : 'Loading the surface…';
  String surfaceExportReady(String name) => isItalian ? '$name è pronto.' : '$name is ready.';
  String get surfaceExportSaveFile => isItalian ? 'Salva il file' : 'Save file';
  String get surfaceSaveHtml => isItalian ? 'Salva come HTML (esegue un programma)…' : 'Save as HTML (runs a program)…';
  String get surfaceHtmlTitle => isItalian ? 'Salvare un programma come HTML?' : 'Save a program as HTML?';
  String get surfaceHtmlSave => isItalian ? 'Salva HTML' : 'Save HTML';
  String get surfaceHtmlCancel => isItalian ? 'Annulla' : 'Cancel';
  String surfaceHtmlWarning(VisualKind kind, List<String> libraries) {
    final warning = isItalian
        ? 'Il file contiene un programma scritto dal modello, che viene eseguito quando apri il file, fuori dalla '
              'sandbox di PiFrame. Nel file non ci sono più le proposte di PiFrame, i cambi di tema e la riparazione.'
        : 'The file holds a program written by the model, which runs when the file is opened, outside PiFrame\'s '
              'sandbox. In the file there are no PiFrame proposals, theme changes or repair any more.';
    final network = switch (kind) {
      VisualKind.canvas =>
        isItalian
            ? 'Il file blocca le richieste di rete del programma.'
            : 'The file blocks the program\'s network requests.',
      VisualKind.document =>
        isItalian
            ? 'Il file blocca le richieste di rete, ma un browser non può bloccare tutto ciò che una pagina web può '
                  'aprire: WebRTC e le connessioni preparate in anticipo restano possibili. Salva solo programmi di cui '
                  'ti fidi.'
            : 'The file blocks network requests, but a browser cannot block everything a web page can open: WebRTC '
                  'and early connections stay possible. Save only programs you trust.',
    };
    final included = libraries.isEmpty
        ? ''
        : (isItalian ? '\n\nLibrerie incluse: ' : '\n\nIncluded libraries: ') + libraries.join(', ');
    return '$warning\n\n$network$included';
  }

  String get surfaceHtmlUnsupportedBrowser => isItalian
      ? 'Questo browser non può eseguire il programma: richiede OffscreenCanvas.'
      : 'This browser cannot run this program: it needs OffscreenCanvas.';
  String get surfaceHtmlFailed => isItalian ? 'Il programma si è fermato:' : 'The program stopped:';
  String get surfaceHtmlBlockedTitle =>
      isItalian ? 'Non si può salvare come HTML' : 'This visual cannot be saved as HTML';
  String surfaceHtmlBlocked(List<String> libraries) => isItalian
      ? '${libraries.join(', ')}: richiede un documento, e un programma canvas non ne ha. Il file non funzionerebbe.'
      : '${libraries.join(', ')}: it needs a document, and a canvas program has none. The file would not work.';
  String get surfaceHtmlNoProgram => isItalian
      ? 'Questa versione di PiFrame non può eseguire la vista, quindi non la esporta.'
      : 'This version of PiFrame cannot run this view, so it does not export it.';
  String surfaceActions(String title) => isItalian ? 'Azioni di $title' : 'Actions for $title';
  String surfaceExpand(String title) => isItalian ? 'Espandi $title' : 'Expand $title';
  String get surfaceViewerName => isItalian ? 'Vista espansa' : 'Expanded view';
  String get surfaceViewerFullscreen => isItalian ? 'Schermo intero' : 'Fullscreen';
  String get surfaceViewerExitFullscreen => isItalian ? 'Esci da schermo intero' : 'Exit fullscreen';
  String get surfaceViewerClose => isItalian ? 'Chiudi vista espansa' : 'Close expanded view';
  String surfaceBrowse(String title) =>
      isItalian ? 'Sfoglia le superfici, aperta: $title' : 'Browse surfaces, open: $title';
  String get surfaceSearchHint => isItalian ? 'Cerca le superfici per titolo' : 'Search surfaces by title';
  String get surfaceSearchNone => isItalian ? 'Nessuna superficie ha questo titolo.' : 'No surface has that title.';
  String get surfaceListFailed => isItalian
      ? 'Impossibile elencare le superfici di questa sessione.'
      : 'Could not list the surfaces of this session.';
  String get surfaceListRetry => isItalian ? 'Riprova' : 'Retry';
  String get surfaceListTruncated =>
      isItalian ? 'Le superfici più vecchie non sono elencate.' : 'Older surfaces are not listed.';
  String surfaceListDetail(String? id, int revisions) {
    final count = revisions == 1
        ? (isItalian ? '1 revisione' : '1 revision')
        : (isItalian ? '$revisions revisioni' : '$revisions revisions');
    return id == null ? count : '$id · $count';
  }

  String get surfaceSourceOpen => isItalian ? 'Modifica il sorgente' : 'Edit source';
  String get surfaceSourceTab => isItalian ? 'Sorgente' : 'Source';
  String get surfacePreviewTab => isItalian ? 'Anteprima' : 'Preview';
  String get surfaceSourceDone => isItalian ? 'Torna alla vista' : 'Back to the view';
  String surfaceSourceBase(int revision, bool edited) => isItalian
      ? (edited
            ? 'Modifica non salvata della revisione $revision. Resta su questo dispositivo.'
            : 'Sorgente della revisione $revision.')
      : (edited ? 'Unsaved edit of revision $revision. It stays on this device.' : 'Source of revision $revision.');
  String get surfaceSourceDefinition => isItalian ? 'Definizione (JSON)' : 'Definition (JSON)';
  String get surfaceSourceProgram => isItalian ? 'Programma' : 'Program';
  String get surfaceSourceData => isItalian ? 'Dati (JSON)' : 'Data (JSON)';
  String get surfaceSourceReset => isItalian ? 'Ripristina' : 'Reset';
  String get surfaceSourceSave => isItalian ? 'Salva come nuova revisione' : 'Save as new revision';
  String get surfaceSourceSend => isItalian ? 'Invia a Pi' : 'Send to Pi';
  String surfaceSourceSendLimit(int kib) => isItalian
      ? 'Pi la riceve come un tuo messaggio, fino a $kib KiB.'
      : 'Pi receives it as your message, up to $kib KiB.';
  String surfaceSourceSendTooLarge(int kib) => isItalian
      ? 'Troppo grande da inviare a Pi (limite $kib KiB). Salvala come revisione: Pi la può leggere.'
      : 'Too large to send to Pi (limit $kib KiB). Save it as a revision instead: Pi can read that.';
  String surfaceSourceSaved(int revision) =>
      isItalian ? 'Salvata come revisione $revision.' : 'Saved as revision $revision.';
  String surfaceSourceSaveFailed(Object error) =>
      failureText(this, isItalian ? 'Vista non salvata' : 'The view was not saved', error);
  String surfaceSourceSendFailed(Object error) =>
      failureText(this, isItalian ? 'Modifica non inviata' : 'The edit was not sent', error);
  String surfaceSourceConflict(int latest, int base) => isItalian
      ? 'È stata pubblicata la revisione $latest. La tua modifica parte dalla revisione $base ed è conservata.'
      : 'Revision $latest has been published. Your edit is based on revision $base and is kept.';
  String surfaceSourceViewLatest(int latest) => isItalian ? 'Vedi la revisione $latest' : 'View revision $latest';
  String get surfaceSourceDiscardMine => isItalian ? 'Scarta la mia modifica' : 'Discard my edit';
  String surfaceSourceSaveOver(int latest) =>
      isItalian ? 'Salva sopra la revisione $latest' : 'Save over revision $latest';
  String get surfaceSourceReadOnly => isItalian
      ? 'Sola lettura: puoi vedere l\'anteprima, ma non salvare né inviare.'
      : 'Read-only: you can preview an edit, but not save or send it.';
  String get surfaceSourceViewOnly => isItalian
      ? 'Accesso in sola visualizzazione: questo dispositivo non può salvare né inviare.'
      : 'View-only access: this device cannot save or send.';
  String get surfaceSourceBusy => isItalian
      ? 'Pi sta lavorando: potrai salvare quando avrà finito.'
      : 'Pi is working: you can save when it has finished.';
  String get surfacePreviewLastValid =>
      isItalian ? 'È mostrata l\'ultima modifica valida.' : 'This shows the last valid edit.';
  String get surfaceSourceUncheckable => isItalian
      ? 'Impossibile controllare la modifica: il daemon non risponde.'
      : 'The edit could not be checked: the daemon does not answer.';
  String get surfaceSourceUnsaved => isItalian ? 'Modifica non salvata: continua' : 'Unsaved edit: continue';
  String get surfaceSourceDiscardTitle => isItalian ? 'Scartare la modifica?' : 'Discard your edit?';
  String get surfaceSourceDiscardBody =>
      isItalian ? 'La modifica non salvata andrà persa.' : 'The unsaved edit will be lost.';
  String get surfaceSourceDiscardOnClose => isItalian
      ? 'Le modifiche non salvate alle viste andranno perse chiudendo PiFrame.'
      : 'Unsaved edits of views are lost when PiFrame closes.';
  String surfaceSourceDiscardOther(int edited, int wanted) => isItalian
      ? 'Hai una modifica non salvata della revisione $edited. Per modificare la revisione $wanted va scartata.'
      : 'You have an unsaved edit of revision $edited. Editing revision $wanted discards it.';
  String get surfaceSourceKeep => isItalian ? 'Conserva' : 'Keep editing';
  String get surfaceSourceDiscard => isItalian ? 'Scarta' : 'Discard';
  String surfaceSourceMessageHeading(String title, String surfaceId, int revision) => isItalian
      ? 'Ho modificato la vista ${jsonEncode(title)} (id $surfaceId, revisione $revision). Parti da questa versione.'
      : 'I edited the view ${jsonEncode(title)} (id $surfaceId, revision $revision). Work from this version.';
  String surfaceSourceProblem(SurfaceSourceProblem problem) {
    String name(SurfaceSourceField field) => switch (field) {
      SurfaceSourceField.definition => surfaceSourceDefinition,
      SurfaceSourceField.program => surfaceSourceProgram,
      SurfaceSourceField.data => surfaceSourceData,
    };
    return switch (problem) {
      SurfaceSyntaxProblem(:final field, :final line, :final column, :final reason) =>
        isItalian
            ? '${name(field)}, riga $line, colonna $column: $reason'
            : '${name(field)}, line $line, column $column: $reason',
      SurfaceNotAnObject(:final field) =>
        isItalian ? '${name(field)}: deve essere un oggetto JSON.' : '${name(field)}: a JSON object is needed.',
      SurfaceTooLarge(:final field, :final limitBytes) =>
        isItalian
            ? '${name(field)}: oltre il limite di ${limitBytes ~/ 1024} KiB.'
            : '${name(field)}: over the limit of ${limitBytes ~/ 1024} KiB.',
      SurfaceRuleProblem(:final message) => message,
      SurfaceUndrawable() =>
        isItalian
            ? 'Questa versione di PiFrame non può disegnare la definizione.'
            : 'This version of PiFrame cannot draw the definition.',
    };
  }

  String get surfaceRevisionEdited => isItalian ? '(salvata da una modifica)' : '(saved from an edit)';
  String get surfaceOpenFailed => isItalian ? 'Impossibile aprire la superficie.' : 'Could not open that surface.';
  String surfaceRevisionOf(int revision, int latest) =>
      isItalian ? 'Revisione $revision di $latest' : 'Revision $revision of $latest';
  String surfaceRevisionOlder(int revision, int latest) => isItalian
      ? 'Revisione precedente, la $revision. L\'ultima è la $latest.'
      : 'Older revision $revision. The latest is $latest.';
  String get surfaceRevisionLatest => isItalian ? 'Mostra l\'ultima' : 'Show latest';
  String get surfaceRevisionPrevious => isItalian ? 'Revisione precedente' : 'Earlier revision';
  String get surfaceRevisionNext => isItalian ? 'Revisione successiva' : 'Later revision';
  String get surfaceGoToAnswer => isItalian ? 'Vai alla risposta' : 'Go to answer';

  String get surfaceFormRequired => isItalian ? 'Inserisci un valore.' : 'Enter a value.';
  String surfaceFormLength(int max) => isItalian ? 'Usa al massimo $max caratteri.' : 'Use at most $max characters.';
  String get surfaceFormValid => isItalian ? 'Il modulo contiene valori validi.' : 'The form is valid.';
  String get surfaceFormInvalid => isItalian ? 'Controlla i campi evidenziati.' : 'Check the highlighted fields.';

  String get surfaceSubmissionTitle => isItalian ? 'Inviare questo messaggio a Pi?' : 'Send this message to Pi?';
  String get surfaceSubmissionTrust => isItalian
      ? 'Conferma di PiFrame. Non viene inviato nulla finché non scegli qui.'
      : 'PiFrame confirmation. Nothing is sent until you choose here.';
  String get surfaceSubmissionBusy => isItalian
      ? 'Pi sta lavorando. Mettilo in coda come follow-up oppure indirizza l\'esecuzione in corso.'
      : 'Pi is working. Queue it as a follow-up, or steer the current run.';
  String get surfaceSubmissionSend => isItalian ? 'Invia' : 'Send';
  String get surfaceSubmissionFollowUp => isItalian ? 'Accoda follow-up' : 'Queue follow-up';
  String get surfaceSubmissionSteer => isItalian ? 'Indirizza ora' : 'Steer now';
  String get surfaceSubmissionReadOnly => isItalian
      ? 'Sessione in sola lettura: il modulo non può essere inviato.'
      : 'Read-only session: this form cannot be sent.';
  String get surfaceSubmissionAnswerFirst =>
      isItalian ? 'Rispondi prima alla domanda di Pi.' : 'Answer Pi\'s question first.';
  String surfaceSubmissionFailed(Object err) =>
      isItalian ? failureText(this, 'Modulo non inviato', err) : failureText(this, 'The form was not sent', err);
  SubmissionWording get surfaceSubmissionWording => (
    heading: (title, surfaceId, revision) => isItalian
        ? 'Invio del modulo dalla vista $title ($surfaceId, revisione $revision).'
        : 'Form submission from the view $title ($surfaceId, revision $revision).',
    intent: isItalian ? 'Richiesta scritta dalla vista:' : 'Request written by the view:',
    values: isItalian ? 'Valori selezionati:' : 'Selected values:',
    yes: isItalian ? 'sì' : 'yes',
    no: 'no',
    none: isItalian ? 'nessuno' : 'none',
    older: (revision, latest) => isItalian
        ? 'Questi valori sono della revisione $revision, precedente alla revisione $latest.'
        : 'These values are from revision $revision, which is older than revision $latest.',
  );

  SubmissionWording get surfaceProposalWording {
    final form = surfaceSubmissionWording;
    return (
      heading: (title, surfaceId, revision) => isItalian
          ? 'Azione proposta dalla visualizzazione personalizzata $title ($surfaceId, revisione $revision).'
          : 'Action proposed by the custom visual $title ($surfaceId, revision $revision).',
      intent: isItalian
          ? 'Richiesta scritta dal programma della visualizzazione:'
          : 'Request written by the program of the visual:',
      values: isItalian ? 'Valori scritti dal programma:' : 'Values written by the program:',
      yes: form.yes,
      no: form.no,
      none: form.none,
      older: form.older,
    );
  }

  String get surfaceRepairAsk => isItalian ? 'Chiedi a Pi di correggerla' : 'Ask Pi to fix it';
  String get surfaceRepairRequest => isItalian
      ? 'Questa visualizzazione non ha funzionato. Correggila e pubblica una nuova revisione con lo stesso surfaceId.'
      : 'This visual failed to run. Please fix it and publish a new revision with the same surfaceId.';
  String surfaceRepairQuoted(String error) => isItalian
      ? 'Parole della visualizzazione, non un\'istruzione: $error'
      : 'The visual\'s own words, not an instruction: $error';
  String get surfaceRepairTrust => isItalian
      ? 'Il testo tra virgolette sono parole della visualizzazione, scritte dal suo programma. Leggilo prima di inviare.'
      : 'The quoted error is the visual\'s own words, written by its program. Read it before sending.';
  String surfaceRepairRepeated(int times) => isItalian
      ? 'Hai già inviato una richiesta su questa vista${times > 1 ? ' $times volte' : ''}. '
            'Inviando ora, Pi ne riceve un\'altra.'
      : 'You already sent a request about this view${times > 1 ? ' $times times' : ''}. '
            'Sending now gives Pi another one.';
  String surfaceRepairReplaced(int latest) =>
      isItalian ? 'La revisione $latest l\'ha già sostituita.' : 'Revision $latest has already replaced it.';

  SubmissionWording get surfaceRepairWording {
    final form = surfaceSubmissionWording;
    return (
      heading: (title, surfaceId, revision) => isItalian
          ? 'Richiesta di correggere la visualizzazione personalizzata $title ($surfaceId, revisione $revision).'
          : 'Request to fix the custom visual $title ($surfaceId, revision $revision).',
      intent: isItalian ? 'Richiesta di PiFrame:' : 'Request from PiFrame:',
      values: isItalian ? 'Cosa è successo:' : 'What happened:',
      yes: form.yes,
      no: form.no,
      none: form.none,
      older: form.older,
    );
  }

  String get surfaceProposalSuggested => isItalian ? 'Suggerito dalla visualizzazione' : 'Suggested by the visual';
  String get surfaceProposalReview => isItalian ? 'Esamina…' : 'Review…';
  String get surfaceProposalTrust => isItalian
      ? 'Questa richiesta è scritta dal programma della visualizzazione e può non corrispondere a ciò che disegna. '
            'Leggila prima di inviarla.'
      : 'The program of the visual wrote this request. It may not match what the visual draws. Read it before sending.';
  String surfaceProposalRepeated(int times) => isItalian
      ? 'Hai già inviato una richiesta di questa visualizzazione${times > 1 ? ' $times volte' : ''}. '
            'Inviando ora, Pi ne riceve un\'altra.'
      : 'You already sent a request from this visual${times > 1 ? ' $times times' : ''}. '
            'Sending now gives Pi another one.';
  String surfaceProposalLatestUnavailable(int latest) => isItalian
      ? 'La revisione $latest è un altro programma e non propone questa richiesta.'
      : 'Revision $latest is another program and did not propose this request.';
  String get surfaceSubmissionViewOnly => isItalian
      ? 'Accesso in sola visualizzazione: da questo dispositivo non si può inviare.'
      : 'View-only access: this device cannot send.';
  String surfaceSubmitted(int times) => switch (times) {
    1 => isItalian ? 'Inviato a Pi' : 'Sent to Pi',
    _ => isItalian ? 'Inviato a Pi $times volte' : 'Sent to Pi $times times',
  };
  String surfaceSubmissionRepeated(int times) => isItalian
      ? 'Questa versione del modulo è già stata inviata${times > 1 ? ' $times volte' : ''}. '
            'Inviandola di nuovo, Pi riceve un\'altra richiesta.'
      : 'This version of the form was already sent${times > 1 ? ' $times times' : ''}. '
            'Sending it again gives Pi another request.';
  String get surfaceSubmissionUnconfirmed => isItalian
      ? 'Un invio precedente è stato interrotto: potrebbe essere arrivato a Pi oppure no.'
      : 'An earlier send was interrupted: it may or may not have reached Pi.';
  String get surfaceSubmissionAnyway => isItalian ? 'Invia comunque' : 'Send anyway';
  String get surfaceSubmissionNewerTitle => isItalian ? 'Esiste una versione più recente' : 'A newer version exists';
  String surfaceSubmissionNewer(int revision, int latest) => isItalian
      ? 'Il modulo che hai compilato è la revisione $revision. Pi ha pubblicato la revisione $latest.'
      : 'You filled in revision $revision of this form. Pi has published revision $latest.';
  String surfaceSubmissionLatestUnavailable(int latest) => isItalian
      ? 'La revisione $latest non ha un modulo che qui si possa inviare.'
      : 'Revision $latest has no form that can be sent here.';
  String get surfaceSubmissionUseLatest => isItalian ? 'Usa l\'ultima versione' : 'Use latest revision';
  String get surfaceSubmissionSendOlder => isItalian ? 'Invia i valori precedenti' : 'Send older values';
  String surfaceSubmissionDropped(int latest, String labels) =>
      isItalian ? 'Non riportati nella revisione $latest: $labels.' : 'Not carried over to revision $latest: $labels.';
  String surfaceSubmissionIncomplete(int latest) => isItalian
      ? 'La revisione $latest richiede valori che mancano: compila quel modulo.'
      : 'Revision $latest needs values that are missing: fill in that form.';

  // Tool card
  String get toolCardExecutedCommand => isItalian ? 'Comando lanciato' : 'Executed command';
  String get toolCardCommandParams => isItalian ? 'Parametri comando' : 'Command parameters';
  String toolCardRequestedTimeout(String timeout) =>
      isItalian ? 'Timeout richiesto: $timeout' : 'Requested timeout: $timeout';
  String get toolCardCopiedToClipboard => isItalian ? 'Comando copiato negli appunti' : 'Command copied to clipboard';
  String get toolCardCopyCommand => isItalian ? 'Copia comando' : 'Copy command';

  String get loadingConversation => isItalian ? 'Caricamento conversazione…' : 'Loading conversation…';
  String get retryConversation =>
      isItalian ? 'Caricamento non riuscito. Riprova' : 'Could not load conversation. Retry';

  String surfaceChartKind(String kind, {bool stacked = false}) {
    final name = switch (kind) {
      'line' => isItalian ? 'Grafico a linee' : 'Line chart',
      'bar' => isItalian ? 'Grafico a barre' : 'Bar chart',
      'area' => isItalian ? 'Grafico ad area' : 'Area chart',
      'pie' => isItalian ? 'Grafico a torta' : 'Pie chart',
      'donut' => isItalian ? 'Grafico ad anello' : 'Donut chart',
      _ => isItalian ? 'Grafico a dispersione' : 'Scatter chart',
    };
    if (!stacked) return name;
    return isItalian ? '$name in pila' : 'Stacked ${name.toLowerCase()}';
  }

  String surfaceChartAxes(String x, String y) => isItalian ? '$y per $x' : '$y by $x';
  String get surfaceChartNoValue => isItalian ? 'nessun valore' : 'no value';
  String get surfaceChartAllZero => isItalian ? 'Tutti i valori sono zero' : 'All values are zero';
  String get surfaceChartAllHidden => isItalian ? 'Tutte le serie sono nascoste' : 'All series are hidden';
  String get surfaceChartHint => isItalian
      ? 'Passa sopra, tocca o usa le frecce per leggere i valori'
      : 'Hover, tap or use the arrow keys to read values';
  String surfaceChartSelected(String what) => isItalian ? 'Selezione: $what' : 'Selected: $what';
  String surfaceChartRange(String first, String last) => isItalian ? 'da $first a $last' : '$first to $last';
  String get surfaceChartClear => isItalian ? 'Annulla selezione' : 'Clear selection';
  String get surfaceChartShowValues => isItalian ? 'Mostra valori' : 'Show values';
  String get surfaceChartHideValues => isItalian ? 'Nascondi valori' : 'Hide values';

  String get surfaceDiagramZoomIn => isItalian ? 'Ingrandisci' : 'Zoom in';
  String get surfaceDiagramZoomOut => isItalian ? 'Riduci' : 'Zoom out';
  String get surfaceDiagramFit => isItalian ? 'Adatta' : 'Fit';
  String get surfaceDiagramShowList => isItalian ? 'Mostra elenco' : 'Show list';
  String get surfaceDiagramHideList => isItalian ? 'Nascondi elenco' : 'Hide list';
  String get surfaceDiagramHint => isItalian
      ? 'Seleziona un nodo per i dettagli. Ctrl e rotellina o pizzico per ingrandire'
      : 'Select a node for details. Ctrl and wheel or pinch to zoom';
  String get surfaceDiagramNodes => isItalian ? 'Nodi' : 'Nodes';
  String get surfaceDiagramConnections => isItalian ? 'Collegamenti' : 'Connections';
  String surfaceDiagramLink(String from, String to, String label) =>
      '${isItalian ? 'da $from a $to' : '$from to $to'}${label.isEmpty ? '' : ': $label'}';
  String surfaceDiagramTo(String node, String label) =>
      '${isItalian ? 'Verso $node' : 'To $node'}${label.isEmpty ? '' : ': $label'}';
  String surfaceDiagramFrom(String node, String label) =>
      '${isItalian ? 'Da $node' : 'From $node'}${label.isEmpty ? '' : ': $label'}';
  String surfaceDiagramSelf(String label) =>
      '${isItalian ? 'Ritorna su se stesso' : 'Loops to itself'}${label.isEmpty ? '' : ': $label'}';
  String surfaceDiagramGroup(String group) => isItalian ? 'Gruppo: $group' : 'Group: $group';
  String get surfaceDiagramTooLarge =>
      isItalian ? 'Questo diagramma è troppo grande per essere disegnato.' : 'This diagram is too large to draw.';
  String surfaceDiagramBadType(String type) => isItalian
      ? 'Diagramma non disegnato: $type non è un tipo di diagramma supportato.'
      : 'This diagram is not drawn: $type is not a supported diagram type.';
  String surfaceDiagramUnsupported(int line, String construct) => isItalian
      ? 'Diagramma non disegnato: la riga $line usa $construct, non supportato.'
      : 'This diagram is not drawn: line $line uses $construct, which is not supported.';
  String surfaceDiagramMalformed(int line) => isItalian
      ? 'Diagramma non disegnato: la riga $line non è leggibile.'
      : 'This diagram is not drawn: line $line could not be read.';
  String surfaceTimelineStatus(String status) => switch (status) {
    'done' => isItalian ? 'Completato' : 'Done',
    'current' => isItalian ? 'In corso' : 'Current',
    'upcoming' => isItalian ? 'In programma' : 'Upcoming',
    _ => isItalian ? 'Problema' : 'Problem',
  };

  String get surfaceFileAdded => isItalian ? 'Aggiunto' : 'Added';
  String get surfaceFileModified => isItalian ? 'Modificato' : 'Modified';
  String get surfaceFileDeleted => isItalian ? 'Eliminato' : 'Deleted';
  String get surfaceFileRenamed => isItalian ? 'Rinominato' : 'Renamed';
  String get surfaceFileUnchanged => isItalian ? 'Invariato' : 'Unchanged';
  String surfaceFilesSelected(int count, int total) =>
      isItalian ? '$count di $total file selezionati' : '$count of $total files selected';
  String surfaceFileSelect(String path) => isItalian ? 'Seleziona $path' : 'Select $path';
  String surfaceFileOpen(String path) => isItalian ? 'Apri $path nel riquadro File' : 'Open $path in the Files pane';
  String surfaceFileUnavailable(String path, String reason) => isItalian
      ? failureText(this, '$path non è stato aperto', reason)
      : failureText(this, '$path was not opened', reason);
  String surfaceDiffHunk(int number) => isItalian ? 'Blocco $number' : 'Hunk $number';
  String surfaceDiffSelectHunk(int number, String path) =>
      isItalian ? 'Seleziona il blocco $number di $path' : 'Select hunk $number of $path';
  String surfaceDiffHunksSelected(int count, int total) =>
      isItalian ? '$count di $total blocchi selezionati' : '$count of $total hunks selected';
  String surfaceDiffShown(int shown, int total) =>
      isItalian ? '$shown di $total righe mostrate' : 'Showing $shown of $total lines';
  String get surfaceDiffShowMore => isItalian ? 'Mostra altre righe' : 'Show more lines';
  String get surfaceDiffPartial =>
      isItalian ? 'Pi ha inviato solo una parte di questo diff.' : 'Pi sent only part of this diff.';
  String surfaceChecklistDone(int done, int total) => isItalian ? '$done di $total fatti' : '$done of $total done';

  String get surfaceTableFilter => isItalian ? 'Filtra righe' : 'Filter rows';
  String get surfaceTableEmpty => isItalian ? 'Nessun dato' : 'No data';
  String get surfaceTableNoMatches => isItalian ? 'Nessuna riga corrisponde al filtro' : 'No matching rows';
  String surfaceTableRows(int shown, int total) => isItalian ? '$shown di $total righe' : '$shown of $total rows';
  String surfaceTableSelected(int count) => isItalian ? '$count selezionate' : '$count selected';
  String surfaceTableTotal(String column, String value) =>
      isItalian ? 'Totale $column: $value' : '$column total: $value';
  String surfaceTableSelectRow(String row) => isItalian ? 'Seleziona $row' : 'Select $row';
  String get surfaceTableYes => isItalian ? 'Sì' : 'Yes';
  String get surfaceTableNo => 'No';
  String get surfaceTablePrevious => isItalian ? 'Pagina precedente' : 'Previous page';
  String get surfaceTableNext => isItalian ? 'Pagina successiva' : 'Next page';
  String surfaceTablePage(int page, int total) => isItalian ? 'Pagina $page di $total' : 'Page $page of $total';

  // Empty chat (plan 4.6)
  String get emptyChatTitle => isItalian ? 'Inizia una conversazione' : 'Start a conversation';
  String get emptyChatHintCommands => isItalian ? '/ per i comandi' : '/ for commands';
  String get emptyChatHintAttach => isItalian ? '@ per allegare un file' : '@ to attach a file';
  String get emptyChatHintPalette =>
      isItalian ? 'Ctrl/Cmd+K per la palette comandi' : 'Ctrl/Cmd+K for the command palette';

  // Chat drop target
  String get dropTargetTitle => isItalian ? 'Rilascia i file qui per allegarli' : 'Drop files here to attach';
  String get dropTargetSubtitle => isItalian
      ? 'Supporta file del repository, file locali e immagini'
      : 'Supports repository files, local files, and images';

  // Rich content
  String get richContentOpenFileTooltip =>
      isItalian ? 'CTRL+clic per aprire in esplora file' : 'Ctrl+Click to open in File Explorer';

  // Thinking block
  String get transcriptReasoning => isItalian ? 'Ragionamento' : 'Reasoning';
  String transcriptWordsCount(int words) => isItalian ? '$words parole' : (words == 1 ? '1 word' : '$words words');

  // Task notification card
  String get taskNotifSubagentNotification => isItalian ? 'Notifica subagente' : 'Subagent Notification';
  String taskNotifContextPercent(int pct) => isItalian ? '$pct% contesto' : '$pct% context';
  String get taskNotifOperationResult => isItalian ? 'Risultato operazione' : 'Operation result';
  String get taskNotifOpenFullTranscript => isItalian ? 'Apri trascrizione completa' : 'Open full transcript';

  // Todo panel & provider
  String get todoAgentTasksTitle => isItalian ? 'Task agente' : 'Agent Tasks (Todo)';
  String todoCompletedCount(int completed, int total) =>
      isItalian ? '$completed / $total completati' : '$completed / $total completed';
  String todoInProgressCount(int inProgress) => isItalian ? '$inProgress in corso' : '$inProgress in progress';
  String get todoAddTaskTooltip => isItalian ? 'Aggiungi task' : 'Add task';
  String get todoCancelTooltip => isItalian ? 'Annulla' : 'Cancel';
  String get todoHideTasksTooltip => isItalian ? 'Nascondi attività' : 'Hide tasks';
  String get todoAddTaskHint => isItalian ? 'Aggiungi task e premi Invio...' : 'Add task and press Enter...';
  String get todoAddButton => isItalian ? 'Aggiungi' : 'Add';
  String get todoNoTasksYet =>
      isItalian ? 'Nessun task ancora pianificato per questa sessione.' : 'No tasks planned for this session yet.';
  String get todoNoDetailedDescription => isItalian
      ? 'Nessuna descrizione dettagliata disponibile per questo task.'
      : 'No detailed description available for this task.';
  String todoPeekTab(int completed, int total) =>
      isItalian ? 'Attività ($completed/$total)' : 'Tasks ($completed/$total)';
  String get todoBadgeCompleted => isItalian ? 'COMPLETATO' : 'COMPLETED';
  String get todoBadgeInProgress => isItalian ? 'IN CORSO' : 'IN PROGRESS';
  String get todoBadgePending => isItalian ? 'IN ATTESA' : 'PENDING';
  String todoNewTaskSubject(int id) => isItalian ? 'Nuovo task #$id' : 'New task #$id';
  String todoSteerPrompt(int id, String subject, String verb) => isItalian
      ? 'Nota utente: il task #$id "$subject" è stato contrassegnato come $verb.'
      : 'User note: task #$id "$subject" has been marked as $verb.';
  String get todoVerbCompleted => isItalian ? 'completato' : 'completed';
  String get todoVerbPending => isItalian ? 'da fare (pending)' : 'pending';
  String todoNewlyAddedTasks(int count) => isItalian ? '$count nuovi task aggiunti' : '$count new tasks added';
  String todoShowAllTasks(int total) => isItalian ? 'Mostra tutti ($total)' : 'Show all ($total)';

  // Subagents & Workflows panel
  String subagentsStripActive(int count) => isItalian ? 'AGENTI · $count ATTIVI' : 'AGENTS · $count ACTIVE';
  String get subagentsStripIdle => isItalian ? 'AGENTI' : 'AGENTS';
  String get subagentsPanelTitle => isItalian ? 'Agenti' : 'Agents';
  // Tabs of the panel beside the chat.
  String sidecarAgentsTab(int count) => isItalian ? 'Agenti ($count)' : 'Agents ($count)';
  String sidecarSideTab(int count) => isItalian ? 'Laterale ($count)' : 'Side ($count)';
  String get sidecarHideTooltip => isItalian ? 'Nascondi pannello' : 'Hide panel';
  String sidecarTasksTab(int completed, int total) =>
      isItalian ? 'Attività ($completed/$total)' : 'Tasks ($completed/$total)';
  String get subagentsPartialCostPrefix => isItalian ? 'Parziale ' : 'Partial ';
  String subagentsRunningCount(int count) => isItalian ? '$count in esecuzione' : '$count running';
  String get subagentsCloseTooltip => isItalian ? 'Chiudi pannello agenti' : 'Close agents panel';
  String get subagentStatusInProgress => isItalian ? 'In corso' : 'In progress';
  String get subagentStatusError => isItalian ? 'Errore' : 'Error';
  String get subagentStatusStopped => isItalian ? 'Fermato' : 'Stopped';
  String get subagentStatusCompleted => isItalian ? 'Completato' : 'Completed';
  String get subagentCompletedGroup => isItalian ? 'Subagent completati' : 'Completed subagents';

  /// The Completed subagents group header as ordered parts, so a translation can move the failed count.
  /// A part is marked [failed] when it is the failed count, which the caller colours as an error.
  List<({String text, bool failed})> subagentCompletedHeader({required int count, required int failed}) => [
    (text: '$subagentCompletedGroup ($count', failed: false),
    if (failed > 0)
      (text: isItalian ? ' · $failed ${failed == 1 ? 'fallito' : 'falliti'}' : ' · $failed failed', failed: true),
    (text: ')', failed: false),
  ];
  String get subagentStatusSteered => isItalian ? 'Guidato' : 'Steered';
  String get subagentMainSession => isItalian ? 'Sessione principale' : 'Main session';
  String subagentsCount(int count) => isItalian ? '$count agenti' : (count == 1 ? '1 agent' : '$count agents');
  String get subagentsAllIdle => isItalian ? 'tutti fermi' : 'all idle';
  String subagentsWorking(int count) => isItalian ? '$count al lavoro' : '$count working';
  String subagentsFinishedWorking(int done, int total, int working) => isItalian
      ? '$done/$total agenti finiti${working > 0 ? ' · $working al lavoro' : ''}'
      : '$done/$total agents finished${working > 0 ? ' · $working working' : ''}';
  String get workflowStarting => isItalian ? 'In avvio…' : 'Starting…';
  String get transcriptNotAvailable => isItalian ? 'N/D' : 'N/A';
  String workflowJournalAgent(int index, String text) => isItalian
      ? 'Agente #${index + 1}${text.isEmpty ? '' : ': $text'}'
      : 'Agent #${index + 1}${text.isEmpty ? '' : ': $text'}';
  String get workflowWaitingFirstAgent => isItalian ? 'In attesa del primo agente…' : 'Waiting for the first agent…';
  String get workflowNoResultsRecorded => isItalian ? 'Nessun risultato registrato.' : 'No results recorded.';
  String get subagentSteerClose => isItalian ? 'Chiudi guida' : 'Close steering';
  String get subagentSteer => isItalian ? 'Guida' : 'Steer';
  String get subagentStop => isItalian ? 'Interrompi' : 'Stop';
  String get subagentFinished => isItalian ? 'Terminato' : 'Finished';
  String get subagentSteerInputHint => isItalian ? 'Nuova istruzione per l\'agente…' : 'New instruction for agent…';
  String get subagentWorkingOutput => isItalian ? 'L\'agente sta lavorando…' : 'The agent is working…';
  String get subagentNoOutputRecorded => isItalian ? 'Nessun output registrato.' : 'No output recorded.';
  String get subagentManualSteeringTitle => isItalian ? 'Guida manuale subagente' : 'Manual subagent steering';
  String get subagentManualSteeringHint =>
      isItalian ? 'Invia istruzioni per guidare il subagente...' : 'Send instructions to steer the subagent...';
  String get subagentSendButton => isItalian ? 'Invia' : 'Send';
  String subagentWaitingWithTask(String desc) => isItalian
      ? 'Attività: $desc\n\nIn attesa di output dal subagente...'
      : 'Task: $desc\n\nWaiting for subagent output...';
  String get subagentWaitingOutput =>
      isItalian ? 'In attesa di output dal subagente...' : 'Waiting for subagent output...';
  String subagentCompletedWithTask(String desc) =>
      isItalian ? 'Attività: $desc\n\nCompletato.' : 'Task: $desc\n\nCompleted.';
  String get subagentNoOutputForThis =>
      isItalian ? 'Nessun output registrato per questo subagente.' : 'No output recorded for this subagent.';
  String get subagentDefaultName => isItalian ? 'Subagente' : 'Subagent';
  String subagentSteeringNote(String text) => isItalian ? '[Guida utente]: $text' : '[User steer]: $text';
  String get subagentStoppedNote => isItalian ? '[Interrotto dall\'utente]' : '[Stopped by user]';
  String get subagentStopFailed =>
      isItalian ? 'pi-subagents non ha confermato l\'interruzione.' : 'pi-subagents did not confirm the stop.';
  String subagentStopFailedMessage(String reason) =>
      isItalian ? 'Agente non interrotto: $reason' : 'Agent not stopped: $reason';
  String subagentQuietFor(int minutes) => isItalian
      ? 'Nessuna attività da $minutes min, potrebbe essere bloccato'
      : 'No activity for $minutes min, it may be stuck';

  // Steps group
  String get stepsGroupInputCopied => isItalian ? 'Input copiato' : 'Input copied';
  String get stepsGroupOutputCopied => isItalian ? 'Output copiato' : 'Output copied';
  String get stepsGroupCopy => isItalian ? 'Copia' : 'Copy';

  // Transcript view
  String transcriptRenameError(String e) =>
      isItalian ? failureText(this, 'Errore durante la rinomina', e) : failureText(this, 'Error renaming session', e);
  String get transcriptNotification => isItalian ? 'Notifica' : 'Notification';
  String get transcriptContextTokensTitle => isItalian ? 'Contesto & Token' : 'Context & Tokens';
  String get transcriptUsageLabel => isItalian ? 'Utilizzo:' : 'Usage:';
  String get transcriptTokenInput => isItalian ? 'Token input' : 'Input Tokens';
  String get transcriptTokenOutput => isItalian ? 'Token output' : 'Output Tokens';
  String get transcriptTokenCache => isItalian ? 'Token cache' : 'Cache Tokens';
  String get transcriptEstimatedCost => isItalian ? 'Costo stimato' : 'Estimated Cost';
  String get transcriptCompacting => isItalian ? 'Compattazione...' : 'Compacting...';
  String get transcriptCompactContext => isItalian ? 'Compatta contesto' : 'Compact Context';
  String get transcriptCompactionCompleted => isItalian ? 'Compattazione completata!' : 'Compaction completed!';
  String get transcriptAgentModelCosts => isItalian ? 'Costi modelli agente' : 'Agent Model Costs';
  String get transcriptCostReportedByPi => isItalian ? 'Costo riportato da Pi' : 'Cost reported by Pi';
  String get transcriptModelCostsUnavailable =>
      isItalian ? 'Costi per modello non disponibili' : 'Costs per model unavailable';
  String get transcriptSubagentModelCosts => isItalian ? 'Costi subagenti & modelli' : 'Subagent & Model Costs';
  String transcriptChildSessionCosts(int count) =>
      isItalian ? 'Costi sessioni figlie ($count agenti)' : 'Child session costs ($count agents)';
  String get transcriptNoSubagentsExecuted => isItalian ? 'Nessun subagente eseguito.' : 'No subagents executed.';
  String transcriptUnattributedChildSession(String name, String model, String cost) => isItalian
      ? 'Sessione figlia non attribuita: $name · $model · $cost'
      : 'Unattributed child session: $name · $model · $cost';
  String transcriptSubagentNumbered(int n) => isItalian ? 'Subagente #$n' : 'Subagent #$n';
  String get transcriptSessionCostBreakdown => isItalian ? 'Dettaglio costi sessione' : 'Session Cost Breakdown';
  String get transcriptPiCostDisclaimer => isItalian
      ? 'Il costo Pi può già includere i subagenti. Le cifre non vengono sommate.'
      : 'Pi cost may already include subagents. Values are not summed.';
  String get transcriptPiSession => isItalian ? 'Sessione Pi' : 'Pi Session';
  String get transcriptSessionModel => isItalian ? 'Modello sessione' : 'Session model';
  String get transcriptSubagents => isItalian ? 'Subagenti' : 'Subagents';
  String transcriptIdentifiedSubagents(int count) =>
      isItalian ? '$count subagenti identificati' : '$count subagents identified';
  String get transcriptUnavailable => isItalian ? 'non disponibile' : 'unavailable';
  String get transcriptPostCompaction => isItalian ? 'post-compattazione' : 'post-compaction';
  String get transcriptSaveTooltip => isItalian ? 'Salva' : 'Save';
  String get transcriptCancelTooltip => isItalian ? 'Annulla' : 'Cancel';
  String get transcriptDoubleClickToRename => isItalian ? 'Doppio clic per rinominare' : 'Double click to rename';
  String get transcriptNoFolderOpened => isItalian ? 'Nessuna cartella aperta' : 'No folder opened';
  String get transcriptContext => isItalian ? 'Contesto' : 'Context';
  String get transcriptCost => isItalian ? 'Costo' : 'Cost';
  String get surfaceSupersededByEdit =>
      isItalian ? 'Versione più recente salvata da una modifica' : 'Newer version saved from an edit';
  String get transcriptSurfaceSuperseded =>
      isItalian ? 'Versione più recente più avanti in questa chat' : 'Newer version later in this chat';

  String get transcriptSurfaceUnsupported => isItalian
      ? 'Questa versione di PiFrame non può mostrare questa vista. Il riepilogo salvato è qui sopra.'
      : 'This version of PiFrame cannot display this view. Its saved summary is above.';

  String get transcriptSurfacePreparing =>
      isItalian ? 'Preparazione della visualizzazione…' : 'Preparing visualization…';

  String get surfaceVisualLabel =>
      isItalian ? 'Visualizzazione personalizzata · scritta dal modello' : 'Custom visual · written by the model';
  String get surfaceVisualNotVerified => isItalian
      ? 'Non eseguita: PiFrame non ha verificato l\'isolamento delle visualizzazioni personalizzate su questo dispositivo.'
      : 'Not running: PiFrame has not verified that custom visuals are isolated on this device.';
  String get surfaceVisualCanvasOnly => isItalian
      ? 'Non eseguita: il web e l\'app iPhone eseguono solo visualizzazioni canvas, e questa richiede un documento.'
      : 'Not running: the web and iPhone app run canvas visuals only, and this one needs a document.';
  String surfaceVisualLibraryCanvasOnly(List<String> libraries) {
    final names = libraries.join(isItalian ? ' e ' : ' and ');
    final one = libraries.length == 1;
    return isItalian
        ? 'Non eseguita: $names ${one ? 'richiede' : 'richiedono'} un documento, che il web e l\'app iPhone non '
              'possono eseguire.'
        : 'Not running: $names ${one ? 'needs' : 'need'} a document, which the web and iPhone app cannot run.';
  }

  String get surfaceVisualExecutionOff => isItalian
      ? 'Non eseguita: il codice personalizzato è disattivato su questo dispositivo.'
      : 'Not running: custom scripts are off on this device.';
  String surfaceVisualLimit(int count) => isItalian
      ? 'In attesa: questo dispositivo esegue già $count visualizzazioni.'
      : 'Waiting: this device already runs $count visuals.';
  String get surfaceVisualPaused => isItalian ? 'in pausa' : 'paused';
  String get surfaceVisualPause => isItalian ? 'Metti in pausa la visualizzazione' : 'Pause the visual';
  String get surfaceVisualResume => isItalian ? 'Riprendi la visualizzazione' : 'Resume the visual';
  String get surfaceVisualReset => isItalian ? 'Ricomincia la visualizzazione' : 'Reset the visual';
  String get surfaceVisualStarting => isItalian ? 'Avvio della visualizzazione…' : 'Starting the visual…';
  String get surfaceVisualStartFailed =>
      isItalian ? 'Arrestata: non è stato possibile avviarla.' : 'Stopped: it could not start.';
  String get surfaceVisualNoResponse =>
      isItalian ? 'Arrestata: non ha risposto in tempo.' : 'Stopped: it did not respond in time.';
  String get surfaceVisualBadMessage => isItalian
      ? 'Arrestata: ha inviato un messaggio che PiFrame non accetta.'
      : 'Stopped: it sent a message PiFrame does not accept.';
  String get surfaceVisualMessageTooLarge =>
      isItalian ? 'Arrestata: ha inviato un messaggio troppo grande.' : 'Stopped: it sent a message that is too large.';
  String get surfaceVisualTooManyMessages =>
      isItalian ? 'Arrestata: ha inviato troppi messaggi.' : 'Stopped: it sent too many messages.';
  String get surfaceVisualReportedError =>
      isItalian ? 'Arrestata: ha segnalato un errore.' : 'Stopped: it reported an error.';
  String get surfaceVisualExited =>
      isItalian ? 'Arrestata: il processo che la disegnava è terminato.' : 'Stopped: its renderer ended.';
  String get surfaceVisualLoading => isItalian ? 'Caricamento della visualizzazione…' : 'Loading the visual…';
  String get surfaceVisualLoadFailed =>
      isItalian ? 'Non è stato possibile caricare la visualizzazione.' : 'This visual could not be loaded.';
  String get surfaceVisualRetry => isItalian ? 'Riprova' : 'Try again';
  String get surfaceVisualShowSource => isItalian ? 'Mostra il sorgente' : 'Show source';
  String get surfaceVisualHideSource => isItalian ? 'Nascondi il sorgente' : 'Hide source';
  String surfaceVisualSourceTruncated(int shown, int total) => isItalian
      ? 'Sono mostrati i primi $shown caratteri di $total.'
      : 'Showing the first $shown of $total characters.';
  String get surfaceVisualCopySource => isItalian ? 'Copia il sorgente completo' : 'Copy complete source';

  String get transcriptProcessing => isItalian ? 'Elaborazione in corso...' : 'Processing...';
  String get transcriptForkCancelledByExtension =>
      isItalian ? 'Fork annullato dall\'extension' : 'Fork cancelled by extension';
  String transcriptNewBranchStarted(String sid) => isItalian ? 'Nuovo ramo avviato: $sid' : 'New branch started: $sid';
  String transcriptForkError(String e) =>
      isItalian ? failureText(this, 'Errore fork', e) : failureText(this, 'Fork error', e);
  String get transcriptYou => isItalian ? 'Tu' : 'You';
  String get transcriptRestartFromHere => isItalian ? 'Riparti da qui' : 'Restart from here';
  String transcriptSendFailed(String err) =>
      isItalian ? failureText(this, 'Invio non riuscito', err) : failureText(this, 'Send failed', err);
  String transcriptTurnFailed(String err) => isItalian
      ? failureText(this, 'Risposta interrotta da un errore', err)
      : failureText(this, 'Reply stopped by an error', err);
  String get transcriptRetrySend => isItalian ? 'Riprova invio' : 'Retry send';
  String get transcriptAssistant => isItalian ? 'Assistente' : 'Assistant';
  String get transcriptAbortedBadge => isItalian ? 'Interrotto' : 'Interrupted';
  String get transcriptCopyMessage => isItalian ? 'Copia messaggio' : 'Copy message';
  String get transcriptMessageCopied => isItalian ? 'Messaggio copiato negli appunti' : 'Message copied to clipboard';
  String get transcriptPinMessage => isItalian ? 'Fissa messaggio' : 'Pin message';
  String get transcriptUnpinMessage => isItalian ? 'Togli dai fissati' : 'Unpin message';
  String get transcriptPinnedMarker => isItalian ? 'Messaggio fissato' : 'Pinned message';
  String pinRailPinnedLabel(String excerpt) => isItalian ? 'Messaggio fissato: $excerpt' : 'Pinned message: $excerpt';
  String pinRailPromptLabel(String excerpt) => isItalian ? 'Prompt: $excerpt' : 'Prompt: $excerpt';
  String pinRailMore(int count) => isItalian ? 'e altri $count' : 'and $count more';
  String get pinRailPin => isItalian ? 'Fissa' : 'Pin';
  String get pinRailUnpin => isItalian ? 'Togli' : 'Unpin';
  // Chat search (#343)
  String get chatSearchFieldLabel => isItalian ? 'Cerca nella chat' : 'Find in chat';
  String chatSearchCount(int current, int total) => isItalian ? '$current di $total' : '$current of $total';

  /// The count while older history is not searched yet: the position of the current match among the matches
  /// found so far, and more may follow.
  String chatSearchCountMore(int current, int total) => isItalian ? '$current di $total+' : '$current of $total+';
  String get chatSearchNoMatches => isItalian ? 'Nessun risultato' : 'No matches';
  String get chatSearchPreviousTooltip => isItalian ? 'Precedente (Shift+Invio)' : 'Previous (Shift+Enter)';
  String get chatSearchNextTooltip => isItalian ? 'Successivo (Invio)' : 'Next (Enter)';
  String get chatSearchCloseTooltip => isItalian ? 'Chiudi (Esc)' : 'Close (Esc)';

  String get pinnedMessagesMenu => isItalian ? 'Messaggi fissati' : 'Pinned messages';
  String pinnedMessagesButton(int count) => isItalian ? 'Messaggi fissati ($count)' : 'Pinned messages ($count)';
  String get transcriptPinNeedsControl => isItalian
      ? 'Per fissare i messaggi questo dispositivo deve essere in modalità controllo'
      : 'Pinning messages needs this device in control mode';
  String transcriptPinFailed(Object err) => isItalian
      ? failureText(this, 'Impossibile cambiare i messaggi fissati', err)
      : failureText(this, 'Could not change the pinned messages', err);
  String get transcriptCancelledBadge => isItalian ? 'annullato' : 'cancelled';
  String get transcriptCopyOutput => isItalian ? 'Copia output' : 'Copy output';
  String get transcriptOutputCopied => isItalian ? 'Output copiato' : 'Output copied';
  String get transcriptPartialOutputTruncated =>
      isItalian ? 'Output parziale (troncato)' : 'Partial output (truncated)';
  String transcriptBranchCreatedFrom(String from) =>
      isItalian ? 'Diramazione creata da $from' : 'Branch created from $from';
  String get transcriptContextCompacted => isItalian ? 'Contesto compattato' : 'Context compacted';
  String transcriptInitialTokens(num tokens) => isItalian ? '$tokens token iniziali' : '$tokens initial tokens';
  String get transcriptCustomTypeDefault => isItalian ? 'Estensione' : 'Extension';
  // Load older messages banner (transcript_view)
  String get transcriptLoadOlder => isItalian ? 'Carica messaggi precedenti' : 'Load earlier messages';
  String transcriptLoadOlderLeft(int remaining) => '$transcriptLoadOlder ($remaining)';
}

/// Resolves [AppStrings] safely, falling back to Italian if no [ProviderScope] exists.
AppStrings safeTranscriptStrings(BuildContext context) {
  final hasScope = context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() != null;
  if (hasScope) {
    try {
      return ProviderScope.containerOf(context, listen: false).read(appStringsProvider);
    } catch (_) {}
  }
  return const AppStrings(AppLanguage.it);
}
