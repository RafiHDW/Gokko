import 'dart:io';

import 'package:file_picker/file_picker.dart';
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/shared/widgets/generic_editor.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

class _Picker extends FilePickerPlatform {
  _Picker(this.path);

  final String path;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    dynamic Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
  }) async =>
      FilePickerResult([PlatformFile(name: 'face.png', size: 3, path: path)]);
}

void main() {
  setUpAll(initLocalizationOnce);

  for (final save in [false, true]) {
    testWidgets(
      'new avatar and thumbnail survive only a named draft (save=$save)',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('editor_avatar');
        addTearDown(() => dir.deleteSync(recursive: true));
        final storage = ImageStorageService(dir.path);
        final file = File('${dir.path}/face.png');
        await tester.runAsync(() => paintPortrait(file, 1));
        final picker = FilePickerPlatform.instance;
        addTearDown(() => FilePickerPlatform.instance = picker);
        FilePickerPlatform.instance = _Picker(file.path);

        final library = LibraryFixture.create(
          tester,
          overrides: [imageStorageProvider.overrideWith((_) async => storage)],
        );
        await library.open(
          size: const Size(540, 920),
          location: '/character/create',
        );
        final editor = find.byType(GenericEditor).first;
        await tester.runAsync(
          tester.widget<GenericEditor>(editor).onAvatarTap!,
        );
        await library.settle();
        final avatar =
            tester.widget<GenericEditor>(editor).item['avatarPath'] as String;
        final thumb = storage.thumbnailPath(avatar)!;
        expect(File(avatar).existsSync(), isTrue);

        if (save) {
          await tester.enterText(find.byType(EditableText).first, 'Ada');
          await tester.pump(const Duration(seconds: 1));
          await library.settle();
          await library.back();
        } else {
          await library.back();
          await library.tap(find.text('Discard changes'));
        }
        await library.settle();
        expect(find.byType(GenericEditor), findsNothing);
        final cards = await tester.runAsync(
          library.container.read(characterRepoProvider).getAll,
        );
        expect(
          cards!.map((card) => card.avatarPath),
          save ? [avatar] : isEmpty,
        );
        if (!save) {
          await library.until(
            () => !File(avatar).existsSync() && !File(thumb).existsSync(),
          );
        }
        expect(File(avatar).existsSync(), save);
        expect(File(thumb).existsSync(), save);
        expect(file.existsSync(), isTrue);
        await library.finish();
      },
    );
  }
}
