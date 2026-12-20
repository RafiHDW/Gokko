/// What this setup carries, stamped in by build_setup.ps1 with the same
/// `--dart-define`s the Gokko build it packs was made with.
library;

const setupChannel = String.fromEnvironment(
  'BUILD_CHANNEL',
  defaultValue: 'nightly',
);
const setupVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '0.0.0',
);
const setupCommit = String.fromEnvironment('BUILD_COMMIT');

/// One channel of Gokko as Windows sees it: its own folder, Apps entry,
/// shortcut and data — so stable and the dev build (channel id `nightly`)
/// install side by side, the way they already keep separate data folders.
class Channel {
  final String id;

  const Channel(this.id);

  static const current = Channel(setupChannel);

  bool get isStable => id == 'stable';

  /// Name in Apps, on the shortcut and of the install folder.
  String get appName => switch (id) {
    'stable' => 'Gokko',
    'nightly' => 'Gokko Dev',
    _ => 'Gokko ($id)',
  };

  /// `%APPDATA%\<this>`: the database, images and logs. The same rule as
  /// `glazeDataFolderName` in the app (lib/core/constants/build_channel.dart).
  String get dataFolder => switch (id) {
    'stable' => 'Gokko',
    'nightly' => 'Gokko-dev',
    _ => 'Gokko-$id',
  };

  /// The data folder before the Gokko rename. The app moves it to
  /// [dataFolder] on its first start; uninstall removes whichever is there.
  String get legacyDataFolder => isStable ? 'Glaze-R' : 'Glaze-R-$id';

  /// Key under `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall`.
  /// Matches the Android/iOS app IDs (`app.gokko`, `app.gokko.dev`).
  String get uninstallKey => switch (id) {
    'stable' => 'app.gokko',
    'nightly' => 'app.gokko.dev',
    _ => 'app.gokko.$id',
  };

  /// "0.9.1", or "0.9.1 · a1b2c3d" for a build that is not a release.
  String get versionLabel {
    final short = setupCommit.length >= 7 ? setupCommit.substring(0, 7) : '';
    return isStable || short.isEmpty ? setupVersion : '$setupVersion · $short';
  }
}
