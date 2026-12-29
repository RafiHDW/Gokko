/// NovelAI draws what follows `Text:` as letters, so that comes last.
/// https://docs.novelai.net/en/image/textrendering
final _drawnText = RegExp(r'\btext\s*:', caseSensitive: false);

/// `|`, but not in the tags `:|` and `|_|`.
final _separator = RegExp(r'(?<![:;=|_\\])\\?\|(?![|_])');
final _edges = RegExp(r'^[\s,]+|[\s,]+$');

/// A prompt as NovelAI's models from the fourth on take it: the scene, and
/// apart from it everyone in it, so that the hair of one does not end up on
/// another. In the prompt a `|` stands before each of them.
/// https://docs.novelai.net/en/image/multiplecharacters
({String scene, List<String> characters}) splitNovelAiPrompt(
  String prompt, {
  required int most,
}) {
  // `||a|b||` picks one of them at random.
  if (prompt.contains('||')) return (scene: prompt.trim(), characters: []);
  final [scene, ...others] = prompt.split(_separator);
  final characters = [
    for (final other in others)
      if (other.replaceAll(_edges, '') case final text when text.isNotEmpty)
        text,
  ];
  return (
    scene: characters
        .skip(most)
        .fold(scene.replaceAll(_edges, ''), addNovelAiTags),
    characters: characters.take(most).toList(),
  );
}

/// [prompt] with [tags] behind it, but before a line it wants written.
String addNovelAiTags(String prompt, String tags) {
  final end = _drawnText.firstMatch(prompt)?.start ?? prompt.length;
  final before = prompt.substring(0, end).replaceAll(_edges, '');
  final after = prompt.substring(end).trim();
  return [
    before.isEmpty ? tags : '$before, $tags',
    if (after.isNotEmpty) after,
  ].join('\n');
}

/// [quality] for a picture of [prompt], which may want something written.
String novelAiQuality(String quality, String prompt) =>
    _drawnText.hasMatch(prompt)
    ? quality.split(', ').where((tag) => tag != 'no text').join(', ')
    : quality;
