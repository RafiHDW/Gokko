import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/import/silly_tavern_preset_parser.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/features/presets/preset_export.dart';

void main() {
  test('regex folders survive an export and a re-import', () {
    final preset = Preset(
      id: 'p',
      name: 'Folders',
      regexFolders: const [PresetRegexFolder(id: 'rf1', name: 'Formatting')],
      regexes: const [
        PresetRegex(id: 'r1', name: 'Loose', regex: 'a'),
        PresetRegex(id: 'r2', name: 'Filed', regex: 'b', folderId: 'rf1'),
      ],
    );

    final json = presetExportJson(preset);
    expect(json['regex_folders'], [
      {'id': 'rf1', 'name': 'Formatting'},
    ]);

    final back = parseSillyTavernPreset(json, 'folders.json');
    expect(back.regexFolders.single.name, 'Formatting');
    expect(back.regexes.map((r) => (r.name, r.folderId)), [
      ('Loose', null),
      ('Filed', 'rf1'),
    ]);
  });

  test('a script keeps its id through an export and a re-import', () {
    const preset = Preset(
      id: 'p',
      name: 'Ids',
      regexes: [
        PresetRegex(id: 'r1', name: 'One', regex: 'a'),
        PresetRegex(id: 'r2', name: 'Two', regex: 'b'),
      ],
    );
    final back = parseSillyTavernPreset(presetExportJson(preset), 'ids.json');
    expect(back.regexes.map((r) => r.id), ['r1', 'r2']);
  });

  test('scripts without ids, or sharing one, import with ids of their own', () {
    final back = parseSillyTavernPreset({
      'regexes': [
        for (var i = 0; i < 20; i++) {'scriptName': 'S$i', 'findRegex': 'x'},
        for (var i = 0; i < 3; i++)
          {'id': 'same', 'scriptName': 'D$i', 'findRegex': 'x'},
      ],
    }, 'ids.json');
    expect(back.regexes, hasLength(23));
    expect(back.regexes.map((r) => r.id).toSet(), hasLength(23));
  });

  test('a stored preset whose scripts share an id is repaired on load', () {
    Map<String, dynamic> script(String id, String name) => {
      'id': id,
      'name': name,
      'regex': 'x',
    };
    final json = {
      'id': 'p',
      'name': 'Shared',
      'regexes': [
        script('1', 'A'),
        script('1', 'B'),
        script('1-2', 'C'),
        script('1', 'D'),
      ],
    };
    final ids = Preset.fromJson(json).regexes.map((r) => r.id);
    expect(ids, ['1', '1-3', '1-2', '1-4']);
    // The same ids every time: a read that is not written back must not differ.
    expect(Preset.fromJson(json).regexes.map((r) => r.id), ids);
  });

  test('a script naming a folder the file does not declare lands loose', () {
    final back = parseSillyTavernPreset({
      'name': 'Dangling',
      'regexes': [
        {'scriptName': 'Orphan', 'findRegex': 'x', 'folder': 'missing'},
      ],
    }, 'dangling.json');
    expect(back.regexFolders, isEmpty);
    expect(back.regexes.single.folderId, isNull);
  });
}
