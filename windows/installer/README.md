# Windows setup compatibility

Gokko installs under `%LOCALAPPDATA%\Programs\Gokko` (or `Gokko Dev`) by default;
earlier installs under `Programs\com.glazer` keep their folder on update and
still have an empty `com.glazer` parent cleaned up on uninstall.
Stable and dev (channel id `nightly`) have separate program folders, uninstall
entries, WebView2 profiles and roaming data folders (Gokko and Gokko-dev).
Setup refuses a folder containing Glaze.exe, even alongside Gokko.exe.

## The Gokko rename

The uninstall key is `app.gokko` / `app.gokko.dev`, matching the Android and
iOS app IDs. If an install uses the earlier folder layout, an update removes
Glaze-R.exe, moves `Glaze-R.exe.WebView2` to `Gokko.exe.WebView2`, replaces the
Glaze-R shortcuts with Gokko ones and renames the Apps entry. The internal
uninstaller filename is `uninstall\GokkoSetup.exe`.

## Preferences

Both channels use the Windows roaming known folder followed by
`Gokko\shared_preferences.json` (with `CompanyName` cleared in
`windows/runner/Runner.rc`). Portable builds also use this location. It is
inside stable's data folder, so uninstall never deletes that folder whole. With
"Also delete my data" it removes everything in it except
`shared_preferences.json` and the marker `.glaze-r-preferences-copied`, and does
the same in the older `Glaze-R` folder. This holds even when no other copy is
left: do not assume an absent database means no other installation needs the
preferences. The file includes the cloud sign-in and catalog logins, sealed for
the Windows account; the setup window says that they stay.

Use separate Windows users to isolate channels today. Redirecting APPDATA alone
does not change the known folder. Before separating preferences in a future
release, classify device-wide and channel-specific keys, retain the stable path,
and migrate only reviewed settings once into an empty nightly store. Do not
copy credentials or sync state or delete the shared source.

## Verification

From windows/installer/app, copy assets/fonts/InterVariable.ttf from the
repository into the same relative path under the setup app. Run flutter pub get,
flutter analyze and flutter test test/setup_test.dart. These tests use temporary
directories and a fake Windows system. Test actual installation, update and
removal only inside a disposable Windows environment.
