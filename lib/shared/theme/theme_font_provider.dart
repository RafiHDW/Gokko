import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_theme.dart';
import 'google_font_cache_service.dart';
import '../theme/theme_provider.dart';
import '../theme/theme_preset.dart';

const String _kInterAssetPath = 'assets/fonts/InterVariable.ttf';

String? _cachedInterDataUrl;
Future<String?>? _interLoadFuture;

Future<String?> _loadInterDataUrl() async {
  if (_cachedInterDataUrl != null) return _cachedInterDataUrl;
  _interLoadFuture ??= () async {
    try {
      final data = await rootBundle.load(_kInterAssetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      _cachedInterDataUrl = 'data:font/ttf;base64,${base64Encode(bytes)}';
      return _cachedInterDataUrl;
    } catch (_) {
      return null;
    }
  }();
  return _interLoadFuture;
}

/// Resolves the effective chat font mode, following the 'ui' delegation.
String _effectiveChatFontMode(ThemePreset preset) {
  if (preset.chatFontMode == 'ui') return preset.uiFontMode;
  return preset.chatFontMode;
}

/// Resolves the effective Google Font family name for chat messages.
/// When chat delegates to the UI font (`chatFontMode == 'ui'`), always use the
/// UI preset's Google Font name instead of any stale `chatGoogleFontName`.
String? _effectiveChatGoogleFontName(ThemePreset preset) {
  if (preset.chatFontMode == 'ui') return preset.googleFontName;
  return preset.chatGoogleFontName ?? preset.googleFontName;
}

class ChatFontStyle {
  final double fontSize;
  final double letterSpacing;
  final String? fontFamily;
  const ChatFontStyle({
    required this.fontSize,
    required this.letterSpacing,
    this.fontFamily,
  });
}

final chatFontStyleProvider = Provider<ChatFontStyle>((ref) {
  final preset = ref.watch(themeProvider).activePreset;
  return ChatFontStyle(
    fontSize: preset.chatFontSizeValue,
    letterSpacing: preset.chatLetterSpacing,
    fontFamily: ref.watch(chatFontFamilyProvider).value,
  );
});

final _loadedFonts = <String>{};

Uint8List? _extractFontBytes(String dataUri) {
  String base64Str;
  final commaIdx = dataUri.indexOf(',');
  if (commaIdx != -1) {
    base64Str = dataUri.substring(commaIdx + 1);
  } else {
    base64Str = dataUri;
  }

  try {
    final bytes = base64Decode(base64Str);

    // Validate: real font files start with known magic bytes
    // TrueType: 0x00 0x01 0x00 0x00
    // OpenType/CFF: 'OTTO'
    // WOFF: 'wOFF'
    // WOFF2: 'wOF2'
    // TrueType Collection: 'ttcf'
    if (bytes.length < 4) return null;
    final b0 = bytes[0], b1 = bytes[1], b2 = bytes[2], b3 = bytes[3];
    final isTtf = b0 == 0x00 && b1 == 0x01 && b2 == 0x00 && b3 == 0x00;
    final isOtf = b0 == 0x4F && b1 == 0x54 && b2 == 0x54 && b3 == 0x4F; // OTTO
    final isWoff = b0 == 0x77 && b1 == 0x4F && b2 == 0x46 && b3 == 0x46; // wOFF
    final isWoff2 =
        b0 == 0x77 && b1 == 0x4F && b2 == 0x46 && b3 == 0x32; // wOF2
    final isTtc = b0 == 0x74 && b1 == 0x74 && b2 == 0x63 && b3 == 0x66; // ttcf

    if (!isTtf && !isOtf && !isWoff && !isWoff2 && !isTtc) return null;

    return bytes;
  } catch (_) {
    return null;
  }
}

Future<String?> _loadFontFromBase64(String dataUri, String name) async {
  if (_loadedFonts.contains(name)) return name;

  try {
    final bytes = _extractFontBytes(dataUri);
    if (bytes == null) return null;

    await ui.loadFontFromList(bytes, fontFamily: name);
    _loadedFonts.add(name);
    return name;
  } catch (_) {
    return null;
  }
}

class _ResolvedFont {
  final String? family;
  final String? data;
  const _ResolvedFont({this.family, this.data});
}

/// Resolves both family name and WebView payload atomically in one future so
/// the WebView never receives a new family name paired with the previous font's
/// bytes (or vice versa).
final _resolvedChatFontProvider = FutureProvider<_ResolvedFont>((ref) async {
  final settings = ref.watch(themeProvider);
  if (settings.ignoreCustomFont) return const _ResolvedFont();
  final preset = settings.activePreset;
  final mode = _effectiveChatFontMode(preset);
  if (mode == 'glaze') {
    final data = await _loadInterDataUrl();
    return _ResolvedFont(family: kInterFontFamily, data: data);
  }
  if (mode == 'custom') {
    final inherit = preset.chatFontMode == 'ui';
    final data = inherit ? preset.customFont : preset.chatFont;
    final name = inherit ? preset.customFontName : preset.chatFontName;
    if (data == null || data.isEmpty || name == null) {
      return const _ResolvedFont();
    }
    final family = await _loadFontFromBase64(data, name);
    return _ResolvedFont(family: family, data: data);
  }
  if (mode == 'google') {
    final fontName = _effectiveChatGoogleFontName(preset);
    if (fontName == null || fontName.isEmpty) return const _ResolvedFont();
    final loaded = await GoogleFontCacheService.instance.loadFont(fontName);
    if (loaded == null) return const _ResolvedFont();
    return _ResolvedFont(family: loaded.family, data: loaded.webViewPayload);
  }
  return const _ResolvedFont();
});

final chatFontFamilyProvider = Provider<AsyncValue<String?>>((ref) {
  return ref.watch(_resolvedChatFontProvider).whenData((r) => r.family);
});

final chatFontDataProvider = Provider<AsyncValue<String?>>((ref) {
  return ref.watch(_resolvedChatFontProvider).whenData((r) => r.data);
});

/// Resolves custom UI fonts and the legacy chat chrome font payload.
final _resolvedUiFontProvider = FutureProvider<_ResolvedFont>((ref) async {
  final (ignored, mode, customFont, customFontName, googleFontName) = ref.watch(
    themeProvider.select((settings) {
      final preset = settings.activePreset;
      return (
        settings.ignoreCustomFont,
        preset.uiFontMode,
        preset.customFont,
        preset.customFontName,
        preset.googleFontName,
      );
    }),
  );
  if (ignored) return const _ResolvedFont();
  if (mode == 'glaze') {
    final data = await _loadInterDataUrl();
    return _ResolvedFont(family: kInterFontFamily, data: data);
  }
  if (mode == 'custom') {
    if (customFont == null || customFont.isEmpty || customFontName == null) {
      return const _ResolvedFont();
    }
    final family = await _loadFontFromBase64(customFont, customFontName);
    return _ResolvedFont(family: family, data: customFont);
  }
  if (mode == 'google') {
    if (googleFontName == null || googleFontName.isEmpty) {
      return const _ResolvedFont();
    }
    final loaded = await GoogleFontCacheService.instance.loadFont(
      googleFontName,
    );
    if (loaded == null) return const _ResolvedFont();
    return _ResolvedFont(family: loaded.family, data: loaded.webViewPayload);
  }
  return const _ResolvedFont();
});

final uiFontFamilyProvider = Provider<AsyncValue<String?>>((ref) {
  final (ignored, mode) = ref.watch(
    themeProvider.select(
      (s) => (s.ignoreCustomFont, s.activePreset.uiFontMode),
    ),
  );
  if (ignored) return const AsyncData(null);
  if (mode == 'glaze') return const AsyncData(kNeueMontrealFontFamily);
  return ref.watch(_resolvedUiFontProvider).whenData((r) => r.family);
});

/// The UI font's file(s) as a data URL or JSON face array, for surfaces drawn
/// outside Flutter (the chat chrome in the chat WebView). Null only for the
/// system font.
final uiFontDataProvider = Provider<AsyncValue<String?>>((ref) {
  return ref.watch(_resolvedUiFontProvider).whenData((r) => r.data);
});

/// Decoded background image bytes for native Flutter rendering. Returns null
/// when the active preset has no image. Recomputed only when the data URI
/// itself changes; `MemoryImage` caches the decoded pixels keyed by identity.
final bgImageBytesProvider = Provider<Uint8List?>((ref) {
  final preset = ref.watch(themeProvider).activePreset;
  if (!preset.hasBgImage) return null;
  return _decodeDataUri(preset.bgImage);
});

/// Decoded bytes for the chat-area custom background image
/// (`chatBgMode == 'custom'`). Null when unset or undecodable.
final chatBgImageBytesProvider = Provider<Uint8List?>((ref) {
  final preset = ref.watch(themeProvider).activePreset;
  if (!preset.hasChatBgImage) return null;
  return _decodeDataUri(preset.chatBgImage);
});

Uint8List? _decodeDataUri(String? data) {
  if (data == null) return null;
  try {
    final commaIdx = data.indexOf(',');
    if (commaIdx == -1) return null;
    return base64Decode(data.substring(commaIdx + 1));
  } catch (_) {
    return null;
  }
}
