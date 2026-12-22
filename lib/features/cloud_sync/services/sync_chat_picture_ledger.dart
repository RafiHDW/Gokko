import '../sync_models.dart';
import 'sync_chat_picture_codec.dart';

/// What this device remembers of chat pictures between two syncs, in
/// [SyncManifest.localState].
class SyncChatPictureLedger {
  static const _stateKey = 'chatPictures';

  Map<String, ChatPictureState> chats = {};

  /// Pictures no chat used, by when this was first seen.
  Map<String, int> orphans = {};

  /// Some chat stopped using a picture.
  bool sweepDue = false;

  /// Whether the chats from before this were searched for image files.
  bool searched = false;

  void load(SyncManifest previous) {
    final json = previous.localState[_stateKey];
    final map = json is Map ? json : const <String, Object?>{};
    chats = {
      if (map['chats'] case final Map<dynamic, dynamic> stored)
        for (final e in stored.entries)
          if (e.value case final Map<dynamic, dynamic> v)
            '${e.key}': ChatPictureState.fromJson(v),
    };
    orphans = {
      if (map['orphans'] case final Map<dynamic, dynamic> stored)
        for (final e in stored.entries)
          if (e.value case final int since) '${e.key}': since,
    };
    sweepDue = map['sweep'] == true;
    searched = map['searched'] == true;
  }

  Map<String, dynamic> saveInto(Map<String, dynamic> localState) => {
    ...localState,
    _stateKey: {
      'chats': {for (final e in chats.entries) e.key: e.value.toJson()},
      if (orphans.isNotEmpty) 'orphans': orphans,
      if (sweepDue) 'sweep': true,
      if (searched) 'searched': true,
    },
  };

  void remember(String id, ChatPictureState state) {
    final before = chats[id]?.names ?? const <String>{};
    if (before.difference(state.names).isNotEmpty) sweepDue = true;
    chats[id] = state;
  }

  /// Call after a push published [cloud].
  void finishPush(SyncManifest cloud) {
    searched = true;
    chats.removeWhere((id, state) {
      final gone = cloud.entries[entryKey('chat', id)]?.deleted ?? true;
      if (gone && state.names.isNotEmpty) sweepDue = true;
      return gone;
    });
  }
}

/// What this device knows of the pictures of one chat.
class ChatPictureState {
  /// [SyncManifestEntry.hash] and [SyncManifestEntry.merged] of the cloud
  /// version this is about.
  final String hash;
  final String? merged;

  /// Every picture that version or the copy here refers to.
  final Set<String> names;

  /// Pictures the messages here lack.
  final Set<String> missing;

  /// Files of image blocks that are not here: file name to picture name.
  final Map<String, String> files;

  /// The cloud's copy lacks pictures this device has.
  final bool resend;

  const ChatPictureState({
    this.hash = '',
    this.merged,
    this.names = const {},
    this.missing = const {},
    this.files = const {},
    this.resend = false,
  });

  ChatPictureState withMissing(
    Set<String> missing,
    Map<String, String> files,
  ) => ChatPictureState(
    hash: hash,
    merged: merged,
    names: names,
    missing: missing,
    files: files,
    resend: resend,
  );

  Map<String, dynamic> toJson() => {
    'hash': hash,
    'merged': ?merged,
    if (names.isNotEmpty) 'names': names.toList(),
    if (missing.isNotEmpty) 'missing': missing.toList(),
    if (files.isNotEmpty) 'files': files,
    if (resend) 'resend': true,
  };

  static Set<String> _strings(Object? json) => {
    if (json is List) ...json.whereType<String>(),
  };

  factory ChatPictureState.fromJson(Map<dynamic, dynamic> json) =>
      ChatPictureState(
        hash: '${json['hash'] ?? ''}',
        merged: json['merged'] as String?,
        names: _strings(json['names']),
        missing: _strings(json['missing']),
        files: SyncChatPictureCodec.filesIn({
          SyncChatPictureCodec.filesKey: json['files'],
        }),
        resend: json['resend'] == true,
      );
}
