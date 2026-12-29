import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/new_layout_provider.dart';

import 'character_library_fixture.dart';

const workspaceNames = [
  'Mirelle of the Glass Harbour',
  'Oswin Thatch',
  'Captain Juno Ferrow',
  'Sable',
  'The Lantern Keeper Who Never Once Forgot a Traveller’s Name',
  'Ilya Wren',
  'Doctor Petra Quill',
  'Hana & Kaoru',
  'Bram Ashdown',
  'Nerys',
  'Tomas Vale, Night Courier',
  'Echo-9',
  'Lady Corvane',
  'Pim',
];

const _chats = [
  'First night at the harbour',
  null,
  'A map with no north',
  'Rain on the tin roof',
];

/// The app in the rebuilt desktop layout, with [characters] made-up characters
/// and a chat with each. Pictures are painted into [art] when it is given.
Future<LibraryFixture> workspaceApp(
  WidgetTester tester, {
  int characters = 14,
  List<String> presets = const [],
  Directory? art,
}) async {
  final app = LibraryFixture.create(
    tester,
    overrides: [newDesktopLayoutProvider.overrideWithValue(true)],
  );
  await tester.runAsync(() async {
    for (var i = 0; i < characters; i++) {
      File? file;
      if (art != null) {
        file = File('${art.path}/$i.png');
        if (!file.existsSync()) await paintPortrait(file, i + 1);
      }
      await app.character(
        'c$i',
        name: workspaceNames[i],
        createdAt: 1000 - i,
        avatarPath: i == 3 ? null : file?.path,
      );
      await app.session(
        'c$i',
        0,
        // Minutes, then weeks apart.
        at: DateTime.now()
            .subtract(Duration(days: i < 3 ? 0 : i * 9, minutes: 1 + i * 11))
            .millisecondsSinceEpoch,
        name: _chats[i % _chats.length],
        message: 'The harbour lights are on, and nobody lit them.',
      );
    }
    await app.container
        .read(lorebookRepoProvider)
        .put(
          const Lorebook(
            id: 'harbour',
            name: 'Harbour district',
            entries: [
              LorebookEntry(
                id: 'e0',
                comment: 'The glass harbour',
                keys: ['harbour', 'docks'],
                content: 'A port of green glass, lit from under the water.',
              ),
              LorebookEntry(
                id: 'e1',
                comment: 'The night ferry',
                keys: ['ferry'],
                content: 'It leaves once, at midnight, and never late.',
              ),
            ],
          ),
        );
    for (final (i, name) in presets.indexed) {
      await app.container
          .read(presetRepoProvider)
          .put(
            Preset(
              id: 'p$i',
              name: name,
              createdAt: i,
              blocks: [
                for (final part in const ['Main prompt', 'Writing style'])
                  PresetBlock(
                    id: '$part-$i',
                    name: part,
                    role: 'system',
                    content: 'Write the next reply as {{char}}.',
                  ),
              ],
            ),
          );
    }
  });
  return app;
}
