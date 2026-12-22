import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
// Pinned via dependency_overrides to keep Windows builds green; see docs/BUILD_NOTES.md.
// ignore: depend_on_referenced_packages
import 'package:path_provider/path_provider.dart';

import '../constants/build_channel.dart';

/// Cached Glaze data root, populated on the first [getAppDataDir] call (which
/// happens at startup via ImageStorageService.create / AppDatabase open).
/// Used by [resolveGlazeFilePath] so widgets can rebase stale absolute paths
/// without an async lookup.
String? _cachedAppDataDir;

String? get cachedAppDataDir => _cachedAppDataDir;

Future<String> getAppDataDir() async {
  if (Platform.isAndroid || Platform.isIOS) {
    final dir = await getApplicationDocumentsDirectory();
    final base = p.join(dir.path, 'Glaze-R');
    _cachedAppDataDir = base;
    return base;
  }
  final base = _desktopDataDir();
  _cachedAppDataDir = base;
  return base;
}

/// Resolves a stored avatar/gallery/etc. path for display.
///
/// iOS changes the app sandbox container UUID on every reinstall/OS update, so
/// absolute paths persisted by an older build (e.g.
/// `.../Application/<OLD_UUID>/Documents/Glaze/avatars/x.png`) stop existing
/// even though the files survive under the *new* container. This rebases any
/// absolute path that lives under a `Glaze` data root onto the current
/// [cachedAppDataDir]. Relative paths are joined onto the current base. When no
/// base is cached yet (very early startup) the input is returned unchanged.
String? resolveGlazeFilePath(String? path) {
  if (path == null || path.isEmpty) return path;
  // A stored path can also be a URL (`data:`, `https:`) — a catalog card whose
  // picture was never downloaded. It is not absolute, so without this it would
  // be joined onto the data root and come back as a path no file lives at.
  // [relativeGlazeFilePath], this function's inverse, has always left URLs
  // alone; this is the other half of that symmetry.
  if (_urlSchemeRegex.hasMatch(path)) return path;
  final base = _cachedAppDataDir;
  if (base == null) return path;

  // Absolute: first prefer the matching file in this build channel's data
  // root. A copied/imported database can still contain paths from another
  // installed channel, whose source files may also continue to exist.
  final rebased = rebaseGlazePath(path, base);
  if (rebased != null) return rebased;
  if (!p.isAbsolute(path)) {
    return p.joinAll([base, ...path.split(RegExp(r'[/\\]'))]);
  }
  return path;
}

/// The file under the data root [base] that the absolute [path] names, when
/// [path] lies in a Gokko or Glaze data folder and the file exists here.
///
/// [path] may be spelled for another platform: a backup made on Windows can be
/// restored on a phone, where `C:\…` does not count as absolute.
String? rebaseGlazePath(String path, String base) {
  if (!p.isAbsolute(path) && !_foreignAbsoluteRegex.hasMatch(path)) return null;
  final normalized = path.replaceAll('\\', '/');
  // Desktop channels use sibling roots, and the pre-Gokko names. Match all of
  // them so a copied DB can move in either direction: stable <-> dev.
  final match = RegExp(
    r'/(?:Gokko|Gokko-dev|Glaze-R|Glaze-R-nightly|Glaze|Glaze-nightly)/',
    caseSensitive: false,
  ).allMatches(normalized).lastOrNull;
  if (match != null) {
    final suffix = normalized.substring(match.end);
    if (suffix.isNotEmpty) {
      final rebased = p.join(base, suffix);
      if (File(rebased).existsSync()) return rebased;
    }
  }
  return null;
}

/// An absolute path as Windows, or as any other platform, spells it.
final RegExp _foreignAbsoluteRegex = RegExp(r'^(?:[a-zA-Z]:[/\\]|/)');

/// [path] spelled relative to the Glaze data root when it lives inside it.
///
/// The inverse of [resolveGlazeFilePath], and the spelling every image path is
/// stored in: a relative path survives the data root moving under it — a new
/// iOS container UUID, a database copied between the desktop build channels —
/// where an absolute one silently stops pointing at a file. Paths outside the
/// data root (and anything that is already relative, or a URL) come back
/// unchanged.
String relativeGlazeFilePath(String path) {
  if (path.isEmpty) return path;
  if (_urlSchemeRegex.hasMatch(path)) return path;
  final normalized = path.replaceAll('\\', '/');
  if (!p.isAbsolute(path)) return normalized;

  final base = _cachedAppDataDir;
  if (base != null) {
    final relative = p.relative(path, from: base);
    if (!p.isAbsolute(relative) && !relative.startsWith('..')) {
      return relative.replaceAll('\\', '/');
    }
  }
  // No base cached yet (very early startup), or the file belongs to another
  // installed build channel: the data-root name still tells us where it sat,
  // and [resolveGlazeFilePath] rebases that suffix onto the current root.
  final match = RegExp(
    r'/(?:Gokko|Gokko-dev|Glaze-R|Glaze-R-nightly|Glaze|Glaze-nightly)/',
    caseSensitive: false,
  ).allMatches(normalized).lastOrNull;
  if (match != null) {
    final suffix = normalized.substring(match.end);
    if (suffix.isNotEmpty) return suffix;
  }
  return path;
}

/// A URL scheme, which a stored image path can also be (`data:`, `https:`).
/// Two characters minimum, so a Windows drive letter is not read as one.
final RegExp _urlSchemeRegex = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]+:');

/// Extensions a generated list/card thumbnail can carry, most-preferred first.
///
/// Transparent portraits are stored as PNG so their cut-out survives; opaque
/// art stays a smaller JPEG. Both are valid on disk, so path resolution checks
/// them in this order.
const List<String> kThumbnailExtensions = ['png', 'jpg'];

/// Returns the on-disk path to the generated list/card thumbnail for a stored
/// avatar path when one exists, otherwise the resolved full-resolution avatar
/// path (or `null` when there is no avatar).
///
/// Lists (character grid, folder cards, chat history) should prefer this over
/// [resolveGlazeFilePath] so that scrolling decodes small JPG/PNG thumbnails
/// instead of the multi-megabyte source PNGs — the latter causes visible jank
/// and delayed "pop-in" the first time each card scrolls into view.
String? resolveGlazeThumbnailPath(String? avatarPath) {
  final resolved = resolveGlazeFilePath(avatarPath);
  if (resolved == null || resolved.isEmpty) return resolved;
  final name = p.basenameWithoutExtension(resolved);
  // avatars/<id>.png -> <base>/thumbnails/<id>.png (transparent) or .jpg
  final base = p.dirname(p.dirname(resolved));
  for (final ext in kThumbnailExtensions) {
    final thumb = p.join(base, 'thumbnails', '$name.$ext');
    if (File(thumb).existsSync()) return thumb;
  }
  return resolved;
}

String _desktopDataDir() {
  final root = desktopDataRoot();
  final current = p.join(root, glazeDataFolderName);
  // The one-time move from the pre-Gokko folder (migrateLegacyDataFolders)
  // can fail, e.g. on a locked file. Then the data stays where it was and is
  // used from there, rather than starting over in an empty folder.
  final legacy = p.join(root, legacyDataFolderName);
  if (!Directory(current).existsSync() && Directory(legacy).existsSync()) {
    return legacy;
  }
  return current;
}

/// Set for every test by `test/flutter_test_config.dart`, so that none reaches
/// the data folder of an installed app.
@visibleForTesting
String? debugDesktopDataRoot;

/// The folder desktop data folders sit in: `%APPDATA%` on Windows,
/// `$XDG_DATA_HOME` (or `~/.local/share`) on Linux, `~/Library/Application
/// Support` on macOS.
String desktopDataRoot() {
  if (debugDesktopDataRoot case final root?) return root;
  if (Platform.isWindows) {
    return Platform.environment['APPDATA']!;
  } else if (Platform.isLinux) {
    return Platform.environment['XDG_DATA_HOME'] ??
        p.join(Platform.environment['HOME']!, '.local', 'share');
  } else if (Platform.isMacOS) {
    return p.join(
      Platform.environment['HOME']!,
      'Library',
      'Application Support',
    );
  }
  throw UnsupportedError('Platform not supported yet');
}
