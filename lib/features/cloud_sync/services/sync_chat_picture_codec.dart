import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../../core/models/chat_message.dart';
import '../../../core/utils/missing_picture.dart';

/// Takes the pictures out of a chat for its cloud file, and puts them back.
///
/// Attachments leave `imagePath` and `extraImagePaths` for a field of their
/// own ([attachmentsKey]): a version without it then shows a message without
/// pictures, instead of sending a model a reference it cannot read. Pictures
/// inside text become a [MissingPicture] reference there. Files of finished
/// image blocks keep their path in the text and are listed in [filesKey].
abstract final class SyncChatPictureCodec {
  /// On a message: its attachments, in order.
  static const attachmentsKey = 'cloudPictures';

  /// On the chat: file name under `generated/` to picture name.
  static const filesKey = 'cloudPictureFiles';

  static final _name = RegExp('^${MissingPicture.namePattern}\$');
  static final _header = RegExp(
    r'data:image/([a-z0-9]+(?:[.+-][a-z0-9]+)*);base64,',
  );

  /// Shorter pictures in text (icons, tracking pixels) stay there.
  static const _minInText = 256;
  static final _file = RegExp(
    r'generated(?:[/\\]|%2F|%5C)+([\w-][\w.-]*?\.(?:png|jpe?g|webp|gif|avif))(?!\w)',
    caseSensitive: false,
  );
  static final _fileName = RegExp(
    r'^[\w-][\w.-]*\.(?:png|jpe?g|webp|gif|avif)$',
    caseSensitive: false,
  );

  static bool isName(String value) => _name.hasMatch(value);
  static bool isFileName(String value) => _fileName.hasMatch(value);

  /// The cloud name of [bytes], an image of type [subtype].
  static String nameOf(List<int> bytes, String subtype) =>
      '${sha256.convert(bytes)}.$subtype';

  static bool matches(String name, List<int> bytes) =>
      name.startsWith('${sha256.convert(bytes)}.');

  static String dataUrl(String name, List<int> bytes) =>
      'data:image/${name.substring(65)};base64,${base64Encode(bytes)}';

  static Uint8List bytesOf(String dataUrl) =>
      base64Decode(dataUrl.substring(dataUrl.indexOf(',') + 1));

  /// [session] as uploaded, without the files of its image blocks: those are
  /// only named in [ExtractedChat.fileNames].
  static ExtractedChat extract(ChatSession session) {
    final pictures = <String, String>{};
    final fileNames = <String>{};

    String text(String value) {
      for (final m in _file.allMatches(value)) {
        fileNames.add(m[1]!);
      }
      return _takeOut(value, pictures);
    }

    final json = session.toJson();
    json['messages'] = [
      for (final message in session.messages)
        () {
          final out = message.toJson();
          final attachments = message.storedAttachments;
          final refs = [
            for (final source in attachments)
              _attachment(source, pictures) ?? source,
          ];
          if (refs.any(MissingPicture.isReference)) {
            out['imagePath'] = null;
            out['extraImagePaths'] = const <String>[];
            out[attachmentsKey] = refs;
          }
          return out;
        }(),
    ];
    return ExtractedChat(
      _walk(json, text)! as Map<String, dynamic>,
      pictures,
      fileNames,
    );
  }

  static String? _attachment(String source, Map<String, String> pictures) {
    if (MissingPicture.isReference(source)) return source;
    final header = _header.matchAsPrefix(source);
    if (header == null || _endOfData(source, header.end) != source.length) {
      return null;
    }
    final name = _nameOf(header[1]!, source.substring(header.end));
    if (name == null) return null;
    pictures[name] = source;
    return MissingPicture.reference(name);
  }

  static String _takeOut(String value, Map<String, String> pictures) {
    if (!value.contains(';base64,')) return value;
    final out = StringBuffer();
    var done = 0;
    for (final header in _header.allMatches(value)) {
      if (header.start < done) continue;
      final end = _endOfData(value, header.end);
      if (end - header.end < _minInText) continue;
      final name = _nameOf(header[1]!, value.substring(header.end, end));
      if (name == null) continue;
      pictures[name] = value.substring(header.start, end);
      out
        ..write(value.substring(done, header.start))
        ..write(MissingPicture.reference(name));
      done = end;
    }
    return done == 0 ? value : (out..write(value.substring(done))).toString();
  }

  /// Where the base64 text starting at [start] ends. A pattern would run out
  /// of stack on a picture of a few megabytes.
  static int _endOfData(String text, int start) {
    var i = start;
    while (i < text.length && _isBase64(text.codeUnitAt(i))) {
      i++;
    }
    for (var pad = 0; pad < 2 && i < text.length; pad++) {
      if (text.codeUnitAt(i) != 0x3D) break;
      i++;
    }
    return i;
  }

  static bool _isBase64(int c) =>
      (c >= 0x61 && c <= 0x7A) || // a-z
      (c >= 0x41 && c <= 0x5A) || // A-Z
      (c >= 0x2F && c <= 0x39) || // / 0-9
      c == 0x2B; // +

  /// Null when decoding and encoding would not give back the same text.
  static String? _nameOf(String subtype, String encoded) {
    if (encoded.isEmpty || encoded.length % 4 != 0) return null;
    try {
      final bytes = base64Decode(encoded);
      final tail = encoded.substring(encoded.length - 4);
      if (base64Encode(base64Decode(tail)) != tail) return null;
      return nameOf(bytes, subtype);
    } on FormatException {
      return null;
    }
  }

  /// The pictures a cloud file refers to, files of image blocks included.
  static Set<String> namesIn(Map<String, dynamic> cloud) {
    final names = {...filesIn(cloud).values};
    _walk(cloud, (value) {
      return MissingPicture.replaceAll(value, (name) {
        names.add(name);
        return '';
      });
    });
    return names;
  }

  /// [filesKey] of a cloud file, without anything that is not a plain name.
  static Map<String, String> filesIn(Map<String, dynamic> cloud) => {
    if (cloud[filesKey] case final Map<dynamic, dynamic> files)
      for (final MapEntry(:key, :value) in files.entries)
        if (key is String &&
            value is String &&
            isFileName(key) &&
            isName(value))
          key: value,
  };

  /// What tells whether two copies of a chat have the same pictures in the
  /// same places. Null without any.
  static List<String>? places(Map<String, dynamic> payload) {
    final out = <String>[
      for (final e in filesIn(payload).entries) 'file ${e.key} ${e.value}',
    ];
    final messages = payload['messages'];
    for (final message in messages is List ? messages : const []) {
      if (message is! Map) continue;
      final id = message['id'];
      if (message[attachmentsKey] case final List<dynamic> refs) {
        out.add('attached $id ${refs.join(' ')}');
      }
      _walk({...message}..remove(attachmentsKey), (value) {
        return MissingPicture.replaceAll(value, (name) {
          out.add('text $id $name');
          return '';
        });
      });
    }
    return out.isEmpty ? null : (out..sort());
  }

  /// The chat in a cloud file, with the pictures in [available] (name to data
  /// URL) in place. Others stay references.
  static ChatSession restore(
    Map<String, dynamic> cloud,
    Map<String, String> available,
  ) {
    final json =
        _walk(cloud, (value) => _put(value, available))!
            as Map<String, dynamic>;
    final messages = json['messages'];
    for (final message in messages is List ? messages : const []) {
      if (message is! Map<String, dynamic>) continue;
      final refs = message.remove(attachmentsKey);
      if (refs is! List) continue;
      final split = splitAttachments(refs.whereType<String>().toList());
      message['imagePath'] = split.imagePath;
      message['extraImagePaths'] = split.extraImagePaths;
    }
    return ChatSession.fromJson(json..remove(filesKey));
  }

  /// [local] with what it lacks of [other]'s attachments: messages without
  /// any get those of the same message there.
  static ChatSession withAttachmentsOf(ChatSession local, ChatSession other) {
    final there = {
      for (final m in other.messages)
        if (m.storedAttachments.isNotEmpty) m.id: m,
    };
    if (there.isEmpty) return local;
    var changed = false;
    final messages = [
      for (final m in local.messages)
        if (there[m.id] case final source?
            when m.role == source.role && m.storedAttachments.isEmpty)
          () {
            changed = true;
            return m.copyWith(
              imagePath: source.imagePath,
              extraImagePaths: source.extraImagePaths,
              imageHidden: source.imageHidden,
            );
          }()
        else
          m,
    ];
    return changed ? local.copyWith(messages: messages) : local;
  }

  /// [session] with the pictures in [available] in place of its references.
  static ChatSession fill(ChatSession session, Map<String, String> available) {
    if (available.isEmpty) return session;
    var changed = false;
    final json =
        _walk(session.toJson(), (value) {
              final filled = _put(value, available);
              if (!identical(filled, value)) changed = true;
              return filled;
            })!
            as Map<String, dynamic>;
    return changed ? ChatSession.fromJson(json) : session;
  }

  static String _put(String value, Map<String, String> available) {
    if (!MissingPicture.isIn(value)) return value;
    return MissingPicture.replaceAll(
      value,
      (name) => available[name] ?? MissingPicture.reference(name),
    );
  }

  /// Copies JSON-like [value], with [text] applied to every string. Models
  /// inside it are taken as their JSON.
  static Object? _walk(Object? value, String Function(String) text) =>
      switch (value) {
        null || num() || bool() => value,
        String() => text(value),
        Map() => <String, dynamic>{
          for (final e in value.entries) '${e.key}': _walk(e.value, text),
        },
        Iterable() => [for (final e in value) _walk(e, text)],
        _ => _walk((value as dynamic).toJson(), text),
      };
}

/// A chat taken apart by [SyncChatPictureCodec.extract].
class ExtractedChat {
  final Map<String, dynamic> payload;

  /// Name to data URL.
  final Map<String, String> pictures;

  /// Files under `generated/` its text shows.
  final Set<String> fileNames;

  const ExtractedChat(this.payload, this.pictures, this.fileNames);
}
