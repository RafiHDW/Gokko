import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../sync_repo_interfaces.dart';
import 'sync_serialization.dart';

/// The part of the generic `folders` payload that the generic apply writes.
///
/// That payload also mirrors theme rows for builds without the merge-only
/// `theme_folders` singleton. Theme folder sync owns those rows and merges
/// them item by item, and applying the generic payload never touches them
/// (`FolderSyncStore.applyAll`). So a theme folder change on any device
/// changes the payload hash without changing anything the generic apply
/// would write. Three-way decisions on the whole hash would read that as an
/// edit on both sides and raise a conflict; decisions on this scope do not.
///
/// The scope hash of a synced version is remembered by its full payload hash
/// ([remember], [recall]), because the manifest keeps full hashes only. Local
/// state only: nothing here is uploaded.
abstract final class FolderSyncScope {
  static const prefsKey = 'gz_sync_folder_scopes_v1';

  /// Enough for the base, the local copy and a few cloud versions.
  static const _memoLimit = 16;

  /// Hash of the rows [ownership] leaves to the generic apply, with the same
  /// membership rule as `FolderSyncStore.applyAll`, plus preset folders.
  static String hash(
    Map<String, dynamic> payload,
    ThemeFolderOwnership ownership,
  ) {
    final (folders: kept, members: keptMembers) = rows(payload, ownership);
    int byKey(Map<String, dynamic> a, Map<String, dynamic> b, String k) =>
        '${a[k]}'.compareTo('${b[k]}');
    kept.sort((a, b) => byKey(a, b, 'folderId'));
    keptMembers.sort((a, b) {
      final f = byKey(a, b, 'folderId');
      return f != 0 ? f : byKey(a, b, 'memberId');
    });
    return SyncSerialization.computeSyncHash({
      'genericFolders': kept,
      'genericMembers': keptMembers,
      'presetFolders': payload['presetFolders'] ?? const <Object>[],
      'presetMembers': payload['presetMembers'] ?? const <Object>[],
    });
  }

  /// The generic folder rows of [payload] that the generic apply writes.
  static ({
    List<Map<String, dynamic>> folders,
    List<Map<String, dynamic>> members,
  })
  rows(Map<String, dynamic> payload, ThemeFolderOwnership ownership) {
    final folders = _maps(payload['genericFolders']);
    final members = _maps(payload['genericMembers']);
    final memberIdsOf = <String, List<String>>{};
    for (final m in members) {
      final folderId = m['folderId'];
      final memberId = m['memberId'];
      if (folderId is String && memberId is String) {
        (memberIdsOf[folderId] ??= []).add(memberId);
      }
    }
    final kept = <Map<String, dynamic>>[];
    final themeIds = <String>{...ownership.themeFolderIds};
    for (final f in folders) {
      final id = f['folderId'] as String? ?? '';
      final domain = f['domain'] as String? ?? '';
      if (domain == ThemeFolderOwnership.themeDomain) themeIds.add(id);
      if (ownership.owns(id, domain, memberIdsOf[id] ?? const [])) continue;
      kept.add(f);
    }
    final keptIds = {for (final f in kept) f['folderId']};
    final keptMembers = [
      for (final m in members)
        if (!themeIds.contains(m['folderId']) ||
            keptIds.contains(m['folderId']))
          m,
    ];
    return (folders: kept, members: keptMembers);
  }

  /// Scope hash of a payload with no generic or preset folders.
  static final emptyHash = hash(
    const <String, dynamic>{},
    const ThemeFolderOwnership(<String>{}, null),
  );

  /// Records that the payload with [fullHash] has [scopeHash].
  static Future<void> remember(
    SharedPreferences prefs,
    String fullHash,
    String scopeHash,
  ) async {
    final memo = _read(prefs);
    if (memo[fullHash] == scopeHash) return;
    memo.remove(fullHash);
    memo[fullHash] = scopeHash;
    while (memo.length > _memoLimit) {
      memo.remove(memo.keys.first);
    }
    await prefs.setString(prefsKey, jsonEncode(memo));
  }

  /// The scope hash of the payload with [fullHash], if this device saw it.
  static String? recall(SharedPreferences prefs, String fullHash) =>
      _read(prefs)[fullHash];

  static Map<String, String> _read(SharedPreferences prefs) {
    final raw = prefs.getString(prefsKey);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
    } on FormatException {
      return {};
    }
  }

  static List<Map<String, dynamic>> _maps(Object? raw) =>
      (raw as List?)
          ?.whereType<Map<dynamic, dynamic>>()
          .map((m) => m.cast<String, dynamic>())
          .toList() ??
      const [];
}
