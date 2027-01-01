import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/persona_repo.dart';
import 'package:glaze_flutter/core/import/persona_file.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/services/persona_import_service.dart';

/// What Tavo writes for one persona: the picture is a path on its own phone.
const _tavo = {
  'spec': 'tavo_persona_v1',
  'name': 'Juno',
  'description': 'A sailor who left the navy.\n\nNever says why.',
  'avatar': 'charaCard/98a22750.jpg',
};

/// SillyTavern's persona backup.
const _sillyTavern = {
  'personas': {'1700.png': 'Juno', 'user-default.png': 'Ilya', 'x.png': ''},
  'persona_descriptions': {
    '1700.png': {'description': 'A sailor.', 'position': 0},
  },
  'default_persona': '1700.png',
};

final Uint8List _picture = img.encodePng(img.Image(width: 4, height: 6));

List<FilePersona> _read(Object? json) =>
    readPersonaFile(json, fallbackName: 'file');

/// Through text and back, as a file goes.
Object? _saved(Map<String, dynamic> json) => jsonDecode(jsonEncode(json));

void main() {
  group('reading', () {
    test('a Tavo persona', () {
      final persona = _read(_tavo).single;
      expect(persona.name, 'Juno');
      expect(persona.prompt, _tavo['description']);
      expect(persona.picture, isNull);
      expect(persona.pictureMissing, isTrue);
    });

    test('a Tavo persona without a name takes the file name', () {
      expect(_read({..._tavo, 'name': ' '}).single.name, 'file');
    });

    test('a SillyTavern backup, leaving out nameless rows', () {
      final personas = _read(_sillyTavern);
      expect(personas.map((p) => p.name), ['Juno', 'Ilya']);
      expect(personas.first.prompt, 'A sailor.');
      expect(personas.last.prompt, isNull);
      expect(personas.first.pictureMissing, isTrue);
    });

    test('a plain name and description', () {
      const plain = {'name': 'Juno', 'description': 'A sailor.'};
      expect(isPersonaFile(plain), isFalse);
      expect(mayBePersona(plain), isTrue);
      expect(_read(plain).single.name, 'Juno');
    });

    test('nothing out of files of another kind', () {
      for (final other in <Object?>[
        {'name': 'Card', 'description': 'x', 'first_mes': 'Hi'},
        {
          'spec': 'chara_card_v2',
          'data': {'name': 'Card', 'description': 'x'},
        },
        {'name': 'Book', 'entries': <String, Object?>{}},
        {
          'personas': <String, Object?>{},
          'persona_descriptions': <String, Object?>{},
        },
        const <Object?>[],
        'text',
        null,
      ]) {
        expect(() => _read(other), throwsFormatException, reason: '$other');
      }
    });

    test('a broken picture does not stop the import', () {
      final persona = _read({
        ..._tavo,
        'avatar': 'data:image/png;base64,bm90IGEgcGljdHVyZQ==',
      }).single;
      expect(persona.name, 'Juno');
      expect(persona.picture, isNull);
    });
  });

  group('a file of ours comes back whole', () {
    const juno = Persona(
      id: 'a',
      name: 'Juno',
      displayName: 'Juno (navy)',
      prompt: 'A sailor.',
    );
    const ilya = Persona(id: 'b', name: 'Ilya');

    test('on its own, in Tavo\'s layout', () {
      final json = personaToFile(juno, picture: _picture);
      expect(json['spec'], 'tavo_persona_v1');
      expect(json['description'], 'A sailor.');
      final back = _read(_saved(json)).single;
      expect(back.name, 'Juno');
      expect(back.displayName, 'Juno (navy)');
      expect(back.prompt, 'A sailor.');
      expect(back.picture, _picture);
      expect(back.pictureMissing, isFalse);
    });

    test('several, in SillyTavern\'s layout', () {
      final json = personasToBackup([(juno, _picture), (ilya, null)]);
      expect((json['personas'] as Map).values, ['Juno', 'Ilya']);
      final back = _read(_saved(json));
      expect(back.first.displayName, 'Juno (navy)');
      expect(back.first.picture, _picture);
      expect(back.last.name, 'Ilya');
      expect(back.last.picture, isNull);
      expect(back.any((p) => p.pictureMissing), isFalse);
    });
  });

  group('saving', () {
    late AppDatabase db;
    late PersonaRepo repo;
    late Directory dir;
    late PersonaImportService service;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = PersonaRepo(db);
      dir = Directory.systemTemp.createTempSync('persona_import');
      service = PersonaImportService(
        repo,
        () async => ImageStorageService(dir.path),
      );
    });

    tearDown(() async {
      await db.close();
      dir.deleteSync(recursive: true);
    });

    test('keeps the picture as a file of its own', () async {
      final report = await service.save([
        FilePersona(name: 'Juno', prompt: 'A sailor.', picture: _picture),
      ]);
      final stored = (await repo.getAll()).single;
      expect(report.added.single, stored);
      expect(stored.prompt, 'A sailor.');
      expect(File(stored.avatarPath!).existsSync(), isTrue);
    });

    test('leaves out what is there already, also within one file', () async {
      await repo.put(
        const Persona(id: 'old', name: 'Juno', prompt: 'Line one\r\nLine two'),
      );
      final report = await service.save(const [
        FilePersona(name: 'Juno', prompt: 'Line one\nLine two '),
        FilePersona(name: 'Juno', prompt: 'Another text'),
        FilePersona(name: 'Ilya'),
        FilePersona(name: 'Ilya', pictureMissing: true),
      ]);
      expect(report.added.map((p) => p.name), ['Juno', 'Ilya']);
      expect(report.alreadyHere, ['Juno', 'Ilya']);
      expect(report.pictureMissing, isFalse);
      expect(await repo.getAll(), hasLength(3));
    });
  });
}
