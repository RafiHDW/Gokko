import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/constants/app_languages.dart';

/// Every language has to say everything English says. A missing key shows its
/// raw name on screen, and a lost `{}` drops the number or name it stood for.
void main() {
  final en = _strings('en');

  test('every translation file is a language the app offers', () {
    final files = {
      for (final file in Directory('assets/translations').listSync())
        file.uri.pathSegments.last,
    };
    expect(files, {
      for (final code in appLanguages.keys) ...{
        '$code.json',
        'glossary_$code.json',
      },
    });
  });

  for (final code in appLanguages.keys.where((code) => code != 'en')) {
    final other = _strings(code);

    group(code, () {
      test('has the same texts as English', () {
        // Russian counts in more forms than English does.
        bool extraPlural(String key) =>
            _pluralForms.any((form) => key.endsWith('.$form')) &&
            en.containsKey('${key.substring(0, key.lastIndexOf('.'))}.other');
        expect(en.keys.toSet().difference(other.keys.toSet()), isEmpty);
        expect(
          other.keys
              .where((key) => !en.containsKey(key))
              .where((key) => !extraPlural(key)),
          isEmpty,
        );
        expect(
          other.keys.where((key) => other[key]!.trim().isEmpty),
          en.keys.where((key) => en[key]!.trim().isEmpty),
        );
      });

      test('keeps the placeholders, markup and line breaks', () {
        final wrong = <String>[];
        for (final MapEntry(:key, :value) in other.entries) {
          final original = en[key];
          if (original == null || _reworded.contains('$code.$key')) continue;
          for (final pattern in _fixed) {
            final want = _all(pattern, original), got = _all(pattern, value);
            // "One item" may keep its number: in Russian the same form counts
            // 21 and 31.
            final counted = key.endsWith('.one')
                ? _all(
                    pattern,
                    en['${key.substring(0, key.length - 4)}.other']!,
                  )
                : want;
            if (!listEquals(got, want) && !listEquals(got, counted)) {
              wrong.add('$key: $got instead of $want');
            }
          }
        }
        expect(wrong, isEmpty, reason: wrong.join('\n'));
      });
    });
  }
}

const _pluralForms = {'zero', 'one', 'two', 'few', 'many', 'other'};

/// Texts broken into lines differently on purpose, checked by eye.
const _reworded = {'ru.about_description'};

/// What a translation has to carry over unchanged.
final _fixed = [
  // {}, {name}, {{char}}
  RegExp(r'\{\{[^{}]*\}\}|\{\w*\}'),
  RegExp(r'</?[a-z][^<>]*>'),
  RegExp(r'\*\*'),
  RegExp(r'\n'),
];

List<String> _all(RegExp pattern, String text) =>
    [for (final m in pattern.allMatches(text)) m.group(0)!]..sort();

/// The file as `group.key` → text.
Map<String, String> _strings(String code) {
  final out = <String, String>{};
  void walk(String path, Object? value) {
    if (value is Map) {
      value.forEach((k, v) => walk(path.isEmpty ? '$k' : '$path.$k', v));
    } else {
      out[path] = '$value';
    }
  }

  walk(
    '',
    jsonDecode(File('assets/translations/$code.json').readAsStringSync()),
  );
  return out;
}
