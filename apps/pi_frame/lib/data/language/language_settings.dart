import '../platform/runtime_mode.dart';
import '../errors/user_facing_error_mapping.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/session/transcript_grouping.dart';
import 'web_language_store_stub.dart' if (dart.library.html) 'web_language_store_html.dart';

enum AppLanguage {
  it('it', 'Italiano (IT)', '🇮🇹'),
  en('en', 'English (EN)', '🇬🇧');

  final String code;
  final String label;
  final String flag;

  const AppLanguage(this.code, this.label, this.flag);

  /// The language of a fresh install.
  static const AppLanguage defaultLanguage = AppLanguage.en;

  /// The language for [code], or null when [code] names none.
  static AppLanguage? tryFromCode(String? code) {
    if (code == null) return null;
    final normalized = code.toLowerCase().trim();
    for (final lang in AppLanguage.values) {
      if (lang.code == normalized) return lang;
    }
    return null;
  }

  /// The language for [code], English when [code] names none.
  static AppLanguage fromCode(String? code) => tryFromCode(code) ?? defaultLanguage;
}

/// Where the language choice is kept, and the default-language rule:
/// - no PiFrame settings file ([knownSettingsFiles]) in ~/.piframe (a new
///   install): English;
/// - a PiFrame settings file but no language choice (an existing user from
///   before English became the default): Italian, so an update does not
///   silently change their language;
/// - an explicit choice always wins.
///
/// The first resolution is saved, so settings files written later (window
/// state, first run, ...) never change it. Desktop builds keep the files in
/// ~/.piframe; the web client keeps the choice in the browser's localStorage
/// and, with no saved choice, follows the browser's language ([webLanguage]).
class LanguageSettingsStore {
  const LanguageSettingsStore({required this.directory});

  /// ~/.piframe on desktop; null (no storage) on the web and under tests.
  factory LanguageSettingsStore.standard() {
    if (!usesHomeDirectoryStorage) {
      return const LanguageSettingsStore(directory: null);
    }
    final env = Platform.environment;
    final home = Platform.isWindows ? (env['USERPROFILE'] ?? 'C:\\Users\\Default') : (env['HOME'] ?? '/tmp');
    return LanguageSettingsStore(directory: Directory('$home/.piframe'));
  }

  static const _fileName = 'language_settings.json';

  /// The settings directory, or null when nothing can be stored.
  final Directory? directory;

  File? get _file => directory == null ? null : File('${directory!.path}/$_fileName');

  /// The settings files PiFrame writes in ~/.piframe besides the language file. Any of them means PiFrame ran
  /// here before, so the user is an existing one; other files in the folder (or its themes/ and runtime/
  /// subfolders) do not count. Add a new settings file here when a store starts writing one.
  static const knownSettingsFiles = [
    'app_first_run.json',
    'changelog_state.json',
    'composer_settings.json',
    'first_run.json',
    'layout.json',
    'nerd_stats_settings.json',
    'pinned_sessions.json',
    'reduced_motion_settings.json',
    'removed_repos.json',
    'startup_animation_settings.json',
    'step_grouping_settings.json',
    'terminal_settings.json',
    'theme_settings.json',
    'unread_sessions.json',
    'update_settings.json',
    'window_state.json',
  ];

  AppLanguage load() {
    if (kIsWeb) return webLanguage(saved: readWebLanguage(), browser: readBrowserLanguage());
    final file = _file;
    if (file == null) return AppLanguage.defaultLanguage;
    try {
      if (file.existsSync()) {
        final decoded = jsonDecode(file.readAsStringSync());
        final saved = decoded is Map ? AppLanguage.tryFromCode(decoded['language']?.toString()) : null;
        return saved ?? AppLanguage.it;
      }
      final resolved = _hasSavedSettings() ? AppLanguage.it : AppLanguage.defaultLanguage;
      save(resolved);
      return resolved;
    } catch (_) {
      return AppLanguage.defaultLanguage;
    }
  }

  bool _hasSavedSettings() {
    final dir = directory;
    if (dir == null || !dir.existsSync()) return false;
    return knownSettingsFiles.any((name) => File('${dir.path}/$name').existsSync());
  }

  void save(AppLanguage language) {
    if (kIsWeb) {
      writeWebLanguage(language.code);
      return;
    }
    final file = _file;
    if (file == null) return;
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode({'language': language.code}));
    } catch (_) {}
  }
}

/// The web client's language: the saved choice ([saved], a language code from localStorage) when there is one;
/// otherwise the browser's language ([browser], a BCP 47 tag such as `it-IT`) when PiFrame has it, else English.
AppLanguage webLanguage({required String? saved, required String? browser}) {
  final choice = AppLanguage.tryFromCode(saved);
  if (choice != null) return choice;
  final primary = browser?.split(RegExp('[-_]')).first;
  return AppLanguage.tryFromCode(primary) ?? AppLanguage.defaultLanguage;
}

class AppLanguageNotifier extends StateNotifier<AppLanguage> {
  AppLanguageNotifier({LanguageSettingsStore? store})
    : _store = store ?? LanguageSettingsStore.standard(),
      super(AppLanguage.defaultLanguage) {
    state = _store.load();
  }

  final LanguageSettingsStore _store;

  void setLanguage(AppLanguage language) {
    if (state != language) {
      state = language;
      _store.save(language);
    }
  }
}

final appLanguageProvider = StateNotifierProvider<AppLanguageNotifier, AppLanguage>((ref) {
  return AppLanguageNotifier();
});

class AppStrings {
  final AppLanguage language;

  const AppStrings(this.language);

  bool get isItalian => language == AppLanguage.it;

  // Settings Header & General
  String get settingsTitle => isItalian ? 'Impostazioni PiFrame' : 'PiFrame Settings';
  String get backToChatTooltip => isItalian ? 'Torna alla conversazione' : 'Back to conversation';
  String get backToWorkspaceTooltip => isItalian ? 'Torna all\'area di lavoro' : 'Back to workspace';
  String get cancel => isItalian ? 'Annulla' : 'Cancel';
  String get save => isItalian ? 'Salva' : 'Save';
  String get close => isItalian ? 'Chiudi' : 'Close';

  // Tabs
  String get tabPiCli => 'Pi CLI';
  String get tabPackages => isItalian ? 'Pacchetti' : 'Packages';
  String get tabDaemon => 'Daemon';
  String get tabAppearance => isItalian ? 'Aspetto' : 'Appearance';
  String get tabDiagnostics => isItalian ? 'Diagnostica' : 'Diagnostics';
  String get tabUpdates => isItalian ? 'Aggiornamenti' : 'Updates';
  String get tabTerminal => isItalian ? 'Terminale' : 'Terminal';
  String get tabRemote => isItalian ? 'Accesso remoto' : 'Remote access';
  String get tabAgents => isItalian ? 'Agenti' : 'Agents';

  // Settings navigation groups (task 8.1)
  String get settingsNavGeneral => isItalian ? 'Generale' : 'General';
  String get settingsNavPi => 'Pi';
  String get settingsNavSystem => isItalian ? 'Sistema' : 'System';
  String get settingsRunStatusTooltip => isItalian ? 'Stato della sessione attiva' : 'Active session status';

  String get updateAllPackages => isItalian ? 'Aggiorna tutto' : 'Update all';
  String get updatingPackages => isItalian ? 'Aggiornamento...' : 'Updating...';
  String get updateAllPackagesTitle => isItalian ? 'Aggiornare tutti i pacchetti?' : 'Update all packages?';
  String updateAllPackagesMessage(int count) => isItalian
      ? 'Pi aggiornerà i $count pacchetti utente con aggiornamenti disponibili. Le versioni bloccate non verranno modificate. Le modifiche saranno attive al prossimo avvio di Pi.'
      : 'Pi will update the $count user packages with available updates. Pinned versions will not be changed. Changes will take effect the next time Pi starts.';
  String packagesUpdated(int count) =>
      isItalian ? 'Tutti i $count pacchetti sono stati aggiornati.' : 'All $count packages have been updated.';
  String packageUpdatesFailed(int updated, int failed) => isItalian
      ? 'Pacchetti aggiornati: $updated. Aggiornamenti non riusciti: $failed.'
      : 'Packages updated: $updated. Updates failed: $failed.';
  String packageUpdateSummary(int updated, int current, int pinned) => isItalian
      ? 'Pacchetti aggiornati: $updated. Già aggiornati: $current. Versione bloccata: $pinned.'
      : 'Packages updated: $updated. Already up to date: $current. Version pinned: $pinned.';
  String packageUpdateFailures(int count) =>
      isItalian ? 'Aggiornamenti non riusciti: $count.' : 'Updates failed: $count.';
  String packageAlreadyCurrent(String source, String? version) => isItalian
      ? '$source è già aggiornato${version == null ? '' : ' ($version)'}.'
      : '$source is already up to date${version == null ? '' : ' ($version)'}.';
  String packageVersionPinned(String source, String? version) => isItalian
      ? '$source mantiene la versione bloccata${version == null ? '' : ' ($version)'}.'
      : '$source keeps its pinned version${version == null ? '' : ' ($version)'}.';
  String packageVersionUpdated(String source, String? before, String? after) => isItalian
      ? 'Pacchetto aggiornato: $source${before == null || after == null ? '' : ' ($before → $after)'}.'
      : 'Package updated: $source${before == null || after == null ? '' : ' ($before → $after)'}.';
  String get packageUpdateNotVerified => isItalian
      ? 'Il daemon non ha verificato la versione installata. Riavvia il daemon aggiornato prima di riprovare.'
      : 'The daemon did not verify the installed version. Restart the updated daemon before trying again.';
  String packageUpdateCheckFailed(String error) => isItalian
      ? failureText(this, 'Impossibile ricontrollare gli aggiornamenti', error)
      : failureText(this, 'Unable to recheck updates', error);
  String packageUpdateUnavailable(String version, String error) => isItalian
      ? 'Aggiornamento $version non compatibile con questa piattaforma. $error'
      : 'Update $version is not compatible with this platform. $error';
  String get restartPiAfterPackageUpdate =>
      isItalian ? 'Riavvia Pi per applicare le modifiche.' : 'Restart Pi to apply the changes.';
  String get packagesDaemonDisconnected => isItalian
      ? 'Daemon non connesso: impossibile aggiornare i pacchetti.'
      : 'Daemon disconnected: packages cannot be updated.';

  // Appearance tab
  String get appearanceTitle => isItalian ? 'Personalizzazione tema e UI' : 'Theme & UI Customization';
  String get appearanceSubtitle => isItalian
      ? 'PiFrame supporta temi personalizzati definiti via file JSON in ~/.piframe/themes/.'
      : 'PiFrame supports custom themes defined via JSON files in ~/.piframe/themes/.';
  String get languageSectionTitle => isItalian ? 'Lingua dell\'applicazione' : 'Application Language';
  String get languageSectionSubtitle => isItalian
      ? 'Seleziona la lingua per l\'interfaccia grafica e i messaggi dell\'applicazione.'
      : 'Select the language for the graphical interface and application messages.';
  String get useSystemTheme => isItalian ? 'Usa tema di sistema' : 'Use system theme';
  String get useSystemThemeSubtitle => isItalian
      ? 'Adatta automaticamente l\'aspetto in base alla modalità chiara o scura del sistema operativo.'
      : 'Automatically match appearance with operating system dark/light mode.';
  String get selectActiveTheme => isItalian ? 'Seleziona tema attivo:' : 'Select Active Theme:';
  String get defaultDarkTheme => isItalian ? 'Tema scuro predefinito:' : 'Default Dark Theme:';
  String get defaultLightTheme => isItalian ? 'Tema chiaro predefinito:' : 'Default Light Theme:';
  String get importThemeBtn =>
      isItalian ? 'Importa tema JSON (VSCode / PiFrame)' : 'Import JSON Theme (VSCode / PiFrame)';
  String get openThemeEditorBtn => isItalian ? 'Editor temi' : 'Theme Editor';

  // Theme Editor
  String get themeEditorTitle => isItalian ? 'Editor temi personalizzati' : 'Custom Theme Editor';
  String get themeEditorSubtitle => isItalian
      ? 'Crea un nuovo tema a partire da uno esistente, personalizzane i componenti grafici e salvalo con un nome.'
      : 'Create a new theme based on an existing one, customize visual components, and save with a custom name.';
  String get baseThemeLabel => isItalian ? 'Tema di partenza' : 'Starting Theme';
  String get themeNameLabel => isItalian ? 'Nome tema' : 'Theme Name';
  String get themeNameHint => isItalian ? 'Es. Mio tema scuro' : 'E.g. My Custom Dark';
  String get themeVariantLabel => isItalian ? 'Variante' : 'Variant';
  String get variantDark => isItalian ? 'Scuro' : 'Dark';
  String get variantLight => isItalian ? 'Chiaro' : 'Light';
  String get previewLabel => isItalian ? 'Anteprima componenti' : 'Component Preview';
  String get saveThemeAction => isItalian ? 'Salva e applica tema' : 'Save & Apply Theme';

  // Theme Editor component categories
  String get catSurfaces => isItalian ? 'Superfici & Sfondo' : 'Surfaces & Background';
  String get catAccents => isItalian ? 'Accenti & Focus' : 'Accents & Focus';
  String get catText => isItalian ? 'Tipografia & Testi' : 'Typography & Text';
  String get catAgent => isItalian ? 'Stati agente' : 'Agent States';
  String get catSyntax => isItalian ? 'Evidenziazione sintassi' : 'Syntax Highlighting';

  // Startup Update Notification
  String get updateNoticeTitle => isItalian ? 'Aggiornamenti rilevati' : 'Updates Available';
  String get updateNoticePi => isItalian ? 'Nuova versione di Pi CLI disponibile' : 'New Pi CLI version available';
  String get updateNoticePackages => isItalian ? 'pacchetti con aggiornamenti' : 'packages with updates';
  String get updateNoticeOpenSettings => isItalian ? 'Dettagli / Aggiorna' : 'Details / Update';
  String get updateNoticeDismiss => isItalian ? 'Ignora' : 'Dismiss';

  // Changelog Popup
  String changelogTitle(String version) =>
      isItalian ? 'Novità in PiFrame v$version' : 'What\'s new in PiFrame v$version';
  String get changelogSubtitle => isItalian
      ? 'Ecco le principali novità e correzioni introdotte in questa versione:'
      : 'Here are the key features and fixes introduced in this release:';
  String get changelogFeaturesTitle => isItalian ? 'Nuove Funzionalità' : 'New Features';
  String get changelogFixesTitle => isItalian ? 'Correzioni di Bug' : 'Bug Fixes';
  String get changelogNoChanges => isItalian
      ? 'Miglioramenti generali delle prestazioni e della stabilità.'
      : 'General performance and stability improvements.';
  String get changelogGotIt => isItalian ? 'Ho capito' : 'Got it';
  String get viewChangelog => isItalian ? 'Note di rilascio' : 'Release notes';

  // Composer settings & shortcuts
  String get composerSectionTitle => 'Composer';
  String get sendWithEnterTitle => isItalian ? 'Invia con Enter' : 'Send with Enter';
  String get sendWithEnterSubtitle => isItalian
      ? 'Quando attivo, premi Invio per inviare e Shift+Invio per una nuova riga. Quando disattivato, usa Ctrl+Invio per inviare e Invio per andare a capo.'
      : 'When enabled, press Enter to send and Shift+Enter for a new line. When disabled, use Ctrl+Enter to send and Enter for a new line.';
  String get composerSendTooltipSendWithEnter => isItalian ? 'Invia prompt (Invio)' : 'Send prompt (Enter)';
  String get composerSendTooltipDefault => isItalian ? 'Invia prompt (Ctrl+Invio)' : 'Send prompt (Ctrl+Enter)';
  String get composerSteerTooltipSendWithEnter =>
      isItalian ? 'Steer: interrompe e applica (Invio)' : 'Steer: interrupt and apply (Enter)';
  String get composerSteerTooltipDefault =>
      isItalian ? 'Steer: interrompe e applica (Ctrl+Invio)' : 'Steer: interrupt and apply (Ctrl+Enter)';

  String composerSendTooltip({required bool sendWithEnter}) =>
      sendWithEnter ? composerSendTooltipSendWithEnter : composerSendTooltipDefault;

  String composerSteerTooltip({required bool sendWithEnter}) =>
      sendWithEnter ? composerSteerTooltipSendWithEnter : composerSteerTooltipDefault;

  // Reduced motion
  String get reducedMotionSectionTitle => isItalian ? 'Movimento ridotto' : 'Reduce motion';
  String get reducedMotionTitle => isItalian ? 'Riduci animazioni' : 'Reduce animations';
  String get reducedMotionSubtitle => isItalian
      ? 'Usa dissolvenze invece di movimenti, ferma le animazioni in loop e rimuove gli effetti di scorrimento. Si applica anche quando il sistema operativo chiede di ridurre il movimento.'
      : 'Use fades instead of movement, stop looping animations and remove slide effects. Also applies when the operating system asks to reduce motion.';

  // Nerd stats
  String get nerdStatsSectionTitle => isItalian ? 'Statistiche tecniche' : 'Technical stats';
  String get nerdStatsTitle => isItalian ? 'Statistiche tecniche' : 'Technical stats';
  String get nerdStatsSubtitle => isItalian
      ? 'Mostra le statistiche di sistema (CPU, RAM, disco, GPU) e i frame al secondo (FPS) in tempo reale nella barra del titolo.'
      : 'Show real-time system metrics (CPU, RAM, disk, GPU) and frames per second (FPS) in the title bar.';

  // Git branch browser
  String get branchChipTooltip => isItalian ? 'Cambia ramo Git' : 'Switch Git branch';
  String get branchPickerTitle => isItalian ? 'Passa a un altro ramo' : 'Switch branch';
  String get branchPickerSearchHint => isItalian ? 'Cerca ramo...' : 'Search branches...';
  String get branchPickerNoBranches => isItalian ? 'Nessun ramo trovato' : 'No branches found';
  String get branchPickerLoading => isItalian ? 'Caricamento rami...' : 'Loading branches...';
  String get branchPickerError => isItalian ? 'Impossibile caricare i rami' : 'Failed to load branches';
  String get branchPickerRetry => isItalian ? 'Riprova' : 'Retry';
  String get branchPickerCurrentBranch => isItalian ? 'Ramo corrente' : 'Current branch';
  String get workspaceDirtyDialogTitle => isItalian ? 'Modifiche non salvate' : 'Uncommitted Changes';
  String workspaceDirtyDialogMessage(int changedFiles, int untrackedFiles) => isItalian
      ? 'Hai $changedFiles file modificati e $untrackedFiles non tracciati. Il cambio di ramo è bloccato per proteggere le tue modifiche.'
      : 'You have $changedFiles modified and $untrackedFiles untracked files. Switching branch is blocked to protect your changes.';
  String get stashAndSwitchBtn => isItalian ? 'Salva nello stash e cambia' : 'Stash changes and switch';
  String branchSwitched(String branch) => isItalian ? 'Passato al ramo $branch' : 'Switched to $branch';
  String branchSwitchedStashNotice(String stashMessage) => isItalian
      ? 'Le tue modifiche sono state salvate nello stash: $stashMessage'
      : 'Your changes were stashed: $stashMessage';
  String get branchSwitchFailedTitle => isItalian ? 'Cambio di ramo non riuscito' : 'Branch switch failed';
  String stashRetainedSafeNotice(String stashMessage) => isItalian
      ? 'Le tue modifiche sono al sicuro nello stash: $stashMessage'
      : 'Your changes are safe in the stash: $stashMessage';
  String get branchSwitchAgentWorking => isItalian
      ? 'Impossibile cambiare ramo mentre l\'agente sta lavorando'
      : 'Cannot switch branch while the agent is working';
  String get branchNotFound => isItalian ? 'Ramo non trovato' : 'Branch not found';
  String get branchInvalidName => isItalian ? 'Nome del ramo non valido' : 'Invalid branch name';
  // A branch checked out in another worktree of the repository (#175).
  String branchPickerInWorktree(String folder) => isItalian ? 'Nel worktree $folder' : 'In worktree $folder';
  String get branchInWorktreeTitle => isItalian ? 'Ramo in un altro worktree' : 'Branch in another worktree';
  String branchInWorktreeMessage(String branch, String folder) => isItalian
      ? '$branch è già attivo in un altro worktree, in $folder. Git permette di attivare un ramo in una sola cartella alla volta: apri quella cartella in una nuova sessione per lavorarci.'
      : '$branch is checked out in another worktree, at $folder. Git lets a branch be checked out in only one folder at a time: open that folder in a new session to work on it.';
  String branchInWorktreeBrokenMessage(String branch, String folder) => isItalian
      ? '$branch è attivo nel worktree in $folder, ma Git non riesce a seguirne i collegamenti, per esempio perché li ha scritti Git di un altro sistema. Riparali per usarlo di nuovo; i file nella cartella restano come sono.'
      : "$branch is checked out in the worktree at $folder, but Git cannot follow that worktree's links, for example because Git on another system wrote them. Repair them to use it again; the files in the folder stay as they are.";
  String branchInWorktreeMissingMessage(String branch, String folder) => isItalian
      ? '$branch era attivo in un worktree in $folder, che non esiste più. Rimuovi il suo riferimento rimasto per passare al ramo qui.'
      : '$branch was checked out in a worktree at $folder, which no longer exists. Remove its leftover record to switch to the branch here.';
  String get branchWorktreeOpenAction => isItalian ? 'Apri in una nuova sessione' : 'Open in new session';
  String get branchWorktreeRepairAction => isItalian ? 'Ripara worktree' : 'Repair worktree';
  String get branchWorktreePruneAction => isItalian ? 'Rimuovi e cambia ramo' : 'Remove and switch';
  String get branchWorktreeRepairFailed =>
      isItalian ? 'Riparazione del worktree non riuscita' : 'Worktree repair failed';
  // The worktree the repository and Git Changes panes show (#176).
  String get worktreePickerTooltip =>
      isItalian ? 'Mostra un altro worktree di questo repository' : 'Show another worktree of this repository';
  String get worktreeSessionFolder => isItalian ? 'Cartella della sessione' : 'Session folder';
  String get worktreeShownTag => 'Worktree';
  String get worktreeBackToSessionFolder =>
      isItalian ? 'Torna alla cartella della sessione' : 'Back to the session folder';
  String get worktreeDetached => isItalian ? 'HEAD distaccato' : 'detached HEAD';
  String get worktreeBrokenLinks => isItalian ? 'collegamenti interrotti' : 'links broken';
  String get worktreeMissing => isItalian ? 'cartella mancante' : 'folder missing';
  String get worktreeSwitchUnsaved => isItalian
      ? 'Salva o annulla le modifiche prima di cambiare cartella'
      : 'Save or discard your edits before showing another folder';
  String agentWorkingInWorktree(String folder) =>
      isItalian ? "L'agente sta lavorando in $folder" : 'Agent is working in $folder';
  String get agentWorktreeShowAction => isItalian ? 'Mostra' : 'Show';
  String get agentWorktreeDismissTooltip => isItalian ? 'Chiudi avviso' : 'Dismiss';
  String get agentWorktreeMark =>
      isItalian ? "L'agente ha scritto in questo worktree" : 'The agent wrote to this worktree';
  String get worktreeGone => isItalian
      ? 'Il worktree mostrato non è più disponibile: torno alla cartella della sessione'
      : 'The worktree shown is no longer available: back to the session folder';

  // Step Grouping settings & transcript headers
  String get stepGroupingSectionTitle => isItalian ? 'Raggruppamento passaggi' : 'Step grouping';

  String get stepGroupingModeOff => isItalian ? 'Disattivato' : 'Off';
  String get stepGroupingModeOffDescription => isItalian
      ? 'Mostra tutti i messaggi singolarmente nel flusso normale.'
      : 'Show all messages individually in the normal stream.';

  String get stepGroupingModeWithThinking => isItalian ? 'Con ragionamento' : 'With thinking';
  String get stepGroupingModeWithThinkingDescription => isItalian
      ? 'Raggruppa solo i turni che contengono blocchi di ragionamento.'
      : 'Group turns only when thinking blocks are present.';

  String get stepGroupingModeAlways => isItalian ? 'Sempre' : 'Always';
  String get stepGroupingModeAlwaysDescription => isItalian
      ? 'Raggruppa qualsiasi turno con passaggi intermedi o chiamate a strumenti.'
      : 'Group any turn with intermediate steps or tool calls.';

  String get stepGroupingModeFull => isItalian ? 'Completo (Full)' : 'Full';
  String get stepGroupingModeFullDescription => isItalian
      ? 'Comprime tutti i passaggi e le risposte non finali in un unico gruppo, mostrando solo la risposta finale.'
      : 'Compacts all steps and non-final answers into a single group, showing only the final answer.';

  String stepGroupingModeLabel(StepGroupingMode mode) {
    switch (mode) {
      case StepGroupingMode.off:
        return stepGroupingModeOff;
      case StepGroupingMode.withThinking:
        return stepGroupingModeWithThinking;
      case StepGroupingMode.always:
        return stepGroupingModeAlways;
      case StepGroupingMode.full:
        return stepGroupingModeFull;
    }
  }

  String stepGroupingModeDescription(StepGroupingMode mode) {
    switch (mode) {
      case StepGroupingMode.off:
        return stepGroupingModeOffDescription;
      case StepGroupingMode.withThinking:
        return stepGroupingModeWithThinkingDescription;
      case StepGroupingMode.always:
        return stepGroupingModeAlwaysDescription;
      case StepGroupingMode.full:
        return stepGroupingModeFullDescription;
    }
  }

  String get stepGroupingAutoCollapseTitle => isItalian ? 'Comprimi automaticamente' : 'Auto-collapse';
  String get stepGroupingAutoCollapseSubtitle => isItalian
      ? 'Comprime automaticamente il gruppo di passaggi al termine dell\'elaborazione.'
      : 'Automatically collapse the step group when the turn finishes.';

  String get stepGroupingShowIntermediateAnswersTitle =>
      isItalian ? 'Risposte intermedie visibili' : 'Show intermediate answers';
  String get stepGroupingShowIntermediateAnswersSubtitle => isItalian
      ? 'Mostra le risposte e il ragionamento dell\'agente tra i gruppi di passaggi.'
      : 'Display agent reasoning and answers between step groups.';

  // Step group headers & labels
  String get stepGroupWorking => isItalian ? 'Elaborazione…' : 'Working…';

  String stepGroupCompletedIn(int n, String s) => isItalian
      ? (n == 1 ? 'Completato 1 passaggio in $s' : 'Completati $n passaggi in $s')
      : (n == 1 ? 'Completed 1 step in $s' : 'Completed $n steps in $s');

  String stepGroupCompleted(int n) => isItalian
      ? (n == 1 ? 'Completato 1 passaggio' : 'Completati $n passaggi')
      : (n == 1 ? 'Completed 1 step' : 'Completed $n steps');

  String stepGroupFinished(int n) => isItalian
      ? (n == 1 ? 'Terminato con 1 passaggio' : 'Terminato con $n passaggi')
      : (n == 1 ? 'Finished with 1 step' : 'Finished with $n steps');

  String stepGroupStoppedWithErrors(int n) => isItalian
      ? (n == 1 ? 'Interrotto con errori dopo 1 passaggio' : 'Interrotto con errori dopo $n passaggi')
      : (n == 1 ? 'Stopped with errors after 1 step' : 'Stopped with errors after $n steps');

  String stepGroupStopped(int n) => isItalian
      ? (n == 1 ? 'Interrotto dopo 1 passaggio' : 'Interrotto dopo $n passaggi')
      : (n == 1 ? 'Stopped after 1 step' : 'Stopped after $n steps');

  String get stepGroupSomeStepsFailed => isItalian ? 'Alcuni passaggi sono falliti' : 'Some steps failed';

  String get stepGroupShowAll => isItalian ? 'Mostra tutti' : 'Show all';
  String get stepGroupShowLess => isItalian ? 'Mostra meno' : 'Show less';
  String stepGroupShowAllSteps(int n) => isItalian ? 'Mostra tutti i passaggi ($n)' : 'Show all steps ($n)';
  String get stepGroupInput => isItalian ? 'Input' : 'Input';
  String get stepGroupOutput => isItalian ? 'Output' : 'Output';

  // Agents tab
  String get agentsTitle => isItalian ? 'Configurazione agenti e sottoagenti' : 'Agent & Subagent Configuration';
  String get agentsSubtitle => isItalian
      ? 'Gestisci modelli predefiniti, livelli di thinking e quote di contesto per la sessione principale e i sottoagenti.'
      : 'Manage default models, thinking levels, and context limits for primary sessions and subagents.';
  String get agentsGlobalNote => isItalian
      ? 'Nota: le modifiche si applicano a Pi a livello globale (incluse le sessioni da terminale) e alle NUOVE sessioni o esecuzioni di sottoagenti.'
      : 'Note: changes apply to Pi globally (including terminal sessions) and to NEW sessions or subagent runs.';
  String get agentsNoPackagesTitle =>
      isItalian ? 'Nessun pacchetto di sottoagenti installato' : 'No subagent package installed';
  String get agentsNoPackagesDesc => isItalian
      ? 'Installa un pacchetto di sottoagenti come pi-subagents (nicobailon) o @tintinweb/pi-subagents usando la scheda PACCHETTI o da terminale con "pi install pi-subagents". Consulta il README per maggiori dettagli.'
      : 'Install a subagent package such as pi-subagents (nicobailon) or @tintinweb/pi-subagents using the PACKAGES tab or terminal with "pi install pi-subagents". See the README for details.';
  String get agentsWarningsTitle => isItalian ? 'Avvisi di configurazione' : 'Configuration warnings';
  String get agentsSessionDefaultsTitle => isItalian ? 'Default per nuove sessioni' : 'Defaults for new sessions';
  String get agentsSessionDefaultsSubtitle => isItalian
      ? 'Modello e livello di thinking predefiniti per le nuove sessioni primarie di Pi.'
      : 'Default model and thinking level for new primary Pi sessions.';
  String get agentsSubagentDefaultsTitle => isItalian ? 'Default sottoagenti' : 'Subagent defaults';
  String get agentsSubagentDefaultsSubtitle => isItalian
      ? 'Impostazioni globali ereditate dai sottoagenti in assenza di override specifici.'
      : 'Global defaults inherited by subagents when no specific override is set.';
  String get agentsDefaultModel => isItalian ? 'Modello predefinito' : 'Default model';
  String get agentsThinkingLevel => isItalian ? 'Livello di thinking' : 'Thinking level';
  String get agentsFallbackAgent => isItalian ? 'Agente di fallback (tintinweb)' : 'Fallback agent (tintinweb)';
  String get agentsListTitle => isItalian ? 'Elenco agenti' : 'Agents List';
  String get agentsListSubtitle => isItalian
      ? 'Configura modello, thinking e quote di contesto per ciascun agente.'
      : 'Configure model, thinking, and context limit per agent.';
  String get agentsTableHeaderName => isItalian ? 'Agente' : 'Agent';
  String get agentsTableHeaderModel => isItalian ? 'Modello' : 'Model';
  String get agentsTableHeaderThinking => 'Thinking';
  String get agentsTableHeaderContext => isItalian ? 'Contesto' : 'Context';
  String get agentsPackagesLabel => isItalian ? 'Pacchetti:' : 'Packages:';
  String get agentsContextSingleTierTooltip =>
      isItalian ? 'Il modello ha un solo livello di contesto' : 'Model has a single context tier';
  String get agentsModelUnavailableWarning =>
      isItalian ? 'Non disponibile con le credenziali attuali' : 'Not available with current credentials';
  String get agentsResetField => isItalian ? 'Reimposta' : 'Reset';
  String get agentsDiscard => isItalian ? 'Annulla' : 'Discard';
  String get agentsSave => isItalian ? 'Salva modifiche' : 'Save changes';
  String get agentsSaving => isItalian ? 'Salvataggio...' : 'Saving...';
  String get agentsSaveSuccess =>
      isItalian ? 'Configurazione agenti salvata con successo.' : 'Agent configuration saved successfully.';
  String get agentsReadOnlyNotice => isItalian
      ? 'Accesso remoto: la configurazione degli agenti è in sola lettura.'
      : 'Remote access: agent configuration is read-only.';
  String get agentsReload => isItalian ? 'Ricarica' : 'Reload';
  String get agentsNotAvailableShort => isItalian ? 'n/d' : 'N/A';

  // Side Conversation
  String get sideConversationTitle => isItalian ? 'Conversazione laterale' : 'Side conversation';
  String get sideReadOnlyBadge => isItalian ? 'Laterale · sola lettura' : 'Side · read-only';
  String get sideNotPartOfMain =>
      isItalian ? 'Non fa parte della conversazione principale' : 'Not part of the main conversation';
  String get sideSlashDescription =>
      isItalian ? 'Conversazione laterale in sola lettura' : 'Read-only side conversation';
  String get sideInsertIntoComposer => isItalian ? 'Inserisci nel composer' : 'Insert into composer';
  String get sideInsertedIntoComposer => isItalian ? 'Inserito nel composer' : 'Inserted into composer';
  String get sideCloseConfirmTitle => isItalian ? 'Chiudi conversazione laterale' : 'Close side conversation';
  String get sideCloseConfirmContent => isItalian
      ? 'Nessun dato andrà perso nella conversazione principale.'
      : 'Nothing is lost from the main conversation.';
  String sideViewGone(String title) => isItalian
      ? '“$title” si è chiusa insieme a questa conversazione laterale.'
      : '“$title” closed with this side conversation.';
  String get sideClosedNoticeIdle =>
      isItalian ? 'Conversazione laterale chiusa per inattività.' : 'Side conversation closed due to inactivity.';
  String get sideClosedNoticeParentClosed => isItalian
      ? 'Conversazione laterale chiusa perché la sessione genitore è stata chiusa.'
      : 'Side conversation closed because the parent session was closed.';
  String get sideClosedNoticeError =>
      isItalian ? 'Conversazione laterale chiusa a causa di un errore.' : 'Side conversation closed due to an error.';
  String get sideClosedNoticeUser => isItalian ? 'Conversazione laterale chiusa.' : 'Side conversation closed.';
  String get sideMiniComposerHint => isItalian ? 'Fai una domanda laterale...' : 'Ask a side question...';
  String get sideStopTooltip => isItalian ? 'Interrompi risposta' : 'Stop response';
  String get sideCloseTooltip => isItalian ? 'Chiudi conversazione laterale' : 'Close side conversation';
  String get sideBackTooltip => isItalian ? 'Torna alla chat' : 'Back to chat';
  String get sideToggleActionTitle => isItalian ? 'Conversazione laterale' : 'Side conversation';
  String get sideToggleActionSubtitle => isItalian
      ? 'Apri o chiudi il pannello laterale di sola lettura'
      : 'Open or toggle read-only side conversation panel';
  String get sideConversationError => isItalian ? 'Errore conversazione laterale' : 'Side conversation error';
  String get sideOpening => isItalian ? 'Apertura conversazione laterale...' : 'Opening side conversation...';
  String get sideNewConversationTooltip => isItalian ? 'Nuova conversazione laterale' : 'New side conversation';
  String get sideAllConversationsTitle => isItalian ? 'Conversazioni laterali' : 'Side conversations';
}

final appStringsProvider = Provider<AppStrings>((ref) {
  final lang = ref.watch(appLanguageProvider);
  return AppStrings(lang);
});
