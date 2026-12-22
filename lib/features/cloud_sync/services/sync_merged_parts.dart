import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/models/character.dart';
import '../../../core/models/gallery_entry.dart';
import '../../../core/models/lorebook.dart';
import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_gallery_merge.dart';
import 'sync_lorebook_links.dart';
import 'sync_serialization.dart';

/// The parts of an entry that merge instead of conflicting: a character's
/// gallery and the lorebook links ([SyncManifestEntry.merged]).
///
/// A pull folds the cloud's part into this device's, whatever is decided about
/// the rest of the entry. A push never folds: it leaves an entry whose part
/// moved in the cloud for the next pull, so nothing here is replaced unseen.
/// What both sides last agreed on lives in [SyncManifest.localState].
class SyncMergedParts {
  static const _galleriesKey = 'galleries';
  static const _linksKey = 'lorebookLinks';

  final CloudAdapter _adapter;
  final SyncCharacterStore _characters;
  final SyncImageStore _images;
  final Future<void> Function(LorebookActivations) _saveLinks;

  Map<String, List<GalleryEntry>> _local = {};
  Map<String, GalleryBase> _galleries = {};
  LorebookLinksBase? _links;

  /// Characters whose cloud gallery lacks files this device has.
  final Set<String> _incomplete = {};

  /// Books of an older version's file, until what they link to has arrived.
  List<Lorebook>? _columnBooks;

  SyncMergedParts(
    this._adapter,
    this._characters,
    this._images,
    this._saveLinks,
  );

  static bool handles(String type) =>
      type == 'character' || type == 'lorebooks';

  /// Call at the start of every operation.
  Future<void> load(SyncManifest previous) async {
    _local = {for (final c in await _characters.getAll()) c.id: c.gallery};
    final galleries = previous.localState[_galleriesKey];
    _galleries = {
      if (galleries is Map)
        for (final e in galleries.entries)
          // A character that is gone here says nothing about its images.
          if (_local.containsKey(e.key))
            '${e.key}': ?GalleryBase.fromJson(e.value),
    };
    _links = LorebookLinksBase.fromJson(previous.localState[_linksKey]);
    _incomplete.clear();
    _columnBooks = null;
  }

  Map<String, dynamic> saveInto(Map<String, dynamic> localState) => {
    ...localState,
    _galleriesKey: {
      for (final e in _galleries.entries)
        if (!e.value.isEmpty) e.key: e.value.toJson(),
    },
    _linksKey: ?_links?.toJson(),
  };

  void forgetCharacter(String id) {
    _galleries.remove(id);
    _local.remove(id);
  }

  /// [SyncManifestEntry.merged] of the local copy.
  Future<String> localHash(SyncManifestEntry entry) async =>
      entry.type == 'lorebooks'
      ? LorebookLinks.hashOf(await links())
      : GalleryMerge.hashOf(
          _view(
            _local[entry.id] ?? const [],
            _galleries[entry.id],
          ).images.map((e) => e.id),
        );

  /// [SyncManifestEntry.merged] of the cloud copy. Older versions leave it
  /// out; then it is what this device read from that same file, if it did.
  String cloudHash(SyncManifestEntry cloud) {
    if (cloud.merged != null) return cloud.merged!;
    final base = _baseOf(cloud);
    return base != null && base.file == cloud.hash ? base.merged : '';
  }

  /// Whether the cloud's part changed since this device last agreed on it. A
  /// file of an older version never counts: its part is folded in when the
  /// file itself is pulled.
  bool cloudMoved(SyncManifestEntry cloud, String local) =>
      cloud.merged != null &&
      cloud.merged != (_baseOf(cloud)?.merged ?? '') &&
      cloud.merged != local;

  /// Whether the local part must go up although the rest is unchanged.
  bool mustUpload(SyncManifestEntry cloud, String local) =>
      _incomplete.contains(cloud.id) || cloudHash(cloud) != local;

  ({String file, String merged})? _baseOf(SyncManifestEntry entry) {
    if (entry.type == 'lorebooks') {
      final base = _links;
      return base == null ? null : (file: base.fileHash, merged: base.merged);
    }
    final base = _galleries[entry.id];
    return base == null ? null : (file: base.fileHash, merged: base.merged);
  }

  /// Local and [cloud] hold the same part.
  Future<void> agreed(SyncManifestEntry cloud, String local) async {
    if (cloudHash(cloud) != local) return;
    if (cloud.type == 'lorebooks') {
      _links = LorebookLinksBase(
        fileHash: cloud.hash,
        merged: local,
        links: cloud.merged == null && local.isEmpty
            ? _links?.links
            : await links(),
        removed: _links?.removed ?? const LorebookActivations(),
      );
      return;
    }
    final base = _galleries[cloud.id];
    if (base == null && local.isEmpty) return;
    final view = _view(_local[cloud.id] ?? const [], base);
    _galleries[cloud.id] = _agreedBase(
      cloud.hash,
      view.images,
      view.removed,
      base,
    );
  }

  /// [payload] is in the cloud as [entry].
  void uploaded(SyncManifestEntry entry, Map<String, dynamic> payload) {
    if (entry.type == 'lorebooks') {
      final links = LorebookLinks.parse(payload[lorebookLinksKey]);
      _links = LorebookLinksBase(
        fileHash: entry.hash,
        merged: LorebookLinks.hashOf(links),
        links: links,
        removed: LorebookLinks.parse(payload[lorebookLinksRemovedKey]),
      );
      return;
    }
    _incomplete.remove(entry.id);
    _galleries[entry.id] = _agreedBase(
      entry.hash,
      GalleryMerge.parse(payload['gallery']),
      GalleryMerge.parseIds(payload[galleryRemovedKey]),
      _galleries[entry.id],
    );
  }

  static GalleryBase _agreedBase(
    String fileHash,
    List<GalleryEntry> images,
    Set<String> removed,
    GalleryBase? base,
  ) {
    final missing = base?.missing ?? const <String, GalleryEntry>{};
    return GalleryBase(
      fileHash: fileHash,
      merged: GalleryMerge.hashOf(images.map((e) => e.id)),
      known: {
        for (final e in images)
          if (!missing.containsKey(e.id)) e.id: e,
      },
      removed: removed,
      missing: missing,
    );
  }

  // ── Lorebook links ──

  Future<LorebookActivations> links() async => LorebookLinks.decode(
    (await SharedPreferences.getInstance()).getString(LorebookLinks.prefsKey),
  );

  /// The links as uploaded with [books].
  Future<Map<String, dynamic>> linksPayload(Iterable<Lorebook> books) async {
    final local = await links();
    return {
      lorebookLinksKey: local.toJson(),
      lorebookLinksRemovedKey: LorebookLinks.removed(
        local: local,
        base: _links,
        books: {for (final book in books) book.id},
      ).toJson(),
    };
  }

  /// Folds the links of a lorebooks file in. One without any (an older
  /// version's) waits for [finishColumns].
  Future<void> foldLinks(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud,
    List<Lorebook> books,
  ) async {
    final map = cloud[lorebookLinksKey];
    if (map is! Map) {
      _columnBooks = books;
      _links = LorebookLinksBase(
        fileHash: entry.hash,
        merged: '',
        links: _links?.links,
        removed: _links?.removed ?? const LorebookActivations(),
      );
      return;
    }
    final there = LorebookLinks.parse(map);
    final gone = LorebookLinks.parse(cloud[lorebookLinksRemovedKey]);
    final merged = LorebookLinks.merge(
      local: await links(),
      cloud: there,
      gone: gone,
      base: _links?.links,
    );
    await _saveLinks(merged);
    _links = LorebookLinksBase(
      fileHash: entry.hash,
      merged: entry.merged ?? LorebookLinks.hashOf(there),
      links: there,
      removed: gone,
    );
  }

  /// Adds the links an older version stored on the books themselves. Runs once
  /// the characters and chats of the same pull are here. A target counts as
  /// existing when it is here or [listed] in the cloud; without [listed] no
  /// link is dropped.
  Future<void> finishColumns({
    Set<String>? listed,
    required Future<Set<String>> Function() chatIds,
  }) async {
    final books = _columnBooks;
    if (books == null) return;
    _columnBooks = null;
    final targets = {
      for (final c in await _characters.getAll()) entryKey('character', c.id),
      for (final id in await chatIds()) entryKey('chat', id),
      ...?listed,
    };
    await _saveLinks(
      LorebookLinks.mergeColumns(
        local: await links(),
        base: _links?.links,
        books: books,
        targetExists: (scope, id) =>
            listed == null || targets.contains(entryKey(scope, id)),
      ),
    );
  }

  // ── Galleries ──

  GalleryView _view(List<GalleryEntry> local, GalleryBase? base) =>
      GalleryMerge.view(local, base, hasFile);

  bool hasFile(GalleryEntry entry) {
    if (entry.imagePath.isEmpty) return false;
    final path = _images.absolutePath(entry.imagePath);
    return path != null && File(path).existsSync();
  }

  /// [c] as uploaded, with the gallery both sides are to have.
  Map<String, dynamic> characterPayload(Character c) {
    final view = _view(c.gallery, _galleries[c.id]);
    return c.toJson()
      ..['gallery'] = [for (final e in view.images) e.toJson()]
      ..[galleryRemovedKey] = (view.removed.toList()..sort());
  }

  /// The images of an uploaded [payload] the cloud does not have yet.
  List<GalleryEntry> newImages(
    String id,
    Map<String, dynamic> payload, {
    required bool cloudHasFile,
  }) {
    final base = cloudHasFile ? _galleries[id] : null;
    return [
      for (final e in GalleryMerge.parse(payload['gallery']))
        if (!(base?.known.containsKey(e.id) ?? false) && hasFile(e)) e,
    ];
  }

  bool lacksBase(SyncManifestEntry cloud) =>
      cloud.type == 'character' &&
      cloud.merged == null &&
      !_galleries.containsKey(cloud.id);

  /// Before the first upload of a character an older version wrote: takes the
  /// images its file lists as the base, so none is dropped from it, and notes
  /// which of them never made it to the cloud.
  Future<void> readOlderGallery(SyncManifestEntry cloud) async {
    final Map<String, dynamic> data;
    try {
      data = await SyncSerialization.readRequiredCloudEntity(_adapter, cloud);
    } on CloudFileNotFoundException {
      return;
    }
    final there = GalleryMerge.byId(GalleryMerge.parse(data['gallery']));
    if (there.isEmpty) return;
    final files = {
      for (final f in await _adapter.listFolder(
        '$cloudBase/gallery/${cloud.id}',
      ))
        f.name.split('.').first,
    };
    final here = GalleryMerge.byId(_local[cloud.id] ?? const []);
    _galleries[cloud.id] = GalleryBase(
      fileHash: cloud.hash,
      merged: GalleryMerge.hashOf(there.keys),
      known: {
        for (final id in there.keys)
          if (files.contains(id)) id: ?here[id],
      },
      missing: {
        for (final e in there.entries)
          if (!here.containsKey(e.key)) e.key: e.value,
      },
    );
    if (there.keys.any(
      (id) => !files.contains(id) && here[id] != null && hasFile(here[id]!),
    )) {
      _incomplete.add(cloud.id);
    }
  }

  /// The images of a character file that are to be fetched for [local].
  List<GalleryEntry> wantedImages(
    String id,
    Map<String, dynamic> cloud,
    List<GalleryEntry> local,
  ) {
    final base = _galleries[id];
    return GalleryMerge.wanted(cloud, base, _view(local, base));
  }

  /// The gallery of [id] after folding a character file in; see
  /// [GalleryMerge.fold]. [exists] is false when the character is new here.
  ({List<GalleryEntry> gallery, List<GalleryEntry> dropped}) foldGallery(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud, {
    required List<GalleryEntry> local,
    required Map<String, GalleryEntry> arrived,
  }) {
    final base = _galleries[entry.id];
    final result = GalleryMerge.fold(
      cloud: cloud,
      fileHash: entry.hash,
      merged: entry.merged,
      local: local,
      base: base,
      view: _view(local, base),
      arrived: arrived,
    );
    _galleries[entry.id] = result.base;
    _local[entry.id] = result.gallery;
    return (gallery: result.gallery, dropped: result.dropped);
  }

  Map<String, GalleryEntry> missingImages(String id) =>
      _galleries[id]?.missing ?? const {};

  Iterable<String> get charactersMissingImages => [
    for (final e in _galleries.entries)
      if (e.value.missing.isNotEmpty) e.key,
  ];

  /// [image] of character [id] was not in the cloud before and is here now.
  void arrivedLate(String id, GalleryEntry image) {
    final base = _galleries[id]!;
    _galleries[id] = GalleryBase(
      fileHash: base.fileHash,
      merged: base.merged,
      known: {...base.known, image.id: image},
      removed: base.removed,
      missing: {...base.missing}..remove(image.id),
    );
    _local[id] = [...?_local[id], image];
  }
}
