import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/features/settings/app_settings_provider.dart';

/// Battery Saver UI is an on/off toggle defaulting to **off**. The
/// `batterySaverMode` key stays in SharedPreferences so cloud sync stays
/// compatible; legacy `system` values and missing modes migrate to `off`, while
/// explicit `on` and `off` choices are preserved.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<AppSettings> readWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return AppSettingsPreferences.read(await SharedPreferences.getInstance());
  }

  test('a fresh install defaults to off', () async {
    final settings = await readWith({});
    expect(settings.batterySaverMode, BatterySaverMode.off);
    expect(settings.batterySaver, isFalse);
  });

  test('a removed system mode migrates to off', () async {
    final settings = await readWith({
      'batterySaverMode': 'system',
      'batterySaver': true,
    });
    expect(settings.batterySaverMode, BatterySaverMode.off);
    expect(settings.batterySaver, isFalse);
  });

  test('the old bool-only default migrates to off', () async {
    final settings = await readWith({'batterySaver': true});
    expect(settings.batterySaverMode, BatterySaverMode.off);
    expect(settings.batterySaver, isFalse);
  });

  test('an install that turned it on explicitly stays on', () async {
    final settings = await readWith({'batterySaverMode': 'on'});
    expect(settings.batterySaverMode, BatterySaverMode.on);
    expect(settings.batterySaver, isTrue);
  });

  test('an explicit mode wins over the legacy bool', () async {
    final settings = await readWith({
      'batterySaver': true,
      'batterySaverMode': 'off',
    });
    expect(settings.batterySaverMode, BatterySaverMode.off);
    expect(settings.batterySaver, isFalse);
  });

  test('a mode name this build does not know keeps the local value', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await AppSettingsPreferences.write(
      prefs,
      const AppSettings(batterySaverMode: BatterySaverMode.on),
    );

    await AppSettingsPreferences.applyPartial(prefs, {
      'batterySaverMode': 'system',
    });

    expect(
      AppSettingsPreferences.read(prefs).batterySaverMode,
      BatterySaverMode.on,
    );
  });

  test('a known mode from a partial restore is applied', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await AppSettingsPreferences.write(prefs, const AppSettings());

    await AppSettingsPreferences.applyPartial(prefs, {
      'batterySaverMode': 'on',
    });

    expect(
      AppSettingsPreferences.read(prefs).batterySaverMode,
      BatterySaverMode.on,
    );
    expect(AppSettingsPreferences.read(prefs).batterySaver, isTrue);
  });

  test('parse accepts on/off and refuses system or invalid values', () {
    expect(BatterySaverMode.parse('system'), isNull);
    expect(BatterySaverMode.parse(' ON '), BatterySaverMode.on);
    expect(BatterySaverMode.parse('off'), BatterySaverMode.off);
    expect(BatterySaverMode.parse('true'), isNull);
    expect(BatterySaverMode.parse(1), isNull);
    expect(BatterySaverMode.parse(null), isNull);
  });
}
