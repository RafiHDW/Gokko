import 'dart:ui' show Locale;

import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_languages.dart';

/// The language a new install opens in: the device's own when the app has it.
///
/// It is remembered on the very first start. An install without the marker is
/// older than this rule and stays in English until its user picks a language,
/// whatever the device speaks.
abstract final class StartLanguage {
  static const settingKey = 'language';

  /// It describes this install, so it is neither backed up nor restored nor
  /// synced.
  static const markerKey = 'gz_new_install_language';

  /// Only for an install [SwipeRegenerationDefault.markNewInstall] found new.
  static Future<void> remember(
    SharedPreferences prefs,
    Locale deviceLocale,
  ) async {
    final code = deviceLocale.languageCode.toLowerCase();
    if (code == fallbackAppLanguage || !appLanguages.containsKey(code)) return;
    await prefs.setString(markerKey, code);
  }

  /// What an install without a chosen language uses.
  static String of(SharedPreferences prefs) {
    final code = prefs.get(markerKey);
    return code is String && appLanguages.containsKey(code)
        ? code
        : fallbackAppLanguage;
  }

  /// The language came from the device: nobody chose it, so it must not reach
  /// another device as a choice.
  static bool isUnchosen(SharedPreferences prefs) =>
      !prefs.containsKey(settingKey) && prefs.containsKey(markerKey);
}
