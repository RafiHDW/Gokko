import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('pulled lorebook links are in use without a restart', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDbProvider.overrideWithValue(db)],
        child: Consumer(
          builder: (_, r, _) {
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    ref.read(lorebookActivationsProvider);
    const links = LorebookActivations(
      character: {
        'X': ['L1'],
        'Y': ['L1'],
      },
    );
    // What a pull stores.
    await tester.runAsync(() => saveLorebookActivations(links));
    var done = false;
    unawaited(
      SyncController(
        ref,
        isMounted: () => true,
      ).refreshDataProvidersAfterPull().whenComplete(() => done = true),
    );
    for (var i = 0; !done && i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(done, isTrue);
    expect(ref.read(lorebookActivationsProvider), links);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    unawaited(db.close());
  });
}
