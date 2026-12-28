import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';

/// The languages the app is translated into, by code, each under the name its
/// own speakers use. A code here needs `assets/translations/<code>.json` and
/// `glossary_<code>.json`; `test/translations_parity_test.dart` checks both.
const appLanguages = {'en': 'English', 'ru': 'Русский', 'zh': '简体中文'};

/// The system fonts for letters the app's own fonts lack, where the system
/// picks badly by itself: Flutter on Windows draws Chinese with a Japanese font
/// and fills its gaps from another one. Null leaves the choice to the system.
List<String>? systemFontFallback(Locale? locale) =>
    locale?.languageCode == 'zh' &&
        defaultTargetPlatform == TargetPlatform.windows
    ? const ['Microsoft YaHei UI', 'Microsoft YaHei']
    : null;

const fallbackAppLanguage = 'en';

final List<Locale> appLocales = List.unmodifiable(
  appLanguages.keys.map(Locale.new),
);
