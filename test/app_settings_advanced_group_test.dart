import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/state/build_watermark_provider.dart';
import 'package:glaze_flutter/core/state/shared_prefs_provider.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';
import 'package:glaze_flutter/features/settings/widgets/app_settings_groups.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Localization is not initialized, so `tr()` returns the key itself.
void main() {
  testWidgets('Advanced holds scripts, build info, reset and, last, erase', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(sharedPreferencesProvider.future);
    final advanced = appSettingsGroups(
      settings: const AppSettings(),
      onReset: () {},
    ).last;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: advanced.child)),
        ),
      ),
    );

    double top(String key) => tester.getTopLeft(find.text(key)).dy;
    expect(
      top('menu_allow_message_scripts'),
      lessThan(top('menu_show_build_watermark')),
    );
    expect(
      top('menu_show_build_watermark'),
      lessThan(top('settings_reset_title')),
    );
    expect(top('settings_reset_title'), lessThan(top('erase_title')));
    expect(find.text('menu_about'), findsNothing);

    // Build info starts hidden, and one tap shows it.
    expect(container.read(hideBuildWatermarkProvider), isTrue);
    await tester.tap(find.text('menu_show_build_watermark'));
    await tester.pumpAndSettle();
    expect(container.read(hideBuildWatermarkProvider), isFalse);
  });
}
