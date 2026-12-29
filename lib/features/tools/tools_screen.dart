import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/state/active_selection_provider.dart';
import '../../core/state/db_provider.dart';
import '../../shared/shell/desktop/workspace/docked_pages_provider.dart';
import '../../shared/widgets/glaze_sheet.dart';

import '../chat/widgets/chat_stats_sheet.dart';
import '../cloud_sync/sync_provider.dart';
import '../menu/menu_actions.dart';
import '../personas/persona_list_provider.dart';
import '../image_gen/image_gen_screen.dart';
import '../plugins/screens/plugins_screen.dart';
import 'tool_tile.dart';

class _PersonaInfo {
  final String name;
  final String? avatarPath;
  const _PersonaInfo({required this.name, this.avatarPath});
}

/// The persona the chat the user is in (or was last in) speaks as — a chat or
/// character binding overrides the global one there — and the global persona
/// before any chat was opened.
final _activePersonaInfoProvider = Provider<_PersonaInfo?>((ref) {
  final personas = ref.watch(personaListProvider).value ?? [];
  final activeId = ref.watch(activePersonaIdProvider);
  final connections = ref.watch(personaConnectionsProvider);
  final chat = ref.watch(lastOpenChatProvider);
  final persona = getEffectivePersona(
    personas,
    chat?.charId,
    chat?.sessionId,
    activeId,
    connections,
  );
  if (persona == null) return null;
  return _PersonaInfo(name: persona.name, avatarPath: persona.avatarPath);
});

final _resolvedPersonaAvatarPathProvider = FutureProvider<String?>((ref) async {
  final raw = ref.watch(
    _activePersonaInfoProvider.select((info) => info?.avatarPath),
  );
  if (raw == null || raw.isEmpty) return null;
  final storage = await ref.watch(imageStorageProvider.future);
  final abs = storage.absolutePath(raw);
  if (abs != null && await File(abs).exists()) return abs;
  if (await File(raw).exists()) return raw;
  return null;
});

/// Hands the tools, with their live subtitles, to [moreBuilder], which lays
/// them out inside More.
class ToolsScreen extends ConsumerWidget {
  final Widget Function(
    List<ToolTile> roleplay,
    ToolTile backups,
    List<ToolTile> data,
    ToolTile glossary,
  )
  moreBuilder;

  const ToolsScreen({super.key, required this.moreBuilder});

  void _openTool(BuildContext context, String id) {
    if (openDocked(context, id)) return;
    context.push('/settings/$id');
  }

  void _openStats(BuildContext context) {
    if (openDocked(context, 'stats')) return;
    showGlazeSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ChatStatsSheet(initialCharId: ''),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final personaName = ref.watch(
      _activePersonaInfoProvider.select((info) => info?.name),
    );
    final resolvedAvatar = ref.watch(_resolvedPersonaAvatarPathProvider).value;
    final persona = ToolTile(
      icon: Icons.person_outline_rounded,
      iconWidget: resolvedAvatar == null
          ? null
          : ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                File(resolvedAvatar),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.person_outline_rounded, size: 19),
              ),
            ),
      label: 'menu_personas'.tr(),
      showSummary: true,
      subtitle: personaName ?? 'label_default'.tr(),
      view: 'personas',
      onTap: () => _openTool(context, 'personas'),
    );
    final roleplay = [
      ToolTile(
        icon: Icons.menu_book_outlined,
        label: 'menu_lorebooks'.tr(),
        subtitle: 'tools_lorebooks_subtitle'.tr(),
        view: 'lorebooks',
        onTap: () => _openTool(context, 'lorebooks'),
      ),
      ToolTile(
        icon: Icons.code_rounded,
        label: 'menu_regex'.tr(),
        subtitle: 'tools_regex_subtitle'.tr(),
        view: 'regex',
        onTap: () => _openTool(context, 'regex'),
      ),
      ToolTile(
        icon: Icons.widgets_outlined,
        label: 'menu_plugins'.tr(),
        subtitle: 'tools_plugins_subtitle'.tr(),
        view: 'plugins',
        onTap: () => openPluginsScreen(context),
      ),
      ToolTile(
        icon: Icons.brush_outlined,
        label: 'images_title'.tr(),
        subtitle: 'images_subtitle'.tr(),
        view: 'images',
        onTap: () => openImageGenScreen(context),
      ),
    ];
    final backups = ToolTile(
      icon: Icons.backup_outlined,
      label: 'menu_backups'.tr(),
      subtitle: 'menu_backups_hint'.tr(),
      view: 'backup',
      onTap: () {
        if (!openDocked(context, 'backup')) {
          openBackupsSheet(context);
        }
      },
    );
    final syncFailed = ref.watch(syncLastErrorProvider) != null;
    final data = [
      ToolTile(
        icon: Icons.bar_chart_rounded,
        label: 'stats_title'.tr(),
        subtitle: 'stats_subtitle'.tr(),
        view: 'stats',
        onTap: () => _openStats(context),
      ),
      ToolTile(
        icon: syncFailed ? Icons.sync_problem_rounded : Icons.sync_rounded,
        label: 'menu_cloud_sync'.tr(),
        subtitle: syncFailed
            ? 'sync_status_failed'.tr()
            : 'menu_cloud_sync_hint'.tr(),
        showSummary: syncFailed,
        view: 'sync',
        onTap: () {
          if (!openDocked(context, 'sync')) {
            openCloudSyncSheet(context);
          }
        },
      ),
    ];
    final glossary = ToolTile(
      icon: Icons.help_outline_rounded,
      label: 'menu_glossary'.tr(),
      subtitle: 'menu_glossary_hint'.tr(),
      view: 'glossary',
      onTap: () {
        if (openDocked(context, 'glossary')) return;
        context.push('/settings/glossary');
      },
    );
    return moreBuilder([persona, ...roleplay], backups, data, glossary);
  }
}
