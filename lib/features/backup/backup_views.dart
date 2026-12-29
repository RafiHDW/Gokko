import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../core/services/backup_service.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/glaze_action_button.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/menu_group.dart';

EdgeInsets _pagePadding(BuildContext context) => EdgeInsets.only(
  top: 8 + MediaQuery.paddingOf(context).top,
  bottom: 24 + MediaQuery.paddingOf(context).bottom,
);

/// Who a backup is for, asked every time one is made: a remembered answer
/// would one day be the wrong one.
enum BackupPurpose {
  /// Everything, keys and logins included.
  personal,

  /// No keys, logins or saved plugin data.
  share,
}

/// Making a backup, then restoring one. The safe half comes first.
class BackupHomeView extends StatelessWidget {
  /// The backup being written now, if any.
  final BackupPurpose? exporting;
  final ValueChanged<BackupPurpose> onExport;
  final VoidCallback onImport;

  /// False during onboarding: the sheet is reached from "Restore from backup"
  /// on an install that has nothing in it yet, so offering to export is an
  /// offer to write an empty file.
  final bool showExport;

  const BackupHomeView({
    super.key,
    required this.exporting,
    required this.onExport,
    required this.onImport,
    required this.showExport,
  });

  @override
  Widget build(BuildContext context) => QuietMenuGroups(
    child: Padding(
      padding: _pagePadding(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showExport) ...[
            _Heading(
              title: 'backup_create_title'.tr(),
              hint: 'backup_create_hint'.tr(),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: MenuGroup(
                items: [
                  _purpose(
                    BackupPurpose.personal,
                    icon: Icons.lock_outline_rounded,
                    label: 'backup_for_me'.tr(),
                    hint: 'backup_for_me_hint'.tr(),
                  ),
                  _purpose(
                    BackupPurpose.share,
                    icon: Icons.ios_share_rounded,
                    label: 'backup_to_share'.tr(),
                    hint: 'backup_to_share_hint'.tr(),
                  ),
                ],
              ),
            ),
          ],
          _Heading(
            title: 'backup_restore_title'.tr(),
            hint: 'backup_restore_hint'.tr(),
          ),
          for (final line in [
            'backup_hint_import_glaze'.tr(),
            'backup_hint_import_st'.tr(),
            if (BackupService.tavoImportEnabled) 'backup_hint_import_tavo'.tr(),
          ])
            _FormatLine(line),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: GlazeActionButton(
              icon: Icons.folder_open_rounded,
              label: 'menu_import'.tr(),
              tone: showExport
                  ? GlazeActionTone.neutral
                  : GlazeActionTone.primary,
              expand: true,
              onTap: exporting != null ? null : onImport,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _purpose(
    BackupPurpose purpose, {
    required IconData icon,
    required String label,
    required String hint,
  }) {
    final busy = exporting == purpose;
    return MenuItem(
      icon: icon,
      label: label,
      subtitle: busy ? 'backup_progress_preparing_export'.tr() : hint,
      trailing: busy
          ? const Padding(
              padding: EdgeInsetsDirectional.only(start: 12),
              child: SizedBox.square(dimension: 20, child: GlazeSpinner()),
            )
          : null,
      onTap: exporting == null ? () => onExport(purpose) : null,
    );
  }
}

class _Heading extends StatelessWidget {
  final String title;
  final String hint;

  const _Heading({required this.title, required this.hint});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w500,
              color: context.cs.onSurface,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(hint, style: _noteStyle(context)),
      ],
    ),
  );
}

TextStyle _noteStyle(BuildContext context) =>
    TextStyle(fontSize: 13.5, height: 1.4, color: context.cs.onSurfaceVariant);

/// One format a restore reads. The text marks its lead-in with `<b>…</b>`,
/// e.g. `<b>SillyTavern (.zip):</b> characters, presets, chats`.
class _FormatLine extends StatelessWidget {
  final String source;

  const _FormatLine(this.source);

  @override
  Widget build(BuildContext context) {
    final match = RegExp(
      r'^<b>(.*?)</b>\s*(.*)$',
      dotAll: true,
    ).firstMatch(source);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Text.rich(
        TextSpan(
          children: [
            if (match != null)
              TextSpan(
                text: '${match.group(1)} ',
                style: TextStyle(
                  fontWeight: FontWeight.w500,
                  color: context.cs.onSurface,
                ),
              ),
            TextSpan(text: match?.group(2) ?? source),
          ],
        ),
        style: _noteStyle(context),
      ),
    );
  }
}

/// A restore under way, or a file being read before one.
class BackupProgressView extends StatelessWidget {
  final String title;
  final String stage;

  /// Null while there is nothing to measure yet.
  final double? progress;

  /// Null once stopping would leave the app half restored.
  final VoidCallback? onCancel;

  /// Why there is no way to stop, once there is none.
  final String? note;

  const BackupProgressView({
    super.key,
    required this.title,
    required this.stage,
    required this.progress,
    this.onCancel,
    this.note,
  });

  @override
  Widget build(BuildContext context) => _StatusPage(
    mark: const SizedBox.square(dimension: 36, child: GlazeSpinner()),
    title: title,
    body: stage,
    live: true,
    extra: [
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: progress,
          minHeight: 6,
          color: context.cs.primary,
          backgroundColor: context.cs.onSurface.withValues(alpha: 0.1),
        ),
      ),
      if (note != null) ...[
        const SizedBox(height: 16),
        Text(note!, style: _noteStyle(context)),
      ],
    ],
    actions: [
      if (onCancel != null)
        GlazeActionButton(
          icon: Icons.close_rounded,
          label: 'btn_cancel'.tr(),
          onTap: onCancel,
        ),
    ],
  );
}

/// The restore is done; the app has to start over to show it.
class BackupDoneView extends StatelessWidget {
  final VoidCallback onReload;

  /// Items of the backup that could not be brought over.
  final int skippedCount;
  final VoidCallback onShowSkipped;

  /// Connections that came without their key, by name.
  final List<String> missingKeys;

  /// Reloads into the connection settings.
  final VoidCallback onAddKeys;

  const BackupDoneView({
    super.key,
    required this.onReload,
    required this.skippedCount,
    required this.onShowSkipped,
    this.missingKeys = const [],
    required this.onAddKeys,
  });

  String get _missingNames {
    final names = missingKeys.take(3).join(', ');
    final more = missingKeys.length - 3;
    return more > 0 ? '$names +$more' : names;
  }

  @override
  Widget build(BuildContext context) => _StatusPage(
    mark: Icon(
      Icons.check_circle_outline_rounded,
      size: 36,
      color: context.cs.primary,
    ),
    title: 'backup_success_title'.tr(),
    body: 'backup_success_desc'.tr(),
    live: true,
    extra: [
      if (missingKeys.isNotEmpty)
        Padding(
          padding: EdgeInsets.only(bottom: skippedCount > 0 ? 12 : 0),
          child: Text(
            'backup_missing_keys'.tr(args: [_missingNames]),
            style: _noteStyle(context).copyWith(color: context.cs.onSurface),
          ),
        ),
      if (skippedCount > 0)
        Text(
          'backup_success_skipped'.plural(skippedCount),
          style: _noteStyle(context),
        ),
    ],
    actions: [
      if (missingKeys.isNotEmpty)
        GlazeActionButton(
          icon: Icons.key_rounded,
          label: 'backup_add_keys'.tr(),
          tone: GlazeActionTone.primary,
          onTap: onAddKeys,
        ),
      GlazeActionButton(
        icon: Icons.refresh_rounded,
        label: 'btn_reload'.tr(),
        tone: missingKeys.isEmpty
            ? GlazeActionTone.primary
            : GlazeActionTone.neutral,
        onTap: onReload,
      ),
      if (skippedCount > 0)
        GlazeActionButton(
          icon: Icons.notes_rounded,
          label: 'backup_show_skipped'.tr(),
          onTap: onShowSkipped,
        ),
    ],
  );
}

/// A restore that stopped, by itself or by the reader.
class BackupStoppedView extends StatelessWidget {
  final bool cancelled;

  /// Whether the old data was already being replaced when it stopped.
  final bool dataTouched;

  /// Whether it stopped because nothing in the file could be read.
  final bool nothingToImport;

  /// What went wrong, where the app can tell in plain words.
  final String? reason;

  final VoidCallback onChooseFile;
  final VoidCallback? onDetails;

  /// Goes back to the start page, when nothing happened to the data, or
  /// restarts the app on what is there now.
  final VoidCallback onLeave;

  const BackupStoppedView({
    super.key,
    required this.cancelled,
    required this.dataTouched,
    this.nothingToImport = false,
    this.reason,
    required this.onChooseFile,
    required this.onLeave,
    this.onDetails,
  });

  @override
  Widget build(BuildContext context) => _StatusPage(
    mark: Icon(
      dataTouched ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
      size: 36,
      color: dataTouched ? context.cs.error : context.cs.onSurfaceVariant,
    ),
    title: cancelled
        ? 'backup_cancelled_title'.tr()
        : 'backup_failed_title'.tr(),
    body: [
      ?reason,
      dataTouched
          ? 'backup_stopped_partial'.tr()
          : nothingToImport
          ? 'backup_stopped_nothing'.tr()
          : 'backup_stopped_untouched'.tr(),
    ].join('\n\n'),
    live: true,
    actions: [
      GlazeActionButton(
        icon: Icons.folder_open_rounded,
        label: 'backup_choose_again'.tr(),
        tone: GlazeActionTone.primary,
        onTap: onChooseFile,
      ),
      if (onDetails != null)
        GlazeActionButton(
          icon: Icons.notes_rounded,
          label: 'backup_show_error'.tr(),
          onTap: onDetails,
        ),
      GlazeActionButton(
        icon: dataTouched ? Icons.refresh_rounded : Icons.arrow_back_rounded,
        label: dataTouched ? 'btn_reload'.tr() : 'btn_back'.tr(),
        onTap: onLeave,
      ),
    ],
  );
}

class _StatusPage extends StatelessWidget {
  final Widget mark;
  final String title;
  final String body;

  /// Read out when it changes, for a reader who cannot see the bar move.
  final bool live;
  final List<Widget> extra;
  final List<Widget> actions;

  const _StatusPage({
    required this.mark,
    required this.title,
    required this.body,
    this.live = false,
    this.extra = const [],
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding:
        _pagePadding(context) +
        const EdgeInsets.symmetric(horizontal: 16) +
        const EdgeInsets.only(top: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(alignment: AlignmentDirectional.centerStart, child: mark),
        const SizedBox(height: 16),
        Text(
          title,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w500,
            color: context.cs.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        Semantics(
          liveRegion: live,
          child: Text(
            body,
            style: TextStyle(
              fontSize: 15,
              height: 1.45,
              color: context.cs.onSurfaceVariant,
            ),
          ),
        ),
        if (extra.isNotEmpty) ...[const SizedBox(height: 20), ...extra],
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 24),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ],
    ),
  );
}
