import '../db/repositories/persona_repo.dart';
import '../import/persona_file.dart';
import '../models/persona.dart';
import '../utils/id_generator.dart';
import '../utils/time_helpers.dart';
import 'image_storage_service.dart';

class PersonaImportReport {
  final List<Persona> added;

  /// Names of the personas that were left out, being in the library already.
  final List<String> alreadyHere;

  /// Whether an added persona had a picture its file does not hold.
  final bool pictureMissing;

  const PersonaImportReport({
    required this.added,
    required this.alreadyHere,
    required this.pictureMissing,
  });
}

/// Saves the personas of a file, each with an id and a picture file of its own.
class PersonaImportService {
  final PersonaRepo _repo;
  final Future<ImageStorageService> Function() _storage;

  const PersonaImportService(this._repo, this._storage);

  Future<PersonaImportReport> save(List<FilePersona> personas) async {
    final known = {for (final p in await _repo.getAll()) _textOf(p)};
    final added = <Persona>[];
    final alreadyHere = <String>[];
    var pictureMissing = false;
    for (final source in personas) {
      final id = generateId();
      final persona = Persona(
        id: id,
        name: source.name,
        displayName: source.displayName,
        prompt: source.prompt,
        createdAt: currentTimestampSeconds(),
      );
      if (!known.add(_textOf(persona))) {
        alreadyHere.add(source.name);
        continue;
      }
      added.add(await _put(persona, source));
      pictureMissing |= source.pictureMissing;
    }
    return PersonaImportReport(
      added: added,
      alreadyHere: alreadyHere,
      pictureMissing: pictureMissing,
    );
  }

  Future<Persona> _put(Persona persona, FilePersona source) async {
    final picture = source.picture;
    if (picture == null) {
      await _repo.put(persona);
      return persona;
    }
    final storage = await _storage();
    final pictureId = 'persona_${persona.id}';
    final saved = persona.copyWith(
      avatarPath: await storage.saveAvatar(pictureId, picture),
    );
    try {
      await _repo.put(saved);
    } catch (_) {
      await storage.deleteAvatar(pictureId);
      rethrow;
    }
    return saved;
  }

  /// What a persona says, without its picture: two with the same text are the
  /// same persona.
  static (String, String, String) _textOf(Persona persona) {
    String clean(String? text) => (text ?? '').replaceAll('\r\n', '\n').trim();
    return (
      clean(persona.name),
      clean(persona.displayName),
      clean(persona.prompt),
    );
  }
}
