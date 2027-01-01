import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/services/character_bulk_import_service.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/catalog/third_party_providers_provider.dart';
import 'package:glaze_flutter/features/character_list/character_import_persistence_provider.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_screen.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/personas/persona_list_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_file_drop.dart';

import 'helpers/import_fixtures.dart';
import 'helpers/live_chat_fixture.dart' show loadGoldenFonts;
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    // The stand-in font is twice as wide, too wide for a page beside a chat.
    await loadGoldenFonts();
  });

  testWidgets(
    'desktop drops import on first try and leave an open chat in place',
    (tester) async {
      final importer = _RecordingImporter();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final router = buildRouter(GlobalKey<NavigatorState>());
      final container = ProviderContainer(
        overrides: [
          appDbProvider.overrideWithValue(db),
          routerProvider.overrideWithValue(router),
          catalogVisibleProvider.overrideWithValue(false),
          chatProvider('c1').overrideWith(_LoadingChat.new),
          characterBulkImportServiceFactoryProvider.overrideWithValue(
            () async => importer,
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        router.dispose();
        await db.close();
      });
      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpGlazeApp(tester, container: container);
      expect(find.byType(CharacterListScreen), findsNothing);

      final dropTargets = find.descendant(
        of: find.byType(DesktopFileDrop),
        matching: find.byType(DropTarget),
      );
      DropTarget dropTarget() => tester.widget<DropTarget>(dropTargets.first);
      const position = Offset(10, 10);

      // The shell that hosts the drop target appears after async startup,
      // which a loaded full suite can stretch past pumpGlazeApp's fixed
      // pumps. Wait for it in real time.
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (dropTargets.evaluate().isEmpty &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump(const Duration(milliseconds: 20));
        }
      });

      final dir = Directory.systemTemp.createTempSync('gokko_drop_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      void drop(String fileName) {
        final file = File('${dir.path}${Platform.pathSeparator}$fileName')
          ..writeAsBytesSync(
            fileName.endsWith('.png')
                ? const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0]
                : textBytes(
                    fileName.startsWith('persona') ? personaJson : cardJson,
                  ),
          );
        dropTarget().onDragDone!(
          DropDoneDetails(
            files: [DropItemFile(file.path)],
            localPosition: position,
            globalPosition: position,
          ),
        );
      }

      // Files are read before anything happens, which takes real time.
      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 100 && !done(); i++) {
          await pumpNavigation(tester);
        }
      }

      drop('from-library.json');
      await until(() => find.byType(CharacterListScreen).evaluate().isNotEmpty);
      expect(find.byType(CharacterListScreen), findsOneWidget);
      expect(importer.importedNames, ['from-library.json']);

      router.go('/chat/c1');
      await pumpNavigation(tester);
      final chat = find.byType(ChatScreen);
      expect(chat, findsOneWidget);
      final chatBounds = tester.getRect(chat);
      dropTarget().onDragEntered!(
        DropEventDetails(localPosition: position, globalPosition: position),
      );
      await tester.pump();
      expect(tester.getRect(chat), chatBounds);

      final firstImport = Completer<void>();
      importer.onRun = firstImport.future;
      drop('from-chat.json');
      await until(() => importer.importedNames.length == 2);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/chat/c1');
      expect(tester.getRect(chat), chatBounds);
      expect(importer.importedNames, ['from-library.json', 'from-chat.json']);

      drop('next-from-chat.png');
      await tester.pump();
      expect(importer.importedNames, ['from-library.json', 'from-chat.json']);
      importer.onRun = null;
      firstImport.complete();
      await until(() => importer.importedNames.length == 3);
      expect(tester.getRect(chat), chatBounds);
      expect(importer.importedNames, [
        'from-library.json',
        'from-chat.json',
        'next-from-chat.png',
      ]);

      // Its list opens beside the chat, and only when asked for.
      drop('persona.json');
      final done = find.textContaining('Imported “Juno”');
      await until(() => done.evaluate().isNotEmpty);
      expect(done, findsOneWidget);
      expect(find.byType(PersonaListScreen), findsNothing);
      await tester.tap(find.text('Open'));
      await pumpNavigation(tester);
      expect(find.byType(PersonaListScreen), findsOneWidget);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/chat/c1');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 400));
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}

class _LoadingChat extends ChatNotifier {
  _LoadingChat() : super('c1');

  @override
  Future<ChatState> build() => Completer<ChatState>().future;
}

class _RecordingImporter extends Fake implements CharacterBulkImportService {
  final importedNames = <String>[];
  Future<void>? onRun;

  @override
  Future<CharacterBulkImportReport> run(
    List<CharacterImportSource> sources, {
    Future<bool> Function(Character card)? accept,
    void Function(CharacterBulkImportProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    importedNames.addAll(sources.map((source) => source.name));
    await onRun;
    return CharacterBulkImportReport(imported: sources.length, failed: 0);
  }
}
