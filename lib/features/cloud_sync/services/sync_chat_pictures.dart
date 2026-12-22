import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../../core/models/chat_message.dart';
import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_chat_picture_codec.dart';
import 'sync_image_hashes.dart';
import 'sync_publication.dart';
import 'sync_queue.dart';
import 'sync_serialization.dart';

/// The pictures of chats, each a cloud file named by its content.
///
/// A push uploads the pictures the cloud lacks, then the chat, which only
/// refers to them. A pull puts them back. It never takes a picture away from a
/// message that has one here: messages cannot lose pictures in the app, so a
/// copy without them was written by a version that does not know the
/// references. This device then uploads the chat again ([_ChatState.resend]).
///
/// [SyncManifestEntry.merged] of a chat is the hash of which picture is where.
/// It never makes a conflict; when it moved while the chat did not, the
/// pictures alone are folded in.
class SyncChatPictures {
  static const folder = '$cloudBase/chat_pictures';
  static const _stateKey = 'chatPictures';
  static const _generated = 'generated';

  /// Chats with more picture text than this are taken apart off the UI thread.
  static const _heavy = 512 * 1024;

  /// How long no chat may have used a picture before its file goes.
  static const orphanAge = Duration(days: 1);
  static const _sweepReads = 100;
  static const _sweepBatch = 5;

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  final CloudAdapter _adapter;
  final SyncChatStore _chats;
  final SyncImageStore _images;

  Map<String, _ChatState> _state = {};

  /// Pictures no chat used, by when this was first seen.
  Map<String, int> _orphans = {};
  bool _sweepDue = false;

  /// Whether the chats from before this were searched for image files.
  bool _searched = false;

  final _extracted = Expando<ExtractedChat>();
  final Map<String, Future<void>> _uploads = {};
  Future<Set<String>>? _listing;

  SyncChatPictures(this._adapter, this._chats, this._images);

  static String pathOf(String name) => '$folder/$name';

  // ── State ──

  /// Call at the start of every operation.
  void load(SyncManifest previous) {
    final json = previous.localState[_stateKey];
    final map = json is Map ? json : const <String, Object?>{};
    _state = {
      if (map['chats'] case final Map<dynamic, dynamic> chats)
        for (final e in chats.entries)
          if (e.value case final Map<dynamic, dynamic> v)
            '${e.key}': _ChatState.fromJson(v),
    };
    _orphans = {
      if (map['orphans'] case final Map<dynamic, dynamic> orphans)
        for (final e in orphans.entries)
          if (e.value case final int since) '${e.key}': since,
    };
    _sweepDue = map['sweep'] == true;
    _searched = map['searched'] == true;
    _uploads.clear();
    _listing = null;
  }

  Map<String, dynamic> saveInto(Map<String, dynamic> localState) => {
    ...localState,
    _stateKey: {
      'chats': {for (final e in _state.entries) e.key: e.value.toJson()},
      if (_orphans.isNotEmpty) 'orphans': _orphans,
      if (_sweepDue) 'sweep': true,
      if (_searched) 'searched': true,
    },
  };

  void _remember(String id, _ChatState state) {
    final before = _state[id]?.names ?? const <String>{};
    if (before.difference(state.names).isNotEmpty) _sweepDue = true;
    _state[id] = state;
  }

  // ── Push ──

  /// [session] as uploaded.
  Future<Map<String, dynamic>> payloadOf(ChatSession session) async {
    final chat = await _extract(session);
    if (chat.fileNames.isNotEmpty) {
      final here = await _filesHere(chat.fileNames);
      final files = {
        for (final name in chat.fileNames)
          name: ?here[name] ?? _state[session.id]?.files[name],
      };
      if (files.isNotEmpty) {
        chat.payload[SyncChatPictureCodec.filesKey] = files;
      }
    }
    _extracted[chat.payload] = chat;
    return chat.payload;
  }

  static Future<ExtractedChat> _extract(ChatSession session) {
    var size = 0;
    for (final m in session.messages) {
      size += m.content.length;
      for (final a in m.storedAttachments) {
        size += a.length;
      }
    }
    return size < _heavy
        ? Future.value(SyncChatPictureCodec.extract(session))
        : Isolate.run(() => SyncChatPictureCodec.extract(session));
  }

  /// Picture name of each of [files] that is on this device.
  Future<Map<String, String>> _filesHere(Iterable<String> files) async {
    final hashes = await SyncImageHashes(
      _images,
    ).ofAll([for (final file in files) '$_generated/$file']);
    return {
      for (final file in files)
        if (hashes['$_generated/$file'] case final hash?)
          file: '$hash.${_subtypeOf(file)}',
    };
  }

  static String _subtypeOf(String file) =>
      switch (file.split('.').last.toLowerCase()) {
        'jpg' => 'jpeg',
        final ext => ext,
      };

  /// [SyncManifestEntry.merged] of [payload], null without pictures.
  static String? hashOf(Map<String, dynamic> payload) =>
      switch (SyncChatPictureCodec.places(payload)) {
        null => null,
        final places => SyncSerialization.computeSyncHash(places),
      };

  /// [SyncManifestEntry.merged] of [cloud]. An older version drops it for
  /// chats it left alone; the file is then still the one this device knows.
  String? mergedOf(SyncManifestEntry cloud) {
    final state = _state[cloud.id];
    return cloud.merged ?? (state?.hash == cloud.hash ? state?.merged : null);
  }

  /// Whether the pictures in the cloud changed since this device last looked.
  bool cloudMoved(SyncManifestEntry cloud) =>
      cloud.merged != null && cloud.merged != _state[cloud.id]?.merged;

  /// Whether an unchanged chat must go up for its pictures.
  Future<bool> mustUpload(SyncManifestEntry cloud) async {
    final state = _state[cloud.id];
    if (state != null) return state.resend;
    if (_searched || cloud.merged != null) return false;
    // Older versions never uploaded the files of finished image blocks.
    if (!await _hasGenerated) {
      _searched = true;
      return false;
    }
    final session = await _chats.getById(cloud.id);
    if (session == null) return false;
    final chat = await _extract(session);
    if ((await _filesHere(chat.fileNames)).isEmpty) return false;
    _state[cloud.id] = _ChatState(hash: cloud.hash, resend: true);
    return true;
  }

  Future<bool> get _hasGenerated async {
    final path = _images.absolutePath(_generated);
    if (path == null) return false;
    try {
      return !await Directory(path).list().isEmpty;
    } on FileSystemException {
      return false;
    }
  }

  /// Uploads the pictures of [payload] the cloud does not have. One failure
  /// does not keep the others from being sent.
  Future<void> upload(Map<String, dynamic> payload) async {
    final chat = _extracted[payload]!;
    final files = SyncChatPictureCodec.filesIn(payload);
    final errors = <Object>[];
    Future<void> send(String name, Future<Uint8List?> Function() read) async {
      try {
        await (_uploads[name] ??= _send(name, read));
      } catch (e) {
        // Another chat may show the same picture: let it try again.
        _uploads.remove(name)?.ignore();
        errors.add(e);
      }
    }

    for (final e in chat.pictures.entries) {
      await send(e.key, () async => SyncChatPictureCodec.bytesOf(e.value));
    }
    for (final e in files.entries) {
      await send(e.value, () => _readFile(e.key));
    }
    if (errors.isNotEmpty) throw SyncQueueAggregateError(errors);
  }

  Future<void> _send(String name, Future<Uint8List?> Function() read) async {
    if ((await (_listing ??= _listCloud(create: true))).contains(name)) return;
    final bytes = await read();
    if (bytes == null || !SyncChatPictureCodec.matches(name, bytes)) {
      throw StateError('A chat picture changed while it was uploaded');
    }
    await _adapter.uploadBinary(pathOf(name), bytes);
  }

  Future<Set<String>> _listCloud({bool create = false}) async {
    if (create) await _adapter.ensureFolder(folder);
    return {
      for (final file in await _adapter.listFolder(folder))
        if (!file.isFolder && SyncChatPictureCodec.isName(file.name)) file.name,
    };
  }

  Future<Uint8List?> _readFile(String file) async {
    final path = _images.absolutePath('$_generated/$file');
    if (path == null) return null;
    try {
      return await File(path).readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  /// [payload] is in the cloud as [entry].
  void uploaded(SyncManifestEntry entry, Map<String, dynamic> payload) {
    final names = SyncChatPictureCodec.namesIn(payload);
    final files = SyncChatPictureCodec.filesIn(payload);
    final had = _state[entry.id]?.files ?? const <String, String>{};
    _remember(
      entry.id,
      _ChatState(
        hash: entry.hash,
        merged: entry.merged,
        names: names,
        missing: names
            .difference({...?_extracted[payload]?.pictures.keys})
            .difference({...files.values}),
        files: {
          for (final e in files.entries)
            if (had[e.key] == e.value) e.key: e.value,
        },
      ),
    );
  }

  // ── Pull ──

  /// Stores the chat [cloud] is the file of, pictures included. Those are
  /// fetched before anything is stored.
  Future<void> apply(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud,
  ) async {
    final local = await _chats.getById(entry.id);
    final there = SyncChatPictureCodec.restore(cloud, const {});
    final plan = await _fetchFor(
      local == null
          ? there
          : SyncChatPictureCodec.withAttachmentsOf(there, local),
      local,
    );
    final files = await _fetchFiles(SyncChatPictureCodec.filesIn(cloud));
    if (plan.fetched || files.fetched) {
      final latest = await _chats.getById(entry.id);
      if (latest?.updatedAt != local?.updatedAt ||
          latest?.messages.length != local?.messages.length) {
        throw StateError('The chat changed while its pictures arrived');
      }
    }
    final session = SyncChatPictureCodec.fill(plan.session, plan.available);
    await _chats.put(session);
    await _settle(entry, cloud, there, session, files.missing);
  }

  /// Adds the pictures of [entry]'s file to the chat here, whose text stays.
  Future<void> fold(SyncManifestEntry entry) async {
    final local = await _chats.getById(entry.id);
    if (local == null) return;
    final own = await payloadOf(local);
    if (hashOf(own) == entry.merged) {
      final extracted = _extracted[own]!;
      final refs = _missingIn(extracted);
      _remember(
        entry.id,
        _ChatState(
          hash: entry.hash,
          merged: entry.merged,
          names: SyncChatPictureCodec.namesIn(own),
          missing: refs,
          files: _state[entry.id]?.files ?? const {},
        ),
      );
      if (refs.isEmpty) return;
    }
    final cloud = await SyncSerialization.readRequiredCloudEntity(
      _adapter,
      entry,
    );
    final there = SyncChatPictureCodec.restore(cloud, const {});
    final plan = await _fetchFor(
      SyncChatPictureCodec.withAttachmentsOf(local, there),
      local,
    );
    final files = await _fetchFiles(SyncChatPictureCodec.filesIn(cloud));
    final session = await _chats.mutateSession(
      sessionId: entry.id,
      mutate: (latest) => SyncChatPictureCodec.fill(
        SyncChatPictureCodec.withAttachmentsOf(latest, there),
        plan.available,
      ),
    );
    if (session == null) return;
    await _settle(entry, cloud, there, session, files.missing);
  }

  /// Looks again for the pictures earlier pulls did not find.
  Future<void> retryMissing() async {
    final waiting = {
      for (final e in _state.entries)
        if (e.value.missing.isNotEmpty || e.value.files.isNotEmpty)
          e.key: e.value,
    };
    if (waiting.isEmpty) return;
    try {
      final listed = await _listCloud(create: true);
      for (final MapEntry(key: id, value: state) in waiting.entries) {
        final available = <String, String>{};
        for (final name in state.missing.intersection(listed)) {
          final bytes = await _fetch(name);
          if (bytes != null) {
            available[name] = SyncChatPictureCodec.dataUrl(name, bytes);
          }
        }
        if (available.isNotEmpty) {
          await _chats.mutateSession(
            sessionId: id,
            mutate: (latest) => SyncChatPictureCodec.fill(latest, available),
          );
        }
        final files = await _fetchFiles({
          for (final e in state.files.entries)
            if (listed.contains(e.value)) e.key: e.value,
        });
        _state[id] = state.withMissing(
          state.missing.difference(available.keys.toSet()),
          {
            for (final e in state.files.entries)
              if (!listed.contains(e.value) || files.missing.containsKey(e.key))
                e.key: e.value,
          },
        );
      }
    } catch (e) {
      debugPrint('[sync] missing chat pictures: ${e.runtimeType}');
    }
  }

  /// Records what this device has of [entry] after taking its file in.
  Future<void> _settle(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud,
    ChatSession there,
    ChatSession session,
    Map<String, String> missingFiles,
  ) async {
    // Known before [payloadOf], which lists them for the next upload.
    _state[entry.id] = (_state[entry.id] ?? const _ChatState()).withMissing(
      const {},
      missingFiles,
    );
    final own = await payloadOf(session);
    final ownPlaces = {...?SyncChatPictureCodec.places(own)};
    final inCloud = (await _extract(there)).payload
      ..[SyncChatPictureCodec.filesKey] = cloud[SyncChatPictureCodec.filesKey];
    final cloudPlaces = {...?SyncChatPictureCodec.places(inCloud)};
    _remember(
      entry.id,
      _ChatState(
        hash: entry.hash,
        merged: entry.merged,
        names: {
          ...SyncChatPictureCodec.namesIn(own),
          ...SyncChatPictureCodec.namesIn(cloud),
        },
        missing: _missingIn(_extracted[own]!),
        files: missingFiles,
        // Only when nothing of the cloud's would go, so that two devices
        // never replace each other's copy in turns.
        resend:
            ownPlaces.length > cloudPlaces.length &&
            ownPlaces.containsAll(cloudPlaces),
      ),
    );
  }

  static Set<String> _missingIn(ExtractedChat chat) =>
      SyncChatPictureCodec.namesIn(
        {...chat.payload}..remove(SyncChatPictureCodec.filesKey),
      ).difference(chat.pictures.keys.toSet());

  /// The pictures [session] refers to: those [local] has, the others from the
  /// cloud. One that is not there is left out.
  Future<_Fetched> _fetchFor(ChatSession session, ChatSession? local) async {
    final wanted = _missingIn(await _extract(session));
    if (wanted.isEmpty) {
      return (
        session: session,
        available: const <String, String>{},
        fetched: false,
      );
    }
    final here = local == null
        ? const <String, String>{}
        : (await _extract(local)).pictures;
    final available = <String, String>{};
    var fetched = false;
    for (final name in wanted) {
      if (here[name] case final own?) {
        available[name] = own;
        continue;
      }
      fetched = true;
      final bytes = await _fetch(name);
      if (bytes != null) {
        available[name] = SyncChatPictureCodec.dataUrl(name, bytes);
      }
    }
    return (session: session, available: available, fetched: fetched);
  }

  /// Puts the [files] this device lacks into `generated/`.
  Future<({Map<String, String> missing, bool fetched})> _fetchFiles(
    Map<String, String> files,
  ) async {
    final missing = <String, String>{};
    var fetched = false;
    for (final MapEntry(key: file, value: name) in files.entries) {
      final path = _images.absolutePath('$_generated/$file');
      if (path == null || await File(path).exists()) continue;
      fetched = true;
      final bytes = await _fetch(name);
      if (bytes == null) {
        missing[file] = name;
        continue;
      }
      final dot = file.lastIndexOf('.');
      await _images.saveBytes(
        bytes,
        _generated,
        file.substring(0, dot),
        file.substring(dot + 1),
      );
    }
    return (missing: missing, fetched: fetched);
  }

  /// Null when the cloud does not have the picture, or not all of it.
  Future<Uint8List?> _fetch(String name) async {
    try {
      final bytes = await _adapter.downloadBinary(pathOf(name));
      return SyncChatPictureCodec.matches(name, bytes) ? bytes : null;
    } on CloudFileNotFoundException {
      return null;
    }
  }

  // ── Clean-up ──

  /// Call after a push published [cloud].
  void finishPush(SyncManifest cloud) {
    _searched = true;
    _state.removeWhere((id, state) {
      final gone = cloud.entries[entryKey('chat', id)]?.deleted ?? true;
      if (gone && state.names.isNotEmpty) _sweepDue = true;
      return gone;
    });
  }

  bool get wantsSweep => _sweepDue || _orphans.values.any(_isDue);

  bool _isDue(int since) =>
      now().millisecondsSinceEpoch - since >= orphanAge.inMilliseconds;

  /// Moves pictures no chat has used for [orphanAge] to the cloud's trash.
  ///
  /// Only when it is certain that nothing refers to them: what every chat in
  /// [cloud] shows is known here ([local] has the same version), and no other
  /// device is in the middle of a push. A push that began meanwhile may have
  /// counted on a file that just went, so the cloud is read once more after
  /// each batch, and the batch goes back up if anything moved.
  Future<void> sweep({
    required SyncManifest cloud,
    required SyncManifest local,
    required Future<SyncPublicationView> Function() readCloud,
  }) async {
    final used = await _picturesInUse(cloud, local);
    if (used == null) return;
    final chats = _chatVersions(cloud);
    Future<bool> unmoved() async {
      final view = await readCloud();
      final manifest = view.manifest;
      return view.complete &&
          view.notices.isEmpty &&
          manifest != null &&
          mapEquals(_chatVersions(manifest), chats);
    }

    final listed = await _listCloud(create: true);
    if (!await unmoved()) return;
    final seen = now().millisecondsSinceEpoch;
    _orphans = {
      for (final name in listed.difference(used))
        name: switch (_orphans[name]) {
          final since? when since <= seen => since,
          _ => seen,
        },
    };
    _sweepDue = false;
    final due = [
      for (final e in _orphans.entries)
        if (_isDue(e.value)) e.key,
    ];
    for (var i = 0; i < due.length; i += _sweepBatch) {
      final removed = <String, Uint8List>{};
      var settled = false;
      try {
        for (final name in due.skip(i).take(_sweepBatch)) {
          final bytes = await _adapter.downloadBinary(pathOf(name));
          removed[name] = bytes;
          await _adapter.trash(pathOf(name));
        }
        settled = await unmoved();
      } on CloudFileNotFoundException {
        // Another device cleans up, too.
      } finally {
        if (!settled) {
          _sweepDue = true;
          for (final e in removed.entries) {
            await _adapter.uploadBinary(pathOf(e.key), e.value);
          }
        }
      }
      if (!settled) return;
      removed.keys.forEach(_orphans.remove);
    }
  }

  static Map<String, String> _chatVersions(SyncManifest manifest) => {
    for (final e in manifest.entries.values)
      if (e.type == 'chat' && !e.deleted) e.id: '${e.hash} ${e.merged}',
  };

  /// Null when it is not known for every chat. What was learned is kept, so a
  /// large library is read over a few syncs.
  Future<Set<String>?> _picturesInUse(
    SyncManifest cloud,
    SyncManifest local,
  ) async {
    final used = <String>{};
    var reads = 0;
    for (final entry in cloud.entries.values) {
      if (entry.type != 'chat' || entry.deleted) continue;
      var state = _state[entry.id];
      if (state == null || state.hash != entry.hash) {
        final here = local.entries[entry.key];
        if (here == null || here.deleted || here.hash != entry.hash) {
          return null;
        }
        if (++reads > _sweepReads) return null;
        final session = await _chats.getById(entry.id);
        if (session == null) return null;
        final payload = await payloadOf(session);
        state = _ChatState(
          hash: entry.hash,
          merged: state?.merged,
          names: SyncChatPictureCodec.namesIn(payload),
          missing: _missingIn(_extracted[payload]!),
          files: state?.files ?? const {},
          resend: state?.resend ?? false,
        );
        _state[entry.id] = state;
      }
      used.addAll(state.names);
    }
    return used;
  }
}

typedef _Fetched = ({
  ChatSession session,
  Map<String, String> available,
  bool fetched,
});

/// What this device knows of the pictures of one chat.
class _ChatState {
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

  const _ChatState({
    this.hash = '',
    this.merged,
    this.names = const {},
    this.missing = const {},
    this.files = const {},
    this.resend = false,
  });

  _ChatState withMissing(Set<String> missing, Map<String, String> files) =>
      _ChatState(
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

  factory _ChatState.fromJson(Map<dynamic, dynamic> json) => _ChatState(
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
