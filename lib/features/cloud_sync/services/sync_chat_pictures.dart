import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../../core/models/chat_message.dart';
import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_chat_picture_codec.dart';
import 'sync_chat_picture_files.dart';
import 'sync_chat_picture_ledger.dart';
import 'sync_chat_picture_sweeper.dart';
import 'sync_publication.dart';
import 'sync_serialization.dart';

/// The pictures of chats, each a cloud file named by its content.
///
/// A push uploads the pictures the cloud lacks, then the chat, which only
/// refers to them. A pull puts them back. It never takes a picture away from a
/// message that has one here: messages cannot lose pictures in the app, so a
/// copy without them was written by a version that does not know the
/// references. This device then uploads the chat again ([ChatPictureState.resend]).
///
/// [SyncManifestEntry.merged] of a chat is the hash of which picture is where.
/// It never makes a conflict; when it moved while the chat did not, the
/// pictures alone are folded in.
class SyncChatPictures {
  /// Chats with more picture text than this are taken apart off the UI thread.
  static const _heavy = 512 * 1024;

  final CloudAdapter _adapter;
  final SyncChatStore _chats;
  final SyncChatPictureFiles _files;
  final _ledger = SyncChatPictureLedger();
  late final _sweeper = SyncChatPictureSweeper(_files, _ledger, _stateOf);

  final _extracted = Expando<ExtractedChat>();

  SyncChatPictures(this._adapter, this._chats, SyncImageStore images)
    : _files = SyncChatPictureFiles(_adapter, images);

  // ── State ──

  /// Call at the start of every operation.
  void load(SyncManifest previous) {
    _ledger.load(previous);
    _files.begin();
  }

  Map<String, dynamic> saveInto(Map<String, dynamic> localState) =>
      _ledger.saveInto(localState);

  // ── Push ──

  /// [session] as uploaded.
  Future<Map<String, dynamic>> payloadOf(ChatSession session) async {
    final chat = await _extract(session);
    if (chat.fileNames.isNotEmpty) {
      final here = await _files.filesHere(chat.fileNames);
      final files = {
        for (final name in chat.fileNames)
          name: ?here[name] ?? _ledger.chats[session.id]?.files[name],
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

  /// [SyncManifestEntry.merged] of [payload], null without pictures.
  static String? hashOf(Map<String, dynamic> payload) =>
      switch (SyncChatPictureCodec.places(payload)) {
        null => null,
        final places => SyncSerialization.computeSyncHash(places),
      };

  /// [SyncManifestEntry.merged] of [cloud]. An older version drops it for
  /// chats it left alone; the file is then still the one this device knows.
  String? mergedOf(SyncManifestEntry cloud) {
    final state = _ledger.chats[cloud.id];
    return cloud.merged ?? (state?.hash == cloud.hash ? state?.merged : null);
  }

  /// Whether the pictures in the cloud changed since this device last looked.
  bool cloudMoved(SyncManifestEntry cloud) =>
      cloud.merged != null && cloud.merged != _ledger.chats[cloud.id]?.merged;

  /// Whether an unchanged chat must go up for its pictures.
  Future<bool> mustUpload(SyncManifestEntry cloud) async {
    final state = _ledger.chats[cloud.id];
    if (state != null) return state.resend;
    if (_ledger.searched || cloud.merged != null) return false;
    // Older versions never uploaded the files of finished image blocks.
    if (!await _files.hasGenerated) {
      _ledger.searched = true;
      return false;
    }
    final session = await _chats.getById(cloud.id);
    if (session == null) return false;
    final chat = await _extract(session);
    if ((await _files.filesHere(chat.fileNames)).isEmpty) return false;
    _ledger.chats[cloud.id] = ChatPictureState(hash: cloud.hash, resend: true);
    return true;
  }

  /// Uploads the pictures of [payload] the cloud does not have.
  Future<void> upload(Map<String, dynamic> payload) => _files.upload(
    _extracted[payload]!.pictures,
    SyncChatPictureCodec.filesIn(payload),
  );

  /// [payload] is in the cloud as [entry].
  void uploaded(SyncManifestEntry entry, Map<String, dynamic> payload) {
    final names = SyncChatPictureCodec.namesIn(payload);
    final files = SyncChatPictureCodec.filesIn(payload);
    final had = _ledger.chats[entry.id]?.files ?? const <String, String>{};
    _ledger.remember(
      entry.id,
      ChatPictureState(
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
    final files = await _files.fetchFiles(SyncChatPictureCodec.filesIn(cloud));
    if (plan.fetched || files.fetched) {
      final latest = await _chats.getById(entry.id);
      if (latest?.updatedAt != local?.updatedAt ||
          latest?.messages.length != local?.messages.length) {
        throw StateError('The chat changed while its pictures arrived');
      }
    }
    final session = _keepDraft(
      SyncChatPictureCodec.fill(plan.session, plan.available),
      await _chats.getById(entry.id),
    );
    await _chats.put(session);
    await _settle(entry, cloud, there, session, files.missing);
  }

  /// What is being typed here stays, unless it was sent from the other device.
  static ChatSession _keepDraft(ChatSession pulled, ChatSession? local) {
    final draft = local?.draft?.trim() ?? '';
    if (draft.isEmpty ||
        pulled.messages.any((m) => m.content.trim() == draft)) {
      return pulled;
    }
    return pulled.copyWith(draft: local!.draft);
  }

  /// The chat [cloud] is the file of, with its pictures, without storing it.
  Future<ChatSession> read(Map<String, dynamic> cloud) async {
    final there = SyncChatPictureCodec.restore(cloud, const {});
    final plan = await _fetchFor(there, await _chats.getById(there.id));
    await _files.fetchFiles(SyncChatPictureCodec.filesIn(cloud));
    return SyncChatPictureCodec.fill(plan.session, plan.available);
  }

  /// Adds the pictures of [entry]'s file to the chat here, whose text stays.
  Future<void> fold(SyncManifestEntry entry) async {
    final local = await _chats.getById(entry.id);
    if (local == null) return;
    final own = await payloadOf(local);
    if (hashOf(own) == entry.merged) {
      final extracted = _extracted[own]!;
      final refs = _missingIn(extracted);
      _ledger.remember(
        entry.id,
        ChatPictureState(
          hash: entry.hash,
          merged: entry.merged,
          names: SyncChatPictureCodec.namesIn(own),
          missing: refs,
          files: _ledger.chats[entry.id]?.files ?? const {},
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
    final files = await _files.fetchFiles(SyncChatPictureCodec.filesIn(cloud));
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
      for (final e in _ledger.chats.entries)
        if (e.value.missing.isNotEmpty || e.value.files.isNotEmpty)
          e.key: e.value,
    };
    if (waiting.isEmpty) return;
    try {
      final listed = await _files.list();
      for (final MapEntry(key: id, value: state) in waiting.entries) {
        final available = <String, String>{};
        for (final name in state.missing.intersection(listed)) {
          final bytes = await _files.fetch(name);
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
        final files = await _files.fetchFiles({
          for (final e in state.files.entries)
            if (listed.contains(e.value)) e.key: e.value,
        });
        _ledger.chats[id] = state.withMissing(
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
    _ledger.chats[entry.id] =
        (_ledger.chats[entry.id] ?? const ChatPictureState()).withMissing(
          const {},
          missingFiles,
        );
    final own = await payloadOf(session);
    final ownPlaces = {...?SyncChatPictureCodec.places(own)};
    final inCloud = (await _extract(there)).payload
      ..[SyncChatPictureCodec.filesKey] = cloud[SyncChatPictureCodec.filesKey];
    final cloudPlaces = {...?SyncChatPictureCodec.places(inCloud)};
    _ledger.remember(
      entry.id,
      ChatPictureState(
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
      final bytes = await _files.fetch(name);
      if (bytes != null) {
        available[name] = SyncChatPictureCodec.dataUrl(name, bytes);
      }
    }
    return (session: session, available: available, fetched: fetched);
  }

  // ── Clean-up ──

  /// Call after a push published [cloud].
  void finishPush(SyncManifest cloud) => _ledger.finishPush(cloud);

  bool get wantsSweep => _sweeper.isDue;

  /// See [SyncChatPictureSweeper.sweep].
  Future<void> sweep({
    required SyncManifest cloud,
    required SyncManifest local,
    required Future<SyncPublicationView> Function() readCloud,
  }) => _sweeper.sweep(cloud: cloud, local: local, readCloud: readCloud);

  Future<ChatPictureState?> _stateOf(SyncManifestEntry entry) async {
    final session = await _chats.getById(entry.id);
    if (session == null) return null;
    final known = _ledger.chats[entry.id];
    final payload = await payloadOf(session);
    return ChatPictureState(
      hash: entry.hash,
      merged: known?.merged,
      names: SyncChatPictureCodec.namesIn(payload),
      missing: _missingIn(_extracted[payload]!),
      files: known?.files ?? const {},
      resend: known?.resend ?? false,
    );
  }
}

typedef _Fetched = ({
  ChatSession session,
  Map<String, String> available,
  bool fetched,
});
