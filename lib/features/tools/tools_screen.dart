import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/preset.dart';
import '../../core/state/active_selection_provider.dart';
import '../../core/state/db_provider.dart';
import '../../shared/shell/desktop/desktop_floating_provider.dart';
import '../../shared/shell/desktop/sidebar_sheet_provider.dart';
import '../../shared/shell/desktop/sidebar_tool_panels.dart';
import '../../shared/widgets/glaze_sheet.dart';

import '../chat/widgets/chat_stats_sheet.dart';
import '../cloud_sync/sync_provider.dart';
import '../menu/menu_actions.dart';
import '../personas/persona_list_provider.dart';
import '../image_gen/image_gen_screen.dart';
import '../plugins/screens/plugins_screen.dart';
import '../presets/preset_list_provider.dart';
import '../settings/setup_screen.dart';
import 'tools_workspace.dart';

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

/// The globally active preset. Watches the list (not just the id) so a rename
/// is reflected immediately without leaving the screen.
final _activePresetProvider = Provider<Preset?>((ref) {
  final activeId = ref.watch(activePresetIdProvider);
  if (activeId == null) return null;
  final presets = ref.watch(presetListProvider).value ?? const <Preset>[];
  return presets.where((p) => p.id == activeId).firstOrNull;
});

/// The tool list, in one of its two homes: a group inside More, or the desktop
/// right sidebar.
class ToolsScreen extends ConsumerWidget {
  /// In the sidebar the items open panels there instead of navigating the app.
  final bool inSidebar;

  final Widget Function(
    List<ToolTile> roleplay,
    ToolTile backups,
    List<ToolTile> data,
    ToolTile glossary,
  )?
  moreBuilder;

  const ToolsScreen({super.key, this.inSidebar = false, this.moreBuilder})
    : assert(inSidebar || moreBuilder != null);

  void _openTool(BuildContext context, WidgetRef ref, String id) {
    if (inSidebar) {
      showPanelInRightSidebar(ref, sidebarToolPanel(id));
      return;
    }
    if (id == 'presets') {
      context.go(SetupSection.presets.location());
      return;
    }
    if (floatOnDesktop(context, id)) return;
    context.push('/settings/$id');
  }

  void _openStats(BuildContext context) {
    if (floatOnDesktop(context, 'stats')) return;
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
    final presetName =
        ref.watch(_activePresetProvider.select((preset) => preset?.name)) ??
        'label_default'.tr();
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
      onTap: () => _openTool(context, ref, 'personas'),
    );
    final preset = ToolTile(
      icon: Icons.tune_rounded,
      label: 'tab_presets'.tr(),
      showSummary: true,
      subtitle: presetName,
      onTap: () => _openTool(context, ref, 'presets'),
    );
    final roleplay = [
      ToolTile(
        icon: Icons.menu_book_outlined,
        label: 'menu_lorebooks'.tr(),
        subtitle: 'tools_lorebooks_subtitle'.tr(),
        view: 'lorebooks',
        onTap: () => _openTool(context, ref, 'lorebooks'),
      ),
      ToolTile(
        icon: Icons.code_rounded,
        label: 'menu_regex'.tr(),
        subtitle: 'tools_regex_subtitle'.tr(),
        view: 'regex',
        onTap: () => _openTool(context, ref, 'regex'),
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
        if (!floatOnDesktop(context, 'backup')) {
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
          if (!floatOnDesktop(context, 'sync')) {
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
        if (floatOnDesktop(context, 'glossary')) return;
        context.push('/settings/glossary');
      },
    );
    if (!inSidebar) {
      return moreBuilder!([persona, ...roleplay], backups, data, glossary);
    }
    final tools = [...roleplay, data.first, glossary, backups, ...data.skip(1)];
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ToolsWorkspace(persona: persona, preset: preset, tools: tools),
    );
  }
}
