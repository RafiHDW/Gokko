import 'package:flutter/foundation.dart';

import 'sync_serialization.dart';

/// What happens to one item of a collection that changed on both sides.
enum ItemOutcome {
  /// Both sides hold the same.
  same,

  /// Only this device changed, added or deleted it: the next push sends that.
  keepLocal,

  /// Only the cloud changed or added it.
  takeCloud,

  /// Deleted in the cloud and untouched here.
  delete,

  /// Changed on both sides in different ways, or changed on one and deleted
  /// on the other.
  conflict,
}

/// One item as one side holds it.
@immutable
class SyncItem {
  final Map<String, dynamic> json;

  /// Hash of the item as that side stores it.
  final String raw;

  /// Hash of the item as this device would write it. An item another version
  /// wrote can lack a field this one adds, and is still the same item.
  final String full;

  /// [full] without credentials, or of a folder without its position.
  final String bare;

  final bool holdsKeys;

  const SyncItem({
    required this.json,
    required this.raw,
    required this.full,
    required this.bare,
    this.holdsKeys = false,
  });

  static String hashOf(Object? json) =>
      SyncSerialization.computeSyncHash(json).substring(0, 24);
}

/// The version of an item both sides last held. There is one only for items
/// that were on both sides.
@immutable
class SyncItemBase {
  /// [SyncItem.raw] and [SyncItem.bare] of the cloud's copy.
  final String cloud;
  final String cloudBare;

  /// [SyncItem.full] and [SyncItem.bare] of this device's copy.
  final String local;
  final String localBare;

  /// Whether the full copies are the ones to compare with, see
  /// [SyncItemMerge.decide].
  final bool keyed;

  const SyncItemBase({
    required this.cloud,
    required this.cloudBare,
    required this.local,
    required this.localBare,
    required this.keyed,
  });

  /// [local] is null when this device's copy differs from [cloud]'s.
  SyncItemBase.of(SyncItem cloud, SyncItem? local, {required this.keyed})
    : cloud = cloud.raw,
      cloudBare = cloud.bare,
      local = local?.full ?? '',
      localBare = local?.bare ?? '';

  List<Object> toJson() => [
    cloud,
    if (cloudBare == cloud) '' else cloudBare,
    local,
    if (localBare == local) '' else localBare,
    if (keyed) 1,
  ];

  static SyncItemBase? fromJson(Object? json) => switch (json) {
    [
      final String cloud,
      final String cloudBare,
      final String local,
      final String localBare,
      ...final rest,
    ] =>
      SyncItemBase(
        cloud: cloud,
        cloudBare: cloudBare.isEmpty ? cloud : cloudBare,
        local: local,
        localBare: localBare.isEmpty ? local : localBare,
        keyed: rest.isNotEmpty,
      ),
    _ => null,
  };
}

/// Three-way merge of one item.
///
/// An item missing on one side was deleted there only when a base says both
/// sides had it. Without one it was added on the other side, so it stays.
abstract final class SyncItemMerge {
  /// [keyed] says that both sides sync their keys. If not, keys are left out
  /// of the comparison: this device keeps the ones it has either way.
  ///
  /// [newer] settles a difference nobody needs to be asked about, such as the
  /// position of a folder. It returns null when the user must choose. With
  /// [loose] such a difference does not stand against a deletion either.
  static ItemOutcome decide({
    required SyncItem? local,
    required SyncItem? cloud,
    required SyncItemBase? base,
    required bool keyed,
    bool loose = false,
    ItemOutcome? Function(SyncItem local, SyncItem cloud)? newer,
  }) {
    final withKeys = keyed && (base == null || base.keyed);
    bool changedHere(SyncItem item) =>
        withKeys ? item.full != base!.local : item.bare != base!.localBare;
    bool changedThere(SyncItem item) =>
        withKeys ? item.raw != base!.cloud : item.bare != base!.cloudBare;

    if (local == null && cloud == null) return ItemOutcome.same;
    if (local == null) {
      if (base == null) return ItemOutcome.takeCloud;
      final edited = loose
          ? cloud!.bare != base.cloudBare
          : changedThere(cloud!);
      return edited ? ItemOutcome.conflict : ItemOutcome.keepLocal;
    }
    if (cloud == null) {
      if (base == null) return ItemOutcome.keepLocal;
      final edited = loose ? local.bare != base.localBare : changedHere(local);
      return edited ? ItemOutcome.conflict : ItemOutcome.delete;
    }

    if (local.full == cloud.full) return ItemOutcome.same;
    if (!keyed && local.bare == cloud.bare) return ItemOutcome.same;
    if (keyed &&
        (base == null || !base.keyed) &&
        (local.holdsKeys || cloud.holdsKeys)) {
      // Keys were not compared before, so nothing says which one is newer.
      if (local.holdsKeys && cloud.holdsKeys) return ItemOutcome.conflict;
      if (local.bare == cloud.bare) {
        return cloud.holdsKeys ? ItemOutcome.takeCloud : ItemOutcome.keepLocal;
      }
    }
    if (base != null) {
      final here = changedHere(local);
      final there = changedThere(cloud);
      if (here && !there) return ItemOutcome.keepLocal;
      if (there && !here) return ItemOutcome.takeCloud;
    }
    return newer?.call(local, cloud) ?? ItemOutcome.conflict;
  }
}
