import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/core/utils/time_helpers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('a lorebook moved to another character is stamped in seconds', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    await container.read(characterRepoProvider).putAll(const [
      Character(id: 'gone', name: 'Gone'),
      Character(id: 'kept', name: 'Kept'),
    ]);
    final books = container.read(lorebookRepoProvider);
    await books.put(
      const Lorebook(
        id: 'lb',
        name: 'Harbour',
        activationScope: 'character',
        activationTargetId: 'gone',
      ),
    );
    container
        .read(lorebookActivationsProvider.notifier)
        .state = const LorebookActivations(
      character: {
        'gone': ['lb'],
        'kept': ['lb'],
      },
    );

    await container.read(charactersProvider.future);
    await container.read(charactersProvider.notifier).remove('gone');

    final book = await books.getById('lb');
    expect(book?.activationTargetId, 'kept');
    expect(book?.updatedAt, closeTo(currentTimestampSeconds(), 60));
  });
}
