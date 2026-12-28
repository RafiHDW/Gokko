import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/constants/app_languages.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';

/// Left to itself, Flutter on Windows draws Chinese with a Japanese font.
void main() {
  List<String>? fallback(String language, {String? fontFamily}) =>
      AppTheme.dark(
        const ThemePreset(id: 'default', name: 'Default'),
        fontFamily: fontFamily,
        fontFamilyFallback: systemFontFallback(Locale(language)),
      ).textTheme.bodyMedium!.fontFamilyFallback;

  testWidgets(
    'Chinese names its font on Windows, after the chosen one',
    (tester) async {
      expect(fallback('zh')!.first, 'Microsoft YaHei UI');
      expect(fallback('zh', fontFamily: kInterFontFamily), fallback('zh'));
      expect(fallback('en'), isNot(contains('Microsoft YaHei UI')));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Android chooses by itself',
    (tester) async => expect(systemFontFallback(const Locale('zh')), isNull),
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
