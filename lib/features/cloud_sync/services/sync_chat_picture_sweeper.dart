import 'package:flutter/foundation.dart';

import '../cloud_adapter.dart';
import '../sync_models.dart';
import 'sync_chat_picture_files.dart';
import 'sync_chat_picture_ledger.dart';
import 'sync_publication.dart';

/// Cleans up cloud pictures no chat uses any more.
class SyncChatPictureSweeper {
  /// How long no chat may have used a picture before its file goes.
  static const orphanAge = Duration(days: 1);
  static const _reads = 100;
  static const _batch = 5;

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  final SyncChatPictureFiles _files;
  final SyncChatPictureLedger _ledger;

  /// What the chat of this entry shows, read from this device.
  final Future<ChatPictureState?> Function(SyncManifestEntry entry) _read;

  SyncChatPictureSweeper(this._files, this._ledger, this._read);

  bool get isDue => _ledger.sweepDue || _ledger.orphans.values.any(_isDue);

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

    final listed = await _files.list();
    if (!await unmoved()) return;
    final seen = now().millisecondsSinceEpoch;
    _ledger.orphans = {
      for (final name in listed.difference(used))
        name: switch (_ledger.orphans[name]) {
          final since? when since <= seen => since,
          _ => seen,
        },
    };
    _ledger.sweepDue = false;
    final due = [
      for (final e in _ledger.orphans.entries)
        if (_isDue(e.value)) e.key,
    ];
    for (var i = 0; i < due.length; i += _batch) {
      final removed = <String, Uint8List>{};
      var settled = false;
      try {
        for (final name in due.skip(i).take(_batch)) {
          removed[name] = await _files.takeOut(name);
        }
        settled = await unmoved();
      } on CloudFileNotFoundException {
        // Another device cleans up, too.
      } finally {
        if (!settled) {
          _ledger.sweepDue = true;
          for (final e in removed.entries) {
            await _files.putBack(e.key, e.value);
          }
        }
      }
      if (!settled) return;
      removed.keys.forEach(_ledger.orphans.remove);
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
      var state = _ledger.chats[entry.id];
      if (state == null || state.hash != entry.hash) {
        final here = local.entries[entry.key];
        if (here == null || here.deleted || here.hash != entry.hash) {
          return null;
        }
        if (++reads > _reads) return null;
        state = await _read(entry);
        if (state == null) return null;
        _ledger.chats[entry.id] = state;
      }
      used.addAll(state.names);
    }
    return used;
  }
}
