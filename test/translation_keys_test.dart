import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A key without a translation shows as the key itself.
void main() {
  Map<String, dynamic> translations(String language) =>
      jsonDecode(File('assets/translations/$language.json').readAsStringSync())
          as Map<String, dynamic>;

  test('every key written out in the code is translated', () {
    final literal = RegExp(
      r'''(['"])([A-Za-z0-9_.]+)\1\s*\.(?:tr|plural)\(|\b(?:tr|plural)\(\s*(['"])([A-Za-z0-9_.]+)\3''',
    );
    final used = <String, String>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      for (final match in literal.allMatches(file.readAsStringSync())) {
        used[match.group(2) ?? match.group(4)!] = file.path;
      }
    }
    expect(used.length, greaterThan(1000));

    for (final language in ['en', 'ru']) {
      final known = translations(language);
      expect(
        {
          for (final MapEntry(:key, :value) in used.entries)
            if (!known.containsKey(key)) key: value,
        },
        isEmpty,
        reason: 'missing in $language.json',
      );
    }
  });

  test('both languages have the same keys', () {
    expect(translations('ru').keys.toSet(), translations('en').keys.toSet());
  });

  test('the import message is written once and names the character', () {
    for (final language in ['en', 'ru']) {
      final text = File(
        'assets/translations/$language.json',
      ).readAsStringSync();
      expect('"catalog_imported":'.allMatches(text), hasLength(1));
      expect(translations(language)['catalog_imported'], contains('{name}'));
    }
  });
}
