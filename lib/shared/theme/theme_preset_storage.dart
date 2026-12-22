import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../application/sync_theme_store.dart';
import 'theme_preset.dart';
import 'theme_preset_compat.dart';
import 'tavo_theme_css.dart';
import 'theme_settings_schema.dart';

/// Themes picked per device brightness, used while [followSystem] is on.
@immutable
class ThemeSlots {
  const ThemeSlots({
    required this.followSystem,
    required this.lightPresetId,
    required this.darkPresetId,
  });

  final bool followSystem;
  final String lightPresetId;
  final String darkPresetId;

  @override
  bool operator ==(Object other) =>
      other is ThemeSlots &&
      other.followSystem == followSystem &&
      other.lightPresetId == lightPresetId &&
      other.darkPresetId == darkPresetId;

  @override
  int get hashCode => Object.hash(followSystem, lightPresetId, darkPresetId);
}

abstract interface class ThemePresetStore {
  Future<List<ThemePreset>> loadAll();
  Future<String> loadActiveId();
  Future<void> saveAll(List<ThemePreset> presets);
  Future<ThemePreset> importFromFile(String path);
  Future<void> addPreset(ThemePreset preset);
  Future<void> removePreset(String id);
  Future<void> setActive(String id);

  /// Null until the slots are first saved.
  Future<ThemeSlots?> loadSlots();
  Future<void> saveSlots(ThemeSlots slots);
}

class ThemePresetStorage implements SyncThemePresetStore, ThemePresetStore {
  static const _presetsKey = 'theme_presets';
  static const _activeKey = 'theme_active_preset';
  static const _followSystemKey = 'theme_follow_system';
  static const _lightSlotKey = 'theme_light_preset';
  static const _darkSlotKey = 'theme_dark_preset';

  final SharedPreferences _prefs;
  ThemePresetStorage(this._prefs);

  static Future<ThemePresetStorage> create() async {
    final prefs = await SharedPreferences.getInstance();
    return ThemePresetStorage(prefs);
  }

  // Index the same snapshot used to decode the presets. A restore may
  // replace the preference without recreating this store.
  String? _indexedJson;
  Set<String> _savedIds = {};

  ThemePresetCompat get savedChoices {
    final raw = _prefs.get(_presetsKey);
    return ThemePresetCompat(raw is String ? _decodePresets(raw) : const []);
  }

  List<ThemePreset> _decodePresets(String raw) {
    final Object? rows;
    try {
      rows = jsonDecode(raw);
    } on FormatException {
      // Offer the built-ins without rewriting an unreadable archive.
      return [];
    }
    if (rows is! List) return [];
    final presets = <ThemePreset>[];
    for (final row in rows.whereType<Map<String, dynamic>>()) {
      try {
        final preset = themePresetFromStoredJson(row);
        if (preset.id.isNotEmpty) presets.add(preset);
      } on Object {
        // A damaged entry must not hide the other restored themes.
      }
    }
    return presets;
  }

  @override
  Future<List<ThemePreset>> loadAll() async {
    final raw = _prefs.getString(_presetsKey);
    final presets = raw == null ? <ThemePreset>[] : _decodePresets(raw);
    _indexedJson = raw;
    _savedIds = {for (final p in presets) p.id};
    // Never infer ownership of an accent from its hex value. In particular,
    // both the original blue and cherry can be deliberate selections.
    final fresh =
        raw == null &&
        ![
          _activeKey,
          _lightSlotKey,
          _darkSlotKey,
          _followSystemKey,
          'theme_accent',
          'theme_mode',
          'chatLayout',
        ].any(_prefs.containsKey);
    if (!_savedIds.contains('default')) {
      presets.insert(0, fresh ? kGlazeDefault : _legacyFallback());
    }
    if (!_savedIds.contains(kMaterialYouPresetId)) {
      presets.insert(
        presets.indexWhere((p) => p.id == 'default') + 1,
        _materialYouPreset,
      );
    }
    if (fresh) await saveAll(presets);
    return presets;
  }

  // JS backups can store these separately from the list of presets.
  // Only consult them when no saved Default exists.
  ThemePreset _legacyFallback() {
    final accent = _prefs.get('theme_accent');
    final hex = accent is String
        ? accent.trim().replaceFirst(RegExp(r'^#'), '')
        : '';
    return _legacyDefault.copyWith(
      accentColor: RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)
          ? '#$hex'
          : _legacyDefault.accentColor,
      themeMode: switch (_prefs.get('theme_mode')) {
        0 || kThemeModeLight => kThemeModeLight,
        kThemeModeSystem => kThemeModeSystem,
        _ => kThemeModeDark,
      },
      chatLayout: _prefs.get('chatLayout') == 'bubble' ? 'bubble' : 'default',
    );
  }

  Future<String> _validId(String id) async {
    if (id == 'default' || id == kMaterialYouPresetId) return id;
    if (_indexedJson != _prefs.getString(_presetsKey)) await loadAll();
    return _savedIds.contains(id) ? id : 'default';
  }

  @override
  Future<String> loadActiveId() async {
    final id = _prefs.getString(_activeKey) ?? 'default';
    final resolved = await _validId(id);
    if (resolved != id) await saveActiveId(resolved);
    return resolved;
  }

  @override
  Future<void> saveAll(List<ThemePreset> presets) async {
    await _prefs.setString(
      _presetsKey,
      jsonEncode(presets.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> saveActiveId(String id) async {
    await _prefs.setString(_activeKey, id);
  }

  @override
  Future<ThemeSlots?> loadSlots() async {
    final light = _prefs.getString(_lightSlotKey);
    final dark = _prefs.getString(_darkSlotKey);
    if (light == null &&
        dark == null &&
        !_prefs.containsKey(_followSystemKey)) {
      return null;
    }
    final active = _prefs.getString(_activeKey) ?? 'default';
    final normalizedLight = await _validId(light ?? active);
    final normalizedDark = await _validId(dark ?? active);
    final slots = ThemeSlots(
      followSystem: _prefs.getBool(_followSystemKey) ?? false,
      lightPresetId: normalizedLight,
      darkPresetId: normalizedDark,
    );
    if (normalizedLight != light || normalizedDark != dark) {
      await saveSlots(slots);
    }
    return slots;
  }

  @override
  Future<void> saveSlots(ThemeSlots slots) async {
    await _prefs.setBool(_followSystemKey, slots.followSystem);
    await _prefs.setString(_lightSlotKey, slots.lightPresetId);
    await _prefs.setString(_darkSlotKey, slots.darkPresetId);
  }

  @override
  Future<ThemePreset> importFromFile(String path) async {
    final file = File(path);
    final bytes = await file.readAsBytes();
    final archive = _tryDecodeArchive(bytes);
    if (archive != null) {
      final archiveJson = _readThemeJsonFromArchive(archive);
      if (archiveJson != null) {
        return _fromThemeJson(archiveJson, archive: archive);
      }
    }

    final content = utf8.decode(bytes);
    final json = _decodeJsonObject(content);
    return _fromThemeJson(json);
  }

  Future<ThemePreset> importFromJson(String jsonStr) async {
    final json = _decodeJsonObject(jsonStr);
    return _fromThemeJson(json);
  }

  Map<String, dynamic> _decodeJsonObject(String content) {
    final value = jsonDecode(content);
    if (value is! Map) {
      throw const FormatException('Theme file must contain a JSON object');
    }
    return value.map((key, value) => MapEntry(key.toString(), value));
  }

  ThemePreset _fromThemeJson(Map<String, dynamic> json, {Archive? archive}) {
    final isSillyCradle = json['_type'] == 'silly_cradle_theme';
    final isTavo = json['spec'] == 'tavo_theme_v1';
    final isMoonlit = json['moonlitEchoesPreset'] == true;
    final isSillyTavern = _isSillyTavernTheme(json);
    if (!isSillyCradle &&
        !isTavo &&
        !isMoonlit &&
        !isSillyTavern &&
        json.containsKey('accentColor') == false) {
      throw const FormatException('Not a valid theme file');
    }

    if (isTavo) {
      return _withLayout(
        _fromTavoThemeJson(json, archive: archive),
        json,
        archive,
      );
    }
    if (isMoonlit) {
      return _withLayout(_fromMoonlitThemeJson(json), json, archive);
    }
    if (isSillyTavern) {
      return _withLayout(_fromSillyTavernThemeJson(json), json, archive);
    }

    final id = 'imported_${DateTime.now().millisecondsSinceEpoch}';
    final name = json['name'] as String? ?? 'Imported Theme';

    final stripped = Map<String, dynamic>.from(json)
      ..remove('_type')
      ..remove('id')
      ..remove('name');

    stripped['id'] = id;
    stripped['name'] = name;
    if (stripped['themeValues'] is! Map<String, dynamic>) {
      stripped.remove('themeValues');
    }
    if (stripped['layoutSettings'] is! String) {
      stripped.remove('layoutSettings');
    }

    return _withLayout(themePresetFromStoredJson(stripped), json, archive);
  }

  /// A layout part larger than this is dropped rather than imported: the page
  /// refuses templates over 128 KiB, and a theme file has no business carrying
  /// more than a few screens of markup.
  static const _maxLayoutPart = 256 * 1024;

  /// Attaches the theme's own layout (docs/THEME_LAYOUTS.md). Each part is
  /// either written inline or is the path of a file in the theme archive.
  ThemePreset _withLayout(
    ThemePreset preset,
    Map<String, dynamic> json,
    Archive? archive,
  ) {
    final raw = json['layout'];
    if (raw is! Map) return preset;
    final chrome = _asMap(raw['chrome']);

    String part(Object? value) {
      if (value is! String) return '';
      final text = _resolveLayoutText(value, archive);
      if (text == null || text.length > _maxLayoutPart) return '';
      return text;
    }

    // Flat layout fields (what export writes) win for any part the nested
    // object does not spell out.
    String pick(List<Object?> values, String current) {
      for (final value in values) {
        if (value != null) return part(value);
      }
      return current;
    }

    return preset.copyWith(
      layoutMessage: pick([raw['message']], preset.layoutMessage),
      layoutCss: pick([raw['css']], preset.layoutCss),
      layoutContentCss: pick([
        raw['contentCss'],
        chrome['contentCss'],
      ], preset.layoutContentCss),
      layoutHeader: pick([
        raw['header'],
        chrome['header'],
      ], preset.layoutHeader),
      layoutComposer: pick([
        raw['composer'],
        chrome['composer'],
      ], preset.layoutComposer),
      layoutDrawerCard: pick([
        raw['drawerCard'],
        chrome['card'],
      ], preset.layoutDrawerCard),
      layoutDrawerTab: pick([
        raw['drawerTab'],
        chrome['tab'],
      ], preset.layoutDrawerTab),
      layoutChromeCss: pick([
        raw['chromeCss'],
        chrome['css'],
      ], preset.layoutChromeCss),
      layoutSettings:
          _settingsPart(raw['settings'], archive) ?? preset.layoutSettings,
    );
  }

  /// The theme's own Chat-screen settings (theme_settings_schema.dart): the
  /// declaration itself, or the path of a JSON file in the archive. Null
  /// when the theme declares none; '' when what it declares is unusable.
  String? _settingsPart(Object? value, Archive? archive) {
    if (value == null) return null;
    String? text;
    if (value is Map || value is List) {
      text = jsonEncode(value);
    } else if (value is String) {
      text = _resolveLayoutText(value, archive);
    }
    if (text == null || text.length > _maxLayoutPart) return '';
    final schema = ThemeSettingsSchema.parse(text);
    return schema == null || schema.isEmpty ? '' : text;
  }

  /// A layout part: the file's text when [value] names a file in [archive],
  /// otherwise the value itself. Null for a path that is not in the archive.
  String? _resolveLayoutText(String value, Archive? archive) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    if (archive != null) {
      final entry = _findArchiveFile(archive, trimmed);
      if (entry != null && entry.isFile) {
        return utf8.decode(entry.content as List<int>);
      }
    }
    // Inline text: markup, CSS or a template expression has these.
    if (trimmed.contains('<') ||
        trimmed.contains('{') ||
        trimmed.contains('\n')) {
      return value;
    }
    // A path (the archive could not resolve it, or there is no archive).
    if (trimmed.length < 260 &&
        RegExp(r'^[\w.\- /]+\.[a-z0-9]+$').hasMatch(trimmed)) {
      return null;
    }
    return value;
  }

  bool _isSillyTavernTheme(Map<String, dynamic> json) {
    const markers = [
      'main_text_color',
      'blur_tint_color',
      'user_mes_blur_tint_color',
      'bot_mes_blur_tint_color',
    ];
    return json['name'] is String &&
        markers.where(json.containsKey).length >= 3;
  }

  ThemePreset _fromMoonlitThemeJson(Map<String, dynamic> json) {
    final settings = _asMap(json['settings']);
    if (settings.isEmpty) {
      throw const FormatException('Moonlit Echoes theme has no settings');
    }
    final accent = _cssColor(settings['customThemeColor']) ?? '#C42A4A';
    final ui = _cssColor(settings['customTopBarColor']);
    final text = _cssColor(settings['customThemeColor2']);
    final userBubble = _cssColorWithAlpha(settings['customBgColor1']);
    final charBubble = _cssColorWithAlpha(settings['customBgColor2']);
    final shell = _parseCssColor(settings['sheldBackgroundColor']);

    return ThemePreset(
      id: 'imported_${DateTime.now().millisecondsSinceEpoch}',
      name: json['presetName'] is String
          ? json['presetName'] as String
          : 'Imported Moonlit Theme',
      author: 'Moonlit Echoes',
      themeMode: _guessThemeModeFromCss(
        settings['customTopBarColor'] ?? settings['sheldBackgroundColor'],
      ),
      accentColor: accent,
      uiColor: ui,
      bgColor: shell?.hex,
      userBubbleColor: userBubble,
      charBubbleColor: charBubble,
      userTextColor: text,
      charTextColor: text,
      uiTextColor: text,
      elementOpacity: shell?.alpha ?? 0.8,
      elementBlur: _cssNumber(settings['sheldBlurStrength']) ?? 0,
      chatFontSize: _cssNumber(settings['messageTextFontSize']) ?? 'system',
    );
  }

  ThemePreset _fromSillyTavernThemeJson(Map<String, dynamic> json) {
    final mainText = _cssColor(json['main_text_color']);
    final italic = _cssColor(json['italics_text_color']);
    final quote = _cssColor(json['quote_text_color']);
    final ui = _parseCssColor(json['blur_tint_color']);
    final border = _parseCssColor(json['border_color']);
    final userBubble = _cssColorWithAlpha(json['user_mes_blur_tint_color']);
    final charBubble = _cssColorWithAlpha(json['bot_mes_blur_tint_color']);

    return ThemePreset(
      id: 'imported_${DateTime.now().millisecondsSinceEpoch}',
      name: json['name'] as String,
      author: 'SillyTavern',
      themeMode: _guessThemeModeFromCss(json['blur_tint_color']),
      accentColor: quote ?? border?.hex ?? '#C42A4A',
      uiColor: ui?.hex,
      bgColor: _cssColor(json['chat_tint_color']),
      elementOpacity: ui?.alpha ?? 0.8,
      elementBlur: _asDouble(json['blur_strength']) ?? 0,
      userBubbleColor: userBubble,
      charBubbleColor: charBubble,
      userTextColor: mainText,
      charTextColor: mainText,
      userItalicColor: italic,
      charItalicColor: italic,
      userQuoteColor: quote,
      charQuoteColor: quote,
      uiTextColor: mainText,
      borderWidth: _asDouble(json['shadow_width']) ?? 1,
      borderColor: border?.hex,
      borderOpacity: border?.alpha ?? 0.1,
      showUserAvatar: !(_asBool(json['hideChatAvatars_enabled']) ?? false),
      showCharAvatar: !(_asBool(json['hideChatAvatars_enabled']) ?? false),
      hideMessageId: !(_asBool(json['mesIDDisplay_enabled']) ?? true),
      hideGenerationTime: !(_asBool(json['timer_enabled']) ?? true),
      hideTokenCount: !(_asBool(json['message_token_count_enabled']) ?? true),
    );
  }

  ({String hex, double alpha})? _parseCssColor(Object? value) {
    if (value is! String) return null;
    final hexColor = _parseHexColor(value.trim());
    if (hexColor != null) return hexColor;
    final match = RegExp(
      r'^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*(\d*\.?\d+))?\s*\)$',
      caseSensitive: false,
    ).firstMatch(value.trim());
    if (match == null) return null;
    final r = int.parse(match.group(1)!).clamp(0, 255);
    final g = int.parse(match.group(2)!).clamp(0, 255);
    final b = int.parse(match.group(3)!).clamp(0, 255);
    final alpha = (double.tryParse(match.group(4) ?? '1') ?? 1)
        .clamp(0.0, 1.0)
        .toDouble();
    final hex =
        '#${r.toRadixString(16).padLeft(2, '0')}'
                '${g.toRadixString(16).padLeft(2, '0')}'
                '${b.toRadixString(16).padLeft(2, '0')}'
            .toUpperCase();
    return (hex: hex, alpha: alpha);
  }

  /// `#rgb`, `#rgba`, `#rrggbb` and `#rrggbbaa`: CSS writes the alpha last.
  ({String hex, double alpha})? _parseHexColor(String value) {
    final match = RegExp(
      r'^#([0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$',
      caseSensitive: false,
    ).firstMatch(value);
    if (match == null) return null;
    var digits = match.group(1)!.toUpperCase();
    if (digits.length < 6) digits = digits.split('').map((d) => d + d).join();
    return (
      hex: '#${digits.substring(0, 6)}',
      alpha: digits.length == 8
          ? int.parse(digits.substring(6), radix: 16) / 255
          : 1.0,
    );
  }

  String? _cssColor(Object? value) => _parseCssColor(value)?.hex;

  String? _cssColorWithAlpha(Object? value) {
    final color = _parseCssColor(value);
    if (color == null) return null;
    final alpha = (color.alpha * 255).round().clamp(0, 255);
    if (alpha == 255) return color.hex;
    return '#${alpha.toRadixString(16).padLeft(2, '0').toUpperCase()}'
        '${color.hex.substring(1)}';
  }

  double? _cssNumber(Object? value) {
    if (value is num) return value.toDouble();
    if (value is! String) return null;
    return double.tryParse(
      RegExp(r'-?\d+(?:\.\d+)?').firstMatch(value)?.group(0) ?? '',
    );
  }

  String _guessThemeModeFromCss(Object? value) {
    final color = _parseCssColor(value);
    if (color == null) return 'dark';
    final hex = color.hex.substring(1);
    final r = int.parse(hex.substring(0, 2), radix: 16);
    final g = int.parse(hex.substring(2, 4), radix: 16);
    final b = int.parse(hex.substring(4, 6), radix: 16);
    final luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
    return luminance > 0.55 ? 'light' : 'dark';
  }

  Archive? _tryDecodeArchive(Uint8List bytes) {
    try {
      return ZipDecoder().decodeBytes(bytes, verify: true);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _readThemeJsonFromArchive(Archive archive) {
    try {
      final themeEntry = archive.findFile('theme.json');
      if (themeEntry == null || !themeEntry.isFile) return null;
      final content = utf8.decode(themeEntry.content as List<int>);
      return jsonDecode(content) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  ThemePreset _fromTavoThemeJson(
    Map<String, dynamic> json, {
    Archive? archive,
  }) {
    final id = 'imported_${DateTime.now().millisecondsSinceEpoch}';
    final name = json['name'] as String? ?? 'Imported Tavo Theme';

    final background = _asMap(json['background']);
    final console = _asMap(json['console']);
    final thinking = _asMap(json['thinking']);
    final statusBar = _asMap(json['status_bar']);
    final userBubble = _asMap(json['user_bubble']);
    final characterBubble = _asMap(json['character_bubble']);
    final userFont = _asMap(json['user_bubble_font']);
    final characterFont = _asMap(json['character_bubble_font']);
    final userAvatar = _asMap(json['user_avatar']);
    final characterAvatar = _asMap(json['character_avatar']);
    final groupUserAvatar = _asMap(json['group_user_avatar']);
    final groupCharacterAvatar = _asMap(json['group_character_avatar']);
    final bubbleDisplayType = json['bubble_display_type'] as String?;
    final displayMode = json['display_mode'] as String?;

    final bgColorInt = _asInt(background['color']);
    final consoleBgInt = _asInt(console['color']);
    final thinkingBgInt = _asInt(thinking['backgroundColor']);
    final statusBgInt = _asInt(statusBar['backgroundColor']);
    final uiColorInt =
        consoleBgInt ?? statusBgInt ?? thinkingBgInt ?? bgColorInt;
    final userBubbleInt = _asInt(userBubble['color']);
    final charBubbleInt = _asInt(characterBubble['color']);
    final uiTextColorInt = _firstNonNullInt([
      _asInt(console['fontColor']),
      _asInt(statusBar['color']),
      _asInt(thinking['color']),
    ]);
    final uiTextGrayColorInt = _firstNonNullInt([
      _asInt(console['placeholderColor']),
      _asInt(statusBar['color']),
      _asInt(thinking['color']),
    ]);

    final bgColor = _hexOrNull(bgColorInt);
    final uiColor = _hexOrNull(uiColorInt);
    final accent =
        _hexOrNull(userBubbleInt) ??
        _hexOrNull(_asInt(console['sendColor'])) ??
        '#C42A4A';
    final bgImage = _resolveBackgroundImage(
      background['image'] as String?,
      archive,
    );
    final useAvatarBackground = _asBool(background['charAvatar']) ?? false;
    // Tavo stores image visibility; Glaze darkens the background instead.
    final bgOpacity =
        _asDouble(background['imageOpacity']) ??
        _opacityFromArgb(bgColorInt) ??
        0.85;
    final bgDim = (1.0 - bgOpacity).clamp(0.0, 1.0).toDouble();
    final bgBlur = _asDouble(background['blur']) ?? 0;
    final elementBlur =
        _firstNonNullDouble([
          _asDouble(console['blur']),
          _averageDouble(
            _asDouble(userBubble['blur']),
            _asDouble(characterBubble['blur']),
          ),
        ]) ??
        12;
    final elementOpacity = _averageOpacity([
      consoleBgInt,
      statusBgInt,
      thinkingBgInt,
    ]);
    final borderColor =
        _hexOrNull(statusBgInt) ?? _hexOrNull(uiTextGrayColorInt) ?? uiColor;
    final borderOpacity = ((elementOpacity * 0.3).clamp(0.08, 0.25)).toDouble();
    final themeMode = _guessThemeMode(bgColorInt ?? uiColorInt);
    final chatLayout = _mapChatLayout(
      bubbleDisplayType: bubbleDisplayType,
      displayMode: displayMode,
    );
    final uiFontSize = _firstNonNullDouble([
      _asDouble(console['fontSize']),
      _asDouble(statusBar['fontSize']),
      _asDouble(thinking['fontSize']),
    ]);
    final chatFontSize = _averageFontSize(
      _asDouble(userFont['fontSize']),
      _asDouble(characterFont['fontSize']),
    );
    final borderWidth = _borderWidthFromOpacity(elementOpacity);
    final uiFontWeight =
        _firstNonNullInt([
          _normalizeFontWeight(console['fontWeight']),
          _normalizeFontWeight(statusBar['fontWeight']),
          _normalizeFontWeight(thinking['fontWeight']),
        ]) ??
        400;
    final userMessageFontWeight =
        _normalizeFontWeight(userFont['fontWeight']) ?? 400;
    final charMessageFontWeight =
        _normalizeFontWeight(characterFont['fontWeight']) ?? 400;
    final userBubbleRadius = _asDouble(userBubble['radius']) ?? 18;
    final charBubbleRadius = _asDouble(characterBubble['radius']) ?? 18;

    var preset = ThemePreset(
      id: id,
      name: name,
      author: 'Tavo',
      themeMode: themeMode,
      accentColor: accent,
      bgDim: bgDim,
      bgBlur: bgBlur,
      elementOpacity: elementOpacity.clamp(0.0, 1.0).toDouble(),
      elementBlur: elementBlur,
      uiColor: uiColor,
      bgColor: bgColor,
      chatLayout: chatLayout,
      userBubbleColor: _hexOrNull(userBubbleInt),
      charBubbleColor: _hexOrNull(charBubbleInt),
      userQuoteColor: _hexOrNull(_asInt(userFont['quoteColor'])),
      charQuoteColor: _hexOrNull(_asInt(characterFont['quoteColor'])),
      userTextColor: _hexOrNull(_asInt(userFont['color'])),
      charTextColor: _hexOrNull(_asInt(characterFont['color'])),
      userItalicColor: _hexOrNull(_asInt(userFont['toneColor'])),
      charItalicColor: _hexOrNull(_asInt(characterFont['toneColor'])),
      uiFontSize: uiFontSize ?? 'system',
      uiFontWeight: uiFontWeight,
      chatFontSize: chatFontSize,
      userMessageFontWeight: userMessageFontWeight,
      charMessageFontWeight: charMessageFontWeight,
      uiTextColor: _hexOrNull(uiTextColorInt),
      uiTextGrayColor: _hexOrNull(uiTextGrayColorInt),
      borderWidth: borderWidth,
      borderColor: borderColor,
      borderOpacity: borderOpacity,
      userBubbleRadius: userBubbleRadius,
      charBubbleRadius: charBubbleRadius,
      showUserAvatar:
          _asBool(userAvatar['avatar']) ??
          _asBool(groupUserAvatar['avatar']) ??
          true,
      showCharAvatar:
          _asBool(characterAvatar['avatar']) ??
          _asBool(groupCharacterAvatar['avatar']) ??
          true,
      showUserName:
          _asBool(userAvatar['name']) ??
          _asBool(groupUserAvatar['name']) ??
          true,
      showCharName:
          _asBool(characterAvatar['name']) ??
          _asBool(groupCharacterAvatar['name']) ??
          true,
      bgImage: bgImage,
      chatBgMode: useAvatarBackground ? 'avatar' : 'inherit',
    );

    // Tavo's own CSS (docs.tavoai.dev/en/guides/theme-development). Its
    // public selectors exist as aliases on the page, so the rules pass
    // through after being sorted into the three sheets Glaze has.
    final customCss = json['custom_css'];
    if (customCss is String && customCss.trim().isNotEmpty) {
      final parts = splitTavoCss(
        customCss,
        assetUrl: archive == null
            ? null
            : (path) => _readArchiveFileAsDataUri(archive, path),
      );
      preset = preset.copyWith(
        layoutCss: parts.page,
        layoutContentCss: parts.content,
        layoutChromeCss: parts.chrome,
      );
    }
    return preset;
  }

  Map<String, dynamic> _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((key, value) => MapEntry(key.toString(), value));
    }
    return const <String, dynamic>{};
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  double? _asDouble(Object? value) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return null;
  }

  bool? _asBool(Object? value) {
    if (value is bool) return value;
    return null;
  }

  int? _normalizeFontWeight(Object? value) {
    final raw = _asInt(value);
    if (raw == null) return null;
    if (raw <= 9) {
      return (raw * 100).clamp(100, 900);
    }
    return ((raw ~/ 100) * 100).clamp(100, 900);
  }

  int? _firstNonNullInt(List<int?> values) {
    for (final value in values) {
      if (value != null) return value;
    }
    return null;
  }

  double? _firstNonNullDouble(List<double?> values) {
    for (final value in values) {
      if (value != null) return value;
    }
    return null;
  }

  String? _hexOrNull(int? argb) {
    if (argb == null) return null;
    final hex = argb.toRadixString(16).padLeft(8, '0').toUpperCase();
    final a = hex.substring(0, 2);
    final rgb = hex.substring(2);
    return a == 'FF' ? '#$rgb' : '#$hex';
  }

  double? _opacityFromArgb(int? argb) {
    if (argb == null) return null;
    return ((argb >> 24) & 0xFF) / 255.0;
  }

  String _guessThemeMode(int? argb) {
    if (argb == null) return 'dark';
    final r = (argb >> 16) & 0xFF;
    final g = (argb >> 8) & 0xFF;
    final b = argb & 0xFF;
    final luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
    return luminance > 0.55 ? 'light' : 'dark';
  }

  double _averageFontSize(double? a, double? b) {
    if (a != null && b != null) return (a + b) / 2;
    return a ?? b ?? 14;
  }

  double? _averageDouble(double? a, double? b) {
    if (a != null && b != null) return (a + b) / 2;
    return a ?? b;
  }

  double _averageOpacity(List<int?> argbValues) {
    final values = argbValues
        .map(_opacityFromArgb)
        .whereType<double>()
        .toList(growable: false);
    if (values.isEmpty) return 0.8;
    final sum = values.fold<double>(0, (total, value) => total + value);
    return sum / values.length;
  }

  String _mapChatLayout({
    required String? bubbleDisplayType,
    required String? displayMode,
  }) {
    final bubble = bubbleDisplayType?.toLowerCase();
    final display = displayMode?.toLowerCase();
    if (bubble == 'bubble' || display == 'bubble') {
      return 'bubble';
    }
    return 'default';
  }

  double _borderWidthFromOpacity(double elementOpacity) {
    if (elementOpacity >= 0.75) return 1;
    if (elementOpacity >= 0.45) return 1.25;
    return 1.5;
  }

  String? _resolveBackgroundImage(String? value, Archive? archive) {
    if (value == null || value.isEmpty) return null;
    if (value.startsWith('data:')) return value;
    if (archive == null) return null;
    return _readArchiveFileAsDataUri(archive, value);
  }

  String? _readArchiveFileAsDataUri(Archive archive, String path) {
    final entry = _findArchiveFile(archive, path);
    if (entry == null || !entry.isFile) return null;
    final bytes = entry.content as List<int>;
    final mime = _guessMimeType(entry.name);
    return 'data:$mime;base64,${base64Encode(bytes)}';
  }

  /// Tavo (and archives made by hand) may spell a path as `theme/assets/x`
  /// while the ZIP entry is `assets/x`; look the file up by basename too.
  ArchiveFile? _findArchiveFile(Archive archive, String path) {
    var normalized = path.trim().replaceAll('\\', '/');
    try {
      normalized = Uri.decodeFull(normalized);
    } catch (_) {
      // Keep the raw path; findFile below may still match it.
    }
    while (normalized.startsWith('./')) {
      normalized = normalized.substring(2);
    }
    final direct =
        archive.findFile(normalized) ??
        archive.findFile(normalized.replaceFirst(RegExp(r'^theme/'), ''));
    if (direct != null) return direct;
    final baseName = normalized.split('/').last;
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final name = entry.name.replaceAll('\\', '/');
      if (name == baseName || name.endsWith('/$baseName')) return entry;
    }
    return null;
  }

  String _guessMimeType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    return 'application/octet-stream';
  }

  @override
  Future<void> addPreset(ThemePreset preset) async {
    final presets = await loadAll();
    final idx = presets.indexWhere((p) => p.id == preset.id);
    if (idx >= 0) {
      presets[idx] = preset;
    } else {
      presets.add(preset);
    }
    await saveAll(presets);
  }

  @override
  Future<void> removePreset(String id) async {
    if (id == 'default' || id == kMaterialYouPresetId) return;
    final presets = await loadAll();
    presets.removeWhere((p) => p.id == id);
    await saveAll(presets);
  }

  @override
  Future<void> setActive(String id) async {
    await saveActiveId(id);
  }

  @override
  Future<List<ThemePreset>> getAll() => loadAll();

  @override
  Future<void> putAll(List<ThemePreset> presets) => saveAll(presets);
}

const _legacyDefault = ThemePreset(id: 'default', name: 'Default');

/// Built-in "Material You" theme. The accent is resolved when the theme is
/// built, so the stored `accentColor` is only a placeholder; the other fields
/// are replaced by Default's once loaded (see `ThemeNotifier`).
final _materialYouPreset = ThemePreset(
  id: kMaterialYouPresetId,
  name: 'Material You',
  accentColor: '#C42A4A',
  bgDim: 0.15,
  elementOpacity: 0.8,
  elementBlur: 12,
  chatLayout: 'default',
  borderWidth: 1,
  borderOpacity: 0.1,
  noiseOpacity: 0.03,
  noiseIntensity: 0.8,
  bgNoiseOpacity: 0.03,
  bgNoiseIntensity: 0.4,
);
