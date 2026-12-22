import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/menu_group.dart';
import '../services/sync_conflict.dart';
import 'sync_sheet_widgets.dart';

/// What changed both here and in the cloud. Nothing of the download is
/// applied until each of these has an answer.
class SyncConflictsSection extends StatelessWidget {
  final List<SyncConflict> conflicts;
  final bool enabled;
  final void Function(SyncConflict conflict, String choice) onResolve;
  final ValueChanged<String> onResolveAll;

  const SyncConflictsSection({
    super.key,
    required this.conflicts,
    required this.enabled,
    required this.onResolve,
    required this.onResolveAll,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SyncHeading(
        title: 'sync_conflicts_n'.plural(conflicts.length),
        hint: 'sync_conflicts_explain'.tr(),
      ),
      MenuGroup(
        items: [
          for (final conflict in conflicts)
            SyncConflictRow(
              conflict: conflict,
              enabled: enabled,
              onLocal: () => onResolve(conflict, 'local'),
              onCloud: () => onResolve(conflict, 'cloud'),
            ),
        ],
      ),
      if (conflicts.length > 1)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              GlazeActionButton(
                icon: Icons.devices_rounded,
                label: 'sync_keep_all_here'.tr(),
                onTap: enabled ? () => onResolveAll('local') : null,
              ),
              GlazeActionButton(
                icon: Icons.cloud_outlined,
                label: 'sync_keep_all_cloud_version'.tr(),
                onTap: enabled ? () => onResolveAll('cloud') : null,
              ),
            ],
          ),
        ),
    ],
  );
}

class SyncConflictRow extends StatelessWidget {
  const SyncConflictRow({
    super.key,
    required this.conflict,
    required this.enabled,
    required this.onLocal,
    required this.onCloud,
  });

  final SyncConflict conflict;
  final bool enabled;
  final VoidCallback onLocal;
  final VoidCallback onCloud;

  /// Entities keep their time in seconds or in milliseconds; 0 is unknown.
  static DateTime? _time(int stamp) => stamp <= 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(
          stamp < 100000000000 ? stamp * 1000 : stamp,
        );

  /// What the conflict is about, where the name alone does not say.
  static String? _kind(SyncConflict conflict) => conflict.item == null
      ? null
      : switch (conflict.type) {
          'lorebooks' => 'sync_kind_lorebook',
          'api_presets' => 'sync_kind_connection',
          'theme_presets' => 'sync_kind_preset',
          'ui_themes' => 'sync_kind_theme',
          'folders' || 'character_folders' => 'sync_kind_folder',
          _ => null,
        }?.tr();

  static String _side(BuildContext context, String label, int stamp) {
    final time = _time(stamp);
    if (time == null) return label;
    final l10n = MaterialLocalizations.of(context);
    return '$label: ${l10n.formatShortDate(time)}, '
        '${l10n.formatTimeOfDay(TimeOfDay.fromDateTime(time))}';
  }

  @override
  Widget build(BuildContext context) {
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          conflict.name,
          key: const Key('sync-conflict-name'),
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: context.cs.onSurface,
          ),
        ),
        const SizedBox(height: 3),
        if (_kind(conflict) case final kind?)
          Text(kind, style: syncNoteStyle(context)),
        Text(
          '${_side(context, 'sync_side_here'.tr(), conflict.localEntry.updatedAt)}\n'
          '${_side(context, 'sync_side_cloud'.tr(), conflict.cloudEntry.updatedAt)}',
          style: syncNoteStyle(context),
        ),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        GlazeActionButton(
          icon: Icons.devices_rounded,
          label: conflict.localEntry.deleted
              ? '${'sync_side_here'.tr()} · ${'action_delete'.tr()}'
              : 'sync_keep_here'.tr(),
          onTap: enabled ? onLocal : null,
        ),
        GlazeActionButton(
          icon: Icons.cloud_outlined,
          label: conflict.cloudEntry.deleted
              ? '${'sync_side_cloud'.tr()} · ${'action_delete'.tr()}'
              : 'sync_keep_cloud_version'.tr(),
          onTap: enabled ? onCloud : null,
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [about, const SizedBox(height: 10), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: about),
              const SizedBox(width: 16),
              actions,
            ],
          );
        },
      ),
    );
  }
}
