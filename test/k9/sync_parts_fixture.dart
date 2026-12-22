// Pictures, and devices on a version before 18, for the sync tests.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/gallery_entry.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';

import 'stale_sync_harness.dart';

/// A device whose pictures are files in a temporary folder.
Device deviceWithPictures(String name, SharedFakeCloud cloud) {
  final root = Directory.systemTemp.createTempSync('sync_$name');
  addTearDown(() => root.deleteSync(recursive: true));
  return Device(name, cloud, images: DiskImageStore(root));
}

extension Pictures on Device {
  DiskImageStore get disk => images as DiskImageStore;

  /// Sets the avatar of [charId], adding the character when it is not there.
  void setAvatar(String charId, List<int> bytes) {
    final path = disk.write('avatars/$charId.png', bytes);
    final now = nowMs();
    characters.data[charId] =
        (characters.data[charId] ?? character(charId, updatedAt: now)).copyWith(
          avatarPath: path,
        );
  }

  List<int>? avatarOf(String charId) {
    final path = characters.data[charId]?.avatarPath;
    if (path == null || !disk.file(path).existsSync()) return null;
    return disk.file(path).readAsBytesSync();
  }

  void addImage(String charId, String imageId, List<int> bytes) {
    final c = characters.data[charId]!;
    characters.data[charId] = c.copyWith(
      gallery: [
        ...c.gallery,
        GalleryEntry(
          id: imageId,
          characterId: charId,
          imagePath: disk.write('gallery/$charId/$imageId.png', bytes),
        ),
      ],
    );
  }

  /// What the gallery does: the entry and its file go.
  void removeImage(String charId, String imageId) {
    final c = characters.data[charId]!;
    final image = c.gallery.singleWhere((e) => e.id == imageId);
    disk.file(image.imagePath).deleteSync();
    characters.data[charId] = c.copyWith(
      gallery: [
        for (final e in c.gallery)
          if (e.id != imageId) e,
      ],
    );
  }

  /// Ids of the images that are listed and whose file is here.
  List<String> galleryOf(String charId) => [
    for (final e in characters.data[charId]!.gallery)
      if (disk.file(e.imagePath).existsSync()) e.id,
  ]..sort();
}

/// The hash the manifest lists for [session] of a [ChatStore].
String hashOfChat(ChatSession session) =>
    SyncSerialization.computeChatMetadataHash(ChatStore.metadataOf(session));

ChatSession chat(String id, String charId, {int updatedAt = 0}) => ChatSession(
  id: id,
  characterId: charId,
  sessionIndex: 1,
  updatedAt: updatedAt,
);

MemoryBook memoryBook(
  String sessionId, {
  MemoryBookSettings settings = const MemoryBookSettings(),
  List<MemoryEntry> entries = const [],
  int updatedAt = 1,
}) => MemoryBook(
  id: 'mb_$sessionId',
  sessionId: sessionId,
  settings: settings,
  entries: entries,
  updatedAt: updatedAt,
);

/// [links] in a form that does not depend on the order.
Set<String> linkSet(LorebookActivations links) => {
  for (final (scope, map) in [
    ('character', links.character),
    ('chat', links.chat),
  ])
    for (final e in map.entries)
      for (final book in e.value) '$scope ${e.key} $book',
};

// ─── Before version 18 ──────────────────────────────────────────────

Map<String, dynamic> _withoutParts(Map<String, dynamic> manifest) => {
  ...manifest,
  'version': 17,
  'entries': {
    for (final e in (manifest['entries'] as Map<String, dynamic>).entries)
      e.key: {...e.value as Map<String, dynamic>}
        ..remove('detail')
        ..remove('merged'),
  },
  if (manifest['acceptedLocalHashes'] case final Map<String, dynamic> accepted)
    'acceptedLocalHashes': {
      for (final e in accepted.entries)
        e.key: (e.value as String).split('+').first,
    },
}..remove('localState');

/// Leaves [cloud] and [devices] as version 17 would have: without anything
/// version 18 added.
void asBeforeVersion18(SharedFakeCloud cloud, List<Device> devices) {
  cloud.files.remove(cloudPath(manifestPartsType, manifestPartsType));
  final path = cloudPath('manifest', 'manifest');
  cloud.files[path] = jsonEncode(
    _withoutParts(jsonDecode(cloud.files[path]!) as Map<String, dynamic>),
  );
  for (final path in cloud.files.keys.toList()) {
    if (!path.endsWith('.json')) continue;
    final data = jsonDecode(cloud.files[path]!) as Map<String, dynamic>;
    cloud.files[path] = jsonEncode(
      data
        ..remove('activations')
        ..remove('activationsRemoved')
        ..remove('galleryRemoved'),
    );
  }
  for (final device in devices) {
    device.prefs['gz_sync_manifest_v2'] = jsonEncode(
      _withoutParts(
        jsonDecode(device.prefs['gz_sync_manifest_v2']! as String)
            as Map<String, dynamic>,
      ),
    );
  }
}

/// What a push of a version before 18 does to the cloud for one entry: writes
/// [payload] as it is, and the manifest without what it does not know. Files
/// it does not know stay.
void oldVersionPushes(
  SharedFakeCloud cloud,
  String type,
  String id,
  Map<String, dynamic> payload, {
  required String hash,
  int? updatedAt,
}) {
  cloud.files[cloudPath(type, id)] = jsonEncode(payload);
  final path = cloudPath('manifest', 'manifest');
  final manifest = _withoutParts(
    jsonDecode(cloud.files[path]!) as Map<String, dynamic>,
  );
  (manifest['entries'] as Map<String, dynamic>)[entryKey(
    type,
    id,
  )] = SyncManifestEntry(
    type: type,
    id: id,
    path: cloudPath(type, id),
    updatedAt: updatedAt ?? nowMs(),
    hash: hash,
  ).toJson();
  cloud.files[path] = jsonEncode(manifest);
}
