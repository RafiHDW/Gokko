// "Swipe to Regenerate" is on for installs made since the version arrows, and
// stays off for everyone who had the app before, chosen or not.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/services/backup/backup_sync_history.dart';
import 'package:glaze_flutter/core/services/swipe_regeneration_default.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';

const _key = SwipeRegenerationDefault.settingKey;
const _marker = SwipeRegenerationDefault.markerKey;

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('new_install'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<SharedPreferences> prefs([Map<String, Object> values = const {}]) {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  Future<void> start(SharedPreferences p) =>
      SwipeRegenerationDefault.markNewInstall(
        preferences: p,
        dataDir: dir.path,
      );
  bool swipeOn(SharedPreferences p) =>
      !AppSettingsPreferences.read(p).disableSwipeRegeneration;

  test('a new install starts with it on, at every start', () async {
    final p = await prefs();
    await start(p);
    expect(swipeOn(p), isTrue);
    // By the second start there is a database and other settings.
    File('${dir.path}/glaze.db').createSync();
    await p.setBool('devModeDefaultResetV1', true);
    await start(p);
    expect(swipeOn(p), isTrue);
    expect(p.containsKey(_key), isFalse);
  });

  test('an existing user who never touched it keeps it off', () async {
    final p = await prefs({'enterToSend': false});
    await start(p);
    expect(swipeOn(p), isFalse);
    expect(p.containsKey(_marker), isFalse);
  });

  test('a database without preferences is an existing user too', () async {
    File('${dir.path}/glaze.db').createSync();
    final p = await prefs();
    await start(p);
    expect(swipeOn(p), isFalse);
  });

  test('a choice always wins', () async {
    expect(swipeOn(await prefs({_key: true, _marker: true})), isFalse);
    expect(swipeOn(await prefs({_key: false})), isTrue);
  });

  test('changing another setting stores nothing about it', () async {
    final p = await prefs({_marker: true});
    final before = AppSettingsPreferences.read(p);
    await AppSettingsPreferences.writeChanges(
      p,
      before: before,
      after: before.copyWith(enterToSend: !before.enterToSend),
    );
    expect(p.containsKey(_key), isFalse);
  });

  test('syncing a new install does not turn it on elsewhere', () async {
    final fresh = await prefs({_marker: true});
    final payload = AppSettingsPreferences.encodeForSync(fresh);
    expect(payload.containsKey(_key), isFalse);

    final existing = await prefs({'enterToSend': false});
    await AppSettingsPreferences.applyPartial(existing, payload);
    expect(swipeOn(existing), isFalse);
  });

  test('a sync that says nothing about it changes nothing', () async {
    final p = await prefs({_marker: true});
    await AppSettingsPreferences.applyPartial(p, {'enterToSend': true});
    expect(swipeOn(p), isTrue);
    expect(p.containsKey(_key), isFalse);
    // A choice made on either side still travels.
    await AppSettingsPreferences.applyPartial(p, {_key: true});
    expect(swipeOn(p), isFalse);
    expect(AppSettingsPreferences.encodeForSync(p)[_key], isTrue);
  });

  test('a backup carries how it was, and the marker stays behind', () async {
    expect(BackupSyncHistory.deviceLocal(_marker), isTrue);
    for (final (values, disabled) in [
      (<String, Object>{_marker: true}, false),
      (<String, Object>{'enterToSend': true}, true),
    ]) {
      final backup = <String, dynamic>{};
      SwipeRegenerationDefault.addToBackup(await prefs(values), backup);
      expect(backup, {_key: disabled});
    }
  });

  test('an older backup on a new install keeps it off', () async {
    final backup = <String, dynamic>{'enterToSend': true};
    final fresh = await prefs({_marker: true});
    SwipeRegenerationDefault.completeOlderBackup(fresh, backup);
    expect(backup[_key], isTrue);
    // Not over a choice this device already has.
    final chosen = <String, dynamic>{};
    SwipeRegenerationDefault.completeOlderBackup(
      await prefs({_key: false}),
      chosen,
    );
    expect(chosen, isEmpty);
  });
}
