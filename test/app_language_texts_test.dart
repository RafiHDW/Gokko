import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/services/memory_prompt_presets.dart';
import 'package:glaze_flutter/core/services/summary_prompt_presets.dart';
import 'package:glaze_flutter/features/chat/bridge/message_control_labels.dart';
import 'package:glaze_flutter/shared/utils/time_formatter.dart';

import 'helpers/pump_localized.dart';

/// Texts that are put together outside a widget follow the app language.
void main() {
  test('the chat page is sent every word it has a label for', () {
    final page = File(
      'assets/chat_webview/renderer/control_labels.js',
    ).readAsStringSync();
    final body = page.substring(
      page.indexOf('const labels = {'),
      page.indexOf('};'),
    );
    final defaults = {
      for (final match in RegExp(
        r"^\s+(\w+): '(.*)',\r?$",
        multiLine: true,
      ).allMatches(body))
        match[1]!: match[2]!,
    };
    expect(defaults.length, greaterThan(40));

    // Without EasyLocalization `.tr()` hands back the key.
    final keys = messageControlLabels();
    expect(keys.keys.toSet(), defaults.keys.toSet());

    final en =
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>;
    // A value the page fills in has to be there under the name it uses.
    Set<String> values(String text) => {
      for (final match in RegExp(r'\{\w*\}').allMatches(text)) match[0]!,
    };
    for (final MapEntry(key: label, value: key) in keys.entries) {
      expect(en[key], isA<String>(), reason: label);
      expect(
        values(en[key] as String),
        values(defaults[label]!),
        reason: label,
      );
    }
  });

  test('built-in prompts are named in every language', () {
    final en =
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>;
    for (final preset in [
      ...MemoryPromptPresets.builtIn,
      ...SummaryPromptPresets.builtIn,
      ...SummaryMergePromptPresets.builtIn,
      ...SummaryShortenPromptPresets.builtIn,
    ]) {
      expect(en[preset.labelKey], preset.label, reason: preset.key);
      expect(preset.toJson().keys, ['key', 'label', 'prompt']);
    }
    const own = MemoryPromptPreset(key: 'k', label: 'Mine', prompt: 'p');
    expect(own.displayLabel, 'Mine');
  });

  final created = DateTime(2026, 7, 15, 14, 30).millisecondsSinceEpoch;
  int ago(Duration age) => DateTime.now().subtract(age).millisecondsSinceEpoch;

  for (final (code, words) in [
    ('en', ['now', '12m', '5h', '3d', '2w', '1h 5m', '2m 3s', '4s']),
    (
      'ru',
      [
        'сейчас',
        '12 мин',
        '5 ч',
        '3 дн.',
        '2 нед.',
        '1 ч 5 мин',
        '2 мин 3 с',
        '4 с',
      ],
    ),
    ('zh', ['刚刚', '12 分钟', '5 小时', '3 天', '2 周', '1 小时 5 分', '2 分 3 秒', '4 秒']),
  ]) {
    testWidgets('ages, durations and dates in $code', (tester) async {
      await pumpLocalized(tester, const SizedBox(), locale: Locale(code));
      // The texts are read on another isolate, and the last test's language
      // stays until they are in.
      for (
        var i = 0;
        i < 100 && !'page_language_tag'.tr().startsWith(code);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect([
        formatSessionTimeAgo(ago(Duration.zero)),
        formatSessionTimeAgo(ago(const Duration(minutes: 12))),
        formatSessionTimeAgo(ago(const Duration(hours: 5))),
        formatSessionTimeAgo(ago(const Duration(days: 3))),
        formatSessionTimeAgo(ago(const Duration(days: 15))),
        formatDuration(3900),
        formatDuration(123),
        formatDuration(4),
      ], words);
      expect(formatOriginPreview('created', created), switch (code) {
        'ru' => matches(r'^Создан 15 июл\. 2026.*, 14:30$'),
        'zh' => equals('创建于 2026年7月15日 14:30'),
        _ => equals('Created on 14:30, Jul 15, 2026'),
      });
    });
  }
}
