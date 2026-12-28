# Windows setup and in-app updates

The Windows build ships two ways: the portable zip it always had, and one
`GokkoSetup.exe` that installs it. The setup is what lets Gokko update itself.

## How the file is made

`GokkoSetup.exe` is three things in one file:

```
[launcher] [setup window, packed] [Gokko build, zip] [64-byte footer]
```

- **Launcher** (`windows/installer/launcher/launcher.cpp`) — a small C++
  program with no UI of its own. It unpacks the setup window into a folder
  under `%TEMP%`, copies the Gokko zip next to it, runs the window with its own
  arguments plus `--package <itself>` and `--payload <zip>`, waits, and deletes
  the folder. The window's files are compressed with the Windows Compression
  API (LZMS), so neither side needs a library. A manifest keeps Windows from
  asking for administrator rights because of the word "Setup" in the name.
- **Setup window** (`windows/installer/app`) — a Flutter app with the app's
  colours, font, spinner and buttons. It does the install, update and
  uninstall itself (`lib/src/engine.dart`) and talks to Windows through
  `reg.exe`, PowerShell and `cmd.exe` (`lib/src/system.dart`), which every
  Windows 10 and 11 has.
- **Gokko build** — the `Release` folder of `flutter build windows`, zipped,
  without any `Gokko.exe.WebView2` profile a local run left in it.

The footer layout is shared by `launcher.cpp` (`Footer`) and
`lib/src/package.dart` (`PackageFooter`); change both together.

## Building it

After `flutter build windows --release`:

```powershell
./windows/installer/build_setup.ps1 -Channel nightly
```

It needs what the Gokko build already needs (Flutter, CMake, Visual Studio C++
tools). `-Channel` must match the `BUILD_CHANNEL` Gokko was built with; the
version comes from `pubspec.yaml`. Output goes to `build/windows/setup/`: the
setup and a `.sha256` next to it. The script checks the result unpacks
(`GokkoSetup.exe --selftest <dir>`) before it is done.

To look at the window without installing anything, run the setup window with
`--demo` (add `--demo-previous 0.9.0`, `--demo-app-open` or `--demo-fail` for
the other pages). It runs on Linux too, for previews: `flutter create
--platforms linux .` in `windows/installer/app` (the folder is gitignored),
copy `assets/fonts/InterVariable.ttf` from the app into its `assets/fonts/`,
then `flutter run -d linux -a --demo`.

In CI:

- `build-release.yml` builds it when **Windows installer** is ticked (on by
  default) and attaches `<tag>-windows-setup.exe` and its `.sha256` to the
  release.
- `build-branch.yml` (dev builds of any branch) is switched off in this
  repository (`*.yml.disabled`), so no dev setup is published.
- `ci.yml` analyzes and tests the setup window and compiles the launcher with
  MinGW on every PR.

## What it does

- Installs per user, no administrator rights, into
  `%LOCALAPPDATA%\Programs\<name>` (`Gokko`, `Gokko Dev`) by default. An
  install from before the rename keeps the folder it has under
  `Programs\com.glazer`. A folder holding the legacy Electron app's
  `Glaze.exe` is always refused: that app's uninstaller deletes its folder.
- A fresh install may go elsewhere (**Change…** on the first page). Gokko gets
  a folder of its own inside the one picked (`D:\Apps` → `D:\Apps\Gokko
  Dev`), because uninstall empties the install folder. A folder holding
  other files, or one the setup cannot write to without administrator rights
  (Program Files), is refused with a reason. An update or reinstall always
  goes to the folder the Apps entry records (`InstallLocation`); to move it,
  uninstall first. Uninstall removes the empty `com.glazer` folder above an
  old default install, but never the folder around one the reader picked.
- Gokko and the setup window both carry the Visual C++ runtime next to their
  executables (see [`BUILD_NOTES.md`](./BUILD_NOTES.md)), so neither depends on
  the one in System32.
- Each channel is a separate app — own entry in Settings → Apps, own shortcut,
  own folder — matching the per-channel data folders in
  [`RELEASE_CHANNELS.md`](./RELEASE_CHANNELS.md).
- Start menu shortcut always, desktop shortcut as an option (remembered).
- An update installs into the folder the earlier install has, clears `data\`
  (pure build output) first so removed assets do not linger, and waits for a
  running Gokko to close — offering to close it.
- The uninstaller is a copy of the setup without the Gokko build, in
  `uninstall\GokkoSetup.exe`; the Apps entry runs it with `--uninstall`.

Arguments (`lib/src/args.dart`): none for the wizard; `--update` from the
in-app updater (no questions, closes Gokko after 20 s if it has not quit,
starts it again); `--uninstall`, with `--silent` for no window at all (the
data is kept).

## User data

Nothing the user owns is in the files the setup manages:

| What | Where |
|------|-------|
| Database, images, logs | `%APPDATA%\Gokko` or `%APPDATA%\Gokko-dev` (`Glaze-R` / `Glaze-R-nightly` before the Gokko rename) |
| Preferences | `%APPDATA%\Gokko\shared_preferences.json` (shared by all channels; `%APPDATA%\com.glazer\Gokko` or `…\Glaze-R` in builds from before 20 December 2026, not copied over) |
| WebView2 profile (catalog logins, cookies) | `<install folder>\Gokko.exe.WebView2` |

An update over an install from before the Gokko rename is described in
`windows/installer/README.md` § The Gokko rename.

Install and update never touch them. Uninstall deletes the channel's data
folder and WebView2 profile only when "Also delete my data" is ticked (off by
default; a silent uninstall never deletes). The preferences are always kept,
because every channel and portable copy shares them. They sit in the stable data
folder, so deleting stable's data empties that folder around them
(`SetupEngine._deleteChannelData`) instead of removing it. They include the
cloud sign-in, and the setup window says so; after the last copy is removed, the
file is the user's to delete.

## In-app updates

The update sheet on Windows offers **Install** when the update carries a setup:

- `stable` checks `/releases/latest` and compares versions. The release's
  `<tag>-windows-setup.exe` is what **Install** downloads.
- Dev builds have no updates to look for while `build-branch.yml` is switched
  off, so they make no check and About shows no update section
  (`hasUpdateFeed` in `lib/core/constants/build_channel.dart`). The code that
  reads the `nightly-build` pre-release is kept for when it is switched on.

Then:

1. The setup is downloaded only from
   `https://github.com/RafiHDW/Gokko/releases/download/…` (GitHub then
   redirects to its asset CDN).
2. It must match the size and SHA-256 the GitHub API reports for the asset
   (`digest`), or, when there is none, the `.sha256` sidecar. A mismatch
   deletes the file; nothing unchecked is ever run.
3. A copy installed by the setup (`uninstall\GokkoSetup.exe` next to the exe)
   runs it with `--update` and closes; the setup starts Gokko again when it is
   done. A zip copy opens the setup on its first page instead, since an update
   would go to the setup's folder and leave the zip copy as it was.

When a download or the start of the setup fails, the partial file is deleted
and a message says so, with its own text for a full or unwritable disk
(`InstallerUpdateError.storage`).

The first release needs one try by hand: install it, then update from it to
the next. Nothing in CI runs a real install.

## In-app updates on Android

The same sheet offers **Install** on Android when the release carries APKs
(a stable release does):

1. The phone picks the split for its most preferred ABI
   (`Build.SUPPORTED_ABIS`), else the universal APK
   (`AndroidApkInstaller.pickApk`).
2. It is downloaded and checked exactly like the Windows setup (same host
   rule, size and SHA-256 from the API), into `cache/updates`.
3. `ApkInstaller.kt` hands it to the system installer through
   `UpdateFileProvider` (authority `<applicationId>.updates`), which shares
   only that folder. Android asks once to allow installs from Gokko
   (`REQUEST_INSTALL_PACKAGES`), then to confirm, and refuses an APK signed
   with another key. The folder is emptied on every app start.

iOS cannot install an app from inside another one, so the sheet there keeps
opening the release page.

## Signing

The setup is not code-signed, so a browser download shows a SmartScreen
warning on first install. In-app updates are not affected (the file the app
downloads carries no mark-of-the-web).
