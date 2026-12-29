import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../core/llm/json_repair.dart';
import '../../../core/models/character.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/persona.dart';
import '../../../core/utils/image_tag_markup.dart';
import '../../../core/utils/think_tags.dart';
import 'picture_marker.dart';

/// What the chat's model made of the end of the story.
@immutable
class ScenePrompts {
  /// The new background, or null when the scene is still the same or none was
  /// asked for.
  final String? background;

  /// The picture of the last message, or null when none was asked for.
  final String? picture;

  const ScenePrompts({this.background, this.picture});

  /// Throws a [FormatException] when [answer] holds no usable JSON object.
  factory ScenePrompts.parse(String answer) {
    final text = stripThinkTags(answer);
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end < start) {
      throw const FormatException('The model wrote no picture prompt');
    }
    final json = jsonDecode(repairJson(text.substring(start, end + 1)));
    if (json is! Map<String, dynamic>) {
      throw const FormatException('The model wrote no picture prompt');
    }
    String? prompt(String key) {
      final value = json[key];
      final prompt = value is String
          ? value.replaceAll(RegExp(r'\s+'), ' ').trim()
          : '';
      return prompt.isEmpty ? null : prompt;
    }

    final changed = '${json['changed']}'.toLowerCase() == 'true';
    return ScenePrompts(
      background: changed ? prompt('background') : null,
      picture: prompt('picture'),
    );
  }
}

/// The requests that word a picture outside a reply: the background, or a
/// picture the reader asks for. Pictures in replies are worded by the chat's
/// model as it writes (`pictureMarkerBlocks`).
abstract final class ScenePrompt {
  static const _storyMessages = 4;
  static const _messageLength = 3000;
  static const _looksLength = 1500;

  static const _task =
      'You write prompts for an anime image model. It reads Danbooru tags and '
      'short English phrases, separated by commas. Read the end of a roleplay '
      'and answer with one JSON object and nothing else. Write the prompts in '
      'English whatever language the story is in.';

  /// Asks whether the story moved on from [currentScene], the prompt of the
  /// background on screen, and what it looks like now.
  static List<Map<String, String>> background({
    required List<ChatMessage> messages,
    String currentScene = '',
    Character? character,
    Persona? persona,
  }) => _request(
    rules:
        '"changed": true when the story is now in another place than the '
        'current background shows, or the time of day, weather or light is '
        'clearly different, or there is no background yet. Otherwise false. '
        'Movement within the same room is not a change.\n'
        '"background": when changed, the place as a wide empty shot: '
        'location, notable objects, time of day, weather, light, mood. '
        'Never people, characters, body parts or names. Otherwise "".',
    example: {
      'changed': true,
      'background':
          'old library at night, tall bookshelves, candlelight, rain on the '
          'windows, cozy',
    },
    about: [
      'Current background: ${currentScene.isEmpty ? 'none yet' : currentScene}',
    ],
    story: _story(messages, character, persona),
  );

  /// Asks for a picture of the last of [messages], with everyone described
  /// [apart] from the scene.
  static List<Map<String, String>> picture({
    required List<ChatMessage> messages,
    bool apart = false,
    Character? character,
    Persona? persona,
  }) => _request(
    rules:
        '"picture": the most visual moment of the last message. $pictureRule'
        '${apart ? ' $charactersRule' : ''}',
    example: {
      'picture':
          '1girl, solo, long silver hair, green eyes, black coat, reading by '
          'candlelight, soft smile, old library, night',
    },
    about: _looks(character, persona),
    story: _story(messages, character, persona),
  );

  static List<Map<String, String>> _request({
    required String rules,
    required Map<String, dynamic> example,
    required Iterable<String> about,
    required String story,
  }) => [
    {
      'role': 'system',
      'content': [_task, rules, 'Example: ${jsonEncode(example)}'].join('\n\n'),
    },
    {
      'role': 'user',
      'content': [...about, 'End of the story:\n$story'].join('\n\n'),
    },
  ];

  static Iterable<String> _looks(Character? character, Persona? persona) sync* {
    if (character != null) {
      final appearance = (character.appearance ?? '').trim();
      final looks = appearance.isEmpty
          ? (character.description ?? '').trim()
          : appearance;
      yield '${character.name}: ${_head(looks, _looksLength)}';
    }
    final about = (persona?.prompt ?? '').trim();
    if (persona != null && about.isNotEmpty) {
      yield '${persona.name}: ${_head(about, _looksLength)}';
    }
  }

  static String _story(
    List<ChatMessage> messages,
    Character? character,
    Persona? persona,
  ) {
    final story = messages.where((m) => m.belongsInPrompt).toList();
    final from = story.length > _storyMessages
        ? story.length - _storyMessages
        : 0;
    return [
      for (final message in story.skip(from))
        '${message.role == 'user' ? persona?.name ?? 'User' : character?.name ?? 'Character'}: '
            '${_tail(_plain(message.content))}',
    ].join('\n\n');
  }

  static String _plain(String text) =>
      ImageTagMarkup.withoutMarkers(stripThinkTags(text))
          .replaceAll(RegExp(r'<[^>]*>'), ' ')
          .replaceAll(RegExp(r'[ \t]+'), ' ')
          .trim();

  static String _head(String text, int length) =>
      text.length <= length ? text : text.substring(0, length);

  /// The end is where the story is now.
  static String _tail(String text) => text.length <= _messageLength
      ? text
      : text.substring(text.length - _messageLength);
}
