import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/diagnostics/library_too_new_app.dart';
import 'package:glaze_flutter/shared/widgets/glaze_action_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (name, size) in const [
    ('phone', Size(360, 640)),
    ('desktop', Size(1280, 800)),
  ]) {
    testWidgets('says what to do on a $name window', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.runAsync(() async {
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en'), Locale('ru')],
            path: 'assets/translations',
            fallbackLocale: const Locale('en'),
            startLocale: const Locale('en'),
            child: const LibraryTooNewApp(),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      });

      expect(find.text('Update Gokko to open your library'), findsOneWidget);
      expect(find.byType(GlazeActionButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
