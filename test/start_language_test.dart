// A new install opens in the device's language; everyone who had the app
// before keeps the one they had, chosen or not.
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/services/backup/backup_sync_history.dart';
import 'package:glaze_flutter/core/services/start_language.dart';
import 'package:glaze_flutter/core/services/swipe_regeneration_default.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';

const _key = StartLanguage.settingKey;
const _marker = StartLanguage.markerKey;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('start_language'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<SharedPreferences> prefs([Map<String, Object> values = const {}]) {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  /// What `main` does at every start.
  Future<void> start(SharedPreferences p, Locale device) async {
    final isNew = await SwipeRegenerationDefault.markNewInstall(
      preferences: p,
      dataDir: dir.path,
    );
    if (isNew) await StartLanguage.remember(p, device);
  }

  String language(SharedPreferences p) =>
      AppSettingsPreferences.read(p).language;

  for (final (device, expected) in [
    (const Locale('zh', 'CN'), 'zh'),
    (const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'), 'zh'),
    (const Locale('ru', 'RU'), 'ru'),
    (const Locale('en', 'GB'), 'en'),
    (const Locale('de', 'DE'), 'en'),
  ]) {
    test('a new install on a $device device opens in $expected', () async {
      final p = await prefs();
      await start(p, device);
      expect(language(p), expected);
      expect(p.containsKey(_key), isFalse);
      // Later starts do not follow the device any more.
      await start(p, const Locale('ru'));
      expect(language(p), expected);
    });
  }

  test('an existing user stays in English on a Chinese device', () async {
    final p = await prefs({
      'enterToSend': false,
      SwipeRegenerationDefault.markerKey: true,
    });
    await start(p, const Locale('zh'));
    expect(language(p), 'en');
  });

  test('a choice wins, and a reset goes back to the start language', () async {
    final p = await prefs({_marker: 'zh'});
    final before = AppSettingsPreferences.read(p);
    await AppSettingsPreferences.writeChanges(
      p,
      before: before,
      after: before.copyWith(language: 'en'),
    );
    expect(language(p), 'en');
    await AppSettingsPreferences.removeAll(p);
    expect(language(p), 'zh');
  });

  test('the device language does not travel as a choice', () async {
    expect(BackupSyncHistory.deviceLocal(_marker), isTrue);
    final p = await prefs({_marker: 'zh'});
    expect(AppSettingsPreferences.encodeForSync(p).containsKey(_key), isFalse);
    await AppSettingsPreferences.applyPartial(p, {'enterToSend': true});
    expect(p.containsKey(_key), isFalse);
    // A language picked on another device still arrives.
    await AppSettingsPreferences.applyPartial(p, {_key: 'ru'});
    expect(language(p), 'ru');
    expect(AppSettingsPreferences.encodeForSync(p)[_key], 'ru');
  });
}
