import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import '../../core/models/chat_message.dart';
import '../../core/utils/image_tag_markup.dart';

typedef DrawnPicture = ({String path, String prompt});

/// The pictures Gokko drew for one place in one version of a message.
///
/// They are kept beside the text, in that version's `swipesMeta`, and joined
/// to it only on its way to the chat page. So no prompt, summary, memory or
/// copy ever sees them, and drawing one does not count as an edit.
///
/// The place is what the marker in the text asks for ([marker]), or [below]
/// for a picture the reader asked for, which goes under the text.
@immutable
class MessagePictures {
  static const metaKey = 'drawnPictures';

  /// The place under the text.
  static const below = '';

  /// Oldest first. Paths are relative to the data folder.
  final List<DrawnPicture> items;

  /// The one on screen.
  final int index;

  const MessagePictures([this.items = const [], this.index = 0]);

  /// Of the version of [message] on screen, or of [swipeId].
  factory MessagePictures.of(
    ChatMessage message, {
    int? swipeId,
    String place = below,
  }) {
    final stored = _stored(message, swipeId)?[place];
    if (stored is! Map) return const MessagePictures();
    final list = stored['items'];
    final items = <DrawnPicture>[
      if (list is List)
        for (final item in list)
          if (item case {'path': final String path})
            (path: path, prompt: '${item['prompt'] ?? ''}'),
    ];
    if (items.isEmpty) return const MessagePictures();
    final index = stored['index'];
    return MessagePictures(
      items,
      (index is int ? index : 0).clamp(0, items.length - 1),
    );
  }

  static Map<dynamic, dynamic>? _stored(ChatMessage message, [int? swipeId]) {
    final version = swipeId ?? message.swipeId;
    if (version < 0 || version >= message.swipesMeta.length) return null;
    final stored = message.swipesMeta[version][metaKey];
    return stored is Map ? stored : null;
  }

  bool get isEmpty => items.isEmpty;

  /// With [picture] added and shown.
  MessagePictures adding(DrawnPicture picture) =>
      MessagePictures([...items, picture], items.length);

  MessagePictures showing(int index) =>
      index < 0 || index >= items.length ? this : MessagePictures(items, index);

  /// Without the one on screen; the one before it takes its place.
  MessagePictures removingShown() => isEmpty
      ? this
      : MessagePictures([...items]..removeAt(index), index > 0 ? index - 1 : 0);

  /// [message] with these as the pictures at [place] in version [swipeId].
  ChatMessage putOn(
    ChatMessage message, {
    required int swipeId,
    String place = below,
  }) {
    if (swipeId < 0) return message;
    final meta = [...message.swipesMeta];
    while (meta.length <= swipeId) {
      meta.add(<String, dynamic>{});
    }
    final places = <String, dynamic>{
      for (final MapEntry(:key, :value)
          in (_stored(message, swipeId) ?? const {}).entries)
        if (key != place) '$key': value,
      if (!isEmpty)
        place: {
          'items': [
            for (final item in items)
              {'path': item.path, 'prompt': item.prompt},
          ],
          'index': index,
        },
    };
    meta[swipeId] = {...meta[swipeId]}..remove(metaKey);
    if (places.isNotEmpty) meta[swipeId][metaKey] = places;
    return message.copyWith(swipesMeta: meta);
  }

  String get _block => ImageTagMarkup.encodeResultElement(
    ImageBlockPayload(
      paths: [for (final item in items) item.path],
      activeIndex: index,
      instruction: jsonEncode({'prompt': items[index].prompt}),
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is MessagePictures &&
      other.index == index &&
      listEquals(other.items, items);

  @override
  int get hashCode => Object.hash(index, Object.hashAll(items));

  // ── Of a whole message ──

  /// Whether both versions on screen show the same pictures.
  static bool sameOn(ChatMessage a, ChatMessage b) =>
      identical(a.swipesMeta, b.swipesMeta) ||
      const DeepCollectionEquality().equals(_stored(a), _stored(b));

  /// What a marker asks for, when it is one the chat model wrote.
  ///
  /// Null for a block of an older version that already holds pictures: that
  /// one stays as it is.
  static String? marker(ImageBlock block) =>
      block.kind == ImageBlockKind.pending && block.paths.isEmpty
      ? block.instruction.trim()
      : null;

  /// What the markers in [message] ask for that has no picture yet.
  static List<String> missing(ChatMessage message) => {
    for (final block in ImageTagMarkup.scanImageBlocks(message.content))
      if (marker(block) case final place? when place.isNotEmpty)
        if (MessagePictures.of(message, place: place).isEmpty) place,
  }.toList();

  /// The words to draw for a marker: tags, or the JSON other presets use.
  static String promptOf(String place) {
    if (place.startsWith('{')) {
      try {
        if (jsonDecode(place) case {'prompt': final String prompt}) {
          return prompt.trim();
        }
      } on FormatException {
        // Drawn as it is written.
      }
    }
    return place;
  }

  /// [text] of [message] as the page shows it: every marker replaced by its
  /// pictures, and the ones the reader asked for under the text.
  ///
  /// A marker without a picture stays, for the page to draw a placeholder,
  /// when [coming]; otherwise the reader sees nothing of it.
  static String onPage(
    ChatMessage message,
    String text, {
    bool coming = false,
  }) {
    if (message.role == 'user') return text;
    final typing = message.isTyping;
    var result = typing ? text.replaceFirst(_halfMarker, '') : text;
    final markers = _markers(result);
    if (markers.isNotEmpty) {
      // Macros and display scripts may have changed the words of a marker.
      final stored = _markers(message.content);
      for (var i = markers.length - 1; i >= 0; i--) {
        final block = markers[i];
        final place = (stored.length == markers.length ? stored[i] : block)
            .instruction
            .trim();
        final pictures = _marked(message, place);
        if (pictures.isEmpty && coming && place.isNotEmpty) continue;
        result = result.replaceRange(
          block.start,
          block.end,
          pictures.isEmpty ? '' : pictures._block,
        );
      }
      result = result.trimRight();
    }
    // While a reply is being written over this version, the pictures below
    // are of the text it replaces.
    final under = typing
        ? const MessagePictures()
        : MessagePictures.of(message);
    if (under.isEmpty) return result;
    return result.trim().isEmpty
        ? under._block
        : '${result.trimRight()}\n\n${under._block}';
  }

  /// The place of the [blockIndex]-th picture block on the page, or null when
  /// that one is not Gokko's. Counts what [onPage] shows.
  static String? placeAt(
    ChatMessage message,
    int blockIndex, {
    bool coming = false,
  }) {
    final places = [
      for (final block in ImageTagMarkup.scanImageBlocks(message.content))
        if (marker(block) case final place?) ...[
          if (!_marked(message, place).isEmpty)
            place
          else if (coming && place.isNotEmpty)
            null,
        ] else
          null,
      if (!MessagePictures.of(message).isEmpty) below,
    ];
    return places.elementAtOrNull(blockIndex);
  }

  /// A bare `[IMG:GEN]` asks for nothing, and its empty words are not [below].
  static MessagePictures _marked(ChatMessage message, String place) =>
      place.isEmpty
      ? const MessagePictures()
      : MessagePictures.of(message, place: place);

  static List<ImageBlock> _markers(String text) => [
    for (final block in ImageTagMarkup.scanImageBlocks(text))
      if (marker(block) != null) block,
  ];

  /// A marker the reply has not finished writing.
  static final _halfMarker = RegExp(
    r'\[(?:I(?:M(?:G(?::(?:G(?:E(?:N(?::[^\]]*)?)?)?)?)?)?)?)?$',
  );
}
