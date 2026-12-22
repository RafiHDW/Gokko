import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:glaze_flutter/core/import/silly_tavern_preset_parser.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/features/presets/preset_cover_service.dart';
import 'package:glaze_flutter/features/presets/preset_export.dart';

const _preset = Preset(
  id: 'p1',
  name: 'Harbour',
  author: 'glasswright',
  impersonationPrompt: 'Write as {{user}}.',
  reasoningEnabled: true,
  reasoningStart: '<thought>',
  reasoningEnd: '</thought>',
  guidedGenerationPrompt: 'Guide: {{guidance}}',
  guidedImpersonationPrompt: 'Guide me: {{guidance}}',
  summaryPrompt: 'Sum it up.',
  noAssistant: true,
  mergeRole: 'user',
  stopString: 'STOP',
  userPrefix: 'U: ',
  charPrefix: 'C: ',
  squashRole: 'system',
  blockFolders: [PresetBlockFolder(id: 'f', name: 'Style', exclusive: true)],
  regexFolders: [PresetRegexFolder(id: 'rf', name: 'Clean-up')],
  blocks: [
    PresetBlock(
      id: 'main',
      name: 'Main Prompt',
      role: 'system',
      content: 'Be good.',
      prefix: 'Note',
    ),
    PresetBlock(
      id: 'chat_history',
      name: 'Chat History',
      role: 'system',
      content: '',
      isStatic: true,
    ),
    PresetBlock(
      id: 'custom',
      name: 'Prose',
      role: 'user',
      content: 'Prose.',
      enabled: false,
      sendEmptyBlock: true,
      folderId: 'f',
    ),
    PresetBlock(
      id: 'spare-deep',
      name: 'Spare',
      role: 'assistant',
      content: 'Unused.',
      isStashed: true,
      insertionMode: 'depth',
      depth: 7,
    ),
    PresetBlock(
      id: 'summary',
      name: 'Summary',
      role: 'system',
      content: '',
      isStatic: true,
      isStashed: true,
      insertionMode: summaryInPlaceInsertion,
      depth: 4,
    ),
  ],
  regexes: [
    PresetRegex(
      id: 'r1',
      name: 'Waves',
      regex: '/~+/g',
      replacement: '-',
      trimOut: 'a\nb',
      placement: [2],
      ephemerality: [2],
      disabled: true,
      macroRules: '1',
      minDepth: 1,
      maxDepth: 5,
      promptOnly: true,
      runOnEdit: true,
      memoryBookRetrieval: true,
      substituteRegex: 2,
      folderId: 'rf',
    ),
  ],
);

Map<String, dynamic> _file(Preset preset, {String? cover}) =>
    jsonDecode(jsonEncode(presetExportJson(preset, coverImage: cover)))
        as Map<String, dynamic>;

/// Everything but what a new import gets of its own.
Map<String, dynamic> _content(Preset preset) =>
    jsonDecode(jsonEncode(preset.copyWith(id: '', createdAt: 0)))
        as Map<String, dynamic>;

void main() {
  test('export and import again lose nothing', () {
    final once = parseSillyTavernPreset(_file(_preset), 'p.json');
    // An import adds the standard blocks a preset is missing.
    final own = {for (final b in _preset.blocks) b.id};
    expect(
      _content(
        once.copyWith(
          blocks: [
            for (final b in once.blocks)
              if (own.contains(b.id)) b,
          ],
        ),
      ),
      _content(_preset),
    );
    final twice = parseSillyTavernPreset(_file(once), 'p.json');
    expect(_content(twice), _content(once));
  });

  test('a SillyTavern preset without those fields keeps the defaults', () {
    final preset = parseSillyTavernPreset({
      'prompts': [
        {'identifier': 'main', 'name': 'Main Prompt', 'content': 'x'},
      ],
      'impersonation_prompt': 'Write as {{user}}.',
    }, 'Plain.json');
    expect(preset.name, 'Plain');
    expect(preset.author, isNull);
    expect(preset.impersonationPrompt, 'Write as {{user}}.');
    expect(preset.noAssistant, isFalse);
    expect(preset.mergeRole, 'system');
    expect(preset.squashRole, 'assistant');
    expect(preset.reasoningStart, isNull);
  });

  group('the cover', () {
    late Directory folder;
    late ImageStorageService storage;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('gokko_preset_cover');
      storage = ImageStorageService(folder.path);
      addTearDown(() => folder.deleteSync(recursive: true));
    });

    test('travels in the file', () async {
      final picture = File('${folder.path}/own.png')
        ..writeAsBytesSync(img.encodePng(img.Image(width: 4, height: 3)));
      final url = await presetCoverDataUrl(
        _preset.copyWith(imagePath: picture.path),
      );
      final json = _file(_preset, cover: url);
      final path = await storeImportedPresetCover(
        () async => storage,
        'new',
        json['cover_image'],
      );
      expect(path, startsWith('avatars/preset_new_'));
      final stored = img.decodeImage(
        File('${folder.path}/$path').readAsBytesSync(),
      );
      expect((stored?.width, stored?.height), (4, 3));
    });

    test('a broken one does not stop the import', () async {
      for (final broken in [
        null,
        5,
        'https://pictures.example/a.png',
        'data:image/png;base64,%%%',
        'data:image/png;base64,${base64Encode(utf8.encode('text'))}',
      ]) {
        expect(
          await storeImportedPresetCover(() async => storage, 'new', broken),
          isNull,
          reason: '$broken',
        );
      }
    });

    test('a missing or bundled one is left out', () async {
      for (final path in [null, 'assets/presets/a.jpg', '/nowhere/a.png']) {
        expect(
          await presetCoverDataUrl(_preset.copyWith(imagePath: path)),
          isNull,
        );
      }
      expect(_file(_preset), isNot(contains('cover_image')));
    });
  });
}
