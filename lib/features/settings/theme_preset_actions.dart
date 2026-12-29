import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/folder.dart';
import '../../core/services/file_export_service.dart';
import '../../core/state/folder_provider.dart';
import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/theme_preset.dart';
import '../../shared/theme/theme_provider.dart';
import '../../shared/widgets/folder_section.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import 'theme_library.dart';
import 'widgets/theme_color_picker.dart';

/// Asks for a theme's name. Null when dismissed; never blank.
Future<String?> askThemeName(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String initial = '',
}) => GlazeBottomSheet.show<String>(
  context,
  title: title,
  input: BottomSheetInput(
    placeholder: 'theme_name_placeholder'.tr(),
    value: initial,
    confirmLabel: confirmLabel,
    onConfirm: (value) {
      final name = value.trim();
      if (name.isNotEmpty) {
        Navigator.of(context, rootNavigator: true).pop(name);
      }
    },
  ),
);

/// What the theme list does to one theme — apply, rename, clone,
/// export, delete — and how themes get in: imported from a file.
///
/// A theme made or imported while a folder is open is filed into it
/// ([currentThemeFolderId]).
mixin ThemePresetActions on ConsumerState<ThemeLibrary> {
  /// The folder the list is browsing, or null at the top level.
  String? get currentThemeFolderId;

  Future<void> _fileInCurrentFolder(String themeId) async {
    if (!mounted) return;
    final folderId = currentThemeFolderId;
    if (folderId == null) return;
    await ref.read(folderRepoProvider).addMember(folderId, themeId);
  }

  void showThemeActions(BuildContext context, ThemePreset preset) {
    if (!mounted) return;
    final folderId = currentThemeFolderId;
    GlazeBottomSheet.show<void>(
      context,
      title: preset.name,
      items: [
        if (preset.isGokkoMade)
          BottomSheetItem(
            icon: Icons.tune_rounded,
            label: 'theme_edit_theme'.tr(),
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              unawaited(_editTheme(preset));
            },
          ),
        BottomSheetItem(
          icon: Icons.drive_file_rename_outline,
          label: 'action_rename'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            unawaited(_renamePreset(preset));
          },
        ),
        BottomSheetItem(
          icon: Icons.create_new_folder_outlined,
          label: 'action_add_to_folder'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            showAddToFolderSheet(
              context,
              domain: FolderDomain.theme,
              targets: [preset.id],
            );
          },
        ),
        if (folderId != null)
          BottomSheetItem(
            icon: Icons.folder_off_outlined,
            label: 'action_remove_from_folder'.tr(),
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              unawaited(
                ref.read(folderRepoProvider).removeMember(folderId, preset.id),
              );
            },
          ),
        if (!preset.isBuiltIn)
          BottomSheetItem(
            icon: Icons.copy_all_outlined,
            label: 'theme_clone_theme'.tr(),
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              unawaited(_clonePreset(preset));
            },
          ),
        BottomSheetItem(
          icon: Icons.upload_file,
          label: 'action_export'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            unawaited(_exportPreset(preset));
          },
        ),
        if (!preset.isBuiltIn)
          BottomSheetItem(
            icon: Icons.delete_outline,
            label: 'btn_delete'.tr(),
            isDestructive: true,
            onTap: () {
              Navigator.of(context, rootNavigator: true).pop();
              unawaited(confirmDeleteThemes([preset.id]));
            },
          ),
      ],
    );
  }

  void showAddThemeSheet(BuildContext context) {
    GlazeBottomSheet.show<void>(
      context,
      title: 'theme_add_theme'.tr(),
      items: [
        BottomSheetItem(
          icon: Icons.add_rounded,
          label: 'theme_create'.tr(),
          hint: 'theme_create_hint'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            unawaited(_createTheme());
          },
        ),
        BottomSheetItem(
          icon: Icons.file_download_outlined,
          label: 'theme_import_theme'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            unawaited(_importTheme());
          },
        ),
        BottomSheetItem(
          icon: Icons.create_new_folder_rounded,
          label: 'folder_new'.tr(),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            showCreateFolderDialog(context, ref, FolderDomain.theme);
          },
        ),
      ],
    );
  }

  Future<void> _createTheme() async {
    final accent = colorToHex(context.cs.primaryFixed);
    final name = await askThemeName(
      context,
      title: 'theme_create'.tr(),
      confirmLabel: 'theme_create_confirm'.tr(),
    );
    if (!mounted || name == null) return;
    try {
      final preset = await ref
          .read(themeProvider.notifier)
          .createPreset(name, accent: accent);
      await _fileInCurrentFolder(preset.id);
    } catch (error) {
      if (!mounted) return;
      GlazeErrorDialog.show(
        context,
        error,
        prefix: 'error_save_failed_prefix'.tr(),
      );
      return;
    }
    if (mounted) _openAppearance();
  }

  Future<void> _editTheme(ThemePreset preset) async {
    await ref.read(themeProvider.notifier).applyPreset(preset);
    if (mounted) _openAppearance();
  }

  /// Leaves the library for the Appearance page, which edits the theme in use.
  /// The library may have been opened from there or from a search hit, so the
  /// page is brought up either way.
  void _openAppearance() {
    final windows = ref.read(desktopWindowsProvider.notifier);
    if (popDesktopWindow(context)) {
      windows.open('theme-settings');
      return;
    }
    final router = GoRouter.of(context);
    Navigator.pop(context);
    router.go('/settings');
    unawaited(router.push('/settings/appearance'));
  }

  Future<void> _renamePreset(ThemePreset preset) async {
    var draft = preset.name;
    while (true) {
      if (!mounted) return;
      final name = await askThemeName(
        context,
        title: 'theme_rename_theme'.tr(),
        confirmLabel: 'action_rename'.tr(),
        initial: draft,
      );
      if (!mounted || name == null) return;
      draft = name;
      final notifier = ref.read(themeProvider.notifier);
      final current = ref
          .read(themeProvider)
          .presets
          .where((p) => p.id == preset.id)
          .firstOrNull;
      if (current == null) return;
      try {
        await notifier.updatePreset(current.copyWith(name: name));
        await notifier.flushPersistence();
        return;
      } catch (error) {
        if (!mounted) return;
        await GlazeErrorDialog.showAndWait(
          context,
          error,
          prefix: 'error_save_failed_prefix'.tr(),
        );
      }
    }
  }

  Future<void> _clonePreset(ThemePreset preset) async {
    final clone = preset.copyWith(
      id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
      name: 'theme_copy_name'.tr(args: [preset.name]),
    );
    await ref.read(themeProvider.notifier).importPreset(clone);
    await _fileInCurrentFolder(clone.id);
  }

  Future<void> _exportPreset(ThemePreset preset) async {
    try {
      final json = jsonEncode(preset.toJson());
      final filename =
          '${preset.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')}.json';
      final path = await FileExportService.export(
        data: json,
        filename: filename,
        subfolder: 'themes',
      );
      if (path.isEmpty) return; // user cancelled the save dialog
      if (!mounted) return;
      GlazeToast.show(context, 'theme_export_path'.tr(args: [path]));
    } catch (e) {
      if (!mounted) return;
      GlazeErrorDialog.show(
        context,
        e,
        prefix: 'error_export_failed_prefix'.tr(),
      );
    }
  }

  Future<void> _importTheme() async {
    try {
      final result = await FilePicker.pickFiles(
        type: Platform.isIOS ? FileType.any : FileType.custom,
        allowedExtensions: Platform.isIOS
            ? null
            : ['json', 'thm', 'zip', 'gtheme'],
        dialogTitle: 'theme_import_theme'.tr(),
        withData: false,
      );
      if (!mounted || result == null || result.files.isEmpty) return;

      final file = result.files.first;
      if (file.path == null) return;
      final path = file.path!;
      final lowerPath = path.toLowerCase();
      final isSupported = const [
        '.json',
        '.thm',
        '.zip',
        '.gtheme',
      ].any(lowerPath.endsWith);
      if (!isSupported) {
        if (mounted) {
          GlazeErrorDialog.show(context, 'theme_unsupported_file_type'.tr());
        }
        return;
      }

      final preset = await ref
          .read(themeProvider.notifier)
          .importPresetFromFile(path, apply: false);
      if (preset == null) return;
      await _fileInCurrentFolder(preset.id);

      if (mounted) {
        GlazeToast.show(
          context,
          'theme_imported_message'.tr(namedArgs: {'name': preset.name}),
        );
      }
    } on FormatException catch (e) {
      if (mounted) {
        GlazeErrorDialog.show(
          context,
          'theme_invalid_theme_file'.tr(namedArgs: {'message': e.message}),
        );
      }
    } catch (e) {
      if (mounted) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_import_failed_prefix'.tr(),
        );
      }
    }
  }

  Future<void> selectThemePreset(ThemePreset preset) async {
    await ref.read(themeProvider.notifier).applyPreset(preset);
  }

  /// Asks, then deletes the themes [ids]. Built-in themes cannot be deleted
  /// and are skipped. Returns whether anything was deleted.
  Future<bool> confirmDeleteThemes(List<String> ids) async {
    final presets = ref.read(themeProvider).presets;
    final deletable = [
      for (final id in ids)
        if (presets.any((p) => p.id == id && !p.isBuiltIn)) id,
    ];
    if (deletable.isEmpty) return false;
    final confirmed = await GlazeBottomSheet.show<bool>(
      context,
      title: 'btn_delete'.tr(),
      bigInfo: BottomSheetBigInfo(
        icon: Icons.delete_outline,
        description: deletable.length == 1
            ? 'theme_confirm_delete_message'.tr()
            : 'theme_delete_selected_confirm'.tr(args: ['${deletable.length}']),
      ),
      items: [
        BottomSheetItem(
          label: 'btn_delete'.tr(),
          isDestructive: true,
          centered: true,
          onTap: () => Navigator.of(context, rootNavigator: true).pop(true),
        ),
        BottomSheetItem(
          label: 'action_cancel'.tr(),
          centered: true,
          onTap: () => Navigator.of(context, rootNavigator: true).pop(false),
        ),
      ],
    );
    if (!mounted || confirmed != true) return false;
    final notifier = ref.read(themeProvider.notifier);
    final folders = ref.read(folderRepoProvider);
    // One at a time: each delete reloads the stored list.
    for (final id in deletable) {
      await notifier.deletePreset(id);
      await folders.deleteMembersForMember(FolderDomain.theme, id);
    }
    return true;
  }
}
