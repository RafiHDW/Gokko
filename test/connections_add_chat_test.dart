import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/chat_history/chat_picker_sheet.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_connections_sheet.dart';
import 'package:glaze_flutter/features/personas/persona_connections_sheet.dart';
import 'package:glaze_flutter/features/presets/preset_connections_sheet.dart';
import 'package:glaze_flutter/shared/widgets/connection_sheet_widgets.dart';

/// The first "add chat" of a run of the app, before anything read the chats.
void main() {
  const sheets = <String, Widget>{
    'preset': PresetConnectionsSheet(presetId: 'x'),
    'persona': PersonaConnectionsSheet(personaId: 'x'),
    'lorebook': LorebookConnectionsSheet(lorebookId: 'x'),
  };

  for (final MapEntry(key: name, value: sheet) in sheets.entries) {
    testWidgets('adding a chat to a $name opens the list on the first tap', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [appDbProvider.overrideWithValue(db)],
      );
      Future<void> settle() async {
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.runAsync(() async {
        await container
            .read(characterRepoProvider)
            .put(const Character(id: 'c', name: 'Mirelle'));
        await container
            .read(chatRepoProvider)
            .put(
              const ChatSession(
                id: 'c_0',
                characterId: 'c',
                sessionIndex: 0,
                messages: [
                  ChatMessage(id: 'm', role: 'assistant', content: 'Hello.'),
                ],
              ),
            );
        await container
            .read(lorebookRepoProvider)
            .put(const Lorebook(id: 'x', name: 'Harbour'));
        await container.read(lorebooksProvider.future);
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: Scaffold(body: sheet)),
        ),
      );
      await settle();
      tester
          .widget<ConnectionSection>(
            find.ancestor(
              of: find.byIcon(Icons.chat),
              matching: find.byType(ConnectionSection),
            ),
          )
          .onAdd!();
      await settle();

      expect(find.byType(ChatPickerSheet), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        container.dispose();
        await db.close();
      });
    });
  }
}
