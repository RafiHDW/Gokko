import 'dart:convert';

/// How a chat refers to a picture that cloud sync has not brought here yet.
///
/// Sync keeps each chat picture in a cloud file named by its content and puts
/// the picture back when it pulls the chat. When the file is not there, the
/// message keeps this reference in place of the picture, and a later sync
/// looks for it again. A reference must never reach a model: see
/// `ChatMessageAttachments.attachments`.
abstract final class MissingPicture {
  static const _scheme = 'glaze-cloud-picture:';

  /// The picture's SHA-256 and image type.
  static const namePattern = r'[a-f0-9]{64}\.[a-z0-9]+(?:[.+-][a-z0-9]+)*';

  static final _reference = RegExp('$_scheme($namePattern)/');

  static String reference(String name) => '$_scheme$name/';

  static bool isReference(String source) => source.startsWith(_scheme);

  static bool isIn(String text) => text.contains(_scheme);

  /// [text] with every reference replaced by what [resolve] makes of the
  /// picture's name.
  static String replaceAll(String text, String Function(String name) resolve) =>
      isIn(text)
      ? text.replaceAllMapped(_reference, (m) => resolve(m[1]!))
      : text;

  // ── In the chat page ──

  static const _notePrefix = 'data:image/svg+xml;glaze-missing=';

  static final _note = RegExp(
    '${RegExp.escape(_notePrefix)}($namePattern);base64,[A-Za-z0-9+/=]*',
  );

  /// [text] with a small picture saying [label] in place of each reference,
  /// so the page needs to know nothing about them.
  static String showNotes(String text, String label) =>
      replaceAll(text, (name) => _notePicture(name, label));

  /// Inverse of [showNotes], for text the page hands back.
  static String hideNotes(String text) => text.contains(_notePrefix)
      ? text.replaceAllMapped(_note, (m) => reference(m[1]!))
      : text;

  static String _notePicture(String name, String label) {
    final text = const HtmlEscape().convert(label);
    final svg =
        '<svg xmlns="http://www.w3.org/2000/svg" width="280" height="64" '
        'viewBox="0 0 280 64">'
        '<rect x="1" y="1" width="278" height="62" rx="12" fill="#808080" '
        'fill-opacity=".18" stroke="#808080" stroke-opacity=".5"/>'
        '<text x="140" y="37" text-anchor="middle" fill="#8a8a8a" '
        'font-family="sans-serif" font-size="14">$text</text></svg>';
    return '$_notePrefix$name;base64,${base64Encode(utf8.encode(svg))}';
  }
}
