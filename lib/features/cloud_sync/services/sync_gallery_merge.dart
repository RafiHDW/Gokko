import '../../../core/models/gallery_entry.dart';
import 'sync_serialization.dart';

/// Ids of removed gallery images in a character's cloud file, next to
/// `gallery`. Its absence marks a file an older version wrote: that version
/// drops the gallery it pulls, so an image it does not list was not removed.
const String galleryRemovedKey = 'galleryRemoved';

/// What this device last agreed on with the cloud for one character's
/// gallery.
///
/// Image ids are made once and never reused, so two galleries merge by id:
/// every image either side has, minus the removed ones.
class GalleryBase {
  /// The `hash` of the file this describes.
  final String fileHash;

  /// Hash of the image ids in that file ([GalleryMerge.hashOf]).
  final String merged;

  /// The images both sides had, as stored here. One of these that is gone
  /// here was removed here.
  final Map<String, GalleryEntry> known;

  final Set<String> removed;

  /// Images the cloud lists whose file is not there. Kept in what this device
  /// uploads, and looked for again on every pull.
  final Map<String, GalleryEntry> missing;

  const GalleryBase({
    required this.fileHash,
    required this.merged,
    this.known = const {},
    this.removed = const {},
    this.missing = const {},
  });

  bool get isEmpty =>
      merged.isEmpty && known.isEmpty && removed.isEmpty && missing.isEmpty;

  Map<String, dynamic> toJson() => {
    'file': fileHash,
    'merged': merged,
    if (known.isNotEmpty) 'known': [for (final e in known.values) e.toJson()],
    if (removed.isNotEmpty) 'removed': [...removed],
    if (missing.isNotEmpty)
      'missing': [for (final e in missing.values) e.toJson()],
  };

  static GalleryBase? fromJson(Object? json) => switch (json) {
    {'file': final String file, 'merged': final String merged} => GalleryBase(
      fileHash: file,
      merged: merged,
      known: GalleryMerge.byId(GalleryMerge.parse(json['known'])),
      removed: GalleryMerge.parseIds(json['removed']),
      missing: GalleryMerge.byId(GalleryMerge.parse(json['missing'])),
    ),
    _ => null,
  };
}

/// The gallery as this device uploads it. `pending` are the images removed
/// here since the last agreement.
typedef GalleryView = ({
  List<GalleryEntry> images,
  Set<String> removed,
  Set<String> pending,
});

abstract final class GalleryMerge {
  static Map<String, GalleryEntry> byId(Iterable<GalleryEntry> entries) => {
    for (final e in entries) e.id: e,
  };

  /// Skips what cannot be read.
  static List<GalleryEntry> parse(Object? json) {
    final out = <GalleryEntry>[];
    if (json is! List) return out;
    for (final item in json) {
      if (item is GalleryEntry) out.add(item);
      if (item is! Map) continue;
      try {
        out.add(GalleryEntry.fromJson(item.cast<String, dynamic>()));
      } catch (_) {}
    }
    return out;
  }

  static Set<String> parseIds(Object? json) => {
    if (json is List) ...json.whereType<String>(),
  };

  static String hashOf(Iterable<String> ids) {
    final sorted = ids.toSet().toList()..sort();
    return sorted.isEmpty ? '' : SyncSerialization.computeSyncHash(sorted);
  }

  /// [local] is the stored gallery. Removing an image also deletes its file,
  /// so a known image whose file is still there ([fileExists]) only fell out
  /// of the list, when something saved an older copy of the character over
  /// it. That is not a removal, and other devices keep it.
  static GalleryView view(
    List<GalleryEntry> local,
    GalleryBase? base,
    bool Function(GalleryEntry) fileExists,
  ) {
    if (base == null) {
      return (images: local, removed: const {}, pending: const {});
    }
    final ids = {for (final e in local) e.id};
    final gone = [
      for (final e in base.known.values)
        if (!ids.contains(e.id)) e,
    ];
    final images = [
      ...local,
      ...gone.where(fileExists),
      for (final e in base.missing.values)
        if (!ids.contains(e.id)) e,
    ];
    final listed = {for (final e in images) e.id};
    final pending = {
      for (final e in gone)
        if (!listed.contains(e.id)) e.id,
    };
    return (
      images: images,
      removed: base.removed.union(pending).difference(listed),
      pending: pending,
    );
  }

  /// The images of a cloud file this device does not have and should.
  static List<GalleryEntry> wanted(
    Map<String, dynamic> cloud,
    GalleryBase? base,
    GalleryView view,
  ) {
    final missing = base?.missing ?? const {};
    final here = {
      for (final e in view.images)
        if (!missing.containsKey(e.id)) e.id,
    };
    final marked = cloud[galleryRemovedKey] is List;
    return [
      for (final e in parse(cloud['gallery']))
        if (!here.contains(e.id) &&
            !view.pending.contains(e.id) &&
            // Listed again by a device that knows about removals: it was
            // brought back there. An older version just never let go of it.
            (marked || base == null || !base.removed.contains(e.id)))
          e,
    ];
  }

  /// Folds a cloud file into the gallery stored here.
  ///
  /// [arrived] holds the [wanted] images that were saved here, with their
  /// local paths; the wanted ones not in it have no file in the cloud.
  /// `dropped` are the images another device removed.
  static ({
    List<GalleryEntry> gallery,
    List<GalleryEntry> dropped,
    GalleryBase base,
  })
  fold({
    required Map<String, dynamic> cloud,
    required String fileHash,
    required String? merged,
    required List<GalleryEntry> local,
    required GalleryBase? base,
    required GalleryView view,
    required Map<String, GalleryEntry> arrived,
  }) {
    final there = byId(parse(cloud['gallery']));
    final removedThere = parseIds(
      cloud[galleryRemovedKey],
    ).difference(there.keys.toSet());
    // Only an image both sides had can have been removed there. One that was
    // never synced from here (a restored library) stays, and goes up again.
    bool droppedThere(GalleryEntry e) =>
        removedThere.contains(e.id) &&
        base != null &&
        base.known.containsKey(e.id);

    final localIds = {for (final e in local) e.id};
    final kept = [
      for (final e in view.images)
        if (!droppedThere(e) &&
            (localIds.contains(e.id) ||
                !(base?.missing.containsKey(e.id) ?? false)))
          e,
    ];
    final here = byId([...kept, ...arrived.values, ...kept]);
    final missing = byId([
      for (final e in [...?base?.missing.values, ...wanted(cloud, base, view)])
        if (!here.containsKey(e.id) && !removedThere.contains(e.id)) e,
    ]);
    return (
      gallery: [
        ...kept,
        for (final e in arrived.values)
          if (!kept.any((k) => k.id == e.id)) e,
      ],
      dropped: local.where(droppedThere).toList(),
      base: GalleryBase(
        fileHash: fileHash,
        merged: merged ?? hashOf(there.keys),
        known: {
          for (final id in there.keys)
            id:
                ?here[id] ??
                (view.pending.contains(id) ? base?.known[id] : null),
        },
        removed: view.removed
            .union(removedThere)
            .difference(here.keys.toSet())
            .difference(missing.keys.toSet()),
        missing: missing,
      ),
    );
  }
}
