import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/menu/search/menu_search_index.dart';

/// The index is a hand-maintained mirror of the settings screen, so these guard
/// the two mistakes that break it silently: a duplicated highlight id, which
/// flashes the wrong row, and a settings entry that never made it into the
/// More tab's index.
///
/// Localization is not initialized here — `tr()` then returns the key itself,
/// which is all these structural checks need.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('settings entries carry unique highlight ids', () {
    final entries = buildSettingsSearchIndex();
    expect(entries, isNotEmpty);

    final ids = entries.map((e) => e.settingId).whereType<String>().toList();
    expect(ids, isNotEmpty);
    expect(ids.toSet().length, ids.length, reason: 'duplicate highlight id');

    for (final entry in entries) {
      expect(entry.title, isNotEmpty);
      expect(entry.breadcrumb, isNotEmpty);
    }
  });

  test('core settings rows are indexed on every platform', () {
    final ids = buildSettingsSearchIndex()
        .map((e) => e.settingId)
        .whereType<String>()
        .toSet();

    // The index includes core rows on every platform, even when the settings
    // screen only shows Enter to Send in a wide window.
    const expected = {
      'dialog_grouping',
      'swipe_regeneration',
      'stream_auto_scroll',
      'confirm_message_delete',
      'delete_following_messages',
      'allow_message_scripts',
      'allow_external_media',
      'virtual_keyboard_send',
      'enter_to_send',
      'battery_saver_ui',
      'language',
      'reset_settings',
      'erase_everything',
    };
    expect(
      ids.containsAll(expected),
      isTrue,
      reason: '${expected.difference(ids)}',
    );

    const removed = {
      // On the Appearance page, not the settings screen.
      'theme_mode',
      'chat_layout',
      'open_card_after_import',
      'use_standard_randomizer',
      'force_mobile_layout',
      'reveal_hidden_hotkey',
    };
    expect(ids.intersection(removed), isEmpty);
  });
}
