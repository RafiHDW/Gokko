# Gokko

Gokko (formerly Glaze-R) is a standalone public fork of [`hydall/Glaze`](https://github.com/hydall/Glaze) (`origin`: `RafiHDW/Gokko`, `upstream`: `hydall/Glaze`).
Native LLM frontend for AI roleplay, built with Flutter.
**Stack:** Flutter 3.44 + Riverpod 3 + Drift (SQLite) + GoRouter. **Language:** Dart only. **License:** AGPL-3.0.

Architecture: `docs/ARCHITECTURE.md`. Workflow (git, PRs): `docs/WORKFLOW.md`.

## Answering

- Write plainly and concisely. Plain language, no buzzwords, no jargon padding.
- Do not quote code or cite `file:line` references in answers unless the user
  asks for them. Describe what the code does in words instead.
- These rules apply to chat replies only, not to commit messages, PR bodies, or
  code comments.

## Commands

Flutter and Dart must be available on `PATH`. Alternatively, set
`FLUTTER_ROOT` to the local Flutter SDK directory.

```powershell
# Preferred — try PATH first:
flutter analyze

# Optional PowerShell fallback when FLUTTER_ROOT is set:
& "$env:FLUTTER_ROOT\bin\flutter.bat" <subcommand>
```

Full examples:

```powershell
flutter analyze                          # Lint + typecheck
flutter analyze lib/foo.dart             # Analyze single file
flutter test                             # Run all tests
flutter test test/bar_test.dart          # Run single test file
flutter build windows                    # Production build
dart run build_runner build              # Regenerate after editing freezed/drift models

# Same commands via FLUTTER_ROOT (fallback if Flutter is not on PATH):
& "$env:FLUTTER_ROOT\bin\flutter.bat" analyze
& "$env:FLUTTER_ROOT\bin\flutter.bat" test
& "$env:FLUTTER_ROOT\bin\flutter.bat" test test/bar_test.dart
& "$env:FLUTTER_ROOT\bin\flutter.bat" build windows
& "$env:FLUTTER_ROOT\bin\dart.bat" run build_runner build
```

For `flutter run` (dev server), see below — the agent cannot run it.

**`flutter run` is unavailable to the agent because it is long-running and
interactive.** Use only one-shot commands such as:

- `flutter analyze`
- `flutter test`
- `dart run build_runner build --delete-conflicting-outputs`
- `dart run easy_localization:generate -S assets/translations -s en.json -f keys -o locale_keys.g.dart`

Fall back to `& "$env:FLUTTER_ROOT\bin\flutter.bat"` if `flutter` is not on
`PATH`. If runtime or hot-reload verification is required, ask the user to run
`flutter run -d <platform>` in a separate terminal and report the result.

Web is **not** a target platform — `lib/` imports `dart:io` without conditional stubs, and Drift/`sqlite3_flutter_libs`, `photo_manager` and the WebView bridge have no web support. Target Windows, Android, iOS, macOS or Linux.

**Hot restart after JS asset changes:**
When files in `assets/chat_webview/` are modified, the user must **hot restart** (press `R`). Hot reload (`r`) doesn't rebuild the asset bundle.

## Diagnostic error capture commands (PowerShell — user terminal)

Run these from the project root in **your PowerShell terminal**. These are for the user's convenience; the agent runs `flutter analyze`/`flutter test` directly via the bat file.

These commands:
- Run `flutter analyze` / `flutter test`
- Keep **only build-crashing errors** (or test failures) — warnings/hints are filtered out
- Overwrite `analyze_errors.txt` / `test_failures.txt` on every run (the files are gitignored, see `.gitignore`)
- Print the result in the terminal so you can easily select & copy

**Analyze — only errors that would crash a build + final count:**

```powershell
flutter analyze 2>&1 | Select-String -Pattern '^(error|• error|\d+ errors)' | Set-Content -Path analyze_errors.txt -Encoding UTF8; Get-Content analyze_errors.txt
```

**Tests — failures + summary:**

```powershell
flutter test 2>&1 | Select-String -Pattern '(FAIL|error|failed|^\d+ tests? failed|^\d+ passing)' | Set-Content -Path test_failures.txt -Encoding UTF8; Get-Content test_failures.txt
```

After running the command, just tell the agent:
- "Прочитай analyze_errors.txt"
- "Прочитай test_failures.txt"

The agent will read the file from the workspace root using its tools and can then analyze/fix the issues.

If you ever want the **full** raw output (including warnings), use:

```powershell
flutter analyze 2>&1 | Tee-Object -FilePath analyze_full.txt -Encoding UTF8; Get-Content analyze_full.txt
```

(And the same pattern for `flutter test` → `test_full.txt`.)

## Code Conventions

### Flutter Widgets
- **Follow `DESIGN.md`** for how a Gokko screen looks and behaves, and the steps in § UI work below
- **Build on the Glaze UI kit** (`lib/shared/widgets/`) — `GlazeScaffold`, `SheetView` / `GlazeBottomSheet`, `GlazeTabBar`, `GlassSurface`, `MenuGroup`, `GlazeToast`… Reach for bare Material only when the kit has no equivalent. What-instead-of-what table: `docs/UI_KIT.md`
- **ConsumerWidget / ConsumerStatefulWidget** for anything that reads Riverpod
- **StatelessWidget / StatefulWidget** for pure UI with no state
- Keep widgets small — extract sub-widgets when > 200 lines
- Use `const` constructors everywhere possible

### State Management
- **Riverpod** only — no Provider, no BLoC, no GetX
- **AsyncNotifierProvider** for data from DB
- **StateProvider / NotifierProvider** for UI state
- **ref.watch** for rebuild, **ref.listen** for side effects, **ref.read** for callbacks
- Use `ref.watch(provider.select(...))` for granular rebuilds during streaming

### Navigation
- **GoRouter** for route definitions
- Named routes: `/`, `/chat/:charId`, `/setup?section=api`
- **Sub-screens need an explicit back button** — `leading: BackButton(onPressed: () => context.go('/parent'))` — GoRouter `go()` replaces the stack and won't add one automatically

### File Naming
| Type | Convention | Example |
|------|-----------|---------|
| Screens | snake_case + `_screen.dart` | `character_list_screen.dart` |
| Widgets | snake_case | `chat_bubble.dart` |
| Models | snake_case | `character.dart`, `chat_message.dart` |
| Providers | snake_case + `_provider.dart` | `character_provider.dart` |
| Repositories | snake_case + `_repo.dart` | `character_repo.dart` |
| Services | snake_case + `_service.dart` | `prompt_builder_service.dart` |

### Theme
- Material 3 with `colorSchemeSeed`
- Each theme preset has a manually set type (`themeMode`: dark / light / same as device) that sets its brightness
- "Follow device theme" (settings → Appearance) swaps between two user-picked presets as the device goes light or dark
- Colors in `lib/shared/theme/app_colors.dart`
- Theme in `lib/shared/theme/app_theme.dart`

## Storage

| Data | Backend | Pattern |
|------|---------|---------|
| Characters | Drift `Characters` table | Repository |
| Chat sessions | Drift `ChatSessions` table | Repository |
| Regular presets | Drift `presets` table | `PresetRepo` |
| Studio presets | Drift `studio_preset_rows` table | `StudioPresetRepo` |
| API config | Drift `ApiConfigs` table | Repository |
| Personas | Drift `Personas` table | Repository |
| Images | File system (`dart:io` Platform) | Image storage service |

### Runtime data location

- The SQLite database is `glaze.db` under the data root returned by
  `getAppDataDir()` in `lib/core/utils/platform_paths.dart`; do not assume it is
  inside the repository.
- On Windows, use these canonical environment-relative paths directly. Agents
  should not search the codebase merely to rediscover them:
  - local development and feature branches (the dev build): `%APPDATA%\Gokko-dev\glaze.db`
  - stable: `%APPDATA%\Gokko\glaze.db`
  - before the Gokko rename these were `Glaze-R-nightly` / `Glaze-R`; the first
    start moves them (`lib/core/services/data_folder_migration.dart`)
  In PowerShell, resolve `%APPDATA%` through `$env:APPDATA`; never hard-code a
  user's profile directory.
- Desktop data roots are build-channel-specific: stable uses `Gokko`, while
  the dev build uses `Gokko-dev`. Its channel id is still `nightly`
  (cloud-sync folders and the update check are keyed on it); users see it as
  "Gokko Dev". `buildChannel` defaults to `nightly` when no `BUILD_CHANNEL`
  dart define is supplied, so local development and feature-branch runs
  normally use the dev data root. The cloud-sync root keeps the old
  `Glaze-R` / `Glaze-R-nightly` names (`legacyDataFolderName`). See
  `lib/core/constants/build_channel.dart`.
- Android (`app.gokko`, dev `app.gokko.dev`) and iOS (`app.gokko`, dev
  `app.gokko.dev`) separate channels by application/bundle ID and keep the
  inner data folder named `Glaze-R`. macOS keeps `com.glazer.glazeFlutter`.
- The Windows executable is `Gokko.exe`. Preferences live in
  `%APPDATA%\Gokko\shared_preferences.json`, shared by all channels (from the
  exe's `ProductName`; its `CompanyName` is empty). Builds from before
  20 December 2026 used `com.glazer\Gokko` or `com.glazer\Glaze-R`; those are
  not copied over.

### Preset storage and code

Regular roleplay presets and Studio presets are separate domains even though
both are stored in the same `glaze.db` database. Their IDs may overlap; never
read or write one through the other domain's table or repository.

| Domain | Drift table | Repository | Main code directories |
|--------|-------------|------------|-----------------------|
| Regular presets | `presets` | `lib/core/db/repositories/preset_repo.dart` | `lib/features/presets/`, `lib/core/models/preset.dart` |
| Studio presets | `studio_preset_rows` | `lib/core/db/repositories/studio_preset_repo.dart` | `lib/features/studio/`, Studio-specific files under `lib/features/presets/`, and `lib/core/models/studio_*` |

The table declarations for both domains live in
`lib/core/db/tables/studio_and_presets.dart`. Studio seed data lives separately
in `lib/core/db/studio_preset_seed.dart`.

## Architecture Layers

```
UI (screens/widgets)
  → Riverpod providers (state + business logic)
    → Repositories (DB abstraction)
      → Drift / SQLite (persistence)
    → Services (LLM, prompt builder, macro engine)
      → Dio (HTTP/SSE)
```

## Context-Sensitive Rules

When editing files matching a pattern below, READ the corresponding rule file FIRST:

| When editing... | Read this |
|----------------|-----------|
| Generation, transport, streaming, abort | `docs/rules/generation.md` |
| Any async boundary, DB writes | `docs/rules/race-conditions.md` |
| Drift reads/writes, repositories | `docs/rules/database.md` |
| Architecture details, full flow | `docs/ARCHITECTURE.md` |
| Formal invariants with code references | `docs/INVARIANTS.md` |
| Message rendering — `assets/chat_webview/formatter/`, `renderer/`, `useVirtualScroll.js` | `docs/rules/message-rendering.md` + `docs/INVARIANTS.md` (INV-MR1–10) |
| A theme's own layout (templates for messages and chrome, theme CSS) | `docs/THEME_LAYOUTS.md` |
| Custom `==...==` markdown markers | `docs/markdown-markers.md` |
| Windows/build failures, dependency overrides | `docs/BUILD_NOTES.md` |
| Class/file organization, decomposition | `docs/CODE_STYLE.md` |
| Any screen, sheet, dialog or chat-page styling | `DESIGN.md` (the look) + `docs/UI_KIT.md` (which widget), then § UI work below |
| Plugins (`.glzp`, `plugin.json`), `glaze.*` bridge, consent, plugin frames and hooks, Tavo `.tpg` compatibility — `lib/features/plugins/`, `assets/chat_webview/plugins/` | `docs/ARCHITECTURE.md` § 9.1 + `docs/INVARIANTS.md` (INV-JS3, INV-JS7, INV-JS8) |
| Variable storage (`chat` / `character` / `global` / `message` scopes) | `docs/rules/database.md` (atomic repo methods) |
| Build channels, dev-mode / watermark defaults, `--dart-define` wiring | `docs/RELEASE_CHANNELS.md` |
| Windows installer (`windows/installer/`), in-app updates (`lib/core/services/installer_update/`) | `docs/WINDOWS_INSTALLER.md` |

## UI work

For anything the user will see, in Flutter or in `assets/chat_webview/`. These
steps are for this repository only and add to any personal workflow.

1. **Read first.** Read `DESIGN.md` and `docs/UI_KIT.md` in full, not cut short
   with `head` or a line limit. Pick the pattern in `DESIGN.md` § 2, read the
   closest existing Gokko screen in full, and tell the user which one you are
   copying. Settings pages and editors use quiet groups: wrap them in
   `SettingsContent` or `QuietMenuGroups`, because a bare `MenuGroup` draws
   Glaze's older outlined card on phones.
2. **From upstream, take behavior, not looks.** Before porting from
   `hydall/Glaze`, list the behavior being kept. Then build every visible part
   from Gokko's own screens, including loading boxes, menus and error states
   that already exist here as leftovers from Glaze.
3. **After the conversation is summarized,** read `DESIGN.md`,
   `docs/UI_KIT.md` and the files being edited again before changing more UI.
   A summary does not carry the rules.
4. **Show it before calling it done.** Render the new or changed screen at
   390 × 844 in dark and light, next to the screen it copies, and show the user
   the pictures. Model for the test: `test/theme_preset_screen_golden_test.dart`.
   Run only your own file, since `--update-goldens` overwrites pictures:
   `$env:GLAZE_GOLDENS='1'; flutter test --update-goldens test/<name>_golden_test.dart`.
   For what a render cannot show, say so and ask the user to look in the app.
5. **Check again before the PR.** Compare the result with `DESIGN.md` § 15. Do
   not open the PR while something does not match, or before the user has said
   the pictures look right.

## Workflow

- Branch (`feat/xxx`) off `main`, push to `origin` (`RafiHDW/Gokko`), open a PR against `RafiHDW/Gokko:main` — see `docs/WORKFLOW.md` for branching and cleanup checklists.
- **Feature branches are based on `main`** — all development happens there; there is no `nightly` branch any more.
- **Do not open PRs against upstream `hydall/Glaze`** unless explicitly requested — this is a standalone fork (`origin: RafiHDW/Gokko`).
- PR title and body are **in English**, and the body lists the changes as bullets (one bullet per change, `##` headings when a PR carries several independent fixes) plus how it was verified. Full rules: `docs/WORKFLOW.md` § PR title and body.
- PRs are squash-merged and gated on CI (`.github/workflows/ci.yml` — `flutter analyze` + `flutter test` + the WebView render suite in `test/webview_js`); a red check blocks the merge.
- **Turn on auto-merge for every PR you open** (`gh pr merge <n> --auto --squash`, or the app's auto-merge) and move on to the next task without waiting for CI. `main` requires the `CI passed` check, so the PR merges itself only once every job is green. Do it under the user's own login, never from a workflow: a merge made with `GITHUB_TOKEN` does not trigger push workflows, so `pages.yml` would not redeploy the site.
- Upstream auto-release, and Telegram/Discord announcement workflows are disabled (`*.yml.disabled`) in this fork. `pages.yml` deploys `site/` to https://rafihdw.github.io/Gokko/ on every push to `main` that touches `site/`, and on every published release: the Changelog and the version in the download box fill themselves.
- **When you prepare a release** (its notes, its version), also check the hand-written texts of the site and the README: `docs/WORKFLOW.md` § Releases, "The site".
- Run `dart run build_runner build` after changing any freezed/drift model.
- Single responsibility: split a class before it grows past ~200-250 lines (thin orchestrators, fat specialists, constructor injection). Details: `docs/CODE_STYLE.md`.

## Do NOT

- Add Provider/BLoC/GetX — Riverpod only
- Use WebSocket for LLM streaming (SSE only)
- Break SillyTavern V2 format compatibility for character cards
- Store API keys or logins in plain text in Drift or the preferences: use `ApiConfigRepo` and `SecretPrefs` (`docs/ARCHITECTURE.md` § 6, Stored keys)
- Mutate state directly — use immutable patterns with freezed
- Forget `ref.watch` select for streaming UI (causes full rebuild per chunk)
- Build a screen or sheet on bare Material (`TabBar`, `Card`, `OutlinedButton`, `Chip`, `SnackBar`, `AlertDialog`…) when `lib/shared/widgets/` has the Glaze equivalent — check `docs/UI_KIT.md` first
- Commit directly to `main` — always use a feature branch
- Bypass `_requireCapability` in the JS bridge — every `glaze.*` method must enforce the matching capability (default-deny)
- Run user JS in a same-origin iframe — panel/sandbox scripts go in `sandbox="allow-scripts"` (no `allow-same-origin`)
- Read-modify-write a `ChatSession` / `Character` from outside the dedicated atomic repo methods (chat/character variable scopes)
