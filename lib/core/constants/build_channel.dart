/// Release channel this build was produced for.
///
/// Injected by the CI workflow (`--dart-define=BUILD_CHANNEL=<name>`), which
/// derives it from the branch being built:
///
/// | branch        | channel   |
/// |---------------|-----------|
/// | `main`        | `stable`  |
/// | `nightly`     | `nightly` |
/// | anything else | `nightly` |
///
/// Defaults to `nightly` so that local developer builds — which never pass the
/// define — behave like an internal build. Users see that channel as
/// "Gokko Dev"; the id stays `nightly` because cloud-sync folders and the
/// update check are keyed on it.
///
/// The channel no longer decides whether developer mode is on — that is off by
/// default everywhere and is unlocked through the version-badge easter egg in
/// About. What is left is packaging (data folder, cloud root, update source)
/// and the build-watermark default.
const buildChannel = String.fromEnvironment(
  'BUILD_CHANNEL',
  defaultValue: 'nightly',
);

/// Whether this is a production (`stable`) build.
const isStableChannel = buildChannel == 'stable';

/// Whether there is anything to look for updates in. Only stable builds are
/// published: `build-branch.yml`, which made the dev builds the update check
/// reads for other channels, is switched off. Turn this on for the dev channel
/// again together with that workflow.
const hasUpdateFeed = isStableChannel;

/// Name of the Glaze data folder on desktop (`%APPDATA%\<name>` on Windows,
/// `~/.local/share/<name>` on Linux, `~/Library/Application Support/<name>` on
/// macOS).
///
/// Android and iOS get their separation from the per-channel applicationId /
/// bundle identifier — each package already owns its own sandbox, so the folder
/// inside it stays plain `Glaze-R`. Desktop builds have no such packaging, so
/// the channel has to be part of the path or two installs would share one
/// database.
///
/// `stable` uses `Gokko` and the dev build (`nightly`) uses `Gokko-dev`.
const glazeDataFolderName = isStableChannel
    ? 'Gokko'
    : buildChannel == 'nightly'
    ? 'Gokko-dev'
    : 'Gokko-$buildChannel';

/// The desktop data folder before the Gokko rename. Moved to
/// [glazeDataFolderName] once at startup (`migrateLegacyDataFolders`).
///
/// It still names the cloud-sync root and the sync-history owner: both are
/// recorded outside this machine's data folder (in the cloud account and the
/// shared preferences), so renaming them would orphan what is already synced.
const legacyDataFolderName = isStableChannel
    ? 'Glaze-R'
    : 'Glaze-R-$buildChannel';

/// The address a phone's browser returns to after a cloud sign-in
/// (`<scheme>://oauth/dropbox`): the app's own id, so neither another channel
/// nor Glaze can answer for it.
///
/// Android and iOS register theirs from the application id and the bundle
/// identifier, which end in `.dev` for every channel but stable.
const signInScheme = isStableChannel ? 'app.gokko' : 'app.gokko.dev';
