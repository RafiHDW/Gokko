import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/lorebooks/widgets/lorebook_global_settings_view.dart';

/// Without EasyLocalization `.tr()` returns the key, so the rows are found by
/// their translation keys.
void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
  });

  Future<ProviderContainer> pumpSection(
    WidgetTester tester, {
    LorebookGlobalSettings settings = const LorebookGlobalSettings(),
  }) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        lorebookSettingsProvider.overrideWith((_) => settings),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: LorebookGlobalSettingsView()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  test('LorebookGlobalSettings uses simplified defaults', () {
    const defaults = LorebookGlobalSettings();
    expect(defaults.maxInjectedEntries, 100);
    expect(defaults.matchWholeWords, isTrue);
    expect(defaults.recursiveScan, isTrue);
    expect(defaults.keySearchMode, 'tavern');
    expect(defaults.injectionPosition, 'worldInfoBefore');
  });

  testWidgets('renders core scan/injection controls with advanced collapsed and no reserve/vector controls', (
    tester,
  ) async {
    await pumpSection(tester);

    expect(find.text('lore_adding'), findsOneWidget);
    expect(find.text('label_scan_depth_lore'), findsOneWidget);
    expect(find.text('label_max_injected_entries'), findsOneWidget);
    expect(find.text('label_injection_position'), findsOneWidget);
    expect(find.text('section_advanced'), findsOneWidget);
    expect(find.text('label_lorebook_reserve_mode'), findsNothing);
    expect(find.text('section_vector_search'), findsNothing);
    expect(find.text('label_search_type'), findsNothing);
  });
}
