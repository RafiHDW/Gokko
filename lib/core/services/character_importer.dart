import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../import/st_lorebook_values.dart';
import '../models/character.dart';
import '../platform/clipboard_images.dart' show sniffImageMimeType;
import '../utils/cast_helpers.dart';
import '../utils/id_generator.dart';
import '../utils/time_helpers.dart';
import 'image_storage_service.dart';
import 'png_text_extractor.dart';

/// A picture that carries no character card: a photo, a screenshot, or a card
/// that was saved again by an app that drops the card.
class NoCharacterCardException extends FormatException {
  const NoCharacterCardException()
    : super('No character data found in the picture');
}

class CharacterImportResult {
  final Character character;
  final bool hadAvatar;
  final Map<String, dynamic>? characterBookData;
  final List<GalleryImageData>? galleryImages;

  CharacterImportResult({
    required this.character,
    required this.hadAvatar,
    this.characterBookData,
    this.galleryImages,
  });
}

class ParsedCharacterCard {
  final Character character;
  final Uint8List? avatarBytes;
  final Map<String, dynamic>? characterBookData;
  final List<GalleryImageData>? galleryImages;

  ParsedCharacterCard({
    required this.character,
    this.avatarBytes,
    this.characterBookData,
    this.galleryImages,
  });

  bool get hasAvatar => avatarBytes != null;
}

class GalleryImageData {
  final String label;
  final Uint8List bytes;
  final String ext;

  GalleryImageData({
    required this.label,
    required this.bytes,
    required this.ext,
  });
}

class CharacterImporter {
  final ImageStorageService _imageStorage;

  CharacterImporter(this._imageStorage);

  Future<CharacterImportResult> importFromFile(String filePath) async {
    final parsed = await parseFromFile(filePath);
    return _persistParsedAvatar(parsed);
  }

  Future<CharacterImportResult> importFromBytes(
    Uint8List bytes,
    String fileName,
  ) async {
    final parsed = await parseFromBytes(bytes, fileName);
    return _persistParsedAvatar(parsed);
  }

  /// Parses a character card file without saving its avatar to disk.
  Future<ParsedCharacterCard> parseFromFile(String filePath) async {
    final file = File(filePath);
    final bytes = await file.readAsBytes();
    return parseFromBytes(bytes, filePath);
  }

  /// Parses character card bytes without saving the avatar to disk.
  Future<ParsedCharacterCard> parseFromBytes(
    Uint8List bytes,
    String fileName,
  ) async {
    final ext = p.extension(fileName).toLowerCase();

    if (ext == '.charx' || ext == '.zip') return _parseCharX(bytes);
    // A gallery may hand a picture over under any name.
    final picture = sniffImageMimeType(bytes);
    if (ext == '.png' || picture == 'image/png') return _parsePng(bytes);
    if (picture != null || _isHeif(bytes)) {
      throw const NoCharacterCardException();
    }
    return _parseJson(bytes);
  }

  /// Reads the `data` map of a V2 card. A catalog hands its cards over this way,
  /// so a downloaded card and the same card as a file come out alike.
  static ParsedCharacterCard parseCardData(Map<String, dynamic> data) =>
      ParsedCharacterCard(
        character: _buildCharacter(data),
        characterBookData: _characterBook(data),
      );

  static Map<String, dynamic>? _characterBook(Map<String, dynamic> data) {
    final book = data['character_book'];
    return book is Map ? Map<String, dynamic>.from(book) : null;
  }

  Future<CharacterImportResult> _persistParsedAvatar(
    ParsedCharacterCard parsed,
  ) async {
    final avatarPath = parsed.avatarBytes != null
        ? await _imageStorage.saveAvatar(
            parsed.character.id,
            parsed.avatarBytes!,
          )
        : null;
    return CharacterImportResult(
      character: parsed.character.copyWith(avatarPath: avatarPath),
      hadAvatar: parsed.avatarBytes != null,
      characterBookData: parsed.characterBookData,
      galleryImages: parsed.galleryImages,
    );
  }

  ParsedCharacterCard _parsePng(Uint8List pngBytes) {
    if (isPngCutOff(pngBytes)) {
      throw const FormatException(
        'The PNG file is incomplete: it stops before the end of the image. '
        'Download or copy it again',
      );
    }
    final rawData = extractCharacterDataFromPng(pngBytes);
    if (rawData == null) {
      throw const NoCharacterCardException();
    }

    final data = _normalizeCharacterData(rawData);
    _logCharacterBook('png', data);
    return ParsedCharacterCard(
      character: _buildCharacter(data),
      avatarBytes: pngBytes,
      characterBookData: _characterBook(data),
    );
  }

  ParsedCharacterCard _parseJson(Uint8List jsonBytes) {
    final jsonString = utf8.decode(jsonBytes);
    final rawJson = jsonDecode(jsonString) as Map<String, dynamic>;
    final data = _normalizeCharacterData(rawJson);
    _logCharacterBook('json', data);

    Uint8List? avatarBytes;
    final avatarSrc = data['avatar'] as String?;
    if (avatarSrc != null && avatarSrc.isNotEmpty) {
      avatarBytes = dataUrlToBytes(avatarSrc);
    }

    return ParsedCharacterCard(
      character: _buildCharacter(data),
      avatarBytes: avatarBytes,
      characterBookData: _characterBook(data),
    );
  }

  ParsedCharacterCard _parseCharX(Uint8List zipBytes) {
    final archive = ZipDecoder().decodeBytes(_charXZipBytes(zipBytes));

    String? cardJsonContent;
    final assetFiles = <String, Uint8List>{};

    for (final file in archive) {
      if (file.isFile) {
        final content = Uint8List.fromList(file.content as List<int>);
        if (p.basename(file.name) == 'card.json') {
          cardJsonContent = utf8.decode(content);
        } else {
          assetFiles[file.name] = content;
        }
      }
    }

    if (cardJsonContent == null) {
      throw FormatException('No card.json found in CharX archive');
    }

    final rawJson = jsonDecode(cardJsonContent) as Map<String, dynamic>;
    final data = _normalizeCharacterData(rawJson);
    _logCharacterBook('charx', data);

    Uint8List? avatarBytes;
    final assets = data['assets'] as List<dynamic>?;
    if (assets != null) {
      for (final asset in assets) {
        final assetMap = asset as Map<String, dynamic>;
        final type = assetMap['type'] as String?;
        final uri = assetMap['uri'] as String?;

        if (type == 'icon' && uri != null) {
          final zipPath = _resolveEmbeddedUri(uri);
          if (assetFiles.containsKey(zipPath)) {
            avatarBytes = assetFiles[zipPath]!;
            break;
          }
        }
      }
    }

    if (avatarBytes == null) {
      final avatarSrc = data['avatar'] as String?;
      if (avatarSrc != null && avatarSrc.isNotEmpty) {
        avatarBytes = dataUrlToBytes(avatarSrc);
      }
    }

    final galleryImages = <GalleryImageData>[];
    final extGallery = data['extensions'] is Map
        ? (data['extensions'] as Map)['gallery'] as List<dynamic>?
        : null;
    if (extGallery != null) {
      for (final g in extGallery) {
        final gMap = g as Map<String, dynamic>;
        final uri = gMap['uri'] as String?;
        if (uri != null) {
          final zipPath = _resolveEmbeddedUri(uri);
          if (assetFiles.containsKey(zipPath) &&
              assetFiles[zipPath]!.isNotEmpty) {
            final fileExt = p.extension(zipPath).replaceFirst('.', '');
            galleryImages.add(
              GalleryImageData(
                label: gMap['label'] as String? ?? '',
                bytes: assetFiles[zipPath]!,
                ext: fileExt.isEmpty ? 'png' : fileExt,
              ),
            );
          }
        }
      }
    }

    if (galleryImages.isEmpty && assets != null) {
      for (final asset in assets) {
        final assetMap = asset as Map<String, dynamic>;
        final type = assetMap['type'] as String?;
        final uri = assetMap['uri'] as String?;
        if (type == 'gallery' && uri != null) {
          final zipPath = _resolveEmbeddedUri(uri);
          if (assetFiles.containsKey(zipPath) &&
              assetFiles[zipPath]!.isNotEmpty) {
            final fileExt = p.extension(zipPath).replaceFirst('.', '');
            galleryImages.add(
              GalleryImageData(
                label: assetMap['name'] as String? ?? '',
                bytes: assetFiles[zipPath]!,
                ext: fileExt.isEmpty ? 'png' : fileExt,
              ),
            );
          }
        }
      }
    }

    return ParsedCharacterCard(
      character: _buildCharacter(data),
      avatarBytes: avatarBytes,
      characterBookData: _characterBook(data),
      galleryImages: galleryImages.isNotEmpty ? galleryImages : null,
    );
  }

  Uint8List _charXZipBytes(Uint8List bytes) {
    if (_hasZipSignature(bytes, 0)) return bytes;

    final isJpeg =
        bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff;
    if (!isJpeg) return bytes;

    for (var i = 3; i <= bytes.length - 4; i++) {
      if (_hasZipSignature(bytes, i) &&
          i >= 2 &&
          bytes[i - 2] == 0xff &&
          bytes[i - 1] == 0xd9) {
        return Uint8List.sublistView(bytes, i);
      }
    }
    return bytes;
  }

  /// HEIC and AVIF, the formats phone cameras save in.
  bool _isHeif(Uint8List bytes) =>
      bytes.length >= 8 &&
      bytes[4] == 0x66 && // ftyp
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70;

  bool _hasZipSignature(Uint8List bytes, int offset) =>
      offset + 4 <= bytes.length &&
      bytes[offset] == 0x50 &&
      bytes[offset + 1] == 0x4b &&
      bytes[offset + 2] == 0x03 &&
      bytes[offset + 3] == 0x04;

  Map<String, dynamic> _normalizeCharacterData(Map<String, dynamic> json) {
    final spec = json['spec'] as String?;
    if (spec == 'chara_card_v2' || spec == 'chara_card_v3') {
      final data = json['data'] as Map<String, dynamic>?;
      if (data != null) return Map<String, dynamic>.from(data);
    }
    if (json.containsKey('name') || json.containsKey('data')) {
      if (json.containsKey('data') && json['data'] is Map) {
        return Map<String, dynamic>.from(json['data'] as Map);
      }
      return Map<String, dynamic>.from(json);
    }
    throw FormatException('Unknown character data format');
  }

  void _logCharacterBook(String source, Map<String, dynamic> data) {
    final book = data['character_book'];
    if (book == null) {
      debugPrint(
        '[character_import] source=$source name=${data['name']} character_book=null',
      );
      return;
    }
    if (book is! Map) {
      debugPrint(
        '[character_import] source=$source name=${data['name']} character_book_type=${book.runtimeType}',
      );
      return;
    }
    final entries = book['entries'];
    final entryCount = entries is List
        ? entries.length
        : entries is Map
        ? entries.length
        : 0;
    debugPrint(
      '[character_import] source=$source name=${data['name']} '
      'book_name=${book['name']} entries_type=${entries.runtimeType} '
      'entries=$entryCount',
    );
  }

  static Character _buildCharacter(Map<String, dynamic> data) {
    final id = generateId();
    return Character(
      id: id,
      name: stString(data['name']) ?? 'Unknown',
      description: stString(data['description']),
      personality: stString(data['personality']),
      scenario: stString(data['scenario']),
      appearance: _extractAppearance(data),
      firstMes: stString(data['first_mes']),
      mesExample: stString(data['mes_example']),
      systemPrompt: stString(data['system_prompt']),
      postHistoryInstructions: stString(data['post_history_instructions']),
      creator: stString(data['creator']),
      creatorNotes: stString(data['creator_notes']),
      color: stString(data['color']),
      tags: toStringList(data['tags']),
      alternateGreetings: toStringList(data['alternate_greetings']),
      updatedAt: currentTimestampSeconds(),
      createdAt: currentTimestampSeconds(),
      fav: stBool(data['fav']) ?? false,
      extensions: _extractExtensions(data),
      characterVersion: stString(data['character_version']) ?? '1',
      depthPrompt: _extractDepthPrompt(data),
      depthPromptDepth: _extractDepthPromptDepth(data),
      depthPromptRole: _extractDepthPromptRole(data),
      world: _extractWorld(data),
      macroName: stString(data['macro_name']),
    );
  }

  static Map<String, dynamic> _extractExtensions(Map<String, dynamic> data) {
    return extractExtensionsJson(data);
  }

  /// Appearance blurb. SillyTavern V2 has no dedicated field for it, so Glaze
  /// stores it under `extensions.appearance`; a top-level key is accepted as
  /// well for cards written by other tools.
  static String? _extractAppearance(Map<String, dynamic> data) {
    final top = data['appearance'];
    if (top is String && top.trim().isNotEmpty) return top;
    final ext = data['extensions'] is Map ? data['extensions'] as Map : null;
    final nested = ext?['appearance'];
    if (nested is String && nested.trim().isNotEmpty) return nested;
    return null;
  }

  static String _extractDepthPrompt(Map<String, dynamic> data) {
    final ext = data['extensions'] is Map ? data['extensions'] as Map : null;
    final dp = ext?['depth_prompt'] is Map ? ext!['depth_prompt'] as Map : null;
    if (dp == null) return '';
    return dp['prompt'] is String ? dp['prompt'] as String : '';
  }

  static int _extractDepthPromptDepth(Map<String, dynamic> data) {
    final ext = data['extensions'] is Map ? data['extensions'] as Map : null;
    final dp = ext?['depth_prompt'] is Map ? ext!['depth_prompt'] as Map : null;
    if (dp == null) return 4;
    final d = dp['depth'];
    if (d is int) return d;
    if (d is num) return d.toInt();
    return 4;
  }

  static String _extractDepthPromptRole(Map<String, dynamic> data) {
    final ext = data['extensions'] is Map ? data['extensions'] as Map : null;
    final dp = ext?['depth_prompt'] is Map ? ext!['depth_prompt'] as Map : null;
    if (dp == null) return 'system';
    return dp['role'] is String ? dp['role'] as String : 'system';
  }

  static String? _extractWorld(Map<String, dynamic> data) {
    final ext = data['extensions'] is Map ? data['extensions'] as Map : null;
    final world = ext?['world'];
    return world is String && world.isNotEmpty ? world : null;
  }

  String _resolveEmbeddedUri(String uri) {
    if (uri.startsWith('embedded://')) {
      return uri.substring('embedded://'.length);
    }
    if (uri.startsWith('embeded://')) {
      return uri.substring('embeded://'.length);
    }
    if (uri.startsWith('__asset:')) {
      return uri.substring('__asset:'.length);
    }
    return uri;
  }
}
