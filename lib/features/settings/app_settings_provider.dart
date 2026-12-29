import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_languages.dart';
import '../../core/platform/haptics.dart';
import '../../core/services/start_language.dart';
import '../../core/services/swipe_regeneration_default.dart';
import '../../core/state/shared_prefs_provider.dart';

part 'app_settings_provider.freezed.dart';

/// Default for [AppSettings.lorebookBuildChunkTokens]. The model copies every
/// entry body back out inside its JSON, so a build reply runs at least as long
/// as the text it was given: this keeps it inside the output limit common
/// providers allow, with room left for keys and JSON.
const kDefaultLorebookBuildChunkTokens = 24000;

/// Where a JanitorAI card, its hidden definition or its lorebooks are read
/// from.
///
/// * [local] — Glaze's own offscreen WebView session on janitorai.com
///   (`JanitorWebViewProxy`). Reads what the logged-in account can see and, for
///   the closed card/lorebook, captures the assembled prompt.
/// * [datacat] — datacat.run's scraped copy. No Janitor.AI account needed, but
///   it only carries what DataCat has already extracted, and its lorebooks come
///   from the character's *public* scripts only (private books are metadata
///   stubs there — see `extractCharacterBookFromScripts` in the
///   SillyTavern-CharacterLibrary reference).
enum ExtractionSource {
  local,
  datacat;

  static ExtractionSource? parse(Object? value) {
    if (value is ExtractionSource) return value;
    if (value is! String) return null;
    final normalized = value.trim().toLowerCase();
    for (final s in ExtractionSource.values) {
      if (s.name == normalized) return s;
    }
    return null;
  }
}

/// What drives the reduced-motion, reduced-blur "Battery Saver UI".
///
/// The setting is now a plain on/off toggle defaulting to [off]. The enum is
/// kept so the `batterySaverMode` preference key and cloud sync shape stay
/// unchanged; legacy `system` values migrate to [off].
enum BatterySaverMode {
  on,
  off;

  static BatterySaverMode? parse(Object? value) {
    if (value is BatterySaverMode) return value;
    if (value is! String) return null;
    final normalized = value.trim().toLowerCase();
    for (final m in BatterySaverMode.values) {
      if (m.name == normalized) return m;
    }
    return null;
  }
}

bool? _coerceBool(Object? value) {
  if (value is bool) return value;
  if (value is int) return value != 0;
  if (value is String) {
    final normalized = value.toLowerCase();
    if (normalized == '1' || normalized == 'true') return true;
    if (normalized == '0' || normalized == 'false') return false;
  }
  return null;
}

int? _coerceInt(Object? value) {
  if (value is int) return value;
  if (value is double) return value.round();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

double? _coerceDouble(Object? value) {
  if (value is int) return value.toDouble();
  if (value is double) return value;
  if (value is String) return double.tryParse(value);
  return null;
}

/// The source an upgrading install meant, read from the three split settings
/// this one replaces. The card source was Local by default and so carries no
/// choice; a Local extraction or lorebook source is the intent that survives
/// the merge. Falls back to the pre-split `extractJanitorLocally` opt-in. Null
/// when nothing was ever written, leaving the new default in charge.
ExtractionSource? _legacyJanitorSource(SharedPreferences prefs) {
  final character = ExtractionSource.parse(prefs.get('janitorCharacterSource'));
  final lorebook = ExtractionSource.parse(prefs.get('janitorLorebookSource'));
  if (character == ExtractionSource.local ||
      lorebook == ExtractionSource.local) {
    return ExtractionSource.local;
  }
  if (character != null || lorebook != null) return ExtractionSource.datacat;
  final legacy = _coerceBool(prefs.get('extractJanitorLocally'));
  if (legacy == null) return null;
  return legacy ? ExtractionSource.local : ExtractionSource.datacat;
}

/// Reads the Battery Saver choice, migrating missing, legacy bool-only, and
/// removed `system` values to [BatterySaverMode.off].
BatterySaverMode _batterySaverMode(SharedPreferences prefs) =>
    BatterySaverMode.parse(prefs.get('batterySaverMode')) ??
    BatterySaverMode.off;

final appSettingsProvider =
    AsyncNotifierProvider<AppSettingsNotifier, AppSettings>(
      AppSettingsNotifier.new,
    );

@freezed
abstract class AppSettings with _$AppSettings {
  const factory AppSettings({
    @Default(false) bool enterToSend,
    @Default(false) bool hideMessageId,
    @Default(false) bool hideGenerationTime,
    @Default(false) bool hideTokenCount,
    @Default(false) bool hideTps,
    @Default(true) bool groupDialogs,

    /// The resolved answer the whole app reads: whether the reduced UI is on
    /// right now. Derived from [batterySaverMode].
    @Default(false) bool batterySaver,

    /// What the reader chose for Battery Saver UI. Defaults to [BatterySaverMode.off].
    @Default(BatterySaverMode.off) BatterySaverMode batterySaverMode,
    @Default(false) bool hideTooltips,
    @Default(true) bool disableSwipeRegeneration,

    /// Stops the chat from following a reply down while it streams in. On by
    /// default. Sending a message still jumps to the bottom; only the per-chunk
    /// follow is off.
    @Default(true) bool disableStreamAutoScroll,

    /// Scrolls the chat up with the composer as a long message makes it
    /// taller. Off by default: the composer grows over the list instead. The
    /// keyboard opening and closing moves the list either way.
    @Default(false) bool followComposerResize,
    @Default(false) bool allowMessageScripts,

    /// Whether message HTML and CSS may load anything from the network:
    /// `<img>`/`<video>`/`<audio>` with a remote source, `url(https://…)` in
    /// CSS, `@import` and remote `@font-face`. On by default; off works like
    /// SillyTavern's "Forbid external media" — embedded `data:` media stays.
    @Default(true) bool allowExternalMedia,

    /// Whether deleting one or more chat messages asks for confirmation first.
    /// On by default: a delete also rolls back Studio trackers, MemoryBook
    /// entries and other data derived from the deleted point onward, so the
    /// user confirms before it happens. Off restores the old immediate delete.
    @Default(true) bool confirmMessageDelete,

    /// Whether deleting one message also deletes every message after it, so
    /// the chat goes on from the point before it. A multi-selection still
    /// deletes only what was selected.
    @Default(false) bool deleteFollowingMessages,
    @Default('en') String language,
    @Default(false) bool virtualKeyboardSend,
    // Retired with Our Picks. Still stored, synced and backed up so older
    // app versions sharing the same sync data keep their value.
    @Default(true) bool showOurPicks,

    /// Widest the chat column is allowed to get on desktop, in logical pixels.
    /// 0 means it fills its room; the chat column's edge is dragged to change
    /// it. Widths from the centred layout (`gz_chat_max_width`) are not read.
    @Default(0) double chatMaxWidth,

    /// Desktop (>=768px wide) three-column layout is the default on wide
    /// windows and on a tablet held in landscape; a tablet in portrait keeps the
    /// phone layout. This switch forces the phone layout back on for users who
    /// prefer it.
    @Default(false) bool forceMobileLayout,

    /// Puts the tab rail of a phone held sideways along the left edge instead
    /// of the right. Right by default: that is where the thumb of the hand
    /// holding the phone rests for most people.
    @Default(false) bool navRailLeft,
    @Default(false) bool addBlockAtTop,
    @Default(true) bool openCardAfterImport,
    @Default(true) bool hapticFeedback,
    @Default(true) bool messageVibration,

    /// Where a JanitorAI character — its catalog card, its closed definition
    /// and its closed lorebooks — is loaded and recovered from.
    ///
    /// [datacat] reads DataCat's scraped copy and needs no Janitor.AI account.
    /// [local] goes through the WebView proxy — the only way to see a card the
    /// creator restricted to logged-in visitors — and captures the assembled
    /// prompt through the signed-in session.
    ///
    /// One source for all three on purpose: loading a card from DataCat while
    /// extracting it locally is a contradiction, since a closed definition only
    /// exists inside DataCat's copy or the locally assembled prompt.
    @Default(ExtractionSource.datacat) ExtractionSource janitorSource,

    /// User-edited system prompt for the closed-lorebook build (the JanitorAI
    /// extraction flow). Empty means the built-in default
    /// (`kLorebookSystemPrompt`) is used — that is also what clearing the field
    /// in the extraction settings does.
    @Default('') String lorebookBuildPrompt,

    /// Same, for the scripted ("advanced" / Nine API) lorebook path, which asks
    /// the model to recover entries from JavaScript source instead of splitting
    /// concatenated bodies. Empty → `kLorebookSystemPromptJs`.
    @Default('') String lorebookBuildPromptJs,

    /// Connection lorebook builds run on (the closed-lorebook rebuild and the
    /// scripted-lorebook conversion). Empty means the chat's selected
    /// connection — see `resolveLorebookBuildConfig`.
    @Default('') String lorebookBuildApiConfigId,

    /// Model override for lorebook builds on that connection. Empty keeps the
    /// connection's own model.
    @Default('') String lorebookBuildModel,

    /// Most lorebook text one build request carries, in tokens; longer text is
    /// built in several requests (see `planLorebookBuild`). 0 turns the split
    /// off and sends everything in one request, however long.
    @Default(kDefaultLorebookBuildChunkTokens) int lorebookBuildChunkTokens,

    /// When on, the shuffle button opens a random character straight in the
    /// detail sheet (the classic behaviour) instead of the randomizing
    /// (Holocard) discovery overlay. Off by default.
    @Default(false) bool useStandardRandomizer,

    /// Hides the context coverage card that floats under the chat header (the
    /// memory + lorebook panel). Stored as "hide" like the other chat-surface
    /// switches, so an absent preference keeps the card on.
    @Default(false) bool hideContextCard,

    /// Draws a character's profile and chat in an accent taken from its
    /// portrait. Off by default: the selected palette is used everywhere.
    @Default(false) bool characterColors,
  }) = _AppSettings;
}

/// Canonical SharedPreferences schema for [AppSettings]. Cloud sync uses the
/// same codec as the settings provider so newly added fields cannot silently
/// be omitted from one of the two paths.
abstract final class AppSettingsPreferences {
  static const keys = <String>{
    'enterToSend',
    'hideMessageId',
    'hideGenerationTime',
    'hideTokenCount',
    'hideTps',
    'dialogGrouping',
    'batterySaver',
    'batterySaverMode',
    'hideTooltips',
    'disableSwipeRegeneration',
    'disableStreamAutoScroll',
    'followComposerResize',
    'allowMessageScripts',
    'allowExternalMedia',
    'confirmMessageDelete',
    'deleteFollowingMessages',
    'language',
    'virtualKeyboardSend',
    'showOurPicks',
    'gz_force_mobile_layout',
    'gz_nav_rail_left',
    'gz_chat_column_width',
    'addBlockAtTop',
    'openCardAfterImport',
    'hapticFeedback',
    'messageVibration',
    'janitorSource',
    'lorebookBuildPrompt',
    'lorebookBuildPromptJs',
    'lorebookBuildApiConfigId',
    'lorebookBuildModel',
    'lorebookBuildChunkTokens',
    'useStandardRandomizer',
    'hideContextCard',
    'characterColors',
  };

  static AppSettings read(SharedPreferences prefs) {
    const defaults = AppSettings();
    final savedLanguage = prefs.getString('language');
    final batterySaverMode = _batterySaverMode(prefs);
    return AppSettings(
      enterToSend:
          _coerceBool(prefs.get('enterToSend')) ?? defaults.enterToSend,
      hideMessageId:
          _coerceBool(prefs.get('hideMessageId')) ?? defaults.hideMessageId,
      hideGenerationTime:
          _coerceBool(prefs.get('hideGenerationTime')) ??
          defaults.hideGenerationTime,
      hideTokenCount:
          _coerceBool(prefs.get('hideTokenCount')) ?? defaults.hideTokenCount,
      hideTps: _coerceBool(prefs.get('hideTps')) ?? defaults.hideTps,
      groupDialogs:
          _coerceBool(prefs.get('dialogGrouping')) ?? defaults.groupDialogs,
      batterySaverMode: batterySaverMode,
      batterySaver: batterySaverMode == BatterySaverMode.on,
      hideTooltips:
          _coerceBool(prefs.get('hideTooltips')) ?? defaults.hideTooltips,
      disableSwipeRegeneration:
          _coerceBool(prefs.get('disableSwipeRegeneration')) ??
          SwipeRegenerationDefault.disabledByDefault(prefs),
      disableStreamAutoScroll:
          _coerceBool(prefs.get('disableStreamAutoScroll')) ??
          defaults.disableStreamAutoScroll,
      followComposerResize:
          _coerceBool(prefs.get('followComposerResize')) ??
          defaults.followComposerResize,
      allowMessageScripts:
          _coerceBool(prefs.get('allowMessageScripts')) ??
          defaults.allowMessageScripts,
      allowExternalMedia:
          _coerceBool(prefs.get('allowExternalMedia')) ??
          defaults.allowExternalMedia,
      confirmMessageDelete:
          _coerceBool(prefs.get('confirmMessageDelete')) ??
          defaults.confirmMessageDelete,
      deleteFollowingMessages:
          _coerceBool(prefs.get('deleteFollowingMessages')) ??
          defaults.deleteFollowingMessages,
      language: appLanguages.containsKey(savedLanguage)
          ? savedLanguage!
          : StartLanguage.of(prefs),
      virtualKeyboardSend:
          _coerceBool(prefs.get('virtualKeyboardSend')) ??
          defaults.virtualKeyboardSend,
      showOurPicks:
          _coerceBool(prefs.get('showOurPicks')) ?? defaults.showOurPicks,
      forceMobileLayout:
          _coerceBool(prefs.get('gz_force_mobile_layout')) ??
          defaults.forceMobileLayout,
      navRailLeft:
          _coerceBool(prefs.get('gz_nav_rail_left')) ?? defaults.navRailLeft,
      chatMaxWidth:
          _coerceDouble(prefs.get('gz_chat_column_width')) ??
          defaults.chatMaxWidth,
      addBlockAtTop:
          _coerceBool(prefs.get('addBlockAtTop')) ?? defaults.addBlockAtTop,
      openCardAfterImport:
          _coerceBool(prefs.get('openCardAfterImport')) ??
          defaults.openCardAfterImport,
      hapticFeedback:
          _coerceBool(prefs.get('hapticFeedback')) ?? defaults.hapticFeedback,
      messageVibration:
          _coerceBool(prefs.get('messageVibration')) ??
          defaults.messageVibration,
      janitorSource:
          ExtractionSource.parse(prefs.get('janitorSource')) ??
          _legacyJanitorSource(prefs) ??
          defaults.janitorSource,
      lorebookBuildPrompt:
          prefs.getString('lorebookBuildPrompt') ??
          defaults.lorebookBuildPrompt,
      lorebookBuildPromptJs:
          prefs.getString('lorebookBuildPromptJs') ??
          defaults.lorebookBuildPromptJs,
      lorebookBuildApiConfigId:
          prefs.getString('lorebookBuildApiConfigId') ??
          defaults.lorebookBuildApiConfigId,
      lorebookBuildModel:
          prefs.getString('lorebookBuildModel') ?? defaults.lorebookBuildModel,
      lorebookBuildChunkTokens:
          _coerceInt(prefs.get('lorebookBuildChunkTokens')) ??
          defaults.lorebookBuildChunkTokens,
      useStandardRandomizer:
          _coerceBool(prefs.get('useStandardRandomizer')) ??
          defaults.useStandardRandomizer,
      hideContextCard:
          _coerceBool(prefs.get('hideContextCard')) ?? defaults.hideContextCard,
      characterColors:
          _coerceBool(prefs.get('characterColors')) ?? defaults.characterColors,
    );
  }

  static Map<String, dynamic> encode(AppSettings settings) {
    final normalized = _normalize(settings);
    return {
      'enterToSend': normalized.enterToSend,
      'hideMessageId': normalized.hideMessageId,
      'hideGenerationTime': normalized.hideGenerationTime,
      'hideTokenCount': normalized.hideTokenCount,
      'hideTps': normalized.hideTps,
      'dialogGrouping': normalized.groupDialogs,
      'batterySaver': normalized.batterySaver,
      'batterySaverMode': normalized.batterySaverMode.name,
      'hideTooltips': normalized.hideTooltips,
      'disableSwipeRegeneration': normalized.disableSwipeRegeneration,
      'disableStreamAutoScroll': normalized.disableStreamAutoScroll,
      'followComposerResize': normalized.followComposerResize,
      'allowMessageScripts': normalized.allowMessageScripts,
      'allowExternalMedia': normalized.allowExternalMedia,
      'confirmMessageDelete': normalized.confirmMessageDelete,
      'deleteFollowingMessages': normalized.deleteFollowingMessages,
      'language': normalized.language,
      'virtualKeyboardSend': normalized.virtualKeyboardSend,
      'showOurPicks': normalized.showOurPicks,
      'gz_force_mobile_layout': normalized.forceMobileLayout,
      'gz_nav_rail_left': normalized.navRailLeft,
      'gz_chat_column_width': normalized.chatMaxWidth,
      'addBlockAtTop': normalized.addBlockAtTop,
      'openCardAfterImport': normalized.openCardAfterImport,
      'hapticFeedback': normalized.hapticFeedback,
      'messageVibration': normalized.messageVibration,
      'janitorSource': normalized.janitorSource.name,
      'lorebookBuildPrompt': normalized.lorebookBuildPrompt,
      'lorebookBuildPromptJs': normalized.lorebookBuildPromptJs,
      'lorebookBuildApiConfigId': normalized.lorebookBuildApiConfigId,
      'lorebookBuildModel': normalized.lorebookBuildModel,
      'lorebookBuildChunkTokens': normalized.lorebookBuildChunkTokens,
      'useStandardRandomizer': normalized.useStandardRandomizer,
      'hideContextCard': normalized.hideContextCard,
      'characterColors': normalized.characterColors,
    };
  }

  /// The settings as they go to other devices. A value nobody chose, only
  /// this new install starts with, stays here: another device would store it
  /// as its user's own.
  static Map<String, dynamic> encodeForSync(SharedPreferences prefs) {
    final values = encode(read(prefs));
    if (SwipeRegenerationDefault.isUnchosenNewDefault(prefs)) {
      values.remove(SwipeRegenerationDefault.settingKey);
    }
    if (StartLanguage.isUnchosen(prefs)) {
      values.remove(StartLanguage.settingKey);
    }
    return values;
  }

  static Future<void> write(SharedPreferences prefs, AppSettings settings) =>
      _writeValues(prefs, encode(settings));

  /// Writes only the preferences that differ between [before] and [after].
  static Future<void> writeChanges(
    SharedPreferences prefs, {
    required AppSettings before,
    required AppSettings after,
  }) {
    final was = encode(before);
    return _writeValues(prefs, {
      for (final MapEntry(:key, :value) in encode(after).entries)
        if (was[key] != value) key: value,
    });
  }

  static Future<void> _writeValues(
    SharedPreferences prefs,
    Map<String, dynamic> values,
  ) async {
    for (final entry in values.entries) {
      final value = entry.value;
      if (value is bool) {
        await prefs.setBool(entry.key, value);
      } else if (value is int) {
        await prefs.setInt(entry.key, value);
      } else if (value is double) {
        await prefs.setDouble(entry.key, value);
      } else if (value is String) {
        await prefs.setString(entry.key, value);
      }
    }
  }

  /// Applies only recognized, valid fields. Missing fields from older clients
  /// preserve their local values instead of resetting newly introduced prefs.
  static Future<void> applyPartial(
    SharedPreferences prefs,
    Map<String, dynamic> values,
  ) async {
    final merged = encode(read(prefs));
    for (final key in keys) {
      if (!values.containsKey(key)) continue;
      final incoming = values[key];
      final current = merged[key];
      if (current is bool) {
        final parsed = _coerceBool(incoming);
        if (parsed != null) merged[key] = parsed;
      } else if (current is int) {
        final parsed = _coerceInt(incoming);
        if (parsed != null && parsed >= 0) merged[key] = parsed;
      } else if (current is double) {
        final parsed = _coerceDouble(incoming);
        if (parsed != null) merged[key] = parsed;
      } else if (current is String && incoming is String) {
        if (_extractionSourceKeys.contains(key)) {
          // An unknown source name from a newer (or corrupted) client keeps the
          // local value rather than silently resetting it to the default.
          final parsed = ExtractionSource.parse(incoming);
          if (parsed != null) merged[key] = parsed.name;
        } else if (key == 'batterySaverMode') {
          final parsed = BatterySaverMode.parse(incoming);
          if (parsed != null) merged[key] = parsed.name;
        } else {
          merged[key] = key == 'language' && !appLanguages.containsKey(incoming)
              ? 'en'
              : incoming;
        }
      }
    }
    final result = encode(_fromMap(merged));
    // Still only this install's own start value (see [encodeForSync]).
    if (SwipeRegenerationDefault.isUnchosenNewDefault(prefs) &&
        _coerceBool(values[SwipeRegenerationDefault.settingKey]) == null) {
      result.remove(SwipeRegenerationDefault.settingKey);
    }
    if (StartLanguage.isUnchosen(prefs) &&
        values[StartLanguage.settingKey] is! String) {
      result.remove(StartLanguage.settingKey);
    }
    await _writeValues(prefs, result);
  }

  /// Keys whose value is an [ExtractionSource] name rather than free text.
  static const _extractionSourceKeys = <String>{'janitorSource'};

  /// Keys no longer written but still read once, to carry an upgrading install's
  /// choice over. Cleared alongside the live ones so a reset really resets.
  static const legacyKeys = <String>{
    'extractJanitorLocally',
    'janitorLorebookSource',
    'janitorCardSource',
    'janitorCharacterSource',
  };

  static Future<void> removeAll(SharedPreferences prefs) async {
    for (final key in {...keys, ...legacyKeys}) {
      await prefs.remove(key);
    }
  }

  static AppSettings _normalize(AppSettings settings) =>
      appLanguages.containsKey(settings.language)
      ? settings
      : settings.copyWith(language: 'en');

  static AppSettings _fromMap(Map<String, dynamic> values) {
    final batterySaverMode =
        BatterySaverMode.parse(values['batterySaverMode']) ??
        const AppSettings().batterySaverMode;
    return AppSettings(
      enterToSend: values['enterToSend'] as bool,
      hideMessageId: values['hideMessageId'] as bool,
      hideGenerationTime: values['hideGenerationTime'] as bool,
      hideTokenCount: values['hideTokenCount'] as bool,
      hideTps: values['hideTps'] as bool,
      groupDialogs: values['dialogGrouping'] as bool,
      batterySaver: batterySaverMode == BatterySaverMode.on,
      batterySaverMode: batterySaverMode,
      hideTooltips: values['hideTooltips'] as bool,
      disableSwipeRegeneration: values['disableSwipeRegeneration'] as bool,
      disableStreamAutoScroll: values['disableStreamAutoScroll'] as bool,
      followComposerResize: values['followComposerResize'] as bool,
      allowMessageScripts: values['allowMessageScripts'] as bool,
      allowExternalMedia: values['allowExternalMedia'] as bool,
      confirmMessageDelete: values['confirmMessageDelete'] as bool,
      deleteFollowingMessages: values['deleteFollowingMessages'] as bool,
      language: values['language'] as String,
      virtualKeyboardSend: values['virtualKeyboardSend'] as bool,
      showOurPicks: values['showOurPicks'] as bool,
      forceMobileLayout: values['gz_force_mobile_layout'] as bool,
      navRailLeft: values['gz_nav_rail_left'] as bool,
      chatMaxWidth: values['gz_chat_column_width'] as double,
      addBlockAtTop: values['addBlockAtTop'] as bool,
      openCardAfterImport: values['openCardAfterImport'] as bool,
      hapticFeedback: values['hapticFeedback'] as bool,
      messageVibration: values['messageVibration'] as bool,
      janitorSource:
          ExtractionSource.parse(values['janitorSource']) ??
          const AppSettings().janitorSource,
      lorebookBuildPrompt: values['lorebookBuildPrompt'] as String,
      lorebookBuildPromptJs: values['lorebookBuildPromptJs'] as String,
      lorebookBuildApiConfigId: values['lorebookBuildApiConfigId'] as String,
      lorebookBuildModel: values['lorebookBuildModel'] as String,
      lorebookBuildChunkTokens: values['lorebookBuildChunkTokens'] as int,
      useStandardRandomizer: values['useStandardRandomizer'] as bool,
      hideContextCard: values['hideContextCard'] as bool,
      characterColors: values['characterColors'] as bool,
    );
  }
}

class AppSettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() async {
    final prefs = await ref.read(sharedPreferencesProvider.future);
    final settings = AppSettingsPreferences.read(prefs);
    // Cache the toggles so the central [Haptics] gate can decide synchronously
    // in tap handlers and on message completion.
    Haptics.configure(enabled: settings.hapticFeedback);
    Haptics.configureMessageVibration(enabled: settings.messageVibration);
    return settings;
  }

  /// The last write queued by [change]. Writes run one after another, so the
  /// newest one always lands last.
  Future<void> _lastWrite = Future.value();

  /// Sets Battery Saver UI and updates the resolved bool in the same write, so
  /// the toggle and its effect never disagree.
  Future<void> setBatterySaverMode(BatterySaverMode mode) => change(
    (s) => s.copyWith(
      batterySaverMode: mode,
      batterySaver: mode == BatterySaverMode.on,
    ),
  );

  /// Applies [edit] to the latest settings. The new value shows at once and is
  /// then written, so switches flipped in quick succession are all kept.
  Future<void> change(AppSettings Function(AppSettings latest) edit) async {
    if (!state.hasValue) await future;
    final before = state.requireValue;
    final edited = edit(before);
    final after = appLanguages.containsKey(edited.language)
        ? edited
        : edited.copyWith(language: 'en');
    state = AsyncData(after);
    Haptics.configure(enabled: after.hapticFeedback);
    Haptics.configureMessageVibration(enabled: after.messageVibration);

    final prefs = ref.read(sharedPreferencesProvider.future);
    final write = _lastWrite.then(
      (_) async => AppSettingsPreferences.writeChanges(
        await prefs,
        before: before,
        after: after,
      ),
    );
    // A failed write is reported to its caller and does not stop the next one.
    _lastWrite = write.then((_) {}, onError: (_) {});
    return write;
  }

  /// Replaces every setting. To change some of them, use [change]: it cannot
  /// write back an old copy of the others.
  Future<void> save(AppSettings settings) => change((_) => settings);
}
